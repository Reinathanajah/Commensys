"""3-tier cache invalidation, footprint purge, incident volunteer sets, & presence union healing."""

from __future__ import annotations

import json
import logging
import math
import time
from typing import Any
from collections.abc import Iterable, Mapping

from ..session_cache import HOT_CACHE_KEYS, directory_micro_cache
from ..memory import CONSUME_IF_MATCH_LUA
from ..redis_client import RedisClientProxy, redis_client, safe_redis_call
from ..session_cache import session_micro_cache

_LOGGER = logging.getLogger("commencys.cache.invariants")
TERMINAL_INCIDENT_STATUSES = frozenset({"resolved", "closed", "cancelled", "archived"})
ACTIVE_WINDOW_S = 300.0
PRUNE_INTERVAL_S = 60.0


def invalidate_hot_caches(*extra_keys: str) -> None:
    directory_micro_cache.invalidate_local()
    keys = [*HOT_CACHE_KEYS, *(str(k) for k in extra_keys if k)]
    safe_redis_call(lambda: redis_client.delete(*keys), lambda: 0)


def execute_user_footprint_purge(
    fallback_store: Any,
    user_id: str,
    *,
    canonical_revoked: set[str] | None = None,
) -> None:
    from backend.app.matching.chatbox import purge_user_notification_watermark

    uid = str(user_id)
    purge_user_notification_watermark(uid)
    directory_micro_cache.invalidate_local()
    session_micro_cache.revoke_all_user_sessions(uid, canonical_revoked=canonical_revoked)
    if hasattr(fallback_store, "remove_local_footprint"):
        fallback_store.remove_local_footprint(uid)
    else:
        fallback_store.remove_live_presence(uid)

    tracked = safe_redis_call(
        lambda: redis_client.pipeline().smembers(f"otp:user-keys:{uid}").smembers(f"user:incidents:{uid}").execute(),
        lambda: [[], []],
    )
    otp_keys = [str(k) for k in (tracked[0] if len(tracked) > 0 and tracked[0] else [])]
    user_tids = [str(t) for t in (tracked[1] if len(tracked) > 1 and tracked[1] else [])]

    def _run_purge() -> Any:
        pipe = (
            redis_client.pipeline()
            .delete(
                f"live:user:{uid}",
                f"live:cooldown:{uid}",
                f"telemetry:{uid}",
                f"otp:login:{uid}",
                f"otp:reg:{uid}",
                f"otp:user-keys:{uid}",
                f"broadcast:active:user:{uid}",
                f"user:incidents:{uid}",
                f"blocks:blocker:{uid}",
                f"blocks:blocked:{uid}",
                f"mutes:muter:{uid}",
                f"mutes:muted:{uid}",
                f"event_blocks:blocker:{uid}",
                f"event_blocks:blocked:{uid}",
                f"encounters:viewer:{uid}",
                f"relation:version:{uid}",
                f"tz:user:{uid}",
                f"notif:seen_ver:{uid}",
                f"notif:seq:{uid}",
                f"notif:queue:{uid}",
                f"notif:dedup:{uid}",
                f"call:lock:{uid}",
                f"call:signals:{uid}",
                *otp_keys,
                *HOT_CACHE_KEYS,
            )
            .zrem("active_users", uid)
            .zrem("active_users:geo", uid)
        )
        for tid in user_tids:
            pipe.srem(f"incident:offered:{tid}", uid).srem(f"incident:accepted:{tid}", uid)
        return pipe.execute()

    safe_redis_call(_run_purge, list)


def is_purged_incident(ticket: Mapping[str, Any] | None) -> bool:
    """Return True when an incident was purged by admin or cancelled/purged by reporter."""
    return bool(ticket and (ticket.get("purged_by_admin") or ticket.get("purged_by_reporter")))


def _extract_offered(ticket: Mapping[str, Any]) -> set[str]:
    out = {str(v).strip() for v in (ticket.get("offered_to_list") or ()) if str(v or "").strip()}
    for offer in ticket.get("offers") or ():
        if offer.get("status") == "offered" and offer.get("volunteer_ref"):
            out.add(str(offer["volunteer_ref"]).strip())
    if ticket.get("offered_to"):
        out.add(str(ticket["offered_to"]).strip())
    return out


def _extract_accepted(ticket: Mapping[str, Any]) -> set[str]:
    out = {str(v).strip() for v in (ticket.get("accepted_volunteer_ids") or ()) if str(v or "").strip()}
    if ticket.get("accepted_by"):
        out.add(str(ticket["accepted_by"]).strip())
    return out


def get_active_broadcast(reporter_ref: str | None, *, client: RedisClientProxy = redis_client) -> str | None:
    if not reporter_ref:
        return None
    val = safe_redis_call(lambda: client.get(f"broadcast:active:user:{reporter_ref}"), lambda: None)
    return str(val).strip() if isinstance(val, str) and val.strip() else None


def release_active_broadcast(
    reporter_ref: str | None,
    *,
    expected_ticket_id: str | None = None,
    client: RedisClientProxy = redis_client,
) -> None:
    if not reporter_ref:
        return
    key = f"broadcast:active:user:{reporter_ref}"
    if expected_ticket_id:
        safe_redis_call(lambda: client.eval(CONSUME_IF_MATCH_LUA, 1, key, expected_ticket_id), lambda: 0)
    else:
        safe_redis_call(lambda: client.delete(key), lambda: 0)


def sync_incident_volunteer_sets(
    ticket: Mapping[str, Any],
    *,
    client: RedisClientProxy = redis_client,
) -> None:
    tid = str(ticket.get("id") or "").strip()
    if not tid:
        return
    reporter_ref = str(ticket.get("reporter_ref") or "").strip()
    status = str(ticket.get("status") or "").strip().lower()
    offered_key, accepted_key = f"incident:offered:{tid}", f"incident:accepted:{tid}"
    prev_off_raw, prev_acc_raw = safe_redis_call(
        lambda: client.pipeline().smembers(offered_key).smembers(accepted_key).execute(),
        lambda: [[], []],
    )
    prev_off = {str(x) for x in (prev_off_raw or [])}
    prev_acc = {str(x) for x in (prev_acc_raw or [])}

    if status in TERMINAL_INCIDENT_STATUSES or is_purged_incident(ticket):
        pipe = client.pipeline().delete(offered_key, accepted_key).srem("volunteer:tasks:active", tid)
        for uid in prev_off | prev_acc | _extract_offered(ticket) | _extract_accepted(ticket):
            pipe.srem(f"user:incidents:{uid}", tid)
        safe_redis_call(pipe.execute, list)
        if reporter_ref:
            release_active_broadcast(reporter_ref, expected_ticket_id=tid, client=client)
        return

    cur_off, cur_acc = _extract_offered(ticket), _extract_accepted(ticket)
    pipe = client.pipeline().sadd("volunteer:tasks:active", tid)
    if reporter_ref:
        pipe.set(f"broadcast:active:user:{reporter_ref}", tid, ex=86400)
    if cur_off:
        pipe.sadd(offered_key, *sorted(cur_off))
    if stale_off := sorted(prev_off - cur_off):
        pipe.srem(offered_key, *stale_off)
    if cur_acc:
        pipe.sadd(accepted_key, *sorted(cur_acc))
    if stale_acc := sorted(prev_acc - cur_acc):
        pipe.srem(accepted_key, *stale_acc)
    active_uids = cur_off | cur_acc
    for uid in active_uids:
        pipe.sadd(f"user:incidents:{uid}", tid)
    for uid in (prev_off | prev_acc) - active_uids:
        pipe.srem(f"user:incidents:{uid}", tid)
    safe_redis_call(pipe.execute, list)


def valid_coords(entry: dict[str, Any]) -> bool:
    lat, lng = entry.get("latitude"), entry.get("longitude")
    if lat is None or lng is None:
        return False
    try:
        f_lat, f_lng = float(lat), float(lng)
        return math.isfinite(f_lat) and math.isfinite(f_lng) and -90.0 <= f_lat <= 90.0 and -180.0 <= f_lng <= 180.0
    except (TypeError, ValueError):
        return False


def resolve_union_presences(
    client: RedisClientProxy,
    canonical_rows: Iterable[dict[str, Any]],
    fallback_rows: Iterable[dict[str, Any]],
    *,
    cutoff_epoch: float,
    ttl_s: float = ACTIVE_WINDOW_S,
) -> list[dict[str, Any]]:
    now = time.time()
    merged: dict[str, dict[str, Any]] = {}
    redis_valid_ids: set[str] = set()
    stale_redis_ids: list[str] = []

    active_ids = safe_redis_call(lambda: client.zrange("active_users", 0, -1), list)
    if active_ids:
        raw_mget: Any = safe_redis_call(
            lambda: client.mget([f"live:user:{uid}" for uid in active_ids]),
            lambda: [None] * len(active_ids),
        )
        raw_vals: list[Any] = list(raw_mget or [])
        for uid, raw in zip(active_ids, raw_vals):
            if not raw:
                stale_redis_ids.append(str(uid))
                continue
            try:
                parsed = json.loads(raw) if isinstance(raw, str) else dict(raw)
            except (ValueError, TypeError) as exc:
                _LOGGER.debug("Pruning invalid presence JSON for user=%s: %s", uid, type(exc).__name__)
                stale_redis_ids.append(str(uid))
                continue
            ep = float(parsed.get("updated_epoch") or 0.0)
            if not parsed.get("is_online", True) or ep < cutoff_epoch or not valid_coords(parsed):
                stale_redis_ids.append(str(uid))
                continue
            s_uid = str(parsed.get("user_id") or uid)
            merged[s_uid] = parsed
            redis_valid_ids.add(s_uid)

    cutoff_ms = int(cutoff_epoch * 1000)
    if stale_redis_ids:
        safe_redis_call(
            lambda: (
                client.pipeline()
                .zrem("active_users", *stale_redis_ids)
                .zrem("active_users:geo", *stale_redis_ids)
                .zremrangebyscore("active_users", "-inf", f"({cutoff_ms}")
                .execute()
            ),
            list,
        )

    redis_epochs = {uid: float(merged[uid].get("updated_epoch") or 0.0) for uid in redis_valid_ids}
    needs_heal_ids: set[str] = set()
    for row in [*canonical_rows, *fallback_rows]:
        s_uid = str(row.get("user_id") or "")
        if not s_uid or not row.get("is_online", True) or not valid_coords(row):
            continue
        ep = float(row.get("updated_epoch") or 0.0)
        if ep < cutoff_epoch:
            continue
        existing = merged.get(s_uid)
        if existing is None or ep >= float(existing.get("updated_epoch") or 0.0):
            merged[s_uid] = dict(row)
        if s_uid not in redis_valid_ids or ep > redis_epochs.get(s_uid, -1.0):
            needs_heal_ids.add(s_uid)

    to_heal = [merged[uid] for uid in needs_heal_ids if uid in merged]
    if to_heal:

        def _heal() -> Any:
            pipe = client.pipeline()
            for item in to_heal:
                u = str(item["user_id"])
                ms = int(float(item.get("updated_epoch") or now) * 1000)
                pipe.zadd("active_users", ms, u)
                pipe.geoadd("active_users:geo", float(item["longitude"]), float(item["latitude"]), u)
                pipe.set(f"live:user:{u}", json.dumps(item), ex=max(1, int(ttl_s)))
            return pipe.execute()

        safe_redis_call(_heal, list)

    return list(merged.values())
