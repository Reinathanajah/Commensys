"""Atomic Redis Lua notification queue operations & bounded per-user history merge."""

from __future__ import annotations

import json
import threading
from typing import Any
from collections.abc import Mapping

from backend.app.cache import PUSH_USER_NOTIF_LUA, redis_client, safe_redis_call
from .watermark_store import format_local_timestamp, lookup_public_user_meta, strip_wib_suffix

NOTIF_SEQ_PREFIX = "notif:seq:"
NOTIF_QUEUE_PREFIX = "notif:queue:"
NOTIF_DEDUP_PREFIX = "notif:dedup:"
NOTIF_QUEUE_MAX_LEN = 1000
NOTIF_QUEUE_TTL_S = 30 * 86400
_INLINE_AVATAR_LIMIT = 16_384
_MEM_LOCK = threading.RLock()
_MEM_SEQ: dict[str, int] = {}
_MEM_DEDUP: dict[str, set[str]] = {}
_MEM_QUEUE: dict[str, list[dict[str, Any]]] = {}


def _compact_queue_payload(message: Mapping[str, Any]) -> str:
    compact = dict(message)
    raw_avatar = compact.get("sender_avatar_data")
    if isinstance(raw_avatar, str) and len(raw_avatar) > _INLINE_AVATAR_LIMIT:
        compact["sender_avatar_data"] = None
    return json.dumps(compact, separators=(",", ":"))


def push_user_notification_atomic(recipient_uid: str, message: Mapping[str, Any]) -> int:
    """Atomically deduplicate, increment monotonic seq, and LPUSH bounded notification queue in Redis."""
    uid = (recipient_uid or "").strip()
    msg_id = str(message.get("id") or "").strip()
    if not uid or not msg_id:
        return 0
    payload_json = _compact_queue_payload(message)
    seq = int(
        safe_redis_call(
            lambda: redis_client.eval(
                PUSH_USER_NOTIF_LUA,
                3,
                f"{NOTIF_SEQ_PREFIX}{uid}",
                f"{NOTIF_QUEUE_PREFIX}{uid}",
                f"{NOTIF_DEDUP_PREFIX}{uid}",
                msg_id,
                payload_json,
                NOTIF_QUEUE_MAX_LEN - 1,
                NOTIF_QUEUE_TTL_S,
            ),
            lambda: 0,
        )
        or 0
    )
    with _MEM_LOCK:
        dedup = _MEM_DEDUP.setdefault(uid, set())
        if msg_id in dedup:
            return seq
        seq = seq if seq > 0 else (_MEM_SEQ.get(uid, 0) + 1)
        _MEM_SEQ[uid] = max(_MEM_SEQ.get(uid, 0), seq)
        dedup.add(msg_id)
        bucket = _MEM_QUEUE.setdefault(uid, [])
        bucket.insert(0, {**json.loads(payload_json), "queue_seq": seq})
        del bucket[NOTIF_QUEUE_MAX_LEN:]
    return seq


def read_user_notification_queue(recipient_uid: str, *, limit: int = NOTIF_QUEUE_MAX_LEN) -> list[dict[str, Any]]:
    """Read atomic queued notifications for recipient_uid and re-hydrate sender avatar circle metadata."""
    uid = (recipient_uid or "").strip()
    if not uid:
        return []
    raw_items = safe_redis_call(lambda: redis_client.lrange(f"{NOTIF_QUEUE_PREFIX}{uid}", 0, max(0, limit - 1)), list)
    out: list[dict[str, Any]] = []
    for raw in raw_items or ():
        prefix, sep, tail = str(raw).partition("|")
        seq, body = (int(prefix), tail) if (sep and prefix.isdigit()) else (0, str(raw))
        try:
            item = json.loads(body)
        except ValueError:
            continue
        if not isinstance(item, dict) or not item.get("id"):
            continue
        if seq > 0:
            item["queue_seq"] = seq
        if item.get("sender_type") == "user" and not item.get("sender_avatar_data"):
            hydrated = lookup_public_user_meta(str(item.get("sender_id") or ""), str(item.get("sender_name") or ""))
            item["sender_avatar_data"] = hydrated.get("sender_avatar_data") or item.get("sender_avatar_data")
            item["sender_avatar_color"] = item.get("sender_avatar_color") or hydrated.get("sender_avatar_color")
        out.append(item)
    seen = {str(x.get("id")) for x in out if x.get("id")}
    with _MEM_LOCK:
        for mem_item in _MEM_QUEUE.get(uid, ()):
            mid = str(mem_item.get("id") or "")
            if mid and mid not in seen:
                seen.add(mid)
                out.append(dict(mem_item))
    return out[: max(1, limit)]


def _localize_queued_msg(msg: dict[str, Any], tz_offset_minutes: int) -> dict[str, Any]:
    out = dict(msg)
    raw_at = str(out.get("created_at") or "").strip()
    ts = (
        format_local_timestamp(raw_at, tz_offset_minutes)
        if raw_at
        else strip_wib_suffix(out.get("timestamp_local") or out.get("timestamp_wib"))
    )
    out["timestamp_wib"] = ts
    out["timestamp_local"] = ts
    out["tz_offset_minutes"] = int(tz_offset_minutes)
    return out


def merge_queued_notifications(
    messages: list[dict[str, Any]],
    seen_ids: set[str],
    actor_id: str,
    *,
    is_blocked_fn: Any,
    tz_offset_minutes: int = 420,
) -> None:
    """Merge atomic Redis queue items into messages (enriching queue_seq & localizing timestamps)."""
    queued = read_user_notification_queue(actor_id)
    if not queued:
        return
    by_id = {m["id"]: m for m in messages if m.get("id")}
    for qmsg in queued:
        qid = str(qmsg.get("id") or "").strip()
        if not qid:
            continue
        sender_id = str(qmsg.get("sender_id") or "").strip()
        if qmsg.get("sender_type") == "user" and is_blocked_fn(actor_id, sender_id):
            continue
        if qid in by_id:
            if qmsg.get("queue_seq") and not by_id[qid].get("queue_seq"):
                by_id[qid]["queue_seq"] = qmsg["queue_seq"]
            continue
        if qid not in seen_ids:
            seen_ids.add(qid)
            messages.append(_localize_queued_msg(qmsg, tz_offset_minutes))


def get_user_notification_seq(recipient_uid: str) -> int:
    """Return latest monotonic notification sequence across Redis and memory fallback."""
    uid = (recipient_uid or "").strip()
    if not uid:
        return 0
    raw = safe_redis_call(lambda: redis_client.get(f"{NOTIF_SEQ_PREFIX}{uid}"), lambda: None)
    try:
        redis_seq = int(raw) if raw not in (None, "") else 0
    except (TypeError, ValueError):
        redis_seq = 0
    with _MEM_LOCK:
        mem_seq = int(_MEM_SEQ.get(uid, 0))
    return max(redis_seq, mem_seq)


def purge_user_notification_queue(user_id: str) -> None:
    uid = (user_id or "").strip()
    if not uid:
        return
    with _MEM_LOCK:
        _MEM_SEQ.pop(uid, None)
        _MEM_DEDUP.pop(uid, None)
        _MEM_QUEUE.pop(uid, None)
    safe_redis_call(
        lambda: redis_client.delete(
            f"{NOTIF_SEQ_PREFIX}{uid}", f"{NOTIF_QUEUE_PREFIX}{uid}", f"{NOTIF_DEDUP_PREFIX}{uid}"
        ),
        lambda: 0,
    )
