from __future__ import annotations

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import threading
from typing import Any, Callable

import pytest

from backend.app import admin_control, config, main, presence_service, security_guards


class FakeResult:
    def fetchone(self) -> tuple[int]:
        return (1,)


class FakePgCursor:
    def __init__(self, conn: FakePgConnection) -> None:
        self._conn = conn
        self._rows: list[dict[str, Any]] = []

    def __enter__(self) -> FakePgCursor:
        return self

    def __exit__(self, *_: Any) -> bool:
        return False

    def execute(self, sql: str, params: Any = None) -> FakePgCursor:
        self._conn.executed.append((sql, params))
        if self._conn.fail_on_fragment and self._conn.fail_on_fragment in sql:
            raise RuntimeError(f"Simulated PostgreSQL error on {self._conn.fail_on_fragment}")
        if "FROM public.incidents" in sql:
            self._rows = list(self._conn.incidents_rows)
        elif "FROM public.audit_log" in sql:
            self._rows = list(self._conn.audit_rows)
        elif "FROM public.sos_idempotency" in sql:
            self._rows = list(self._conn.idempotency_rows)
        elif "FROM public.assignment_offers" in sql:
            self._rows = list(self._conn.offers_rows)
        elif "FROM public.users" in sql:
            self._rows = list(self._conn.users_rows)
        elif "FROM public.user_presence" in sql:
            self._rows = list(self._conn.presence_rows)
        elif "FROM public.reported_accounts" in sql:
            self._rows = list(self._conn.reported_rows)
        else:
            self._rows = []
        return self

    def fetchall(self) -> list[dict[str, Any]]:
        return list(self._rows)


class FakePgTransaction:
    def __enter__(self) -> FakePgTransaction:
        return self

    def __exit__(self, *_: Any) -> bool:
        return False


class FakePgConnection:
    """In-memory mock psycopg connection supporting 001 20-col & 002 aux/extra_fields parity."""

    def __init__(
        self,
        *,
        incidents_rows: list[dict[str, Any]] | None = None,
        audit_rows: list[dict[str, Any]] | None = None,
        idempotency_rows: list[dict[str, Any]] | None = None,
        offers_rows: list[dict[str, Any]] | None = None,
        users_rows: list[dict[str, Any]] | None = None,
        presence_rows: list[dict[str, Any]] | None = None,
        reported_rows: list[dict[str, Any]] | None = None,
        fail_on_fragment: str | None = None,
    ) -> None:
        self.incidents_rows = incidents_rows or []
        self.audit_rows = audit_rows or []
        self.idempotency_rows = idempotency_rows or []
        self.offers_rows = offers_rows or []
        self.users_rows = users_rows or []
        self.presence_rows = presence_rows or []
        self.reported_rows = reported_rows or []
        self.fail_on_fragment = fail_on_fragment
        self.executed: list[tuple[str, Any]] = []

    def cursor(self) -> FakePgCursor:
        return FakePgCursor(self)

    def transaction(self) -> FakePgTransaction:
        return FakePgTransaction()

    def execute(self, sql: str, params: Any = None) -> FakeResult:
        self.executed.append((sql, params))
        if self.fail_on_fragment and self.fail_on_fragment in sql:
            raise RuntimeError(f"Simulated PostgreSQL error on {self.fail_on_fragment}")
        return FakeResult()

    def __enter__(self) -> FakePgConnection:
        return self

    def __exit__(self, *_: Any) -> bool:
        return False


class FakeDbWrapper:
    def __init__(self, conn: FakePgConnection) -> None:
        self._conn = conn

    def connection(self) -> FakePgConnection:
        return self._conn

    def status(self) -> None:
        return None


@pytest.fixture()
def isolated_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """Isolate SQLite state, media, settings cache, AdminControl, rate limiter & presence."""
    db_path = tmp_path / "integrate06_state.sqlite3"
    monkeypatch.setenv("STATE_BACKEND", "sqlite")
    monkeypatch.setenv("STATE_PATH", str(db_path))
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    monkeypatch.setenv("OSRM_BASE_URL", "")
    monkeypatch.setenv("LAYA_BASE_URL", "")
    monkeypatch.setenv("KEYCLOAK_BASE_URL", "")
    monkeypatch.setenv("MAILPIT_URL", "")
    monkeypatch.setenv("STRICT_ADMIN_AUTH", "false")
    config.get_settings.cache_clear()
    admin_control.admin_control.reset()
    security_guards.rate_limiter.reset()
    presence_service.presence_service._last_broadcast_epoch.clear()
    main.configure_state_store(db_path)
    yield db_path
    admin_control.admin_control.reset()
    config.get_settings.cache_clear()


def start_ephemeral_probe_server(
    handler_fn: Callable[[str], tuple[int, dict[str, Any]]] | None = None,
) -> tuple[ThreadingHTTPServer, str]:
    """Start a non-blocking local 127.0.0.1 HTTP server returning probe responses."""

    class _ProbeHandler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802
            status_code, payload = (
                handler_fn(self.path)
                if handler_fn is not None
                else (200, {"code": "Ok", "status": "ok"})
            )
            encoded = json.dumps(payload).encode("utf-8")
            self.send_response(status_code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)

        def log_message(self, format: str, *args: Any) -> None:
            return

    server = ThreadingHTTPServer(("127.0.0.1", 0), _ProbeHandler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, f"http://127.0.0.1:{server.server_address[1]}"
