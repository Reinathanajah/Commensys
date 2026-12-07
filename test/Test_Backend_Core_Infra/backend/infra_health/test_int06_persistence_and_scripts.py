"""INT-06 hardening regression tests: timestamp normalization, close(), security audit persistence, and scripts."""

from __future__ import annotations

from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import threading

from backend.app import audit as audit_service
from backend.app.config import Settings
from backend.app.persistence import db as db_mod
from backend.app.persistence import health_probes
from backend.app.persistence.postgres import aux_moderation_audit as postgres_ext
from backend.app.persistence.postgres_store import PostgresStateStore, _COLUMNS
from backend.app.persistence.storage import SQLiteStateStore

ROOT = Path(__file__).resolve().parents[4]


class _UndefinedTableError(Exception):
    sqlstate = "42P01"


class _FakeTxConn:
    def __init__(self, *, fail_reported: bool = False) -> None:
        self.fail_reported = fail_reported
        self.calls: list[tuple[str, object]] = []
        self._rows: list[dict[str, object]] = []

    def cursor(self) -> _FakeTxConn:
        return self

    def __enter__(self) -> _FakeTxConn:
        return self

    def __exit__(self, *_: object) -> None:
        return None

    def transaction(self) -> _FakeTxConn:
        return self

    def fetchall(self) -> list[dict[str, object]]:
        return self._rows

    def execute(self, sql: str, params: object = None) -> _FakeTxConn:
        self.calls.append((sql, params))
        if "FROM public.reported_accounts" in sql and self.fail_reported:
            raise _UndefinedTableError("relation public.reported_accounts does not exist")
        if "FROM public.incidents" in sql and "extra_fields" not in sql:
            row = {c: None for c in _COLUMNS}
            row.update({
                "id": "T-1", "title": "Flood", "category": "flood", "severity": "high",
                "location_source": "gps", "reporter_ref": "r1", "urgency": "P2",
                "urgency_source": "ai", "status": "acknowledged", "latitude": -6.36, "longitude": 106.82,
                "created_at": datetime(2026, 11, 14, 9, 0, tzinfo=timezone.utc),
                "resolved_at": datetime(2026, 11, 14, 10, 0, tzinfo=timezone.utc),
            })
            self._rows = [row]
        elif "FROM public.audit_log" in sql:
            self._rows = [{"seq": 1, "incident_id": "T-1", "actor": "r1", "action": "create", "model_version": None, "detail": {}, "at": datetime(2026, 11, 14, 9, 0, tzinfo=timezone.utc)}]
        elif "FROM public.assignment_offers" in sql:
            self._rows = [{"id": "O-1", "incident_id": "T-1", "volunteer_ref": "v1", "offered_by": "a1", "status": "offered", "offered_at": datetime(2026, 11, 14, 9, 5, tzinfo=timezone.utc), "responded_at": None, "response_note": None}]
        else:
            self._rows = []
        return self


def test_postgres_load_normalizes_timestamptz_and_guards_001_reported_accounts() -> None:
    conn = _FakeTxConn(fail_reported=True)
    store = PostgresStateStore("postgresql://fake", database=type("DB", (), {"connection": lambda self: conn})())
    incidents, audit, _ = store.load()
    assert isinstance(incidents["T-1"]["created_at"], str)
    assert isinstance(incidents["T-1"]["resolved_at"], str)
    assert isinstance(audit[0]["at"], str)
    assert isinstance(incidents["T-1"]["offers"][0]["offered_at"], str)
    assert store.load_reported_accounts() == []

    # Empty reviewed_at and target_user_id must coerce to None before SQL
    conn2 = _FakeTxConn()
    postgres_ext.pg_upsert_reported_account(conn2, {
        "id": "REP-NULL", "reporter_user_id": "u1", "target_identifier": "bad",
        "target_user_id": "", "reason": "abuse", "status": "Pending",
        "created_at": "2026-11-14T10:00:00Z", "reviewed_at": "",
    })
    _, params = conn2.calls[-1]
    assert params[1] is None and params[10] is None and params[11] is False and params[12] == "[]"


def test_sqlite_telemetry_close_and_security_audit_persistence(tmp_path: Path) -> None:
    db_path = tmp_path / "int06_state.sqlite3"
    store = SQLiteStateStore(db_path)
    try:
        conn = store._connect()
        assert conn.execute("PRAGMA busy_timeout").fetchone()[0] == 5000
        store.upsert_presence({
            "user_id": "v1", "username": "ahmad", "display_name": "Ahmad", "role": "volunteer",
            "latitude": -6.36, "longitude": 106.82, "accuracy_m": 4.0, "heading": 120.5,
            "speed_mps": 6.4, "incident_id": "INC-99", "client_surface": "android_widget",
            "device_id": "pixel-8", "location_source": "gps",
            "updated_at": "2026-11-14T10:00:00Z", "updated_epoch": 1763114400.0, "is_online": True,
        })
        loaded_p = store.load_presence()
        assert loaded_p[0]["heading"] == 120.5 and loaded_p[0]["device_id"] == "pixel-8"

        audit_service.clear_security_events()
        audit_service.bind_security_audit_store(store)
        ev = audit_service.record_security_event(actor="admin:budi", action="flow_edit", detail={"v": 2})
        assert len(store.load_security_audit()) == 1
        audit_service.clear_security_events()
        audit_service.bind_security_audit_store(store)
        assert audit_service.verify_security_chain() is True
        assert audit_service.list_combined_audit([])[0]["entry_hash"] == ev["entry_hash"]
    finally:
        audit_service.bind_security_audit_store(None)
        audit_service.clear_security_events()
        store.close()
        assert store._connection is None


def test_db_uses_build_effective_database_url_and_http_probe_rejects_404(monkeypatch, tmp_path: Path) -> None:
    seen: list[str] = []
    monkeypatch.setattr(db_mod, "build_effective_database_url", lambda raw, env=None: (seen.append(raw), raw)[1])
    cfg = Settings(postgres_app_password="dev-only-password")
    db = db_mod.Database(cfg)
    db.open()
    db.close()
    assert len(seen) == 1

    class _404Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            self.send_response(404)
            self.end_headers()
        def log_message(self, *args: object) -> None:
            return

    srv = HTTPServer(("127.0.0.1", 0), _404Handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        import asyncio
        res = asyncio.run(health_probes._probe_http(f"http://127.0.0.1:{srv.server_address[1]}", "/missing"))
        assert res["reachable"] is False and res["status_code"] == 404
    finally:
        srv.shutdown()

    media_res = health_probes._check_media_dir(tmp_path / "media")
    assert media_res["writable"] is True and not list((tmp_path / "media").glob(".healthcheck*"))


def test_int06_scripts_and_migration_contracts() -> None:
    assert (ROOT / "backend/scripts/apply_migrations.py").is_file()
    sql_002 = (ROOT / "backend/migrations/002_integration_extensions.sql").read_text(encoding="utf-8")
    assert "GRANT SELECT, INSERT ON public.security_audit_log TO commencys_app;" in sql_002
    assert "REVOKE UPDATE, DELETE ON public.security_audit_log FROM commencys_app;" in sql_002
    bat = (ROOT / "start_all_three_ports.bat").read_text(encoding="utf-8")
    sh = (ROOT / "start_all_three_ports.sh").read_text(encoding="utf-8")
    assert "Node-RED Port" not in bat and "Node-RED Port" not in sh
    assert "/health" in bat and "/health" in sh
