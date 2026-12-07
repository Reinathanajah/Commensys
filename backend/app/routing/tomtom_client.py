"""TomTom live traffic routing client & local OSRM fusion helpers."""

from __future__ import annotations

import asyncio
import os
import time
from typing import Any

import httpx

from .osrm_http import format_route_summary, sort_and_normalize_routes

_TOMTOM_BASE = "https://api.tomtom.com/routing/1/calculateRoute"
_TOMTOM_MODE_MAP = {"driving": "car", "motorcycle": "motorcycle", "foot": "pedestrian"}
_TT_CLIENT: httpx.AsyncClient | None = None
_TT_LOOP_ID: int | None = None
_TT_TIMEOUT_S: float | None = None
_TT_COOLDOWN_UNTIL: float = 0.0


async def _fetch_tt_get(
    url: str,
    params: dict[str, Any],
    timeout_s: float,
    transport: httpx.AsyncBaseTransport | None,
) -> httpx.Response | None:
    global _TT_CLIENT, _TT_LOOP_ID, _TT_TIMEOUT_S
    if transport is None and os.environ.get("PYTEST_CURRENT_TEST"):
        return None
    if transport is not None:
        async with httpx.AsyncClient(timeout=timeout_s, transport=transport) as client:
            return await client.get(url, params=params)
    loop_id = id(asyncio.get_running_loop())
    if _TT_CLIENT is None or _TT_CLIENT.is_closed or _TT_LOOP_ID != loop_id or _TT_TIMEOUT_S != timeout_s:
        _TT_CLIENT = httpx.AsyncClient(
            timeout=timeout_s,
            limits=httpx.Limits(max_connections=64, max_keepalive_connections=32),
        )
        _TT_LOOP_ID, _TT_TIMEOUT_S = loop_id, timeout_s
    return await _TT_CLIENT.get(url, params=params)


async def fetch_tomtom_route(
    o_lat: float,
    o_lng: float,
    d_lat: float,
    d_lng: float,
    *,
    profile: str,
    api_key: str,
    timeout_s: float = 1.8,
    transport: httpx.AsyncBaseTransport | None = None,
) -> dict[str, Any] | None:
    """Query TomTom live traffic ETA/route cleanly without ever logging credentials."""
    global _TT_COOLDOWN_UNTIL
    clean_key = (api_key or "").strip()
    if not clean_key or (transport is None and (profile == "foot" or time.monotonic() < _TT_COOLDOWN_UNTIL)):
        return None
    # Round coordinates to 4 decimals (~11 m) before third-party TomTom traffic egress (UU PDP minimization).
    url = f"{_TOMTOM_BASE}/{o_lat:.4f},{o_lng:.4f}:{d_lat:.4f},{d_lng:.4f}/json"
    params: dict[str, Any] = {
        "key": clean_key,
        "travelMode": _TOMTOM_MODE_MAP.get(profile, "car"),
        "traffic": "true",
        "routeType": "fastest",
        "computeTravelTimeFor": "all",
    }
    if profile == "motorcycle":
        params["avoid"] = "tollRoads"
    try:
        resp = await _fetch_tt_get(url, params, float(timeout_s), transport)
    except (httpx.TimeoutException, httpx.HTTPError):
        if transport is None:
            _TT_COOLDOWN_UNTIL = time.monotonic() + 60.0
        return None
    if resp is None or resp.status_code != 200:
        if transport is None and resp is not None and resp.status_code >= 400:
            _TT_COOLDOWN_UNTIL = time.monotonic() + 60.0
        return None
    try:
        routes = (resp.json() or {}).get("routes") or []
    except ValueError:
        return None
    if not routes or not isinstance(routes[0], dict):
        return None
    summary = routes[0].get("summary") or {}
    dist_m = round(float(summary.get("lengthInMeters") or 0.0), 2)
    eta_s = round(float(summary.get("travelTimeInSeconds") or 0.0), 2)
    free_s = round(float(summary.get("noTrafficTravelTimeInSeconds") or eta_s), 2)
    delay_s = round(max(0.0, float(summary.get("trafficDelayInSeconds") or (eta_s - free_s))), 2)
    if dist_m <= 0 and eta_s <= 0:
        return None
    pts = [
        [round(float(pt["latitude"]), 6), round(float(pt["longitude"]), 6)]
        for leg in (routes[0].get("legs") or [])
        for pt in (leg.get("points") or [])
        if isinstance(pt, dict) and "latitude" in pt and "longitude" in pt
    ]
    return {"distance_m": dist_m, "eta_s": eta_s, "no_traffic_eta_s": free_s, "traffic_delay_s": delay_s, "points": pts}


def apply_tomtom_traffic_fusion(
    parsed_entries: list[dict[str, Any]],
    tt_data: dict[str, Any],
    *,
    profile: str,
) -> list[dict[str, Any]]:
    """Calibrate local OSRM street paths with TomTom live traffic ratios & delays."""
    tt_eta = float(tt_data.get("eta_s") or 0.0)
    tt_free = float(tt_data.get("no_traffic_eta_s") or tt_eta)
    tt_dist = float(tt_data.get("distance_m") or 0.0)
    tt_delay = float(tt_data.get("traffic_delay_s") or 0.0)
    if tt_eta <= 0:
        return parsed_entries
    raw_ratio = max(1.0, min(3.0, tt_eta / max(1.0, tt_free)))
    # Motorcycles filter partially through congested traffic; walking follows pedestrian speed.
    eff_ratio = 1.0 if profile == "foot" else (1.0 + (raw_ratio - 1.0) * 0.55 if profile == "motorcycle" else raw_ratio)
    fused: list[dict[str, Any]] = []
    for idx, entry in enumerate(parsed_entries):
        updated = dict(entry)
        dist_m, base_eta = float(entry.get("distance_m") or 0.0), float(entry.get("eta_s") or 0.0)
        if profile != "foot" and idx == 0 and tt_dist > 0 and 0.6 <= (dist_m / tt_dist) <= 1.6:
            scaled_tt = (
                tt_eta * (dist_m / tt_dist) if profile == "driving" else (tt_free * eff_ratio) * (dist_m / tt_dist)
            )
            updated["eta_s"] = round(max(base_eta, scaled_tt), 2)
        elif profile != "foot":
            updated["eta_s"] = round(base_eta * eff_ratio, 2)
        updated["traffic_delay_s"] = (
            round(tt_delay * (0.55 if profile == "motorcycle" else 1.0), 2) if profile != "foot" else 0.0
        )
        fused.append(updated)
    return fused


def build_tomtom_only_result(
    tt_data: dict[str, Any],
    *,
    o_lat: float,
    o_lng: float,
    d_lat: float,
    d_lng: float,
    profile: str,
    radius_m: float,
) -> dict[str, Any]:
    """Build route payload from TomTom directly when local OSRM cannot serve a profile."""
    pts = tt_data.get("points") or [[round(o_lat, 6), round(o_lng, 6)], [round(d_lat, 6), round(d_lng, 6)]]
    ordered = sort_and_normalize_routes(
        [{"index": 0, "distance_m": tt_data["distance_m"], "eta_s": tt_data["eta_s"], "points": pts, "steps": []}],
        source="tomtom",
    )
    primary = ordered[0]
    summary = format_route_summary(primary["distance_m"], primary["eta_s"], source="tomtom").replace(
        "(Estimasi)", "(TomTom Live)"
    )
    primary["route_summary"] = summary
    return {
        "distance_m": primary["distance_m"],
        "eta_s": primary["eta_s"],
        "estimated_minutes": primary["estimated_minutes"],
        "route_summary": summary,
        "geometry": primary["geometry"],
        "arrived": float(primary["distance_m"]) <= radius_m,
        "source": "tomtom",
        "live_traffic_source": "tomtom",
        "traffic_delay_s": float(tt_data.get("traffic_delay_s") or 0.0),
        "no_traffic_eta_s": float(tt_data.get("no_traffic_eta_s") or primary["eta_s"]),
        "estimate_only": False,
        "profile": profile,
        "points": primary["points"],
        "steps": [],
        "routes": ordered,
        "alternatives": [],
    }
