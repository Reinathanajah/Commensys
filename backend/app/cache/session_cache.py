"""3-Tier Auth Session & Directory Micro-Caches (Bounded 2.5s RAM -> Redis -> Fallback)."""

from __future__ import annotations

from collections import OrderedDict
import json
import logging
import threading
import time
from typing import Any
from collections.abc import Callable

from .redis_client import RedisClientProxy, redis_client, safe_redis_call

_LOGGER = logging.getLogger("commencys.session_cache")
MAX_SESSION_MEM_CACHE = 25_000
SESSION_MEM_TTL_S = 2.5
DIRECTORY_CACHE_KEY = "cache:directory:members"
HOT_CACHE_KEYS: tuple[str, ...] = (DIRECTORY_CACHE_KEY,)
DIRECTORY_CACHE_TTL_S = 2.5


class SessionMicroCache:
    """Kalceria-grade 3-tier session cache with O(1) micro-TTL and 0ms immediate eviction."""

    def __init__(
        self,
        client: RedisClientProxy = redis_client,
        *,
        max_entries: int = MAX_SESSION_MEM_CACHE,
        mem_ttl_s: float = SESSION_MEM_TTL_S,
    ) -> None:
        self._lock = threading.RLock()
        self._client = client
        self._max_entries = max_entries
        self._mem_ttl_s = mem_ttl_s
        self._mem: OrderedDict[str, dict[str, Any]] = OrderedDict()

    def _put_mem(self, jti: str, *, user_id: str, revoked: bool, ttl_s: float | None = None) -> None:
        now = time.time()
        with self._lock:
            if len(self._mem) >= self._max_entries and jti not in self._mem:
                for k in [k for k, v in self._mem.items() if now > v["exp"]]:
                    self._mem.pop(k, None)
                while len(self._mem) >= self._max_entries:
                    self._mem.popitem(last=False)
            self._mem[jti] = {
                "user_id": str(user_id),
                "revoked": bool(revoked),
                "exp": now + (ttl_s if ttl_s is not None else self._mem_ttl_s),
            }
            self._mem.move_to_end(jti)

    def register_session(self, user_id: str, jti: str, ttl_s: int = 86400) -> None:
        if not jti or not user_id:
            return
        exp_s = max(1, int(ttl_s))
        self._put_mem(jti, user_id=user_id, revoked=False, ttl_s=min(self._mem_ttl_s, float(exp_s)))
        safe_redis_call(
            lambda: (
                self._client.pipeline()
                .set(f"auth:session:{jti}", str(user_id), ex=exp_s)
                .sadd(f"auth:user-sessions:{user_id}", str(jti))
                .expire(f"auth:user-sessions:{user_id}", exp_s)
                .execute()
            ),
            list,
        )

    def is_session_revoked(
        self,
        user_id: str,
        jti: str | None,
        canonical_revoked: set[str] | None = None,
        *,
        issued_at: float | int | None = None,
    ) -> bool:
        if not jti:
            return False
        s_jti = str(jti)
        if canonical_revoked is not None and s_jti in canonical_revoked:
            self._put_mem(s_jti, user_id=user_id, revoked=True, ttl_s=60.0)
            return True
        now = time.time()
        with self._lock:
            cached = self._mem.get(s_jti)
            if cached is not None:
                if now <= cached["exp"]:
                    return bool(cached["revoked"])
                self._mem.pop(s_jti, None)
        raw_tuple: Any = safe_redis_call(
            lambda: self._client.mget(
                f"auth:revoked:{s_jti}", f"auth:session:{s_jti}", f"auth:user-revoked-after:{user_id}"
            ),
            lambda: [None, None, None],
        )
        rev_raw, sess_raw, cut_raw = raw_tuple
        is_rev = rev_raw == "1"
        if not is_rev and issued_at is not None and cut_raw is not None and sess_raw is None:
            try:
                is_rev = float(issued_at) <= float(cut_raw)
            except (TypeError, ValueError) as exc:
                _LOGGER.warning("Ignored corrupt session revocation timestamp cut_raw=%r: %s", cut_raw, exc)
        if is_rev and canonical_revoked is not None:
            canonical_revoked.add(s_jti)
        self._put_mem(s_jti, user_id=user_id, revoked=is_rev, ttl_s=60.0 if is_rev else self._mem_ttl_s)
        return is_rev

    def revoke_jti(
        self, jti: str, *, user_id: str | None = None, ttl_s: int = 86400, canonical_revoked: set[str] | None = None
    ) -> None:
        if not jti:
            return
        s_jti = str(jti)
        uid = str(user_id or "")
        with self._lock:
            if not uid and s_jti in self._mem:
                uid = str(self._mem[s_jti].get("user_id") or "")
        if not uid:
            uid = str(safe_redis_call(lambda: self._client.get(f"auth:session:{s_jti}"), lambda: None) or "")
        if canonical_revoked is not None:
            canonical_revoked.add(s_jti)
        self._put_mem(s_jti, user_id=uid, revoked=True, ttl_s=float(ttl_s))
        pipe = (
            self._client.pipeline()
            .set(f"auth:revoked:{s_jti}", "1", ex=max(1, int(ttl_s)))
            .delete(f"auth:session:{s_jti}")
        )
        if uid:
            pipe.srem(f"auth:user-sessions:{uid}", s_jti)
        safe_redis_call(pipe.execute, list)

    def revoke_all_user_sessions(
        self, user_id: str, *, canonical_revoked: set[str] | None = None, ttl_s: int = 86400
    ) -> int:
        uid = str(user_id)
        jtis = set(safe_redis_call(lambda: self._client.smembers(f"auth:user-sessions:{uid}"), list))
        with self._lock:
            jtis.update(k for k, v in self._mem.items() if v.get("user_id") == uid)
            for jti in jtis:
                if canonical_revoked is not None:
                    canonical_revoked.add(jti)
                self._put_mem(jti, user_id=uid, revoked=True, ttl_s=float(ttl_s))
        exp_s = max(1, int(ttl_s))
        pipe = self._client.pipeline().set(f"auth:user-revoked-after:{uid}", f"{time.time():.6f}", ex=exp_s)
        for jti in jtis:
            pipe.set(f"auth:revoked:{jti}", "1", ex=exp_s).delete(f"auth:session:{jti}")
        pipe.delete(f"auth:user-sessions:{uid}")
        safe_redis_call(pipe.execute, list)
        return len(jtis)

    def clear(self) -> None:
        with self._lock:
            self._mem.clear()


session_micro_cache = SessionMicroCache()


class DirectoryMicroCache:
    """Micro-cache storing projected base member records prior to viewer-specific masking."""

    def __init__(
        self,
        client: RedisClientProxy = redis_client,
        *,
        ttl_s: float = DIRECTORY_CACHE_TTL_S,
    ) -> None:
        self._lock = threading.Lock()
        self._client = client
        self._ttl_s = ttl_s
        self._expires_at = 0.0
        self._entries: list[dict[str, Any]] | None = None

    def get_or_build(self, builder: Callable[[], list[dict[str, Any]]]) -> list[dict[str, Any]]:
        now = time.time()
        with self._lock:
            if self._entries is not None and now < self._expires_at:
                return [dict(item) for item in self._entries]
        raw = safe_redis_call(lambda: self._client.get(DIRECTORY_CACHE_KEY), lambda: None)
        if isinstance(raw, str) and raw:
            try:
                parsed = json.loads(raw)
                if isinstance(parsed, list):
                    rows = [dict(item) for item in parsed if isinstance(item, dict)]
                    with self._lock:
                        self._entries = rows
                        self._expires_at = time.time() + self._ttl_s
                    return [dict(item) for item in rows]
            except (ValueError, TypeError) as exc:
                _LOGGER.warning("Directory cache JSON parse failed: %s", type(exc).__name__)
        built = [dict(item) for item in builder()]
        if not built:
            return []
        with self._lock:
            self._entries = built
            self._expires_at = time.time() + self._ttl_s
        safe_redis_call(
            lambda: self._client.set(DIRECTORY_CACHE_KEY, json.dumps(built), ex=max(1, int(self._ttl_s + 1))),
            lambda: None,
        )
        return [dict(item) for item in built]

    def invalidate_local(self) -> None:
        with self._lock:
            self._entries = None
            self._expires_at = 0.0

    def invalidate(self) -> None:
        self.invalidate_local()
        safe_redis_call(lambda: self._client.delete(DIRECTORY_CACHE_KEY), lambda: 0)


directory_micro_cache = DirectoryMicroCache()
