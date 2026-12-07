"""Shared fixtures and helpers for Integrate_09 profile & directory functional suites."""

from __future__ import annotations
import os

from pathlib import Path
from typing import Any

from fastapi.testclient import TestClient
import pytest

from backend.app import config, main


CANONICAL_USERS: dict[str, tuple[str, str]] = {
    "reporter": ("wahibjosh@gmail.com", "joshwahib"),
    "volunteer": ("ahmad@commensys.local", "ahmadrelawan2026"),
    "admin": ("The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")),
}


@pytest.fixture()
def isolated_09_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """Configure an isolated temporary SQLite database & media directory per test."""
    db_path = tmp_path / "commensys_integrate_09.sqlite3"
    media_dir = tmp_path / "media_09"
    monkeypatch.setenv("COMMENSYS_DB_PATH", str(db_path))
    monkeypatch.setenv("MEDIA_DIR", str(media_dir))
    config.get_settings.cache_clear()
    main.configure_state_store(db_path)
    yield db_path
    config.get_settings.cache_clear()


@pytest.fixture()
def client(isolated_09_env: Path) -> TestClient:
    """Provide a FastAPI TestClient wired to isolated Integrate_09 state."""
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


def auth_headers(token: str) -> dict[str, str]:
    """Build Bearer Authorization header."""
    return {"Authorization": f"Bearer {token}"}


def register_and_verify_user(
    client: TestClient,
    *,
    username: str,
    phone: str,
    email: str,
    password: str,
) -> dict[str, Any]:
    """Register and OTP-verify an ephemeral reporter account within temp SQLite storage."""
    reg = client.post(
        "/api/auth/register",
        json={
            "username": username,
            "phone": phone,
            "email": email,
            "password": password,
        },
    )
    assert reg.status_code in {200, 201}, reg.text
    ver = client.post(
        "/api/auth/verify-otp",
        json={"identifier": phone, "otp_code": reg.json()["dev_otp_hint"]},
    )
    assert ver.status_code == 200, ver.text
    return ver.json()
