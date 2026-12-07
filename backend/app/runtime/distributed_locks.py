"""Distributed locks, idempotency fences, and leader leases across workers."""

from __future__ import annotations

import logging
import os
import time
import uuid
from typing import Any

from backend.app.cache import redis_client, safe_redis_call
from backend.app.cache.memory import CONSUME_IF_MATCH_LUA, RENEW_OR_ACQUIRE_LEADER_LUA

_LOGGER = logging.getLogger("commencys.runtime.distributed_locks")
_PG_MAINTENANCE_LOCK_KEY = 7042001
_RELEASE_LOCK_LUA = CONSUME_IF_MATCH_LUA
_RENEW_OR_ACQUIRE_LEADER_LUA = RENEW_OR_ACQUIRE_LEADER_LUA
_LOCAL_WORKER_TOKEN = f"w_{os.getpid()}_{uuid.uuid4().hex[:8]}"


def _is_remote_redis_active() -> bool:
    if getattr(redis_client, "_force_memory", False) or redis_client.using_fallback:
        return False
    return bool(redis_client.transport and redis_client.transport.is_configured)


def try_acquire_redis_lock(key: str, *, ttl_ms: int = 5000, wait_timeout_s: float = 0.0) -> str | None:
    """Acquire a short-lived NX lease token in Redis or MemoryRedisFallback."""
    token = f"{_LOCAL_WORKER_TOKEN}:{uuid.uuid4().hex[:10]}"
    deadline = time.monotonic() + max(0.0, float(wait_timeout_s))
    ttl_clamped = max(250, int(ttl_ms))
    while True:
        res = safe_redis_call(lambda: redis_client.set(key, token, px=ttl_clamped, nx=True), lambda: None)
        if res == "OK":
            return token
        if time.monotonic() >= deadline:
            return None
        time.sleep(min(0.05, max(0.005, deadline - time.monotonic())))


def release_redis_lock(key: str, token: str | None) -> bool:
    """Release lease only when owned by `token` to avoid unlocking another worker's lease."""
    if not token:
        return False
    res = safe_redis_call(lambda: int(redis_client.eval(_RELEASE_LOCK_LUA, 1, key, token) or 0), lambda: 0)
    return res == 1


def claim_idempotency_fence(idempotency_key: str, *, ttl_ms: int = 15000, wait_timeout_s: float = 3.0) -> str | None:
    """Acquire cluster-wide in-flight fence before inserting a new SOS ticket."""
    if not idempotency_key:
        return None
    return try_acquire_redis_lock(f"sos:idemp:lock:{idempotency_key}", ttl_ms=ttl_ms, wait_timeout_s=wait_timeout_s)


def release_idempotency_fence(idempotency_key: str | None, token: str | None) -> None:
    if idempotency_key and token:
        release_redis_lock(f"sos:idemp:lock:{idempotency_key}", token)


def lookup_distributed_idempotency(idempotency_key: str | None) -> tuple[str, str] | None:
    """Read `(request_hash, ticket_id)` written by another worker via Redis key."""
    if not idempotency_key:
        return None
    raw = safe_redis_call(lambda: redis_client.get(f"sos:idemp:{idempotency_key}"), lambda: None)
    if not isinstance(raw, str) or ":" not in raw:
        return None
    req_hash, ticket_id = raw.split(":", 1)
    return (req_hash.strip(), ticket_id.strip()) if req_hash and ticket_id else None


def acquire_maintenance_leader_lease(
    *,
    worker_id: str = _LOCAL_WORKER_TOKEN,
    ttl_s: int = 25,
    state_store: Any = None,
) -> bool:
    """Ensure only one worker runs maintenance cycles per interval."""
    ttl = max(5, int(ttl_s))
    if _is_remote_redis_active():
        acquired = safe_redis_call(
            lambda: int(
                redis_client.eval(_RENEW_OR_ACQUIRE_LEADER_LUA, 1, "lock:leader:maintenance", worker_id, ttl) or 0
            ),
            lambda: -1,
        )
        if acquired in (0, 1):
            return acquired == 1
    db = getattr(state_store, "_database", None) if state_store is not None else None
    if db is not None and getattr(db, "is_configured", False) and hasattr(db, "connection"):
        try:
            with db.connection() as conn:
                row = conn.execute("SELECT pg_try_advisory_lock(%s) AS ok", (_PG_MAINTENANCE_LOCK_KEY,)).fetchone()
                return bool(row and row.get("ok"))
        except (OSError, RuntimeError, TimeoutError, ValueError) as exc:
            _LOGGER.debug("Postgres maintenance advisory lock fallback failed: %s", type(exc).__name__)
            return False
    res = safe_redis_call(
        lambda: int(redis_client.eval(_RENEW_OR_ACQUIRE_LEADER_LUA, 1, "lock:leader:maintenance", worker_id, ttl) or 0),
        lambda: 1,
    )
    return res == 1
