"""Authenticated 1-year user reporting & volunteering calendar history endpoint."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Header, HTTPException, Query
from fastapi.concurrency import run_in_threadpool

from backend.app import auth_service, presence_service, security
from backend.app.cache import canonical_fallback_store
from backend.app.cache.invariants.relation_sync import sync_fallback_relations_once
from backend.app.security_guard.avatar_security import resolve_default_avatar_color
from backend.app.workflow.calendar_history import (
    MAX_CALENDAR_HISTORY_DAYS,
    extract_user_calendar_history,
)
from backend.app.workflow.user_profile_enrichment import build_rich_user_profile_extras
from backend.app.workflow.user_stats import build_user_monthly_stats
from ..runtime import get_router_runtime
from ..user_relations_router import resolve_and_sync_request_tz

router = APIRouter(tags=["calendar-history"])


@router.get("/api/auth/me/calendar")
@router.get("/api/incidents/history")
async def get_user_calendar_history(
    days: int = Query(default=MAX_CALENDAR_HISTORY_DAYS, ge=1, le=MAX_CALENDAR_HISTORY_DAYS),
    tz_offset_minutes: int | None = Query(default=None, ge=-720, le=840),
    date: str | None = Query(default=None),
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _build() -> dict[str, Any]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        effective_days = days if isinstance(days, int) else MAX_CALENDAR_HISTORY_DAYS
        effective_tz, _ = resolve_and_sync_request_tz(
            actor,
            explicit_tz=tz_offset_minutes if isinstance(tz_offset_minutes, int) else None,
            header_tz=x_device_tz_offset,
            persist=False,
        )
        payload = extract_user_calendar_history(
            rt.list_incidents(), actor, days=effective_days, tz_offset_minutes=effective_tz
        )
        if isinstance(date, str) and date.strip():
            target = date.strip()
            day_bucket = payload["dates"].get(target)
            payload["selected_date"] = target
            payload["selected_items"] = list(day_bucket["items"]) if day_bucket else []
        return payload

    return await run_in_threadpool(_build)


@router.get("/api/auth/me/stats")
@router.get("/api/incidents/stats")
async def get_user_monthly_stats(
    tz_offset_minutes: int | None = Query(default=None, ge=-720, le=840),
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _build() -> dict[str, Any]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        uid = str(actor.get("id") or "")
        actor_full = (auth_service.auth_service.get_user_with_survey(uid) if uid else None) or dict(actor)
        effective_tz, _ = resolve_and_sync_request_tz(
            actor,
            explicit_tz=tz_offset_minutes if isinstance(tz_offset_minutes, int) else None,
            header_tz=x_device_tz_offset,
            persist=False,
        )
        return build_user_monthly_stats(rt.list_incidents(), actor_full, tz_offset_minutes=effective_tz)

    return await run_in_threadpool(_build)


@router.get("/api/incidents/{ticket_id}/reporter-profile")
async def get_incident_reporter_profile(
    ticket_id: str,
    surface: str | None = Query(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _load() -> dict[str, Any]:
        rt.ensure_store()
        if authorization or surface != "admin_web" or security.is_strict_auth_active():
            actor: Any = security.require_authenticated_actor(authorization)
        else:
            actor = rt.admin_actor(authorization)
            if actor is None:
                admins = auth_service.auth_service.list_users(role="admin")
                if not admins:
                    raise HTTPException(status_code=401, detail="Authentication is required for this operation.")
                actor = admins[0]
        ticket = rt.get_incident(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        reporter_ref, rep_name_hint = (
            str(ticket.get("reporter_ref") or "").strip(),
            str(ticket.get("reporter_name") or "").strip(),
        )
        user = (
            (auth_service.auth_service.get_user(reporter_ref) or auth_service.auth_service.find_user(reporter_ref))
            if reporter_ref
            else None
        )
        if user is None and rep_name_hint:
            user = auth_service.auth_service.find_user(rep_name_hint)
        actor_id, target_id = str(actor.get("id") or "").strip(), str((user or {}).get("id") or reporter_ref).strip()
        is_self = bool(actor_id and target_id and actor_id == target_id)
        if not is_self and target_id and actor_id:
            sync_fallback_relations_once(canonical_fallback_store, viewer_id=actor_id)
        is_muted = (
            False
            if is_self or not target_id
            else canonical_fallback_store.is_muted_user(actor_id, target_id, fresh=False)
        )
        blocked_by_me = (
            False
            if is_self or not target_id
            else canonical_fallback_store.is_directed_block(actor_id, target_id, fresh=False)
        )
        event_blocked_by_me = (
            False
            if is_self or not target_id
            else canonical_fallback_store.is_event_call_blocked(actor_id, target_id, ticket_id, fresh=False)
        )
        blocked_by_reporter = (
            False
            if is_self or not target_id
            else canonical_fallback_store.is_call_blocked_for_event(target_id, actor_id, ticket_id, fresh=False)
        )
        blocked_for_phone = blocked_by_me or event_blocked_by_me or blocked_by_reporter
        extras = build_rich_user_profile_extras(rt.list_incidents(), user, fallback_ref=reporter_ref)
        display_name = str((user or {}).get("display_name") or ticket.get("reporter_name") or "Warga Siaga")
        raw_phone = (user or {}).get("phone") or ticket.get("reporter_phone") or None
        rel_ver = int(canonical_fallback_store.get_user_relations(actor_id).get("version", 0)) if actor_id else 0
        payload: dict[str, Any] = {
            "incident_id": ticket_id,
            "user_id": target_id or None,
            "reporter_ref": reporter_ref or None,
            "display_name": display_name,
            "avatar_data": (user or {}).get("avatar_data"),
            "avatar_color": (user or {}).get("avatar_color") or (resolve_default_avatar_color(user) if user else None),
            "joined_at": (user or {}).get("created_at"),
            "bio": extras["bio"],
            "linkedin": extras["linkedin"],
            "instagram": extras["instagram"],
            "facebook": extras["facebook"],
            "profession": extras["profession"],
            "interest_text": extras["interest_text"],
            "last_event": extras["last_event"],
            "reporter_phone": None if blocked_for_phone else raw_phone,
            "can_call": bool(not is_self and not (blocked_by_me or event_blocked_by_me)),
            "is_self": is_self,
            "is_muted_by_me": is_muted,
            "is_call_blocked_by_me": blocked_by_me,
            "is_event_call_blocked_by_me": event_blocked_by_me,
            "is_blocked_by_reporter": False,
            "is_call_blocked": blocked_by_me or event_blocked_by_me,
            "relation_version": rel_ver,
            "request_ticket_count": extras["request_ticket_count"],
            "volunteering_done_count": extras["volunteering_done_count"],
        }
        if str(actor.get("role") or "").strip().lower() == security.ADMIN_ROLE:
            p = presence_service.presence_service.snapshot_by_user_id(actor).get(target_id) if target_id else None
            payload.update(
                {
                    "email": (user or {}).get("email"),
                    "username": (user or {}).get("username"),
                    "role": (user or {}).get("role"),
                    "is_online": bool(p and p.get("is_online")),
                    "user_exists": user is not None,
                    "can_delete_user": bool(
                        user is not None
                        and not is_self
                        and str((user or {}).get("role") or "").lower() != security.ADMIN_ROLE
                    ),
                }
            )
        return payload

    return await run_in_threadpool(_load)
