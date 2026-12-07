"""Shared fixtures and canonical helpers for Integrate_10 pipeline, polling & widget sync tests."""

from __future__ import annotations
import os

from pathlib import Path
from typing import Any

from fastapi.testclient import TestClient
import pytest

from backend.app import config, main

CANONICAL_LOGINS: dict[str, tuple[str, str]] = {
    "reporter": ("wahibjosh", "joshwahib"),
    "volunteer": ("vol-ahmad", "ahmadrelawan2026"),
    "admin": ("The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")),
}


@pytest.fixture()
def isolated_10_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """Configure an isolated SQLite store and media directory for Bagian 10 functional slices."""
    db_path = tmp_path / "commensys_integrate_10.sqlite3"
    media_dir = tmp_path / "media_10"
    monkeypatch.setenv("STATE_BACKEND", "sqlite")
    monkeypatch.setenv("STATE_PATH", str(db_path))
    monkeypatch.setenv("MEDIA_DIR", str(media_dir))
    config.get_settings.cache_clear()
    main.configure_state_store(db_path)
    yield db_path
    config.get_settings.cache_clear()


@pytest.fixture()
def client(isolated_10_env: Path) -> TestClient:
    """Provide a FastAPI TestClient wired to isolated Integrate_10 storage."""
    with TestClient(main.app) as tc:
        yield tc


def login_as(client: TestClient, role: str) -> dict[str, Any]:
    """Authenticate one canonical Commensys account via /api/auth/login."""
    identifier, password = CANONICAL_LOGINS[role]
    resp = client.post(
        "/api/auth/login",
        json={"username_or_email": identifier, "password": password},
    )
    assert resp.status_code == 200, f"Login failed for {role}: {resp.status_code} {resp.text}"
    return resp.json()


def auth_headers(token: str) -> dict[str, str]:
    """Build Bearer Authorization header."""
    return {"Authorization": f"Bearer {token}"}
