"""Volunteer task queue selection, 5 km broadcast cutoff, and recommendation annotation."""

from __future__ import annotations

import time
from collections.abc import Iterable, Mapping
from datetime import datetime
from typing import Any

from backend.app.cache import canonical_fallback_store
from backend.app.matching.queue_ranker import build_survey_match_for_actor, has_exclusive_manual_offer
from backend.app.presence import coordinates
from backend.app.routing.geo import haversine_m
from ..incident_workflow import STATUS_ACCEPTED, STATUS_BROADCAST, STATUS_CANCELLED, STATUS_RESOLVED, public_view
from ..workflow.tickets import RECOMMENDED_MIN_SCORE, resolve_card_stripe_keys, resolve_priority_stripe_key
from .broadcaster import parse_coord_pair
from .offer_sync import (
    accepted_volunteer_ids,
    offered_volunteer_ids,
    sync_offer_on_abandon,
    sync_offer_on_accept,
    sync_offer_on_reject,
)

__all__ = [
    "RECOMMENDED_MIN_SCORE",
    "accepted_volunteer_ids",
    "offered_volunteer_ids",
    "resolve_card_stripe_keys",
    "resolve_priority_stripe_key",
    "resolve_volunteer_tasks",
    "select_volunteer_tasks",
    "sync_offer_on_abandon",
    "sync_offer_on_accept",
    "sync_offer_on_reject",
]

_URGENCY_RANK = {"P1": 0, "P2": 1, "P3": 2, "P4": 3}


def _offer_status_for(ticket: Mapping[str, Any], actor_id: str) -> str:
    if actor_id in accepted_volunteer_ids(ticket):
        return "accepted"
    for offer in reversed(ticket.get("offers") or []):
        if offer.get("volunteer_ref") == actor_id and offer.get("status"):
            return str(offer["status"])
    if actor_id in offered_volunteer_ids(ticket):
        return "offered"
    return "broadcast"


def _created_epoch_desc(created_at: Any) -> float:
    if isinstance(created_at, str) and created_at.strip():
        try:
            return -datetime.fromisoformat(created_at.replace("Z", "+00:00")).timestamp()
        except ValueError:
            return 0.0
    return 0.0


def _sort_key(
    ticket: Mapping[str, Any], actor_id: str, match_map: Mapping[str, float]
) -> tuple[int, int, float, float]:
    is_active_mine = (
        0 if (actor_id in accepted_volunteer_ids(ticket) and ticket.get("status") == STATUS_ACCEPTED) else 1
    )
    urgency_rank = _URGENCY_RANK.get(str(ticket.get("urgency") or "P4").upper(), 4)
    rel_score = float(match_map.get(str(ticket.get("id") or ""), 0.0))
    return (is_active_mine, urgency_rank, -rel_score, _created_epoch_desc(ticket.get("created_at")))


def _resolve_origin(actor_id: str, from_lat: float | None, from_lng: float | None) -> tuple[float | None, float | None]:
    lat, lng = parse_coord_pair(from_lat, from_lng)
    if lat is not None and lng is not None:
        return lat, lng
    from .. import presence_service

    entry = presence_service.presence_service.get_raw_entry(actor_id)
    if isinstance(entry, Mapping) and (time.time() - float(entry.get("updated_epoch") or 0.0)) <= 300.0:
        return parse_coord_pair(entry.get("latitude"), entry.get("longitude"))
    return None, None


def _active_broadcast_radius_m(override_m: float | None) -> float:
    from .. import admin_control
    from ..config import get_settings

    if override_m is not None:
        return max(500.0, min(50000.0, float(override_m)))
    reader = getattr(admin_control.admin_control, "get_policy_value", None)
    policy_val = (
        reader("broadcast_radius_m")
        if callable(reader)
        else admin_control.admin_control.get_flows().get("policy", {}).get("broadcast_radius_m")
    )
    if policy_val is not None:
        return max(500.0, min(50000.0, float(policy_val)))
    return float(get_settings().broadcast_radius_m)


def resolve_volunteer_tasks(
    tickets: Iterable[Mapping[str, Any]],
    actor: Mapping[str, Any],
    *,
    include_broadcast: bool = True,
    recommended_only: bool = False,
    from_lat: float | None = None,
    from_lng: float | None = None,
    radius_m: float | None = None,
    strict_radius: bool | None = None,
) -> tuple[list[dict[str, Any]], float, str]:
    """Select active/offered/broadcast tasks enforcing 5 km radius, deduplication, and survey relevance."""
    from .. import auth_service
    from ..config import get_settings

    actor_id = str(actor.get("id") or "")
    actor_profile = auth_service.auth_service.get_user_with_survey(actor_id) or actor
    effective_radius = _active_broadcast_radius_m(radius_m)
    strict = bool(get_settings().broadcast_strict_location) if strict_radius is None else bool(strict_radius)
    o_lat, o_lng = _resolve_origin(actor_id, from_lat, from_lng)
    has_origin = o_lat is not None and o_lng is not None
    location_status = "active" if has_origin else ("missing" if strict else "unlocated-fallback")

    matched: list[tuple[Mapping[str, Any], float | None, dict[str, Any] | None]] = []
    match_scores: dict[str, float] = {}
    for ticket in tickets:
        if (
            ticket.get("deduplicated_into")
            or ticket.get("purged_by_admin")
            or ticket.get("status") in {STATUS_RESOLVED, STATUS_CANCELLED}
        ):
            continue
        rejected = ticket.get("rejected_by") or ()
        accepted_ids, offered_ids = accepted_volunteer_ids(ticket), offered_volunteer_ids(ticket)
        reporter_ref = str(ticket.get("reporter_ref") or "")
        if (
            reporter_ref
            and actor_id
            and reporter_ref != actor_id
            and canonical_fallback_store.is_muted_user(actor_id, reporter_ref)
        ):
            continue
        blocked = False
        raw_dist = (
            haversine_m(o_lat, o_lng, float(ticket["latitude"]), float(ticket["longitude"]))
            if (o_lat is not None and o_lng is not None)
            else None
        )
        in_offer_or_accept = actor_id in accepted_ids or (
            actor_id in offered_ids and actor_id not in rejected and not blocked
        )
        manual_lock = has_exclusive_manual_offer(ticket, offered_ids)
        can_broadcast = (
            include_broadcast
            and not manual_lock
            and ticket.get("status") in {STATUS_BROADCAST, STATUS_ACCEPTED}
            and actor_id not in rejected
            and not blocked
        )
        if not in_offer_or_accept and not (
            can_broadcast
            and (
                (has_origin and raw_dist is not None and raw_dist <= effective_radius)
                or (not has_origin and not strict)
            )
        ):
            continue
        s_match = build_survey_match_for_actor(ticket, actor_profile, is_offered_to_actor=(actor_id in offered_ids))
        is_rec = bool((actor_id in offered_ids) or (s_match and s_match.get("recommended")))
        if recommended_only and not is_rec:
            continue
        match_scores[str(ticket.get("id") or "")] = float(s_match["score"]) if s_match else 0.0
        matched.append((ticket, raw_dist if in_offer_or_accept or has_origin else None, s_match))

    matched.sort(key=lambda pair: _sort_key(pair[0], actor_id, match_scores))
    presented = coordinates.present_many([public_view(pair[0]) for pair in matched], actor)
    for (raw_ticket, raw_dist, s_match), view in zip(matched, presented, strict=True):
        view["offer_status"] = _offer_status_for(raw_ticket, actor_id)
        if s_match is not None:
            view["survey_match"] = s_match
            view["notification_caption"] = s_match.get("notification_caption")
        view["recommended"] = bool(view["offer_status"] == "offered" or (s_match and s_match.get("recommended")))
        view["card_stripes"] = resolve_card_stripe_keys(raw_ticket, survey_match=s_match)
        for key in (
            "photo_url",
            "video_url",
            "media_items",
            "media_total_bytes",
            "voice_url",
            "voice_duration",
            "is_voice_note",
        ):
            view.setdefault(key, raw_ticket.get(key))
        view["broadcast_radius_m"] = int(round(effective_radius))
        if raw_dist is not None:
            is_accepted = actor_id in accepted_volunteer_ids(raw_ticket)
            view["distance_m_estimate"] = round(raw_dist, 1) if is_accepted else int(round(raw_dist / 50.0) * 50)
            view["within_radius"] = raw_dist <= effective_radius
    return presented, effective_radius, location_status


def select_volunteer_tasks(
    tickets: Iterable[Mapping[str, Any]],
    actor: Mapping[str, Any],
    *,
    include_broadcast: bool = True,
    recommended_only: bool = False,
    from_lat: float | None = None,
    from_lng: float | None = None,
    radius_m: float | None = None,
    strict_radius: bool | None = None,
) -> list[dict[str, Any]]:
    """Backwards-compatible list selector returning visible volunteer tasks."""
    return resolve_volunteer_tasks(
        tickets,
        actor,
        include_broadcast=include_broadcast,
        recommended_only=recommended_only,
        from_lat=from_lat,
        from_lng=from_lng,
        radius_m=radius_m,
        strict_radius=strict_radius,
    )[0]
