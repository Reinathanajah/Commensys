"""Functional tests for remote control, live VS-01/02/03 graph, Laya probe anti-SSRF, & audit chain/export."""

from __future__ import annotations

import csv
import io
import json

from fastapi.testclient import TestClient

from backend.app import admin_control
from backend.app import audit as audit_service
from .conftest import (
    auth_headers,
    issue_admin_jit,
    login_as,
    make_json_health_handler,
    recv_ws_until_type,
    start_ephemeral_http_server,
    stop_ephemeral_http_server,
)


def _create_vs01_incident_and_vs03_volunteer_accept(client: TestClient) -> tuple[str, dict]:
    """Execute VS-01 incident submit + VS-03 volunteer accept and return (ticket_id, admin_session)."""
    reporter = login_as(client, "reporter")
    volunteer = login_as(client, "volunteer")
    admin = login_as(client, "admin")

    inc_resp = client.post(
        "/api/incidents",
        headers=auth_headers(reporter["access_token"]),
        json={
            "title": "Korsleting gardu listrik lab kimia",
            "category": "fire",
            "description": "Korsleting gardu listrik dekat laboratorium kimia",
            "latitude": -6.3625,
            "longitude": 106.8249,
            "location_source": "gps",
            "accuracy_m": 8.5,
        },
    )
    assert inc_resp.status_code in {200, 201}, inc_resp.text
    ticket_id = inc_resp.json()["id"]

    # VS-03 volunteer accepts task
    acc_resp = client.post(
        f"/api/incidents/{ticket_id}/accept",
        headers=auth_headers(volunteer["access_token"]),
        json={"note": "Meluncur ke titik gardu"},
    )
    assert acc_resp.status_code == 200, acc_resp.text
    return ticket_id, admin


def test_live_topology_graph_reflects_vs01_vs03_vs02_entities(client: TestClient) -> None:
    """/api/admin/graph exposes infra gateway, Laya triage node, Reporter, Volunteer, & Incident links."""
    ticket_id, admin = _create_vs01_incident_and_vs03_volunteer_accept(client)

    # Non-admin blocked from topology
    reporter = login_as(client, "reporter")
    assert client.get("/api/admin/graph", headers=auth_headers(reporter["access_token"])).status_code == 403

    graph_resp = client.get("/api/admin/graph", headers=auth_headers(admin["access_token"]))
    assert graph_resp.status_code == 200
    graph = graph_resp.json()

    node_ids = {node["id"] for node in graph["nodes"]}
    assert "model:laya" in node_ids
    assert "gateway:admin" in node_ids
    assert f"incident:{ticket_id}" in node_ids

    edge_relations = {(edge["from"], edge["relation"], edge["to"]) for edge in graph["edges"]}
    assert any(rel == "SUBMITTED" and tgt == f"incident:{ticket_id}" for _, rel, tgt in edge_relations)
    assert any(src == f"incident:{ticket_id}" and rel == "ACCEPTED_BY" for src, rel, _ in edge_relations)
    assert (f"incident:{ticket_id}", "TRIAGED_BY_LAYA", "model:laya") in edge_relations
    assert ("gateway:admin", "CONTROLS_LAYA", "model:laya") in edge_relations
    assert graph["summary"]["incidents"] >= 1


def test_laya_probe_blocks_ssrf_and_probes_live_loopback_and_closed_ports(client: TestClient) -> None:
    """Laya probe blocks cloud metadata 169.254.169.254 / private IPs (400) and measures real loopback /health."""
    admin = login_as(client, "admin")
    hdrs = auth_headers(admin["access_token"])

    # Cloud metadata SSRF -> 400
    for unsafe_url in (
        "http://169.254.169.254/latest/meta-data/",
        "file:///etc/passwd",
        "http://metadata.google.internal/",
    ):
        r_ssrf = client.post("/api/admin/laya/probe", headers=hdrs, json={"url": unsafe_url})
        assert r_ssrf.status_code == 400, f"SSRF not blocked for {unsafe_url}: {r_ssrf.status_code}"

    # Ephemeral live Laya mock on loopback -> reachable True
    srv, laya_url, thread = start_ephemeral_http_server(lambda: make_json_health_handler({"status": "healthy"}))
    try:
        r_up = client.post("/api/admin/laya/probe", headers=hdrs, json={"url": laya_url})
        assert r_up.status_code == 200
        body_up = r_up.json()
        assert body_up["reachable"] is True
        assert body_up["status_code"] == 200
        assert body_up["latency_ms"] >= 0
    finally:
        stop_ephemeral_http_server(srv, thread)

    # Same URL now closed -> reachable False
    r_down = client.post("/api/admin/laya/probe", headers=hdrs, json={"url": laya_url})
    assert r_down.status_code == 200
    assert r_down.json()["reachable"] is False


def test_remote_control_strict_admin_freeze_and_ws_broadcasts(client: TestClient) -> None:
    """Remote control & flow updates require JIT, toggle strict_admin_auth/remote_freeze, and broadcast WS frames."""
    admin = login_as(client, "admin")
    admin_hdrs = auth_headers(admin["access_token"])

    # Missing JIT -> 403
    assert (
        client.post(
            "/api/admin/remote/control",
            headers=admin_hdrs,
            json={"command": "enable_strict_admin", "note": "Audit drill"},
        ).status_code
        == 403
    )

    with client.websocket_connect("/ws/alerts", headers={"Origin": "http://127.0.0.1:1880"}) as ws:
        hello = ws.receive_json()
        assert hello["type"] == "hello"

        # 1) Enable strict_admin_auth via JIT
        jit_1 = issue_admin_jit(client, admin["access_token"])
        ctrl_strict = client.post(
            "/api/admin/remote/control",
            headers=auth_headers(admin["access_token"], extra={"X-JIT-Token": jit_1}),
            json={"command": "enable_strict_admin", "note": "Enable strict drill"},
        )
        assert ctrl_strict.status_code == 200, ctrl_strict.text
        assert ctrl_strict.json()["flows"]["policy"]["strict_admin_auth"] is True
        ws_ctrl_frame = recv_ws_until_type(ws, "admin.remote_control")
        assert ws_ctrl_frame["command"] == "enable_strict_admin"

        # 2) Freeze telemetry/triage & verify status reflects both flags
        jit_2 = issue_admin_jit(client, admin["access_token"])
        ctrl_freeze = client.post(
            "/api/admin/remote/control",
            headers=auth_headers(admin["access_token"], extra={"X-JIT-Token": jit_2}),
            json={"command": "freeze", "note": "Lockdown check"},
        )
        assert ctrl_freeze.status_code == 200, ctrl_freeze.text
        status_now = client.get("/api/admin/security/status", headers=admin_hdrs).json()
        assert status_now["strict_admin_auth"] is True
        assert status_now["remote_freeze"] is True

        # While frozen, public incident creation returns 503 while admin unfreeze continues working
        frozen_post = client.post("/api/incidents", headers=admin_hdrs, json={"description": "blocked while frozen"})
        assert frozen_post.status_code == 503

        # 3) Update flows directly & verify admin.graph_updated WS frame + unfreeze
        jit_3 = issue_admin_jit(client, admin["access_token"])
        flow_resp = client.post(
            "/api/admin/graph/flows",
            headers=auth_headers(admin["access_token"], extra={"X-JIT-Token": jit_3}),
            json={"laya_enabled": True, "laya_timeout_s": 5.0, "remote_freeze": False, "strict_admin_auth": False},
        )
        assert flow_resp.status_code == 200, flow_resp.text
        assert flow_resp.json()["policy"]["laya_timeout_s"] == 5.0
        ws_graph_frame = recv_ws_until_type(ws, "admin.graph_updated")
        assert isinstance(ws_graph_frame.get("updated_at"), str)

    # Confirm default flows restored cleanly at test end via reset
    admin_control.admin_control.reset()


def test_audit_query_hash_chain_tamper_detection_and_csv_formula_export(client: TestClient) -> None:
    """Audit query supports multi-filters, detects SHA-256 chain tampering, & neutralizes CSV formulas."""
    ticket_id, admin = _create_vs01_incident_and_vs03_volunteer_accept(client)
    hdrs = auth_headers(admin["access_token"])

    # Record a security event containing CSV formula injection payload in actor/detail
    audit_service.record_security_event(
        actor="=cmd|'/C calc'!A0",
        action="csv_probe_event",
        detail={"formula": "+SUM(1,1)", "note": "@alert(1)", "dash": "-2+3"},
        incident_id=ticket_id,
        ip="127.0.0.1",
        fingerprint="fp-test",
        surface="admin_security",
    )

    # Anonymous /api/audit/query rejected cleanly; verified admin allowed with source & actor aliases
    assert client.get("/api/audit/query").status_code == 401
    sec_q = client.get("/api/audit/query?source=security&actor=SECURITY&limit=50", headers=hdrs)
    assert sec_q.status_code == 200
    assert any(item.get("action") == "csv_probe_event" for item in sec_q.json()["items"])

    # Privileged export enforces JIT
    assert client.get("/api/audit/export?mode=privileged", headers=hdrs).status_code == 403
    jit_exp = issue_admin_jit(client, admin["access_token"])
    assert client.get("/api/audit/export?mode=privileged", headers={**hdrs, "X-JIT-Token": jit_exp}).status_code == 200

    # Flexible query by incident_id + surface + q
    q_resp = client.get(
        f"/api/audit/query?incident_id={ticket_id}&limit=50&offset=0",
        headers=hdrs,
    )
    assert q_resp.status_code == 200
    q_data = q_resp.json()
    assert q_data["chain_valid"] is True
    assert q_data["total"] >= 2
    assert any(item.get("action") == "csv_probe_event" for item in q_data["items"])

    # JSONL export
    jsonl_resp = client.get(f"/api/audit/export?fmt=jsonl&incident_id={ticket_id}", headers=hdrs)
    assert jsonl_resp.status_code == 200
    lines = [json.loads(line) for line in jsonl_resp.text.strip().splitlines() if line.strip()]
    assert len(lines) >= 2

    # CSV export must escape leading `=`, `+`, `-`, `@` with leading apostrophe
    csv_resp = client.get("/api/audit/export?fmt=csv&action=csv_probe_event", headers=hdrs)
    assert csv_resp.status_code == 200
    rows = list(csv.DictReader(io.StringIO(csv_resp.text)))
    assert len(rows) == 1
    assert rows[0]["actor"].startswith("'=")
    assert audit_service.sanitize_csv_cell("+10") == "'+10"
    assert audit_service.sanitize_csv_cell("@evil") == "'@evil"

    # Mutate an internal security audit entry -> verify_security_chain & /api/audit/query flag chain_valid=False
    events = audit_service._SECURITY_AUDIT_EVENTS
    assert len(events) >= 1
    original_action = events[-1]["action"]
    events[-1]["action"] = "tampered_action"
    assert audit_service.verify_security_chain() is False
    tampered_query = client.get("/api/audit/query", headers=hdrs).json()
    assert tampered_query["chain_valid"] is False
    # Restore so fixture teardown starts cleanly
    events[-1]["action"] = original_action
    assert audit_service.verify_security_chain() is True

    # Security audit hash-chain survives store reload
    store_ref = audit_service.hash_chain._AUDIT_STORE_REF
    assert store_ref is not None
    persisted = store_ref.load_security_audit()
    assert len(persisted) >= 1
    assert persisted[-1].get("entry_hash") == events[-1].get("entry_hash")
    audit_service.bind_security_audit_store(store_ref)
    assert audit_service.verify_security_chain() is True

    # 7-day Log Activity archival & JSON dump cataloging + Backend JSON/CSV export configuration
    from datetime import datetime, timedelta, timezone
    from backend.app.config import get_settings

    old_at = (datetime.now(timezone.utc) - timedelta(days=8)).isoformat().replace("+00:00", "Z")
    fresh_at = (datetime.now(timezone.utc) - timedelta(days=2)).isoformat().replace("+00:00", "Z")
    sample_logs = [
        {"seq": 9001, "incident_id": ticket_id, "actor": "wahibjosh", "action": "SOS_DIAJUKAN", "at": old_at, "detail": {"note": "8d old"}},
        {"seq": 9002, "incident_id": ticket_id, "actor": "OPERATOR", "action": "STATUS_MANUAL", "at": fresh_at, "detail": {"note": "2d fresh"}},
    ]
    arch_dir = get_settings().resolved_audit_archive_dir
    first_run = audit_service.archive_expired_audit_logs(sample_logs, archive_dir=arch_dir, retention_days=7.0)
    assert first_run["archived_count"] == 1
    assert first_run["catalog_batches"] == 1
    assert first_run["archive_id"] is not None
    dumped = audit_service.read_audit_archive_dump(arch_dir, first_run["archive_id"])
    assert dumped is not None and dumped["entry_count"] == 1
    assert dumped["entries"][0]["seq"] == 9001

    # Re-running archival check is idempotent (no duplicate dump)
    second_run = audit_service.archive_expired_audit_logs(sample_logs, archive_dir=arch_dir, retention_days=7.0)
    assert second_run["archived_count"] == 0
    assert second_run["catalog_batches"] == 1

    # /api/audit/archives & /api/audit/export?fmt=json enforce verified admin & include catalog metadata
    assert client.get("/api/audit/archives").status_code == 401
    archives_resp = client.get("/api/audit/archives?check=false", headers=hdrs)
    assert archives_resp.status_code == 200
    assert archives_resp.json()["catalog_batches"] == 1
    assert client.get(f"/api/audit/archives/{first_run['archive_id']}", headers=hdrs).status_code == 200
    assert client.get("/api/audit/archives/missing_id", headers=hdrs).status_code == 404

    json_exp = client.get(f"/api/audit/export?fmt=json&incident_id={ticket_id}", headers=hdrs)
    assert json_exp.status_code == 200
    assert int(json_exp.headers.get("x-audit-archive-batches", "0")) >= 1
    exp_doc = json_exp.json()
    assert exp_doc["retention_days"] == 7
    assert exp_doc["chain_valid"] is True
    assert isinstance(exp_doc["items"], list) and len(exp_doc["items"]) >= 2
