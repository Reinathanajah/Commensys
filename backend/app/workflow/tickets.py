from __future__ import annotations

from typing import Any
from collections.abc import Mapping, MutableMapping

from ..routing.geocoder import normalize_ticket_location_sync
from .constants import (
    DEFAULT_URGENCY,
    STATUS_ACCEPTED,
    STATUS_ACKNOWLEDGED,
    STATUS_CANCELLED,
    STATUS_RESOLVED,
    URGENCY_SOURCE_AI,
    URGENCY_SOURCE_CORRECTED,
    internal_keys,
    now_iso,
)

RECOMMENDED_MIN_SCORE = 0.40
_PRIORITY_STRIPE_MAP = {
    "P1": "darurat",
    "EMERGENCY": "darurat",
    "CRITICAL": "darurat",
    "P2": "moderate",
    "URGENT": "moderate",
    "MODERATE": "moderate",
    "HIGH": "moderate",
    "P3": "normal",
    "NORMAL": "normal",
    "MEDIUM": "normal",
    "P4": "lainnya",
    "LOW": "lainnya",
    "OTHER": "lainnya",
}


def resolve_priority_stripe_key(urgency: Any) -> str:
    """Maps raw urgency/priority codes into canonical Lapis Legit stripe keys."""
    code = str(urgency or "").strip().upper()
    return _PRIORITY_STRIPE_MAP.get(code, "lainnya")


def _is_recommended_match(survey_match: Any) -> bool:
    if not isinstance(survey_match, dict) or bool(survey_match.get("excluded_by_preference")):
        return False
    raw_score = survey_match.get("score")
    if raw_score is None:
        return False
    try:
        return float(raw_score) > RECOMMENDED_MIN_SCORE
    except (TypeError, ValueError):
        return False


def resolve_card_stripe_keys(
    ticket: Mapping[str, Any],
    *,
    survey_match: dict[str, Any] | None = None,
) -> list[str]:
    """Computes ordered vertical stripe keys for Laporan & Peringatan cards."""
    status = str(ticket.get("status") or "").strip().lower()
    if status == "resolved":
        return ["resolved"]
    stripes = [resolve_priority_stripe_key(ticket.get("urgency"))]
    effective_match = survey_match if survey_match is not None else ticket.get("survey_match")
    if _is_recommended_match(effective_match):
        stripes.append("recommended")
    if status == "accepted":
        stripes.append("accepted")
    return stripes


_AI_KEYS = (
    "ai_category",
    "ai_confidence",
    "ai_suggested_urgency",
    "ai_urgency_conf",
    "ai_rationale",
    "ai_model_version",
    "ai_provider",
    "triage_status",
    "laya_advice",
    "needs_review",
    "voice_transcript",
    "media_context_summary",
)


def base_ticket(
    *,
    ticket_id: str,
    title: str,
    description: str,
    category: str,
    severity: str,
    latitude: float,
    longitude: float,
    location_source: str,
    urgency: str,
    urgency_source: str,
    accuracy_m: float | None = None,
    reporter_name: str | None = None,
    reporter_ref: str | None = None,
    reporter_verified: bool = False,
    location_name: str | None = None,
    photo_url: str | None = None,
    photo_mime_type: str | None = None,
    photo_meta: dict[str, Any] | None = None,
    video_url: str | None = None,
    video_mime_type: str | None = None,
    media_items: list[dict[str, Any]] | None = None,
    media_total_bytes: int = 0,
    voice_url: str | None = None,
    voice_mime_type: str | None = None,
    voice_duration: str | None = None,
    voice_transcript: str | None = None,
    is_voice_note: bool = False,
) -> dict[str, Any]:
    created_at = now_iso()
    initial_stages = [
        {"stage": "acknowledged", "timestamp": created_at, "completed": True, "actor": reporter_ref or "system:intake"}
    ]
    return {
        "id": ticket_id,
        "title": title,
        "description": description,
        "category": category,
        "severity": severity,
        "latitude": latitude,
        "longitude": longitude,
        "accuracy_m": accuracy_m,
        "location_source": location_source,
        "location_name": location_name,
        "reporter_name": reporter_name,
        "reporter_ref": reporter_ref,
        "reporter_verified": bool(reporter_verified),
        "photo_url": photo_url,
        "photo_mime_type": photo_mime_type,
        "photo_meta": photo_meta,
        "video_url": video_url,
        "video_mime_type": video_mime_type,
        "media_items": list(media_items or ()),
        "media_total_bytes": int(media_total_bytes or 0),
        "voice_url": voice_url,
        "voice_mime_type": voice_mime_type,
        "voice_duration": voice_duration,
        "voice_transcript": voice_transcript,
        "media_context_summary": None,
        "is_voice_note": bool(is_voice_note),
        "urgency": urgency,
        "urgency_source": urgency_source,
        "status": STATUS_ACKNOWLEDGED,
        "accepted_by": None,
        "resolved_at": None,
        "ai_category": None,
        "ai_confidence": None,
        "ai_suggested_urgency": None,
        "ai_urgency_conf": None,
        "ai_rationale": None,
        "ai_model_version": None,
        "ai_provider": None,
        "triage_status": "pending",
        "laya_advice": None,
        "needs_review": False,
        "cluster_id": None,
        "cluster_meta": None,
        "cluster_split_locked": False,
        "deduplicated_into": None,
        "reporter_phone": None,
        "created_at": created_at,
        "stage_timestamps": {"acknowledged": created_at},
        "pipeline_stages": initial_stages,
        "offers": [],
        "offered_to": None,
        "offered_to_list": [],
        "accepted_volunteer_ids": [],
        "rejected_by": [],
        "survey_matches": {},
        "card_stripes": [resolve_priority_stripe_key(urgency)],
        "version": 1,
        "_revision": 0,
        "_idempotency_key": None,
    }


def public_view(ticket: Mapping[str, Any]) -> dict[str, Any]:
    data = {key: value for key, value in ticket.items() if key not in internal_keys()}
    data["reporter_phone"] = None
    lat, lng = data.get("latitude"), data.get("longitude")
    if lat is not None and lng is not None:
        data["location_name"] = normalize_ticket_location_sync(data.get("location_name"), float(lat), float(lng))
    if not data.get("card_stripes"):
        data["card_stripes"] = resolve_card_stripe_keys(data)
    return data


def bump(ticket: MutableMapping[str, Any]) -> None:
    ticket["_revision"] = int(ticket.get("_revision", 0)) + 1
    ticket["version"] = max(1, int(ticket.get("version") or 1)) + 1
    ticket["card_stripes"] = resolve_card_stripe_keys(ticket)


MAX_EVENT_PARTICIPANTS = 10


def can_transition_to_accepted(ticket: Mapping[str, Any], actor_ref: str | None = None) -> tuple[bool, str]:
    status = ticket.get("status")
    if status == STATUS_RESOLVED:
        return False, "This report has already been resolved."
    if status == STATUS_CANCELLED:
        return False, "This report has been cancelled."
    if actor_ref:
        if str(ticket.get("reporter_ref") or "").strip() == actor_ref:
            return False, "You cannot accept your own reported incident."
        accepted_ids = {str(v) for v in (ticket.get("accepted_volunteer_ids") or ()) if v}
        if ticket.get("accepted_by"):
            accepted_ids.add(str(ticket["accepted_by"]))
        if actor_ref in accepted_ids:
            return False, "You have already accepted this assignment."
        if len(accepted_ids) >= MAX_EVENT_PARTICIPANTS:
            return False, "Maks Partisipan suatu kejadian tercapai (10)"
    elif status == STATUS_ACCEPTED:
        return False, "This report has already been accepted."
    return True, ""


def can_transition_to_resolved(ticket: Mapping[str, Any], *, is_owner: bool = False) -> tuple[bool, str]:
    status = ticket.get("status")
    if status == STATUS_RESOLVED:
        return False, "This report has already been resolved."
    if status == STATUS_CANCELLED:
        return False, "This report has already been cancelled."
    if status == STATUS_ACCEPTED or (is_owner and status in {STATUS_ACKNOWLEDGED, "broadcast", "offered"}):
        return True, ""
    return False, "Only an accepted assignment can be resolved."


def can_transition_to_cancelled(ticket: Mapping[str, Any]) -> tuple[bool, str]:
    status = ticket.get("status")
    if status == STATUS_CANCELLED:
        return False, "This report has already been cancelled."
    if status == STATUS_RESOLVED:
        return False, "This report has already been resolved."
    if status == STATUS_ACCEPTED:
        return False, "Cannot cancel an assignment already accepted by a volunteer."
    return True, ""


def _rank(urgency: str) -> int:
    return {"P1": 1, "P2": 2, "P3": 3, "P4": 4}.get(urgency, 99)


def apply_classification(ticket: MutableMapping[str, Any], classified: Mapping[str, Any]) -> dict[str, Any]:
    before = {key: ticket.get(key) for key in _AI_KEYS}
    for key in _AI_KEYS:
        if key in classified:
            ticket[key] = classified[key]
    suggested = classified.get("ai_suggested_urgency")
    if (
        suggested
        and ticket.get("urgency_source") != URGENCY_SOURCE_CORRECTED
        and _rank(suggested) < _rank(ticket.get("urgency", DEFAULT_URGENCY))
    ):
        ticket["urgency"] = suggested
        ticket["urgency_source"] = URGENCY_SOURCE_AI
    bump(ticket)
    return {"before": before, "after": {key: ticket.get(key) for key in _AI_KEYS}}


def apply_correction(ticket: MutableMapping[str, Any], changes: Mapping[str, Any]) -> dict[str, Any]:
    before, after = {}, {}
    for key in ("ai_category", "urgency"):
        if (value := changes.get(key)) is not None:
            before[key], ticket[key], after[key] = ticket.get(key), value, value
    if "urgency" in after:
        before["urgency_source"] = ticket.get("urgency_source")
        ticket["urgency_source"] = after["urgency_source"] = URGENCY_SOURCE_CORRECTED
    before["needs_review"], ticket["needs_review"], after["needs_review"] = ticket.get("needs_review"), False, False
    before["triage_status"], ticket["triage_status"], after["triage_status"] = (
        ticket.get("triage_status"),
        "reviewed",
        "reviewed",
    )
    bump(ticket)
    return {"before": before, "after": after}
