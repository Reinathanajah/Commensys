"""PostGIS ST_DWithin and SQLite/Haversine/Polygon spatial incident filter helpers."""

from __future__ import annotations

import json
from typing import Any

from backend.app.routing.geo import haversine_m
from .wilayah_codes import normalize_admin_name
from .wilayah_geometry import distance_to_multipolygon_m, fetch_region_boundary

LEVEL_DEFAULTS: dict[str, tuple[int, float]] = {
    "village": (15, 3000.0),
    "district": (13, 8000.0),
    "regency": (11, 25000.0),
    "province": (8, 180000.0),
}


def _match_region_label(ticket: dict[str, Any], region_name: str) -> bool:
    needle = normalize_admin_name(region_name)
    if not needle:
        return False
    haystack = normalize_admin_name(
        " ".join(str(ticket.get(k) or "") for k in ("location_name", "location", "province", "city"))
    )
    return needle in haystack


def _filter_by_polygon_boundary(
    store: Any,
    tickets: list[dict[str, Any]],
    *,
    rings: list[list[list[float]]],
    geojson_obj: dict[str, Any],
    tolerance_m: float,
) -> list[dict[str, Any]]:
    pg_poly = getattr(store, "find_incidents_within_polygon", None)
    pg_rows = (
        pg_poly(geojson_str=json.dumps(geojson_obj, separators=(",", ":")), outer_tolerance_m=float(tolerance_m))
        if callable(pg_poly)
        else None
    )
    if isinstance(pg_rows, list):
        pg_ids = {str(r["id"]) for r in pg_rows if r.get("id")}
        return [t for t in tickets if str(t.get("id") or "") in pg_ids]
    out: list[dict[str, Any]] = []
    for ticket in tickets:
        t_lat, t_lng = ticket.get("latitude"), ticket.get("longitude")
        if isinstance(t_lat, (int, float)) and isinstance(t_lng, (int, float)):
            if distance_to_multipolygon_m(float(t_lat), float(t_lng), rings, max_pad_m=float(tolerance_m)) <= float(
                tolerance_m
            ):
                out.append(ticket)
    return out


def filter_tickets_by_spatial_scope(
    store: Any,
    tickets: list[dict[str, Any]],
    *,
    center_lat: float | None = None,
    center_lng: float | None = None,
    radius_m: float | None = None,
    admin_level: str | None = None,
    region_name: str | None = None,
    strict_radius: bool = False,
) -> list[dict[str, Any]]:
    """Filter incident tickets using PostGIS ST_DWithin when backed by Postgres, else Haversine."""
    if center_lat is None or center_lng is None:
        return (
            [t for t in tickets if _match_region_label(t, str(region_name))] if (region_name or "").strip() else tickets
        )

    level = str(admin_level or "").strip().lower()
    eff_radius = (
        float(radius_m)
        if isinstance(radius_m, (int, float)) and radius_m > 0
        else float(LEVEL_DEFAULTS.get(level, ("", 25000.0))[1])
    )
    pg_finder = getattr(store, "find_incidents_within_radius", None)
    pg_rows = (
        pg_finder(latitude=float(center_lat), longitude=float(center_lng), radius_m=eff_radius)
        if callable(pg_finder)
        else None
    )

    out: list[dict[str, Any]] = []
    if isinstance(pg_rows, list):
        pg_ids = {str(r["id"]) for r in pg_rows if r.get("id")}
        for ticket in tickets:
            if str(ticket.get("id") or "") in pg_ids or (
                not strict_radius
                and level == "province"
                and region_name
                and _match_region_label(ticket, str(region_name))
            ):
                out.append(ticket)
        return out

    for ticket in tickets:
        t_lat, t_lng = ticket.get("latitude"), ticket.get("longitude")
        if isinstance(t_lat, (int, float)) and isinstance(t_lng, (int, float)):
            if haversine_m(float(center_lat), float(center_lng), float(t_lat), float(t_lng)) <= eff_radius:
                out.append(ticket)
                continue
        if not strict_radius and level == "province" and region_name and _match_region_label(ticket, str(region_name)):
            out.append(ticket)
    return out


async def apply_incident_spatial_filter(
    store: Any,
    tickets: list[dict[str, Any]],
    *,
    center_lat: float | None = None,
    center_lng: float | None = None,
    radius_m: float | None = None,
    admin_level: str | None = None,
    region_name: str | None = None,
    region_code: str | None = None,
) -> list[dict[str, Any]]:
    """Apply polygon outer-boundary tolerance when sub-city code is provided, else center/radius filter."""
    from fastapi.concurrency import run_in_threadpool

    code = str(region_code or "").strip()
    level = str(admin_level or "").strip().lower()
    rad_val: float | None = (
        float(radius_m)
        if isinstance(radius_m, (int, float)) and not isinstance(radius_m, bool) and radius_m > 0
        else None
    )
    if code and rad_val is not None and level in {"district", "village"}:
        boundary = await fetch_region_boundary(code, query_label=str(region_name or ""))
        if boundary.get("has_polygon") and boundary.get("rings") and boundary.get("geojson"):
            return await run_in_threadpool(
                _filter_by_polygon_boundary,
                store,
                tickets,
                rings=boundary["rings"],
                geojson_obj=boundary["geojson"],
                tolerance_m=rad_val,
            )
    if (isinstance(center_lat, (int, float)) and isinstance(center_lng, (int, float))) or (
        isinstance(region_name, str) and region_name.strip()
    ):
        return await run_in_threadpool(
            filter_tickets_by_spatial_scope,
            store,
            tickets,
            center_lat=center_lat,
            center_lng=center_lng,
            radius_m=rad_val,
            admin_level=admin_level,
            region_name=region_name,
            strict_radius=rad_val is not None,
        )
    return tickets
