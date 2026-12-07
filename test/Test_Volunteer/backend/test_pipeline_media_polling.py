import os
"""Bagian 10 verification: Real-time pipeline stage timestamps, WebSocket embedded
pipeline state, full transition progression & non-regression checks.
"""

from fastapi.testclient import TestClient

from backend.app.main import SOS_BUDGET_S, app

client = TestClient(app)


def test_pipeline_initialized_on_sos_and_incident_creation():
    sos_resp = client.post(
        "/api/sos",
        json={
            "latitude": -6.365,
            "longitude": 106.831,
            "accuracy_m": 8.0,
            "location_source": "gps",
            "reporter_name": "wahibjosh",
        },
    )
    assert sos_resp.status_code == 201
    assert float(sos_resp.headers["X-Process-Time-Ms"]) < SOS_BUDGET_S * 1000
    sos_ticket = sos_resp.json()
    assert "acknowledged" in sos_ticket["stage_timestamps"]
    assert any(s["stage"] == "acknowledged" and s["completed"] for s in sos_ticket["pipeline_stages"])

    inc_resp = client.post(
        "/api/incidents",
        json={
            "title": "Laporan Pipa Bocor",
            "description": "Air menggenang di koridor gedung.",
            "category": "facility",
            "severity": "medium",
            "latitude": -6.366,
            "longitude": 106.832,
            "location_source": "manual",
            "reporter_name": "wahibjosh",
        },
    )
    assert inc_resp.status_code == 201
    inc_ticket = inc_resp.json()
    assert "acknowledged" in inc_ticket["stage_timestamps"]


def test_pipeline_endpoint_progression_and_404():
    missing = client.get("/api/incidents/nonexistent-ticket-id/pipeline")
    assert missing.status_code == 404

    created = client.post(
        "/api/incidents",
        json={
            "title": "Kejadian Medis",
            "description": "Pingsan di aula kampus",
            "category": "medical",
            "severity": "high",
            "latitude": -6.364,
            "longitude": 106.830,
            "location_source": "gps",
        },
    ).json()
    ticket_id = created["id"]

    # Pipeline summary after creation + background _enrich triage
    pipe_after_create = client.get(f"/api/incidents/{ticket_id}/pipeline")
    assert pipe_after_create.status_code == 200
    summary = pipe_after_create.json()
    assert summary["incident_id"] == ticket_id
    assert [s["stage"] for s in summary["stages"]] == [
        "acknowledged",
        "triaged",
        "broadcast",
        "offered",
        "accepted",
        "resolved",
    ]
    assert summary["stage_timestamps"]["acknowledged"]
    assert summary["stage_timestamps"]["triaged"]
    assert summary["is_accepted"] is False
    assert summary["is_terminal"] is False

    # Admin offers task -> Volunteer accepts -> Resolve
    admin_headers = {"Authorization": "Dev admin:admin-10"}
    vol_headers = {"Authorization": "Dev volunteer:vol-10"}
    offer_resp = client.post(
        f"/api/incidents/{ticket_id}/offer",
        headers=admin_headers,
        json={"volunteer_ref": "vol-10"},
    )
    assert offer_resp.status_code == 200

    accept_resp = client.post(
        f"/api/incidents/{ticket_id}/accept",
        headers=vol_headers,
        json={},
    )
    assert accept_resp.status_code == 200

    pipe_after_accept = client.get(f"/api/incidents/{ticket_id}/pipeline").json()
    assert pipe_after_accept["current_status"] == "accepted"
    assert pipe_after_accept["is_accepted"] is True
    assert pipe_after_accept["is_terminal"] is False
    assert pipe_after_accept["stage_timestamps"]["offered"]
    assert pipe_after_accept["stage_timestamps"]["accepted"]

    resolve_resp = client.post(
        f"/api/incidents/{ticket_id}/resolve",
        headers=admin_headers,
        json={"note": "Ditangani tim medis."},
    )
    assert resolve_resp.status_code == 200

    pipe_final = client.get(f"/api/incidents/{ticket_id}/pipeline").json()
    assert pipe_final["current_status"] == "resolved"
    assert pipe_final["active_stage"] == "resolved"
    assert pipe_final["is_accepted"] is True
    assert pipe_final["is_terminal"] is True
    assert pipe_final["stage_timestamps"]["resolved"]


def test_websocket_frames_carry_pipeline_summary_without_breaking_order():
    with client.websocket_connect("/ws/alerts") as ws:
        hello = ws.receive_json()
        resp = client.post(
            "/api/sos",
            json={"latitude": -6.365, "longitude": 106.831, "location_source": "manual"},
        )
        ack_frame = ws.receive_json()
        broadcast_frame = ws.receive_json()
        triaged_frame = ws.receive_json()

    assert hello["type"] == "hello"
    assert resp.status_code == 201
    assert ack_frame["type"] == "incident.sos"
    assert "acknowledged" in ack_frame["stage_timestamps"]
    assert broadcast_frame["type"] == "incident.broadcast"
    assert "broadcast" in broadcast_frame["stage_timestamps"]
    assert broadcast_frame["status"] == "broadcast"
    assert broadcast_frame["pipeline"]["active_stage"] == "broadcast"
    assert triaged_frame["type"] == "incident.ai_updated"
    assert "triaged" in triaged_frame["stage_timestamps"]


def test_canonical_accounts_pipeline_flow_and_alias_mapping():
    from pathlib import Path
    from backend.app.incident_workflow import resolve_pipeline_alias

    assert resolve_pipeline_alias("reported") == "acknowledged"
    assert resolve_pipeline_alias("dispatched") == "offered"
    assert resolve_pipeline_alias("on_scene") == "accepted"

    rep_tok = client.post(
        "/api/auth/login",
        json={"username_or_email": "wahibjosh", "password": "joshwahib"},
    ).json()["access_token"]
    vol_tok = client.post(
        "/api/auth/login",
        json={"username_or_email": "vol-ahmad", "password": "ahmadrelawan2026"},
    ).json()["access_token"]
    adm_tok = client.post(
        "/api/auth/login",
        json={"username_or_email": "The-Chosen-One", "password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")},
    ).json()["access_token"]

    rep_hdr = {"Authorization": f"Bearer {rep_tok}"}
    vol_hdr = {"Authorization": f"Bearer {vol_tok}"}
    adm_hdr = {"Authorization": f"Bearer {adm_tok}"}

    created = client.post(
        "/api/incidents",
        headers=rep_hdr,
        json={
            "title": "Kabel Terbuka",
            "description": "Ada kabel tegangan tinggi terkelupas.",
            "category": "fire",
            "severity": "high",
            "latitude": -6.3652,
            "longitude": 106.8312,
            "location_source": "gps",
        },
    )
    assert created.status_code == 201
    ticket_id = created.json()["id"]

    # Volunteer syncs REST tasks queue and sees incident once offered
    offer = client.post(
        f"/api/incidents/{ticket_id}/offer",
        headers=adm_hdr,
        json={"volunteer_ref": "usr_vol_ahmad"},
    )
    assert offer.status_code == 200

    tasks_resp = client.get("/api/volunteer/tasks?include_broadcast=true", headers=vol_hdr)
    assert tasks_resp.status_code == 200
    assert any(row["id"] == ticket_id for row in tasks_resp.json())

    # Accept & resolve produce monotonic non-decreasing timestamps
    assert client.post(f"/api/incidents/{ticket_id}/accept", headers=vol_hdr, json={}).status_code == 200
    assert client.post(
        f"/api/incidents/{ticket_id}/resolve",
        headers=adm_hdr,
        json={"note": "Selesai oleh tim siaga."},
    ).status_code == 200

    summary = client.get(f"/api/incidents/{ticket_id}/pipeline", headers=rep_hdr).json()
    stamps = summary["stage_timestamps"]
    assert stamps["acknowledged"] <= stamps["triaged"] <= stamps["offered"] <= stamps["accepted"] <= stamps["resolved"]
    assert summary["is_accepted"] is True
    assert summary["is_terminal"] is True

    # Cohesion ceiling (<= 350 LOC) across Bagian 10 workflow modules
    root = Path(__file__).resolve().parents[3]
    for mod_path in [
        root / "backend/app/incident_workflow.py",
        *(root / "backend/app/workflow").glob("*.py"),
    ]:
        loc = len(mod_path.read_text(encoding="utf-8").splitlines())
        assert loc <= 350, f"{mod_path} has {loc} LOC"

