"""Pairwise block & event mute invariants with atomic Redis Lua + canonical SQLite/Postgres write-through."""

from __future__ import annotations

import time
from typing import Any

from ..memory import TOGGLE_USER_RELATION_LUA
from ..session_cache import HOT_CACHE_KEYS, directory_micro_cache
from ..redis_client import RedisClientProxy, safe_redis_call

BLOCK_FWD, BLOCK_REV = "blocks:blocker:", "blocks:blocked:"
MUTE_FWD, MUTE_REV = "mutes:muter:", "mutes:muted:"
REL_SYNC_TTL_S = 60.0


def _mutate_relation(
    local_set: set[tuple[str, str]],
    client: RedisClientProxy,
    store: Any,
    versions: dict[str, int],
    *,
    fwd: str,
    rev: str,
    upsert_fn: str,
    delete_fn: str,
    actor_id: str,
    target_id: str,
    active: bool,
) -> int:
    a, b = str(actor_id).strip(), str(target_id).strip()
    if not a or not b or a == b:
        return int(versions.get(a, 0))
    if store is not None:
        fn = getattr(store, upsert_fn if active else delete_fn, None)
        if fn is not None:
            fn(a, b)
    local_set.add((a, b)) if active else local_set.discard((a, b))
    directory_micro_cache.invalidate_local()
    ver_key = f"relation:version:{a}"
    keys = [f"{fwd}{a}", f"{rev}{b}", ver_key, *HOT_CACHE_KEYS]
    next_local = versions.get(a, 0) + 1
    res = safe_redis_call(
        lambda: int(
            client.eval(TOGGLE_USER_RELATION_LUA, len(keys), *keys, a, b, "1" if active else "0") or next_local
        ),
        lambda: next_local,
    )
    versions[a] = max(next_local, int(res or next_local))
    if rev == BLOCK_REV:
        peer_next = versions.get(b, 0) + 1
        peer_res = safe_redis_call(lambda: int(client.incr(f"relation:version:{b}") or peer_next), lambda: peer_next)
        versions[b] = max(peer_next, int(peer_res or peer_next))
    return versions[a]


def record_block_pair(
    blocks: set[tuple[str, str]],
    client: RedisClientProxy,
    blocker_id: str,
    blocked_id: str,
    *,
    store: Any = None,
    versions: dict[str, int] | None = None,
) -> int:
    return _mutate_relation(
        blocks,
        client,
        store,
        versions if versions is not None else {},
        fwd=BLOCK_FWD,
        rev=BLOCK_REV,
        upsert_fn="upsert_user_block",
        delete_fn="delete_user_block",
        actor_id=blocker_id,
        target_id=blocked_id,
        active=True,
    )


def unrecord_block_pair(
    blocks: set[tuple[str, str]],
    client: RedisClientProxy,
    blocker_id: str,
    blocked_id: str,
    *,
    store: Any = None,
    versions: dict[str, int] | None = None,
) -> int:
    return _mutate_relation(
        blocks,
        client,
        store,
        versions if versions is not None else {},
        fwd=BLOCK_FWD,
        rev=BLOCK_REV,
        upsert_fn="upsert_user_block",
        delete_fn="delete_user_block",
        actor_id=blocker_id,
        target_id=blocked_id,
        active=False,
    )


def record_mute_pair(
    mutes: set[tuple[str, str]],
    client: RedisClientProxy,
    muter_id: str,
    muted_id: str,
    *,
    store: Any = None,
    versions: dict[str, int] | None = None,
) -> int:
    return _mutate_relation(
        mutes,
        client,
        store,
        versions if versions is not None else {},
        fwd=MUTE_FWD,
        rev=MUTE_REV,
        upsert_fn="upsert_user_mute",
        delete_fn="delete_user_mute",
        actor_id=muter_id,
        target_id=muted_id,
        active=True,
    )


def unrecord_mute_pair(
    mutes: set[tuple[str, str]],
    client: RedisClientProxy,
    muter_id: str,
    muted_id: str,
    *,
    store: Any = None,
    versions: dict[str, int] | None = None,
) -> int:
    return _mutate_relation(
        mutes,
        client,
        store,
        versions if versions is not None else {},
        fwd=MUTE_FWD,
        rev=MUTE_REV,
        upsert_fn="upsert_user_mute",
        delete_fn="delete_user_mute",
        actor_id=muter_id,
        target_id=muted_id,
        active=False,
    )


def _sync_relation_from_store(
    local_set: set[tuple[str, str]],
    load_fn: str,
    store: Any,
    sync_at: dict[str, float] | None,
) -> bool:
    if store is None or not hasattr(store, load_fn):
        return False
    now = time.monotonic()
    if sync_at is not None and (now - float(sync_at.get(load_fn, 0.0))) < REL_SYNC_TTL_S:
        return True
    rows = {
        (a, b)
        for r1, r2 in getattr(store, load_fn)()
        for a, b in ((str(r1).strip(), str(r2).strip()),)
        if a and b and a != b
    }
    if hasattr(store, "upsert_user_block" if "block" in load_fn else "upsert_user_mute"):
        local_set.clear()
    local_set.update(rows)
    if sync_at is not None:
        sync_at[load_fn] = now
    return True


def check_directed_relation(
    local_set: set[tuple[str, str]],
    client: RedisClientProxy,
    actor_id: str,
    target_id: str,
    *,
    fwd: str,
    load_fn: str,
    store: Any = None,
    sync_at: dict[str, float] | None = None,
    fresh: bool = False,
) -> bool:
    a, b = str(actor_id).strip(), str(target_id).strip()
    if not a or not b or a == b:
        return False
    a_low, b_low = a.lower(), b.lower()
    if not fresh and sync_at is not None and store is not None and hasattr(store, load_fn):
        _sync_relation_from_store(local_set, load_fn, store, sync_at)
        return (a, b) in local_set or any(x.lower() == a_low and y.lower() == b_low for x, y in local_set)
    if fresh:
        redis_hit = safe_redis_call(lambda: int(client.sismember(f"{fwd}{a}", b) or 0), lambda: -1)
        if redis_hit == 1:
            local_set.add((a, b))
            return True
        if _sync_relation_from_store(local_set, load_fn, store, None):
            matched = (a, b) in local_set or any(x.lower() == a_low and y.lower() == b_low for x, y in local_set)
            if matched:
                safe_redis_call(lambda: client.sadd(f"{fwd}{a}", b), lambda: 0)
            return matched
        return (
            (a, b) in local_set or any(x.lower() == a_low and y.lower() == b_low for x, y in local_set)
            if redis_hit < 0
            else False
        )
    if (a, b) in local_set or any(x.lower() == a_low and y.lower() == b_low for x, y in local_set):
        return True
    if safe_redis_call(lambda: int(client.sismember(f"{fwd}{a}", b) or 0), lambda: 0) == 1:
        local_set.add((a, b))
        return True
    if _sync_relation_from_store(local_set, load_fn, store, None) and (
        (a, b) in local_set or any(x.lower() == a_low and y.lower() == b_low for x, y in local_set)
    ):
        safe_redis_call(lambda: client.sadd(f"{fwd}{a}", b), lambda: 0)
        return True
    return False


def check_blocked_pair(
    blocks: set[tuple[str, str]],
    client: RedisClientProxy,
    user_a: str,
    user_b: str,
    *,
    store: Any = None,
    sync_at: dict[str, float] | None = None,
    fresh: bool = False,
) -> bool:
    a, b = str(user_a).strip(), str(user_b).strip()
    if not a or not b or a == b:
        return False
    return check_directed_relation(
        blocks, client, a, b, fwd=BLOCK_FWD, load_fn="load_user_blocks", store=store, sync_at=sync_at, fresh=fresh
    ) or check_directed_relation(
        blocks, client, b, a, fwd=BLOCK_FWD, load_fn="load_user_blocks", store=store, sync_at=sync_at, fresh=fresh
    )
