"""Targeted Admin CAD Direct Message delivery to a single user's Widget Envelope."""

from __future__ import annotations

import logging
import time
import uuid
from typing import Any
from collections.abc import Mapping

from fastapi.concurrency import run_in_threadpool

from backend.app.cache import canonical_fallback_store
from backend.app.incident_workflow import now_iso
from .notif_queue import push_user_notification_atomic
from .realtime_dispatch import recipient_lock_for
from .watermark_store import SYSTEM_AVATAR_ASSET, format_local_timestamp

_LOGGER = logging.getLogger("commencys.chatbox.admin_direct_message")
MAX_DIRECT_MESSAGE_LEN = 500


def _build_direct_envelope_msg(
    *,
    direct_message_id: str,
    uid: str,
    target_display_name: str,
    text: str,
    created_at: str,
) -> dict[str, Any]:
    tz_off, _ = canonical_fallback_store.get_user_timezone(uid, default_offset=420)
    ts = format_local_timestamp(created_at, tz_offset_minutes=tz_off)
    return {
        "id": f"sys:dm:{direct_message_id}:{uid}",
        "incident_id": direct_message_id,
        "sender_type": "system",
        "sender_id": "system:commensys",
        "sender_name": "Admin Commensys",
        "sender_avatar_asset": SYSTEM_AVATAR_ASSET,
        "sender_avatar_data": None,
        "sender_avatar_color": "#10326E",
        "text": text,
        "created_at": created_at,
        "timestamp_wib": ts,
        "timestamp_local": ts,
        "tz_offset_minutes": tz_off,
        "direct_message_meta": {
            "direct_message_id": direct_message_id,
            "target_user_id": uid,
            "target_display_name": target_display_name,
        },
    }


async def dispatch_admin_direct_message(
    rt: Any,
    *,
    target_user: Mapping[str, Any],
    message_text: str,
) -> dict[str, Any]:
    """Persist and push an Admin Direct Message to one target user's Widget Envelope queue & WS."""
    uid = str(target_user.get("id") or "").strip()
    display_name = str(target_user.get("display_name") or target_user.get("username") or uid).strip() or "Pengguna"
    created_at = now_iso()
    dm_id = f"DM-{int(time.time())}-{uuid.uuid4().hex[:6].upper()}"
    msg = _build_direct_envelope_msg(
        direct_message_id=dm_id,
        uid=uid,
        target_display_name=display_name,
        text=message_text,
        created_at=created_at,
    )
    async with recipient_lock_for(uid):
        seq = await run_in_threadpool(push_user_notification_atomic, uid, msg)
    if seq > 0:
        msg["queue_seq"] = seq
    frame = {
        "type": "admin.notification",
        "target_user_id": uid,
        "direct_message_id": dm_id,
        "notification": msg,
    }
    try:
        await rt.broadcaster.send(frame)
    except (RuntimeError, OSError, TimeoutError, ValueError) as exc:
        _LOGGER.warning("Admin direct message WS fanout warning (%s): %s", dm_id, type(exc).__name__)
    return {
        "ok": True,
        "direct_message_id": dm_id,
        "target_user_id": uid,
        "target_display_name": display_name,
        "queue_seq": seq,
        "created_at": created_at,
        "notification": msg,
    }
