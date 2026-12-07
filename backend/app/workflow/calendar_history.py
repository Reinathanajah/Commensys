"""Per-user 1-year calendar history extraction across reported and volunteered tickets."""

from __future__ import annotations

from collections.abc import Iterable, Mapping
from datetime import datetime, timedelta, timezone, UTC
from typing import Any

from backend.app.routing.geocoder import normalize_ticket_location_sync

MAX_CALENDAR_HISTORY_DAYS = 366
DEFAULT_TZ_OFFSET_MINUTES = 420
_VOLUNTEER_ACTIVE_STATUSES = frozenset({"accepted", "completed", "resolved"})


def parse_calendar_iso(value: Any) -> datetime | None:
    if not isinstance(value, str) or not value.strip():
        return None
    raw = value.strip()
    raw = f"{raw[:-1]}+00:00" if raw.endswith("Z") else raw
    try:
        parsed = datetime.fromisoformat(raw)
    except ValueError:
        return None
    return parsed.replace(tzinfo=UTC) if parsed.tzinfo is None else parsed.astimezone(UTC)


def _actor_refs(actor: Mapping[str, Any]) -> set[str]:
    return {str(actor.get("id") or "").strip(), str(actor.get("username") or "").strip()} - {""}


def _brief_explanation(ticket: Mapping[str, Any]) -> str:
    raw = str(ticket.get("description") or "").strip() or str(ticket.get("title") or "").strip()
    cleaned = " ".join(raw.split())
    if not cleaned:
        return "Aktivitas koordinasi tiket komunitas."
    return cleaned if len(cleaned) <= 120 else f"{cleaned[:117].rstrip()}..."


def _resolve_volunteer_timestamp(ticket: Mapping[str, Any], actor_refs: set[str]) -> datetime | None:
    matched_offer = next(
        (
            o
            for o in reversed(ticket.get("offers") or ())
            if isinstance(o, Mapping)
            and str(o.get("volunteer_ref") or "").strip() in actor_refs
            and str(o.get("status") or "").lower() in _VOLUNTEER_ACTIVE_STATUSES
        ),
        None,
    )
    accepted_refs = {str(v).strip() for v in (ticket.get("accepted_volunteer_ids") or ()) if v}
    if ticket.get("accepted_by"):
        accepted_refs.add(str(ticket["accepted_by"]).strip())
    if (
        str(ticket.get("status") or "").lower() == "resolved"
        and not ticket.get("purged_by_admin")
        and not ticket.get("purged_by_reporter")
    ):
        accepted_refs.update(str(v).strip() for v in (ticket.get("completed_volunteer_ids") or ()) if v)
    if matched_offer is None and not (actor_refs & accepted_refs):
        return None

    raw_stage_ts = ticket.get("stage_timestamps")
    stage_ts: Mapping[str, Any] = raw_stage_ts if isinstance(raw_stage_ts, Mapping) else {}
    candidates = (
        matched_offer.get("responded_at") if matched_offer else None,
        stage_ts.get("accepted"),
        ticket.get("resolved_at"),
        matched_offer.get("offered_at") if matched_offer else None,
        ticket.get("created_at"),
    )
    return next((dt for dt in (parse_calendar_iso(c) for c in candidates) if dt is not None), None)


def _build_event(
    ticket: Mapping[str, Any],
    *,
    activity_type: str,
    activity_label: str,
    occurred_utc: datetime,
    tz: timezone,
) -> dict[str, Any]:
    shifted = occurred_utc.astimezone(tz)
    return {
        "id": str(ticket.get("id") or ""),
        "activity_type": activity_type,
        "activity_label": activity_label,
        "title": str(ticket.get("title") or ticket.get("category") or "Tiket Komunitas"),
        "brief_explanation": _brief_explanation(ticket),
        "category": str(ticket.get("category") or "other"),
        "urgency": str(ticket.get("urgency") or "P4"),
        "status": str(ticket.get("status") or "acknowledged"),
        "location_name": normalize_ticket_location_sync(
            ticket.get("location_name"), float(ticket["latitude"]), float(ticket["longitude"])
        )
        if ticket.get("latitude") is not None and ticket.get("longitude") is not None
        else str(ticket.get("location_name") or ""),
        "date_key": shifted.date().isoformat(),
        "occurred_at": occurred_utc.isoformat(),
        "time_wib": shifted.strftime("%H:%M"),
        "time_local": shifted.strftime("%H:%M"),
    }


def extract_user_calendar_history(
    tickets: Iterable[Mapping[str, Any]],
    actor: Mapping[str, Any],
    *,
    days: int = MAX_CALENDAR_HISTORY_DAYS,
    tz_offset_minutes: int = DEFAULT_TZ_OFFSET_MINUTES,
    now_utc: datetime | None = None,
) -> dict[str, Any]:
    """Build <=1 year bounded Request Ticket + Volunteer Ticket history for actor."""
    clamped_days = max(1, min(MAX_CALENDAR_HISTORY_DAYS, int(days)))
    clamped_tz = max(-720, min(840, int(tz_offset_minutes)))
    tz = timezone(timedelta(minutes=clamped_tz))
    end_utc = (now_utc or datetime.now(UTC)).astimezone(UTC)
    start_utc = end_utc - timedelta(days=clamped_days)
    upper_utc = end_utc if now_utc is not None else end_utc + timedelta(minutes=5)
    refs = _actor_refs(actor)

    events: list[dict[str, Any]] = []
    if refs:
        for ticket in tickets:
            if str(ticket.get("reporter_ref") or "").strip() in refs:
                created_utc = parse_calendar_iso(ticket.get("created_at"))
                if created_utc is not None and start_utc <= created_utc <= upper_utc:
                    events.append(
                        _build_event(
                            ticket,
                            activity_type="request_ticket",
                            activity_label="Request Ticket",
                            occurred_utc=created_utc,
                            tz=tz,
                        )
                    )
            vol_utc = _resolve_volunteer_timestamp(ticket, refs)
            if vol_utc is not None and start_utc <= vol_utc <= upper_utc:
                events.append(
                    _build_event(
                        ticket,
                        activity_type="volunteer_ticket",
                        activity_label="Volunteer Ticket",
                        occurred_utc=vol_utc,
                        tz=tz,
                    )
                )

    events.sort(key=lambda item: item["occurred_at"], reverse=True)
    dates: dict[str, dict[str, Any]] = {}
    for item in events:
        bucket = dates.setdefault(
            item["date_key"],
            {"has_request": False, "has_volunteer": False, "request_count": 0, "volunteer_count": 0, "items": []},
        )
        if item["activity_type"] == "request_ticket":
            bucket["has_request"] = True
            bucket["request_count"] += 1
        else:
            bucket["has_volunteer"] = True
            bucket["volunteer_count"] += 1
        bucket["items"].append(item)

    return {
        "max_days": clamped_days,
        "window_start": start_utc.astimezone(tz).date().isoformat(),
        "window_end": end_utc.astimezone(tz).date().isoformat(),
        "tz_offset_minutes": clamped_tz,
        "total_requests": sum(1 for e in events if e["activity_type"] == "request_ticket"),
        "total_volunteers": sum(1 for e in events if e["activity_type"] == "volunteer_ticket"),
        "dates": dates,
        "items": events,
    }
