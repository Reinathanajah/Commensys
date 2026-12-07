"""Functional vertical slices for Bagian 10 real-time pipeline stages, WS broadcasts, privacy & Postgres parity."""

from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient

from backend.app.incident_workflow import resolve_pipeline_alias
from backend.app.main import SOS_BUDGET_S
from .conftest import auth_headers, login_as


def test_sos_and_incident_initialize_monotonic_pipeline_stages_and_preserve_legacy_contract(
    client: TestClient,
) -> None:
    """SOS (<5s budget) and Incident creation record acknowledged stage without breaking public_view keys."""
    rep_tok = login_as(client, "reporter")["access_token"]
    rep_hdr = auth_headers(rep_tok)

    sos_resp = client.post(
        "/api/sos",
        headers=rep_hdr,
        json={
            "latitude": -6.3651,
            "longitude": 106.8311,
            "accuracy_m": 6.5,
            "location_source": "gps",
            "reporter_name": "wahibjosh",
        },
    )
    assert sos_resp.status_code == 201
    assert float(sos_resp.headers["X-Process-Time-Ms"]) < SOS_BUDGET_S * 1000
    sos_ticket = sos_resp.json()
    assert "acknowledged" in sos_ticket["stage_timestamps"]
    assert any(s["stage"] == "acknowledged" and s["completed"] for s in sos_ticket["pipeline_stages"])
    for legacy_key in ("id", "title", "category", "severity", "urgency", "status", "created_at"):
        assert legacy_key in sos_ticket

    inc_resp = client.post(
        "/api/incidents",
        json={
            "title": "Trafo Berasap",
            "description": "Trafo mengeluarkan asap putih di dekat pos satpam.",
            "category": "fire",
            "severity": "high",
            "latitude": -6.3662,
            "longitude": 106.8322,
            "location_source": "manual",
            "reporter_name": "warga-sekitar",
        },
    )
    assert inc_resp.status_code == 201
    inc_ticket = inc_resp.json()
    assert "acknowledged" in inc_ticket["stage_timestamps"]
    assert client.get("/api/incidents/unknown-id-10/pipeline").status_code == 404


def test_full_pipeline_lifecycle_canonical_accounts_updates_timestamps_and_flags(
    client: TestClient,
) -> None:
    """Canonical reporter -> triage -> admin offer -> volunteer accept -> resolve drives monotonic stage flags."""
    rep_hdr = auth_headers(login_as(client, "reporter")["access_token"])
    vol_hdr = auth_headers(login_as(client, "volunteer")["access_token"])
    adm_hdr = auth_headers(login_as(client, "admin")["access_token"])

    created = client.post(
        "/api/incidents",
        headers=rep_hdr,
        json={
            "title": "Korban Pingsan Lapangan",
            "description": "Butuh bantuan oksigen dan tandu segera.",
            "category": "medical",
            "severity": "high",
            "latitude": -6.3640,
            "longitude": 106.8300,
            "location_source": "gps",
        },
    ).json()
    ticket_id = created["id"]

    # Resolve before acceptance must fail closed (409)
    premature_resolve = client.post(
        f"/api/incidents/{ticket_id}/resolve",
        headers=adm_hdr,
        json={"note": "Belum diterima"},
    )
    assert premature_resolve.status_code == 409

    pipe_triage = client.get(f"/api/incidents/{ticket_id}/pipeline", headers=rep_hdr).json()
    assert [s["stage"] for s in pipe_triage["stages"]] == [
        "acknowledged",
        "triaged",
        "broadcast",
        "offered",
        "accepted",
        "resolved",
    ]
    assert pipe_triage["stage_timestamps"]["acknowledged"]
    assert pipe_triage["stage_timestamps"]["triaged"]
    assert pipe_triage["is_accepted"] is False
    assert pipe_triage["is_terminal"] is False

    # Admin offers to canonical Ahmad (owner sees offered_to; anonymous caller is redacted)
    offer_resp = client.post(
        f"/api/incidents/{ticket_id}/offer",
        headers=adm_hdr,
        json={"volunteer_ref": "usr_vol_ahmad", "note": "Tim medis terdekat"},
    )
    assert offer_resp.status_code == 200
    pipe_offered_anon = client.get(f"/api/incidents/{ticket_id}/pipeline").json()
    assert pipe_offered_anon["offered_to"] is None
    assert pipe_offered_anon["offered_volunteers"] == []
    pipe_offered = client.get(f"/api/incidents/{ticket_id}/pipeline", headers=rep_hdr).json()
    assert pipe_offered["stage_timestamps"]["offered"]
    assert pipe_offered["offered_to"] == "usr_vol_ahmad"

    # Volunteer accepts -> is_accepted flips True so reporter redup state clears
    accept_resp = client.post(f"/api/incidents/{ticket_id}/accept", headers=vol_hdr, json={})
    assert accept_resp.status_code == 200
    pipe_accepted = client.get(f"/api/incidents/{ticket_id}/pipeline", headers=rep_hdr).json()
    assert pipe_accepted["current_status"] == "accepted"
    assert pipe_accepted["active_stage"] == "accepted"
    assert pipe_accepted["is_accepted"] is True
    assert pipe_accepted["is_terminal"] is False
    assert pipe_accepted["stage_timestamps"]["accepted"]

    # Admin resolves -> terminal + monotonic timestamps
    resolve_resp = client.post(
        f"/api/incidents/{ticket_id}/resolve",
        headers=adm_hdr,
        json={"note": "Pasien sudah ditangani ambulans."},
    )
    assert resolve_resp.status_code == 200
    pipe_final = client.get(f"/api/incidents/{ticket_id}/pipeline", headers=rep_hdr).json()
    assert pipe_final["current_status"] == "resolved"
    assert pipe_final["active_stage"] == "resolved"
    assert pipe_final["is_accepted"] is True
    assert pipe_final["is_terminal"] is True
    assert isinstance(pipe_final["server_elapsed_ms"], int)
    assert pipe_final["server_elapsed_ms"] >= 0
    st = pipe_final["stage_timestamps"]
    assert st["acknowledged"] <= st["triaged"] <= st["offered"] <= st["accepted"] <= st["resolved"]


def test_pipeline_endpoint_protects_coordinates_maps_aliases_and_matches_postgres_migration(
    client: TestClient,
) -> None:
    """Pipeline endpoint omits reporter GPS coordinates, maps aliases cleanly, and matches SQL migration 002."""
    rep_hdr = auth_headers(login_as(client, "reporter")["access_token"])
    sos = client.post(
        "/api/sos",
        headers=rep_hdr,
        json={"latitude": -6.3612, "longitude": 106.8291, "location_source": "gps"},
    ).json()

    pipe = client.get(f"/api/incidents/{sos['id']}/pipeline").json()
    assert "latitude" not in pipe
    assert "longitude" not in pipe
    assert "accuracy_m" not in pipe

    assert resolve_pipeline_alias("reported") == "acknowledged"
    assert resolve_pipeline_alias("triaged") == "triaged"
    assert resolve_pipeline_alias("dispatched") == "offered"
    assert resolve_pipeline_alias("on_scene") == "accepted"
    assert resolve_pipeline_alias("resolved") == "resolved"

    sql_path = Path(__file__).resolve().parents[4] / "backend" / "migrations" / "002_integration_extensions.sql"
    sql = sql_path.read_text(encoding="utf-8")
    assert "stage_timestamps" in sql
    assert "pipeline_stages" in sql


def test_websocket_frames_emit_pipeline_summary_and_rollback_broadcast_when_no_clients(
    client: TestClient,
) -> None:
    """Connected WS clients receive monotonic pipeline frames; zero WS clients rolls back broadcast stage."""
    adm_hdr = auth_headers(login_as(client, "admin")["access_token"])
    vol_hdr = auth_headers(login_as(client, "volunteer")["access_token"])

    # 1. With no WS clients connected, SOS stays acknowledged without faking broadcast timestamp
    offline_sos = client.post(
        "/api/sos",
        json={"latitude": -6.365, "longitude": 106.831, "location_source": "manual"},
    ).json()
    assert offline_sos["status"] == "acknowledged"
    pipe_offline = client.get(f"/api/incidents/{offline_sos['id']}/pipeline").json()
    assert "broadcast" not in pipe_offline["stage_timestamps"]

    # 2. With WS /ws/alerts connected, full frame stream carries pipeline telemetry
    with client.websocket_connect("/ws/alerts") as ws:
        hello = ws.receive_json()
        assert hello["type"] == "hello"

        sos_resp = client.post(
            "/api/sos",
            json={"latitude": -6.3655, "longitude": 106.8315, "location_source": "gps"},
        )
        assert sos_resp.status_code == 201
        ticket_id = sos_resp.json()["id"]

        ack_frame = ws.receive_json()
        broadcast_frame = ws.receive_json()
        triaged_frame = ws.receive_json()

        assert ack_frame["type"] == "incident.sos"
        assert "acknowledged" in ack_frame["stage_timestamps"]
        assert broadcast_frame["type"] == "incident.broadcast"
        assert "broadcast" in broadcast_frame["stage_timestamps"]
        assert broadcast_frame["pipeline"]["active_stage"] == "broadcast"
        assert triaged_frame["type"] == "incident.ai_updated"
        assert "triaged" in triaged_frame["stage_timestamps"]

        assert client.post(
            f"/api/incidents/{ticket_id}/offer",
            headers=adm_hdr,
            json={"volunteer_ref": "usr_vol_ahmad"},
        ).status_code == 200
        offered_frame = ws.receive_json()
        if offered_frame["type"] == "incident.cluster_updated":
            offered_frame = ws.receive_json()
        assert offered_frame["type"] == "incident.offered"
        assert "offered" in offered_frame["stage_timestamps"]

        assert client.post(
            f"/api/incidents/{ticket_id}/accept",
            headers=vol_hdr,
            json={},
        ).status_code == 200
        accepted_frame = ws.receive_json()
        assert accepted_frame["type"] == "incident.assignment_accepted"
        assert "accepted" in accepted_frame["stage_timestamps"]

        assert client.post(
            f"/api/incidents/{ticket_id}/resolve",
            headers=adm_hdr,
            json={"note": "Selesai"},
        ).status_code == 200
        resolved_frame = ws.receive_json()
        assert resolved_frame["type"] == "incident.resolved"
        assert "resolved" in resolved_frame["stage_timestamps"]


def test_part_a_elapsed_monotonic_privacy_and_offline_promotion(client: TestClient) -> None:
    """Verify I10 Part A fixes: elapsed past accepted, no synthetic timestamps, offer-after-accept, redaction & pending promotion."""
    from datetime import datetime, timedelta, timezone
    from backend.app.workflow.lifecycle_events import build_lifecycle_frame
    from backend.app.workflow.pipeline import build_pipeline_summary

    t_ack = (datetime.now(timezone.utc) - timedelta(seconds=20)).replace(tzinfo=None).isoformat()
    t_acc = (datetime.now(timezone.utc) - timedelta(seconds=10)).isoformat()
    unresolved = {
        "id": "tick-elapsed-1",
        "status": "accepted",
        "accepted_by": "vol_a",
        "accepted_volunteer_ids": ["vol_a"],
        "offered_to": "vol_a",
        "offered_to_list": ["vol_a"],
        "stage_timestamps": {"acknowledged": t_ack, "accepted": t_acc},
    }
    summary = build_pipeline_summary(unresolved)
    assert summary["server_elapsed_ms"] >= 15000
    assert "broadcast" not in summary["stage_timestamps"]
    assert summary["offered_volunteers"] == ["vol_a"]
    assert summary["accepted_volunteers"] == ["vol_a"]
    assert summary["accepted_count"] == 1

    frame = build_lifecycle_frame("incident.assignment_accepted", unresolved)
    assert "stages" not in frame["pipeline"]
    assert "stage_timestamps" not in frame["pipeline"]
    assert frame["accepted_count"] == 1

    # Offline SOS promotes to broadcast when volunteer polls /api/volunteer/tasks
    rep_hdr = auth_headers(login_as(client, "reporter")["access_token"])
    vol_hdr = auth_headers(login_as(client, "volunteer")["access_token"])
    adm_hdr = auth_headers(login_as(client, "admin")["access_token"])

    offline_sos = client.post(
        "/api/sos",
        headers=rep_hdr,
        json={"latitude": -6.365, "longitude": 106.831, "location_source": "manual"},
    ).json()
    assert offline_sos["status"] == "acknowledged"
    tid = offline_sos["id"]

    tasks = client.get("/api/volunteer/tasks?include_broadcast=true", headers=vol_hdr).json()
    assert any(t["id"] == tid and t["status"] == "broadcast" for t in tasks)

    # Multi-volunteer offer after accept keeps accepted status & active_stage
    assert client.post(f"/api/incidents/{tid}/accept", headers=vol_hdr, json={}).status_code == 200
    second_offer = client.post(
        f"/api/incidents/{tid}/offer",
        headers=adm_hdr,
        json={"volunteer_ref": "vol-extra"},
    )
    assert second_offer.status_code == 200
    pipe = client.get(f"/api/incidents/{tid}/pipeline", headers=rep_hdr).json()
    assert pipe["current_status"] == "accepted"
    assert pipe["active_stage"] == "accepted"
    assert "vol-extra" in pipe["offered_volunteers"]
    # Complete tid before volunteer can accept next event under single-active-event rule
    assert client.post(f"/api/incidents/{tid}/resolve", headers=vol_hdr, json={}).status_code == 200

    # Third-party authenticated reporter cannot see responder identifiers on /pipeline
    anon_sos = client.post(
        "/api/sos",
        json={"latitude": -6.366, "longitude": 106.832, "location_source": "manual"},
    ).json()
    anon_tid = anon_sos["id"]
    assert client.post(
        f"/api/incidents/{anon_tid}/offer",
        headers=adm_hdr,
        json={"volunteer_ref": "usr_vol_ahmad"},
    ).status_code == 200
    assert client.post(f"/api/incidents/{anon_tid}/accept", headers=vol_hdr, json={}).status_code == 200
    redacted = client.get(f"/api/incidents/{anon_tid}/pipeline", headers=rep_hdr).json()
    assert redacted["offered_to"] is None
    assert redacted["accepted_by"] is None
    assert redacted["offered_volunteers"] == []
    assert redacted["accepted_volunteers"] == []
