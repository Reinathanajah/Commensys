"""Indonesian sub-city polygon geometry (RDP + ENU geodesic distance) and boundary fetcher."""

from __future__ import annotations

import asyncio
import logging
import math
import os
import re
import time
from typing import Any

import httpx

from backend.app.routing.geo import haversine_m
from .providers import _acquire_nominatim_slot
from .resolver import _read_cached_json, _write_cached_json
from .wilayah_codes import run_singleflight

_LOGGER = logging.getLogger("commencys.wilayah_boundary")
_CODE_RE = re.compile(r"^[0-9.]{1,20}$")
_PATH_TTL_S = 604800
_NEG_TTL_S = 30.0
_MEM_PATHS: dict[str, dict[str, Any]] = {}
_MEM_NEG_UNTIL: dict[str, float] = {}
_INFLIGHT: dict[str, asyncio.Future[dict[str, Any]]] = {}
_BOUNDARY_TRANSPORT: httpx.BaseTransport | None = None


def _perp_deg_dist(pt: tuple[float, float], a: tuple[float, float], b: tuple[float, float]) -> float:
    dx, dy = b[0] - a[0], b[1] - a[1]
    if dx == 0.0 and dy == 0.0:
        return math.hypot(pt[0] - a[0], pt[1] - a[1])
    t = max(0.0, min(1.0, ((pt[0] - a[0]) * dx + (pt[1] - a[1]) * dy) / (dx * dx + dy * dy)))
    return math.hypot(pt[0] - (a[0] + t * dx), pt[1] - (a[1] + t * dy))


def simplify_ring(
    ring: list[tuple[float, float]], *, epsilon: float = 0.00015, max_points: int = 240
) -> list[list[float]]:
    """Iterative Ramer-Douglas-Peucker simplification keeping closed [lat, lng] ring topology."""
    if len(ring) <= 4:
        out = [[round(lat, 6), round(lng, 6)] for lat, lng in ring]
        if out and out[0] != out[-1]:
            out.append(list(out[0]))
        return out
    pts = list(ring)
    if len(pts) > max_points:
        keep = [False] * len(pts)
        keep[0] = keep[-1] = True
        stack: list[tuple[int, int]] = [(0, len(pts) - 1)]
        while stack:
            i0, i1 = stack.pop()
            best_d, best_i = 0.0, -1
            for idx in range(i0 + 1, i1):
                d = _perp_deg_dist(pts[idx], pts[i0], pts[i1])
                if d > best_d:
                    best_d, best_i = d, idx
            if best_i != -1 and best_d > epsilon:
                keep[best_i] = True
                stack.append((i0, best_i))
                stack.append((best_i, i1))
        pts = [p for p, flag in zip(pts, keep) if flag]
    if len(pts) < 4:
        pts = ring[:4]
    out = [[round(lat, 6), round(lng, 6)] for lat, lng in pts]
    if out[0] != out[-1]:
        out.append(list(out[0]))
    return out


def _coerce_id_latlng(pair: Any, *, geojson_order: bool = False) -> tuple[float, float] | None:
    if not isinstance(pair, (list, tuple)) or len(pair) < 2:
        return None
    try:
        a, b = float(pair[0]), float(pair[1])
    except (TypeError, ValueError):
        return None
    lat, lng = (b, a) if geojson_order else (a, b)
    # Indonesia spans lat [-12, 7.5] and lng [94, 142]; auto-catch accidental inversions.
    if 94.0 <= lat <= 142.0 and -12.0 <= lng <= 7.5:
        lat, lng = lng, lat
    if not (-12.5 <= lat <= 8.0 and 93.5 <= lng <= 143.0):
        return None
    return (lat, lng)


def normalize_latlng_rings(raw_rings: Any, *, geojson_order: bool = False) -> list[list[list[float]]]:
    """Validate and close polygon rings into canonical simplified [lat, lng] outer rings."""
    if not isinstance(raw_rings, list):
        return []
    rings: list[list[list[float]]] = []
    for r in raw_rings[:80]:
        if not isinstance(r, list) or len(r) < 3:
            continue
        cleaned = [pt for raw_pt in r if (pt := _coerce_id_latlng(raw_pt, geojson_order=geojson_order)) is not None]
        if len(cleaned) >= 3:
            rings.append(simplify_ring(cleaned))
    return rings


def geojson_to_latlng_rings(geojson: Any) -> list[list[list[float]]]:
    """Extract outer rings in [lat, lng] order from GeoJSON Polygon or MultiPolygon."""
    if not isinstance(geojson, dict):
        return []
    gtype, coords = geojson.get("type"), geojson.get("coordinates")
    if gtype == "Polygon" and isinstance(coords, list) and coords:
        return normalize_latlng_rings([coords[0]], geojson_order=True)
    if gtype == "MultiPolygon" and isinstance(coords, list):
        return normalize_latlng_rings(
            [poly[0] for poly in coords if isinstance(poly, list) and poly], geojson_order=True
        )
    return []


def rings_to_geojson_multipolygon(rings: list[list[list[float]]]) -> dict[str, Any]:
    """Convert canonical [lat, lng] rings into RFC 7946 GeoJSON MultiPolygon ([lng, lat])."""
    polys = [[[[float(pt[1]), float(pt[0])] for pt in ring]] for ring in rings if len(ring) >= 4]
    return {"type": "MultiPolygon", "coordinates": polys}


def compute_rings_bbox(rings: list[list[list[float]]]) -> list[float] | None:
    pts = [pt for ring in rings for pt in ring]
    if not pts:
        return None
    return [min(p[0] for p in pts), min(p[1] for p in pts), max(p[0] for p in pts), max(p[1] for p in pts)]


def point_in_ring(lat: float, lng: float, ring: list[list[float]]) -> bool:
    """Standard ray-casting even-odd inclusion check on [lat, lng] closed ring."""
    inside = False
    n = len(ring)
    j = n - 1
    for i in range(n):
        yi, xi = ring[i][0], ring[i][1]
        yj, xj = ring[j][0], ring[j][1]
        if ((yi > lat) != (yj > lat)) and (lng < (xj - xi) * (lat - yi) / ((yj - yi) or 1e-12) + xi):
            inside = not inside
        j = i
    return inside


def distance_to_multipolygon_m(
    lat: float, lng: float, rings: list[list[list[float]]], max_pad_m: float | None = None
) -> float:
    """Return 0.0 when inside any polygon ring, else shortest WGS84 distance to outer boundary."""
    bbox = compute_rings_bbox(rings)
    if not bbox:
        return float("inf")
    if max_pad_m is not None:
        pad_deg = (float(max_pad_m) / 111000.0) + 0.02
        if lat < bbox[0] - pad_deg or lat > bbox[2] + pad_deg or lng < bbox[1] - pad_deg or lng > bbox[3] + pad_deg:
            return float("inf")
    for ring in rings:
        if point_in_ring(lat, lng, ring):
            return 0.0
    m_lat = 111132.95
    m_lng = 111412.84 * max(0.2, math.cos(math.radians(lat)))
    best = float("inf")
    for ring in rings:
        for i in range(len(ring) - 1):
            a_lat, a_lng = ring[i][0], ring[i][1]
            b_lat, b_lng = ring[i + 1][0], ring[i + 1][1]
            dx, dy = (b_lng - a_lng) * m_lng, (b_lat - a_lat) * m_lat
            denom = dx * dx + dy * dy
            t = (
                0.0
                if denom <= 1e-9
                else max(0.0, min(1.0, (((lng - a_lng) * m_lng) * dx + ((lat - a_lat) * m_lat) * dy) / denom))
            )
            q_lat, q_lng = a_lat + t * (b_lat - a_lat), a_lng + t * (b_lng - a_lng)
            best = min(best, haversine_m(lat, lng, q_lat, q_lng))
    return best


def set_boundary_transport_for_tests(transport: httpx.BaseTransport | None) -> None:
    """Inject mock httpx transport for offline polygon boundary unit tests."""
    global _BOUNDARY_TRANSPORT
    _BOUNDARY_TRANSPORT = transport


def reset_boundary_cache() -> None:
    _MEM_PATHS.clear()
    _MEM_NEG_UNTIL.clear()
    _INFLIGHT.clear()


def _build_boundary_result(code: str, rings: list[list[list[float]]], source: str) -> dict[str, Any]:
    if not rings:
        return {"has_polygon": False, "region_code": code, "rings": [], "geojson": None, "bbox": None, "source": "none"}
    return {
        "has_polygon": True,
        "region_code": code,
        "rings": rings,
        "geojson": rings_to_geojson_multipolygon(rings),
        "bbox": compute_rings_bbox(rings),
        "source": source,
    }


async def _fetch_emsifa_path(code: str, client: httpx.AsyncClient) -> list[list[list[float]]]:
    try:
        res = await client.get(f"https://www.emsifa.com/api-wilayah-indonesia/v2/paths/{code}.json", timeout=3.5)
        if res.status_code != 200:
            return []
        raw = ((res.json() or {}).get("data") or {}).get("path")
        return normalize_latlng_rings(raw, geojson_order=False)
    except (httpx.HTTPError, ValueError, TypeError) as exc:
        _LOGGER.debug("emsifa /paths/%s miss: %s", code, type(exc).__name__)
        return []


async def _fetch_nominatim_polygon(query_label: str, client: httpx.AsyncClient) -> list[list[list[float]]]:
    if not query_label.strip():
        return []
    try:
        await _acquire_nominatim_slot(bypass_wait=_BOUNDARY_TRANSPORT is not None)
        q = httpx.QueryParams(
            {
                "q": f"{query_label}, Indonesia",
                "format": "jsonv2",
                "polygon_geojson": 1,
                "limit": 1,
                "countrycodes": "id",
            }
        )
        res = await client.get(
            f"https://nominatim.openstreetmap.org/search?{q}",
            headers={"User-Agent": "CommensysCAD/1.0 (+https://commensys.my.id)"},
            timeout=3.5,
        )
        items = res.json() if res.status_code == 200 else []
        if isinstance(items, list) and items and isinstance(items[0], dict):
            return geojson_to_latlng_rings(items[0].get("geojson"))
    except (httpx.HTTPError, ValueError, TypeError):
        pass
    return []


async def fetch_region_boundary(region_code: str, *, query_label: str = "") -> dict[str, Any]:
    """Fetch verified polygon outer boundary for a Kecamatan/Kelurahan/Desa with 2-tier cache."""
    code = str(region_code or "").strip()
    if not _CODE_RE.match(code):
        return _build_boundary_result(code, [], "invalid")
    if code in _MEM_PATHS:
        return dict(_MEM_PATHS[code])
    persisted = _read_cached_json(f"wilayah:path:v2:{code}")
    if isinstance(persisted, dict) and persisted.get("has_polygon") and persisted.get("rings"):
        _MEM_PATHS[code] = persisted
        return dict(persisted)

    if os.environ.get("PYTEST_CURRENT_TEST") and _BOUNDARY_TRANSPORT is None:
        return _build_boundary_result(code, [], "offline_test")
    flight_key = f"{code}:{query_label.strip().lower()}"
    if _MEM_NEG_UNTIL.get(flight_key, 0.0) > time.monotonic():
        return _build_boundary_result(code, [], "negative_cache")

    async def _fetch_once() -> dict[str, Any]:
        kw: dict[str, Any] = {
            "timeout": 4.0,
            "follow_redirects": True,
            **({"transport": _BOUNDARY_TRANSPORT} if _BOUNDARY_TRANSPORT is not None else {}),
        }
        rings, src = [], "none"
        async with httpx.AsyncClient(**kw) as client:
            rings = await _fetch_emsifa_path(code, client)
            if rings:
                src = "emsifa_v2_path"
            elif query_label.strip():
                rings = await _fetch_nominatim_polygon(query_label, client)
                if rings:
                    src = "nominatim_polygon"
        result = _build_boundary_result(code, rings, src)
        if result["has_polygon"]:
            _MEM_PATHS[code] = result
            _MEM_NEG_UNTIL.pop(flight_key, None)
            _write_cached_json(f"wilayah:path:v2:{code}", result, _PATH_TTL_S)
        else:
            _MEM_NEG_UNTIL[flight_key] = time.monotonic() + _NEG_TTL_S
        return result

    return dict(await run_singleflight(_INFLIGHT, flight_key, _fetch_once))
