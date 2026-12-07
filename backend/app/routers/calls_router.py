"""FastAPI routes for event participants lookup, WebRTC call signaling, & LiveKit session persistence."""

from __future__ import annotations

import logging
from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException, Query
from fastapi.concurrency import run_in_threadpool

from backend.app import auth_service, security
from backend.app.cache.transport import RedisTransportError
from backend.app.calls import (
    build_webrtc_ice_config,
    clear_call_signals,
    dispatch_call_signal,
    get_call_lock,
    is_livekit_ready,
    merge_call_sessions_for_group,
    mint_livekit_participant_token,
    normalize_livekit_room_name,
    pop_call_signals,
    serialize_event_participants,
    split_call_session_from_group,
    update_call_session_media_mode,
)
from backend.app.config import get_settings
from backend.app.persistence.storage import StateStorageError
from backend.app.schema_models import (
    CallSessionMediaRequest,
    CallSessionMergeRequest,
    CallSessionSplitRequest,
    LiveKitTokenRequest,
)

from .event_group_calls_router import router as _event_group_router
from .runtime import get_router_runtime

router = APIRouter()
router.include_router(_event_group_router)
_LOGGER = logging.getLogger("commencys.routers.calls")


def _resolve_call_actor(rt: Any, authorization: str | None, surface: str | None) -> dict[str, Any]:
    if authorization or surface != "admin_web":
        return dict(security.require_authenticated_actor(authorization))
    if security.is_strict_auth_active():
        raise HTTPException(status_code=401, detail="Authentication is required for this operation.")
    actor = rt.admin_actor(authorization)
    if actor is not None:
        return dict(actor)
    admins = auth_service.auth_service.list_users(role="admin")
    if admins:
        return dict(admins[0])
    raise HTTPException(status_code=401, detail="Authentication is required for this operation.")


async def _fanout_peer_packets(rt: Any, packets: list[dict[str, Any]]) -> None:
    broadcaster = getattr(rt, "broadcaster", None)
    if broadcaster is None:
        return
    for pkt in packets:
        try:
            await broadcaster.send({"type": "call.signal", "target_user_id": pkt["to_user_id"], "packet": pkt})
        except (RedisTransportError, StateStorageError, RuntimeError, OSError, TimeoutError, ValueError) as exc:
            _LOGGER.warning("Call session WS fanout warning (%s): %s", pkt.get("signal_type"), type(exc).__name__)


@router.get("/api/calls/ice-config")
async def get_webrtc_ice_config(
    surface: str | None = Query(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    await run_in_threadpool(_resolve_call_actor, get_router_runtime(), authorization, surface)
    settings = get_settings()
    cfg = build_webrtc_ice_config(settings)
    cfg["livekitConfigured"] = is_livekit_ready(settings)
    return cfg


@router.get("/api/calls/signals")
async def poll_incoming_call_signals(
    after_ms: int = Query(default=0, ge=0),
    surface: str | None = Query(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _poll() -> dict[str, Any]:
        rt.ensure_store()
        actor = _resolve_call_actor(rt, authorization, surface)
        uid = str(actor["id"])
        return {"signals": pop_call_signals(rt, uid, after_ms=after_ms), "activeLock": get_call_lock(rt, uid)}

    return await run_in_threadpool(_poll)


@router.delete("/api/calls/signals")
async def delete_call_signals(
    call_id: str | None = Query(default=None),
    surface: str | None = Query(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _clear() -> dict[str, Any]:
        rt.ensure_store()
        actor = _resolve_call_actor(rt, authorization, surface)
        clear_call_signals(rt, str(actor["id"]), call_id=call_id)
        return {"ok": True}

    return await run_in_threadpool(_clear)


@router.post("/api/events/{ticket_id}/calls/{target_user_id}/signal")
@router.post("/api/incidents/{ticket_id}/calls/{target_user_id}/signal")
async def send_call_signal(
    ticket_id: str,
    target_user_id: str,
    surface: str | None = Query(default=None),
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _prep() -> dict[str, Any]:
        rt.ensure_store()
        return _resolve_call_actor(rt, authorization, surface)

    actor = await run_in_threadpool(_prep)
    return await dispatch_call_signal(
        rt, ticket_id=ticket_id, target_user_id=target_user_id, caller=actor, raw_body=body
    )


@router.get("/api/calls/sessions")
async def list_call_sessions_endpoint(
    status: str | None = Query(default=None),
    limit: int = Query(default=50, ge=1, le=200),
    surface: str | None = Query(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _load() -> dict[str, Any]:
        store = rt.ensure_store()
        actor = _resolve_call_actor(rt, authorization, surface)
        is_admin = str(actor.get("role") or "").lower() == "admin" or str(actor.get("id") or "").startswith("usr_adm")
        items = store.list_call_sessions(
            status=status,
            participant_id=None if is_admin else str(actor["id"]),
            limit=limit,
        )
        return {"items": items}

    return await run_in_threadpool(_load)


@router.get("/api/calls/sessions/{session_id}")
async def get_call_session_endpoint(
    session_id: str,
    surface: str | None = Query(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _load() -> dict[str, Any]:
        store = rt.ensure_store()
        actor = _resolve_call_actor(rt, authorization, surface)
        row = store.get_call_session(session_id)
        if row is None:
            raise HTTPException(status_code=404, detail="Call session not found.")
        is_admin = str(actor.get("role") or "").lower() == "admin" or str(actor.get("id") or "").startswith("usr_adm")
        if not is_admin and str(actor["id"]) not in (row.get("participant_ids") or []):
            raise HTTPException(status_code=403, detail="Not authorized to view this call session.")
        return {"session": row}

    return await run_in_threadpool(_load)


@router.post("/api/calls/sessions/merge")
async def merge_call_sessions_endpoint(
    surface: str | None = Query(default=None),
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    req = rt.validate(CallSessionMergeRequest, body)

    def _merge() -> tuple[dict[str, Any], list[dict[str, Any]]]:
        rt.ensure_store()
        actor = _resolve_call_actor(rt, authorization, surface)
        is_admin = str(actor.get("role") or "").lower() == "admin" or str(actor.get("id") or "").startswith("usr_adm")
        if not is_admin:
            raise HTTPException(status_code=403, detail="Only admin operators can merge Lego call sessions.")
        return merge_call_sessions_for_group(
            rt,
            actor=actor,
            group_id=req.group_id,
            session_ids=req.session_ids,
            media_type=req.media_type,
            major_block_session_ids=req.major_block_session_ids,
            participants_hint=req.participants,
        )

    result, peer_packets = await run_in_threadpool(_merge)
    await _fanout_peer_packets(rt, peer_packets)
    return result


@router.post("/api/calls/sessions/split")
async def split_call_session_endpoint(
    surface: str | None = Query(default=None),
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    req = rt.validate(CallSessionSplitRequest, body)

    def _split() -> tuple[dict[str, Any], list[dict[str, Any]]]:
        rt.ensure_store()
        actor = _resolve_call_actor(rt, authorization, surface)
        is_admin = str(actor.get("role") or "").lower() == "admin" or str(actor.get("id") or "").startswith("usr_adm")
        if not is_admin:
            raise HTTPException(status_code=403, detail="Only admin operators can split Lego call sessions.")
        return split_call_session_from_group(
            rt,
            actor=actor,
            merged_session_id=req.merged_session_id,
            detached_call_id=req.detached_call_id,
            detached_user_id=req.detached_user_id,
            media_type=req.media_type,
            remaining_call_ids=req.remaining_call_ids or None,
        )

    result, leave_packets = await run_in_threadpool(_split)
    await _fanout_peer_packets(rt, leave_packets)
    return result


@router.patch("/api/calls/sessions/{session_id}/media")
async def update_call_session_media_endpoint(
    session_id: str,
    surface: str | None = Query(default=None),
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    req = rt.validate(CallSessionMediaRequest, body)

    def _upd() -> dict[str, Any]:
        store = rt.ensure_store()
        actor = _resolve_call_actor(rt, authorization, surface)
        row = store.get_call_session(session_id)
        if row is None:
            raise HTTPException(status_code=404, detail="Call session not found.")
        is_admin = str(actor.get("role") or "").lower() == "admin" or str(actor.get("id") or "").startswith("usr_adm")
        if not is_admin and str(actor["id"]) not in (row.get("participant_ids") or []):
            raise HTTPException(status_code=403, detail="Not authorized to update this call session.")
        return update_call_session_media_mode(rt, session_id=session_id, media_type=req.media_type)

    return await run_in_threadpool(_upd)


@router.post("/api/calls/livekit/token")
async def mint_livekit_token_endpoint(
    surface: str | None = Query(default=None),
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    req = rt.validate(LiveKitTokenRequest, body)

    def _mint() -> dict[str, Any]:
        store = rt.ensure_store()
        actor = _resolve_call_actor(rt, authorization, surface)
        uid = str(actor["id"])
        is_admin = str(actor.get("role") or "").lower() == "admin" or uid.startswith("usr_adm")
        row = store.get_call_session(req.session_id)
        if row is not None and not is_admin and uid not in (row.get("participant_ids") or []):
            raise HTTPException(status_code=403, detail="Not a participant in this call session.")
        room = req.room_name or (row.get("room_name") if row else None) or f"commensys-{req.session_id}"
        display = "Commenmin" if is_admin else str(actor.get("display_name") or actor.get("username") or uid)
        return mint_livekit_participant_token(
            get_settings(),
            room_name=normalize_livekit_room_name(room),
            identity=uid,
            display_name=display,
            role="admin" if is_admin else "participant",
        )

    return await run_in_threadpool(_mint)


@router.get("/api/incidents/{ticket_id}/participants")
@router.get("/api/events/{ticket_id}/participants")
async def get_event_participants(
    ticket_id: str,
    surface: str | None = Query(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _load() -> dict[str, Any]:
        rt.ensure_store()
        viewer = _resolve_call_actor(rt, authorization, surface)
        ticket = rt.get_incident(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        return serialize_event_participants(rt, ticket, viewer=viewer)

    return await run_in_threadpool(_load)
