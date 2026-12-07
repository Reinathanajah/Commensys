"""Moderation report serializer & System Commensys widget notification dispatcher."""

from __future__ import annotations

import logging
import time
from typing import Any
from collections.abc import Iterable, Mapping

from fastapi import HTTPException
from fastapi.concurrency import run_in_threadpool

from backend.app import auth_service
from backend.app.cache import canonical_fallback_store
from backend.app.matching.chatbox.notif_queue import push_user_notification_atomic
from backend.app.matching.chatbox.realtime_dispatch import recipient_lock_for
from backend.app.matching.chatbox.watermark_store import SYSTEM_AVATAR_ASSET, format_local_timestamp
from backend.app.security_guard.avatar_security import resolve_default_avatar_color
from backend.app.workflow.user_stats import summarize_actor_activity_counts

_LOGGER = logging.getLogger("commencys.moderation.report_notifications")
RESPONDED_STATUSES = {"Closed", "Suspended", "Resolved", "Dismissed"}


def counts_for(
    reports: Iterable[Mapping[str, Any]],
    user_id: str | None,
    identifier: str | None,
    alt_identifiers: Iterable[str] = (),
) -> tuple[int, int]:
    """Count total persistent reports targeting a user across ID and unique identifiers."""
    reported, responded = 0, 0
    ident_set = {str(x or "").strip().lower() for x in (identifier, *alt_identifiers) if str(x or "").strip()}
    for row in reports:
        match = (user_id and row.get("target_user_id") == user_id) or (
            bool(ident_set) and str(row.get("target_identifier") or "").strip().lower() in ident_set
        )
        if match:
            reported += 1
            if str(row.get("admin_response") or "").strip() or row.get("status") in RESPONDED_STATUSES:
                responded += 1
    return reported, responded


def _party_view(
    user: Mapping[str, Any] | None,
    *,
    is_deleted: bool,
    fallback_username: Any,
    fallback_uid: Any,
    fallback_joined: Any,
    rep_cnt: int,
    resp_cnt: int,
    incidents: Iterable[Mapping[str, Any]],
    presence_map: Mapping[str, Mapping[str, Any]],
    extra_key: str,
    extra_val: Any,
    include_registered: bool = False,
) -> dict[str, Any]:
    if is_deleted:
        base: dict[str, Any] = {
            "deleted": True,
            "displayName": "-",
            "username": "-",
            "userId": "-",
            "email": "-",
            "phone": "-",
            "joinedIn": "-",
            "reportedCount": "-",
            "reportedAccu": "-",
            "respondedCount": "-",
            "requestTicketCount": "-",
            "volunteeringDoneCount": "-",
            "isOnline": False,
            "canDeleteUser": False,
            "avatar_data": None,
            "avatar_color": "#94a3b8",
            extra_key: extra_val,
        }
        if include_registered:
            base["registered"] = False
        return base
    uid = str(user["id"] if user else (fallback_uid or "")).strip()
    req_cnt, vol_cnt = summarize_actor_activity_counts(incidents, user, fallback_ref=uid) if (user or uid) else (0, 0)
    is_online = bool((presence_map.get(uid) or {}).get("is_online", False)) if uid else False
    display_name = str(
        (user or {}).get("display_name") or (user or {}).get("username") or fallback_username or "Warga Siaga"
    ).strip()
    can_del = bool(user is not None and str((user or {}).get("role") or "").strip().lower() != "admin")
    base = {
        "deleted": False,
        "displayName": display_name,
        "username": user["username"] if user else fallback_username,
        "userId": user["id"] if user else fallback_uid,
        "email": user.get("email") if user else None,
        "phone": user.get("phone") if user else None,
        "joinedIn": str((user or {}).get("created_at") or fallback_joined or "")[:10],
        "reportedCount": rep_cnt,
        "reportedAccu": rep_cnt,
        "respondedCount": resp_cnt,
        "requestTicketCount": int(req_cnt),
        "volunteeringDoneCount": int(vol_cnt),
        "isOnline": is_online,
        "canDeleteUser": can_del,
        "avatar_data": user.get("avatar_data") if user else None,
        "avatar_color": (user.get("avatar_color") or resolve_default_avatar_color(user)) if user else "#94a3b8",
        extra_key: extra_val,
    }
    if include_registered:
        base["registered"] = user is not None
    return base


def build_report_view(
    row: Mapping[str, Any],
    *,
    reports: Iterable[Mapping[str, Any]],
    user_lookup: Any,
    incidents: Iterable[Mapping[str, Any]] = (),
    presence_map: Mapping[str, Mapping[str, Any]] | None = None,
) -> dict[str, Any]:
    report_list, inc_list, pres = list(reports), list(incidents), (presence_map or {})
    target_id, reporter_id = row.get("target_user_id"), str(row.get("reporter_user_id") or "")
    target = user_lookup(str(target_id)) if target_id else None
    reporter = user_lookup(reporter_id) if reporter_id else None
    t_alts = [target.get(k) for k in ("username", "email", "phone") if target and target.get(k)]
    r_alts = [reporter.get(k) for k in ("username", "email", "phone") if reporter and reporter.get(k)]
    rep_cnt, resp_cnt = counts_for(report_list, target_id, row.get("target_identifier"), alt_identifiers=t_alts)
    rr_cnt, rr_resp = counts_for(report_list, reporter["id"] if reporter else reporter_id, None, alt_identifiers=r_alts)
    return {
        "reportId": row["id"],
        "id": row["id"],
        "incidentId": row.get("incident_id") or "",
        "status": row["status"],
        "adminResponse": row.get("admin_response") or "",
        "reviewedBy": row.get("reviewed_by"),
        "reviewedAt": row.get("reviewed_at"),
        "createdAt": row["created_at"],
        "dismissedByAdmin": bool(row.get("dismissed_by_admin", False)),
        "dispatchedNotifications": list(row.get("dispatched_notifications") or ()),
        "reportedUser": _party_view(
            target,
            is_deleted=bool(target_id) and target is None,
            fallback_username=row.get("target_identifier"),
            fallback_uid=None,
            fallback_joined="",
            rep_cnt=rep_cnt,
            resp_cnt=resp_cnt,
            incidents=inc_list,
            presence_map=pres,
            extra_key="reportedReason",
            extra_val=row["reason"],
            include_registered=True,
        ),
        "reporterUser": _party_view(
            reporter,
            is_deleted=bool(reporter_id) and reporter is None,
            fallback_username=reporter_id,
            fallback_uid=reporter_id,
            fallback_joined=row.get("created_at") or "",
            rep_cnt=rr_cnt,
            resp_cnt=rr_resp,
            incidents=inc_list,
            presence_map=pres,
            extra_key="reportNarrative",
            extra_val=row["reason"],
        ),
    }


def create_report_notification_entry(
    row: Mapping[str, Any],
    *,
    recipient_role: str | None,
    msg_text: str,
    sent_at: str,
    history_len: int,
) -> dict[str, Any]:
    """Validate selected recipient & message and build persistent report notification record."""
    if not str(msg_text or "").strip():
        raise HTTPException(status_code=422, detail="Response message cannot be empty.")
    if recipient_role not in {"reporter", "reported"}:
        raise HTTPException(status_code=422, detail="Select Reporter or Reported before sending notification.")
    target_uid = str(
        row.get("reporter_user_id") if recipient_role == "reporter" else (row.get("target_user_id") or "")
    ).strip()
    user_rec = auth_service.auth_service.get_user(target_uid) if target_uid else None
    if not target_uid or user_rec is None:
        raise HTTPException(status_code=422, detail="Selected recipient account is unavailable.")
    rid = str(row.get("id") or "")
    seq = history_len + 1
    return {
        "id": f"sys:report_resp:{rid}:{recipient_role}:{int(time.time() * 1000)}:{seq}",
        "seq": seq,
        "report_id": rid,
        "reason": str(row.get("reason") or ""),
        "admin_response": msg_text,
        "recipient_role": recipient_role,
        "recipient_user_id": target_uid,
        "sent_at": sent_at,
    }


def _tz_for(uid: str, tz_offset_minutes: int | None) -> int:
    if isinstance(tz_offset_minutes, int):
        return max(-720, min(840, tz_offset_minutes))
    clean = (uid or "").strip()
    if clean:
        off, _ = canonical_fallback_store.get_user_timezone(clean, default_offset=420)
        return off
    return 420


def build_report_widget_message(
    entry: Mapping[str, Any],
    *,
    tz_offset_minutes: int | None = None,
) -> dict[str, Any]:
    """Build canonical pale-blue System Commensys widget notification for a report response."""
    uid = str(entry.get("recipient_user_id") or "").strip()
    eff_tz = _tz_for(uid, tz_offset_minutes)
    report_id = str(entry.get("report_id") or "").strip()
    reason = str(entry.get("reason") or "").strip()
    resp = str(entry.get("admin_response") or "")
    sent_at = str(entry.get("sent_at") or "").strip()
    ts = format_local_timestamp(sent_at, tz_offset_minutes=eff_tz)
    text = f'Mengenai Laporan {report_id}\nAlasan : "{reason}"\n{resp}'
    seq_val = int(entry.get("seq") or 0)
    return {
        "id": str(entry.get("id") or f"sys:report_resp:{report_id}"),
        **({"queue_seq": seq_val} if seq_val > 0 else {}),
        "incident_id": report_id,
        "sender_type": "system",
        "sender_id": "system:commensys",
        "sender_name": "Commensys System",
        "sender_avatar_asset": SYSTEM_AVATAR_ASSET,
        "sender_avatar_data": None,
        "sender_avatar_color": "#10326E",
        "text": text,
        "created_at": sent_at,
        "timestamp_wib": ts,
        "timestamp_local": ts,
        "tz_offset_minutes": eff_tz,
        "report_meta": {
            "report_id": report_id,
            "reason": reason,
            "admin_response": resp,
            "recipient_role": str(entry.get("recipient_role") or "reporter"),
            "recipient_user_id": uid,
        },
    }


def collect_report_widget_messages_for_user(
    reports: Iterable[Mapping[str, Any]],
    user_id: str,
    *,
    tz_offset_minutes: int,
) -> list[dict[str, Any]]:
    """Return persisted System Commensys moderation response messages addressed to user_id."""
    uid = (user_id or "").strip()
    if not uid:
        return []
    out: list[dict[str, Any]] = []
    for row in reports:
        raw_list = row.get("dispatched_notifications")
        if not isinstance(raw_list, list):
            continue
        for entry in raw_list:
            if not isinstance(entry, Mapping):
                continue
            if str(entry.get("recipient_user_id") or "").strip() != uid:
                continue
            out.append(build_report_widget_message(entry, tz_offset_minutes=tz_offset_minutes))
    return out


async def dispatch_report_notification(rt: Any, *, entry: Mapping[str, Any]) -> dict[str, Any] | None:
    """Push System Commensys moderation response atomically to Redis queue & user's WS socket."""
    uid = str(entry.get("recipient_user_id") or "").strip()
    if not uid:
        return None
    msg = build_report_widget_message(entry)
    async with recipient_lock_for(uid):
        seq = await run_in_threadpool(push_user_notification_atomic, uid, msg)
    if seq > 0:
        msg["queue_seq"] = seq
    frame = {
        "type": "moderation.notification",
        "target_user_id": uid,
        "report_id": str(entry.get("report_id") or ""),
        "notification": msg,
    }
    try:
        await rt.broadcaster.send(frame)
    except (RuntimeError, OSError, TimeoutError, ValueError) as exc:
        _LOGGER.warning("Moderation notification WS fanout warning: %s", type(exc).__name__)
    return msg
