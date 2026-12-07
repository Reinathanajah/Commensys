"""Canonical DB-to-Redis union hydration and snapshot helpers for user relations."""

from __future__ import annotations

import time
from typing import Any

from ..redis_client import RedisClientProxy, safe_redis_call
from .block_pairs import BLOCK_FWD, BLOCK_REV, MUTE_FWD, MUTE_REV, REL_SYNC_TTL_S, _sync_relation_from_store


def hydrate_relations(
    blocks: set[tuple[str, str]],
    mutes: set[tuple[str, str]],
    client: RedisClientProxy,
    store: Any,
    *,
    tz_map: dict[str, tuple[int, str]] | None = None,
    sync_at: dict[str, float] | None = None,
) -> None:
    if store is None:
        return
    if hasattr(store, "load_user_blocks"):
        for blocker_id, blocked_id in store.load_user_blocks():
            a, b = str(blocker_id).strip(), str(blocked_id).strip()
            if a and b and a != b:
                blocks.add((a, b))
        if sync_at is not None:
            sync_at["load_user_blocks"] = time.monotonic()
    if hasattr(store, "load_user_mutes"):
        for muter_id, muted_id in store.load_user_mutes():
            a, b = str(muter_id).strip(), str(muted_id).strip()
            if a and b and a != b:
                mutes.add((a, b))
        if sync_at is not None:
            sync_at["load_user_mutes"] = time.monotonic()
    if tz_map is not None and hasattr(store, "load_user_timezones"):
        for uid, pair in store.load_user_timezones().items():
            tz_map[str(uid)] = (max(-720, min(840, int(pair[0]))), str(pair[1] or "")[:64])
    if not blocks and not mutes and not (tz_map or {}):
        return

    def _heal_redis() -> Any:
        pipe = client.pipeline()
        for a, b in blocks:
            pipe.sadd(f"{BLOCK_FWD}{a}", b).sadd(f"{BLOCK_REV}{b}", a)
        for a, b in mutes:
            pipe.sadd(f"{MUTE_FWD}{a}", b).sadd(f"{MUTE_REV}{b}", a)
        for uid, (off, name) in (tz_map or {}).items():
            pipe.set(f"tz:user:{uid}", f"{off}|{name}")
        return pipe.execute()

    safe_redis_call(_heal_redis, list)


def sync_user_timezone(
    tz_map: dict[str, tuple[int, str]],
    client: RedisClientProxy,
    store: Any,
    user_id: str,
    tz_offset_minutes: int,
    tz_name: str = "",
) -> tuple[int, str]:
    uid = str(user_id).strip()
    clamped = max(-720, min(840, int(tz_offset_minutes)))
    clean_name = str(tz_name or "").strip()[:64]
    if not uid:
        return (clamped, clean_name)
    prev = tz_map.get(uid)
    next_val = (clamped, clean_name or (prev[1] if prev else ""))
    if prev == next_val:
        return next_val
    tz_map[uid] = next_val
    if store is not None and hasattr(store, "upsert_user_timezone"):
        store.upsert_user_timezone(uid, next_val[0], next_val[1])
    safe_redis_call(lambda: client.set(f"tz:user:{uid}", f"{next_val[0]}|{next_val[1]}"), lambda: "OK")
    return next_val


def resolve_user_timezone(
    tz_map: dict[str, tuple[int, str]],
    client: RedisClientProxy,
    store: Any,
    user_id: str,
    *,
    default_offset: int = 420,
) -> tuple[int, str]:
    uid = str(user_id).strip()
    if not uid:
        return (default_offset, "")
    if uid in tz_map:
        return tz_map[uid]
    raw = safe_redis_call(lambda: client.get(f"tz:user:{uid}"), lambda: None)
    if isinstance(raw, str) and "|" in raw:
        off_s, name_s = raw.split("|", 1)
        if off_s.lstrip("-").isdigit():
            tz_map[uid] = (max(-720, min(840, int(off_s))), name_s[:64])
            return tz_map[uid]
    if store is not None and hasattr(store, "load_user_timezones"):
        loaded = store.load_user_timezones()
        for k, pair in loaded.items():
            tz_map[str(k)] = (max(-720, min(840, int(pair[0]))), str(pair[1] or "")[:64])
        if uid in tz_map:
            return tz_map[uid]
    tz_map[uid] = (default_offset, "")
    return tz_map[uid]


def collect_user_relations(
    blocks: set[tuple[str, str]],
    mutes: set[tuple[str, str]],
    client: RedisClientProxy,
    store: Any,
    versions: dict[str, int],
    user_id: str,
    *,
    sync_at: dict[str, float] | None = None,
) -> dict[str, Any]:
    uid = str(user_id).strip()
    if not uid:
        return {"blocked_users": [], "blocked_by_users": [], "muted_users": [], "version": 0}
    now = time.monotonic()
    stale = sync_at is None or any(
        (now - float(sync_at.get(k, 0.0))) >= REL_SYNC_TTL_S for k in ("load_user_blocks", "load_user_mutes")
    )
    if stale:
        hydrate_relations(blocks, mutes, client, store, sync_at=sync_at)
    res = safe_redis_call(
        lambda: (
            client.pipeline()
            .smembers(f"{BLOCK_FWD}{uid}")
            .smembers(f"{BLOCK_REV}{uid}")
            .smembers(f"{MUTE_FWD}{uid}")
            .get(f"relation:version:{uid}")
            .execute()
        ),
        lambda: [[], [], [], None],
    )
    r_blk = {str(x) for x in (res[0] or ())} | {b for a, b in blocks if a == uid}
    r_blk_by = {str(x) for x in (res[1] or ())} | {a for a, b in blocks if b == uid}
    r_mute = {str(x) for x in (res[2] or ())} | {b for a, b in mutes if a == uid}
    r_ver = int(res[3]) if len(res) > 3 and res[3] is not None and str(res[3]).lstrip("-").isdigit() else 0
    return {
        "blocked_users": sorted(r_blk),
        "blocked_by_users": sorted(r_blk_by),
        "muted_users": sorted(r_mute),
        "version": max(r_ver, int(versions.get(uid, 0))),
    }


def sync_fallback_relations_once(fallback_store: Any, *, viewer_id: str = "") -> None:
    """Sync blocks & mutes from StateStore (and Redis) once per request batch."""
    now = time.monotonic()
    with fallback_store._lock:
        store, sync_at = fallback_store._store_ref, fallback_store._rel_sync_at
        _sync_relation_from_store(fallback_store._blocks, "load_user_blocks", store, None)
        _sync_relation_from_store(fallback_store._mutes, "load_user_mutes", store, None)
        sync_at["load_user_blocks"] = sync_at["load_user_mutes"] = now
    uid = str(viewer_id or "").strip()
    if uid and not fallback_store._client.using_fallback:
        res = safe_redis_call(
            lambda: (
                fallback_store._client.pipeline()
                .smembers(f"{BLOCK_FWD}{uid}")
                .smembers(f"{BLOCK_REV}{uid}")
                .smembers(f"{MUTE_FWD}{uid}")
                .execute()
            ),
            lambda: [[], [], []],
        )
        with fallback_store._lock:
            fallback_store._blocks.update((uid, str(b)) for b in (res[0] or ()))
            fallback_store._blocks.update((str(a), uid) for a in (res[1] or ()))
            fallback_store._mutes.update((uid, str(m)) for m in (res[2] or ()))
