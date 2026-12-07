"""Unit tests for PostgreSQL pool URL normalization, MemoryRedisFallback, and RedisClientProxy auto-degrade."""

from __future__ import annotations

from typing import Any

from psycopg.conninfo import conninfo_to_dict

from backend.app.cache import (
    CONSUME_IF_MATCH_LUA,
    INCR_WITH_TTL_LUA,
    MemoryRedisFallback,
    RedisClientProxy,
    RedisTransportError,
)
from backend.app.config import Settings
from backend.app.persistence.db import build_effective_database_url, resolve_db_pool_limits


class _FailingQuotaTransport:
    is_configured = True

    def execute_command(self, *args: Any, timeout_s: float | None = None) -> Any:
        raise RedisTransportError("ERR max daily request limit exceeded", is_quota_error=True)

    def execute_batch(self, commands: list[list[Any]], *, timeout_s: float | None = None) -> list[Any]:
        raise RedisTransportError("ERR max daily request limit exceeded", is_quota_error=True)


def test_build_effective_database_url_normalizes_pool_and_strips_channel_binding() -> None:
    assert build_effective_database_url("") == ""
    assert build_effective_database_url("sqlite:///tmp/test.db") == "sqlite:///tmp/test.db"
    assert build_effective_database_url("host=127.0.0.1 port=5432 dbname=commencys") == (
        "host=127.0.0.1 port=5432 dbname=commencys"
    )

    raw = "postgresql://user:pass@ep-test.ap-southeast-1.aws.neon.tech/commencys?sslmode=require&channel_binding=require&connection_limit=9&pool_timeout=20"
    normalized = build_effective_database_url(raw, env={})
    assert "channel_binding" not in normalized
    assert "connection_limit" not in normalized
    assert "pool_timeout" not in normalized
    assert "sslmode=require" in normalized
    parsed_dsn = conninfo_to_dict(normalized)
    assert parsed_dsn["dbname"] == "commencys" and parsed_dsn["sslmode"] == "require"

    assert resolve_db_pool_limits({}) == (6, 10.0)
    assert resolve_db_pool_limits({"DB_POOL_MAX": "7", "DB_POOL_TIMEOUT_S": "15"}) == (7, 15.0)

    neon_cfg = Settings(database_url="postgresql://user:pw@ep-test.neon.tech/commencys?sslmode=require")
    assert neon_cfg.is_database_configured is True
    assert "ep-test.neon.tech/commencys" in neon_cfg.app_database_url()


def test_memory_redis_fallback_primitives_and_bounded_eviction() -> None:
    store = MemoryRedisFallback(max_keys=5)
    for idx in range(7):
        store.set(f"k:{idx}", f"v:{idx}", ex=60)
    assert len(store.kv) <= 5
    assert store.get("k:0") is None
    assert store.get("k:6") == "v:6"

    assert store.set("lock:1", "held", "EX", 10, "NX") == "OK"
    assert store.set("lock:1", "other", "EX", 10, "NX") is None

    assert store.sadd("s:1", "a", "b", "a") == 2
    assert store.sismember("s:1", "a") == 1
    assert store.scard("s:1") == 2
    assert store.srem("s:1", "a") == 1

    store.zadd("z:1", 20.0, "u2")
    store.zadd("z:1", 10.0, "u1")
    assert store.zrange("z:1", 0, -1) == ["u1", "u2"]
    assert store.zrem("z:1", "u1") == 1

    store.geoadd("geo:1", 106.8270, -6.3640, "ui_depok")
    store.geoadd("geo:1", 106.8275, -6.3642, "near_ui")
    hits = store.georadius("geo:1", 106.8270, -6.3640, 500, "m")
    assert [h[0] for h in hits] == ["ui_depok", "near_ui"]

    store.rpush("l:1", "x", "y")
    store.lpush("l:1", "w")
    assert store.lrange("l:1", 0, -1) == ["w", "x", "y"]
    store.ltrim("l:1", 0, 1)
    assert store.lindex("l:1", 1) == "x"

    store.hset("h:1", "f1", "10", mapping={"f2": "20"})
    assert store.hincrby("h:1", "f1", 5) == 15
    assert store.hgetall("h:1") == {"f1": "15", "f2": "20"}

    rate_res = store.eval(INCR_WITH_TTL_LUA, 1, "rate:test", "30")
    assert rate_res[0] == 1 and rate_res[1] > 0
    store.set("otp:1", "654321", ex=60)
    assert store.eval(CONSUME_IF_MATCH_LUA, 1, "otp:1", "000000") == 0
    assert store.eval(CONSUME_IF_MATCH_LUA, 1, "otp:1", "654321") == 1
    assert store.eval(CONSUME_IF_MATCH_LUA, 1, "otp:1", "654321") == 0


def test_redis_client_proxy_auto_degrades_on_quota_and_replays_pipeline() -> None:
    proxy = RedisClientProxy(transport=_FailingQuotaTransport())  # type: ignore[arg-type]
    assert not proxy.using_fallback

    pipe = proxy.pipeline()
    pipe.set("degrade:k1", "val1", ex=30)
    pipe.sadd("degrade:set", "m1", "m2")
    results = pipe.execute()

    assert proxy.using_fallback is True
    assert "quota" in (proxy.fallback_reason or "").lower()
    assert results[0] == "OK"
    assert proxy.get("degrade:k1") == "val1"
    assert proxy.smembers("degrade:set") == ["m1", "m2"]
