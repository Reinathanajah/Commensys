"""Geocoding search and reverse-lookup endpoints aligned with Kalceria address composer."""

from __future__ import annotations

from typing import Annotated, Any

from fastapi import APIRouter, Body, Header, HTTPException, Query, Request
from fastapi.concurrency import run_in_threadpool

from backend.app import security
from backend.app.routing.geocoder import (
    auto_locate_device,
    fetch_districts,
    fetch_provinces,
    fetch_regencies,
    fetch_villages,
    resolve_wilayah_location,
    reverse_geocode_indonesia,
    search_indonesian_locations,
)

router = APIRouter(tags=["geo"])


@router.get("/api/geo/search")
@router.get("/api/location/search")
async def geo_search(
    q: str = Query(default="", max_length=200),
    limit: Annotated[int, Query(ge=1, le=12)] = 6,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    await run_in_threadpool(security.optional_actor, authorization)
    results = await search_indonesian_locations(q, limit=limit)
    return {"results": results}


@router.get("/api/geo/reverse")
@router.get("/api/location/reverse")
async def geo_reverse(
    lat: Annotated[float, Query(ge=-90.0, le=90.0, allow_inf_nan=False)],
    lng: Annotated[float, Query(ge=-180.0, le=180.0, allow_inf_nan=False)],
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    await run_in_threadpool(security.optional_actor, authorization)
    return await reverse_geocode_indonesia(lat, lng)


@router.get("/api/geo/wilayah/provinces")
async def wilayah_provinces(authorization: str | None = Header(default=None, alias="Authorization")) -> dict[str, Any]:
    await run_in_threadpool(security.optional_actor, authorization)
    return {"items": await fetch_provinces()}


@router.get("/api/geo/wilayah/regencies")
@router.get("/api/geo/wilayah/regencies/{province_id}")
async def wilayah_regencies(
    province_id: str = "",
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    await run_in_threadpool(security.optional_actor, authorization)
    try:
        return {"items": await fetch_regencies(province_id)}
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/api/geo/wilayah/districts/{regency_id}")
async def wilayah_districts(
    regency_id: str,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    await run_in_threadpool(security.optional_actor, authorization)
    try:
        return {"items": await fetch_districts(regency_id)}
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/api/geo/wilayah/villages/{district_id}")
async def wilayah_villages(
    district_id: str,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    await run_in_threadpool(security.optional_actor, authorization)
    try:
        return {"items": await fetch_villages(district_id)}
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/api/geo/wilayah/resolve")
async def wilayah_resolve(
    province_id: str = Query(default="", max_length=24),
    province_name: str = Query(default="", max_length=80),
    regency_id: str = Query(default="", max_length=24),
    regency_name: str = Query(default="", max_length=80),
    district_id: str = Query(default="", max_length=24),
    district_name: str = Query(default="", max_length=80),
    village_id: str = Query(default="", max_length=24),
    village_name: str = Query(default="", max_length=80),
    radius_m: float | None = Query(default=None, gt=0.0, le=2000000.0),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    await run_in_threadpool(security.optional_actor, authorization)
    try:
        return await resolve_wilayah_location(
            province_id=province_id,
            province_name=province_name,
            regency_id=regency_id,
            regency_name=regency_name,
            district_id=district_id,
            district_name=district_name,
            village_id=village_id,
            village_name=village_name,
            radius_m=radius_m,
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.post("/api/geo/auto-locate")
async def geo_auto_locate(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    actor = await run_in_threadpool(security.optional_actor, authorization)
    payload = body if isinstance(body, dict) else {}
    client_ip = (
        str(request.headers.get("cf-connecting-ip") or "").strip()
        or str(request.headers.get("x-forwarded-for") or "").split(",")[0].strip()
        or str(request.client.host if request.client else "")
    )
    raw_acc = payload.get("browser_accuracy_m")
    try:
        browser_accuracy_m = float(raw_acc) if raw_acc is not None and not isinstance(raw_acc, bool) else None
    except (TypeError, ValueError):
        browser_accuracy_m = None
    return await auto_locate_device(
        actor=dict(actor) if actor else None,
        browser_lat=payload.get("browser_lat"),
        browser_lng=payload.get("browser_lng"),
        browser_accuracy_m=browser_accuracy_m,
        client_ip=client_ip,
    )
