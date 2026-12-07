"""Integration between multi-device location pool, anti-flood guard, and active emergency events."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException

from ..cache import redis_client, safe_redis_call
from ..incident_workflow import STATUS_ACCEPTED
from ..realtime import volunteer_queue
from ..routing.geo import haversine_m

_ARRIVED_NOTIFIED: set[tuple[str, str]] = set()
_ARRIVED_KEY_PREFIX = "arrival:notified:"
_ARRIVED_TTL_S = 86400


def clear_arrival_milestones(ticket_id: str | None = None) -> None:
    if not ticket_id:
        _ARRIVED_NOTIFIED.clear()
        keys = safe_redis_call(lambda: redis_client.keys(f"{_ARRIVED_KEY_PREFIX}*"), list)
        if keys:
            safe_redis_call(lambda: redis_client.delete(*keys), lambda: 0)
        return
    for pair in [p for p in _ARRIVED_NOTIFIED if p[0] == ticket_id]:
        _ARRIVED_NOTIFIED.discard(pair)
    keys = safe_redis_call(lambda: redis_client.keys(f"{_ARRIVED_KEY_PREFIX}{ticket_id}:*"), list)
    if keys:
        safe_redis_call(lambda: redis_client.delete(*keys), lambda: 0)


def compute_event_tracking_advice(
    *,
    incident_id: str | None,
    distance_m: float | None,
    arrived: bool,
    speed_mps: float | None,
    pooled_device_count: int,
    active_device_id: str | None,
) -> dict[str, Any]:
    """Derive adaptive server-driven polling cadence anchored to event distance and motion."""
    if not incident_id:
        mode, next_s, min_m, hb_s = "idle", 25, 10.0, 30
    elif arrived:
        mode, next_s, min_m, hb_s = "arrived", 15, 8.0, 20
    else:
        spd = float(speed_mps or 0.0)
        if (distance_m is not None and distance_m <= 300.0) or spd >= 2.0:
            mode, next_s, min_m, hb_s = "active_approach", 4, 4.0, 12
        elif spd >= 0.8 or distance_m is None:
            mode, next_s, min_m, hb_s = "en_route", 6, 6.0, 15
        else:
            mode, next_s, min_m, hb_s = "stationary", 12, 8.0, 18
    return {
        "incident_id": incident_id,
        "active_event_bound": bool(incident_id),
        "tracking_mode": mode,
        "next_poll_after_s": next_s,
        "heartbeat_interval_s": hb_s,
        "min_distance_m": min_m,
        "arrived": bool(arrived),
        "distance_to_event_m": round(float(distance_m), 2) if distance_m is not None else None,
        "pooled_device_count": int(pooled_device_count),
        "active_device_id": active_device_id,
    }


def find_active_event_for_actor(rt: Any, actor_id: str) -> dict[str, Any] | None:
    """Resolve the single unresolved accepted incident currently held by actor_id."""
    for row in (getattr(rt, "store_map", None) or {}).values():
        if (
            isinstance(row, Mapping)
            and row.get("status") == STATUS_ACCEPTED
            and not row.get("purged_by_admin")
            and not row.get("deduplicated_into")
            and actor_id in volunteer_queue.accepted_volunteer_ids(row)
        ):
            return dict(row)
    return None


def resolve_target_event(
    rt: Any, *, actor_id: str, explicit_incident_id: str | None
) -> tuple[str | None, Mapping[str, Any] | None]:
    """Validate explicit incident_id or auto-bind actor's currently active accepted ticket."""
    if explicit_incident_id:
        ticket = rt.get_incident(explicit_incident_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        return explicit_incident_id, ticket
    active = find_active_event_for_actor(rt, actor_id)
    return (str(active["id"]), active) if active is not None else (None, None)


def enrich_location_event_state(
    *,
    projected: dict[str, Any],
    ticket: Mapping[str, Any] | None,
    effective_incident_id: str | None,
    actor_id: str,
    speed_mps: float | None,
    arrival_radius_m: float,
    deduplicated: bool,
) -> dict[str, Any] | None:
    """Compute distance/arrival progress against active event & invalidate telemetry cache on delta."""
    dist_m: float | None = None
    arrived, arrival_event = False, None
    lat, lng = projected.get("latitude"), projected.get("longitude")
    is_accepted = bool(
        ticket
        and ticket.get("status") == STATUS_ACCEPTED
        and actor_id in volunteer_queue.accepted_volunteer_ids(ticket)
    )
    if ticket is not None and lat is not None and lng is not None:
        t_lat, t_lng = ticket.get("latitude"), ticket.get("longitude")
        if t_lat is not None and t_lng is not None:
            dist_m = round(haversine_m(float(lat), float(lng), float(t_lat), float(t_lng)), 2)
            arrived = dist_m <= float(arrival_radius_m)
    if effective_incident_id and not deduplicated:
        from ..routing.responder_telemetry import invalidate_responder_telemetry

        invalidate_responder_telemetry(effective_incident_id)
        if is_accepted and arrived and (effective_incident_id, actor_id) not in _ARRIVED_NOTIFIED:
            _ARRIVED_NOTIFIED.add((effective_incident_id, actor_id))
            arr_key = f"{_ARRIVED_KEY_PREFIX}{effective_incident_id}:{actor_id}"
            claimed = safe_redis_call(lambda: redis_client.set(arr_key, "1", ex=_ARRIVED_TTL_S, nx=True), lambda: "OK")
            if claimed == "OK":
                arrival_event = {
                    "type": "incident.responder_arrived",
                    "incident_id": effective_incident_id,
                    "volunteer_id": actor_id,
                    "device_id": projected.get("active_device_id") or projected.get("device_id"),
                }
    advice = compute_event_tracking_advice(
        incident_id=effective_incident_id,
        distance_m=dist_m,
        arrived=arrived,
        speed_mps=speed_mps,
        pooled_device_count=int(projected.get("pooled_device_count") or 1),
        active_device_id=projected.get("active_device_id") or projected.get("device_id"),
    )
    projected["incident_id"], projected["next_poll_after_s"], projected["tracking_advice"] = (
        effective_incident_id,
        advice["next_poll_after_s"],
        advice,
    )
    return arrival_event


def execute_location_update_sync(
    rt: Any, actor: Mapping[str, Any], payload: Any, presence_svc: Any, arrival_radius_m: float
) -> tuple[dict[str, Any], bool, str | None, dict[str, Any] | None]:
    rt.ensure_store()
    actor_id = str(actor["id"])
    effective_inc_id, ticket = resolve_target_event(rt, actor_id=actor_id, explicit_incident_id=payload.incident_id)
    projected = presence_svc.update_location(
        actor,
        latitude=payload.latitude,
        longitude=payload.longitude,
        location_source=payload.location_source,
        accuracy_m=payload.accuracy_m,
        heading=payload.heading,
        speed_mps=payload.speed_mps,
        incident_id=effective_inc_id,
        client_surface=payload.client_surface,
        device_id=payload.device_id,
        device_platform=payload.device_platform,
    )
    dedup = bool(projected.get("deduplicated"))
    arrival_frame = enrich_location_event_state(
        projected=projected,
        ticket=ticket,
        effective_incident_id=effective_inc_id,
        actor_id=actor_id,
        speed_mps=payload.speed_mps,
        arrival_radius_m=float(arrival_radius_m),
        deduplicated=dedup,
    )
    return projected, dedup, effective_inc_id, arrival_frame


def execute_heartbeat_sync(
    rt: Any, actor: Mapping[str, Any], payload: Any, presence_svc: Any, arrival_radius_m: float
) -> tuple[dict[str, Any], str | None]:
    rt.ensure_store()
    actor_id = str(actor["id"])
    effective_inc_id, ticket = resolve_target_event(rt, actor_id=actor_id, explicit_incident_id=payload.incident_id)
    result = presence_svc.record_heartbeat(
        actor,
        client_surface=payload.client_surface,
        device_id=payload.device_id,
        device_platform=payload.device_platform,
        latitude=payload.latitude,
        longitude=payload.longitude,
        location_source=payload.location_source,
        accuracy_m=payload.accuracy_m,
        incident_id=effective_inc_id,
    )
    enrich_location_event_state(
        projected=result,
        ticket=ticket,
        effective_incident_id=effective_inc_id,
        actor_id=actor_id,
        speed_mps=None,
        arrival_radius_m=float(arrival_radius_m),
        deduplicated=bool(result.get("deduplicated")),
    )
    return result, effective_inc_id
