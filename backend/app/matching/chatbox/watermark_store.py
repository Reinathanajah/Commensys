"""3-tier Redis + fallback watermark state and safe public sender metadata for widget notifications."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone, UTC
import re
import threading
from typing import Any
from collections.abc import Mapping

from backend.app.cache import redis_client, safe_redis_call
from backend.app.security_guard.avatar_security import resolve_default_avatar_color

_DEFAULT_TZ_OFFSET_MINUTES = 420
_MONTHS_ID = ("Jan", "Feb", "Mar", "Apr", "Mei", "Jun", "Jul", "Agu", "Sep", "Okt", "Nov", "Des")
NOTIF_SEEN_KEY_PREFIX = "notif:seen_ver:"
NOTIF_SEEN_TTL_S = 30 * 86400
SYSTEM_AVATAR_ASSET = "assets/images/Logo_Gambar_crop.png"
_TRAILING_WIB_RE = re.compile(r"\s*WIB$", re.IGNORECASE)
_lock = threading.RLock()
_mem_seen_ver: dict[str, str] = {}


def resolve_tzinfo(tz_offset_minutes: int = _DEFAULT_TZ_OFFSET_MINUTES) -> timezone:
    clamped = max(-720, min(840, int(tz_offset_minutes)))
    return timezone(timedelta(minutes=clamped))


def _parse_dt(raw: Any) -> datetime | None:
    if not raw or not isinstance(raw, str):
        return None
    try:
        dt = datetime.fromisoformat(raw.strip().replace("Z", "+00:00"))
        return dt if dt.tzinfo else dt.replace(tzinfo=UTC)
    except ValueError:
        return None


def resolve_published_iso(ticket: Mapping[str, Any]) -> str:
    st = ticket.get("stage_timestamps") or {}
    return str(st.get("broadcast") or st.get("acknowledged") or ticket.get("created_at") or "").strip()


def format_published_no_wib(raw_iso: Any, tz_offset_minutes: int = _DEFAULT_TZ_OFFSET_MINUTES) -> str:
    """Format publish timestamp in the user's precise device timezone strictly without 'WIB'."""
    dt = (_parse_dt(raw_iso) or datetime.now(UTC)).astimezone(resolve_tzinfo(tz_offset_minutes))
    return f"{dt.day:02d} {_MONTHS_ID[dt.month - 1]} {dt.year}, {dt.hour:02d}:{dt.minute:02d}"


def compute_elapsed_seconds(published_iso: Any, acted_iso: Any) -> int:
    start = _parse_dt(published_iso)
    end = _parse_dt(acted_iso) or datetime.now(UTC)
    if start is None:
        return 0
    return max(0, int((end - start).total_seconds()))


def format_elapsed_duration(total_seconds: int) -> str:
    sec = max(0, int(total_seconds))
    days, rem = divmod(sec, 86400)
    hours, rem = divmod(rem, 3600)
    mins, secs = divmod(rem, 60)
    parts: list[str] = []
    if days > 0:
        parts.append(f"{days} hari")
    if hours > 0:
        parts.append(f"{hours} jam")
    if mins > 0:
        parts.append(f"{mins} mnt")
    if secs > 0 or not parts:
        parts.append(f"{secs} dtk")
    return " ".join(parts)


def format_local_timestamp(raw_iso: Any, tz_offset_minutes: int = 420) -> str:
    """Format message HH:mm clock using caller's precise device timezone without 'WIB'."""
    tz = resolve_tzinfo(tz_offset_minutes)
    try:
        dt = datetime.fromisoformat(str(raw_iso).strip().replace("Z", "+00:00"))
    except ValueError:
        return datetime.now(tz).strftime("%H:%M")
    return (dt if dt.tzinfo else dt.replace(tzinfo=UTC)).astimezone(tz).strftime("%H:%M")


def format_wib_timestamp(raw_iso: Any, tz_offset_minutes: int = 420) -> str:
    return format_local_timestamp(raw_iso, tz_offset_minutes=tz_offset_minutes)


def strip_wib_suffix(label: Any) -> str:
    return _TRAILING_WIB_RE.sub("", str(label or "").strip()).strip()


def build_sys_chat_message(
    msg_id: str,
    tid: str,
    text: str,
    created_at: str,
    ts_label: str,
    *,
    tz_offset_minutes: int | None = None,
    rec_meta: Mapping[str, Any] | None = None,
) -> dict[str, Any]:
    clean_ts = strip_wib_suffix(ts_label)
    msg: dict[str, Any] = {
        "id": msg_id,
        "incident_id": tid,
        "sender_type": "system",
        "sender_id": "system:commensys",
        "sender_name": "Commensys System",
        "sender_avatar_asset": SYSTEM_AVATAR_ASSET,
        "sender_avatar_data": None,
        "sender_avatar_color": "#10326E",
        "text": text,
        "created_at": created_at,
        "timestamp_wib": clean_ts,
        "timestamp_local": clean_ts,
    }
    if tz_offset_minutes is not None:
        msg["tz_offset_minutes"] = int(tz_offset_minutes)
    if rec_meta is not None:
        msg["rec_meta"] = dict(rec_meta)
    return msg


def build_user_chat_message(
    msg_id: str,
    tid: str,
    meta: dict[str, Any],
    text: str,
    created_at: str,
    ts_label: str,
    *,
    user_meta: Mapping[str, Any] | None = None,
    queue_seq: int | None = None,
    tz_offset_minutes: int | None = None,
) -> dict[str, Any]:
    clean_ts = strip_wib_suffix(ts_label)
    msg: dict[str, Any] = {
        "id": msg_id,
        "incident_id": tid,
        "sender_type": "user",
        **meta,
        "sender_avatar_asset": None,
        "text": text,
        "created_at": created_at,
        "timestamp_wib": clean_ts,
        "timestamp_local": clean_ts,
    }
    if tz_offset_minutes is not None:
        msg["tz_offset_minutes"] = int(tz_offset_minutes)
    if user_meta is not None:
        msg["user_meta"] = dict(user_meta)
    if queue_seq is not None and queue_seq > 0:
        msg["queue_seq"] = int(queue_seq)
    return msg


def lookup_public_user_meta(user_ref: str, fallback_name: str) -> dict[str, Any]:
    """Return coordinate-free, PII-free sender identity and avatar circle metadata for chatbox bubbles."""
    from backend.app import auth_service

    clean_ref = (user_ref or "").strip()
    user = auth_service.auth_service.get_user(clean_ref) if clean_ref else None
    display = str((user or {}).get("display_name") or fallback_name or "Warga Commensys").strip()
    color = (user or {}).get("avatar_color") or resolve_default_avatar_color(user or clean_ref or display)
    return {
        "sender_id": clean_ref or "user:peer",
        "sender_name": display,
        "sender_avatar_data": (user or {}).get("avatar_data"),
        "sender_avatar_color": color,
    }


def build_ws_frame_public_meta(ticket: Mapping[str, Any]) -> dict[str, Any]:
    """Build safe public ticket metadata attached to coordinate-free WebSocket lifecycle frames."""
    rep_ref, acc_by = str(ticket.get("reporter_ref") or "").strip(), str(ticket.get("accepted_by") or "").strip()
    rep_m = (
        lookup_public_user_meta(rep_ref, str(ticket.get("reporter_name") or "Warga Commensys").strip())
        if rep_ref
        else {}
    )
    rsp_m = (
        lookup_public_user_meta(acc_by, str(ticket.get("responder_name") or "Relawan Commensys").strip())
        if acc_by
        else {}
    )
    return {
        "title": ticket.get("title"),
        "category": ticket.get("category"),
        "created_at": ticket.get("created_at"),
        "updated_at": ticket.get("updated_at"),
        "reporter_ref": rep_ref or None,
        "reporter_name": rep_m.get("sender_name") or ticket.get("reporter_name"),
        "reporter_avatar_data": rep_m.get("sender_avatar_data"),
        "reporter_avatar_color": rep_m.get("sender_avatar_color"),
        "accepted_by": acc_by or None,
        "responder_name": rsp_m.get("sender_name") or ticket.get("responder_name"),
        "responder_avatar_data": rsp_m.get("sender_avatar_data"),
        "responder_avatar_color": rsp_m.get("sender_avatar_color"),
        "purged_by_admin": bool(ticket.get("purged_by_admin", False)),
    }


def get_seen_notification_watermark(user_id: str) -> str:
    uid = (user_id or "").strip()
    if not uid:
        return ""
    remote = safe_redis_call(lambda: redis_client.get(f"{NOTIF_SEEN_KEY_PREFIX}{uid}"), lambda: None)
    if isinstance(remote, str) and remote.strip():
        clean = remote.strip()
        with _lock:
            _mem_seen_ver[uid] = clean
        return clean
    with _lock:
        return _mem_seen_ver.get(uid, "")


def set_seen_notification_watermark(user_id: str, ver: str) -> str:
    uid, clean_ver = (user_id or "").strip(), (ver or "").strip()
    if not uid:
        return ""
    with _lock:
        if clean_ver:
            _mem_seen_ver[uid] = clean_ver
        else:
            _mem_seen_ver.pop(uid, None)
    if clean_ver:
        safe_redis_call(
            lambda: redis_client.setex(f"{NOTIF_SEEN_KEY_PREFIX}{uid}", NOTIF_SEEN_TTL_S, clean_ver), lambda: True
        )
    else:
        safe_redis_call(lambda: redis_client.delete(f"{NOTIF_SEEN_KEY_PREFIX}{uid}"), lambda: 0)
    return clean_ver


def purge_user_notification_watermark(user_id: str) -> None:
    uid = (user_id or "").strip()
    if not uid:
        return
    with _lock:
        _mem_seen_ver.pop(uid, None)
    from .notif_queue import purge_user_notification_queue

    purge_user_notification_queue(uid)
    safe_redis_call(
        lambda: redis_client.delete(
            f"{NOTIF_SEEN_KEY_PREFIX}{uid}", f"notif:seq:{uid}", f"notif:queue:{uid}", f"notif:dedup:{uid}"
        ),
        lambda: 0,
    )


def clear_notification_watermarks() -> None:
    with _lock:
        _mem_seen_ver.clear()
    from .notif_queue import _MEM_DEDUP, _MEM_LOCK, _MEM_QUEUE, _MEM_SEQ

    with _MEM_LOCK:
        _MEM_SEQ.clear()
        _MEM_DEDUP.clear()
        _MEM_QUEUE.clear()
