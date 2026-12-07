"""Targeted atomic auto-offer dispatcher and multi-stage lifecycle selection triggers."""

from __future__ import annotations

import asyncio
import logging
import time
from typing import Any
from collections.abc import Awaitable, Callable, Iterable, Mapping

from fastapi import HTTPException

from backend.app.cache.canonical_fallback_store import canonical_fallback_store
from backend.app.persistence.storage import StateStorageError
from backend.app.routing.geo import haversine_m
from .concept_ontology import extract_semantic_profile
from .similarity_engine import RECOMMEND_THRESHOLD, score_ticket_against_profiles

_LOGGER = logging.getLogger("commencys.matching.dispatcher")
SYSTEM_SURVEY_MATCHER_ACTOR = "system:survey-matcher"
AUTO_OFFER_THRESHOLD = 0.35


def _profile_for_user(user: Mapping[str, Any]) -> dict[str, Any]:
    stored = user.get("survey_profile")
    if isinstance(stored, Mapping) and stored.get("expanded_document") is not None:
        return dict(stored)
    return extract_semantic_profile(str(user.get("profession") or ""), str(user.get("interest_text") or ""))


def _presence_metrics(
    ticket: Mapping[str, Any], user_id: str, presence_by_user: Mapping[str, Mapping[str, Any]] | None
) -> tuple[float | None, bool]:
    if not presence_by_user or user_id not in presence_by_user:
        return None, False
    entry = presence_by_user[user_id]
    is_fresh = (time.time() - float(entry.get("updated_epoch") or 0.0)) <= 300.0
    if not is_fresh:
        return None, False
    is_online = bool(entry.get("is_online", True))
    try:
        dist = round(
            haversine_m(
                float(entry["latitude"]),
                float(entry["longitude"]),
                float(ticket["latitude"]),
                float(ticket["longitude"]),
            ),
            1,
        )
        return dist, is_online
    except (KeyError, TypeError, ValueError):
        return None, is_online


def rank_candidates_for_ticket(
    ticket: Mapping[str, Any],
    users: Iterable[Mapping[str, Any]],
    *,
    presence_by_user: Mapping[str, Mapping[str, Any]] | None = None,
    min_score: float = RECOMMEND_THRESHOLD,
    max_radius_m: float = 5000.0,
    limit: int = 10,
) -> list[dict[str, Any]]:
    """Rank verified opted-in survey responders by semantic alignment, exclusions, readiness, and proximity."""
    reporter_ref = str(ticket.get("reporter_ref") or "")
    rejected = {str(v) for v in (ticket.get("rejected_by") or ()) if v}
    accepted = {str(v) for v in (ticket.get("accepted_volunteer_ids") or ()) if v}
    if ticket.get("accepted_by"):
        accepted.add(str(ticket["accepted_by"]))

    eligible: list[Mapping[str, Any]] = []
    profiles: list[dict[str, Any]] = []
    for user in users:
        uid = str(user.get("id") or "")
        if not uid or uid == reporter_ref or uid in rejected or uid in accepted:
            continue
        if not bool(user.get("verified", False)) or not bool(user.get("survey_completed", False)):
            continue
        if not bool(user.get("survey_offer_opt_in", True)):
            continue
        if not (str(user.get("profession") or "").strip() or str(user.get("interest_text") or "").strip()):
            continue
        if reporter_ref and canonical_fallback_store.is_muted_user(uid, reporter_ref):
            continue
        eligible.append(user)
        profiles.append(_profile_for_user(user))

    if not eligible:
        return []

    scored = score_ticket_against_profiles(ticket, profiles)
    ranked: list[dict[str, Any]] = []
    for user, sem in zip(eligible, scored):
        if sem.get("excluded_by_preference") or float(sem["score"]) < min_score:
            continue
        uid = str(user["id"])
        dist_m, is_online = _presence_metrics(ticket, uid, presence_by_user)
        prox_bonus = (
            round(max(0.0, 0.10 * (1.0 - min(dist_m, max_radius_m) / max(1.0, max_radius_m))), 4)
            if dist_m is not None and dist_m <= max_radius_m
            else 0.0
        )
        readiness_bonus = (0.03 if is_online else 0.0) + (0.02 if str(user.get("role") or "") == "volunteer" else 0.0)
        total = round(min(1.0, float(sem["score"]) + prox_bonus + readiness_bonus), 4)
        ranked.append(
            {
                "user_id": uid,
                "username": str(user.get("username") or uid),
                "display_name": str(user.get("display_name") or user.get("username") or uid),
                "role": str(user.get("role") or "reporter"),
                "profession": str(user.get("profession") or ""),
                "survey_updated_at": user.get("survey_updated_at"),
                "semantic_score": sem["score"],
                "spatial_bonus": prox_bonus,
                "readiness_bonus": round(readiness_bonus, 4),
                "score": total,
                "band": sem["band"],
                "recommendation_tier": sem["recommendation_tier"],
                "recommended": True,
                "matched_concepts": list(sem.get("matched_concepts") or ()),
                "reasons": list(sem["reasons"]),
                "notification_caption": sem["notification_caption"],
                "distance_m": dist_m,
                "is_online": is_online,
            }
        )
    ranked.sort(
        key=lambda item: (
            -float(item["score"]),
            item["distance_m"] if item["distance_m"] is not None else 1e9,
            item["user_id"],
        )
    )
    return ranked[: max(1, limit)]


async def dispatch_auto_survey_offers_for_ticket(
    ticket_id: str,
    *,
    store: dict[str, dict[str, Any]],
    commit_fn: Callable[..., Awaitable[None]],
    record_fn: Callable[[dict[str, Any]], dict[str, Any]],
    broadcaster: Any,
    min_score: float = AUTO_OFFER_THRESHOLD,
    max_offers: int = 3,
) -> list[str]:
    """Automatically offer an open ticket up to `max_offers` aligned survey responders."""
    from backend.app import auth_service, presence_service
    from backend.app.incident_workflow import (
        STATUS_CANCELLED,
        STATUS_RESOLVED,
        audit_entry,
        bump,
        new_ticket_id,
        now_iso,
        record_pipeline_stage,
    )
    from backend.app.matching.queue_ranker import has_exclusive_manual_offer
    from backend.app.realtime import offer_sync as notification_service, volunteer_queue
    from backend.app.workflow import commit_guard, lifecycle_events, ticket_locks

    ticket = store.get(ticket_id)
    if ticket is None or ticket.get("deduplicated_into") or ticket.get("status") in {STATUS_RESOLVED, STATUS_CANCELLED}:
        return []
    if has_exclusive_manual_offer(ticket, volunteer_queue.offered_volunteer_ids(ticket)):
        return []

    def _find_matches() -> list[dict[str, Any]]:
        responders = auth_service.auth_service.list_survey_responders()
        if not responders:
            return []
        raw_presence = getattr(presence_service.presence_service, "_by_user", None)
        return rank_candidates_for_ticket(
            ticket, responders, presence_by_user=raw_presence, min_score=min_score, limit=max(max_offers, 6)
        )

    matches = await asyncio.to_thread(_find_matches)
    if not matches:
        return []

    offered_ids_added: list[str] = []
    async with ticket_locks.lock_for(ticket_id):
        live = store.get(ticket_id)
        if live is None or live.get("deduplicated_into") or live.get("status") in {STATUS_RESOLVED, STATUS_CANCELLED}:
            return []
        existing_offered = volunteer_queue.offered_volunteer_ids(live)
        if has_exclusive_manual_offer(live, existing_offered):
            return []
        slots_left = max(0, max_offers - len(existing_offered))
        if slots_left <= 0:
            return []
        fresh = [m for m in matches if m["user_id"] not in set(existing_offered)][:slots_left]
        if not fresh:
            return []
        snapshots = commit_guard.snapshot_tickets([live])
        offered_list = list(existing_offered)
        offer_ids_by_ref: dict[str, str] = {}
        match_meta = dict(live.get("survey_matches") or {})
        ts = now_iso()
        for item in fresh:
            uid = item["user_id"]
            offer_id = new_ticket_id()
            note = f"Auto-match survey ({item['profession']}, {round(item['score'] * 100)}%): {'; '.join(item['reasons'][:2])}"
            live.setdefault("offers", []).append(
                {
                    "id": offer_id,
                    "incident_id": ticket_id,
                    "volunteer_ref": uid,
                    "offered_by": SYSTEM_SURVEY_MATCHER_ACTOR,
                    "status": "offered",
                    "offered_at": ts,
                    "responded_at": None,
                    "response_note": note[:240],
                    "match_score": item["score"],
                    "match_reasons": item["reasons"],
                }
            )
            offer_ids_by_ref[uid] = offer_id
            offered_ids_added.append(uid)
            offered_list.append(uid)
            live["offered_to"] = uid
            match_meta[uid] = {
                "score": item["score"],
                "band": item["band"],
                "recommendation_tier": item.get("recommendation_tier") or "recommended",
                "recommended": True,
                "matched_concepts": item.get("matched_concepts") or [],
                "reasons": item["reasons"],
                "notification_caption": item.get("notification_caption"),
                "profession": item["profession"],
                "survey_updated_at": item.get("survey_updated_at"),
            }
        live["offered_to_list"] = offered_list
        live["survey_matches"] = match_meta
        record_pipeline_stage(live, "offered", actor_ref=SYSTEM_SURVEY_MATCHER_ACTOR)
        bump(live)
        recipients = await notification_service.select_recipients(live, target_refs=offered_ids_added)
        delivery = await notification_service.publish_assignment(live, recipients, offer_ids_by_ref=offer_ids_by_ref)
        entry = audit_entry(
            ticket_id,
            SYSTEM_SURVEY_MATCHER_ACTOR,
            "assignment_offer",
            detail={"mode": "survey_auto_match", "volunteer_refs": offered_ids_added, "top_score": fresh[0]["score"]},
            model_version=None,
        )
        try:
            await commit_guard.commit_with_rollback(
                commit_fn=commit_fn,
                record_fn=record_fn,
                ticket=live,
                entry=entry,
                snapshots=snapshots,
                commit_kwargs={"deliveries": delivery["deliveries"]},
            )
        except (HTTPException, StateStorageError, RuntimeError, OSError, ValueError) as exc:
            _LOGGER.warning("Survey auto-offer aborted for %s: %s", ticket_id, type(exc).__name__)
            return []

    await broadcaster.send(
        lifecycle_events.build_lifecycle_frame(
            "incident.offered",
            live,
            stage="offered",
            extra={
                "offered_to": live.get("offered_to"),
                "offered_to_list": live.get("offered_to_list") or [],
                "offered_by": SYSTEM_SURVEY_MATCHER_ACTOR,
            },
        )
    )
    return offered_ids_added


async def reevaluate_ticket_selection(
    rt: Any,
    ticket_id: str,
    *,
    force_after_review: bool = False,
) -> list[str]:
    """Safely re-run selective responder offering after Laya retry, admin review, or reject/abandon."""
    from backend.app.config import get_settings

    if rt is None or rt.commit_incident is None or rt.store_map is None:
        return []
    if not force_after_review and get_settings().hitl_block_offer_while_pending:
        return []
    return await dispatch_auto_survey_offers_for_ticket(
        ticket_id,
        store=rt.store_map,
        commit_fn=rt.commit_incident,
        record_fn=rt.record_audit,
        broadcaster=rt.broadcaster,
    )
