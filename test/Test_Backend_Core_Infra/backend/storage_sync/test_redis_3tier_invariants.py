"""Verification of CanonicalFallbackStore union read, 0ms session revocation, and live Redis health."""

from __future__ import annotations

import json
import time

from fastapi.testclient import TestClient

from backend.app import auth_service, main, presence_service
from backend.app.cache import (
    CanonicalFallbackStore,
    RedisClientProxy,
    purge_user_redis_footprint,
    redis_client,
)


def test_canonical_fallback_store_union_read_stale_pruning_and_cold_heal() -> None:
    proxy = RedisClientProxy()
    store = CanonicalFallbackStore(client=proxy)
    now = time.time()

    proxy.zadd("active_users", int((now - 600) * 1000), "usr_stale_ghost")

    valid_redis_row = {
        "user_id": "usr_redis_live",
        "username": "redis_live",
        "display_name": "Redis Live",
        "role": "volunteer",
        "latitude": -6.364,
        "longitude": 106.827,
        "accuracy_m": 8.0,
        "location_source": "gps",
        "updated_at": "2026-11-14T14:00:00Z",
        "updated_epoch": now - 5.0,
        "is_online": True,
    }
    proxy.zadd("active_users", int((now - 5.0) * 1000), "usr_redis_live")
    proxy.set("live:user:usr_redis_live", json.dumps(valid_redis_row), ex=300)

    canonical_db_rows = [
        {
            "user_id": "usr_pg_canonical",
            "username": "pg_canon",
            "display_name": "PG Canonical",
            "role": "reporter",
            "latitude": -6.365,
            "longitude": 106.828,
            "accuracy_m": 12.0,
            "location_source": "gps",
            "updated_at": "2026-11-14T14:00:02Z",
            "updated_epoch": now - 2.0,
            "is_online": True,
        },
        {
            "user_id": "usr_invalid_coords",
            "username": "bad_coords",
            "display_name": "Bad Coords",
            "role": "reporter",
            "latitude": None,
            "longitude": None,
            "updated_epoch": now,
            "is_online": True,
        },
    ]

    resolved = store.resolve_active_presences(canonical_db_rows, cutoff_epoch=now - 300.0)
    resolved_ids = {r["user_id"] for r in resolved}

    assert resolved_ids == {"usr_redis_live", "usr_pg_canonical"}
    assert "usr_stale_ghost" not in proxy.zrange("active_users", 0, -1)
    assert "usr_pg_canonical" in proxy.zrange("active_users", 0, -1)
    assert proxy.get("live:user:usr_pg_canonical") is not None


def test_session_micro_cache_0ms_revocation_and_complete_user_footprint_purge() -> None:
    auth_res = auth_service.auth_service.authenticate(identifier="wahibjosh", password="joshwahib")
    token = auth_res["access_token"]
    user_id = auth_res["user"]["id"]

    presence_service.presence_service.update_location(
        auth_res["user"],
        latitude=-6.3641,
        longitude=106.8271,
        location_source="gps",
    )
    assert redis_client.get(f"live:user:{user_id}") is not None
    assert auth_service.auth_service.verify_jwt(token) is not None

    purge_user_redis_footprint(user_id, canonical_revoked=auth_service.auth_service._revoked_jti)
    assert auth_service.auth_service.verify_jwt(token) is None
    assert redis_client.get(f"live:user:{user_id}") is None
    assert user_id not in redis_client.zrange("active_users", 0, -1)


def test_health_dependencies_reports_redis_layer_status() -> None:
    client = TestClient(main.app)
    resp = client.get("/api/health/dependencies")
    assert resp.status_code == 200
    body = resp.json()
    assert "redis" in body["dependencies"]
    redis_dep = body["dependencies"]["redis"]
    assert redis_dep["ping"] == "PONG"
    assert redis_dep["mode"] in {"redis", "memory_fallback"}


def test_live_commensys_redis_transport_roundtrip_if_configured() -> None:
    import os

    from backend.app.config import Settings

    if os.getenv("COMMENCYS_RUN_LIVE_REDIS_TEST") != "1":
        return
    cfg = Settings()
    if not cfg.is_redis_configured:
        return
    live_proxy = RedisClientProxy()
    live_proxy.configure(
        redis_url=cfg.redis_url.get_secret_value(),
        rest_url=cfg.upstash_redis_rest_url,
        rest_token=cfg.upstash_redis_rest_token.get_secret_value(),
        timeout_s=3.0,
        force_memory=False,
    )
    st = live_proxy.status(probe_remote=True)
    assert st.configured is True
    assert st.reachable is True
    assert st.ping == "PONG"
    probe_key = "commensys:test:ephemeral_probe"
    try:
        assert live_proxy.set(probe_key, "verified", ex=15) == "OK"
        assert live_proxy.get(probe_key) == "verified"
    finally:
        live_proxy.delete(probe_key)
