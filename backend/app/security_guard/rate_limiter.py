"""Bounded O(1) TTL/LRU rate limiter and ingress security telemetry counters."""

from __future__ import annotations

import hashlib
import threading
import time
from collections import OrderedDict
from dataclasses import dataclass
from typing import Any

from ..cache import INCR_WITH_TTL_LUA, redis_client, safe_redis_call


class SecurityTelemetry:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self.reset()

    def inc(self, field: str) -> None:
        with self._lock:
            setattr(self, field, getattr(self, field) + 1)

    def snapshot(self) -> dict[str, int]:
        with self._lock:
            return {
                "blocked_payloads": self.blocked_payloads,
                "blocked_l7": self.blocked_l7,
                "blocked_device_attestation": self.blocked_device_attestation,
                "rate_limited": self.rate_limited,
                "csrf_rejected": self.csrf_rejected,
                "origin_rejected": self.origin_rejected,
                "ssrf_rejected": self.ssrf_rejected,
            }

    def reset(self) -> None:
        with self._lock:
            self.blocked_payloads = 0
            self.blocked_l7 = 0
            self.blocked_device_attestation = 0
            self.rate_limited = 0
            self.csrf_rejected = 0
            self.origin_rejected = 0
            self.ssrf_rejected = 0


security_telemetry = SecurityTelemetry()


@dataclass(frozen=True)
class RateLimitDecision:
    allowed: bool
    limit: int
    remaining: int
    retry_after: int


_LOCAL_ONLY_BUCKETS = frozenset({"api-general"})


class BoundedRateLimiter:
    def __init__(self, max_keys: int = 10_000) -> None:
        self._max_keys = max_keys
        self._lock = threading.Lock()
        self._store: OrderedDict[str, list[Any]] = OrderedDict()

    def _prune(self, now: float) -> None:
        if len(self._store) < self._max_keys:
            return
        for k in [k for k, v in self._store.items() if now > v[1]]:
            self._store.pop(k, None)
        while len(self._store) >= self._max_keys:
            self._store.popitem(last=False)

    def check(
        self,
        *,
        bucket: str,
        identity: str,
        max_requests: int,
        window_seconds: int,
        now: float | None = None,
        local_only: bool | None = None,
    ) -> RateLimitDecision:
        current_time = time.time() if now is None else now
        digest = hashlib.sha256(identity.strip().lower().encode("utf-8")).hexdigest()
        key = f"rate:{bucket}:{digest}"
        r_res: Any = None
        use_remote = (not local_only) if local_only is not None else (bucket not in _LOCAL_ONLY_BUCKETS)
        if now is None and use_remote and not redis_client.using_fallback:
            r_res = safe_redis_call(
                lambda: redis_client.eval(INCR_WITH_TTL_LUA, 1, key, str(window_seconds)),
                lambda: None,
            )
        with self._lock:
            if isinstance(r_res, (list, tuple)) and len(r_res) >= 2:
                count = int(r_res[0])
                ttl = max(1, int(r_res[1])) if int(r_res[1]) > 0 else window_seconds
                self._prune(current_time)
                self._store[key] = [count, current_time + ttl]
                self._store.move_to_end(key)
            else:
                entry = self._store.get(key)
                if entry is None or current_time > entry[1]:
                    self._prune(current_time)
                    self._store[key] = [1, current_time + window_seconds]
                    count, ttl = 1, window_seconds
                else:
                    entry[0] += 1
                    self._store.move_to_end(key)
                    count, ttl = entry[0], max(1, int(entry[1] - current_time))
        if count > max_requests:
            security_telemetry.inc("rate_limited")
            return RateLimitDecision(allowed=False, limit=max_requests, remaining=0, retry_after=max(1, ttl))
        return RateLimitDecision(
            allowed=True, limit=max_requests, remaining=max(0, max_requests - count), retry_after=0
        )

    def reset(self) -> None:
        with self._lock:
            self._store.clear()

    def active_bucket_count(self) -> int:
        with self._lock:
            return len(self._store)


rate_limiter = BoundedRateLimiter()
