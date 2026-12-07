"""Quantized ~11m spatial grid TTL route cache with asyncio singleflight."""

from __future__ import annotations

import asyncio
from collections import OrderedDict
from collections.abc import Awaitable, Callable
import copy
import hashlib
import json
import time
from typing import Any

from ..cache import redis_client, safe_redis_call

_ROUTE_REDIS_PREFIX = "route:v1:"
_MAX_CACHE_ENTRIES = 8192
_GRID_DECIMALS = 4

_cache: OrderedDict[tuple[Any, ...], tuple[float, dict[str, Any]]] = OrderedDict()
_in_flight: dict[tuple[Any, ...], asyncio.Future[dict[str, Any]]] = {}


def _redis_route_key(key: tuple[Any, ...]) -> str:
    raw = "|".join(str(part) for part in key)
    return f"{_ROUTE_REDIS_PREFIX}{hashlib.sha256(raw.encode('utf-8')).hexdigest()[:24]}"


def _is_remote_redis() -> bool:
    return bool(
        not getattr(redis_client, "_force_memory", False)
        and not redis_client.using_fallback
        and redis_client.transport
        and redis_client.transport.is_configured
    )


def get_redis_route(key: tuple[Any, ...]) -> dict[str, Any] | None:
    if not _is_remote_redis():
        return None
    raw = safe_redis_call(lambda: redis_client.get(_redis_route_key(key)), lambda: None)
    if not isinstance(raw, str) or not raw:
        return None
    try:
        parsed = json.loads(raw)
        return dict(parsed) if isinstance(parsed, dict) else None
    except ValueError:
        return None


def set_redis_route(key: tuple[Any, ...], payload: dict[str, Any], ttl_s: int) -> None:
    if ttl_s <= 0 or not _is_remote_redis():
        return
    safe_redis_call(
        lambda: redis_client.set(_redis_route_key(key), json.dumps(payload, separators=(",", ":")), ex=int(ttl_s)),
        lambda: None,
    )


def make_route_cache_key(
    origin_lat: float,
    origin_lng: float,
    dest_lat: float,
    dest_lng: float,
    profile: str,
    alternatives: int,
    base_url: str = "",
) -> tuple[Any, ...]:
    """Quantize endpoints to a ~11m grid cell for high cache hit density."""
    return (
        round(float(origin_lat), _GRID_DECIMALS),
        round(float(origin_lng), _GRID_DECIMALS),
        round(float(dest_lat), _GRID_DECIMALS),
        round(float(dest_lng), _GRID_DECIMALS),
        str(profile or "driving").strip().lower(),
        max(0, int(alternatives)),
        str(base_url or "").strip(),
    )


def get_cached_route(
    key: tuple[Any, ...],
    *,
    now: float | None = None,
) -> dict[str, Any] | None:
    """Return a deep copy of a non-expired cached route payload, or None."""
    entry = _cache.get(key)
    if entry is None:
        return None
    expires_at, payload = entry
    current = time.monotonic() if now is None else now
    if current >= expires_at:
        _cache.pop(key, None)
        return None
    _cache.move_to_end(key)
    return copy.deepcopy(payload)


def set_cached_route(
    key: tuple[Any, ...],
    payload: dict[str, Any],
    *,
    ttl_s: int = 90,
    now: float | None = None,
) -> None:
    """Store route result in bounded LRU cache when TTL is positive."""
    if ttl_s <= 0:
        return
    current = time.monotonic() if now is None else now
    _cache[key] = (current + float(ttl_s), copy.deepcopy(payload))
    _cache.move_to_end(key)
    while len(_cache) > _MAX_CACHE_ENTRIES:
        _cache.popitem(last=False)


async def get_or_compute_route(
    key: tuple[Any, ...],
    producer: Callable[[], Awaitable[dict[str, Any]]],
    *,
    ttl_s: int = 90,
    bypass_cache: bool = False,
) -> dict[str, Any]:
    """Return cached route or deduplicate concurrent requests via singleflight."""
    if not bypass_cache:
        cached = get_cached_route(key)
        if cached is not None:
            return cached
        l2 = await asyncio.to_thread(get_redis_route, key)
        if l2 is not None:
            set_cached_route(key, l2, ttl_s=ttl_s)
            return copy.deepcopy(l2)
        existing = _in_flight.get(key)
        if existing is not None:
            result = await asyncio.shield(existing)
            return copy.deepcopy(result)

    loop = asyncio.get_running_loop()
    future: asyncio.Future[dict[str, Any]] = loop.create_future()
    if not bypass_cache:
        _in_flight[key] = future
    try:
        result = await producer()
        should_store = (
            not bypass_cache
            and not bool(result.get("estimate_only"))
            and result.get("source") not in ("straight_line_fallback", "straight_line_stub", "haversine_fallback")
        )
        if should_store:
            set_cached_route(key, result, ttl_s=ttl_s)
            await asyncio.to_thread(set_redis_route, key, result, ttl_s)
        if not future.done():
            future.set_result(copy.deepcopy(result))
        return result
    except (
        BaseException
    ) as exc:  # broad-except-boundary: propagates producer exception to shared singleflight waiters and re-raises
        if not future.done():
            future.set_exception(exc)
        raise
    finally:
        if _in_flight.get(key) is future:
            _in_flight.pop(key, None)


def clear_route_cache() -> None:
    """Flush route cache entries and tracked waiters (intended for tests)."""
    _cache.clear()
    _in_flight.clear()
