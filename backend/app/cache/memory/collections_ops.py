"""TTL expiration, LRU bounds, Set/ZSet, and Geo/List/Hash operations for MemoryRedisFallback."""

from __future__ import annotations

from collections import OrderedDict
import fnmatch
import math
import time
from typing import Any


def haversine_distance(lat1: float, lon1: float, lat2: float, lon2: float, unit: str = "m") -> float:
    r_m = 6371000.0
    d_lat, d_lon = math.radians(lat2 - lat1), math.radians(lon2 - lon1)
    a = (
        math.sin(d_lat / 2) ** 2
        + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(d_lon / 2) ** 2
    )
    dist_m = r_m * 2 * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))
    return dist_m / 1000.0 if unit.lower() == "km" else dist_m


def collection_stores(store: Any) -> tuple[OrderedDict[str, Any], ...]:
    return (store.sets, store.zsets, store.geo, store.lists, store.hashes)


def purge_collection_key(store: Any, key: str, now: float | None = None) -> bool:
    exp = store.collection_exp.get(key)
    if exp is not None and (now or time.time()) > exp:
        store.collection_exp.pop(key, None)
        for col in collection_stores(store):
            col.pop(key, None)
        return True
    return False


def ensure_collection_slot(store: Any, target: OrderedDict[str, Any], key: str, factory: Any) -> Any:
    now = time.time()
    purge_collection_key(store, key, now)
    if key not in target and len(target) >= store._max_keys:
        for k in list(target):
            if purge_collection_key(store, k, now):
                continue
        while len(target) >= store._max_keys:
            evicted, _ = target.popitem(last=False)
            if not any(evicted in s for s in collection_stores(store)):
                store.collection_exp.pop(evicted, None)
    val = target.setdefault(key, factory())
    target.move_to_end(key)
    return val


def expire_any_key(store: Any, key: str, seconds: int | float) -> int:
    now = time.time()
    if not store._is_expired(key, now) and key in store.kv:
        store.kv[key]["exp"] = now + float(seconds)
        store.kv.move_to_end(key)
        return 1
    purge_collection_key(store, key, now)
    if any(key in s for s in collection_stores(store)):
        store.collection_exp[key] = now + float(seconds)
        return 1
    return 0


def ttl_any_key(store: Any, key: str) -> int:
    now = time.time()
    if not store._is_expired(key, now) and key in store.kv:
        exp = store.kv[key].get("exp")
        return max(0, int(math.ceil(exp - now))) if exp else -1
    purge_collection_key(store, key, now)
    if any(key in s for s in collection_stores(store)):
        exp = store.collection_exp.get(key)
        return max(0, int(math.ceil(exp - now))) if exp else -1
    return -2


def scan_live_keys(store: Any, pattern: str = "*") -> list[str]:
    now = time.time()
    for k in list(store.kv):
        store._is_expired(k, now)
    for k in list(store.collection_exp):
        purge_collection_key(store, k, now)
    keys = set(store.kv.keys())
    for col in collection_stores(store):
        keys.update(col.keys())
    return sorted(k for k in keys if fnmatch.fnmatchcase(k, pattern))


def _flat(items: tuple[Any, ...]) -> list[str]:
    return [str(x) for a in items for x in (a if isinstance(a, (list, tuple, set)) else [a])]


def _bound_val(raw: Any) -> float:
    s = str(raw).strip()
    return float(s[1:]) if s.startswith("(") else float(s)


class MemoryCollectionsMixin:
    _lock: Any
    sets: OrderedDict[str, set[str]]
    zsets: OrderedDict[str, dict[str, float]]
    geo: OrderedDict[str, dict[str, tuple[float, float]]]
    lists: OrderedDict[str, list[str]]
    hashes: OrderedDict[str, dict[str, str]]

    def sadd(self, key: str, *members: Any) -> int:
        with self._lock:
            s = ensure_collection_slot(self, self.sets, key, set)
            before = len(s)
            s.update(_flat(members))
            return len(s) - before

    def srem(self, key: str, *members: Any) -> int:
        with self._lock:
            purge_collection_key(self, key)
            s = self.sets.get(key)
            if not s:
                return 0
            removed = 0
            for m in _flat(members):
                if m in s:
                    s.discard(m)
                    removed += 1
            return removed

    def smembers(self, key: str) -> list[str]:
        with self._lock:
            purge_collection_key(self, key)
            return sorted(self.sets.get(key, set()))

    def sismember(self, key: str, member: Any) -> int:
        with self._lock:
            purge_collection_key(self, key)
            return 1 if str(member) in self.sets.get(key, set()) else 0

    def scard(self, key: str) -> int:
        with self._lock:
            purge_collection_key(self, key)
            return len(self.sets.get(key, set()))

    def zadd(self, key: str, score_or_mapping: Any, member: Any = None) -> int:
        with self._lock:
            z = ensure_collection_slot(self, self.zsets, key, dict)
            if isinstance(score_or_mapping, dict):
                added = sum(1 for m in score_or_mapping if str(m) not in z)
                for m, sc in score_or_mapping.items():
                    z[str(m)] = float(sc)
                return added
            is_new = 1 if str(member) not in z else 0
            z[str(member)] = float(score_or_mapping)
            return is_new

    def zrange(self, key: str, start: int = 0, stop: int = -1) -> list[str]:
        with self._lock:
            purge_collection_key(self, key)
            members = [m for m, _ in sorted(self.zsets.get(key, {}).items(), key=lambda kv: kv[1])]
            return members[start : (len(members) if stop == -1 else stop + 1)]

    def zrangebyscore(self, key: str, min_score: Any, max_score: Any) -> list[str]:
        with self._lock:
            purge_collection_key(self, key)
            lo, hi = _bound_val(min_score), _bound_val(max_score)
            lo_ex, hi_ex = str(min_score).startswith("("), str(max_score).startswith("(")
            hits = [
                (m, s)
                for m, s in self.zsets.get(key, {}).items()
                if (s > lo if lo_ex else s >= lo) and (s < hi if hi_ex else s <= hi)
            ]
            return [m for m, _ in sorted(hits, key=lambda kv: kv[1])]

    def zremrangebyscore(self, key: str, min_score: Any, max_score: Any) -> int:
        with self._lock:
            purge_collection_key(self, key)
            z = self.zsets.get(key, {})
            victims = self.zrangebyscore(key, min_score, max_score)
            for m in victims:
                z.pop(m, None)
            return len(victims)

    def zrem(self, key: str, *members: Any) -> int:
        with self._lock:
            purge_collection_key(self, key)
            z, g = self.zsets.get(key, {}), self.geo.get(key, {})
            return sum(1 for sm in _flat(members) if ((z.pop(sm, None) is not None) | (g.pop(sm, None) is not None)))

    def publish(self, channel: str, message: Any) -> int:
        _ = (channel, message)
        return 0

    def geoadd(self, key: str, lon: float, lat: float, member: str) -> int:
        with self._lock:
            g = ensure_collection_slot(self, self.geo, key, dict)
            is_new = 1 if str(member) not in g else 0
            g[str(member)] = (float(lon), float(lat))
            return is_new

    def geopos(self, key: str, *members: str) -> list[list[str] | None]:
        with self._lock:
            purge_collection_key(self, key)
            g = self.geo.get(key, {})
            return [[str(g[str(m)][0]), str(g[str(m)][1])] if str(m) in g else None for m in members]

    def georadius(self, key: str, lon: float, lat: float, radius: float, unit: str = "m") -> list[list[str]]:
        with self._lock:
            purge_collection_key(self, key)
            hits = [
                (m, haversine_distance(float(lat), float(lon), pos[1], pos[0], unit))
                for m, pos in self.geo.get(key, {}).items()
            ]
            return [[m, f"{d:.4f}"] for m, d in sorted(hits, key=lambda x: x[1]) if d <= float(radius)]

    def lpush(self, key: str, *vals: Any) -> int:
        with self._lock:
            lst = ensure_collection_slot(self, self.lists, key, list)
            for v in vals:
                lst.insert(0, str(v))
            return len(lst)

    def rpush(self, key: str, *vals: Any) -> int:
        with self._lock:
            lst = ensure_collection_slot(self, self.lists, key, list)
            lst.extend(str(v) for v in vals)
            return len(lst)

    def lrange(self, key: str, start: int = 0, stop: int = -1) -> list[str]:
        with self._lock:
            purge_collection_key(self, key)
            lst = self.lists.get(key, [])
            return list(lst[start : (len(lst) if stop == -1 else stop + 1)])

    def ltrim(self, key: str, start: int, stop: int) -> str:
        with self._lock:
            purge_collection_key(self, key)
            if key in self.lists:
                self.lists[key] = self.lists[key][start : (len(self.lists[key]) if stop == -1 else stop + 1)]
            return "OK"

    def lindex(self, key: str, index: int) -> str | None:
        with self._lock:
            purge_collection_key(self, key)
            lst = self.lists.get(key, [])
            return lst[index] if -len(lst) <= index < len(lst) else None

    def hget(self, key: str, field: str) -> str | None:
        with self._lock:
            purge_collection_key(self, key)
            return self.hashes.get(key, {}).get(str(field))

    def hset(self, key: str, *args: Any, mapping: dict[str, Any] | None = None) -> int:
        with self._lock:
            h, pairs = ensure_collection_slot(self, self.hashes, key, dict), dict(mapping or {})
            if len(args) == 1 and isinstance(args[0], dict):
                pairs.update(args[0])
            else:
                pairs.update({str(args[i]): args[i + 1] for i in range(0, len(args) - 1, 2)})
            for fk, fv in pairs.items():
                h[str(fk)] = str(fv)
            return len(pairs)

    def hgetall(self, key: str) -> dict[str, str]:
        with self._lock:
            purge_collection_key(self, key)
            return dict(self.hashes.get(key, {}))

    def hdel(self, key: str, *fields: str) -> int:
        with self._lock:
            purge_collection_key(self, key)
            h = self.hashes.get(key, {})
            return sum(1 for f in fields if h.pop(str(f), None) is not None)

    def hincrby(self, key: str, field: str, increment: int = 1) -> int:
        with self._lock:
            h = ensure_collection_slot(self, self.hashes, key, dict)
            nxt = int(h.get(str(field), "0")) + int(increment)
            h[str(field)] = str(nxt)
            return nxt
