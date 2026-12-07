"""Queue annotation, exclusive-offer detection, and selective recommendation sorting."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping, Sequence

from backend.app.workflow.tickets import resolve_card_stripe_keys
from .offer_dispatcher import SYSTEM_SURVEY_MATCHER_ACTOR
from .similarity_engine import RECOMMEND_THRESHOLD, score_ticket_for_user

_URGENCY_RANK = {"P1": 0, "P2": 1, "P3": 2, "P4": 3}


def has_exclusive_manual_offer(ticket: Mapping[str, Any], offered_ids: set[str] | tuple[str, ...] | list[str]) -> bool:
    """Return True when a ticket carries an admin/manual targeted offer vs system survey-matcher."""
    if not offered_ids:
        return False
    offers = [o for o in (ticket.get("offers") or ()) if isinstance(o, Mapping)]
    active_offers = [
        o for o in offers if str(o.get("status") or "") == "offered" and o.get("volunteer_ref") in offered_ids
    ]
    if not active_offers:
        return True
    return any(str(o.get("offered_by") or "") != SYSTEM_SURVEY_MATCHER_ACTOR for o in active_offers)


def build_survey_match_for_actor(
    raw_ticket: Mapping[str, Any],
    actor_user: Mapping[str, Any] | None,
    *,
    is_offered_to_actor: bool,
    include_non_recommended: bool = False,
) -> dict[str, Any] | None:
    """Compute or retrieve per-actor survey relevance; hides low-noise hits unless offered or requested."""
    if not actor_user or not bool(actor_user.get("survey_completed", False)):
        return None
    uid = str(actor_user.get("id") or "").strip()
    reporter_ref = str(raw_ticket.get("reporter_ref") or "").strip()
    if uid and reporter_ref and uid == reporter_ref:
        return None
    stored = (
        (raw_ticket.get("survey_matches") or {}).get(uid)
        if isinstance(raw_ticket.get("survey_matches"), Mapping)
        else None
    )
    current_prof = str(actor_user.get("profession") or "")
    if (
        isinstance(stored, Mapping)
        and str(stored.get("profession") or "") == current_prof
        and stored.get("survey_updated_at") == actor_user.get("survey_updated_at")
        and stored.get("notification_caption")
    ):
        score = float(stored.get("score") or 0.0)
        is_rec = bool(stored.get("recommended", score >= RECOMMEND_THRESHOLD))
        if not is_rec and not is_offered_to_actor and not include_non_recommended:
            return None
        return {
            "score": score,
            "band": str(stored.get("band") or "moderate"),
            "recommendation_tier": str(stored.get("recommendation_tier") or ("recommended" if is_rec else "adjacent")),
            "recommended": is_rec or is_offered_to_actor,
            "excluded_by_preference": bool(stored.get("excluded_by_preference", False)),
            "matched_concepts": list(stored.get("matched_concepts") or ()),
            "reasons": list(stored.get("reasons") or ()),
            "matched_profession": str(stored.get("profession") or current_prof),
            "notification_caption": str(stored.get("notification_caption") or ""),
            "offer_source": "survey_match" if is_offered_to_actor else "recommendation",
        }
    if not (current_prof.strip() or str(actor_user.get("interest_text") or "").strip()):
        return None
    sem = score_ticket_for_user(raw_ticket, actor_user)
    is_rec = bool(sem.get("recommended", False))
    if not is_rec and not is_offered_to_actor and not include_non_recommended:
        return None
    return {
        "score": float(sem["score"]),
        "band": str(sem["band"]),
        "recommendation_tier": str(sem.get("recommendation_tier") or "adjacent"),
        "recommended": is_rec or is_offered_to_actor,
        "excluded_by_preference": bool(sem.get("excluded_by_preference", False)),
        "matched_concepts": list(sem.get("matched_concepts") or ()),
        "matched_domains": list(sem.get("matched_domains") or ()),
        "reasons": list(sem["reasons"]),
        "matched_profession": current_prof,
        "notification_caption": str(sem.get("notification_caption") or ""),
        "offer_source": "survey_match" if is_offered_to_actor else "recommendation",
    }


def annotate_public_tickets(
    views: list[dict[str, Any]],
    raw_tickets: Sequence[Mapping[str, Any]],
    actor: Mapping[str, Any] | None,
    *,
    sort_mode: str = "recent",
    recommended_only: bool = False,
) -> list[dict[str, Any]]:
    """Annotate presented ticket dicts with caller's recommendation badge, caption, and selective sorting."""
    actor_id = str(actor.get("id") or "") if actor else ""
    survey_ready = bool(actor and actor.get("survey_completed", False))
    annotated: list[tuple[dict[str, Any], Mapping[str, Any], bool, float]] = []

    for view, raw in zip(views, raw_tickets):
        offered_set = {str(v) for v in (raw.get("offered_to_list") or ()) if v}
        if raw.get("offered_to"):
            offered_set.add(str(raw["offered_to"]))
        is_self_reporter = bool(actor_id and str(raw.get("reporter_ref") or "").strip() == actor_id)
        is_offered = False if is_self_reporter else bool(actor_id and actor_id in offered_set)
        match = (
            None
            if is_self_reporter
            else (build_survey_match_for_actor(raw, actor, is_offered_to_actor=is_offered) if survey_ready else None)
        )
        is_rec = bool(is_offered or (match and match.get("recommended")))
        if match is not None:
            view["survey_match"] = match
            view["notification_caption"] = match.get("notification_caption")
        view["recommended"] = is_rec
        view["card_stripes"] = resolve_card_stripe_keys(raw, survey_match=match)
        if recommended_only and not is_rec:
            continue
        annotated.append((view, raw, is_offered, float(match["score"]) if match else (1.0 if is_offered else 0.0)))

    if sort_mode == "recommended":
        annotated.sort(
            key=lambda item: (
                0 if item[2] else (1 if item[0]["recommended"] else 2),
                -item[3],
                _URGENCY_RANK.get(str(item[1].get("urgency") or "P4").upper(), 4),
            )
        )
    return [item[0] for item in annotated]
