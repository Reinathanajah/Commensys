"""Async WebSocket broadcaster, 5 km spatial radius scoping, and coordinate-leak protection."""

from __future__ import annotations

import asyncio
from contextlib import suppress
from dataclasses import dataclass
import logging
import time
from typing import Any
from collections.abc import Awaitable, Callable, Mapping

from fastapi import WebSocket, WebSocketDisconnect
from fastapi.concurrency import run_in_threadpool

from backend.app.routing.geo import haversine_m

from ..cache.transport import RedisTransportError
from ..persistence.storage import StateStorageError

from .redis_fanout import WORKER_ID

_LOGGER = logging.getLogger("commencys.realtime.broadcaster")


def _sync_ws_presence(has_local: bool, *, worker_id: str) -> None:
    from .ws_alerts import sync_worker_ws_presence

    sync_worker_ws_presence(has_local, worker_id=worker_id)


def _has_remote_workers() -> bool:
    from .ws_alerts import has_remote_ws_workers

    return has_remote_ws_workers()


_FORBIDDEN_WS_COORD_KEYS = frozenset({"latitude", "longitude", "approx_latitude", "approx_longitude"})


@dataclass(frozen=True)
class SubscriberMeta:
    """Metadata bound to an active /ws/alerts or /ws/cad socket."""

    user_id: str | None = None
    role: str | None = None
    latitude: float | None = None
    longitude: float | None = None
    surface: str | None = None


def parse_coord_pair(raw_lat: Any, raw_lng: Any) -> tuple[float | None, float | None]:
    """Parse optional lat/lng bounds cleanly, returning (None, None) if invalid."""
    if raw_lat is None or raw_lng is None:
        return None, None
    try:
        lat, lng = float(raw_lat), float(raw_lng)
    except (TypeError, ValueError):
        return None, None
    if -90.0 <= lat <= 90.0 and -180.0 <= lng <= 180.0:
        return lat, lng
    return None, None


def build_ws_scope(ticket: Mapping[str, Any], *, radius_m: float = 5000.0) -> dict[str, Any]:
    """Build internal spatial routing envelope (stripped prior to client JSON send)."""
    lat, lng = parse_coord_pair(ticket.get("latitude"), ticket.get("longitude"))
    return {
        "center_lat": lat,
        "center_lng": lng,
        "radius_m": float(radius_m),
        "reporter_ref": ticket.get("reporter_ref"),
        "offered_to": ticket.get("offered_to"),
        "offered_to_list": list(ticket.get("offered_to_list") or ()),
        "accepted_by": ticket.get("accepted_by"),
        "accepted_volunteer_ids": list(ticket.get("accepted_volunteer_ids") or ()),
    }


def _strip_coords(value: Any) -> Any:
    if isinstance(value, dict):
        return {
            k: _strip_coords(v)
            for k, v in value.items()
            if k not in _FORBIDDEN_WS_COORD_KEYS and k not in {"_scope", "_match_context"}
        }
    if isinstance(value, list):
        return [_strip_coords(item) for item in value]
    return value


def strip_internal_ws_scope(frame: Mapping[str, Any]) -> dict[str, Any]:
    """Return a clean client-safe copy of a WS frame without _scope or coordinates."""
    return _strip_coords(dict(frame))


def should_deliver_ws_frame(
    frame: Mapping[str, Any],
    meta: SubscriberMeta,
    *,
    presence_lookup: Callable[[str], Mapping[str, Any] | None] | None = None,
    default_radius_m: float = 5000.0,
    strict_location: bool = False,
) -> bool:
    """Decide whether a WebSocket subscriber should receive a given WS frame."""
    target_uid = frame.get("target_user_id")
    if isinstance(target_uid, str) and target_uid:
        return meta.user_id == target_uid
    scope = frame.get("_scope")
    if not isinstance(scope, Mapping):
        return True
    if str(meta.role or "").lower() == "admin":
        return True
    exempt_ids = {
        str(v)
        for v in (
            scope.get("reporter_ref"),
            scope.get("offered_to"),
            scope.get("accepted_by"),
            *(scope.get("offered_to_list") or ()),
            *(scope.get("accepted_volunteer_ids") or ()),
            *(scope.get("revoked_volunteer_ids") or ()),
        )
        if v
    }
    if meta.user_id and meta.user_id in exempt_ids:
        return True
    c_lat, c_lng = parse_coord_pair(scope.get("center_lat"), scope.get("center_lng"))
    if c_lat is None or c_lng is None:
        return True
    sub_lat, sub_lng = meta.latitude, meta.longitude
    if (sub_lat is None or sub_lng is None) and meta.user_id and presence_lookup is not None:
        entry = presence_lookup(meta.user_id)
        if isinstance(entry, Mapping):
            age_s = time.time() - float(entry.get("updated_epoch") or 0.0)
            if age_s <= 300.0:
                sub_lat, sub_lng = parse_coord_pair(entry.get("latitude"), entry.get("longitude"))
    if sub_lat is None or sub_lng is None:
        return not strict_location
    radius = float(scope.get("radius_m") or default_radius_m or 5000.0)
    return haversine_m(c_lat, c_lng, sub_lat, sub_lng) <= radius


class IncidentBroadcaster:
    """In-process WebSocket fanout registry with pluggable remote publish hook and spatial scoping."""

    def __init__(
        self, *, on_publish: Callable[[dict[str, Any]], Awaitable[None]] | None = None, worker_id: str = WORKER_ID
    ) -> None:
        self._connections: dict[WebSocket, SubscriberMeta] = {}
        self._lock = asyncio.Lock()
        self._on_publish, self._worker_id = on_publish, worker_id

    def set_publish_hook(self, hook: Callable[[dict[str, Any]], Awaitable[None]] | None) -> None:
        self._on_publish = hook

    async def register(self, websocket: WebSocket, *, meta: SubscriberMeta | None = None) -> None:
        async with self._lock:
            was_empty = not self._connections
            self._connections[websocket] = meta or SubscriberMeta()
        if was_empty:
            await run_in_threadpool(_sync_ws_presence, True, worker_id=self._worker_id)

    async def update_meta(self, user_id: str, *, latitude: float, longitude: float) -> int:
        updated = 0
        async with self._lock:
            for ws, meta in list(self._connections.items()):
                if meta.user_id == user_id:
                    self._connections[ws] = SubscriberMeta(
                        user_id=meta.user_id,
                        role=meta.role,
                        latitude=latitude,
                        longitude=longitude,
                        surface=meta.surface,
                    )
                    updated += 1
        return updated

    async def unregister(self, websocket: WebSocket) -> None:
        await self._unregister_many([websocket])

    async def _unregister_many(self, websockets: list[WebSocket]) -> None:
        if not websockets:
            return
        async with self._lock:
            for ws in websockets:
                self._connections.pop(ws, None)
            now_empty = not self._connections
        if now_empty:
            await run_in_threadpool(_sync_ws_presence, False, worker_id=self._worker_id)

    async def has_subscribers(self) -> bool:
        async with self._lock:
            return bool(self._connections)

    def active_connection_count(self) -> int:
        return len(self._connections)

    async def close_all(self, *, code: int = 1012, reason: str = "Service restart") -> int:
        async with self._lock:
            sockets = list(self._connections.keys())
            self._connections.clear()
        if not sockets:
            return 0
        await run_in_threadpool(_sync_ws_presence, False, worker_id=self._worker_id)

        async def _close_one(ws: WebSocket) -> None:
            with suppress(OSError, RuntimeError, asyncio.TimeoutError, WebSocketDisconnect):
                await asyncio.wait_for(ws.close(code=code, reason=reason), timeout=1.0)

        await asyncio.gather(*(_close_one(ws) for ws in sockets), return_exceptions=True)
        return len(sockets)

    async def has_any_subscribers(self) -> bool:
        if await self.has_subscribers():
            return True
        return await run_in_threadpool(_has_remote_workers)

    async def refresh_worker_presence(self) -> None:
        if await self.has_subscribers():
            await run_in_threadpool(_sync_ws_presence, True, worker_id=self._worker_id)

    async def send(self, frame: dict[str, Any], *, _from_remote: bool = False) -> int:
        from .. import auth_service, presence_service
        from ..cache import canonical_fallback_store
        from ..config import get_settings
        from ..matching.notification_planner import personalize_ws_frame_for_subscriber

        settings, clean_frame = get_settings(), strip_internal_ws_scope(frame)
        async with self._lock:
            targets = list(self._connections.items())
        delivered = 0
        if targets:
            rep_ref = str(
                (frame.get("_scope") or {}).get("reporter_ref")
                or (
                    (frame.get("incident") or {}).get("reporter_ref") if isinstance(frame.get("incident"), dict) else ""
                )
                or ""
            ).strip()
            raw_vol_notif = frame.get("volunteer_notification")
            vol_notif: dict[str, Any] = raw_vol_notif if isinstance(raw_vol_notif, dict) else {}
            peer_ref = str(
                vol_notif.get("volunteer_ref") or frame.get("accepted_actor_ref") or frame.get("abandoned_by") or ""
            ).strip()
            unique_uids = {m.user_id for _, m in targets if m.user_id}

            def _resolve_context() -> tuple[set[str], dict[str, Any], dict[str, Any]]:
                blocked: set[str] = set()
                if rep_ref or peer_ref:
                    for uid in unique_uids:
                        rep_hid = bool(
                            rep_ref and uid != rep_ref and canonical_fallback_store.is_muted_user(uid, rep_ref)
                        )
                        peer_hid = bool(
                            peer_ref and uid != peer_ref and canonical_fallback_store.is_muted_user(uid, peer_ref)
                        )
                        if rep_hid or peer_hid:
                            blocked.add(uid)
                pres = {
                    uid: presence_service.presence_service.get_raw_entry(uid)
                    for uid in unique_uids
                    if uid not in blocked
                }
                profs = {
                    uid: auth_service.auth_service.get_user_with_survey(uid)
                    for uid in unique_uids
                    if uid not in blocked
                }
                return blocked, pres, profs

            blocked_uids, presence_by_uid, profiles = await run_in_threadpool(_resolve_context)
            sem, send_timeout_s = asyncio.Semaphore(64), (0.75 if len(targets) > 50 else 1.25)
            dead_sockets: list[WebSocket] = []

            async def _deliver_one(websocket: WebSocket, meta: SubscriberMeta) -> bool:
                if meta.user_id and meta.user_id in blocked_uids:
                    return False
                if not should_deliver_ws_frame(
                    frame,
                    meta,
                    presence_lookup=presence_by_uid.get,
                    default_radius_m=settings.broadcast_radius_m,
                    strict_location=settings.broadcast_strict_location,
                ):
                    return False
                prof = profiles.get(meta.user_id) if meta.user_id else None
                outbound = (
                    personalize_ws_frame_for_subscriber(clean_frame, frame, prof) if prof is not None else clean_frame
                )
                async with sem:
                    try:
                        await asyncio.wait_for(websocket.send_json(outbound), timeout=send_timeout_s)
                        return True
                    except (
                        TimeoutError,
                        OSError,
                        RuntimeError,
                        WebSocketDisconnect,
                        RedisTransportError,
                        StateStorageError,
                        ValueError,
                        TypeError,
                    ) as exc:
                        from ..runtime.observability import metrics_registry

                        metrics_registry.inc_ws_delivery_failed()
                        _LOGGER.warning("WebSocket delivery failed; unregistering socket: %s", type(exc).__name__)
                        dead_sockets.append(websocket)
                        return False

            results = await asyncio.gather(*(_deliver_one(ws, meta) for ws, meta in targets), return_exceptions=True)
            delivered = sum(1 for r in results if r is True)
            if dead_sockets:
                await self._unregister_many(dead_sockets)
        if not _from_remote and self._on_publish is not None:
            await self._on_publish(frame)
        return delivered
