"""Routing preview and bidirectional responder telemetry endpoints (Bagian 04)."""

from __future__ import annotations

from typing import Annotated, Any
from collections.abc import Mapping

from fastapi import APIRouter, Header, HTTPException, Query, Response

from backend.app import routing_service, security, security_guards
from backend.app.presence import coordinates
from ...routing.responder_telemetry import build_responder_location_payload, compute_telemetry_etag
from ..runtime import get_router_runtime, run_sync

router = APIRouter(tags=["routing"])


def _presented_coords(presented: Mapping[str, Any]) -> dict[str, Any]:
    return {
        "latitude": presented.get("latitude", presented.get("approx_latitude")),
        "longitude": presented.get("longitude", presented.get("approx_longitude")),
    }


@router.get("/api/routes")
async def get_routes(
    from_lat: Annotated[float, Query(ge=-90.0, le=90.0, allow_inf_nan=False)],
    from_lng: Annotated[float, Query(ge=-180.0, le=180.0, allow_inf_nan=False)],
    to_lat: Annotated[float | None, Query(ge=-90.0, le=90.0, allow_inf_nan=False)] = None,
    to_lng: Annotated[float | None, Query(ge=-180.0, le=180.0, allow_inf_nan=False)] = None,
    incident_id: str | None = None,
    profile: str | None = None,
    alternatives: bool = True,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _prep() -> dict[str, Any]:
        rt.ensure_store()
        actor = security.optional_actor(authorization)
        if incident_id:
            ticket = rt.get_incident(incident_id)
            if ticket is None:
                raise HTTPException(status_code=404, detail="Incident not found.")
            return _presented_coords(coordinates.present(ticket, actor))
        if to_lat is not None and to_lng is not None:
            return {"latitude": to_lat, "longitude": to_lng}
        raise HTTPException(status_code=400, detail="Either incident_id or to_lat/to_lng is required.")

    dest = await run_sync(_prep)

    try:
        result = await routing_service.estimate_route(
            {"latitude": from_lat, "longitude": from_lng},
            dest,
            assignment_accepted=True,
            profile=profile,
            alternatives=alternatives,
        )
    except routing_service.RouteUnavailable as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    if incident_id:
        result["incident_id"] = incident_id
    return result


def _ensure_preview_authorized(ticket: Mapping[str, Any], actor: Mapping[str, Any]) -> None:
    if actor.get("role") == security.ADMIN_ROLE:
        return
    actor_id = str(actor.get("id") or "")
    rejected_by = {str(v) for v in (ticket.get("rejected_by") or ()) if v}
    if actor_id and actor_id in rejected_by:
        raise HTTPException(status_code=403, detail="Rejected volunteer cannot preview this incident route.")
    status = str(ticket.get("status") or "").lower()
    offered_to = str(ticket.get("offered_to") or "")
    if status == "offered" and offered_to and actor_id != offered_to:
        raise HTTPException(status_code=403, detail="Incident is offered to another volunteer.")
    accepted_ids = {str(v) for v in (ticket.get("accepted_volunteer_ids") or ()) if v}
    if ticket.get("accepted_by"):
        accepted_ids.add(str(ticket["accepted_by"]))
    if status == "accepted" and actor_id not in accepted_ids:
        raise HTTPException(status_code=403, detail="Incident is accepted by another responder.")


@router.get("/api/volunteer/tasks/{ticket_id}/route-preview")
async def volunteer_route_preview(
    ticket_id: str,
    from_lat: Annotated[float, Query(ge=-90.0, le=90.0, allow_inf_nan=False)],
    from_lng: Annotated[float, Query(ge=-180.0, le=180.0, allow_inf_nan=False)],
    profile: str | None = None,
    alternatives: bool = True,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _prep() -> dict[str, Any]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        if actor.get("role") not in {security.VOLUNTEER_ROLE, security.ADMIN_ROLE}:
            raise HTTPException(status_code=403, detail="Route preview requires volunteer or admin role.")
        ticket = rt.get_incident(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        _ensure_preview_authorized(ticket, actor)
        return coordinates.present(ticket, actor)

    presented = await run_sync(_prep)
    try:
        result = await routing_service.estimate_route(
            {"latitude": from_lat, "longitude": from_lng},
            _presented_coords(presented),
            assignment_accepted=True,
            profile=profile,
            alternatives=alternatives,
        )
    except routing_service.RouteUnavailable as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    result["incident_id"] = ticket_id
    result["coordinate_precision"] = presented.get("location_precision")
    return result


@router.get("/api/incidents/{ticket_id}/responder-location")
async def get_responder_location(
    ticket_id: str,
    response: Response,
    if_none_match: str | None = Header(default=None, alias="If-None-Match"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> Any:
    rt = get_router_runtime()

    def _prep() -> tuple[Any, Any]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        rl = security_guards.rate_limiter.check(
            bucket="telemetry_poll", identity=f"{actor['id']}:{ticket_id}", max_requests=60, window_seconds=10
        )
        if not rl.allowed:
            raise HTTPException(
                status_code=429,
                detail="Polling telemetri terlalu sering.",
                headers={"Retry-After": str(rl.retry_after)},
            )
        ticket = rt.get_incident(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        return actor, ticket

    actor, ticket = await run_sync(_prep)
    try:
        payload = await build_responder_location_payload(ticket_id, ticket, actor)
    except routing_service.RouteUnavailable as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    etag = compute_telemetry_etag(payload)
    if if_none_match and if_none_match.strip() == etag:
        return Response(status_code=304, headers={"ETag": etag, "Cache-Control": "private, no-cache"})
    response.headers["ETag"] = etag
    response.headers["Cache-Control"] = "private, no-cache"
    return payload
