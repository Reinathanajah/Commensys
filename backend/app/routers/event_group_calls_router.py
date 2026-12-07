"""FastAPI routes for Main App event-scoped multi-party group calls (Add, Join, Leave)."""

from __future__ import annotations

import logging
from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException
from fastapi.concurrency import run_in_threadpool

from backend.app import security
from backend.app.cache.transport import RedisTransportError
from backend.app.calls import (
    add_event_group_participant,
    join_event_group_call,
    leave_event_group_call,
)
from backend.app.persistence.storage import StateStorageError
from backend.app.schema_models import EventGroupCallAddRequest, EventGroupCallMemberRequest

from .runtime import get_router_runtime

router = APIRouter()
_LOGGER = logging.getLogger("commencys.routers.event_group_calls")


async def _fanout_packets(rt: Any, packets: list[dict[str, Any]]) -> None:
    broadcaster = getattr(rt, "broadcaster", None)
    if broadcaster is None:
        return
    for pkt in packets:
        try:
            await broadcaster.send({"type": "call.signal", "target_user_id": pkt["to_user_id"], "packet": pkt})
        except (RedisTransportError, StateStorageError, RuntimeError, OSError, TimeoutError, ValueError) as exc:
            _LOGGER.warning("Event group call WS fanout warning (%s): %s", pkt.get("signal_type"), type(exc).__name__)


@router.post("/api/events/{ticket_id}/calls/group/add")
@router.post("/api/incidents/{ticket_id}/calls/group/add")
async def add_event_group_call_member(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    req = rt.validate(EventGroupCallAddRequest, body)

    def _op() -> tuple[dict[str, Any], list[dict[str, Any]]]:
        rt.ensure_store()
        actor = dict(security.require_authenticated_actor(authorization))
        ticket = rt.get_incident(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Event not found.")
        return add_event_group_participant(
            rt,
            ticket=ticket,
            actor=actor,
            call_id=req.call_id,
            target_user_id=req.target_user_id,
            media_type_hint=req.media_type,
        )

    res, packets = await run_in_threadpool(_op)
    await _fanout_packets(rt, packets)
    return res


@router.post("/api/events/{ticket_id}/calls/group/join")
@router.post("/api/incidents/{ticket_id}/calls/group/join")
async def join_event_group_call_endpoint(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    req = rt.validate(EventGroupCallMemberRequest, body)

    def _op() -> tuple[dict[str, Any], list[dict[str, Any]]]:
        rt.ensure_store()
        actor = dict(security.require_authenticated_actor(authorization))
        ticket = rt.get_incident(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Event not found.")
        return join_event_group_call(rt, ticket=ticket, actor=actor, group_session_id=req.group_session_id)

    res, packets = await run_in_threadpool(_op)
    await _fanout_packets(rt, packets)
    return res


@router.post("/api/events/{ticket_id}/calls/group/leave")
@router.post("/api/incidents/{ticket_id}/calls/group/leave")
async def leave_event_group_call_endpoint(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    req = rt.validate(EventGroupCallMemberRequest, body)

    def _op() -> tuple[dict[str, Any], list[dict[str, Any]]]:
        rt.ensure_store()
        actor = dict(security.require_authenticated_actor(authorization))
        ticket = rt.get_incident(ticket_id)
        return leave_event_group_call(
            rt,
            ticket=ticket,
            ticket_id=ticket_id,
            actor=actor,
            group_session_id=req.group_session_id,
            reason=str(req.reason or "left"),
        )

    res, packets = await run_in_threadpool(_op)
    await _fanout_packets(rt, packets)
    return res
