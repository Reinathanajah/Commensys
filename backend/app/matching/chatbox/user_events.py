"""Modular built-in Peer User notification builders for volunteer event accept & cancellation."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping, MutableMapping

from .watermark_store import build_user_chat_message, format_wib_timestamp, lookup_public_user_meta


def record_volunteer_action_event(
    ticket: MutableMapping[str, Any],
    *,
    action: str,
    volunteer_ref: str,
    volunteer_name: str,
    note: str | None,
    acted_at: str,
) -> dict[str, Any]:
    """Append an immutable volunteer accept/abandon record and return coordinate-free WS extra fields."""
    tid = str(ticket.get("id") or "").strip()
    title = str(ticket.get("title") or "Laporan Insiden").strip()
    is_accept = str(action).strip().lower() == "accepted"
    kind = "volunteer_accepted" if is_accept else "volunteer_abandoned"
    meta = lookup_public_user_meta(volunteer_ref, volunteer_name)
    clean_name = meta["sender_name"]
    clean_note = (note or "").strip() or None

    vol_notifs = list(ticket.get("volunteer_notifications") or ())
    seq = len(vol_notifs) + 1
    prefix = "usr:accept" if is_accept else "usr:aband"
    event_id = f"{prefix}:{tid}:{volunteer_ref}:{seq}"
    entry = {
        "id": event_id,
        "kind": kind,
        "incident_id": tid,
        "title": title,
        "volunteer_ref": volunteer_ref,
        "volunteer_name": clean_name,
        "volunteer_avatar_data": meta.get("sender_avatar_data"),
        "volunteer_avatar_color": meta.get("sender_avatar_color"),
        "note": clean_note,
        "at": acted_at,
    }
    vol_notifs.append(entry)
    ticket["volunteer_notifications"] = vol_notifs
    ticket["updated_at"] = acted_at

    if not is_accept:
        aband_list = list(ticket.get("abandoned_events") or ())
        aband_list.append(
            {
                "id": event_id,
                "volunteer_ref": volunteer_ref,
                "volunteer_name": clean_name,
                "note": clean_note,
                "at": acted_at,
            }
        )
        ticket["abandoned_events"] = aband_list
        return {
            "volunteer_notification": entry,
            "abandoned_by": volunteer_ref,
            "abandoned_name": clean_name,
            "abandoned_note": clean_note,
            "abandoned_avatar_data": meta.get("sender_avatar_data"),
            "abandoned_avatar_color": meta.get("sender_avatar_color"),
        }

    return {
        "volunteer_notification": entry,
        "accepted_actor_ref": volunteer_ref,
        "accepted_actor_name": clean_name,
        "accepted_actor_avatar_data": meta.get("sender_avatar_data"),
        "accepted_actor_avatar_color": meta.get("sender_avatar_color"),
    }


def record_volunteer_abandon_event(
    ticket: MutableMapping[str, Any],
    *,
    volunteer_ref: str,
    volunteer_name: str,
    note: str | None,
    acted_at: str,
) -> dict[str, Any]:
    """Compatibility helper delegating to record_volunteer_action_event for volunteer cancellations."""
    return record_volunteer_action_event(
        ticket,
        action="abandoned",
        volunteer_ref=volunteer_ref,
        volunteer_name=volunteer_name,
        note=note,
        acted_at=acted_at,
    )


def build_volunteer_chat_message(
    ev: Mapping[str, Any],
    tid: str,
    *,
    fallback_title: str = "Laporan Insiden",
    fallback_at: str = "",
    tz_offset_minutes: int = 420,
) -> dict[str, Any] | None:
    """Build built-in Peer User chatbox message for accept (green) or cancel/abandon (red)."""
    vol_ref = str(ev.get("volunteer_ref") or "").strip()
    if not vol_ref:
        return None
    kind = str(ev.get("kind") or "volunteer_accepted").strip()
    is_accept = kind == "volunteer_accepted"
    meta = lookup_public_user_meta(vol_ref, str(ev.get("volunteer_name") or "Relawan Commensys"))
    if not meta.get("sender_avatar_data") and ev.get("volunteer_avatar_data"):
        meta["sender_avatar_data"] = ev.get("volunteer_avatar_data")
    if not meta.get("sender_avatar_color") and ev.get("volunteer_avatar_color"):
        meta["sender_avatar_color"] = ev.get("volunteer_avatar_color")

    title = str(ev.get("title") or fallback_title).strip() or "Laporan Insiden"
    note = str(ev.get("note") or "").strip() or None
    acted_at = str(ev.get("at") or fallback_at or "")
    msg_id = str(ev.get("id") or f"usr:{'accept' if is_accept else 'aband'}:{tid}:{vol_ref}:1")
    verb = "menerima penawaran" if is_accept else "membatalkan"
    text = f"{meta['sender_name']} telah {verb} Event {title}"
    if not is_accept and note:
        text = f"{text}\nAlasan : {note}"

    user_meta = {
        "kind": "volunteer_accepted" if is_accept else "volunteer_abandoned",
        "actor_name": meta["sender_name"],
        "event_title": title,
        "action_label": verb,
        "note": note,
    }
    return build_user_chat_message(
        msg_id,
        tid,
        meta,
        text,
        acted_at,
        format_wib_timestamp(acted_at, tz_offset_minutes),
        user_meta=user_meta,
        tz_offset_minutes=tz_offset_minutes,
    )
