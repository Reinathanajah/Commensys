"""Shared safety guards and async ASGI/user fixtures for Commensys load & race suites."""

from __future__ import annotations

import os
import urllib.parse
from typing import Any

import httpx
import pytest

from backend.app import auth_service, main
from backend.app.auth.crypto import hash_password
from backend.app.incident_workflow import now_iso

_ALLOWED_HOSTS = frozenset({"", "127.0.0.1", "localhost", "::1", "postgres", "postgis", "redis"})


def assert_non_production_target() -> None:
    """Abort immediately if any configured URL/DSN points outside isolated local or CI containers."""
    for env_key in ("DATABASE_URL", "COMMENCYS_TEST_DATABASE_URL", "COMMENCYS_EPHEMERAL_POSTGRES_URL", "UPSTASH_REDIS_REST_URL"):
        raw = str(os.environ.get(env_key) or "").strip()
        if not raw:
            continue
        parsed = urllib.parse.urlsplit(raw if "://" in raw else f"tcp://{raw}")
        host = (parsed.hostname or "").strip().lower()
        if host.endswith(("neon.tech", "upstash.io", "commensys.my.id")) or host not in _ALLOWED_HOSTS:
            raise RuntimeError(f"Refusing load test against non-isolated host in {env_key}: {host!r}")


@pytest.fixture(autouse=True)
def _guard_isolated_load_env() -> None:
    assert_non_production_target()


def make_async_client() -> httpx.AsyncClient:
    """Create an in-process AsyncClient targeting FastAPI without DNS/network jitter."""
    return httpx.AsyncClient(
        transport=httpx.ASGITransport(app=main.app),
        base_url="http://127.0.0.1:8000",
        timeout=15.0,
    )


async def login_bearer_headers(client: httpx.AsyncClient, username: str, password: str) -> dict[str, str]:
    resp = await client.post("/api/auth/login", json={"username_or_email": username, "password": password})
    assert resp.status_code == 200, resp.text
    return {"Authorization": f"Bearer {resp.json()['access_token']}"}


def seed_verified_volunteer_accounts(count: int, *, prefix: str = "loadvol") -> list[tuple[str, str, str]]:
    """Seed verified volunteers into AuthService & backing store for concurrent claim/login races."""
    svc = auth_service.auth_service
    store = main._require_store()
    stamp = now_iso()
    pw_hash = hash_password("VolRacePass#2026")
    seeded: list[tuple[str, str, str]] = []
    for idx in range(count):
        uid = f"usr_{prefix}_{idx:02d}"
        uname = f"{prefix}-{idx:02d}"
        rec: dict[str, Any] = {
            "id": uid,
            "username": uname,
            "display_name": f"Relawan Load {idx:02d}",
            "password_hash": pw_hash,
            "phone": f"+6281599{idx:05d}",
            "email": f"{uname}@commensys.local",
            "role": "volunteer",
            "verified": True,
            "bio": "",
            "instagram": "",
            "avatar_data": None,
            "is_dummy": False,
            "protected": False,
            "initial_lat": -6.368,
            "initial_lng": 106.822,
            "created_at": stamp,
            "updated_at": stamp,
        }
        with svc._lock:
            svc._users_by_id[uid] = rec
        if hasattr(store, "upsert_user"):
            store.upsert_user(rec)
        seeded.append((uid, uname, "VolRacePass#2026"))
    return seeded
