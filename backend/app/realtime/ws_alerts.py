"""Hardened /ws/alerts & /ws/cad ingress plus cross-worker WebSocket subscriber presence."""

from __future__ import annotations

import json
import logging
import time
from typing import Any
from collections.abc import Callable, Iterable, Mapping

from fastapi import HTTPException, WebSocket, WebSocketDisconnect
from fastapi.concurrency import run_in_threadpool

from ..cache import canonical_fallback_store, redis_client, safe_redis_call
from ..cache.invariants import ACTIVE_WINDOW_S
from ..config import get_settings
from ..incident_workflow import now_iso
from ..persistence.storage import StateStorageError
from ..security_guard.client_resolver import (
    _is_trusted_proxy_peer,
    clean_ip_string,
    is_loopback_ip,
    resolve_client_ip,
)
from .broadcaster import SubscriberMeta, parse_coord_pair

_LOGGER = logging.getLogger("commencys.ws_alerts")
WS_WORKERS_KEY = "commencys:ws:workers"
_RESPONDER_ROLES = frozenset({"volunteer", "responder"})
_WORKER_TTL_S = 45.0


def _remote_redis_active() -> bool:
    if getattr(redis_client, "_force_memory", False) or redis_client.using_fallback:
        return False
    return bool(redis_client.transport and redis_client.transport.is_configured)


def sync_worker_ws_presence(has_local: bool, *, worker_id: str) -> None:
    """Publish or clear this worker's active WebSocket listener lease in Redis."""
    if not _remote_redis_active():
        return
    if has_local:
        safe_redis_call(lambda: redis_client.zadd(WS_WORKERS_KEY, time.time() + _WORKER_TTL_S, worker_id), lambda: 0)
    else:
        safe_redis_call(lambda: redis_client.zrem(WS_WORKERS_KEY, worker_id), lambda: 0)


def has_remote_ws_workers() -> bool:
    """Return True if any worker in the cluster holds an unexpired WS subscriber lease."""
    if not _remote_redis_active():
        return False
    now = time.time()
    safe_redis_call(lambda: redis_client.zremrangebyscore(WS_WORKERS_KEY, "-inf", now), lambda: 0)
    active = safe_redis_call(lambda: redis_client.zrangebyscore(WS_WORKERS_KEY, now, "+inf"), list)
    return bool(active)


def _is_fresh_online_responder(row: Mapping[str, Any], *, cutoff: float) -> bool:
    return (
        bool(row.get("is_online", True))
        and str(row.get("role") or "").lower() in _RESPONDER_ROLES
        and float(row.get("updated_epoch") or 0.0) >= cutoff
    )


def has_active_cluster_responders(rt: Any = None) -> bool:
    """Detect active online responders via in-memory presence, Redis active_users, or Postgres."""
    from .. import presence_service

    cutoff = time.time() - ACTIVE_WINDOW_S
    svc = presence_service.presence_service
    with svc._lock:
        if any(_is_fresh_online_responder(row, cutoff=cutoff) for row in svc._users.values()):
            return True
    if _remote_redis_active():
        active_ids = safe_redis_call(lambda: redis_client.zrangebyscore("active_users", cutoff * 1000, "+inf"), list)
        if active_ids:
            with canonical_fallback_store._lock:
                for uid in active_ids:
                    row = canonical_fallback_store._presences.get(str(uid))
                    if row is None or _is_fresh_online_responder(row, cutoff=cutoff):
                        return True
    store_ref = getattr(svc, "_store_ref", None)
    if store_ref is None and rt is not None and hasattr(rt, "ensure_store"):
        store_ref = rt.ensure_store()
    if (
        get_settings().resolved_state_backend == "postgres"
        and store_ref is not None
        and hasattr(store_ref, "load_presence")
    ):
        try:
            return any(_is_fresh_online_responder(row, cutoff=cutoff) for row in store_ref.load_presence())
        except (StateStorageError, RuntimeError, OSError, ValueError) as exc:
            _LOGGER.debug("Cluster responder presence probe skipped: %s", type(exc).__name__)
    return False


async def can_reach_cluster_subscribers(rt: Any, *, pubsub_enabled: bool) -> bool:
    """Determine if any local/remote WS subscriber or active cluster responder can receive SOS."""
    if await rt.broadcaster.has_any_subscribers():
        return True
    if pubsub_enabled:
        return True
    return await run_in_threadpool(has_active_cluster_responders, rt)


async def handle_alerts_websocket(
    websocket: WebSocket,
    *,
    broadcaster: Any,
    allowed_origins: Iterable[str],
    is_allowed_origin: Callable[[str, Iterable[str]], bool],
    on_origin_rejected: Callable[[], None],
    resolve_actor: Callable[[str | None], Mapping[str, Any] | None],
    require_auth: bool = False,
    required_roles: Iterable[str] | None = None,
) -> None:
    """Serve hardened /ws/alerts & /ws/cad streams with origin check, token enforcement, and spatial meta."""
    origin = websocket.headers.get("origin")
    if origin and not is_allowed_origin(origin, allowed_origins):
        on_origin_rejected()
        await websocket.close(code=1008)
        return

    settings = get_settings()
    from ..security import resolve_scoped_actor

    token_param = websocket.query_params.get("token")
    ws_scope = "ws:cad" if websocket.url.path.endswith("/cad") else "ws:alerts"
    auth_header = (
        f"Bearer {token_param.strip()}"
        if isinstance(token_param, str) and token_param.strip()
        else websocket.headers.get("authorization")
    )
    peer = clean_ip_string(websocket.client.host if websocket.client else "127.0.0.1")
    effective_peer = resolve_client_ip(websocket, trusted_proxies=settings.resolved_trusted_proxies)
    trusted_local_peer = is_loopback_ip(peer) or (
        not settings.is_production_env and _is_trusted_proxy_peer(peer, settings.resolved_trusted_proxies)
    )
    must_authenticate = require_auth or not (trusted_local_peer and is_loopback_ip(effective_peer))
    lat, lng = parse_coord_pair(websocket.query_params.get("lat"), websocket.query_params.get("lng"))
    surface = (websocket.query_params.get("surface") or "").strip() or None

    def _authenticate_ws() -> tuple[bool, Mapping[str, Any] | None, str | None, str | None]:
        resolved: Mapping[str, Any] | None = resolve_scoped_actor(token_param, expected_scopes=(ws_scope,))
        if resolved is None and isinstance(auth_header, str) and auth_header.strip():
            try:
                resolved = resolve_actor(auth_header)
            except HTTPException:
                return False, None, None, None
            if resolved is None:
                return False, None, None, None
        elif resolved is None and must_authenticate:
            return False, None, None, None
        if required_roles and (resolved is None or str(resolved.get("role") or "") not in set(required_roles)):
            return False, None, None, None
        uid = str(resolved["id"]) if resolved and resolved.get("id") else None
        role = str(resolved.get("role") or "") if resolved else None
        if uid is None and surface == "admin_web" and not must_authenticate and not settings.is_production_env:
            from ..auth import service as auth_service

            admins = auth_service.auth_service.list_users(role="admin")
            if admins and admins[0].get("id"):
                uid, role = str(admins[0]["id"]), "admin"
        return True, resolved, uid, role

    auth_ok, actor, uid, role = await run_in_threadpool(_authenticate_ws)
    if not auth_ok:
        await websocket.close(code=1008)
        return
    meta = SubscriberMeta(user_id=uid, role=role, latitude=lat, longitude=lng, surface=surface)
    await websocket.accept()
    try:
        await websocket.send_json({"type": "hello", "service": "commencys-mvp"})
        await broadcaster.register(websocket, meta=meta)
        if settings.broadcast_strict_location and actor is not None and (lat is None or lng is None):
            await websocket.send_json({"type": "presence.location_required", "radius_m": settings.broadcast_radius_m})
        while True:
            raw = await websocket.receive_text()
            try:
                payload = json.loads(raw)
            except (TypeError, ValueError):
                continue
            if isinstance(payload, dict) and payload.get("type") == "ping":
                await websocket.send_json({"type": "pong", "ts": now_iso()})
    except WebSocketDisconnect:
        pass
    except (RuntimeError, OSError, TimeoutError, ValueError) as exc:
        _LOGGER.warning("WebSocket stream terminated unexpectedly: %s", type(exc).__name__)
    finally:
        await broadcaster.unregister(websocket)
