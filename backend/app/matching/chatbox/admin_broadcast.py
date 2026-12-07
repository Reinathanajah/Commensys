"""Spatial online-user targeting and Widget Envelope broadcast delivery for Admin CAD."""

from __future__ import annotations

import logging
import math
import time
import uuid
from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException
from fastapi.concurrency import run_in_threadpool

from backend.app.cache import canonical_fallback_store
from backend.app.incident_workflow import now_iso
from backend.app.presence.service import OFFLINE_GRACE_WINDOW_S
from backend.app.routing.geo import haversine_m
from backend.app.routing.geocoder.resolver import reverse_geocode_indonesia
from backend.app.routing.geocoder.wilayah_geometry import distance_to_multipolygon_m, fetch_region_boundary
from backend.app.routing.geocoder.wilayah_spatial import LEVEL_DEFAULTS
from .notif_queue import push_user_notification_atomic
from .realtime_dispatch import recipient_lock_for
from .watermark_store import SYSTEM_AVATAR_ASSET, format_local_timestamp

_LOGGER = logging.getLogger("commencys.chatbox.admin_broadcast")
MAX_BROADCAST_MESSAGE_LEN = 500
_GENERIC_LABELS = frozenset({"", "lokasi perangkat aktif", "lokasi terdeteksi"})


def _opt_float(raw: Any, *, lo: float, hi: float, field: str) -> float | None:
    if raw is None or raw == "":
        return None
    if isinstance(raw, bool):
        raise HTTPException(status_code=422, detail=f"Invalid numeric value for {field}.")
    try:
        val = float(raw)
    except (TypeError, ValueError) as exc:
        raise HTTPException(status_code=422, detail=f"Invalid numeric value for {field}.") from exc
    if not math.isfinite(val) or val < lo or val > hi:
        raise HTTPException(status_code=422, detail=f"{field} out of valid range.")
    return val


def _format_km(meters: float | None) -> str | None:
    if meters is None or meters <= 0:
        return None
    km = meters / 1000.0
    return str(int(round(km))) if abs(km - round(km)) < 1e-6 else f"{km:.1f}".rstrip("0").rstrip(".")


def _compose_wilayah_label(payload: Mapping[str, Any]) -> str:
    parts = [
        str(payload.get(k) or "").strip()
        for k in ("village_name", "district_name", "regency_name", "province_name")
        if str(payload.get(k) or "").strip()
    ]
    if parts:
        return ", ".join([*parts, "Indonesia"])
    fallback = str(payload.get("location_label") or payload.get("region_name") or "").strip()
    return fallback


async def parse_broadcast_scope(payload: Mapping[str, Any]) -> dict[str, Any]:
    """Parse left-panel CAD filter selections into an exact spatial targeting contract."""
    auto_locate = bool(payload.get("auto_locate_enabled"))
    center_lat = _opt_float(payload.get("center_lat"), lo=-90.0, hi=90.0, field="center_lat")
    center_lng = _opt_float(payload.get("center_lng"), lo=-180.0, hi=180.0, field="center_lng")
    radius_m = _opt_float(payload.get("radius_m"), lo=100.0, hi=500000.0, field="radius_m")
    outer_m = _opt_float(payload.get("outer_distance_m"), lo=100.0, hi=500000.0, field="outer_distance_m")
    village_id = str(payload.get("village_id") or "").strip()
    district_id = str(payload.get("district_id") or "").strip()
    regency_id = str(payload.get("regency_id") or "").strip()
    province_id = str(payload.get("province_id") or "").strip()
    has_sub_city = bool(village_id or district_id)
    has_wilayah = bool(has_sub_city or regency_id or province_id)

    if auto_locate and not has_wilayah:
        if center_lat is None or center_lng is None:
            raise HTTPException(status_code=422, detail="Koordinat Auto-Locate belum tersedia.")
        eff_r = radius_m or 5000.0
        raw_label = str(payload.get("location_label") or "").strip()
        if raw_label.lower() in _GENERIC_LABELS:
            rev = await reverse_geocode_indonesia(center_lat, center_lng)
            raw_label = str(rev.get("formatted") or rev.get("display_name") or "Indonesia").strip()
        return {
            "scope_mode": "auto_locate_radius",
            "location_label": raw_label or "Indonesia",
            "distance_kind": "radius",
            "distance_m": eff_r,
            "distance_km": _format_km(eff_r),
            "center_lat": center_lat,
            "center_lng": center_lng,
            "region_code": "",
            "requires_outer_distance": False,
        }

    if has_sub_city:
        label = _compose_wilayah_label(payload) or "Wilayah Terpilih"
        return {
            "scope_mode": "sub_city_outer",
            "location_label": label,
            "distance_kind": "outer",
            "distance_m": outer_m,
            "distance_km": _format_km(outer_m),
            "center_lat": center_lat,
            "center_lng": center_lng,
            "region_code": village_id or district_id,
            "requires_outer_distance": outer_m is None,
        }

    if regency_id or province_id:
        level = "regency" if regency_id else "province"
        eff_r = radius_m or float(LEVEL_DEFAULTS[level][1])
        return {
            "scope_mode": level,
            "location_label": _compose_wilayah_label(payload) or "Indonesia",
            "distance_kind": None,
            "distance_m": eff_r,
            "distance_km": None,
            "center_lat": center_lat,
            "center_lng": center_lng,
            "region_code": regency_id or province_id,
            "requires_outer_distance": False,
        }

    return {
        "scope_mode": "all_online",
        "location_label": "seluruh pengguna online",
        "distance_kind": None,
        "distance_m": None,
        "distance_km": None,
        "center_lat": None,
        "center_lng": None,
        "region_code": "",
        "requires_outer_distance": False,
    }


def _coord_of(entry: Mapping[str, Any]) -> tuple[float, float] | None:
    lat, lng = entry.get("latitude"), entry.get("longitude")
    if isinstance(lat, (int, float)) and isinstance(lng, (int, float)):
        return float(lat), float(lng)
    return None


async def resolve_broadcast_recipients(
    presence_svc: Any,
    viewer: Mapping[str, Any],
    scope: Mapping[str, Any],
    *,
    grace_s: float = OFFLINE_GRACE_WINDOW_S,
) -> list[dict[str, Any]]:
    """Detect all ONLINE non-admin users (including 3s widget-transition grace) matching scope."""
    if scope.get("requires_outer_distance"):
        return []
    candidates = await run_in_threadpool(
        lambda: [
            u
            for u in presence_svc.list_online_users_with_grace(viewer, grace_s=grace_s)
            if str(u.get("role") or "").strip().lower() != "admin"
        ]
    )
    mode = str(scope.get("scope_mode") or "all_online")
    if mode == "all_online":
        return candidates

    if mode == "sub_city_outer":
        tol = float(scope.get("distance_m") or 0.0)
        code = str(scope.get("region_code") or "").strip()
        if code and tol > 0:
            boundary = await fetch_region_boundary(code, query_label=str(scope.get("location_label") or ""))
            if boundary.get("has_polygon") and boundary.get("rings"):
                rings = boundary["rings"]
                return [
                    u
                    for u in candidates
                    if (c := _coord_of(u)) is not None
                    and distance_to_multipolygon_m(c[0], c[1], rings, max_pad_m=tol) <= tol
                ]

    c_lat, c_lng = scope.get("center_lat"), scope.get("center_lng")
    eff_r = float(scope.get("distance_m") or 0.0)
    if not isinstance(c_lat, (int, float)) or not isinstance(c_lng, (int, float)) or eff_r <= 0:
        return []
    return [
        u
        for u in candidates
        if (c := _coord_of(u)) is not None and haversine_m(float(c_lat), float(c_lng), c[0], c[1]) <= eff_r
    ]


def _build_broadcast_envelope_msg(
    *,
    broadcast_id: str,
    uid: str,
    text: str,
    created_at: str,
    scope: Mapping[str, Any],
) -> dict[str, Any]:
    tz_off, _ = canonical_fallback_store.get_user_timezone(uid, default_offset=420)
    ts = format_local_timestamp(created_at, tz_offset_minutes=tz_off)
    return {
        "id": f"sys:bcast:{broadcast_id}:{uid}",
        "incident_id": broadcast_id,
        "sender_type": "system",
        "sender_id": "system:commensys",
        "sender_name": "Admin Commensys",
        "sender_avatar_asset": SYSTEM_AVATAR_ASSET,
        "sender_avatar_data": None,
        "sender_avatar_color": "#10326E",
        "text": text,
        "created_at": created_at,
        "timestamp_wib": ts,
        "timestamp_local": ts,
        "tz_offset_minutes": tz_off,
        "broadcast_meta": {
            "broadcast_id": broadcast_id,
            "scope_mode": str(scope.get("scope_mode") or "all_online"),
            "location_label": str(scope.get("location_label") or ""),
            "distance_km": scope.get("distance_km"),
            "distance_kind": scope.get("distance_kind"),
        },
    }


async def dispatch_admin_broadcast_message(
    rt: Any,
    *,
    message_text: str,
    scope: Mapping[str, Any],
    recipients: list[dict[str, Any]],
) -> dict[str, Any]:
    """Push sanitized broadcast message to each online recipient's Widget Envelope queue & WS."""
    created_at = now_iso()
    broadcast_id = f"BCAST-{int(time.time())}-{uuid.uuid4().hex[:6].upper()}"
    delivered_ids: list[str] = []
    for rec in recipients:
        uid = str(rec.get("user_id") or "").strip()
        if not uid:
            continue
        msg = _build_broadcast_envelope_msg(
            broadcast_id=broadcast_id,
            uid=uid,
            text=message_text,
            created_at=created_at,
            scope=scope,
        )
        async with recipient_lock_for(uid):
            seq = await run_in_threadpool(push_user_notification_atomic, uid, msg)
        if seq > 0:
            msg["queue_seq"] = seq
        delivered_ids.append(uid)
        frame = {
            "type": "admin.notification",
            "target_user_id": uid,
            "broadcast_id": broadcast_id,
            "notification": msg,
        }
        try:
            await rt.broadcaster.send(frame)
        except (RuntimeError, OSError, TimeoutError, ValueError) as exc:
            _LOGGER.warning("Admin broadcast WS fanout warning (%s): %s", broadcast_id, type(exc).__name__)
    return {
        "ok": True,
        "broadcast_id": broadcast_id,
        "recipient_count": len(delivered_ids),
        "recipient_user_ids": delivered_ids,
        "scope_mode": scope.get("scope_mode"),
        "location_label": scope.get("location_label"),
        "distance_km": scope.get("distance_km"),
        "distance_kind": scope.get("distance_kind"),
        "created_at": created_at,
    }
