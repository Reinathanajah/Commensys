"""Core bounded KV store, Lua scripts, Haversine helper, and pipeline for MemoryRedisFallback."""

from __future__ import annotations

from collections import OrderedDict
import threading
import time
from typing import Any

from .collections_ops import (
    MemoryCollectionsMixin,
    collection_stores,
    expire_any_key,
    scan_live_keys,
    ttl_any_key,
)

MAX_MEM_KEYS = 10_000

INCR_WITH_TTL_LUA = """
local current = redis.call("INCR", KEYS[1])
if current == 1 then
    redis.call("EXPIRE", KEYS[1], ARGV[1])
end
local ttl = redis.call("TTL", KEYS[1])
return {current, ttl}
""".strip()

CONSUME_IF_MATCH_LUA = """
if redis.call("GET", KEYS[1]) == ARGV[1] then
    redis.call("DEL", KEYS[1])
    return 1
end
return 0
""".strip()

TOGGLE_USER_RELATION_LUA = """
if ARGV[3] == "1" then
    redis.call("SADD", KEYS[1], ARGV[2])
    redis.call("SADD", KEYS[2], ARGV[1])
else
    redis.call("SREM", KEYS[1], ARGV[2])
    redis.call("SREM", KEYS[2], ARGV[1])
end
local ver = redis.call("INCR", KEYS[3])
for i = 4, #KEYS do
    redis.call("DEL", KEYS[i])
end
return ver
""".strip()

PUSH_USER_NOTIF_LUA = """
if redis.call("SADD", KEYS[3], ARGV[1]) == 0 then
    return 0
end
local seq = redis.call("INCR", KEYS[1])
redis.call("LPUSH", KEYS[2], tostring(seq) .. "|" .. ARGV[2])
redis.call("LTRIM", KEYS[2], 0, tonumber(ARGV[3]))
redis.call("EXPIRE", KEYS[1], tonumber(ARGV[4]))
redis.call("EXPIRE", KEYS[2], tonumber(ARGV[4]))
redis.call("EXPIRE", KEYS[3], tonumber(ARGV[4]))
return seq
""".strip()

RENEW_OR_ACQUIRE_LEADER_LUA = """
local cur = redis.call("GET", KEYS[1])
if (not cur) or (cur == ARGV[1]) then
    redis.call("SET", KEYS[1], ARGV[1], "EX", tonumber(ARGV[2]))
    return 1
end
return 0
""".strip()


def _norm_lua(script: str) -> str:
    return " ".join(script.split()).upper()


_NORM_INCR_TTL = _norm_lua(INCR_WITH_TTL_LUA)
_NORM_CONSUME_MATCH = _norm_lua(CONSUME_IF_MATCH_LUA)
_NORM_TOGGLE_RELATION = _norm_lua(TOGGLE_USER_RELATION_LUA)
_NORM_PUSH_USER_NOTIF = _norm_lua(PUSH_USER_NOTIF_LUA)
_NORM_RENEW_LEADER = _norm_lua(RENEW_OR_ACQUIRE_LEADER_LUA)


def eval_lua_script(store: Any, script: str, numkeys: int, *keys_and_args: Any) -> Any:
    keys = [str(x) for x in keys_and_args[:numkeys]]
    argv = [str(x) for x in keys_and_args[numkeys:]]
    norm = _norm_lua(script)
    if norm == _NORM_INCR_TTL and keys:
        val = store.incr(keys[0])
        if val == 1 and argv:
            store.expire(keys[0], float(argv[0]))
        return [val, store.ttl(keys[0])]
    if norm == _NORM_CONSUME_MATCH and keys and argv:
        if store.get(keys[0]) == argv[0]:
            store.delete(keys[0])
            return 1
        return 0
    if norm == _NORM_TOGGLE_RELATION and len(keys) >= 3 and len(argv) >= 3:
        if argv[2] == "1":
            store.sadd(keys[0], argv[1])
            store.sadd(keys[1], argv[0])
        else:
            store.srem(keys[0], argv[1])
            store.srem(keys[1], argv[0])
        ver = int(store.incr(keys[2]))
        if len(keys) > 3:
            store.delete(*keys[3:])
        return ver
    if norm == _NORM_PUSH_USER_NOTIF and len(keys) >= 3 and len(argv) >= 4:
        if store.sadd(keys[2], argv[0]) == 0:
            return 0
        seq = int(store.incr(keys[0]))
        store.lpush(keys[1], f"{seq}|{argv[1]}")
        store.ltrim(keys[1], 0, int(argv[2]))
        ttl_s = float(argv[3])
        for key in keys[:3]:
            store.expire(key, ttl_s)
        return seq
    if norm == _NORM_RENEW_LEADER and keys and len(argv) >= 2:
        cur = store.get(keys[0])
        if cur is None or cur == argv[0]:
            store.set(keys[0], argv[0], ex=float(argv[1]))
            return 1
        return 0
    raise ValueError("Unsupported Lua script in MemoryRedisFallback")


class MemoryRedisFallback(MemoryCollectionsMixin):
    """Thread-safe bounded in-memory Redis-compatible fallback (Kalceria architecture)."""

    def __init__(self, max_keys: int = MAX_MEM_KEYS) -> None:
        self._lock = threading.RLock()
        self._max_keys = max_keys
        self.kv: OrderedDict[str, dict[str, Any]] = OrderedDict()
        self.sets: OrderedDict[str, set[str]] = OrderedDict()
        self.zsets: OrderedDict[str, dict[str, float]] = OrderedDict()
        self.geo: OrderedDict[str, dict[str, tuple[float, float]]] = OrderedDict()
        self.lists: OrderedDict[str, list[str]] = OrderedDict()
        self.hashes: OrderedDict[str, dict[str, str]] = OrderedDict()
        self.collection_exp: dict[str, float] = {}

    def _is_expired(self, key: str, now: float | None = None) -> bool:
        entry = self.kv.get(key)
        if entry is not None and entry.get("exp") and (now or time.time()) > entry["exp"]:
            self.kv.pop(key, None)
            return True
        return False

    def _prune_kv(self, now: float) -> None:
        if len(self.kv) < self._max_keys:
            return
        for k in [k for k, v in self.kv.items() if v.get("exp") and now > v["exp"]]:
            self.kv.pop(k, None)
        while len(self.kv) >= self._max_keys:
            self.kv.popitem(last=False)

    def get(self, key: str) -> str | None:
        with self._lock:
            if self._is_expired(key):
                return None
            entry = self.kv.get(key)
            return entry["val"] if entry is not None else None

    def set(
        self, key: str, val: Any, *args: Any, ex: float | None = None, px: int | None = None, nx: bool = False
    ) -> str | None:
        with self._lock:
            now = time.time()
            self._is_expired(key, now)
            tokens = [str(a).upper() for a in args]
            if (nx or "NX" in tokens) and key in self.kv:
                return None
            exp = (now + float(ex)) if ex is not None else ((now + float(px) / 1000.0) if px is not None else None)
            for idx, tok in enumerate(tokens):
                if tok == "EX" and idx + 1 < len(args):
                    exp = now + float(args[idx + 1])
                elif tok == "PX" and idx + 1 < len(args):
                    exp = now + float(args[idx + 1]) / 1000.0
            self._prune_kv(now)
            self.kv[key] = {"val": str(val), "exp": exp}
            self.kv.move_to_end(key)
            return "OK"

    def setex(self, key: str, seconds: int | float, val: Any) -> str:
        self.set(key, val, ex=float(seconds))
        return "OK"

    def incr(self, key: str) -> int:
        with self._lock:
            now = time.time()
            self._is_expired(key, now)
            entry = self.kv.get(key)
            if entry is None:
                self._prune_kv(now)
            nxt = (int(entry["val"]) if entry and str(entry["val"]).lstrip("-").isdigit() else 0) + 1
            self.kv[key] = {"val": str(nxt), "exp": entry["exp"] if entry else None}
            self.kv.move_to_end(key)
            return nxt

    def delete(self, *keys: str) -> int:
        with self._lock:
            flat = [str(k) for arg in keys for k in (arg if isinstance(arg, (list, tuple, set)) else [arg])]
            stores = (self.kv, *collection_stores(self))
            removed = sum(1 for k in flat if any(s.pop(k, None) is not None for s in stores))
            for k in flat:
                self.collection_exp.pop(k, None)
            return removed

    def mget(self, *keys: Any) -> list[str | None]:
        flat = [k for arg in keys for k in (arg if isinstance(arg, (list, tuple)) else [arg])]
        return [self.get(str(k)) for k in flat]

    def expire(self, key: str, seconds: int | float) -> int:
        with self._lock:
            return expire_any_key(self, key, seconds)

    def ttl(self, key: str) -> int:
        with self._lock:
            return ttl_any_key(self, key)

    def keys(self, pattern: str = "*") -> list[str]:
        with self._lock:
            return scan_live_keys(self, pattern)

    def ping(self) -> str:
        return "PONG"

    def eval(self, script: str, numkeys: int, *keys_and_args: Any) -> Any:
        with self._lock:
            return eval_lua_script(self, script, numkeys, *keys_and_args)

    def pipeline(self) -> _MemoryPipeline:
        return _MemoryPipeline(self)

    def clear(self) -> None:
        with self._lock:
            self.kv.clear()
            self.collection_exp.clear()
            for s in collection_stores(self):
                s.clear()


class _MemoryPipeline:
    def __init__(self, store: MemoryRedisFallback) -> None:
        self._store = store
        self.ops: list[tuple[str, tuple[Any, ...], dict[str, Any]]] = []

    def __getattr__(self, name: str) -> Any:
        target = "delete" if name == "del" else name

        def _enqueue(*a: Any, **kw: Any) -> _MemoryPipeline:
            self.ops.append((target, a, kw))
            return self

        return _enqueue

    def execute(self) -> list[Any]:
        return [getattr(self._store, cmd)(*args, **kwargs) for cmd, args, kwargs in self.ops]
