"""Pure UU PDP Pasal 13 personal data portability export builder."""

from __future__ import annotations

from collections.abc import Iterable, Mapping
from datetime import UTC, datetime
from typing import Any

from ..config import Settings, get_settings
from .legal_versions import resolve_legal_versions

_EXCLUDED_PROFILE_KEYS = frozenset({"password_hash", "_pending_consent"})


def _safe_profile(user: Mapping[str, Any]) -> dict[str, Any]:
    return {k: v for k, v in user.items() if k not in _EXCLUDED_PROFILE_KEYS and not str(k).startswith("_")}


def _summarize_incident(ticket: Mapping[str, Any], *, include_exact_location: bool) -> dict[str, Any]:
    item: dict[str, Any] = {
        "id": ticket.get("id"),
        "title": ticket.get("title"),
        "description": ticket.get("description"),
        "category": ticket.get("category"),
        "severity": ticket.get("severity"),
        "urgency": ticket.get("urgency"),
        "status": ticket.get("status"),
        "location_name": ticket.get("location_name"),
        "created_at": ticket.get("created_at"),
        "updated_at": ticket.get("updated_at"),
        "resolved_at": ticket.get("resolved_at"),
        "triage_status": ticket.get("triage_status"),
        "ai_category": ticket.get("ai_category"),
        "ai_suggested_urgency": ticket.get("ai_suggested_urgency"),
        "triage_appeal_status": ticket.get("triage_appeal_status"),
        "triage_appeal_reason": ticket.get("triage_appeal_reason"),
        "triage_appeal_requested_at": ticket.get("triage_appeal_requested_at"),
        "media_count": len(ticket.get("media_items") or ()),
    }
    if include_exact_location:
        item["latitude"] = ticket.get("latitude")
        item["longitude"] = ticket.get("longitude")
    return item


def _matches_user_participation(ticket: Mapping[str, Any], uid: str) -> bool:
    if str(ticket.get("accepted_by") or "") == uid:
        return True
    accepted_ids = {str(v) for v in (ticket.get("accepted_volunteer_ids") or ()) if v}
    if uid in accepted_ids:
        return True
    for offer in ticket.get("offers") or ():
        if isinstance(offer, Mapping) and str(offer.get("responder_id") or "") == uid:
            return True
    return False


def build_user_data_export(
    *,
    user: Mapping[str, Any],
    survey: Mapping[str, Any] | None,
    consents: Iterable[Mapping[str, Any]],
    incidents: Iterable[Mapping[str, Any]],
    audit_entries: Iterable[Mapping[str, Any]],
    settings: Settings | None = None,
) -> dict[str, Any]:
    """Assemble a portable JSON snapshot of all personal data held for a user."""
    cfg = settings or get_settings()
    privacy_ver, terms_ver = resolve_legal_versions(cfg)
    uid = str(user.get("id") or "")
    uname = str(user.get("username") or "")
    refs = {uid, uname} - {""}

    reported: list[dict[str, Any]] = []
    participated: list[dict[str, Any]] = []
    for ticket in incidents:
        if bool(ticket.get("purged_by_admin") or ticket.get("purged_by_reporter")):
            continue
        is_owner = str(ticket.get("reporter_ref") or "").strip() in refs
        if is_owner:
            reported.append(_summarize_incident(ticket, include_exact_location=True))
        elif _matches_user_participation(ticket, uid):
            participated.append(_summarize_incident(ticket, include_exact_location=False))

    actor_tokens = {uid, f"{user.get('role') or 'reporter'}:{uid}"}
    own_audits = [
        {
            "incident_id": entry.get("incident_id"),
            "action": entry.get("action"),
            "at": entry.get("at"),
        }
        for entry in audit_entries
        if str(entry.get("actor") or "") in actor_tokens
    ][-200:]

    return {
        "schema_version": "commensys-pdp-export-v1",
        "exported_at": datetime.now(UTC).isoformat(),
        "legal_versions": {
            "privacy_policy_version": privacy_ver,
            "terms_version": terms_ver,
        },
        "profile": _safe_profile(user),
        "volunteer_survey": dict(survey) if survey else None,
        "consents": [dict(c) for c in consents],
        "incidents_reported": reported,
        "incidents_participated": participated,
        "audit_activity_summary": own_audits,
    }
