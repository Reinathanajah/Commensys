"""WebSocket internal match context builder and subscriber frame personalization."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping

from backend.app.workflow.tickets import resolve_card_stripe_keys
from .queue_ranker import build_survey_match_for_actor

_BROADCAST_EVENT_TYPES = frozenset(
    {
        "incident.created",
        "incident.broadcast",
        "incident.ai_updated",
        "incident.offered",
        "incident.corrected",
        "incident.sos",
    }
)
_STRIPE_LIFECYCLE_TYPES = _BROADCAST_EVENT_TYPES | frozenset(
    {
        "incident.assignment_accepted",
        "incident.assignment_rejected",
        "incident.assignment_abandoned",
        "incident.resolved",
        "incident.cancelled",
    }
)


def build_match_context(ticket: Mapping[str, Any]) -> dict[str, Any]:
    """Coordinate-free ticket context carried in internal WS frames before stripping."""
    return {
        "id": str(ticket.get("id") or ""),
        "status": ticket.get("status") or "",
        "title": ticket.get("title") or "",
        "description": ticket.get("description") or "",
        "category": ticket.get("category") or "other",
        "ai_category": ticket.get("ai_category"),
        "urgency": ticket.get("urgency") or "P3",
        "ai_suggested_urgency": ticket.get("ai_suggested_urgency"),
        "created_at": ticket.get("created_at"),
        "updated_at": ticket.get("updated_at"),
        "stage_timestamps": dict(ticket.get("stage_timestamps") or {}),
        "location_name": ticket.get("location_name"),
        "voice_transcript": ticket.get("voice_transcript"),
        "media_context_summary": ticket.get("media_context_summary"),
        "ai_rationale": ticket.get("ai_rationale"),
        "reporter_ref": ticket.get("reporter_ref"),
        "offered_to": ticket.get("offered_to"),
        "offered_to_list": list(ticket.get("offered_to_list") or ()),
        "survey_matches": dict(ticket.get("survey_matches") or {}),
    }


def personalize_ws_frame_for_subscriber(
    clean_frame: Mapping[str, Any],
    raw_frame: Mapping[str, Any],
    user_with_survey: Mapping[str, Any] | None,
) -> dict[str, Any]:
    """Attach caller-only recommendation flags and stripe state onto a WS frame."""
    out = dict(clean_frame)
    event_type = str(raw_frame.get("type") or "")
    if not user_with_survey or not bool(user_with_survey.get("survey_completed", False)):
        return out
    if event_type not in _STRIPE_LIFECYCLE_TYPES:
        return out

    uid = str(user_with_survey.get("id") or "").strip()
    ctx = raw_frame.get("_match_context")
    stub = (
        dict(ctx)
        if isinstance(ctx, Mapping)
        else {
            k: raw_frame.get(k)
            for k in (
                "id",
                "status",
                "title",
                "description",
                "category",
                "ai_category",
                "urgency",
                "voice_transcript",
                "media_context_summary",
                "ai_rationale",
                "offered_to",
                "offered_to_list",
                "reporter_ref",
            )
        }
    )
    raw_scope = raw_frame.get("_scope")
    scope_meta: Mapping[str, Any] = raw_scope if isinstance(raw_scope, Mapping) else {}
    reporter_ref = str(
        stub.get("reporter_ref")
        or scope_meta.get("reporter_ref")
        or clean_frame.get("reporter_ref")
        or raw_frame.get("reporter_ref")
        or ""
    ).strip()
    if uid and reporter_ref and uid == reporter_ref:
        if event_type in _BROADCAST_EVENT_TYPES:
            out["recommended"] = False
        out.pop("survey_match", None)
        out.pop("notification_caption", None)
        out.pop("notification_title", None)
        out["card_stripes"] = resolve_card_stripe_keys(stub, survey_match=None)
        return out
    offered_set = {str(v) for v in (stub.get("offered_to_list") or ()) if v}
    if stub.get("offered_to"):
        offered_set.add(str(stub["offered_to"]))
    is_offered = bool(uid and uid in offered_set)
    match = build_survey_match_for_actor(stub, user_with_survey, is_offered_to_actor=is_offered)
    out["card_stripes"] = resolve_card_stripe_keys(stub, survey_match=match)
    if match is None:
        if event_type in _BROADCAST_EVENT_TYPES:
            out["recommended"] = False
        return out

    out["survey_match"] = match
    out["recommended"] = bool(match.get("recommended", False))
    if event_type not in _BROADCAST_EVENT_TYPES:
        return out

    title = str(stub.get("title") or "Laporan Insiden")
    prof = str(user_with_survey.get("profession") or "Minat Anda")
    for k in (
        "status",
        "category",
        "ai_category",
        "urgency",
        "ai_suggested_urgency",
        "created_at",
        "updated_at",
        "stage_timestamps",
    ):
        if out.get(k) is None and stub.get(k) is not None:
            out[k] = stub[k]
    out["notification_caption"] = match.get("notification_caption")
    out["notification_title"] = (
        f"Penugasan Sesuai Minat ({prof}): {title}"
        if is_offered
        else (f"Direkomendasikan untuk {prof}: {title}" if out["recommended"] else title)
    )
    return out
