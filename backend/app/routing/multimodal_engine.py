"""Opt-in public FOSSGIS OSRM multimodal client with honest straight-line fallback."""

from __future__ import annotations
import json
from typing import Any
import httpx
from ..cache import canonical_fallback_store, safe_redis_call
from ..config import get_settings
from .osrm_http import (
    build_straight_line_result,
    fetch_osrm_response,
    normalize_routing_profile,
    parse_osrm_route_points,
    parse_osrm_steps,
    sort_and_normalize_routes,
)

FOSSGIS_OSRM_BASES: dict[str, str] = {
    "foot": "https://routing.openstreetmap.de/routed-foot/route/v1/driving",
    "driving": "https://routing.openstreetmap.de/routed-car/route/v1/driving",
    "motorcycle": "https://routing.openstreetmap.de/routed-bike/route/v1/driving",
}
_MEM_ROUTE_CACHE: dict[str, dict[str, Any]] = {}


def _cache_key(profile: str, o_lat: float, o_lng: float, d_lat: float, d_lng: float) -> str:
    return f"route:mm:v1:{profile}:{o_lat:.4f},{o_lng:.4f}:{d_lat:.4f},{d_lng:.4f}"


def _read_cached_route(key: str) -> dict[str, Any] | None:
    if key in _MEM_ROUTE_CACHE:
        return dict(_MEM_ROUTE_CACHE[key])
    raw = safe_redis_call(lambda: canonical_fallback_store._client.get(key), lambda: None)
    if not raw:
        return None
    try:
        parsed = json.loads(raw.decode("utf-8") if isinstance(raw, (bytes, bytearray)) else str(raw))
        if isinstance(parsed, dict):
            _MEM_ROUTE_CACHE[key] = parsed
            return dict(parsed)
    except (ValueError, TypeError):
        pass
    return None


def _store_cached_route(key: str, payload: dict[str, Any], ttl_s: int = 3600) -> None:
    if len(_MEM_ROUTE_CACHE) >= 512:
        _MEM_ROUTE_CACHE.pop(next(iter(_MEM_ROUTE_CACHE)), None)
    _MEM_ROUTE_CACHE[key] = dict(payload)
    encoded = json.dumps(payload, separators=(",", ":"))
    safe_redis_call(lambda: canonical_fallback_store._client.setex(key, ttl_s, encoded), lambda: None)


def build_dynamic_multimodal_corridor(
    o_lat: float,
    o_lng: float,
    d_lat: float,
    d_lng: float,
    *,
    profile: str,
    arrival_radius_m: float | None = None,
    fallback_reason: str | None = None,
) -> dict[str, Any]:
    """Return an honest two-point geodesic fallback without fabricated zigzag street waypoints."""
    return build_straight_line_result(
        o_lat,
        o_lng,
        d_lat,
        d_lng,
        source="straight_line_fallback",
        profile=profile,
        fallback_reason=fallback_reason,
        arrival_radius_m=arrival_radius_m,
    )


async def query_public_multimodal_osrm(
    o_lat: float,
    o_lng: float,
    d_lat: float,
    d_lng: float,
    *,
    profile: str,
    alternatives: bool = True,
    timeout_s: float = 3.5,
    transport: httpx.AsyncBaseTransport | None = None,
) -> dict[str, Any]:
    """Query opt-in FOSSGIS OSRM servers (foot / car / bike) with cache and honest straight-line fallback."""
    chosen_profile, _, speed_kmh = normalize_routing_profile(profile)
    ck = _cache_key(chosen_profile, o_lat, o_lng, d_lat, d_lng)
    if transport is None:
        cached = _read_cached_route(ck)
        if cached is not None:
            return cached
    base = FOSSGIS_OSRM_BASES.get(chosen_profile, FOSSGIS_OSRM_BASES["driving"])
    endpoint = f"{base}/{o_lng},{o_lat};{d_lng},{d_lat}"
    params = {
        "alternatives": "true" if alternatives else "false",
        "overview": "full",
        "geometries": "geojson",
        "steps": "true",
    }
    radius_m = float(get_settings().arrival_radius_m)
    try:
        resp = await fetch_osrm_response(
            endpoint, params, timeout_s=timeout_s, httpx_cls=httpx.AsyncClient, transport=transport
        )
        if resp.status_code == 200:
            payload = resp.json()
            raw_routes = payload.get("routes") or []
            if str(payload.get("code") or "") == "Ok" and raw_routes:
                speed_mps = (speed_kmh * 1000.0) / 3600.0
                parsed_entries = []
                for idx, route in enumerate(raw_routes):
                    pts = parse_osrm_route_points(route) or [
                        [round(o_lat, 6), round(o_lng, 6)],
                        [round(d_lat, 6), round(d_lng, 6)],
                    ]
                    dist_m = round(float(route.get("distance") or 0.0), 2)
                    raw_dur = float(route.get("duration") or 0.0)
                    # Calibrate duration for foot (5 km/h) and Indonesian urban motorcycle (38 km/h) on FOSSGIS graphs
                    eta_s = (
                        round(dist_m / speed_mps, 2)
                        if chosen_profile in {"foot", "motorcycle"} and dist_m > 0
                        else round(raw_dur, 2)
                    )
                    parsed_entries.append(
                        {
                            "index": idx,
                            "distance_m": dist_m,
                            "eta_s": eta_s,
                            "points": pts,
                            "steps": parse_osrm_steps(route),
                        }
                    )
                ordered = sort_and_normalize_routes(parsed_entries, source="osrm")
                primary = ordered[0]
                result = {
                    "distance_m": primary["distance_m"],
                    "eta_s": primary["eta_s"],
                    "estimated_minutes": primary["estimated_minutes"],
                    "route_summary": primary["route_summary"],
                    "geometry": primary["geometry"],
                    "arrived": float(primary["distance_m"]) <= radius_m,
                    "source": "osrm",
                    "estimate_only": False,
                    "assumed_speed_kmh": speed_kmh,
                    "profile": chosen_profile,
                    "points": primary["points"],
                    "steps": primary["steps"],
                    "routes": ordered,
                    "alternatives": ordered[1:4],
                }
                if transport is None:
                    _store_cached_route(ck, result)
                return result
    except (httpx.HTTPError, ValueError):
        pass
    return build_straight_line_result(
        o_lat,
        o_lng,
        d_lat,
        d_lng,
        source="straight_line_fallback",
        profile=chosen_profile,
        fallback_reason="public_osrm_fallback",
        arrival_radius_m=radius_m,
    )
