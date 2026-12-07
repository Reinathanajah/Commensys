from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException, Query
from fastapi.concurrency import run_in_threadpool

from ... import auth_service, presence_service, security, security_guards
from ...cache import canonical_fallback_store
from ...config import get_settings
from ...presence.event_binding import execute_heartbeat_sync, execute_location_update_sync
from ...schemas import PresenceHeartbeatRequest, PresenceLocationRequest
from ..runtime import get_router_runtime

router = APIRouter(tags=["presence"])


def _telemetry_payload() -> dict[str, Any]:
    return presence_service.presence_service.telemetry_snapshot(auth_service.auth_service.list_user_ids())


def _enforce_presence_source(location_source: str) -> None:
    if location_source == "simulated" and get_settings().is_production_env:
        raise HTTPException(status_code=403, detail="Simulated presence telemetry is forbidden in production.")


def _enforce_presence_rate(actor_id: str, client_surface: str, device_id: str | None) -> None:
    dev = (device_id or f"{client_surface}:default").strip()
    decision = security_guards.rate_limiter.check(
        bucket="presence_ingest",
        identity=f"{actor_id}:{dev}",
        max_requests=30,
        window_seconds=10,
    )
    if not decision.allowed:
        raise HTTPException(
            status_code=429,
            detail="Terlalu banyak pembaruan lokasi dalam waktu singkat.",
            headers={"Retry-After": str(decision.retry_after)},
        )


async def _sync_ws_presence_radius(rt: Any, actor_id: str, lat: float | None, lng: float | None) -> None:
    if lat is None or lng is None or not hasattr(rt.broadcaster, "update_meta"):
        return
    await rt.broadcaster.update_meta(actor_id, latitude=lat, longitude=lng)
    await rt.broadcaster.send({"type": "queue.refresh", "reason": "presence_updated", "target_user_id": actor_id})


@router.post("/api/presence/location")
async def update_presence_location(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _run() -> tuple[dict[str, Any], bool, str | None, dict[str, Any] | None, Any, bool, dict[str, Any] | None]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        payload = rt.validate(PresenceLocationRequest, body)
        _enforce_presence_source(payload.location_source)
        _enforce_presence_rate(str(actor["id"]), payload.client_surface, payload.device_id)
        projected, dedup, eff_id, arrival_frame = execute_location_update_sync(
            rt, actor, payload, presence_service.presence_service, float(get_settings().arrival_radius_m)
        )
        do_bcast = (not dedup) and presence_service.presence_service.should_broadcast(str(projected["user_id"]))
        telem = _telemetry_payload() if do_bcast else None
        return projected, dedup, eff_id, arrival_frame, payload, do_bcast, telem

    projected, dedup, effective_inc_id, arrival_frame, payload, do_bcast, telem = await run_in_threadpool(_run)
    actor_id = str(projected["user_id"])
    if not dedup:
        await _sync_ws_presence_radius(rt, actor_id, projected.get("latitude"), projected.get("longitude"))
        if do_bcast and telem is not None:
            await rt.broadcaster.send(
                {
                    "type": "presence.updated",
                    "user_id": projected["user_id"],
                    "role": projected["role"],
                    "client_surface": payload.client_surface,
                    "device_id": projected.get("active_device_id"),
                    "pooled_device_count": projected.get("pooled_device_count"),
                    "incident_id": effective_inc_id,
                }
            )
            await rt.broadcaster.send({"type": "telemetry.presence_updated", **telem})
        if arrival_frame is not None:
            await rt.broadcaster.send(arrival_frame)
    return projected


@router.post("/api/presence/heartbeat")
async def presence_heartbeat(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _run() -> tuple[dict[str, Any], dict[str, Any] | None]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        payload = rt.validate(PresenceHeartbeatRequest, body or {})
        _enforce_presence_source(payload.location_source)
        _enforce_presence_rate(str(actor["id"]), payload.client_surface, payload.device_id)
        result, _ = execute_heartbeat_sync(
            rt, actor, payload, presence_service.presence_service, float(get_settings().arrival_radius_m)
        )
        telem = None if result.get("deduplicated") else _telemetry_payload()
        return result, telem

    result, telem = await run_in_threadpool(_run)
    actor_id = str(result["user_id"])
    if not result.get("deduplicated"):
        await _sync_ws_presence_radius(rt, actor_id, result.get("latitude"), result.get("longitude"))
        await rt.broadcaster.send({"type": "telemetry.presence_updated", **(telem or {})})
    return result


@router.post("/api/presence/offline")
async def mark_presence_offline(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    surf, dev = (body or {}).get("client_surface"), (body or {}).get("device_id")
    explicit_logout = bool((body or {}).get("explicit_logout", False))

    def _run() -> tuple[str, dict[str, Any]]:
        rt.ensure_store()
        uid = str(security.require_authenticated_actor(authorization)["id"])
        presence_service.presence_service.mark_offline(
            uid, client_surface=surf, device_id=dev, explicit_logout=explicit_logout
        )
        return uid, _telemetry_payload()

    uid, telem = await run_in_threadpool(_run)
    await rt.broadcaster.send({"type": "presence.offline", "user_id": uid, "client_surface": surf})
    await rt.broadcaster.send({"type": "telemetry.presence_updated", **telem})
    return {"status": "offline", "user_id": uid}


@router.get("/api/presence/users")
async def list_presence_users(
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> list[dict[str, Any]]:
    def _run() -> list[dict[str, Any]]:
        get_router_runtime().ensure_store()
        actor = security.require_authenticated_actor(authorization)
        aid, is_adm = str(actor["id"]), actor.get("role") == security.ADMIN_ROLE
        return [
            u
            for u in presence_service.presence_service.list_active_users(actor)
            if is_adm
            or str(u.get("user_id") or "") == aid
            or not canonical_fallback_store.is_blocked_pair(aid, str(u.get("user_id") or ""))
        ]

    return await run_in_threadpool(_run)


@router.get("/api/presence/nearby")
async def list_nearby_presence_users(
    latitude: float = Query(..., ge=-90.0, le=90.0),
    longitude: float = Query(..., ge=-180.0, le=180.0),
    radius_m: float = Query(5000.0, ge=50.0, le=50000.0),
    role: str | None = Query(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> list[dict[str, Any]]:
    def _run() -> list[dict[str, Any]]:
        get_router_runtime().ensure_store()
        actor = security.require_authenticated_actor(authorization)
        aid, is_adm = str(actor["id"]), actor.get("role") == security.ADMIN_ROLE
        return [
            u
            for u in presence_service.presence_service.find_nearby_users(
                actor, latitude=latitude, longitude=longitude, radius_m=radius_m, role=role
            )
            if is_adm
            or str(u.get("user_id") or "") == aid
            or not canonical_fallback_store.is_blocked_pair(aid, str(u.get("user_id") or ""))
        ]

    return await run_in_threadpool(_run)


@router.get("/api/telemetry/presence")
async def get_presence_telemetry(
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _run() -> dict[str, Any]:
        rt.ensure_store()
        rt.require_verified_admin(authorization)
        return _telemetry_payload()

    return await run_in_threadpool(_run)
