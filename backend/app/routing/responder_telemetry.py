"""Responder telemetry payload builder with bounded micro-cache and weak ETag."""

from __future__ import annotations

import asyncio
from collections import OrderedDict
import copy
import hashlib
import time
from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException

from .. import presence_service, routing_service, security
from ..config import get_settings
from ..presence.event_binding import compute_event_tracking_advice
from ..presence.telemetry_progression import sync_responder_route_progression

RESPONDER_LIVE_TTL_S = 60.0
_TELEMETRY_CACHE_TTL_S = 2.0
_MAX_TELEMETRY_CACHE = 512
_telemetry_cache: OrderedDict[tuple[Any, ...], tuple[float, dict[str, Any]]] = OrderedDict()


def collect_accepted_responder_ids(ticket: Mapping[str, Any]) -> list[str]:
    accepted_by = ticket.get("accepted_by")
    accepted_ids = [str(v) for v in (ticket.get("accepted_volunteer_ids") or ()) if v]
    if accepted_by and str(accepted_by) not in accepted_ids:
        accepted_ids.insert(0, str(accepted_by))
    return accepted_ids


async def build_single_responder_entry(
    responder_id: str,
    ticket: Mapping[str, Any],
    *,
    now_epoch: float,
    ttl_s: float,
    arrival_radius_m: float,
) -> dict[str, Any]:
    """Build telemetry entry for one responder, attaching active pooled device metadata."""

    def _load_entry() -> tuple[dict[str, Any] | None, dict[str, Any]]:
        svc, cfg = presence_service.presence_service, get_settings()
        if cfg.enable_telemetry_simulation and not cfg.is_production_env:
            sync_responder_route_progression(ticket, responder_id, presence_svc=svc, persist_store=svc._store_ref)
        return svc.get_raw_entry(responder_id), svc.pool_summary(responder_id)

    entry, summary = await asyncio.to_thread(_load_entry)
    if entry is None:
        return {
            "responder_id": responder_id,
            "online": False,
            "latitude": None,
            "longitude": None,
            "distance_m": None,
            "eta_s": None,
            "source": None,
            "route_source": None,
            "estimate_only": False,
            "is_simulated": False,
            "points": [],
            "arrived": False,
        }
    online = bool(entry.get("is_online") and (now_epoch - float(entry.get("updated_epoch", 0.0))) <= ttl_s)
    is_sim = bool(entry.get("is_simulated") or entry.get("location_source") == "simulated")
    base: dict[str, Any] = {
        "responder_id": entry["user_id"],
        "responder_name": entry.get("display_name") or entry["username"],
        "online": online,
        "latitude": entry.get("latitude"),
        "longitude": entry.get("longitude"),
        "accuracy_m": entry.get("accuracy_m"),
        "heading": entry.get("heading"),
        "speed_mps": entry.get("speed_mps"),
        "location_source": entry.get("location_source"),
        "is_simulated": is_sim,
        "device_id": entry.get("active_device_id") or entry.get("device_id"),
        "client_surface": entry.get("client_surface"),
        "device_platform": entry.get("device_platform"),
        "pooled_device_count": entry.get("pooled_device_count") or summary.get("pooled_device_count") or 1,
        "updated_at": entry.get("updated_at"),
        "distance_m": None,
        "eta_s": None,
        "source": None,
        "route_source": None,
        "estimate_only": False,
        "points": [],
        "arrived": False,
    }
    if not online or entry.get("latitude") is None or entry.get("longitude") is None:
        return base

    try:
        route = await routing_service.estimate_route(
            {"latitude": entry["latitude"], "longitude": entry["longitude"]},
            {"latitude": ticket["latitude"], "longitude": ticket["longitude"]},
            assignment_accepted=True,
            alternatives=False,
        )
    except routing_service.RouteUnavailable:
        return base

    dist = float(route["distance_m"])
    base.update(
        {
            "distance_m": route["distance_m"],
            "eta_s": route["eta_s"],
            "estimated_minutes": route.get("estimated_minutes"),
            "route_summary": route.get("route_summary"),
            "source": route["source"],
            "route_source": route.get("source"),
            "estimate_only": bool(route.get("estimate_only")),
            "points": route["points"],
            "arrived": dist <= arrival_radius_m,
        }
    )
    return base


def invalidate_responder_telemetry(ticket_id: str | None = None) -> None:
    if not ticket_id:
        _telemetry_cache.clear()
        return
    for k in [key for key in _telemetry_cache if key[0] == ticket_id]:
        _telemetry_cache.pop(k, None)


def _pick_primary_entry(entries: list[dict[str, Any]], actor_id: str) -> dict[str, Any]:
    for entry in entries:
        if entry["responder_id"] == actor_id:
            return entry
    online_with_dist = [e for e in entries if e.get("online") and e.get("distance_m") is not None]
    if online_with_dist:
        return min(online_with_dist, key=lambda e: float(e["distance_m"]))
    return entries[0]


def _telemetry_fingerprint(
    ticket_id: str, ticket: Mapping[str, Any], accepted_ids: list[str], actor_id: str, now_epoch: float
) -> tuple[Any, ...]:
    svc = presence_service.presence_service
    pos_bits: list[tuple[Any, ...]] = []
    for rid in accepted_ids:
        raw = svc.get_raw_entry(rid)
        if raw is None:
            pos_bits.append((rid, False))
        else:
            on = bool(
                raw.get("is_online") and (now_epoch - float(raw.get("updated_epoch", 0.0))) <= RESPONDER_LIVE_TTL_S
            )
            pos_bits.append(
                (
                    rid,
                    on,
                    raw.get("latitude"),
                    raw.get("longitude"),
                    round(float(raw.get("updated_epoch") or 0.0), 2),
                    raw.get("device_id"),
                )
            )
    viewer_role = actor_id if actor_id in accepted_ids else "_viewer"
    return (ticket_id, str(ticket.get("status") or ""), viewer_role, tuple(pos_bits))


def compute_telemetry_etag(payload: Mapping[str, Any]) -> str:
    raw = f"{payload.get('incident_id')}:{payload.get('assigned')}:{payload.get('online')}:{payload.get('latitude')}:{payload.get('longitude')}:{payload.get('updated_at')}:{payload.get('responder_count')}"
    return f'W/"{hashlib.sha256(raw.encode("utf-8")).hexdigest()[:16]}"'


async def build_responder_location_payload(
    ticket_id: str,
    ticket: Mapping[str, Any],
    actor: Mapping[str, Any],
) -> dict[str, Any]:
    actor_id = str(actor.get("id") or "")
    accepted_ids = collect_accepted_responder_ids(ticket)
    reporter_ref = ticket.get("reporter_ref")
    allowed = (
        actor.get("role") == security.ADMIN_ROLE
        or (actor_id and actor_id in accepted_ids)
        or (reporter_ref and actor_id == str(reporter_ref))
    )
    if not allowed:
        raise HTTPException(status_code=403, detail="Not authorized to track responder for this incident.")

    if not accepted_ids:
        return {
            "incident_id": ticket_id,
            "assigned": False,
            "accepted_volunteer_ids": [],
            "responder_count": 0,
            "responders": [],
            "online": False,
            "latitude": None,
            "longitude": None,
            "distance_m": None,
            "eta_s": None,
            "arrived": False,
        }

    now_epoch = time.time()
    fp = await asyncio.to_thread(_telemetry_fingerprint, ticket_id, ticket, accepted_ids, actor_id, now_epoch)
    cached = _telemetry_cache.get(fp)
    if cached is not None and 0.0 <= (now_epoch - cached[0]) < _TELEMETRY_CACHE_TTL_S:
        _telemetry_cache.move_to_end(fp)
        return copy.deepcopy(cached[1])

    arrival_radius_m = float(get_settings().arrival_radius_m)
    entries = [
        await build_single_responder_entry(
            rid, ticket, now_epoch=now_epoch, ttl_s=RESPONDER_LIVE_TTL_S, arrival_radius_m=arrival_radius_m
        )
        for rid in accepted_ids
    ]
    primary = _pick_primary_entry(entries, actor_id)
    advice = compute_event_tracking_advice(
        incident_id=ticket_id,
        distance_m=primary.get("distance_m"),
        arrived=bool(primary.get("arrived")),
        speed_mps=primary.get("speed_mps"),
        pooled_device_count=int(primary.get("pooled_device_count") or 1),
        active_device_id=primary.get("device_id"),
    )
    payload = {
        **primary,
        "incident_id": ticket_id,
        "assigned": True,
        "accepted_volunteer_ids": accepted_ids,
        "responder_count": len(entries),
        "responders": entries,
        "tracking_advice": advice,
    }
    _telemetry_cache[fp] = (now_epoch, copy.deepcopy(payload))
    _telemetry_cache.move_to_end(fp)
    while len(_telemetry_cache) > _MAX_TELEMETRY_CACHE:
        _telemetry_cache.popitem(last=False)
    return payload
