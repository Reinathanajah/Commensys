"""Pooled HTTP transport, OSRM parser, and route payload normalization helpers."""

from __future__ import annotations

import asyncio
from typing import Any
from collections.abc import Mapping

import httpx

from ..config import get_settings
from .geo import decode_polyline, geojson_to_latlng, haversine_m

ASSUMED_SPEED_KMH = 30
ASSUMED_SPEED_MPS = 30_000 / 3600
PROFILE_SPEED_KMH: dict[str, int] = {"foot": 5, "driving": 30, "motorcycle": 38}


def normalize_routing_profile(raw_profile: str | None) -> tuple[str, str, int]:
    clean = (raw_profile or "driving").strip().lower() or "driving"
    if clean in {"foot", "walk", "walking", "pedestrian"}:
        return "foot", "foot", PROFILE_SPEED_KMH["foot"]
    if clean in {"motorcycle", "motor", "motorbike", "two_wheeler", "scooter"}:
        return "motorcycle", "driving", PROFILE_SPEED_KMH["motorcycle"]
    if clean in {"driving", "car", "auto", "mobil"}:
        return "driving", "driving", PROFILE_SPEED_KMH["driving"]
    return clean, clean, ASSUMED_SPEED_KMH


_ORIGINAL_ASYNC_CLIENT = httpx.AsyncClient
_POOLED_CLIENT: httpx.AsyncClient | None = None
_POOLED_LOOP_ID: int | None = None
_POOLED_TIMEOUT_S: float | None = None


def parse_osrm_steps(route: Mapping[str, Any]) -> list[dict[str, Any]]:
    steps_out: list[dict[str, Any]] = []
    for leg in route.get("legs") or []:
        for step in leg.get("steps") or []:
            maneuver = step.get("maneuver") or {}
            loc = maneuver.get("location") or []
            latlng = [round(float(loc[1]), 6), round(float(loc[0]), 6)] if len(loc) >= 2 else None
            steps_out.append(
                {
                    "name": str(step.get("name") or ""),
                    "distance_m": round(float(step.get("distance") or 0.0), 2),
                    "eta_s": round(float(step.get("duration") or 0.0), 2),
                    "maneuver_type": str(maneuver.get("type") or "continue"),
                    "modifier": str(maneuver.get("modifier") or ""),
                    "location": latlng,
                }
            )
    return steps_out


def parse_osrm_route_points(route: Mapping[str, Any]) -> list[list[float]]:
    geom = route.get("geometry")
    if isinstance(geom, Mapping) and isinstance(geom.get("coordinates"), list):
        return geojson_to_latlng(geom["coordinates"])
    if isinstance(geom, str):
        return decode_polyline(geom, precision=5)
    return []


def _to_geojson_linestring(points: list[list[float]]) -> dict[str, Any]:
    return {
        "type": "LineString",
        "coordinates": [[round(float(p[1]), 6), round(float(p[0]), 6)] for p in points if len(p) >= 2],
    }


def format_route_summary(distance_m: float, eta_s: float, *, source: str) -> str:
    km_label = f"{round(distance_m / 1000.0, 2)} km" if distance_m >= 1000 else f"{round(distance_m)} m"
    minutes = 0 if distance_m <= 0 else max(1, round(eta_s / 60.0))
    label = "OSRM" if source == "osrm" else "Estimasi"
    return f"{km_label} - {minutes} min ({label})"


def enrich_route_entry(entry: dict[str, Any], *, source: str, index: int | None = None) -> dict[str, Any]:
    dist = round(float(entry.get("distance_m") or 0.0), 2)
    eta = round(float(entry.get("eta_s") or 0.0), 2)
    points = entry.get("points") or []
    return {
        "index": entry.get("index", 0) if index is None else index,
        "distance_m": dist,
        "eta_s": eta,
        "estimated_minutes": round(eta / 60.0, 2),
        "route_summary": format_route_summary(dist, eta, source=source),
        "geometry": _to_geojson_linestring(points),
        "points": points,
        "steps": entry.get("steps") or [],
    }


def sort_and_normalize_routes(raw_entries: list[dict[str, Any]], *, source: str) -> list[dict[str, Any]]:
    ordered = sorted(raw_entries, key=lambda r: (float(r.get("eta_s") or 0.0), float(r.get("distance_m") or 0.0)))
    return [enrich_route_entry(entry, source=source, index=idx) for idx, entry in enumerate(ordered)]


def build_straight_line_result(
    o_lat: float,
    o_lng: float,
    d_lat: float,
    d_lng: float,
    *,
    source: str,
    profile: str,
    fallback_reason: str | None = None,
    arrival_radius_m: float | None = None,
) -> dict[str, Any]:
    """Compute honest straight-line distance/ETA when OSRM is unconfigured or unavailable."""
    chosen_profile, _, speed_kmh = normalize_routing_profile(profile)
    speed_mps = (speed_kmh * 1000.0) / 3600.0
    dist = round(haversine_m(o_lat, o_lng, d_lat, d_lng), 2)
    eta = round(dist / speed_mps, 2)
    points = [[round(o_lat, 6), round(o_lng, 6)], [round(d_lat, 6), round(d_lng, 6)]]
    primary = enrich_route_entry(
        {"index": 0, "distance_m": dist, "eta_s": eta, "points": points, "steps": []}, source=source, index=0
    )
    radius_m = float(arrival_radius_m if arrival_radius_m is not None else get_settings().arrival_radius_m)
    resolved_reason = fallback_reason or ("routing_provider_unconfigured" if source == "straight_line_stub" else None)
    result: dict[str, Any] = {
        "distance_m": dist,
        "eta_s": eta,
        "estimated_minutes": primary["estimated_minutes"],
        "route_summary": primary["route_summary"],
        "geometry": primary["geometry"],
        "arrived": dist <= radius_m,
        "source": source,
        "estimate_only": True,
        "assumed_speed_kmh": speed_kmh,
        "profile": chosen_profile,
        "points": points,
        "steps": [],
        "routes": [primary],
        "alternatives": [],
    }
    if resolved_reason is not None:
        result["fallback_reason"] = resolved_reason
    return result


async def fetch_osrm_response(
    endpoint: str,
    params: dict[str, Any],
    *,
    timeout_s: float,
    httpx_cls: type[httpx.AsyncClient],
    transport: httpx.AsyncBaseTransport | None = None,
) -> httpx.Response:
    """Reuse a loop-bound pooled AsyncClient unless custom transport or monkeypatch is supplied."""
    global _POOLED_CLIENT, _POOLED_LOOP_ID, _POOLED_TIMEOUT_S
    if transport is not None or httpx_cls is not _ORIGINAL_ASYNC_CLIENT:
        kwargs: dict[str, Any] = {"timeout": timeout_s}
        if transport is not None:
            kwargs["transport"] = transport
        async with httpx_cls(**kwargs) as client:
            return await client.get(endpoint, params=params)

    loop_id = id(asyncio.get_running_loop())
    if (
        _POOLED_CLIENT is None
        or _POOLED_CLIENT.is_closed
        or _POOLED_LOOP_ID != loop_id
        or _POOLED_TIMEOUT_S != timeout_s
    ):
        _POOLED_CLIENT = httpx.AsyncClient(
            timeout=timeout_s,
            limits=httpx.Limits(max_connections=256, max_keepalive_connections=64),
        )
        _POOLED_LOOP_ID = loop_id
        _POOLED_TIMEOUT_S = timeout_s
    return await _POOLED_CLIENT.get(endpoint, params=params)
