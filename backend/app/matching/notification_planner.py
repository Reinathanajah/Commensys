"""Selective per-user incoming card notification feed builder."""

from __future__ import annotations

from typing import Any
from collections.abc import Iterable, Mapping

from backend.app.cache import canonical_fallback_store
from backend.app.presence import coordinates
from backend.app.routing.geo import haversine_m
from .chatbox import enrich_notification_feed_with_chatbox
from .queue_ranker import has_exclusive_manual_offer
from .similarity_engine import score_ticket_for_user
from .ws_personalizer import build_match_context, personalize_ws_frame_for_subscriber

__all__ = ["build_match_context", "build_user_notification_feed", "personalize_ws_frame_for_subscriber"]


def _notification_item(
    ticket: Mapping[str, Any], actor: Mapping[str, Any], *, is_offered: bool, survey_done: bool
) -> dict[str, Any]:
    sem = score_ticket_for_user(ticket, actor) if survey_done else None
    is_rec = bool(is_offered or (sem and sem.get("recommended")))
    view = coordinates.present(dict(ticket), actor)
    prof = str(actor.get("profession") or "")
    sem_payload = (
        {**sem, "matched_profession": prof, "offer_source": "survey_match" if is_offered else "recommendation"}
        if sem is not None and (is_rec or is_offered)
        else None
    )
    if sem_payload is not None:
        view["survey_match"] = sem_payload
        view["notification_caption"] = sem_payload["notification_caption"]
    view["recommended"] = is_rec
    has_sys_offer = any(str(o.get("offered_by") or "") == "system:survey-matcher" for o in (ticket.get("offers") or ()))
    delivery_type = (
        "survey_offer"
        if (is_offered and has_sys_offer)
        else ("manual_offer" if is_offered else ("recommended_alert" if is_rec else "community_broadcast"))
    )
    title = str(ticket.get("title") or "Laporan Insiden")
    notif_title = (
        f"Penugasan Sesuai Minat: {title}"
        if is_offered
        else (
            f"Direkomendasikan ({prof}): {title}"
            if (is_rec and prof)
            else (f"Direkomendasikan: {title}" if is_rec else title)
        )
    )
    return {
        "incident_id": str(ticket.get("id") or ""),
        "title": title,
        "description": str(ticket.get("description") or ""),
        "category": str(ticket.get("ai_category") or ticket.get("category") or "other"),
        "urgency": str(ticket.get("urgency") or "P3"),
        "status": str(ticket.get("status") or "acknowledged"),
        "created_at": ticket.get("created_at"),
        "channel": "in_app",
        "delivery_type": delivery_type,
        "is_offered_to_me": is_offered,
        "recommended": is_rec,
        "recommendation_tier": sem["recommendation_tier"] if sem else ("recommended" if is_offered else "unrelated"),
        "score": float(sem["score"]) if sem else (1.0 if is_offered else 0.0),
        "notification_title": notif_title,
        "notification_caption": sem["notification_caption"]
        if sem
        else ("Penawaran penugasan langsung untuk Anda." if is_offered else "Laporan komunitas aktif di sekitar Anda."),
        "reasons": list(sem["reasons"]) if sem else [],
        "survey_match": sem_payload,
        "incident": view,
    }


def build_user_notification_feed(
    tickets: Iterable[Mapping[str, Any]],
    actor: Mapping[str, Any],
    *,
    from_lat: float | None = None,
    from_lng: float | None = None,
    radius_m: float = 5000.0,
    recommended_only: bool = False,
    limit: int = 50,
    since_ver: str | None = None,
    tz_offset_minutes: int | None = None,
) -> dict[str, Any]:
    """Assemble caller-filtered notification cards ordered by selective relevance and offer state."""
    ticket_list = list(tickets)
    actor_id = str(actor.get("id") or "")
    survey_done = bool(actor.get("survey_completed", False))
    has_origin = from_lat is not None and from_lng is not None
    init_lat, init_lng = actor.get("initial_lat"), actor.get("initial_lng")
    has_home = isinstance(init_lat, (int, float)) and isinstance(init_lng, (int, float))
    items: list[dict[str, Any]] = []
    chatbox_items: list[dict[str, Any]] = []
    for ticket in ticket_list:
        if ticket.get("deduplicated_into") or ticket.get("purged_by_admin"):
            continue
        reporter_ref = str(ticket.get("reporter_ref") or "").strip()
        if reporter_ref and actor_id and reporter_ref == actor_id:
            continue
        rejected = {str(v) for v in (ticket.get("rejected_by") or ()) if v}
        if actor_id in rejected or (
            reporter_ref and actor_id and canonical_fallback_store.is_muted_user(actor_id, reporter_ref)
        ):
            continue
        offered_set = {str(v) for v in (ticket.get("offered_to_list") or ()) if v}
        if ticket.get("offered_to"):
            offered_set.add(str(ticket["offered_to"]))
        is_offered = bool(actor_id and actor_id in offered_set)
        if not is_offered and has_exclusive_manual_offer(ticket, offered_set):
            continue
        t_lat, t_lng = ticket.get("latitude"), ticket.get("longitude")
        has_t_coords = t_lat is not None and t_lng is not None
        dist = (
            haversine_m(from_lat, from_lng, float(t_lat), float(t_lng))  # type: ignore[arg-type]
            if has_origin and has_t_coords
            else None
        )
        home_dist = (
            haversine_m(float(init_lat), float(init_lng), float(t_lat), float(t_lng))  # type: ignore[arg-type]
            if has_origin and has_home and has_t_coords
            else None
        )
        eff_dist = (
            min(d for d in (dist, home_dist) if d is not None) if (dist is not None or home_dist is not None) else None
        )
        item = _notification_item(ticket, actor, is_offered=is_offered, survey_done=survey_done)
        if not recommended_only or item["recommended"]:
            chatbox_items.append(item)
        if ticket.get("status") in {"resolved", "cancelled"}:
            continue
        if not is_offered and actor_id != reporter_ref and eff_dist is not None and eff_dist > radius_m:
            continue
        if not recommended_only or item["recommended"]:
            items.append(item)

    items.sort(key=lambda x: (0 if x["is_offered_to_me"] else (1 if x["recommended"] else 2), -float(x["score"])))
    base_feed = {
        "survey_completed": survey_done,
        "profession": str(actor.get("profession") or ""),
        "unread_recommended_count": sum(1 for it in items if it["recommended"]),
        "total": min(len(items), max(1, limit)),
        "items": items[: max(1, limit)],
    }
    return enrich_notification_feed_with_chatbox(
        base_feed,
        ticket_list,
        actor,
        since_ver=since_ver,
        tz_offset_minutes=tz_offset_minutes,
        chatbox_items=chatbox_items,
    )
