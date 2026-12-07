"""Ticket time localization and admin redacted phone preview helpers."""

from __future__ import annotations

from datetime import timedelta, timezone
import hashlib
import json
import re
from typing import Any
from collections.abc import Mapping, Sequence

from fastapi import HTTPException

from backend.app import presence_service
from backend.app.cache import canonical_fallback_store
from backend.app.triage.laya_normalizer import format_display_rationale
from backend.app.workflow.calendar_history import parse_calendar_iso
from .. import auth_service

_ID_MONTHS = (
    "",
    "Januari",
    "Februari",
    "Maret",
    "April",
    "Mei",
    "Juni",
    "Juli",
    "Agustus",
    "September",
    "Oktober",
    "November",
    "Desember",
)


def is_hidden_author_ticket(actor: Mapping[str, Any] | None, ticket: Mapping[str, Any]) -> bool:
    """Return True when non-admin viewer hid/muted the ticket's author."""
    actor_id = str((actor or {}).get("id") or "").strip()
    if not actor_id or str((actor or {}).get("role") or "").strip().lower() == "admin":
        return False
    rep_ref = str(ticket.get("reporter_ref") or "").strip()
    if not rep_ref and ticket.get("reporter_name"):
        u = auth_service.auth_service.find_user(str(ticket.get("reporter_name")))
        rep_ref = str(u.get("id") or "").strip() if u else ""
    if not rep_ref or rep_ref == actor_id:
        return False
    return canonical_fallback_store.is_muted_user(actor_id, rep_ref)


def filter_hidden_tickets(tickets: list[dict[str, Any]], actor: Mapping[str, Any] | None) -> list[dict[str, Any]]:
    """Filter out any ticket authored by users muted or blocked by actor."""
    actor_id = str((actor or {}).get("id") or "").strip()
    return tickets if not actor_id else [t for t in tickets if not is_hidden_author_ticket(actor, t)]


def mask_indonesian_phone_prefix(raw: str | None) -> str | None:
    """Return +62 3-digit prefix followed by redaction dots while rejecting non-dialable input."""
    if not isinstance(raw, str) or not raw.strip():
        return None
    compact = re.sub(r"[\s\-()]+", "", raw.strip())
    if not re.fullmatch(r"\+?[0-9]{5,18}", compact):
        return None
    intl = f"+62{compact[1:]}" if compact.startswith("0") else (f"+{compact}" if compact.startswith("62") else compact)
    if intl.startswith("+62") and len(intl) >= 6:
        after = intl[3:]
        return f"+62 {after[:3]}{'•' * max(4, len(after) - 3)}"
    digits = intl.lstrip("+")
    return f"{'+' if intl.startswith('+') else ''}{digits[:4]}{'•' * max(4, len(digits) - 4)}"


def annotate_ticket_time_view(
    view: dict[str, Any],
    tz_offset_minutes: int,
    *,
    actor: Mapping[str, Any] | None = None,
    raw_ticket: Mapping[str, Any] | None = None,
) -> dict[str, Any]:
    """Attach localized display_time/submission_display and admin-only redacted reporter phone preview."""
    clamped = max(-720, min(840, int(tz_offset_minutes)))
    parsed = parse_calendar_iso(view.get("created_at"))
    view["tz_offset_minutes"] = clamped
    if parsed is not None:
        local_dt = parsed.astimezone(timezone(timedelta(minutes=clamped)))
        view["display_time"] = local_dt.strftime("%H:%M")
        view["submission_display"] = (
            f"{local_dt.day} {_ID_MONTHS[local_dt.month]} {local_dt.year}, {local_dt.strftime('%H:%M')}"
        )
    rep_ref = str(view.get("reporter_ref") or "").strip()
    rep_name_hint = str(view.get("reporter_name") or "").strip()
    user = (
        (
            auth_service.auth_service.get_user(rep_ref, rehydrate_if_missing=False)
            or auth_service.auth_service.find_user(rep_ref, rehydrate_if_missing=False)
        )
        if rep_ref
        else None
    )
    if user is None and rep_name_hint:
        user = auth_service.auth_service.find_user(rep_name_hint, rehydrate_if_missing=False)
    if user is not None:
        fresh_display = str(user.get("display_name") or "").strip()
        raw_name = str(view.get("reporter_name") or "").strip()
        user_uname = str(user.get("username") or "").strip()
        if fresh_display and (not raw_name or raw_name.lower() == user_uname.lower()):
            view["reporter_name"] = fresh_display
        view.setdefault("reporter_user_id", user.get("id"))
        view.setdefault("reporter_joined_at", user.get("created_at"))
        view.setdefault("reporter_avatar_data", user.get("avatar_data"))
        view.setdefault("reporter_avatar_color", user.get("avatar_color"))
    if str((actor or {}).get("role") or "").strip().lower() == "admin":
        raw_phone = (user or {}).get("phone") or (raw_ticket or {}).get("reporter_phone")
        actor_id, target_id = str((actor or {}).get("id") or "").strip(), str((user or {}).get("id") or rep_ref).strip()
        blocked = bool(
            actor_id
            and target_id
            and actor_id != target_id
            and (
                canonical_fallback_store.is_directed_block(actor_id, target_id)
                or canonical_fallback_store.is_directed_block(target_id, actor_id)
            )
        )
        view["is_call_blocked"] = blocked
        view["reporter_phone_masked"] = mask_indonesian_phone_prefix(raw_phone)
        if user is not None and user.get("email"):
            view["reporter_email"] = user.get("email")
    is_fb = (
        str(view.get("triage_status") or "").lower() == "fallback"
        or str(view.get("ai_provider") or "") == "local_heuristic_fallback"
    )
    if view.get("ai_rationale"):
        view["ai_rationale"] = format_display_rationale(view["ai_rationale"], is_fallback=is_fb)
    if isinstance(view.get("laya_advice"), dict) and view["laya_advice"].get("rationale"):
        view["laya_advice"] = {
            **view["laya_advice"],
            "rationale": format_display_rationale(view["laya_advice"]["rationale"], is_fallback=is_fb),
        }
    return view


def annotate_ticket_time_views(
    views: list[dict[str, Any]],
    tz_offset_minutes: int,
    *,
    actor: Mapping[str, Any] | None = None,
    raw_tickets: Sequence[Mapping[str, Any]] | None = None,
) -> list[dict[str, Any]]:
    """Annotate a list of presented ticket views in place using optional raw_tickets for masked phone resolution."""
    raws = raw_tickets if raw_tickets is not None else [None] * len(views)
    for item, raw_ticket in zip(views, raws):
        annotate_ticket_time_view(item, tz_offset_minutes, actor=actor, raw_ticket=raw_ticket)
    return views


def etag_matches(if_none_match: str | None, etag: str) -> bool:
    """Return True when any client If-None-Match token matches the weak/strong ETag."""
    if not if_none_match:
        return False
    canonical = etag[2:] if etag.startswith("W/") else etag
    for raw_tag in if_none_match.split(","):
        tag = raw_tag.strip()
        norm = tag[2:] if tag.startswith("W/") else tag
        if tag == "*" or tag == etag or norm == canonical:
            return True
    return False


def filter_tickets_updated_since(
    tickets: list[dict[str, Any]],
    updated_since: str | None,
) -> list[dict[str, Any]]:
    """Filter tickets whose updated_at (or created_at fallback) is >= updated_since ISO timestamp."""
    if not isinstance(updated_since, str) or not updated_since.strip():
        return tickets
    cutoff = parse_calendar_iso(updated_since.strip())
    if cutoff is None:
        raise HTTPException(status_code=422, detail="Parameter 'updated_since' must be a valid ISO-8601 timestamp.")
    filtered: list[dict[str, Any]] = []
    for ticket in tickets:
        stamp = parse_calendar_iso(ticket.get("updated_at") or ticket.get("created_at"))
        if stamp is not None and stamp >= cutoff:
            filtered.append(ticket)
    return filtered


def compute_incident_list_etag(
    tickets: list[dict[str, Any]],
    *,
    actor: Mapping[str, Any] | None,
    actor_survey: Mapping[str, Any] | None,
    tz_off: int,
    sort_mode: str,
    rec_flag: bool,
    limit: int | None,
    offset: int,
    updated_since: str | None,
    spatial_scope: tuple[Any, ...],
) -> str:
    """Compute weak ETag capturing store ticket versions, caller role/survey scope, and query args."""
    actor_id = str((actor or {}).get("id") or "")
    actor_loc: tuple[float, float] | None = None
    if actor_id and sort_mode == "recommended":
        entry = presence_service.presence_service.get_raw_entry(actor_id)
        if entry and entry.get("latitude") is not None and entry.get("longitude") is not None:
            actor_loc = (round(float(entry["latitude"]), 3), round(float(entry["longitude"]), 3))
    ticket_sig = [
        (
            t.get("id"),
            t.get("version"),
            t.get("updated_at"),
            t.get("status"),
            t.get("triage_status"),
            t.get("urgency"),
            t.get("cluster_id"),
            t.get("offered_to"),
            len(t.get("offered_to_list") or ()),
            len(t.get("accepted_volunteer_ids") or ()),
            len(t.get("offers") or ()),
            t.get("moderation_state"),
        )
        for t in tickets
    ]
    envelope = {
        "actor": (actor_id, str((actor or {}).get("role") or ""), bool((actor or {}).get("verified", False))),
        "survey": (
            (actor_survey or {}).get("survey_updated_at"),
            (actor_survey or {}).get("profession"),
            (actor_survey or {}).get("interest_text"),
            bool((actor_survey or {}).get("survey_completed", False)),
        )
        if actor_survey
        else None,
        "loc": actor_loc,
        "query": (tz_off, sort_mode, rec_flag, limit, offset, updated_since or "", spatial_scope),
        "tickets": ticket_sig,
    }
    raw = json.dumps(envelope, separators=(",", ":"), sort_keys=True, default=str).encode("utf-8")
    return f'W/"{hashlib.sha256(raw).hexdigest()[:24]}"'


def slice_paginated_incidents(
    items: list[dict[str, Any]],
    *,
    limit: int | None,
    offset: int,
) -> tuple[list[dict[str, Any]], int]:
    """Slice ordered public incident views cleanly while preserving total count."""
    total = len(items)
    safe_offset = max(0, offset)
    if limit is not None:
        return items[safe_offset : safe_offset + limit], total
    return (items[safe_offset:] if safe_offset > 0 else items), total
