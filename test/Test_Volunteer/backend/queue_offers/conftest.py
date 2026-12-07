from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from backend.app import config, main, presence_service, security_guards


@pytest.fixture()
def isolated_env(tmp_path: Path, monkeypatch) -> Path:
    """Configure isolated SQLite state store, media dir, rate limiter & presence per test."""
    db_path = tmp_path / "integrate03_state.sqlite3"
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    config.get_settings.cache_clear()
    security_guards.rate_limiter.reset()
    presence_service.presence_service._last_broadcast_epoch.clear()
    main.configure_state_store(db_path)
    return db_path


def login(client: TestClient, username_or_email: str, password: str) -> tuple[str, str]:
    resp = client.post(
        "/api/auth/login",
        json={"username_or_email": username_or_email, "password": password},
    )
    assert resp.status_code == 200, f"Login failed for {username_or_email}: {resp.text}"
    body = resp.json()
    return body["access_token"], body["user"]["id"]


def create_volunteer(
    client: TestClient,
    admin_token: str,
    username: str,
    password: str,
    phone: str,
) -> tuple[str, str]:
    created = client.post(
        "/api/admin/dummy-users",
        headers={"Authorization": f"Bearer {admin_token}"},
        json={
            "username": username,
            "password": password,
            "display_name": f"Relawan {username}",
            "role": "volunteer",
            "phone": phone,
            "verified": True,
        },
    )
    assert created.status_code == 201, f"Create volunteer failed: {created.text}"
    return login(client, username, password)


def recv_json_bounded(ws, timeout_s: float = 2.0) -> dict:
    """Receive one WS JSON frame with a hard timeout so tests never block."""
    with ThreadPoolExecutor(max_workers=1) as pool:
        return pool.submit(ws.receive_json).result(timeout=timeout_s)


def recv_until_bounded(ws, expected_type: str, max_frames: int = 12, timeout_s: float = 2.0) -> dict:
    """Read bounded WS frames until expected_type arrives."""
    for _ in range(max_frames):
        frame = recv_json_bounded(ws, timeout_s=timeout_s)
        if frame.get("type") == expected_type:
            return frame
    raise AssertionError(f"Expected WS frame '{expected_type}' not received within {max_frames} frames")
