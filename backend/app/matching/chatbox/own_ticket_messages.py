"""Built-in one-way notification assembly for an owner's own incident tickets."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping

from backend.app.cache import canonical_fallback_store
from .admin_events import build_admin_chatbox_messages
from .user_events import build_volunteer_chat_message
from .watermark_store import build_sys_chat_message, format_local_timestamp


def is_peer_blocked_or_muted(actor_id: str, peer_id: str) -> bool:
    return bool(actor_id and peer_id and canonical_fallback_store.is_muted_user(actor_id, peer_id))


def _append_peer_events_for_owner(
    messages: list[dict[str, Any]],
    seen_ids: set[str],
    ticket: Mapping[str, Any],
    tid: str,
    title: str,
    actor_id: str,
    fallback_ts: str,
    *,
    tz_offset_minutes: int = 420,
) -> None:
    recorded_keys: set[tuple[str, str]] = set()
    for ev in ticket.get("volunteer_notifications") or ():
        vol_id = str(ev.get("volunteer_ref") or "").strip()
        if not vol_id or vol_id == actor_id or is_peer_blocked_or_muted(actor_id, vol_id):
            continue
        msg = build_volunteer_chat_message(
            ev, tid, fallback_title=title, fallback_at=fallback_ts, tz_offset_minutes=tz_offset_minutes
        )
        if msg and msg["id"] not in seen_ids:
            seen_ids.add(msg["id"])
            recorded_keys.add((vol_id, str(ev.get("kind") or "volunteer_accepted")))
            messages.append(msg)

    accepted_ids = list(ticket.get("accepted_volunteer_ids") or ())
    if ticket.get("accepted_by") and ticket["accepted_by"] not in accepted_ids:
        accepted_ids.insert(0, ticket["accepted_by"])
    for raw_vid in accepted_ids:
        vol_id = str(raw_vid or "").strip()
        if (
            not vol_id
            or vol_id == actor_id
            or (vol_id, "volunteer_accepted") in recorded_keys
            or ticket.get("purged_by_admin")
            or is_peer_blocked_or_muted(actor_id, vol_id)
        ):
            continue
        legacy_ev = {
            "id": f"usr:accept:{tid}:{vol_id}:1",
            "kind": "volunteer_accepted",
            "title": title,
            "volunteer_ref": vol_id,
            "volunteer_name": ticket.get("responder_name"),
            "at": fallback_ts,
        }
        msg = build_volunteer_chat_message(
            legacy_ev, tid, fallback_title=title, fallback_at=fallback_ts, tz_offset_minutes=tz_offset_minutes
        )
        if msg and msg["id"] not in seen_ids:
            seen_ids.add(msg["id"])
            messages.append(msg)

    for ab in ticket.get("abandoned_events") or ():
        vol_id = str(ab.get("volunteer_ref") or "").strip()
        ab_id = str(ab.get("id") or f"usr:aband:{tid}:{vol_id}:1")
        if not vol_id or vol_id == actor_id or ab_id in seen_ids or is_peer_blocked_or_muted(actor_id, vol_id):
            continue
        msg = build_volunteer_chat_message(
            {**ab, "kind": "volunteer_abandoned", "title": title},
            tid,
            fallback_title=title,
            fallback_at=fallback_ts,
            tz_offset_minutes=tz_offset_minutes,
        )
        if msg:
            seen_ids.add(msg["id"])
            messages.append(msg)


def is_actor_ticket_owner(ticket: Mapping[str, Any], actor: Mapping[str, Any], *, join_floor_date: str = "") -> bool:
    actor_id, rep_ref = str(actor.get("id") or "").strip(), str(ticket.get("reporter_ref") or "").strip()
    return bool(actor_id and rep_ref == actor_id)


def append_volunteer_participated_messages(
    messages: list[dict[str, Any]],
    seen_ids: set[str],
    ticket: Mapping[str, Any],
    tid: str,
    actor_id: str,
    *,
    tz_offset_minutes: int = 420,
) -> None:
    status = str(ticket.get("status") or "").strip().lower()
    if (
        not actor_id
        or status not in {"resolved", "cancelled"}
        or str(ticket.get("reporter_ref") or "").strip() == actor_id
    ):
        return
    completed = {str(v).strip() for v in (ticket.get("completed_volunteer_ids") or ()) if v}
    had_offer = any(
        isinstance(o, Mapping)
        and str(o.get("volunteer_ref") or "").strip() == actor_id
        and str(o.get("status") or "").lower() in {"accepted", "revoked"}
        for o in (ticket.get("offers") or ())
    )
    msg_id = f"sys:vol_event:{tid}:{actor_id}:{status}"
    if (actor_id not in completed and not had_offer) or msg_id in seen_ids:
        return
    seen_ids.add(msg_id)
    title = str(ticket.get("title") or "Laporan Insiden").strip() or "Laporan Insiden"
    event_ts = str(
        ticket.get("resolved_at")
        or ticket.get("cancelled_at")
        or ticket.get("updated_at")
        or ticket.get("created_at")
        or ""
    )
    vol_text = (
        f"Event {title} yang Anda ambil dianggap telah selesai."
        if status == "resolved"
        else f"Event {title} yang Anda ambil telah dibatalkan."
    )
    messages.append(
        build_sys_chat_message(
            msg_id,
            tid,
            vol_text,
            event_ts,
            format_local_timestamp(event_ts, tz_offset_minutes=tz_offset_minutes),
            tz_offset_minutes=tz_offset_minutes,
        )
    )


def append_own_ticket_messages(
    messages: list[dict[str, Any]],
    seen_ids: set[str],
    ticket: Mapping[str, Any],
    tid: str,
    *,
    tz_offset_minutes: int = 420,
    actor_id_override: str = "",
) -> None:
    """Append Admin templates, canonical status updates, and peer volunteer accept/cancel events for ticket owner."""
    title = str(ticket.get("title") or "Laporan Insiden").strip()
    status = str(ticket.get("status") or "acknowledged").strip()
    event_ts = str(
        ticket.get("resolved_at")
        or ticket.get("cancelled_at")
        or ticket.get("updated_at")
        or ticket.get("created_at")
        or ""
    )
    created_at = str(ticket.get("created_at") or event_ts)
    ts_label = format_local_timestamp(event_ts, tz_offset_minutes=tz_offset_minutes)
    has_admin_notifs = bool(ticket.get("admin_notifications"))

    for admin_msg in build_admin_chatbox_messages(
        ticket,
        build_sys_fn=build_sys_chat_message,
        format_wib_fn=format_local_timestamp,
        tz_offset_minutes=tz_offset_minutes,
    ):
        if admin_msg["id"] not in seen_ids:
            seen_ids.add(admin_msg["id"])
            messages.append(admin_msg)

    if not ticket.get("purged_by_admin"):
        if (status in {"resolved", "cancelled"} or has_admin_notifs) and created_at:
            bcast_id = f"sys:own:{tid}:broadcast"
            if bcast_id not in seen_ids and status != "broadcast":
                seen_ids.add(bcast_id)
                messages.append(
                    build_sys_chat_message(
                        bcast_id,
                        tid,
                        f"Sistem menyiarkan laporan Anda ({title}) ke komunitas sekitar.",
                        created_at,
                        format_local_timestamp(created_at, tz_offset_minutes=tz_offset_minutes),
                        tz_offset_minutes=tz_offset_minutes,
                    )
                )
        sys_id = f"sys:own:{tid}:{status}"
        if sys_id not in seen_ids and (not has_admin_notifs or status in {"resolved", "cancelled"}):
            seen_ids.add(sys_id)
            sys_text = (
                f"Laporan Anda ({title}) telah diselesaikan."
                if status == "resolved"
                else (
                    f"Laporan Anda ({title}) telah dibatalkan."
                    if status == "cancelled"
                    else f"Sistem menyiarkan laporan Anda ({title}) ke komunitas sekitar."
                )
            )
            messages.append(
                build_sys_chat_message(sys_id, tid, sys_text, event_ts, ts_label, tz_offset_minutes=tz_offset_minutes)
            )

    actor_id = actor_id_override or str(ticket.get("reporter_ref") or "").strip()
    _append_peer_events_for_owner(
        messages, seen_ids, ticket, tid, title, actor_id, event_ts or created_at, tz_offset_minutes=tz_offset_minutes
    )
