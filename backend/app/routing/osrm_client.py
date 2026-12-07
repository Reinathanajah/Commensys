"""Modular OSRM routing client fused with TomTom live traffic & quantized TTL cache."""

from __future__ import annotations

import asyncio
import os
from typing import Any
from collections.abc import Mapping
from urllib.parse import urljoin

import httpx

from ..config import get_settings
from .multimodal_engine import build_dynamic_multimodal_corridor, query_public_multimodal_osrm
from .osrm_http import (
    ASSUMED_SPEED_KMH,
    ASSUMED_SPEED_MPS,
    build_straight_line_result,
    fetch_osrm_response,
    normalize_routing_profile,
    parse_osrm_route_points,
    parse_osrm_steps,
    sort_and_normalize_routes,
)
from .geo import validate_coord_pair
from .route_cache import get_or_compute_route, make_route_cache_key
from .tomtom_client import apply_tomtom_traffic_fusion, build_tomtom_only_result, fetch_tomtom_route

__all__ = [
    "ASSUMED_SPEED_KMH",
    "ASSUMED_SPEED_MPS",
    "RouteUnavailable",
    "build_dynamic_multimodal_corridor",
    "build_straight_line_result",
    "query_osrm_routes",
    "query_public_multimodal_osrm",
]


class RouteUnavailable(ValueError):
    """Request rejected before querying OSRM (e.g., unaccepted assignment or invalid coords)."""


def _scale_eta(raw_dur: float, dist_m: float, profile: str, speed_kmh: int, dedicated: bool) -> float:
    if profile == "foot" and not dedicated:
        return round(dist_m / (float(speed_kmh) / 3.6), 2)
    if profile == "motorcycle" and not dedicated:
        return round(max(raw_dur * 0.85, dist_m / (50.0 / 3.6)), 2)
    return round(raw_dur, 2)


async def _fetch_osrm_pair(
    endpoint: str,
    params: dict[str, Any],
    timeout_s: float,
    transport: httpx.AsyncBaseTransport | None,
) -> tuple[httpx.Response | None, str | None]:
    try:
        return await fetch_osrm_response(
            endpoint, params, timeout_s=timeout_s, httpx_cls=httpx.AsyncClient, transport=transport
        ), None
    except httpx.TimeoutException:
        return None, "osrm_timeout"
    except httpx.HTTPError:
        return None, "osrm_network_error"


def _build_fused_osrm_result(
    payload: Mapping[str, Any],
    tt_data: dict[str, Any] | None,
    *,
    o_lat: float,
    o_lng: float,
    d_lat: float,
    d_lng: float,
    chosen_profile: str,
    speed_kmh: int,
    dedicated: bool,
    radius_m: float,
) -> dict[str, Any]:
    parsed_entries = []
    for idx, route in enumerate(payload.get("routes") or []):
        dist_m = round(float(route.get("distance") or 0.0), 2)
        eta_s = _scale_eta(float(route.get("duration") or 0.0), dist_m, chosen_profile, speed_kmh, dedicated)
        pts = parse_osrm_route_points(route) or [[round(o_lat, 6), round(o_lng, 6)], [round(d_lat, 6), round(d_lng, 6)]]
        parsed_entries.append(
            {"index": idx, "distance_m": dist_m, "eta_s": eta_s, "points": pts, "steps": parse_osrm_steps(route)}
        )
    if tt_data:
        parsed_entries = apply_tomtom_traffic_fusion(parsed_entries, tt_data, profile=chosen_profile)
    ordered = sort_and_normalize_routes(parsed_entries, source="osrm")
    primary, waypoints = ordered[0], payload.get("waypoints") or []
    snap_o = (
        round(float(waypoints[0].get("distance") or 0.0), 2)
        if len(waypoints) >= 1 and isinstance(waypoints[0], dict)
        else 0.0
    )
    snap_d = (
        round(float(waypoints[1].get("distance") or 0.0), 2)
        if len(waypoints) >= 2 and isinstance(waypoints[1], dict)
        else 0.0
    )
    res: dict[str, Any] = {
        "distance_m": primary["distance_m"],
        "eta_s": primary["eta_s"],
        "estimated_minutes": primary["estimated_minutes"],
        "route_summary": primary["route_summary"],
        "geometry": primary["geometry"],
        "arrived": float(primary["distance_m"]) <= radius_m,
        "source": "osrm",
        "estimate_only": False,
        "profile": chosen_profile,
        "snap_origin_m": snap_o,
        "snap_dest_m": snap_d,
        "points": primary["points"],
        "steps": primary["steps"],
        "routes": ordered,
        "alternatives": ordered[1:4],
    }
    if tt_data:
        res["live_traffic_source"] = "osrm+tomtom"
        res["traffic_delay_s"] = round(float(tt_data.get("traffic_delay_s") or 0.0), 2)
        res["no_traffic_eta_s"] = round(float(tt_data.get("no_traffic_eta_s") or primary["eta_s"]), 2)
    return res


async def query_osrm_routes(
    origin: Mapping[str, Any],
    destination: Mapping[str, Any],
    *,
    assignment_accepted: bool,
    profile: str | None = None,
    alternatives: bool = True,
    osrm_base_url: str | None = None,
    timeout_s: float | None = None,
    transport: httpx.AsyncBaseTransport | None = None,
    tomtom_transport: httpx.AsyncBaseTransport | None = None,
    allow_public_stack: bool = False,
) -> dict[str, Any]:
    """Fetch road route(s) via local OSRM + TomTom traffic fusion with quantized route caching."""
    if not assignment_accepted:
        raise RouteUnavailable("An estimate is available only after an assignment is accepted.")
    o_lat, o_lng = validate_coord_pair(origin.get("latitude"), origin.get("longitude"), "origin", RouteUnavailable)
    d_lat, d_lng = validate_coord_pair(
        destination.get("latitude"), destination.get("longitude"), "destination", RouteUnavailable
    )
    from .osrm_endpoints import resolve_profile_osrm_target

    settings = get_settings()
    chosen_profile, osrm_profile, speed_kmh = normalize_routing_profile(profile or settings.osrm_profile or "driving")
    target = await resolve_profile_osrm_target(
        chosen_profile=chosen_profile,
        default_osrm_profile=osrm_profile,
        explicit_base_url=osrm_base_url,
        settings=settings,
    )
    base_url, osrm_profile = target.base_url, target.query_profile
    radius_m, effective_timeout = (
        float(settings.arrival_radius_m),
        float(settings.osrm_timeout_s if timeout_s is None else timeout_s),
    )
    tomtom_key = settings.tomtom_api_key.get_secret_value().strip()
    cache_key = make_route_cache_key(
        o_lat,
        o_lng,
        d_lat,
        d_lng,
        chosen_profile,
        1 if alternatives else 0,
        f"{base_url}|{'tt' if tomtom_key else 'osrm'}",
    )
    use_cache = (transport is None and tomtom_transport is None) and (
        not os.environ.get("PYTEST_CURRENT_TEST") or os.environ.get("COMMENSYS_TEST_ROUTE_CACHE") == "1"
    )

    def _fallback(reason: str, tt_data: dict[str, Any] | None = None) -> dict[str, Any]:
        if tt_data:
            return build_tomtom_only_result(
                tt_data, o_lat=o_lat, o_lng=o_lng, d_lat=d_lat, d_lng=d_lng, profile=chosen_profile, radius_m=radius_m
            )
        return build_straight_line_result(
            o_lat,
            o_lng,
            d_lat,
            d_lng,
            source="straight_line_fallback",
            profile=chosen_profile,
            fallback_reason=reason,
            arrival_radius_m=radius_m,
        )

    async def _compute() -> dict[str, Any]:
        tt_coro = fetch_tomtom_route(
            o_lat,
            o_lng,
            d_lat,
            d_lng,
            profile=chosen_profile,
            api_key=tomtom_key,
            timeout_s=float(settings.tomtom_timeout_s),
            transport=tomtom_transport,
        )
        if not base_url:
            allow_public = allow_public_stack or (
                settings.osrm_allow_public_fallback and not os.environ.get("PYTEST_CURRENT_TEST")
            )
            if allow_public:
                pub, tt_data = await asyncio.gather(
                    query_public_multimodal_osrm(
                        o_lat,
                        o_lng,
                        d_lat,
                        d_lng,
                        profile=chosen_profile,
                        alternatives=alternatives,
                        timeout_s=max(2.5, effective_timeout),
                        transport=transport,
                    ),
                    tt_coro,
                )
                return (
                    pub
                    if (pub.get("source") == "osrm" and not pub.get("estimate_only"))
                    else _fallback("public_osrm_unavailable", tt_data)
                )
            tt_data = await tt_coro
            return (
                _fallback("stub", tt_data)
                if tt_data
                else build_straight_line_result(
                    o_lat,
                    o_lng,
                    d_lat,
                    d_lng,
                    source="straight_line_stub",
                    profile=chosen_profile,
                    arrival_radius_m=radius_m,
                )
            )

        endpoint = urljoin(f"{base_url.rstrip('/')}/", f"route/v1/{osrm_profile}/{o_lng},{o_lat};{d_lng},{d_lat}")
        params: dict[str, Any] = {
            "alternatives": "true" if alternatives else "false",
            "overview": "full",
            "geometries": "geojson",
            "steps": "true",
        }
        if target.exclude:
            params["exclude"] = target.exclude
        (resp, osrm_err), tt_data = await asyncio.gather(
            _fetch_osrm_pair(endpoint, params, effective_timeout, transport), tt_coro
        )
        if resp is None or resp.status_code != 200:
            return _fallback(
                osrm_err or (f"osrm_http_{resp.status_code}" if resp is not None else "osrm_unavailable"), tt_data
            )
        payload = resp.json()
        code, raw_routes = str(payload.get("code") or ""), payload.get("routes") or []
        if code != "Ok" or not raw_routes:
            return _fallback(f"osrm_{code.lower()}" if code else "osrm_empty_routes", tt_data)
        return _build_fused_osrm_result(
            payload,
            tt_data,
            o_lat=o_lat,
            o_lng=o_lng,
            d_lat=d_lat,
            d_lng=d_lng,
            chosen_profile=chosen_profile,
            speed_kmh=speed_kmh,
            dedicated=target.dedicated_profile,
            radius_m=radius_m,
        )

    return await get_or_compute_route(
        cache_key, _compute, ttl_s=int(settings.route_cache_ttl_s), bypass_cache=not use_cache
    )
