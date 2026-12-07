"""Shared isolated test helpers and anti-production safety guards for external security tests."""

from __future__ import annotations

import base64
import json
import os
from typing import Any

import pytest
from fastapi.testclient import TestClient

from backend.app.config import get_settings


@pytest.fixture(autouse=True)
def assert_non_production_target() -> None:
    """Ensure external security test suites run strictly against isolated local SQLite storage."""
    from backend.app import main

    assert os.environ.get("STATE_BACKEND") == "sqlite"
    settings = get_settings()
    assert settings.resolved_state_backend == "sqlite"
    if main._state_store is not None:
        assert type(main._state_store).__name__ == "SQLiteStateStore"


def login_seed_user(client: TestClient, username: str, password: str) -> dict[str, Any]:
    resp = client.post("/api/auth/login", json={"username_or_email": username, "password": password})
    assert resp.status_code == 200, resp.text
    return resp.json()


def forge_alg_none_jwt(sub: str, role: str) -> str:
    hdr = base64.urlsafe_b64encode(json.dumps({"alg": "none", "typ": "JWT"}).encode()).decode().rstrip("=")
    body = base64.urlsafe_b64encode(json.dumps({"sub": sub, "role": role, "exp": 4102444800}).encode()).decode().rstrip("=")
    return f"{hdr}.{body}."
