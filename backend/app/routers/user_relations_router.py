"""Router for durable user relations: call blocking and event muting with realtime WS fanout."""

from __future__ import annotations

import logging
from typing import Any
from collections.abc import Mapping

from fastapi import APIRouter, Body, Header, HTTPException
from fastapi.concurrency import run_in_threadpool

from backend.app import presence_service
from backend.app.audit import with_ticket_forensics
from backend.app.cache import canonical_fallback_store
from backend.app.cache.transport import RedisTransportError
from backend.app.calls import serialize_event_participants
from backend.app.incident_workflow import STATUS_CANCELLED, STATUS_RESOLVED, audit_entry, bump, now_iso
from backend.app.matching.chatbox import dispatch_volunteer_realtime_notification, record_volunteer_action_event
from backend.app.persistence.storage import StateStorageError
from backend.app.presence.event_binding import clear_arrival_milestones
from backend.app.realtime import volunteer_queue
from backend.app.routing.responder_telemetry import invalidate_responder_telemetry
from backend.app.workflow import commit_guard, lifecycle_events, ticket_locks
from backend.app.workflow.calendar_history import DEFAULT_TZ_OFFSET_MINUTES
from .. import auth_service, security
from ..schemas import DeviceTimezoneRequest
from .runtime import get_router_runtime
from .ticket_presentation import annotate_ticket_time_view, annotate_ticket_time_views, mask_indonesian_phone_prefix

router = APIRouter(tags=["relations"])
_LOGGER = logging.getLogger("commencys.routers.relations")

__all__ = [
    "router",
    "resolve_and_sync_request_tz",
    "mask_indonesian_phone_prefix",
    "annotate_ticket_time_view",
    "annotate_ticket_time_views",
]


def _parse_tz_header(raw: str | None) -> int | None:
    if not isinstance(raw, str) or not raw.strip():
        return None
    val = raw.strip()
    return max(-720, min(840, int(val))) if val.lstrip("+-").isdigit() else None


def resolve_and_sync_request_tz(
    actor: Mapping[str, Any] | None,
    *,
    explicit_tz: int | None = None,
    header_tz: str | None = None,
    tz_name: str = "",
    persist: bool = True,
) -> tuple[int, str]:
    uid = str((actor or {}).get("id") or "").strip()
    incoming = max(-720, min(840, int(explicit_tz))) if isinstance(explicit_tz, int) else _parse_tz_header(header_tz)
    if incoming is not None:
        if not persist or not uid:
            existing = (
                canonical_fallback_store.get_user_timezone(uid, default_offset=DEFAULT_TZ_OFFSET_MINUTES)
                if uid
                else (DEFAULT_TZ_OFFSET_MINUTES, "")
            )
            return (incoming, tz_name or existing[1])
        return canonical_fallback_store.record_user_timezone(uid, incoming, tz_name)
    return (
        canonical_fallback_store.get_user_timezone(uid, default_offset=DEFAULT_TZ_OFFSET_MINUTES)
        if uid
        else (DEFAULT_TZ_OFFSET_MINUTES, "")
    )


@router.get("/api/auth/me/timezone")
@router.get("/api/users/me/timezone")
async def get_device_timezone(
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    def _load() -> dict[str, Any]:
        get_router_runtime().ensure_store()
        actor = security.require_authenticated_actor(authorization)
        off, name = canonical_fallback_store.get_user_timezone(
            str(actor["id"]), default_offset=DEFAULT_TZ_OFFSET_MINUTES
        )
        return {"tz_offset_minutes": off, "tz_name": name}

    return await run_in_threadpool(_load)


@router.put("/api/auth/me/timezone")
@router.put("/api/users/me/timezone")
async def save_device_timezone(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _save() -> dict[str, Any]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        payload = rt.validate(DeviceTimezoneRequest, body)
        off, name = canonical_fallback_store.record_user_timezone(
            str(actor["id"]), payload.tz_offset_minutes, payload.tz_name
        )
        return {"status": "saved", "tz_offset_minutes": off, "tz_name": name}

    return await run_in_threadpool(_save)


async def broadcast_relation_change(
    rt: Any,
    *,
    actor_id: str,
    target_id: str,
    relation: str,
    active: bool,
    version: int,
    event_id: str | None = None,
) -> None:
    broadcaster = getattr(rt, "broadcaster", None)
    if broadcaster is None:
        return
    frame: dict[str, Any] = {
        "type": "user.relation_updated",
        "target_user_id": actor_id,
        "subject_user_id": target_id,
        "relation": relation,
        "active": bool(active),
        "version": int(version),
    }
    if event_id:
        frame["event_id"] = event_id
    await broadcaster.send(frame)


async def _auto_abandon_muted_author_events(rt: Any, *, actor: Mapping[str, Any], muted_author_id: str) -> list[str]:
    """Automatically leave every active event authored by muted_author_id where actor joined as volunteer."""
    actor_id = str(actor.get("id") or "").strip()
    store = getattr(rt, "store_map", None) or {}
    if not actor_id or not muted_author_id or not store:
        return []
    abandoned_ids: list[str] = []
    candidate_ids = [
        str(tid)
        for tid, row in list(store.items())
        if isinstance(row, dict)
        and str(row.get("reporter_ref") or "").strip() == muted_author_id
        and row.get("status") not in {STATUS_RESOLVED, STATUS_CANCELLED}
        and not row.get("purged_by_admin")
        and actor_id in volunteer_queue.accepted_volunteer_ids(row)
    ]
    for tid in candidate_ids:
        ws_frame: dict[str, Any] | None = None
        extra_ab: dict[str, Any] | None = None
        async with ticket_locks.lock_for(tid):
            ticket = store.get(tid)
            if (
                not isinstance(ticket, dict)
                or ticket.get("status") in {STATUS_RESOLVED, STATUS_CANCELLED}
                or actor_id not in volunteer_queue.accepted_volunteer_ids(ticket)
            ):
                continue
            snapshots, stamp = commit_guard.snapshot_tickets([ticket]), now_iso()
            volunteer_queue.sync_offer_on_abandon(ticket, actor_id, stamp, "hidden_by_volunteer")

            def _unbind(u: str = actor_id, t_id: str = tid) -> None:
                presence_service.presence_service.unbind_event(u, t_id)
                clear_arrival_milestones(t_id)
                invalidate_responder_telemetry(t_id)

            await run_in_threadpool(_unbind)
            extra_ab = record_volunteer_action_event(
                ticket,
                action="abandoned",
                volunteer_ref=actor_id,
                volunteer_name=str(actor.get("display_name") or "Relawan Commensys"),
                note="Event disembunyikan oleh relawan",
                acted_at=stamp,
            )
            bump(ticket)
            dec_detail = with_ticket_forensics(
                ticket,
                {"note": "hidden_by_volunteer"},
                extra={"volunteer_name": actor.get("display_name") or actor.get("username")},
            )
            entry = audit_entry(tid, actor_id, "assignment_abandon", detail=dec_detail, model_version=None)
            await commit_guard.commit_with_rollback(
                commit_fn=rt.commit_incident,
                record_fn=rt.record_audit,
                ticket=ticket,
                entry=entry,
                snapshots=snapshots,
            )
            ws_frame = lifecycle_events.build_lifecycle_frame(
                "incident.assignment_abandoned", ticket, stage=ticket.get("status"), extra=extra_ab
            )
            snap = await run_in_threadpool(serialize_event_participants, rt, ticket, viewer=actor)
            ws_frame["accepted_volunteer_ids"] = snap["accepted_volunteer_ids"]
            ws_frame["accepted_volunteer_profiles"] = snap["volunteers"]
            abandoned_ids.append(tid)
        if ws_frame is not None and extra_ab is not None and getattr(rt, "broadcaster", None) is not None:
            try:
                await dispatch_volunteer_realtime_notification(
                    broadcaster=rt.broadcaster,
                    recipient_uid=muted_author_id,
                    ws_frame=ws_frame,
                    volunteer_event=extra_ab["volunteer_notification"],
                    tid=tid,
                )
            except (RedisTransportError, StateStorageError, RuntimeError, OSError, TimeoutError, ValueError) as exc:
                _LOGGER.warning("Hide-event abandon WS fanout warning (%s): %s", tid, type(exc).__name__)
    return abandoned_ids


@router.get("/api/users/relations")
async def get_user_relations(authorization: str | None = Header(default=None, alias="Authorization")) -> dict[str, Any]:
    def _load() -> dict[str, Any]:
        get_router_runtime().ensure_store()
        actor = security.require_authenticated_actor(authorization)
        return canonical_fallback_store.get_user_relations(str(actor["id"]))

    return await run_in_threadpool(_load)


@router.post("/api/users/{target_user_id}/mute")
async def mute_user_events(
    target_user_id: str, authorization: str | None = Header(default=None, alias="Authorization")
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _mute() -> tuple[dict[str, Any], str, str, int]:
        rt.ensure_store()
        actor = dict(security.require_authenticated_actor(authorization))
        actor_id = str(actor["id"])
        target_user = auth_service.auth_service.get_user(target_user_id) or auth_service.auth_service.find_user(
            target_user_id
        )
        if target_user is None:
            raise HTTPException(status_code=404, detail="Target user not found.")
        resolved_id = str(target_user["id"])
        if actor_id == resolved_id:
            raise HTTPException(status_code=422, detail="Cannot mute your own events.")
        ver = canonical_fallback_store.record_mute(actor_id, resolved_id)
        return actor, actor_id, resolved_id, ver

    actor, actor_id, resolved_id, ver = await run_in_threadpool(_mute)
    abandoned_ids = await _auto_abandon_muted_author_events(rt, actor=actor, muted_author_id=resolved_id)
    await broadcast_relation_change(
        rt, actor_id=actor_id, target_id=resolved_id, relation="mute", active=True, version=ver
    )
    return {
        "status": "muted",
        "muter_id": actor_id,
        "muted_id": resolved_id,
        "muted": True,
        "version": ver,
        "abandoned_incident_ids": abandoned_ids,
    }


@router.delete("/api/users/{target_user_id}/mute")
async def unmute_user_events(
    target_user_id: str, authorization: str | None = Header(default=None, alias="Authorization")
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _unmute() -> tuple[str, str, int]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        actor_id = str(actor["id"])
        target_user = auth_service.auth_service.get_user(target_user_id) or auth_service.auth_service.find_user(
            target_user_id
        )
        resolved_id = str(target_user["id"]) if target_user is not None else target_user_id
        if actor_id == resolved_id:
            raise HTTPException(status_code=422, detail="Cannot unmute your own account.")
        ver = canonical_fallback_store.unrecord_mute(actor_id, resolved_id)
        return actor_id, resolved_id, ver

    actor_id, resolved_id, ver = await run_in_threadpool(_unmute)
    await broadcast_relation_change(
        rt, actor_id=actor_id, target_id=resolved_id, relation="mute", active=False, version=ver
    )
    return {"status": "unmuted", "muter_id": actor_id, "muted_id": resolved_id, "muted": False, "version": ver}
