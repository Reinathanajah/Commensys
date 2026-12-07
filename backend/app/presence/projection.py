from __future__ import annotations

import time
from datetime import datetime, UTC
from typing import Any
from collections.abc import Iterable, Mapping

from backend.app.presence.coordinates import COARSE_DECIMALS
from ..security import ADMIN_ROLE, VOLUNTEER_ROLE

SURFACE_KEYS = ("flutter_app", "android_widget", "volunteer_web", "admin_web")


def ttl_for_surface(surface: str) -> float:
    return 900.0 if surface == "android_widget" else 90.0


def touch_surface(
    surfaces: dict[str, dict[tuple[str, str], dict[str, Any]]],
    *,
    user_id: str,
    role: str,
    client_surface: str,
    device_id: str | None,
    now: float | None = None,
) -> None:
    ts = time.time() if now is None else now
    norm_surface = client_surface if client_surface in SURFACE_KEYS else "flutter_app"
    norm_device = (device_id or "default").strip() or "default"
    bucket = surfaces.setdefault(user_id, {})
    bucket[(norm_surface, norm_device)] = {
        "user_id": user_id,
        "role": role,
        "client_surface": norm_surface,
        "device_id": norm_device,
        "updated_epoch": ts,
    }


def clear_surface(
    surfaces: dict[str, dict[tuple[str, str], dict[str, Any]]],
    user_id: str,
    *,
    client_surface: str | None = None,
    device_id: str | None = None,
) -> bool:
    bucket = surfaces.get(user_id)
    if not bucket:
        return True
    if not client_surface:
        surfaces.pop(user_id, None)
        return True
    for key in [k for k in bucket if k[0] == client_surface and (not device_id or k[1] == device_id)]:
        bucket.pop(key, None)
    if not bucket:
        surfaces.pop(user_id, None)
        return True
    return False


def build_telemetry_snapshot(
    surfaces: dict[str, dict[tuple[str, str], dict[str, Any]]],
    users: dict[str, dict[str, Any]],
    registered_user_ids: Iterable[str] = (),
) -> dict[str, Any]:
    now = time.time()
    by_surface = dict.fromkeys(SURFACE_KEYS, 0)
    online_roles: dict[str, str] = {}
    active_sessions = 0
    session_summaries: list[dict[str, Any]] = []
    for uid, bucket in list(surfaces.items()):
        live = [s for s in bucket.values() if now - float(s["updated_epoch"]) <= ttl_for_surface(s["client_surface"])]
        if not live:
            continue
        active_sessions += len(live)
        online_roles[uid] = str(live[0].get("role") or "reporter")
        for s in live:
            session_summaries.append(
                {
                    "user_id": str(uid),
                    "role": str(s.get("role") or "reporter"),
                    "client_surface": str(s.get("client_surface") or "flutter_app"),
                    "device_id": str(s.get("device_id") or "default"),
                    "updated_epoch": float(s.get("updated_epoch") or now),
                }
            )
        for surf in {s["client_surface"] for s in live}:
            by_surface[surf] = by_surface.get(surf, 0) + 1
    for uid, row in users.items():
        surf = str(row.get("client_surface") or "flutter_app")
        if row.get("is_online") and now - float(row.get("updated_epoch", 0.0)) <= ttl_for_surface(surf):
            if uid not in online_roles:
                by_surface[surf] = by_surface.get(surf, 0) + 1
                active_sessions += 1
                session_summaries.append(
                    {
                        "user_id": str(uid),
                        "role": str(row.get("role") or "reporter"),
                        "client_surface": surf,
                        "device_id": str(row.get("device_id") or "default"),
                        "updated_epoch": float(row.get("updated_epoch") or now),
                    }
                )
            online_roles[uid] = str(row.get("role") or "reporter")
    session_summaries.sort(key=lambda item: item["updated_epoch"], reverse=True)
    reg_set = {str(u) for u in registered_user_ids} | set(users.keys()) | set(online_roles.keys())
    return {
        "online_total": len(online_roles),
        "online_reporters": sum(1 for r in online_roles.values() if r == "reporter"),
        "online_volunteers": sum(1 for r in online_roles.values() if r == "volunteer"),
        "online_admins": sum(1 for r in online_roles.values() if r == "admin"),
        "offline_known": max(len(reg_set) - len(online_roles), 0),
        "by_surface": by_surface,
        "active_sessions": active_sessions,
        "session_summaries": session_summaries,
    }


def load_restored_surfaces(
    rows: Iterable[Mapping[str, Any]],
    users: dict[str, dict[str, Any]],
    surfaces: dict[str, dict[tuple[str, str], dict[str, Any]]],
) -> None:
    """Populate users and live surfaces when loading persisted presence entries."""
    for row in rows:
        entry = dict(row)
        users[entry["user_id"]] = entry
        if entry.get("is_online"):
            touch_surface(
                surfaces,
                user_id=str(entry["user_id"]),
                role=str(entry.get("role") or "reporter"),
                client_surface=str(entry.get("client_surface") or "flutter_app"),
                device_id=entry.get("device_id"),
                now=float(entry.get("updated_epoch") or time.time()),
            )


def refresh_user_heartbeat(
    users: dict[str, dict[str, Any]],
    uid: str,
    *,
    client_surface: str,
    device_id: str | None,
    now: float,
    updated_at: str,
) -> dict[str, Any] | None:
    """Update timestamp/surface on an existing coordinate-backed presence entry without inventing coords."""
    existing = users.get(uid)
    if existing is None:
        return None
    existing["is_online"], existing["updated_epoch"], existing["updated_at"], existing["client_surface"] = (
        True,
        now,
        updated_at,
        client_surface,
    )
    if device_id:
        existing["device_id"] = device_id
    return dict(existing)


def iso_from_epoch(epoch_s: float) -> str:
    return datetime.fromtimestamp(epoch_s, tz=UTC).isoformat()


def project_presence_entry(entry: Mapping[str, Any], viewer: Mapping[str, Any]) -> dict[str, Any]:
    is_self = str(viewer.get("id")) == str(entry["user_id"])
    exact = is_self or (bool(viewer.get("verified")) and viewer.get("role") in {ADMIN_ROLE, VOLUNTEER_ROLE})
    raw_lat, raw_lng = entry.get("latitude"), entry.get("longitude")
    lat = float(raw_lat) if (raw_lat is not None and raw_lng is not None) else None
    lng = float(raw_lng) if (raw_lat is not None and raw_lng is not None) else None
    has_coords = lat is not None and lng is not None
    return {
        "user_id": entry["user_id"],
        "username": entry["username"],
        "display_name": entry["display_name"],
        "role": entry["role"],
        "latitude": (lat if exact else round(lat, COARSE_DECIMALS)) if lat is not None else None,
        "longitude": (lng if exact else round(lng, COARSE_DECIMALS)) if lng is not None else None,
        "accuracy_m": entry.get("accuracy_m"),
        "heading": entry.get("heading"),
        "speed_mps": entry.get("speed_mps"),
        "incident_id": entry.get("incident_id"),
        "location_source": entry.get("location_source"),
        "is_simulated": bool(entry.get("is_simulated") or entry.get("location_source") == "simulated"),
        "client_surface": entry.get("client_surface") or "flutter_app",
        "device_id": entry.get("device_id"),
        "device_platform": entry.get("device_platform"),
        "active_device_id": entry.get("active_device_id") or entry.get("device_id"),
        "pooled_device_count": entry.get("pooled_device_count"),
        "updated_at": entry.get("updated_at"),
        "is_online": bool(entry.get("is_online", False)),
        "is_self": is_self,
        "location_precision": ("exact" if exact else "coarse") if has_coords else "surface",
    }


def build_presence_entry(
    actor: Mapping[str, Any],
    *,
    now: float,
    latitude: float,
    longitude: float,
    location_source: str,
    accuracy_m: float | None = None,
    heading: float | None = None,
    speed_mps: float | None = None,
    incident_id: str | None = None,
    client_surface: str = "flutter_app",
    device_id: str | None = None,
    device_platform: str | None = None,
) -> dict[str, Any]:
    """Construct a persisted presence entry dictionary for an authenticated actor."""
    user_id = str(actor["id"])
    return {
        "user_id": user_id,
        "username": str(actor.get("username") or user_id),
        "display_name": str(actor.get("display_name") or actor.get("username") or user_id),
        "role": str(actor.get("role") or "reporter"),
        "latitude": float(latitude),
        "longitude": float(longitude),
        "accuracy_m": accuracy_m,
        "heading": heading,
        "speed_mps": speed_mps,
        "incident_id": incident_id,
        "location_source": location_source,
        "client_surface": client_surface,
        "device_id": device_id,
        "device_platform": device_platform,
        "updated_at": iso_from_epoch(now),
        "updated_epoch": now,
        "is_online": True,
    }


def project_snapshot_map(
    rows: list[dict[str, Any]], viewer: Mapping[str, Any], *, cutoff: float
) -> dict[str, dict[str, Any]]:
    result: dict[str, dict[str, Any]] = {}
    for row in rows:
        projected = project_presence_entry(row, viewer)
        projected["is_online"] = bool(row.get("is_online") and float(row.get("updated_epoch", 0.0)) >= cutoff)
        result[str(row["user_id"])] = projected
    return result


def project_active_list(
    rows: list[dict[str, Any]], viewer: Mapping[str, Any], *, cutoff: float
) -> list[dict[str, Any]]:
    active = [r for r in rows if r.get("is_online") and float(r.get("updated_epoch", 0.0)) >= cutoff]
    active.sort(key=lambda item: float(item.get("updated_epoch", 0.0)), reverse=True)
    return [project_presence_entry(row, viewer) for row in active]


def append_surface_only_presences(
    surfaces: dict[str, dict[tuple[str, str], dict[str, Any]]],
    rows: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    """Include live heartbeat-only surface sessions lacking GPS coords in active rows."""
    ts, seen, merged = time.time(), {str(r.get("user_id") or "") for r in rows}, list(rows)
    for uid, bucket in list(surfaces.items()):
        s_uid = str(uid)
        if not s_uid or s_uid in seen:
            continue
        live = [s for s in bucket.values() if ts - float(s["updated_epoch"]) <= ttl_for_surface(s["client_surface"])]
        if not live:
            continue
        latest = max(live, key=lambda item: float(item.get("updated_epoch") or 0.0))
        ep = float(latest.get("updated_epoch") or ts)
        merged.append(
            {
                "user_id": s_uid,
                "username": s_uid,
                "display_name": s_uid,
                "role": str(latest.get("role") or "reporter"),
                "latitude": None,
                "longitude": None,
                "location_source": "heartbeat",
                "client_surface": str(latest.get("client_surface") or "flutter_app"),
                "device_id": latest.get("device_id"),
                "updated_at": iso_from_epoch(ep),
                "updated_epoch": ep,
                "is_online": True,
            }
        )
    return merged


def project_nearby_candidates(
    hits: list[tuple[str, float]],
    rows: dict[str, dict[str, Any]],
    viewer: Mapping[str, Any],
    *,
    role: str | None = None,
) -> list[dict[str, Any]]:
    results: list[dict[str, Any]] = []
    for uid, dist_m in hits:
        entry = rows.get(uid)
        if entry is None or (role and entry.get("role") != role):
            continue
        results.append({**project_presence_entry(entry, viewer), "distance_m": round(float(dist_m), 1)})
    return results
