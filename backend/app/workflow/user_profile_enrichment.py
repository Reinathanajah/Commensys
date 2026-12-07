"""Rich public user profile enrichment: bio, survey interest, stats, and most recent event."""

from __future__ import annotations

from collections.abc import Iterable, Mapping
from typing import Any

from backend.app.auth import service as auth_service

from .calendar_history import _resolve_volunteer_timestamp, parse_calendar_iso
from .user_stats import summarize_actor_activity_counts


def _user_identity_refs(user: Mapping[str, Any] | None, fallback_ref: str = "") -> tuple[set[str], set[str]]:
    refs = {
        str((user or {}).get("id") or "").strip(),
        str((user or {}).get("username") or "").strip(),
        str((user or {}).get("display_name") or "").strip(),
        str(fallback_ref or "").strip(),
    } - {""}
    return refs, {r.lower() for r in refs}


def _resolve_ticket_completion_timestamp(ticket: Mapping[str, Any], volunteer_ts: Any) -> tuple[str | None, float]:
    raw_stages = ticket.get("stage_timestamps")
    stages: Mapping[str, Any] = raw_stages if isinstance(raw_stages, Mapping) else {}
    candidates = [
        ticket.get("resolved_at"),
        stages.get("resolved"),
        ticket.get("updated_at"),
        volunteer_ts.isoformat() if hasattr(volunteer_ts, "isoformat") else None,
        stages.get("accepted"),
        ticket.get("created_at"),
    ]
    for raw in candidates:
        if not raw:
            continue
        parsed = parse_calendar_iso(raw)
        if parsed is not None:
            return parsed.isoformat(), parsed.timestamp()
    return None, -1.0


def find_user_last_event(
    tickets: Iterable[Mapping[str, Any]],
    user: Mapping[str, Any] | None,
    *,
    fallback_ref: str = "",
) -> dict[str, Any] | None:
    """Return the most recent non-purged event reported or volunteered by the target user."""
    refs, refs_low = _user_identity_refs(user, fallback_ref=fallback_ref)
    if not refs:
        return None
    best_resolved: tuple[float, dict[str, Any]] | None = None
    best_any: tuple[float, dict[str, Any]] | None = None
    for ticket in tickets:
        if ticket.get("purged_by_admin") or ticket.get("purged_by_reporter"):
            continue
        status = str(ticket.get("status") or "").strip().lower()
        if status == "cancelled":
            continue
        t_ref = str(ticket.get("reporter_ref") or "").strip()
        t_name = str(ticket.get("reporter_name") or "").strip().lower()
        is_reporter = bool(t_ref in refs or (t_name and t_name in refs_low))
        vol_ts = _resolve_volunteer_timestamp(ticket, refs)
        completed_vols = {str(v).strip() for v in (ticket.get("completed_volunteer_ids") or ()) if str(v).strip()}
        accepted_vols = {str(v).strip() for v in (ticket.get("accepted_volunteer_ids") or ()) if str(v).strip()}
        is_volunteer = bool(vol_ts is not None or (refs & completed_vols) or (refs & accepted_vols))
        if not is_reporter and not is_volunteer:
            continue
        ts_iso, ts_epoch = _resolve_ticket_completion_timestamp(ticket, vol_ts)
        title = str(ticket.get("title") or ticket.get("category") or "Event Commensys").strip()
        row = {
            "id": str(ticket.get("id") or ""),
            "title": title,
            "status": status or "broadcast",
            "completed_at": ts_iso,
        }
        if status == "resolved" and (best_resolved is None or ts_epoch > best_resolved[0]):
            best_resolved = (ts_epoch, row)
        if best_any is None or ts_epoch > best_any[0]:
            best_any = (ts_epoch, row)
    chosen = best_resolved or best_any
    return chosen[1] if chosen is not None else None


def build_rich_user_profile_extras(
    incidents: Iterable[Mapping[str, Any]],
    user: Mapping[str, Any] | None,
    *,
    fallback_ref: str = "",
) -> dict[str, Any]:
    """Return bio, survey profession/interest, activity counts, and last event summary."""
    uid = str((user or {}).get("id") or fallback_ref or "").strip()
    survey = auth_service.auth_service.get_user_survey(uid) if uid else {}
    ticket_list = list(incidents)
    req_count, vol_done_count = summarize_actor_activity_counts(ticket_list, user, fallback_ref=fallback_ref)
    last_event = find_user_last_event(ticket_list, user, fallback_ref=fallback_ref)
    return {
        "bio": str((user or {}).get("bio") or "").strip(),
        "linkedin": str((user or {}).get("linkedin") or "").strip(),
        "instagram": str((user or {}).get("instagram") or "").strip(),
        "facebook": str((user or {}).get("facebook") or "").strip(),
        "profession": str((survey or {}).get("profession") or "").strip(),
        "interest_text": str((survey or {}).get("interest_text") or "").strip(),
        "request_ticket_count": int(req_count),
        "volunteering_done_count": int(vol_done_count),
        "last_event": last_event,
    }
