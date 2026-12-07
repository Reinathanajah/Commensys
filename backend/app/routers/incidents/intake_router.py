"""Incident read, selective recommendation listing, pipeline progress, and SOS/incident creation endpoints."""

from __future__ import annotations

import json
from typing import Any
from collections.abc import Mapping

from fastapi import APIRouter, BackgroundTasks, Body, Header, HTTPException, Query, Response
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import JSONResponse

from ... import auth_service, security
from ...incident_workflow import build_pipeline_summary, public_view
from ...matching.queue_ranker import annotate_public_tickets
from ...presence import coordinates
from ...routing.geocoder import apply_incident_spatial_filter
from ..runtime import get_router_runtime
from ..ticket_presentation import (
    compute_incident_list_etag,
    etag_matches,
    filter_hidden_tickets,
    filter_tickets_updated_since,
    is_hidden_author_ticket,
    slice_paginated_incidents,
)
from ..user_relations_router import annotate_ticket_time_view, annotate_ticket_time_views, resolve_and_sync_request_tz
from .intake_ops import create_or_replay_ticket

router = APIRouter(tags=["incidents"])


def _actor_with_survey(actor: Mapping[str, Any] | None) -> Mapping[str, Any] | None:
    if actor and actor.get("id"):
        return auth_service.auth_service.get_user_with_survey(str(actor["id"])) or actor
    return None


async def _present_incident_list(
    tickets: list[dict[str, Any]],
    tz_off: int,
    actor: Mapping[str, Any] | None,
    sort_mode: str,
    rec_flag: bool,
    actor_survey: Mapping[str, Any] | None = None,
) -> list[dict[str, Any]]:
    def _build() -> list[dict[str, Any]]:
        resolved_survey = actor_survey if actor_survey is not None else _actor_with_survey(actor)
        return annotate_public_tickets(
            annotate_ticket_time_views(
                coordinates.present_many([public_view(t) for t in tickets], actor),
                tz_off,
                actor=actor,
                raw_tickets=tickets,
            ),
            tickets,
            resolved_survey,
            sort_mode=sort_mode,
            recommended_only=rec_flag,
        )

    return await run_in_threadpool(_build)


def _prep_list_sync(
    rt: Any, authorization: str | None, x_device_tz_offset: str | None, updated_since: str | None
) -> tuple[Mapping[str, Any] | None, int, list[dict[str, Any]]]:
    actor = security.optional_actor(authorization)
    tz_off, _ = resolve_and_sync_request_tz(actor, header_tz=x_device_tz_offset, persist=False)
    rows = filter_hidden_tickets(
        sorted(rt.list_incidents(), key=lambda t: t.get("created_at", ""), reverse=True), actor
    )
    return actor, tz_off, filter_tickets_updated_since(rows, updated_since if isinstance(updated_since, str) else None)


@router.get("/api/incidents")
async def list_incidents(
    response: Response,
    sort: str = Query(default="recent"),
    recommended_only: bool = Query(default=False),
    limit: int | None = Query(default=None, ge=1, le=500),
    offset: int = Query(default=0, ge=0, le=100000),
    updated_since: str | None = Query(default=None, max_length=64),
    center_lat: float | None = Query(default=None, ge=-90.0, le=90.0),
    center_lng: float | None = Query(default=None, ge=-180.0, le=180.0),
    radius_m: float | None = Query(default=None, gt=0.0, le=2000000.0),
    admin_level: str | None = Query(default=None, max_length=24),
    region_name: str | None = Query(default=None, max_length=120),
    region_code: str | None = Query(default=None, max_length=24),
    if_none_match: str | None = Header(default=None, alias="If-None-Match"),
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> Any:
    rt = get_router_runtime()
    if rt.sync_stale is not None:
        await rt.sync_stale()
    sort_mode, rec_flag = (
        (sort if isinstance(sort, str) else "recent"),
        (recommended_only if isinstance(recommended_only, bool) else False),
    )
    eff_limit, eff_offset = (limit if isinstance(limit, int) else None), (offset if isinstance(offset, int) else 0)
    eff_since = updated_since if isinstance(updated_since, str) else None
    spatial_scope = (center_lat, center_lng, radius_m, admin_level, region_name, region_code)
    has_spatial = any(v is not None for v in spatial_scope)

    def _prepare_and_etag() -> tuple[
        Any, Mapping[str, Any] | None, int, list[dict[str, Any]], Mapping[str, Any] | None, str
    ]:
        st = rt.ensure_store()
        act, tz, rows = _prep_list_sync(rt, authorization, x_device_tz_offset, eff_since)
        if has_spatial:
            return st, act, tz, rows, None, ""
        srv = _actor_with_survey(act)
        tag = compute_incident_list_etag(
            rows,
            actor=act,
            actor_survey=srv,
            tz_off=tz,
            sort_mode=sort_mode,
            rec_flag=rec_flag,
            limit=eff_limit,
            offset=eff_offset,
            updated_since=eff_since,
            spatial_scope=spatial_scope,
        )
        return st, act, tz, rows, srv, tag

    store, actor, tz_off, tickets, actor_survey, etag = await run_in_threadpool(_prepare_and_etag)
    if has_spatial:
        tickets = await apply_incident_spatial_filter(
            store,
            tickets,
            center_lat=center_lat,
            center_lng=center_lng,
            radius_m=radius_m,
            admin_level=admin_level,
            region_name=region_name,
            region_code=region_code,
        )

        def _spatial_etag() -> tuple[Mapping[str, Any] | None, str]:
            srv = _actor_with_survey(actor)
            return srv, compute_incident_list_etag(
                tickets,
                actor=actor,
                actor_survey=srv,
                tz_off=tz_off,
                sort_mode=sort_mode,
                rec_flag=rec_flag,
                limit=eff_limit,
                offset=eff_offset,
                updated_since=eff_since,
                spatial_scope=spatial_scope,
            )

        actor_survey, etag = await run_in_threadpool(_spatial_etag)
    if etag_matches(if_none_match, etag):
        return Response(status_code=304, headers={"ETag": etag, "Cache-Control": "private, no-cache"})
    if sort_mode != "recommended" and not rec_flag:
        sliced_tickets, total = slice_paginated_incidents(tickets, limit=eff_limit, offset=eff_offset)
        paged = await _present_incident_list(
            sliced_tickets, tz_off, actor, sort_mode, rec_flag, actor_survey=actor_survey
        )
    else:
        presented = await _present_incident_list(tickets, tz_off, actor, sort_mode, rec_flag, actor_survey=actor_survey)
        paged, total = slice_paginated_incidents(presented, limit=eff_limit, offset=eff_offset)
    body_bytes = await run_in_threadpool(
        lambda: json.dumps(paged, ensure_ascii=False, separators=(",", ":"), default=str).encode("utf-8")
    )
    return Response(
        content=body_bytes,
        media_type="application/json",
        headers={"ETag": etag, "Cache-Control": "private, no-cache", "X-Total-Count": str(total)},
    )


@router.get("/api/incidents/recommended")
async def list_recommended_incidents(
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> list[dict[str, Any]]:
    rt = get_router_runtime()
    await run_in_threadpool(rt.ensure_store)
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _prep() -> tuple[Mapping[str, Any], int, list[dict[str, Any]]]:
        actor = security.require_authenticated_actor(authorization)
        tz_off, _ = resolve_and_sync_request_tz(actor, header_tz=x_device_tz_offset, persist=False)
        return (
            actor,
            tz_off,
            filter_hidden_tickets(
                sorted(rt.list_incidents(), key=lambda t: t.get("created_at", ""), reverse=True), actor
            ),
        )

    actor, tz_off, tickets = await run_in_threadpool(_prep)
    return await _present_incident_list(tickets, tz_off, actor, "recommended", True)


@router.get("/api/incidents/{ticket_id}")
async def get_incident(
    ticket_id: str,
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    await run_in_threadpool(rt.ensure_store)
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _load() -> dict[str, Any]:
        actor = security.optional_actor(authorization)
        ticket = rt.get_incident(ticket_id)
        if ticket is None or is_hidden_author_ticket(actor, ticket):
            raise HTTPException(status_code=404, detail="Incident not found.")
        tz_off, _ = resolve_and_sync_request_tz(actor, header_tz=x_device_tz_offset, persist=False)
        view = annotate_ticket_time_view(
            coordinates.present(public_view(ticket), actor), tz_off, actor=actor, raw_ticket=ticket
        )
        return annotate_public_tickets([view], [ticket], _actor_with_survey(actor))[0]

    return await run_in_threadpool(_load)


@router.get("/api/incidents/{ticket_id}/pipeline")
async def get_incident_pipeline(
    ticket_id: str, authorization: str | None = Header(default=None, alias="Authorization")
) -> dict[str, Any]:
    rt = get_router_runtime()
    await run_in_threadpool(rt.ensure_store)
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _load() -> dict[str, Any]:
        actor, ticket = security.resolve_actor(authorization), rt.get_incident(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        summary = build_pipeline_summary(ticket)
        can_view = False
        if actor is not None:
            role, refs = (
                str(actor.get("role") or ""),
                {str(actor.get("id") or ""), str(actor.get("username") or "")} - {""},
            )
            pool = [*(ticket.get("offered_to_list") or ()), *(ticket.get("accepted_volunteer_ids") or ())]
            can_view = (
                role in {"admin", "responder"}
                or (bool(ticket.get("reporter_ref")) and str(ticket.get("reporter_ref")) in refs)
                or str(ticket.get("offered_to") or "") in refs
                or bool(refs & {str(v) for v in pool})
            )
        if not can_view:
            (
                summary["offered_to"],
                summary["accepted_by"],
                summary["offered_volunteers"],
                summary["accepted_volunteers"],
            ) = None, None, [], []
        return summary

    return await run_in_threadpool(_load)


@router.post("/api/events", status_code=201)
async def create_unified_event(
    background_tasks: BackgroundTasks,
    body: dict[str, Any] | None = Body(default=None),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> JSONResponse:
    return await create_or_replay_ticket(
        get_router_runtime(),
        is_sos=False,
        background_tasks=background_tasks,
        body=body,
        idempotency_key=idempotency_key,
        authorization=authorization,
        header_tz_offset=x_device_tz_offset,
    )


@router.post("/api/incidents", status_code=201)
async def create_incident(
    background_tasks: BackgroundTasks,
    body: dict[str, Any] | None = Body(default=None),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> JSONResponse:
    return await create_or_replay_ticket(
        get_router_runtime(),
        is_sos=False,
        background_tasks=background_tasks,
        body=body,
        idempotency_key=idempotency_key,
        authorization=authorization,
        header_tz_offset=x_device_tz_offset,
    )


@router.post("/api/sos", status_code=201)
async def send_sos(
    background_tasks: BackgroundTasks,
    body: dict[str, Any] | None = Body(default=None),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> JSONResponse:
    return await create_or_replay_ticket(
        get_router_runtime(),
        is_sos=True,
        background_tasks=background_tasks,
        body=body,
        idempotency_key=idempotency_key,
        authorization=authorization,
        header_tz_offset=x_device_tz_offset,
    )
