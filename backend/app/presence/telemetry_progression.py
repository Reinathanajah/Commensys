"""Dev-only autonomous responder route progression simulator isolated from production read paths."""

from __future__ import annotations

from datetime import datetime, UTC
import logging
import os
import time
from typing import Any
from collections.abc import Mapping

from ..config import get_settings
from ..persistence.storage import StateStorageError
from ..routing.geo import haversine_m

_LOGGER = logging.getLogger(__name__)
_route_anchors: dict[tuple[str, str], tuple[float, float, float]] = {}
_persisted_buckets: dict[tuple[str, str], int] = {}


def reset_telemetry_progression() -> None:
    """Clear active route progression anchors across store reloads."""
    _route_anchors.clear()
    _persisted_buckets.clear()


def _interpolate_corridor_meters(points: list[list[float]], traveled_m: float) -> tuple[float, float]:
    if not points:
        return 0.0, 0.0
    if len(points) == 1 or traveled_m <= 0.0:
        return float(points[0][0]), float(points[0][1])
    acc = 0.0
    for idx in range(len(points) - 1):
        a, b = points[idx], points[idx + 1]
        seg_m = max(0.0, haversine_m(float(a[0]), float(a[1]), float(b[0]), float(b[1])))
        if acc + seg_m >= traveled_m or idx == len(points) - 2:
            frac = 1.0 if seg_m <= 0.0 else max(0.0, min(1.0, (traveled_m - acc) / seg_m))
            lat = float(a[0]) + (float(b[0]) - float(a[0])) * frac
            lng = float(a[1]) + (float(b[1]) - float(a[1])) * frac
            return round(lat, 6), round(lng, 6)
        acc += seg_m
    return float(points[-1][0]), float(points[-1][1])


def sync_responder_route_progression(
    ticket: Mapping[str, Any] | None,
    uid: str,
    *,
    user: Mapping[str, Any] | None = None,
    presence_entry: Mapping[str, Any] | None = None,
    presence_svc: Any = None,
    elapsed_override: float | None = None,
    persist_store: Any = None,
) -> tuple[float, float, bool] | None:
    """Advance simulated en-route responders strictly in non-production when simulation is enabled."""
    settings = get_settings()
    if (
        ticket is None
        or not uid
        or settings.is_production_env
        or (elapsed_override is None and not settings.enable_telemetry_simulation)
        or (elapsed_override is None and os.environ.get("PYTEST_CURRENT_TEST"))
    ):
        return None
    tid = str(ticket.get("id") or "").strip()
    status = str(ticket.get("status") or "").strip().lower()
    dest_lat, dest_lng = ticket.get("latitude"), ticket.get("longitude")
    if not tid or status != "accepted" or dest_lat is None or dest_lng is None:
        return None
    raw = (presence_svc.get_raw_entry(uid) if presence_svc is not None else None) or presence_entry or {}
    speed_mps = float(raw.get("speed_mps") or (user or {}).get("speed_mps") or 0.0)
    dev_id = str(raw.get("device_id") or "")
    is_autonomous = (
        elapsed_override is not None
        or dev_id.startswith(("seed_", "telemetry_"))
        or str(raw.get("location_source") or "") in {"telemetry_stream", "simulated"}
        or (not raw and float((user or {}).get("speed_mps") or 0.0) > 0.0)
    )
    key = (tid, uid)
    if not is_autonomous or (speed_mps <= 0.0 and key not in _route_anchors and elapsed_override is None):
        return None

    u_lat, u_lng = (user or {}).get("initial_lat"), (user or {}).get("initial_lng")
    lat_src = u_lat if u_lat is not None else raw.get("latitude")
    lng_src = u_lng if u_lng is not None else raw.get("longitude")
    if lat_src is None or lng_src is None:
        return None

    now = time.time()
    if key not in _route_anchors:
        _route_anchors[key] = (float(lat_src), float(lng_src), now)
    o_lat, o_lng, start_epoch = _route_anchors[key]
    eff_speed = speed_mps if speed_mps > 0.0 else 13.5
    d_lat, d_lng = float(dest_lat), float(dest_lng)
    elapsed_s = max(0.0, float(elapsed_override)) if elapsed_override is not None else max(0.0, now - start_epoch)

    pts = [[round(o_lat, 6), round(o_lng, 6)], [round(d_lat, 6), round(d_lng, 6)]]
    total_m = max(0.0, haversine_m(o_lat, o_lng, d_lat, d_lng))
    radius_m = float(settings.arrival_radius_m)
    traveled_m = min(total_m, elapsed_s * eff_speed)
    arrived = total_m <= radius_m or (total_m - traveled_m) <= radius_m
    cur_lat, cur_lng = (round(d_lat, 6), round(d_lng, 6)) if arrived else _interpolate_corridor_meters(pts, traveled_m)
    live_speed = 0.0 if arrived else eff_speed
    now_iso = datetime.now(UTC).isoformat()

    moved = elapsed_s > 0.0 and (
        abs(cur_lat - float(raw.get("latitude") or 0.0)) > 1e-6
        or abs(cur_lng - float(raw.get("longitude") or 0.0)) > 1e-6
    )
    if moved and presence_svc is not None and hasattr(presence_svc, "_users"):
        with presence_svc._lock:
            existing = presence_svc._users.get(uid)
            if existing is not None:
                existing.update(
                    {
                        "latitude": cur_lat,
                        "longitude": cur_lng,
                        "speed_mps": live_speed,
                        "incident_id": tid,
                        "location_source": "simulated",
                        "is_simulated": True,
                        "updated_epoch": now,
                        "updated_at": now_iso,
                        "is_online": True,
                    }
                )

    bucket = 25 if arrived else int((traveled_m / max(1.0, total_m)) * 24)
    if (
        persist_store is not None
        and hasattr(persist_store, "upsert_presence")
        and _persisted_buckets.get(key) != bucket
        and not os.environ.get("PYTEST_CURRENT_TEST")
    ):
        _persisted_buckets[key] = bucket
        try:
            uname = str(raw.get("username") or (user or {}).get("username") or uid)
            dname = str(raw.get("display_name") or (user or {}).get("display_name") or uname)
            persist_store.upsert_presence(
                {
                    "user_id": uid,
                    "username": uname,
                    "display_name": dname,
                    "role": str(raw.get("role") or (user or {}).get("role") or "volunteer"),
                    "latitude": cur_lat,
                    "longitude": cur_lng,
                    "accuracy_m": 8.0,
                    "heading": raw.get("heading"),
                    "speed_mps": live_speed,
                    "incident_id": tid,
                    "client_surface": str(raw.get("client_surface") or "flutter_app"),
                    "device_id": str(raw.get("device_id") or f"telemetry_{uid}"),
                    "location_source": "simulated",
                    "is_simulated": True,
                    "updated_at": now_iso,
                    "updated_epoch": now,
                    "is_online": True,
                }
            )
        except (StateStorageError, RuntimeError, OSError, ValueError):
            _LOGGER.warning("Failed to persist simulated progression for %s", uid, exc_info=True)
    return cur_lat, cur_lng, arrived
