from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from backend.app import config, main, presence_service, security_guards


@pytest.fixture()
def isolated_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """Isolate SQLite state, media directory, settings cache, rate limiter & presence per test."""
    db_path = tmp_path / "integrate04_state.sqlite3"
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    monkeypatch.setenv("OSRM_BASE_URL", "")
    config.get_settings.cache_clear()
    security_guards.rate_limiter.reset()
    presence_service.presence_service._last_broadcast_epoch.clear()
    main.configure_state_store(db_path)
    yield db_path
    config.get_settings.cache_clear()


def login(client: TestClient, username_or_email: str, password: str) -> tuple[str, str]:
    resp = client.post(
        "/api/auth/login",
        json={"username_or_email": username_or_email, "password": password},
    )
    assert resp.status_code == 200, f"Login failed for {username_or_email}: {resp.text}"
    body = resp.json()
    return body["access_token"], body["user"]["id"]


def auth_hdr(token: str, *, jit: str | None = None) -> dict[str, str]:
    headers = {"Authorization": f"Bearer {token}"}
    if jit:
        headers["X-Jit-Token"] = jit
    return headers


def get_jit(client: TestClient, token: str, password: str) -> str:
    resp = client.post("/api/auth/jit", headers=auth_hdr(token), json={"password": password})
    assert resp.status_code == 200, f"JIT issue failed: {resp.text}"
    return resp.json()["jit_token"]


def recv_json_bounded(ws, timeout_s: float = 2.0) -> dict:
    """Read one WebSocket JSON frame with a hard timeout so tests never block."""
    with ThreadPoolExecutor(max_workers=1) as pool:
        return pool.submit(ws.receive_json).result(timeout=timeout_s)


def recv_until_bounded(
    ws,
    expected_type: str,
    *,
    predicate=None,
    max_frames: int = 16,
    timeout_s: float = 2.0,
) -> dict:
    """Consume up to max_frames WebSocket messages until expected_type (+ predicate) matches."""
    for _ in range(max_frames):
        frame = recv_json_bounded(ws, timeout_s=timeout_s)
        if frame.get("type") == expected_type and (predicate is None or predicate(frame)):
            return frame
    raise AssertionError(f"Expected WS frame '{expected_type}' not received within {max_frames} frames")
