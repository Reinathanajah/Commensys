"""Dual-write & union read-through invariants for event-scoped call blocks and user encounters."""

from __future__ import annotations

from datetime import datetime, UTC
import json
import time
from typing import Any

from ..redis_client import RedisClientProxy, safe_redis_call
from .block_pairs import REL_SYNC_TTL_S

EVENT_BLK_FWD = "event_blocks:blocker:"
EVENT_BLK_REV = "event_blocks:blocked:"
ENCOUNTERS_VIEWER = "encounters:viewer:"


def _tok(event_id: str, peer_id: str) -> str:
    return f"{event_id}|{peer_id}"


def _parse_tok(raw: str) -> tuple[str, str] | None:
    if "|" not in raw:
        return None
    ev, peer = raw.split("|", 1)
    ev, peer = ev.strip(), peer.strip()
    return (ev, peer) if ev and peer else None


def hydrate_encounters_and_event_blocks(
    event_blocks: set[tuple[str, str, str]],
    encounters: dict[str, dict[str, dict[str, Any]]],
    client: RedisClientProxy,
    store: Any,
    *,
    sync_at: dict[str, float] | None = None,
) -> None:
    if store is None:
        return
    now = time.monotonic()
    if hasattr(store, "load_event_call_blocks"):
        event_blocks.clear()
        for blocker_id, blocked_id, event_id in store.load_event_call_blocks():
            a, b, ev = str(blocker_id).strip(), str(blocked_id).strip(), str(event_id).strip()
            if a and b and ev and a != b:
                event_blocks.add((a, b, ev))
        if sync_at is not None:
            sync_at["load_event_call_blocks"] = now
    if hasattr(store, "load_user_encounters"):
        encounters.clear()
        for row in store.load_user_encounters():
            v = str(row.get("viewer_id") or "").strip()
            t = str(row.get("target_id") or "").strip()
            if v and t and v != t:
                encounters.setdefault(v, {})[t] = {
                    "viewer_id": v,
                    "target_id": t,
                    "last_event_id": row.get("last_event_id"),
                    "source": str(row.get("source") or "profile_view"),
                    "encountered_at": str(row.get("encountered_at") or ""),
                }
        if sync_at is not None:
            sync_at["load_user_encounters"] = now

    if not event_blocks and not encounters:
        return

    def _heal() -> Any:
        pipe = client.pipeline()
        for a, b, ev in event_blocks:
            pipe.sadd(f"{EVENT_BLK_FWD}{a}", _tok(ev, b)).sadd(f"{EVENT_BLK_REV}{b}", _tok(ev, a))
        for v, targets in encounters.items():
            for t, rec in targets.items():
                pipe.hset(f"{ENCOUNTERS_VIEWER}{v}", t, json.dumps(rec, separators=(",", ":")))
        return pipe.execute()

    safe_redis_call(_heal, list)


def mutate_event_call_block(
    event_blocks: set[tuple[str, str, str]],
    client: RedisClientProxy,
    store: Any,
    versions: dict[str, int],
    *,
    blocker_id: str,
    blocked_id: str,
    event_id: str,
    active: bool,
) -> int:
    a, b, ev = str(blocker_id).strip(), str(blocked_id).strip(), str(event_id).strip()
    if not a or not b or not ev or a == b:
        return int(versions.get(a, 0))
    if store is not None:
        fn = getattr(store, "upsert_event_call_block" if active else "delete_event_call_block", None)
        if fn is not None:
            fn(a, b, ev)
    if active:
        event_blocks.add((a, b, ev))
    else:
        event_blocks.discard((a, b, ev))
    next_local = versions.get(a, 0) + 1

    def _redis_mut() -> int:
        pipe = client.pipeline()
        if active:
            pipe.sadd(f"{EVENT_BLK_FWD}{a}", _tok(ev, b)).sadd(f"{EVENT_BLK_REV}{b}", _tok(ev, a))
        else:
            pipe.srem(f"{EVENT_BLK_FWD}{a}", _tok(ev, b)).srem(f"{EVENT_BLK_REV}{b}", _tok(ev, a))
        pipe.incr(f"relation:version:{a}")
        res = pipe.execute()
        return int(res[-1]) if res and str(res[-1]).lstrip("-").isdigit() else next_local

    ver = safe_redis_call(_redis_mut, lambda: next_local)
    versions[a] = max(next_local, int(ver or next_local))
    return versions[a]


def check_event_call_block(
    event_blocks: set[tuple[str, str, str]],
    client: RedisClientProxy,
    blocker_id: str,
    blocked_id: str,
    event_id: str,
    *,
    store: Any = None,
    sync_at: dict[str, float] | None = None,
    fresh: bool = False,
) -> bool:
    a, b, ev = str(blocker_id).strip(), str(blocked_id).strip(), str(event_id).strip()
    if not a or not b or not ev or a == b:
        return False
    now = time.monotonic()
    need_sync = fresh or sync_at is None or (now - float(sync_at.get("load_event_call_blocks", 0.0))) >= REL_SYNC_TTL_S
    if store is not None and hasattr(store, "load_event_call_blocks") and need_sync:
        rows = {
            (str(r0).strip(), str(r1).strip(), str(r2).strip())
            for r0, r1, r2 in store.load_event_call_blocks()
            if str(r0).strip() and str(r1).strip() and str(r2).strip()
        }
        event_blocks.clear()
        event_blocks.update(rows)
        if sync_at is not None:
            sync_at["load_event_call_blocks"] = now
    if (a, b, ev) in event_blocks:
        return True
    hit = safe_redis_call(lambda: int(client.sismember(f"{EVENT_BLK_FWD}{a}", _tok(ev, b)) or 0), lambda: 0)
    if hit == 1:
        event_blocks.add((a, b, ev))
        return True
    return False


def list_event_blocks_for_blocker(
    event_blocks: set[tuple[str, str, str]],
    client: RedisClientProxy,
    blocker_id: str,
    *,
    store: Any = None,
    sync_at: dict[str, float] | None = None,
) -> list[dict[str, str]]:
    a = str(blocker_id).strip()
    if not a:
        return []
    now = time.monotonic()
    stale = sync_at is None or (now - float(sync_at.get("load_event_call_blocks", 0.0))) >= REL_SYNC_TTL_S
    if stale and store is not None and hasattr(store, "load_event_call_blocks"):
        hydrate_encounters_and_event_blocks(event_blocks, {}, client, store, sync_at=sync_at)
    pairs = {(ev, b) for blk, b, ev in event_blocks if blk == a}
    raw_members = safe_redis_call(lambda: client.smembers(f"{EVENT_BLK_FWD}{a}"), set) or ()
    for item in raw_members:
        parsed = _parse_tok(str(item))
        if parsed is not None:
            pairs.add(parsed)
    return [{"event_id": ev, "blocked_user_id": b} for ev, b in sorted(pairs)]


def record_user_encounter_entry(
    encounters: dict[str, dict[str, dict[str, Any]]],
    client: RedisClientProxy,
    store: Any,
    *,
    viewer_id: str,
    target_id: str,
    event_id: str | None = None,
    source: str = "profile_view",
) -> dict[str, Any] | None:
    v, t = str(viewer_id).strip(), str(target_id).strip()
    ev = str(event_id).strip() if event_id else None
    src = str(source or "profile_view").strip() or "profile_view"
    if not v or not t or v == t:
        return None
    stamp = datetime.now(UTC).isoformat()
    rec = {"viewer_id": v, "target_id": t, "last_event_id": ev, "source": src, "encountered_at": stamp}
    if store is not None and hasattr(store, "upsert_user_encounter"):
        rec = store.upsert_user_encounter(v, t, event_id=ev, source=src, encountered_at=stamp)
    encounters.setdefault(v, {})[t] = dict(rec)
    safe_redis_call(
        lambda: client.hset(f"{ENCOUNTERS_VIEWER}{v}", t, json.dumps(rec, separators=(",", ":"))),
        lambda: 1,
    )
    return dict(rec)


def list_user_encounter_entries(
    encounters: dict[str, dict[str, dict[str, Any]]],
    client: RedisClientProxy,
    store: Any,
    viewer_id: str,
    *,
    sync_at: dict[str, float] | None = None,
) -> list[dict[str, Any]]:
    v = str(viewer_id).strip()
    if not v:
        return []
    now = time.monotonic()
    stale = sync_at is None or (now - float(sync_at.get("load_user_encounters", 0.0))) >= REL_SYNC_TTL_S
    if stale and store is not None and hasattr(store, "load_user_encounters"):
        encounters.clear()
        for row in store.load_user_encounters():
            rv, rt = str(row.get("viewer_id") or "").strip(), str(row.get("target_id") or "").strip()
            if rv and rt and rv != rt:
                encounters.setdefault(rv, {})[rt] = dict(row)
        if sync_at is not None:
            sync_at["load_user_encounters"] = now
    merged: dict[str, dict[str, Any]] = {t: dict(r) for t, r in (encounters.get(v) or {}).items()}
    raw_hash = safe_redis_call(lambda: client.hgetall(f"{ENCOUNTERS_VIEWER}{v}"), dict) or {}
    if isinstance(raw_hash, dict):
        for t_key, raw_val in raw_hash.items():
            t = str(t_key).strip()
            if not t or t == v or t in merged:
                continue
            try:
                parsed = json.loads(raw_val) if isinstance(raw_val, str) else dict(raw_val)
                if isinstance(parsed, dict):
                    merged[t] = parsed
            except (ValueError, TypeError):
                continue
    return sorted(merged.values(), key=lambda r: str(r.get("encountered_at") or ""), reverse=True)


class EncountersFallbackMixin:
    """Thread-safe fallback store mixin for event-scoped call blocks and user encounters."""

    _lock: Any
    _client: RedisClientProxy
    _store_ref: Any
    _rel_ver: dict[str, int]
    _rel_sync_at: dict[str, float]
    _event_call_blocks: set[tuple[str, str, str]]
    _encounters: dict[str, dict[str, dict[str, Any]]]

    def is_directed_block(self, blocker_id: str, target_id: str, *, fresh: bool = False) -> bool:
        raise NotImplementedError

    def record_event_call_block(self, blocker_id: str, blocked_id: str, event_id: str) -> int:
        with self._lock:
            return mutate_event_call_block(
                self._event_call_blocks,
                self._client,
                self._store_ref,
                self._rel_ver,
                blocker_id=blocker_id,
                blocked_id=blocked_id,
                event_id=event_id,
                active=True,
            )

    def unrecord_event_call_block(self, blocker_id: str, blocked_id: str, event_id: str) -> int:
        with self._lock:
            return mutate_event_call_block(
                self._event_call_blocks,
                self._client,
                self._store_ref,
                self._rel_ver,
                blocker_id=blocker_id,
                blocked_id=blocked_id,
                event_id=event_id,
                active=False,
            )

    def is_event_call_blocked(self, blocker_id: str, blocked_id: str, event_id: str, *, fresh: bool = False) -> bool:
        with self._lock:
            return check_event_call_block(
                self._event_call_blocks,
                self._client,
                blocker_id,
                blocked_id,
                event_id,
                store=self._store_ref,
                sync_at=self._rel_sync_at,
                fresh=fresh,
            )

    def is_call_blocked_for_event(
        self, blocker_id: str, blocked_id: str, event_id: str, *, fresh: bool = False
    ) -> bool:
        return self.is_directed_block(blocker_id, blocked_id, fresh=fresh) or self.is_event_call_blocked(
            blocker_id, blocked_id, event_id, fresh=fresh
        )

    def record_encounter(
        self, viewer_id: str, target_id: str, *, event_id: str | None = None, source: str = "profile_view"
    ) -> dict[str, Any] | None:
        with self._lock:
            return record_user_encounter_entry(
                self._encounters,
                self._client,
                self._store_ref,
                viewer_id=viewer_id,
                target_id=target_id,
                event_id=event_id,
                source=source,
            )

    def list_encounters(self, viewer_id: str) -> list[dict[str, Any]]:
        with self._lock:
            return list_user_encounter_entries(
                self._encounters, self._client, self._store_ref, viewer_id, sync_at=self._rel_sync_at
            )
