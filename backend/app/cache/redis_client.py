"""Resilient Redis client proxy with half-open auto-recovery and MemoryRedisFallback."""

from __future__ import annotations

import logging
import time
from dataclasses import dataclass
from typing import Any, TypeVar
from collections.abc import Callable

from .memory import MemoryRedisFallback
from .transport import RedisRemoteTransport, RedisTransportError, ResilientPipeline, is_quota_error_message
from .transport.resp_wire import WRITE_MIRROR_METHODS, build_wire_cmd, clear_resp_pools, normalize_remote_result

_logger = logging.getLogger(__name__)
T = TypeVar("T")


@dataclass(frozen=True)
class RedisStatus:
    configured: bool
    reachable: bool
    mode: str
    using_fallback: bool
    ping: str
    detail: str
    fallback_reason: str | None = None


class RedisClientProxy:
    """Resilient Redis client with automatic in-memory fallback and cooldown recovery."""

    def __init__(self, transport: RedisRemoteTransport | None = None, *, fallback_cooldown_s: float = 120.0) -> None:
        self.memory_store = MemoryRedisFallback()
        self.transport = transport
        self._force_memory = False
        self._fallback_cooldown_s = max(0.05, float(fallback_cooldown_s))
        self._fallback_until = 0.0
        self.using_fallback: bool = transport is None or not transport.is_configured
        self.fallback_reason: str | None = "no remote transport configured" if self.using_fallback else None

    def configure(
        self,
        *,
        redis_url: str = "",
        rest_url: str = "",
        rest_token: str = "",
        timeout_s: float = 0.4,
        force_memory: bool = False,
        fallback_cooldown_s: float | None = None,
    ) -> None:
        clear_resp_pools()
        self._force_memory, self._fallback_until = bool(force_memory), 0.0
        if fallback_cooldown_s is not None:
            self._fallback_cooldown_s = max(0.05, float(fallback_cooldown_s))
        self.transport = RedisRemoteTransport(
            redis_url=redis_url, rest_url=rest_url, rest_token=rest_token, timeout_s=timeout_s
        )
        if self._force_memory:
            self.using_fallback, self.fallback_reason = True, "isolated test memory mode"
        elif self.transport.is_configured:
            self.using_fallback, self.fallback_reason = False, None
        else:
            self.using_fallback, self.fallback_reason = True, "REDIS_URL not configured"

    def should_try_remote(self) -> bool:
        return not (self._force_memory or self.transport is None or not self.transport.is_configured) and (
            not self.using_fallback or time.monotonic() >= self._fallback_until
        )

    def record_remote_success(self) -> None:
        if self.using_fallback:
            _logger.info("Remote Redis recovered -> restored active Redis mode")
        self.using_fallback, self.fallback_reason, self._fallback_until = False, None, 0.0

    def mark_fallback(self, reason: str, error: Exception | None = None) -> None:
        msg = str(error or "")
        reason = "Upstash/Redis quota exceeded" if is_quota_error_message(msg) else reason
        if not self.using_fallback:
            _logger.warning("Redis degraded -> MemoryRedisFallback (%s): %s", reason, msg[:120])
        self.using_fallback, self.fallback_reason = True, reason
        self._fallback_until = time.monotonic() + self._fallback_cooldown_s

    def reset_for_tests(self) -> None:
        clear_resp_pools()
        self.memory_store.clear()
        self._force_memory, self._fallback_until = True, 0.0
        self.using_fallback, self.fallback_reason = True, "isolated test memory mode"

    def pipeline(self) -> ResilientPipeline:
        return ResilientPipeline(self)

    def multi(self) -> ResilientPipeline:
        return ResilientPipeline(self)

    def _call(self, method: str, *args: Any, **kwargs: Any) -> Any:
        if self.should_try_remote() and self.transport is not None:
            try:
                res = self.transport.execute_command(*build_wire_cmd(method, args, kwargs))
                self.record_remote_success()
                if method in WRITE_MIRROR_METHODS:
                    getattr(self.memory_store, method)(*args, **kwargs)
                return normalize_remote_result(method, res)
            except (RedisTransportError, OSError, TimeoutError, RuntimeError, ValueError, TypeError) as exc:
                is_quota = isinstance(exc, RedisTransportError) and exc.is_quota_error
                self.mark_fallback("quota limit exceeded" if is_quota else f"command {method} failed", exc)
        return getattr(self.memory_store, method)(*args, **kwargs)

    def get(self, key: str) -> str | None:
        return self._call("get", key)

    def set(self, key: str, val: Any, *args: Any, **kwargs: Any) -> str | None:
        return self._call("set", key, val, *args, **kwargs)

    def setex(self, key: str, seconds: int | float, val: Any) -> str:
        return self._call("setex", key, seconds, val)

    def incr(self, key: str) -> int:
        return int(self._call("incr", key))

    def delete(self, *keys: Any) -> int:
        return int(self._call("delete", *keys))

    def mget(self, *keys: Any) -> list[str | None]:
        return list(r) if isinstance((r := self._call("mget", *keys)), (list, tuple)) else [r]

    def expire(self, key: str, seconds: int | float) -> int:
        return int(self._call("expire", key, seconds))

    def ttl(self, key: str) -> int:
        return int(self._call("ttl", key))

    def keys(self, pattern: str = "*") -> list[str]:
        return [str(x) for x in (self._call("keys", pattern) or [])]

    def ping(self) -> str:
        return str(self._call("ping") or "PONG")

    def sadd(self, key: str, *members: Any) -> int:
        return int(self._call("sadd", key, *members))

    def srem(self, key: str, *members: Any) -> int:
        return int(self._call("srem", key, *members))

    def smembers(self, key: str) -> list[str]:
        return sorted(str(x) for x in r) if isinstance((r := self._call("smembers", key)), (list, tuple, set)) else []

    def sismember(self, key: str, member: Any) -> int:
        return int(self._call("sismember", key, member))

    def scard(self, key: str) -> int:
        return int(self._call("scard", key))

    def zadd(self, key: str, score_or_mapping: Any, member: Any = None) -> int:
        return int(
            self._call("zadd", key, score_or_mapping)
            if isinstance(score_or_mapping, dict)
            else self._call("zadd", key, score_or_mapping, member)
        )

    def zrange(self, key: str, start: int = 0, stop: int = -1) -> list[str]:
        return [str(x) for x in r] if isinstance((r := self._call("zrange", key, start, stop)), (list, tuple)) else []

    def zrangebyscore(self, key: str, min_score: Any, max_score: Any) -> list[str]:
        return (
            [str(x) for x in r]
            if isinstance((r := self._call("zrangebyscore", key, min_score, max_score)), (list, tuple))
            else []
        )

    def zremrangebyscore(self, key: str, min_score: Any, max_score: Any) -> int:
        return int(self._call("zremrangebyscore", key, min_score, max_score))

    def zrem(self, key: str, *members: Any) -> int:
        return int(self._call("zrem", key, *members))

    def geoadd(self, key: str, lon: float, lat: float, member: str) -> int:
        return int(self._call("geoadd", key, lon, lat, member))

    def geopos(self, key: str, *members: str) -> list[Any]:
        return list(self._call("geopos", key, *members) or [])

    def georadius(self, key: str, lon: float, lat: float, radius: float, unit: str = "m") -> list[Any]:
        return list(self._call("georadius", key, lon, lat, radius, unit) or [])

    def eval(self, script: str, numkeys: int, *keys_and_args: Any) -> Any:
        return self._call("eval", script, numkeys, *keys_and_args)

    def __getattr__(self, name: str) -> Any:
        target = "delete" if name == "del" else name
        if hasattr(self.memory_store, target):
            return lambda *a, **kw: self._call(target, *a, **kw)
        raise AttributeError(name)

    def status(self, *, probe_remote: bool = False) -> RedisStatus:
        configured = bool(self.transport and self.transport.is_configured)
        if probe_remote and configured and not self._force_memory and self.transport is not None:
            try:
                pong = str(self.transport.execute_command("PING", timeout_s=1.5) or "PONG")
                self.record_remote_success()
                return RedisStatus(True, True, "redis", False, pong, "Remote Redis reachable (PONG).", None)
            except (RedisTransportError, OSError, TimeoutError, RuntimeError, ValueError, TypeError) as exc:
                self.mark_fallback("health probe failed", exc)
                return RedisStatus(
                    True,
                    False,
                    "memory_fallback",
                    True,
                    self.memory_store.ping(),
                    "Remote Redis unreachable; active on MemoryRedisFallback.",
                    self.fallback_reason,
                )
        active = configured and not self.using_fallback
        return RedisStatus(
            configured,
            active,
            "redis" if active else "memory_fallback",
            self.using_fallback,
            self.memory_store.ping(),
            "Active on remote Redis." if active else "Active on bounded MemoryRedisFallback.",
            self.fallback_reason,
        )


def safe_redis_call(fn: Callable[[], T], fallback_fn: Callable[[], Any]) -> T:
    try:
        return fn()
    except (
        Exception
    ) as exc:  # broad-except-boundary: central Redis degradation shield falling back to MemoryRedisFallback
        _logger.debug("safe_redis_call fell back after %s", type(exc).__name__)
        result: T = fallback_fn()
        return result


redis_client = RedisClientProxy()
