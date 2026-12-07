"""Bagian 06 E2E verification: env overrides, Postgres parity, migrations, infra & dependency health."""

from __future__ import annotations

from datetime import datetime, timezone
import json
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main as app_main
from backend.app.config import Settings, get_settings
from backend.app.persistence.postgres_store import PostgresStateStore, _COLUMNS

ROOT = Path(__file__).resolve().parents[4]


class _PathRoutingProbeHandler(BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        routes = {
            "/nearest/v1/driving/": (200, {"code": "Ok", "waypoints": []}),
            "/health": (200, {"status": "ok", "loaded": ["qwen"]}),
            "/realms/commencys/.well-known/openid-configuration": (200, {"issuer": "http://127.0.0.1:8180/realms/commencys"}),
        }
        for prefix, (code, payload) in routes.items():
            if self.path.startswith(prefix):
                body = json.dumps(payload).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
        self.send_response(404)
        self.end_headers()

    def log_message(self, format: str, *args: object) -> None:
        return


class _FakeConn:
    def __init__(self, rows: list[dict[str, object]], extra_rows: list[dict[str, object]] | None = None) -> None:
        self.rows = rows
        self.extra_rows = extra_rows or []
        self.executed: list[tuple[str, object]] = []
        self._last: list[dict[str, object]] = []

    def cursor(self, row_factory: object = None) -> _FakeConn:
        return self

    def __enter__(self) -> _FakeConn:
        return self

    def __exit__(self, *_: object) -> None:
        return None

    def fetchall(self) -> list[dict[str, object]]:
        return self._last

    def execute(self, sql: str, params: object = None) -> None:
        self.executed.append((sql, params))
        if "SELECT id, extra_fields FROM public.incidents" in sql:
            self._last = self.extra_rows
        elif "FROM public.incidents" in sql:
            self._last = self.rows
        elif "FROM public.users" in sql:
            self._last = [{
                "id": "u1", "username": "josh", "display_name": "Josh", "password_hash": "h",
                "phone": "", "email": "wahibjosh@gmail.com", "role": "reporter", "verified": True,
                "bio": "", "instagram": "", "avatar_data": "", "is_dummy": False, "protected": True,
                "initial_lat": None, "initial_lng": None,
            }]
        elif "FROM public.user_presence" in sql:
            self._last = [{
                "user_id": "u1", "username": "josh", "display_name": "Josh", "role": "reporter",
                "latitude": -6.36, "longitude": 106.82, "accuracy_m": 5.0, "heading": 90.0,
                "speed_mps": 4.2, "incident_id": "INC-06", "client_surface": "flutter_app",
                "device_id": "dev-1", "location_source": "gps",
                "updated_at": datetime(2026, 11, 14, 10, 0, tzinfo=timezone.utc),
                "updated_epoch": 1763114400.0, "is_online": True,
            }]
        else:
            self._last = []

    def transaction(self) -> _FakeConn:
        return self


def test_settings_prioritizes_env_local_and_keeps_cors_safe(tmp_path: Path) -> None:
    env_main = tmp_path / ".env"
    env_local = tmp_path / ".env.local"
    env_main.write_text("POSTGRES_HOST=100.64.0.99\nSTATE_BACKEND=postgres\n", encoding="utf-8")
    env_local.write_text("POSTGRES_HOST=127.0.0.1\nSTATE_BACKEND=sqlite\n", encoding="utf-8")
    cfg = Settings(_env_file=(env_main, env_local))
    assert cfg.postgres_host == "127.0.0.1"
    assert cfg.resolved_state_backend == "sqlite"
    assert "*" not in cfg.resolved_cors_origins
    assert "http://127.0.0.1:8080" in cfg.resolved_cors_origins
    assert "http://127.0.0.1:1880" in cfg.resolved_cors_origins


def test_postgres_store_001_compat_extra_fields_and_aux_parity() -> None:
    ts = datetime(2026, 11, 14, 10, 0, tzinfo=timezone.utc)
    row = {col: None for col in _COLUMNS}
    row.update({
        "id": "INC-06", "title": "SOS", "description": "", "category": "sos", "severity": "critical",
        "accuracy_m": 8.0, "location_source": "gps", "reporter_ref": "u1", "urgency": "P1",
        "urgency_source": "sos", "status": "acknowledged", "latitude": -6.364, "longitude": 106.828,
        "needs_review": True, "created_at": ts,
    })
    conn = _FakeConn(
        [row],
        extra_rows=[{"id": "INC-06", "extra_fields": {"triage_status": "completed", "laya_advice": {"urgency": "P1"}}}],
    )
    store = PostgresStateStore("postgresql://fake", database=type("DB", (), {"connection": lambda self: conn, "status": lambda self: None})())
    incidents, _, _ = store.load()
    assert incidents["INC-06"]["triage_status"] == "completed"
    assert incidents["INC-06"]["laya_advice"] == {"urgency": "P1"}
    assert isinstance(incidents["INC-06"]["created_at"], str)
    assert store.load_users()[0]["email"] == "wahibjosh@gmail.com"
    presence = store.load_presence()[0]
    assert presence["is_online"] is True
    assert isinstance(presence["updated_at"], str)
    assert presence["heading"] == 90.0 and presence["device_id"] == "dev-1"
    store.commit_change("INC-06", incidents["INC-06"], {"incident_id": "INC-06", "actor": "u1", "action": "create", "at": ts.isoformat(), "detail": {}})
    sqls = "\n".join(s for s, _ in conn.executed)
    assert "SAVEPOINT sp_commencys_extra" in sqls and "extra_fields = %s::jsonb" in sqls


def test_migration_002_and_compose_realm_infra_invariants() -> None:
    sql_002 = (ROOT / "backend/migrations/002_integration_extensions.sql").read_text(encoding="utf-8")
    compose_txt = (ROOT / "compose.yaml").read_text(encoding="utf-8")
    assert "ADD COLUMN IF NOT EXISTS extra_fields JSONB" in sql_002
    assert "CREATE TABLE IF NOT EXISTS public.users" in sql_002
    assert "CREATE TABLE IF NOT EXISTS public.user_presence" in sql_002
    assert "keycloak" not in compose_txt.lower() and "mailpit" not in compose_txt.lower()
    assert "apply_migrations.py" in compose_txt


def test_health_endpoints_and_dependencies_non_blocking(monkeypatch) -> None:
    server = HTTPServer(("127.0.0.1", 0), _PathRoutingProbeHandler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    port = server.server_address[1]
    try:
        monkeypatch.setenv("OSRM_BASE_URL", f"http://127.0.0.1:{port}")
        monkeypatch.setenv("LAYA_BASE_URL", f"http://127.0.0.1:{port}")
        get_settings.cache_clear()
        with TestClient(app_main.app) as client:
            t0 = time.perf_counter()
            deps = client.get("/api/health/dependencies")
            assert time.perf_counter() - t0 < 4.5
            assert client.get("/health").json() == {"status": "ok", "service": "commencys-mvp"}
            assert deps.status_code == 200
            d = deps.json()["dependencies"]
            assert d["osrm"]["reachable"] is True and d["laya"]["reachable"] is True
            assert "keycloak" not in d and "mailpit" not in d
            assert d["media_service"]["writable"] is True
    finally:
        server.shutdown()
        get_settings.cache_clear()
