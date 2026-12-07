"""Authenticated Search Users (strictly encountered participants) & event-scoped call block routes."""

from __future__ import annotations

from collections.abc import Mapping
from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException, Query
from fastapi.concurrency import run_in_threadpool

from backend.app import auth_service, security
from backend.app.cache import canonical_fallback_store
from backend.app.calls.participants import _is_admin_uid, resolve_event_participant_ids
from backend.app.calls.signal_ops import cleanup_ties_on_block
from backend.app.security_guard.avatar_security import resolve_default_avatar_color
from backend.app.workflow.user_profile_enrichment import build_rich_user_profile_extras

from ..runtime import get_router_runtime
from ..user_relations_router import broadcast_relation_change

router = APIRouter(tags=["encounters"])

_ALLOWED_SOURCES = frozenset({"profile_view", "call_answered", "call_declined"})


def _resolve_non_admin_target(actor_id: str, raw_target_id: str) -> dict[str, Any]:
    target = auth_service.auth_service.get_user(raw_target_id) or auth_service.auth_service.find_user(raw_target_id)
    if target is None:
        raise HTTPException(status_code=404, detail="Target user not found.")
    resolved_id = str(target["id"]).strip()
    if resolved_id == actor_id:
        raise HTTPException(status_code=422, detail="Cannot target your own account.")
    if _is_admin_uid(resolved_id, str(target.get("role") or "")):
        raise HTTPException(status_code=403, detail="Admin accounts cannot be targeted by this action.")
    return target


def _ticket_participant_ids(ticket: Mapping[str, Any]) -> set[str]:
    rep_ref, active_vols = resolve_event_participant_ids(ticket)
    completed = {str(v).strip() for v in (ticket.get("completed_volunteer_ids") or ()) if str(v).strip()}
    out = set(active_vols) | completed
    if rep_ref:
        out.add(rep_ref)
    return out


@router.post("/api/users/encounters/record")
async def record_user_encounter(
    body: dict[str, Any] = Body(...),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _record() -> dict[str, Any]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        actor_id = str(actor["id"]).strip()
        raw_target = str((body or {}).get("target_user_id") or "").strip()
        event_id = str((body or {}).get("event_id") or "").strip()
        source = str((body or {}).get("source") or "profile_view").strip().lower()
        if not raw_target or not event_id:
            raise HTTPException(status_code=422, detail="target_user_id and event_id are required.")
        if source not in _ALLOWED_SOURCES:
            raise HTTPException(status_code=422, detail="Invalid encounter source.")
        ticket = rt.get_incident(event_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Event not found.")
        target = _resolve_non_admin_target(actor_id, raw_target)
        resolved_id = str(target["id"]).strip()
        if resolved_id not in _ticket_participant_ids(ticket):
            raise HTTPException(status_code=403, detail="Target user is not a participant of this event.")
        rec = canonical_fallback_store.record_encounter(actor_id, resolved_id, event_id=event_id, source=source)
        return {"ok": True, "encounter": rec}

    return await run_in_threadpool(_record)


@router.get("/api/users/encounters")
async def list_encountered_users(
    q: str = Query(default=""),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _load() -> dict[str, Any]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        actor_id = str(actor["id"]).strip()
        query = str(q or "").strip().lower()
        raw_encounters = canonical_fallback_store.list_encounters(actor_id)
        if not raw_encounters:
            return {"items": [], "total": 0}
        incidents = rt.list_incidents()
        items: list[dict[str, Any]] = []
        for enc in raw_encounters:
            target_id = str(enc.get("target_id") or "").strip()
            if not target_id or target_id == actor_id or _is_admin_uid(target_id):
                continue
            user = auth_service.auth_service.get_user(target_id)
            if user is None or _is_admin_uid(target_id, str(user.get("role") or "")):
                continue
            display_name = str(user.get("display_name") or user.get("username") or "Warga Siaga").strip()
            username = str(user.get("username") or target_id).strip()
            if query and query not in display_name.lower() and query not in username.lower():
                continue
            extras = build_rich_user_profile_extras(incidents, user, fallback_ref=target_id)
            items.append(
                {
                    "user_id": target_id,
                    "username": username,
                    "display_name": display_name,
                    "role": str(user.get("role") or "volunteer"),
                    "avatar_data": user.get("avatar_data"),
                    "avatar_color": user.get("avatar_color") or resolve_default_avatar_color(user),
                    "joined_at": user.get("created_at"),
                    "bio": extras["bio"],
                    "linkedin": extras["linkedin"],
                    "instagram": extras["instagram"],
                    "facebook": extras["facebook"],
                    "profession": extras["profession"],
                    "interest_text": extras["interest_text"],
                    "request_ticket_count": extras["request_ticket_count"],
                    "volunteering_done_count": extras["volunteering_done_count"],
                    "last_event": extras["last_event"],
                    "is_muted_by_me": canonical_fallback_store.is_muted_user(actor_id, target_id, fresh=False),
                    "is_call_blocked_by_me": canonical_fallback_store.is_directed_block(
                        actor_id, target_id, fresh=False
                    ),
                    "last_encounter_event_id": enc.get("last_event_id"),
                    "encounter_source": enc.get("source") or "profile_view",
                    "encountered_at": enc.get("encountered_at"),
                }
            )
        return {"items": items, "total": len(items)}

    return await run_in_threadpool(_load)


@router.post("/api/events/{event_id}/calls/block/{target_user_id}")
@router.post("/api/incidents/{event_id}/calls/block/{target_user_id}")
async def block_event_call_user(
    event_id: str,
    target_user_id: str,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _block() -> tuple[str, str, int]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        actor_id = str(actor["id"]).strip()
        if rt.get_incident(event_id) is None:
            raise HTTPException(status_code=404, detail="Event not found.")
        target = _resolve_non_admin_target(actor_id, target_user_id)
        resolved_id = str(target["id"]).strip()
        ver = canonical_fallback_store.record_event_call_block(actor_id, resolved_id, event_id)
        return actor_id, resolved_id, ver

    actor_id, resolved_id, ver = await run_in_threadpool(_block)
    await cleanup_ties_on_block(rt, blocker_id=actor_id, blocked_id=resolved_id, event_id=event_id)
    await broadcast_relation_change(
        rt,
        actor_id=actor_id,
        target_id=resolved_id,
        relation="event_call_block",
        active=True,
        version=ver,
        event_id=event_id,
    )
    return {
        "status": "event_call_blocked",
        "event_id": event_id,
        "blocker_id": actor_id,
        "blocked_id": resolved_id,
        "blocked": True,
        "version": ver,
    }


@router.delete("/api/events/{event_id}/calls/block/{target_user_id}")
@router.delete("/api/incidents/{event_id}/calls/block/{target_user_id}")
async def unblock_event_call_user(
    event_id: str,
    target_user_id: str,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _unblock() -> tuple[str, str, int]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        actor_id = str(actor["id"]).strip()
        target = auth_service.auth_service.get_user(target_user_id) or auth_service.auth_service.find_user(
            target_user_id
        )
        resolved_id = str(target["id"]).strip() if target is not None else target_user_id.strip()
        if resolved_id == actor_id:
            raise HTTPException(status_code=422, detail="Cannot target your own account.")
        ver = canonical_fallback_store.unrecord_event_call_block(actor_id, resolved_id, event_id)
        return actor_id, resolved_id, ver

    actor_id, resolved_id, ver = await run_in_threadpool(_unblock)
    await broadcast_relation_change(
        rt,
        actor_id=actor_id,
        target_id=resolved_id,
        relation="event_call_block",
        active=False,
        version=ver,
        event_id=event_id,
    )
    return {
        "status": "event_call_unblocked",
        "event_id": event_id,
        "blocker_id": actor_id,
        "blocked_id": resolved_id,
        "blocked": False,
        "version": ver,
    }
