"""Shared fixtures and bounded network helpers for Integrate_08 backend suites."""

from __future__ import annotations
import os

from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import threading
import time
from typing import Any, Callable

from fastapi.testclient import TestClient
import pytest

from backend.app import admin_control, config, main, security_guards
from backend.app import audit as audit_service


CANONICAL_USERS: dict[str, tuple[str, str]] = {
    "reporter": ("wahibjosh@gmail.com", "joshwahib"),
    "volunteer": ("ahmad@commensys.local", "ahmadrelawan2026"),
    "admin": ("The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")),
}


@pytest.fixture()
def isolated_08_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """Isolate SQLite state, security counters, rate limiter, audit events, and admin flows."""
    db_path = tmp_path / "commensys_integrate_08.db"
    monkeypatch.setenv("COMMENSYS_DB_PATH", str(db_path))
    monkeypatch.delenv("COMMENSYS_STRICT_ADMIN_AUTH", raising=False)
    monkeypatch.delenv("LAYA_ENABLED", raising=False)
    config.get_settings.cache_clear()
    main.configure_state_store(db_path)
    admin_control.admin_control.reset()
    security_guards.rate_limiter.reset()
    security_guards.security_telemetry.reset()
    audit_service.clear_security_events()
    yield db_path
    admin_control.admin_control.reset()
    security_guards.rate_limiter.reset()
    security_guards.security_telemetry.reset()
    audit_service.clear_security_events()
    config.get_settings.cache_clear()


@pytest.fixture()
def client(isolated_08_env: Path) -> TestClient:
    """Provide a FastAPI TestClient wired to the isolated Integrate_08 environment."""
    with TestClient(main.app) as tc:
        yield tc


def login_as(client: TestClient, role: str) -> dict[str, Any]:
    """Authenticate one canonical user via /api/auth/login."""
    identifier, password = CANONICAL_USERS[role]
    resp = client.post(
        "/api/auth/login",
        json={"username_or_email": identifier, "password": password},
    )
    assert resp.status_code == 200, f"Login failed for {role}: {resp.status_code} {resp.text}"
    return resp.json()


def auth_headers(token: str, *, extra: dict[str, str] | None = None) -> dict[str, str]:
    """Build Bearer authorization headers."""
    headers = {"Authorization": f"Bearer {token}"}
    if extra:
        headers.update(extra)
    return headers


def issue_admin_jit(client: TestClient, admin_token: str, password: str = os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")) -> str:
    """Elevate an authenticated admin to a single-use JIT token."""
    resp = client.post(
        "/api/auth/jit",
        headers=auth_headers(admin_token),
        json={"password": password},
    )
    assert resp.status_code == 200, f"JIT issue failed: {resp.status_code} {resp.text}"
    jit_token = resp.json()["jit_token"]
    assert isinstance(jit_token, str) and len(jit_token) > 10
    return jit_token


def start_ephemeral_http_server(
    handler_factory: Callable[[], type[BaseHTTPRequestHandler]],
) -> tuple[HTTPServer, str, threading.Thread]:
    """Launch a single-daemon-thread loopback HTTPServer on an ephemeral port."""
    server = HTTPServer(("127.0.0.1", 0), handler_factory())
    host, port = server.server_address
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, f"http://{host}:{port}", thread


def stop_ephemeral_http_server(server: HTTPServer, thread: threading.Thread) -> None:
    """Cleanly stop and join an ephemeral HTTPServer without blocking."""
    server.shutdown()
    server.server_close()
    thread.join(timeout=2.0)


def make_json_health_handler(payload: dict[str, Any] | None = None) -> type[BaseHTTPRequestHandler]:
    """Create a silent loopback handler returning JSON 200 on GET /health."""
    body = json.dumps(payload or {"status": "ok", "service": "laya-mock"}).encode("utf-8")

    class _HealthHandler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802
            if self.path.startswith("/health"):
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            self.send_response(404)
            self.end_headers()

        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            return

    return _HealthHandler


def recv_ws_until_type(
    ws: Any,
    target_type: str,
    *,
    timeout_seconds: float = 2.0,
    max_frames: int = 8,
) -> dict[str, Any]:
    """Read WebSocket frames with a strict wall-clock timeout so tests never hang."""
    deadline = time.monotonic() + timeout_seconds
    with ThreadPoolExecutor(max_workers=1) as pool:
        for _ in range(max_frames):
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            fut = pool.submit(ws.receive_json)
            frame = fut.result(timeout=remaining)
            if isinstance(frame, dict) and frame.get("type") == target_type:
                return frame
    raise AssertionError(f"Timed out waiting for WebSocket frame type='{target_type}'")
