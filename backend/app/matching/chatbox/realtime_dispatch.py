"""Per-recipient ordered non-blocking WebSocket & queue notification dispatcher."""

from __future__ import annotations

import asyncio
import logging
from collections.abc import Iterable
from typing import Any
from collections.abc import Mapping
from weakref import WeakKeyDictionary

from fastapi.concurrency import run_in_threadpool

from backend.app.cache import canonical_fallback_store
from backend.app.cache.transport import RedisTransportError
from backend.app.persistence.storage import StateStorageError
from .admin_events import build_admin_chatbox_messages
from .notif_queue import push_user_notification_atomic
from .user_events import build_volunteer_chat_message
from .watermark_store import build_sys_chat_message, format_local_timestamp

_LOGGER = logging.getLogger("commencys.chatbox.realtime_dispatch")
_RECIPIENT_LOCKS: WeakKeyDictionary[asyncio.AbstractEventLoop, dict[str, asyncio.Lock]] = WeakKeyDictionary()


def _recipient_tz_offset(uid: str) -> int:
    clean = (uid or "").strip()
    if not clean:
        return 420
    off, _ = canonical_fallback_store.get_user_timezone(clean, default_offset=420)
    return off


def recipient_lock_for(user_id: str) -> asyncio.Lock:
    """Serialize real-time notification ordering per recipient within the active event loop."""
    loop = asyncio.get_running_loop()
    bucket = _RECIPIENT_LOCKS.setdefault(loop, {})
    lock = bucket.get(user_id)
    if lock is None:
        lock = asyncio.Lock()
        bucket[user_id] = lock
    return lock


async def _push_locked_sys_msg(recipient_uid: str, msg_id: str, tid: str, text: str, acted_at: str) -> int:
    rec_tz = _recipient_tz_offset(recipient_uid)
    ts = format_local_timestamp(acted_at, tz_offset_minutes=rec_tz)
    msg = build_sys_chat_message(msg_id, tid, text, acted_at, ts, tz_offset_minutes=rec_tz)
    async with recipient_lock_for(recipient_uid):
        return await run_in_threadpool(push_user_notification_atomic, recipient_uid, msg)


async def _safe_send(broadcaster: Any, frame: dict[str, Any]) -> None:
    try:
        await broadcaster.send(frame)
    except (RedisTransportError, StateStorageError, RuntimeError, OSError, TimeoutError, ValueError) as exc:
        _LOGGER.warning("Non-blocking WS notification delivery failed: %s", type(exc).__name__)


async def dispatch_volunteer_realtime_notification(
    *,
    broadcaster: Any,
    recipient_uid: str,
    ws_frame: dict[str, Any],
    volunteer_event: Mapping[str, Any],
    tid: str,
) -> None:
    """Serialize per-user queue atomic push and emit WS frame without blocking or failing caller state."""
    uid = (recipient_uid or "").strip()
    vol_ref = str(volunteer_event.get("volunteer_ref") or "").strip()
    outbound = dict(ws_frame)
    if uid and vol_ref and uid != vol_ref:
        rec_tz = _recipient_tz_offset(uid)
        chat_msg = build_volunteer_chat_message(volunteer_event, tid, tz_offset_minutes=rec_tz)
        async with recipient_lock_for(uid):
            if chat_msg is not None:
                seq = await run_in_threadpool(push_user_notification_atomic, uid, chat_msg)
                if seq > 0:
                    outbound["queue_seq"] = seq
                    if isinstance(outbound.get("volunteer_notification"), dict):
                        outbound["volunteer_notification"] = {**outbound["volunteer_notification"], "queue_seq": seq}
            await _safe_send(broadcaster, outbound)
        return
    await _safe_send(broadcaster, outbound)


async def _push_locked_admin_meta_msg(
    recipient_uid: str,
    ticket: Mapping[str, Any],
    admin_event: Mapping[str, Any],
) -> tuple[int, dict[str, Any] | None]:
    rec_tz = _recipient_tz_offset(recipient_uid)
    scoped = {**ticket, "admin_notifications": [admin_event]}
    built = build_admin_chatbox_messages(
        scoped,
        build_sys_fn=build_sys_chat_message,
        format_wib_fn=format_local_timestamp,
        tz_offset_minutes=rec_tz,
    )
    if not built:
        return 0, None
    msg = built[0]
    async with recipient_lock_for(recipient_uid):
        seq = await run_in_threadpool(push_user_notification_atomic, recipient_uid, msg)
    return seq, msg


def _enrich_admin_notification_frame(
    outbound: dict[str, Any],
    admin_event: Mapping[str, Any],
    msg: Mapping[str, Any] | None,
    seq: int,
) -> None:
    enriched = dict(admin_event)
    meta = msg.get("admin_meta") if isinstance(msg, Mapping) else None
    if isinstance(meta, Mapping):
        if meta.get("published_no_wib"):
            enriched["published_no_wib"] = meta["published_no_wib"]
        if meta.get("elapsed_text"):
            enriched["elapsed_text"] = meta["elapsed_text"]
        if meta.get("current_status"):
            enriched["current_status"] = meta["current_status"]
    if seq > 0:
        enriched["queue_seq"] = seq
        outbound["queue_seq"] = seq
    outbound["admin_notification"] = enriched


async def dispatch_admin_event_widget_notifications(
    *,
    broadcaster: Any,
    ticket: Mapping[str, Any],
    ws_frame: dict[str, Any],
    admin_event: Mapping[str, Any] | None,
) -> None:
    """Persist structured Admin status/triage notifications into widget queues before WS fanout."""
    outbound = dict(ws_frame)
    if isinstance(admin_event, Mapping):
        reporter_ref = str(ticket.get("reporter_ref") or "").strip()
        vol_refs: list[str] = []
        for raw in [*(ticket.get("accepted_volunteer_ids") or ()), ticket.get("accepted_by")]:
            vid = str(raw or "").strip()
            if vid and vid != reporter_ref and vid not in vol_refs:
                vol_refs.append(vid)
        rep_seq, rep_msg = (0, None)
        if reporter_ref:
            rep_seq, rep_msg = await _push_locked_admin_meta_msg(reporter_ref, ticket, admin_event)
        _enrich_admin_notification_frame(outbound, admin_event, rep_msg, rep_seq)
        vol_seqs: dict[str, int] = {}
        for vid in vol_refs:
            vseq, _ = await _push_locked_admin_meta_msg(vid, ticket, admin_event)
            if vseq > 0:
                vol_seqs[vid] = vseq
        if vol_seqs:
            outbound["volunteer_queue_seqs"] = vol_seqs
    await _safe_send(broadcaster, outbound)


async def dispatch_terminal_widget_notifications(
    *,
    broadcaster: Any,
    ticket: Mapping[str, Any],
    ws_frame: dict[str, Any],
    outcome: str,
    acted_at: str,
    revoked_acceptors: Iterable[str] = (),
    all_revoked: Iterable[str] = (),
    notify_owner_in_queue: bool = False,
) -> None:
    """Notify reporter/revoked volunteers via atomic widget queue and scope-exempt WS broadcast."""
    tid = str(ticket.get("id") or "").strip()
    title = str(ticket.get("title") or "Laporan Insiden").strip() or "Laporan Insiden"
    reporter_ref = str(ticket.get("reporter_ref") or "").strip()
    is_resolved = str(outcome).strip().lower() == "resolved"
    acceptors = [str(v).strip() for v in revoked_acceptors if str(v or "").strip()]
    scope_revoked = list(dict.fromkeys([*acceptors, *(str(v).strip() for v in all_revoked if str(v or "").strip())]))

    outbound = dict(ws_frame)
    outbound["revoked_volunteer_ids"] = acceptors
    scope = dict(outbound.get("_scope") or {})
    if scope_revoked:
        scope["revoked_volunteer_ids"] = scope_revoked
        outbound["_scope"] = scope

    raw_admin_evt = outbound.get("admin_notification")
    if notify_owner_in_queue and reporter_ref:
        own_text = (
            f"Laporan Anda ({title}) telah diselesaikan."
            if is_resolved
            else f"Laporan Anda ({title}) telah dibatalkan."
        )
        own_seq = await _push_locked_sys_msg(
            reporter_ref, f"sys:own:{tid}:{'resolved' if is_resolved else 'cancelled'}", tid, own_text, acted_at
        )
        if own_seq > 0:
            outbound["queue_seq"] = own_seq
    elif isinstance(raw_admin_evt, Mapping) and reporter_ref:
        rep_seq, rep_msg = await _push_locked_admin_meta_msg(reporter_ref, ticket, raw_admin_evt)
        _enrich_admin_notification_frame(outbound, raw_admin_evt, rep_msg, rep_seq)

    vol_seqs: dict[str, int] = {}
    vol_text = (
        f"Event {title} yang Anda ambil dianggap telah selesai."
        if is_resolved
        else f"Event {title} yang Anda ambil telah dibatalkan."
    )
    for vid in acceptors:
        if not vid or vid == reporter_ref:
            continue
        seq = await _push_locked_sys_msg(
            vid, f"sys:vol_event:{tid}:{vid}:{'resolved' if is_resolved else 'cancelled'}", tid, vol_text, acted_at
        )
        if seq > 0:
            vol_seqs[vid] = seq
    if vol_seqs:
        outbound["volunteer_queue_seqs"] = vol_seqs

    await _safe_send(broadcaster, outbound)
