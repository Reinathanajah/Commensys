from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import threading
from typing import Any, Callable

import pytest
from fastapi.testclient import TestClient

from backend.app import admin_control, config, main, presence_service, security_guards


@pytest.fixture()
def isolated_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """Isolate SQLite state, media, settings cache, AdminControl, rate limiter & presence."""
    db_path = tmp_path / "integrate05_state.sqlite3"
    monkeypatch.setenv("STATE_BACKEND", "sqlite")
    monkeypatch.setenv("STATE_PATH", str(db_path))
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    monkeypatch.setenv("OSRM_BASE_URL", "")
    monkeypatch.setenv("LAYA_BASE_URL", "")
    monkeypatch.setenv("LAYA_API_KEY", "")
    monkeypatch.setenv("HITL_BLOCK_OFFER_WHILE_PENDING", "false")
    monkeypatch.setenv("STRICT_ADMIN_AUTH", "false")
    config.get_settings.cache_clear()
    admin_control.admin_control.reset()
    security_guards.rate_limiter.reset()
    presence_service.presence_service._last_broadcast_epoch.clear()
    main.configure_state_store(db_path)
    yield db_path
    admin_control.admin_control.reset()
    config.get_settings.cache_clear()


def login(client: TestClient, username_or_email: str, password: str) -> tuple[str, str]:
    resp = client.post(
        "/api/auth/login",
        json={"username_or_email": username_or_email, "password": password},
    )
    assert resp.status_code == 200, f"Login failed for {username_or_email}: {resp.text}"
    body = resp.json()
    return body["access_token"], body["user"]["id"]


def auth_hdr(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def recv_json_bounded(ws: Any, timeout_s: float = 2.0) -> dict[str, Any]:
    """Read one WebSocket JSON frame with a hard timeout without blocking on shutdown."""
    pool = ThreadPoolExecutor(max_workers=1)
    future = pool.submit(ws.receive_json)
    try:
        return future.result(timeout=timeout_s)
    finally:
        pool.shutdown(wait=False, cancel_futures=True)


def recv_until_bounded(
    ws: Any,
    expected_type: str,
    *,
    predicate: Callable[[dict[str, Any]], bool] | None = None,
    max_frames: int = 20,
    timeout_s: float = 2.5,
) -> dict[str, Any]:
    """Consume up to max_frames WebSocket messages until expected_type (+ predicate) matches."""
    for _ in range(max_frames):
        frame = recv_json_bounded(ws, timeout_s=timeout_s)
        if frame.get("type") == expected_type and (predicate is None or predicate(frame)):
            return frame
    raise AssertionError(
        f"Expected WS frame '{expected_type}' not received within {max_frames} frames"
    )


def assert_systemone_request(path: str, body: dict[str, Any]) -> None:
    """Assert outgoing payload follows Laya v0.5 /v1/systemone contract."""
    assert path == "/v1/systemone", f"Unexpected Laya path: {path}"
    assert isinstance(body.get("state"), str) and body["state"].strip()
    questions = body.get("questions") or {}
    cat_q = questions.get("category") or {}
    assert isinstance(cat_q.get("criteria"), dict) and len(cat_q["criteria"]) >= 5


def make_systemone_response(
    choice: str,
    *,
    confidence: float = 0.94,
    rationale: str = "Laya AI analysis completed.",
    routing_model: str = "gemma-4-31b-it",
    truncated: bool = False,
) -> dict[str, Any]:
    """Build authentic Laya /v1/systemone JSON response."""
    clipped = max(0.0, min(1.0, float(confidence)))
    return {
        "answers": {
            "category": {
                "choice": choice,
                "confidence": confidence,
                "probabilities": {choice: clipped, "other": round(max(0.0, 1.0 - clipped), 4)},
                "rationale": rationale,
            }
        },
        "routing": {"model": routing_model},
        "usage": {"prompt_tokens": 110, "completion_tokens": 32},
        "truncated": truncated,
    }


def start_mock_laya_server(
    handler_fn: Callable[[str, dict[str, Any], dict[str, str]], tuple[int, dict[str, Any] | str]],
) -> tuple[ThreadingHTTPServer, str]:
    """Spin up an ephemeral 127.0.0.1 HTTP server simulating Laya Private /v1/systemone & /health."""

    class _Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802
            if self.path.rstrip("/") == "/health":
                encoded = json.dumps({"status": "ok", "loaded": ["laya-v0.5"]}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(encoded)))
                self.end_headers()
                self.wfile.write(encoded)
                return
            self.send_response(404)
            self.end_headers()

        def do_POST(self) -> None:  # noqa: N802
            length = int(self.headers.get("Content-Length") or "0")
            raw = self.rfile.read(length) if length > 0 else b"{}"
            req_body = json.loads(raw.decode("utf-8"))
            hdrs = {k.lower(): v for k, v in self.headers.items()}
            status_code, payload = handler_fn(self.path, req_body, hdrs)
            encoded = (
                payload.encode("utf-8")
                if isinstance(payload, str)
                else json.dumps(payload).encode("utf-8")
            )
            self.send_response(status_code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)

        def log_message(self, format: str, *args: Any) -> None:
            return

    server = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, f"http://127.0.0.1:{port}"
