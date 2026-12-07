"""Built-in one-way notification chatbox feed (Admin templates, Recommended cards & peer User entities)."""

from __future__ import annotations

import hashlib
from typing import Any
from collections.abc import Iterable, Mapping

from backend.app.cache import canonical_fallback_store
from .notif_queue import merge_queued_notifications
from .own_ticket_messages import (
    append_own_ticket_messages,
    append_volunteer_participated_messages,
    is_actor_ticket_owner,
    is_peer_blocked_or_muted,
)
from .admin_events import build_recommended_chat_message
from .watermark_store import (
    SYSTEM_AVATAR_ASSET,
    build_sys_chat_message,
    build_user_chat_message,
    format_local_timestamp,
    get_seen_notification_watermark,
    lookup_public_user_meta,
)


def _sort_key(msg: Mapping[str, Any]) -> tuple[str, int, str]:
    return (str(msg.get("created_at") or ""), int(msg.get("queue_seq") or 0), str(msg.get("id") or ""))


def _resolve_actor_tz(actor_id: str, tz_offset_minutes: int | None) -> int:
    if isinstance(tz_offset_minutes, int):
        return max(-720, min(840, tz_offset_minutes))
    if actor_id:
        off, _ = canonical_fallback_store.get_user_timezone(actor_id, default_offset=420)
        return off
    return 420


def _resolve_join_floor_date(actor: Mapping[str, Any]) -> str:
    raw = str(actor.get("created_at") or "").strip()
    return raw[:10] if len(raw) >= 10 and raw[4:5] == "-" and raw[7:8] == "-" else ""


def build_one_way_chat_messages(
    items: list[dict[str, Any]],
    tickets: Iterable[Mapping[str, Any]],
    actor: Mapping[str, Any],
    *,
    tz_offset_minutes: int | None = None,
) -> list[dict[str, Any]]:
    """Build strictly built-in one-way notification messages using user's precise device timezone."""
    actor_id = str(actor.get("id") or "").strip()
    effective_tz = _resolve_actor_tz(actor_id, tz_offset_minutes)
    join_floor_date = _resolve_join_floor_date(actor)
    messages: list[dict[str, Any]] = []
    seen_ids: set[str] = set()

    for ticket in tickets:
        tid = str(ticket.get("id") or "").strip()
        if not tid or ticket.get("deduplicated_into"):
            continue
        if is_actor_ticket_owner(ticket, actor, join_floor_date=join_floor_date):
            append_own_ticket_messages(
                messages, seen_ids, ticket, tid, tz_offset_minutes=effective_tz, actor_id_override=actor_id
            )
        elif actor_id:
            append_volunteer_participated_messages(
                messages, seen_ids, ticket, tid, actor_id, tz_offset_minutes=effective_tz
            )

    for item in items:
        tid, inc = str(item.get("incident_id") or "").strip(), item.get("incident") or {}
        if is_actor_ticket_owner(inc, actor, join_floor_date=join_floor_date):
            continue
        reporter_ref = str(inc.get("reporter_ref") or "").strip()
        if is_peer_blocked_or_muted(actor_id, reporter_ref):
            continue
        created_at = str(item.get("created_at") or inc.get("created_at") or "")
        if (
            join_floor_date
            and len(created_at) >= 10
            and created_at[:10] < join_floor_date
            and not item.get("is_offered_to_me")
        ):
            continue
        ts_label = format_local_timestamp(created_at, tz_offset_minutes=effective_tz)
        title = str(item.get("title") or "Laporan Insiden").strip()
        if item.get("is_offered_to_me") or item.get("recommended"):
            msg_id = f"sys:rec:{tid}"
            if msg_id not in seen_ids:
                seen_ids.add(msg_id)
                messages.append(build_recommended_chat_message(item, inc, tid, tz_offset_minutes=effective_tz))
        elif reporter_ref and reporter_ref != actor_id:
            peer_meta = lookup_public_user_meta(reporter_ref, str(inc.get("reporter_name") or "Warga"))
            msg_id = f"usr:bcast:{tid}"
            if msg_id not in seen_ids:
                seen_ids.add(msg_id)
                cat = str(item.get("category") or "kejadian").upper()
                messages.append(
                    build_user_chat_message(
                        msg_id,
                        tid,
                        peer_meta,
                        f"{peer_meta['sender_name']} menyiarkan laporan [{cat}]: {title}",
                        created_at,
                        ts_label,
                        tz_offset_minutes=effective_tz,
                    )
                )

    if actor_id:
        from backend.app.moderation.moderation_service import moderation_service as _mod_svc
        from backend.app.moderation.report_notifications import collect_report_widget_messages_for_user

        merge_queued_notifications(
            messages, seen_ids, actor_id, is_blocked_fn=is_peer_blocked_or_muted, tz_offset_minutes=effective_tz
        )
        for rmsg in collect_report_widget_messages_for_user(
            _mod_svc.raw_reports(), actor_id, tz_offset_minutes=effective_tz
        ):
            if rmsg["id"] not in seen_ids:
                seen_ids.add(rmsg["id"])
                messages.append(rmsg)

    messages.sort(key=_sort_key, reverse=True)
    return messages[:1000]


def compute_notification_watermark(messages: list[dict[str, Any]]) -> str:
    if not messages:
        return "v0"
    raw = "|".join(f"{m['id']}:{m.get('created_at', '')}" for m in messages)
    return "v1_" + hashlib.sha1(raw.encode("utf-8"), usedforsecurity=False).hexdigest()[:12]


def enrich_notification_feed_with_chatbox(
    feed: dict[str, Any],
    tickets: Iterable[Mapping[str, Any]],
    actor: Mapping[str, Any],
    *,
    since_ver: str | None = None,
    tz_offset_minutes: int | None = None,
    chatbox_items: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    actor_id = str(actor.get("id") or "").strip()
    effective_tz = _resolve_actor_tz(actor_id, tz_offset_minutes)
    source_items = chatbox_items if chatbox_items is not None else (feed.get("items") or [])
    messages = build_one_way_chat_messages(source_items, tickets, actor, tz_offset_minutes=effective_tz)
    ver = compute_notification_watermark(messages)
    seen_ver = get_seen_notification_watermark(actor_id)
    unchanged = bool(since_ver and since_ver.strip() == ver)
    has_unread = bool(messages) and ver != seen_ver
    return {
        **feed,
        "tz_offset_minutes": effective_tz,
        "ver": ver,
        "seen_ver": seen_ver,
        "unchanged": unchanged,
        "has_unread": has_unread,
        "messages": [] if unchanged else messages,
    }


__all__ = [
    "SYSTEM_AVATAR_ASSET",
    "build_one_way_chat_messages",
    "build_sys_chat_message",
    "compute_notification_watermark",
    "enrich_notification_feed_with_chatbox",
]
