"""Shared geographic math, coordinate validation, and OSRM polyline decoding helpers."""

from __future__ import annotations

import math
from typing import Any
from collections.abc import Sequence

EARTH_RADIUS_M = 6371008.8


def haversine_m(a_lat: float, a_lng: float, b_lat: float, b_lng: float) -> float:
    """Compute surface distance in meters between two finite WGS84 coordinates."""
    for name, value, limit in (
        ("latitude", a_lat, 90.0),
        ("longitude", a_lng, 180.0),
        ("latitude", b_lat, 90.0),
        ("longitude", b_lng, 180.0),
    ):
        if not isinstance(value, (int, float)) or isinstance(value, bool) or not math.isfinite(value):
            raise ValueError(f"{name} must be a finite number")
        if abs(value) > limit:
            raise ValueError(f"{name} is out of range")
    phi_a, phi_b = math.radians(a_lat), math.radians(b_lat)
    delta_phi = phi_b - phi_a
    delta_lambda = math.radians(b_lng - a_lng)
    h = math.sin(delta_phi / 2) ** 2 + math.cos(phi_a) * math.cos(phi_b) * math.sin(delta_lambda / 2) ** 2
    return 2 * EARTH_RADIUS_M * math.asin(math.sqrt(h))


def validate_coord_pair(lat: Any, lng: Any, label: str, error_cls: type[ValueError]) -> tuple[float, float]:
    """Validate and convert `(lat, lng)` inputs before any outbound routing call."""
    try:
        lat_f = float(lat)
        lng_f = float(lng)
    except (TypeError, ValueError) as exc:
        raise error_cls(f"Invalid {label} coordinates.") from exc
    if not (math.isfinite(lat_f) and math.isfinite(lng_f)):
        raise error_cls(f"Non-finite {label} coordinates.")
    if not (-90.0 <= lat_f <= 90.0 and -180.0 <= lng_f <= 180.0):
        raise error_cls(f"Out-of-range {label} coordinates.")
    return lat_f, lng_f


def geojson_to_latlng(coords: Sequence[Sequence[Any]]) -> list[list[float]]:
    """Convert GeoJSON `[lng, lat]` pairs into `[lat, lng]` pairs."""
    points: list[list[float]] = []
    for pair in coords:
        if len(pair) < 2:
            continue
        lng = round(float(pair[0]), 6)
        lat = round(float(pair[1]), 6)
        points.append([lat, lng])
    return points


def decode_polyline(encoded: str, *, precision: int = 5) -> list[list[float]]:
    """Decode an encoded Google/OSRM polyline into `[lat, lng]` pairs."""
    if not encoded:
        return []
    scale = float(10**precision)
    points: list[list[float]] = []
    idx = 0
    lat = 0
    lng = 0
    length = len(encoded)
    while idx < length:
        for is_lng in (False, True):
            shift = 0
            result = 0
            while idx < length:
                chunk = ord(encoded[idx]) - 63
                idx += 1
                result |= (chunk & 0x1F) << shift
                shift += 5
                if chunk < 0x20:
                    break
            delta = ~(result >> 1) if (result & 1) else (result >> 1)
            if is_lng:
                lng += delta
            else:
                lat += delta
        points.append([round(lat / scale, 6), round(lng / scale, 6)])
    return points
