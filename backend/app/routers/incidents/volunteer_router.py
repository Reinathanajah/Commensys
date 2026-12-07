"""Volunteer task queue, offer dispatch, and responder decision endpoints."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Body, Header, Query, Response
from fastapi.concurrency import run_in_threadpool

from ... import security
from ...realtime import volunteer_queue
from ..runtime import get_router_runtime
from .decision_ops import execute_abandon_assignment, execute_responder_decision
from .offer_ops import execute_offer_assignment

router = APIRouter(tags=["volunteer"])


@router.get("/api/volunteer/tasks")
async def volunteer_tasks(
    response: Response,
    include_broadcast: bool = Query(default=True),
    recommended_only: bool = Query(default=False),
    from_lat: float | None = Query(default=None),
    from_lng: float | None = Query(default=None),
    radius_m: float | None = Query(default=None, ge=500.0, le=50000.0),
    strict_radius: bool | None = Query(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> list[dict[str, Any]]:
    rt = get_router_runtime()
    await run_in_threadpool(rt.ensure_store)
    if rt.sync_stale is not None:
        await rt.sync_stale()
    actor = await run_in_threadpool(security.require_authenticated_actor, authorization)
    if rt.promote_pending is not None:
        await rt.promote_pending()
    tasks, effective_radius, loc_status = await run_in_threadpool(
        lambda: volunteer_queue.resolve_volunteer_tasks(
            rt.list_incidents(),
            actor,
            include_broadcast=include_broadcast,
            recommended_only=recommended_only if isinstance(recommended_only, bool) else False,
            from_lat=from_lat,
            from_lng=from_lng,
            radius_m=radius_m,
            strict_radius=strict_radius,
        )
    )
    response.headers["X-Broadcast-Radius-M"] = str(int(round(effective_radius)))
    response.headers["X-Location-Status"] = loc_status
    response.headers["X-Recommended-Count"] = str(sum(1 for t in tasks if t.get("recommended")))
    return tasks


@router.post("/api/incidents/{ticket_id}/offer")
async def offer_assignment(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await execute_offer_assignment(get_router_runtime(), ticket_id, body, authorization)


@router.post("/api/incidents/{ticket_id}/accept")
async def accept_assignment(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await execute_responder_decision(get_router_runtime(), ticket_id, body, authorization, accepted=True)


@router.post("/api/incidents/{ticket_id}/claim")
async def claim_assignment(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await execute_responder_decision(get_router_runtime(), ticket_id, body, authorization, accepted=True)


@router.post("/api/incidents/{ticket_id}/reject")
async def reject_assignment(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await execute_responder_decision(get_router_runtime(), ticket_id, body, authorization, accepted=False)


@router.post("/api/incidents/{ticket_id}/abandon")
async def abandon_assignment(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await execute_abandon_assignment(get_router_runtime(), ticket_id, body, authorization)
