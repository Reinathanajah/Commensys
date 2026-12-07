"""Incident resolution, cancellation, human review queue, cluster split, and ETA endpoints."""

from __future__ import annotations

from typing import Annotated, Any
from collections.abc import Mapping

from fastapi import APIRouter, BackgroundTasks, Body, Header, HTTPException, Query
from fastapi.concurrency import run_in_threadpool
from pydantic import AliasChoices

from ... import presence_service, routing_service, security
from ...config import get_settings
from ...incident_workflow import STATUS_ACCEPTED, STATUS_CANCELLED, STATUS_RESOLVED, public_view
from ...presence import coordinates
from ..runtime import get_router_runtime
from .admin_ops import execute_admin_purge_event, execute_admin_status_adjustment
from .lifecycle_ops import execute_cluster_split
from .resolution_ops import execute_correction, execute_terminal_transition

router = APIRouter(tags=["resolution"])


async def compute_eta_response(
    rt: Any,
    *,
    incident_id: str,
    from_lat: float,
    from_lng: float,
    authorization: str | None,
    profile: str | None = None,
) -> dict[str, Any]:
    def _prep_and_track() -> tuple[Mapping[str, Any], Mapping[str, Any], bool]:
        rt.ensure_store()
        actor = security.optional_actor(authorization)
        if get_settings().strict_admin_auth and not actor.get("verified") and actor.get("role") == "anonymous":
            raise HTTPException(status_code=401, detail="Authentication required to query active incident ETA.")
        ticket = rt.get_incident(incident_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        if ticket.get("status") != STATUS_ACCEPTED:
            raise HTTPException(
                status_code=409, detail="An estimate is available only after an assignment is accepted."
            )
        accepted_ids = {str(v) for v in (ticket.get("accepted_volunteer_ids") or ()) if v}
        if ticket.get("accepted_by"):
            accepted_ids.add(str(ticket["accepted_by"]))
        actor_id, bcast = str(actor.get("id") or ""), False
        if actor.get("verified") is True and actor_id in accepted_ids:
            presence_service.presence_service.update_location(
                actor, latitude=from_lat, longitude=from_lng, location_source="gps", incident_id=incident_id
            )
            bcast = presence_service.presence_service.should_broadcast(actor_id)
        return actor, ticket, bcast

    actor, ticket, should_bcast = await run_in_threadpool(_prep_and_track)
    if should_bcast:
        await rt.broadcaster.send(
            {
                "type": "presence.updated",
                "user_id": str(actor.get("id") or ""),
                "role": str(actor.get("role") or "volunteer"),
                "client_surface": "flutter_app",
                "incident_id": incident_id,
            }
        )

    try:
        route = await routing_service.estimate_route(
            {"latitude": from_lat, "longitude": from_lng},
            {"latitude": ticket["latitude"], "longitude": ticket["longitude"]},
            assignment_accepted=True,
            profile=profile,
            alternatives=True,
        )
    except routing_service.RouteUnavailable as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc

    return {
        **route,
        "incident_id": incident_id,
        "arrived": float(route["distance_m"]) <= get_settings().arrival_radius_m,
    }


@router.post("/api/incidents/{ticket_id}/resolve")
async def resolve_incident(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await execute_terminal_transition(
        get_router_runtime(), ticket_id, body, authorization, target_status=STATUS_RESOLVED
    )


@router.post("/api/incidents/{ticket_id}/cancel")
async def cancel_incident(
    ticket_id: str,
    background_tasks: BackgroundTasks,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await execute_terminal_transition(
        get_router_runtime(),
        ticket_id,
        body,
        authorization,
        target_status=STATUS_CANCELLED,
        background_tasks=background_tasks,
    )


@router.get("/api/review-queue")
def review_queue(
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> list[dict[str, Any]]:
    rt = get_router_runtime()
    rt.ensure_store()
    actor = rt.admin_actor(authorization)
    waiting = [
        ticket
        for ticket in rt.list_incidents()
        if ticket.get("needs_review") or ticket.get("triage_status") == "pending"
    ]
    waiting.sort(key=lambda ticket: ticket.get("created_at", ""))
    return coordinates.present_many([public_view(ticket) for ticket in waiting], actor)


@router.post("/api/incidents/{ticket_id}/correct")
async def correct(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await execute_correction(get_router_runtime(), ticket_id, body, authorization)


@router.post("/api/incidents/{ticket_id}/split")
async def split_cluster(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await execute_cluster_split(get_router_runtime(), ticket_id, body, authorization)


@router.post("/api/incidents/{ticket_id}/status")
async def adjust_incident_status(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await execute_admin_status_adjustment(get_router_runtime(), ticket_id, body, authorization)


@router.post("/api/incidents/{ticket_id}/purge")
async def purge_incident_post(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await execute_admin_purge_event(get_router_runtime(), ticket_id, body, authorization)


@router.delete("/api/incidents/{ticket_id}")
async def purge_incident_delete(
    ticket_id: str,
    reason: str | None = Query(default=None),
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    merged_body = dict(body) if isinstance(body, dict) else {}
    if reason and not merged_body.get("reason"):
        merged_body["reason"] = reason
    return await execute_admin_purge_event(get_router_runtime(), ticket_id, merged_body or None, authorization)


@router.get("/api/eta")
async def eta(
    incident_id: str,
    from_lat: Annotated[
        float,
        Query(ge=-90, le=90, allow_inf_nan=False, validation_alias=AliasChoices("from_lat", "from_latitude")),
    ],
    from_lng: Annotated[
        float,
        Query(ge=-180, le=180, allow_inf_nan=False, validation_alias=AliasChoices("from_lng", "from_longitude")),
    ],
    profile: str | None = None,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await compute_eta_response(
        get_router_runtime(),
        incident_id=incident_id,
        from_lat=from_lat,
        from_lng=from_lng,
        authorization=authorization,
        profile=profile,
    )
