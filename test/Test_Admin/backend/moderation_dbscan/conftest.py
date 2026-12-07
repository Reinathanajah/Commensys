from __future__ import annotations

import base64
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any, Callable

import pytest
from fastapi.testclient import TestClient

from backend.app import admin_control, auth_service, config, main, presence_service, security_guards
from backend.app import audit as audit_service
from backend.app.moderation import moderation_service


@pytest.fixture()
def isolated_07_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """Isolate SQLite DB, media dir, settings, rate limiter, moderation & presence."""
    db_path = tmp_path / "integrate07_state.sqlite3"
    monkeypatch.setenv("STATE_BACKEND", "sqlite")
    monkeypatch.setenv("STATE_PATH", str(db_path))
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    monkeypatch.setenv("OSRM_BASE_URL", "")
    monkeypatch.setenv("LAYA_BASE_URL", "")
    monkeypatch.setenv("LAYA_API_KEY", "")
    monkeypatch.setenv("HITL_BLOCK_OFFER_WHILE_PENDING", "false")
    monkeypatch.setenv("STRICT_ADMIN_AUTH", "true")
    monkeypatch.setenv("DBSCAN_AUTO_LINK", "true")
    monkeypatch.setenv("DBSCAN_EPS_METERS", "150.0")
    monkeypatch.setenv("DBSCAN_WINDOW_MINUTES", "30")
    monkeypatch.setenv("DBSCAN_MIN_SAMPLES", "2")
    config.get_settings.cache_clear()
    admin_control.admin_control.reset()
    audit_service.clear_security_events()
    security_guards.rate_limiter.reset()
    presence_service.presence_service._last_broadcast_epoch.clear()
    main.configure_state_store(db_path)
    yield db_path
    admin_control.admin_control.reset()
    moderation_service.moderation_service.bind_store(None)
    auth_service.auth_service.bind_store(None)
    config.get_settings.cache_clear()


def login(client: TestClient, username_or_email: str, password: str) -> tuple[str, dict[str, Any]]:
    resp = client.post(
        "/api/auth/login",
        json={"username_or_email": username_or_email, "password": password},
    )
    assert resp.status_code == 200, f"Login failed for {username_or_email}: {resp.text}"
    body = resp.json()
    return body["access_token"], body["user"]


def auth_hdr(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def recv_until_bounded(
    ws: Any,
    expected_type: str,
    *,
    predicate: Callable[[dict[str, Any]], bool] | None = None,
    max_frames: int = 25,
    timeout_s: float = 2.5,
) -> dict[str, Any]:
    """Read WebSocket frames with bounded timeout so tests never block indefinitely."""
    pool = ThreadPoolExecutor(max_workers=1)
    try:
        for _ in range(max_frames):
            frame = pool.submit(ws.receive_json).result(timeout=timeout_s)
            if frame.get("type") == expected_type and (predicate is None or predicate(frame)):
                return frame
        raise AssertionError(f"Expected WS frame '{expected_type}' not observed within {max_frames} frames")
    finally:
        pool.shutdown(wait=False, cancel_futures=True)


def make_b64_bytes(raw: bytes) -> str:
    return base64.b64encode(raw).decode("ascii")
