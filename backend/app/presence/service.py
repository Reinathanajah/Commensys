from __future__ import annotations

import logging
import threading
import time
from typing import Any
from collections.abc import Mapping

from ..cache import canonical_fallback_store, invalidate_hot_caches
from ..persistence.storage import StateStorageError
from .device_pool import DeviceLocationPool
from .projection import (
    append_surface_only_presences,
    build_presence_entry,
    build_telemetry_snapshot,
    clear_surface,
    iso_from_epoch,
    load_restored_surfaces,
    project_active_list,
    project_nearby_candidates,
    project_presence_entry,
    project_snapshot_map,
    refresh_user_heartbeat,
    touch_surface,
)

logger = logging.getLogger(__name__)
DEFAULT_PRESENCE_TTL_S = 300.0
OFFLINE_GRACE_WINDOW_S = 3.0


class PresenceService:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._users: dict[str, dict[str, Any]] = {}
        self._surfaces: dict[str, dict[tuple[str, str], dict[str, Any]]] = {}
        self._last_broadcast_epoch: dict[str, float] = {}
        self._pool = DeviceLocationPool()
        self._store_ref: Any = None

    def bind_store(self, store: Any | None) -> None:
        with self._lock:
            self._store_ref = store
            self._users.clear()
            self._surfaces.clear()
            self._last_broadcast_epoch.clear()
            self._pool.clear()
            canonical_fallback_store.clear()
            if store is not None and hasattr(store, "load_presence"):
                try:
                    load_restored_surfaces(store.load_presence(), self._users, self._surfaces)
                except (StateStorageError, RuntimeError, OSError, ValueError, KeyError) as exc:
                    logger.warning("Failed to load presence from store: %s", exc)

    def _persist_entry(self, store: Any, entry: dict[str, Any]) -> None:
        try:
            if store is not None and hasattr(store, "upsert_presence"):
                store.upsert_presence(entry)
            canonical_fallback_store.record_live_presence(entry, ttl_s=DEFAULT_PRESENCE_TTL_S)
        except (StateStorageError, RuntimeError, OSError, ValueError):
            canonical_fallback_store.release_broadcast_cooldown(entry["user_id"])
            raise

    def update_location(
        self,
        actor: Mapping[str, Any],
        *,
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
        now = time.time()
        entry = build_presence_entry(
            actor,
            now=now,
            latitude=latitude,
            longitude=longitude,
            location_source=location_source,
            accuracy_m=accuracy_m,
            heading=heading,
            speed_mps=speed_mps,
            incident_id=incident_id,
            client_surface=client_surface,
            device_id=device_id,
            device_platform=device_platform,
        )
        with self._lock:
            out = self._pool.record_update(entry, now=now)
            touch_surface(
                self._surfaces,
                user_id=entry["user_id"],
                role=entry["role"],
                client_surface=client_surface,
                device_id=device_id,
                now=now,
            )
            winning = {
                **out.entry,
                "active_device_id": out.active_device_id,
                "pooled_device_count": out.pooled_device_count,
                "offline_at_epoch": None,
            }
            if not out.deduplicated:
                self._users[entry["user_id"]] = winning
            store = None if out.deduplicated else self._store_ref
        if not out.deduplicated:
            self._persist_entry(store, winning)
        return {
            **project_presence_entry(winning, actor),
            "deduplicated": out.deduplicated,
            "skipped_reason": out.skipped_reason,
        }

    def record_heartbeat(
        self,
        actor: Mapping[str, Any],
        *,
        client_surface: str = "flutter_app",
        device_id: str | None = None,
        device_platform: str | None = None,
        latitude: float | None = None,
        longitude: float | None = None,
        location_source: str = "network",
        accuracy_m: float | None = None,
        incident_id: str | None = None,
    ) -> dict[str, Any]:
        if latitude is not None and longitude is not None:
            return self.update_location(
                actor,
                latitude=latitude,
                longitude=longitude,
                location_source=location_source,
                accuracy_m=accuracy_m,
                incident_id=incident_id,
                client_surface=client_surface,
                device_id=device_id,
                device_platform=device_platform,
            )
        now, uid, role = time.time(), str(actor["id"]), str(actor.get("role") or "reporter")
        with self._lock:
            touch_surface(
                self._surfaces, user_id=uid, role=role, client_surface=client_surface, device_id=device_id, now=now
            )
            snap = refresh_user_heartbeat(
                self._users,
                uid,
                client_surface=client_surface,
                device_id=device_id,
                now=now,
                updated_at=iso_from_epoch(now),
            )
            if uid in self._users:
                self._users[uid]["offline_at_epoch"] = None
            summary, store = self._pool.summarize(uid, now=now), self._store_ref
        if snap is not None:
            self._persist_entry(store, snap)
        return {
            "status": "ok",
            "user_id": uid,
            "client_surface": client_surface,
            "device_id": device_id,
            "updated_at": iso_from_epoch(now),
            **summary,
        }

    def telemetry_snapshot(self, registered_user_ids: Any = ()) -> dict[str, Any]:
        with self._lock:
            return build_telemetry_snapshot(self._surfaces, self._users, registered_user_ids)

    def mark_offline(
        self,
        user_id: str,
        *,
        client_surface: str | None = None,
        device_id: str | None = None,
        explicit_logout: bool = False,
    ) -> None:
        now = time.time()
        with self._lock:
            all_gone = clear_surface(self._surfaces, user_id, client_surface=client_surface, device_id=device_id)
            fallback_entry = self._pool.mark_device_offline(user_id, client_surface=client_surface, device_id=device_id)
            if fallback_entry is not None and not all_gone:
                self._users[user_id] = fallback_entry
            elif (existing := self._users.get(user_id)) is not None and all_gone:
                existing["is_online"] = False
                existing["offline_at_epoch"] = None if explicit_logout else now
            store = self._store_ref if all_gone else None
        if all_gone:
            canonical_fallback_store.remove_live_presence(user_id)
        if store is not None and hasattr(store, "set_presence_offline"):
            store.set_presence_offline(user_id)

    def bind_event_device(self, user_id: str, incident_id: str, *, device_id: str | None = None) -> None:
        with self._lock:
            self._pool.bind_incident(user_id, incident_id, device_id=device_id)

    def unbind_event(self, user_id: str, incident_id: str) -> None:
        with self._lock:
            self._pool.unbind_incident(user_id, incident_id)

    def pool_summary(self, user_id: str) -> dict[str, Any]:
        with self._lock:
            return self._pool.summarize(user_id)

    def update_user_metadata(self, user_id: str, **fields: Any) -> None:
        allowed = (
            "display_name",
            "role",
            "phone",
            "bio",
            "linkedin",
            "instagram",
            "facebook",
            "avatar_data",
            "avatar_color",
            "profession",
            "interest_text",
        )
        with self._lock:
            if (existing := self._users.get(user_id)) is None:
                invalidate_hot_caches()
                return
            for key in allowed:
                if key in fields and (fields[key] is not None or key == "avatar_data"):
                    existing[key] = fields[key]
            snapshot, store = dict(existing), self._store_ref
        self._persist_entry(store, snapshot)
        invalidate_hot_caches()

    def should_broadcast(self, user_id: str, *, cooldown_s: float = 3.0) -> bool:
        now = time.time()
        with self._lock:
            if now - self._last_broadcast_epoch.get(user_id, 0.0) < cooldown_s:
                return False
            if not canonical_fallback_store.acquire_broadcast_cooldown(user_id, cooldown_s=cooldown_s):
                return False
            self._last_broadcast_epoch[user_id] = now
            return True

    def get_raw_entry(self, user_id: str) -> dict[str, Any] | None:
        with self._lock:
            row = self._users.get(user_id)
            return dict(row) if row is not None else None

    def sync_user_from_store(self, user_id: str) -> None:
        with self._lock:
            store = self._store_ref
        if not user_id or store is None or not hasattr(store, "load_presence_by_user"):
            return
        if (row := store.load_presence_by_user(user_id)) is not None:
            with self._lock:
                self._users[user_id] = row

    def remove_user(self, user_id: str) -> None:
        with self._lock:
            self._users.pop(user_id, None)
            self._surfaces.pop(user_id, None)
            self._last_broadcast_epoch.pop(user_id, None)
            self._pool.remove_user(user_id)
        canonical_fallback_store.remove_live_presence(user_id)

    def _resolved_rows(self, ttl_s: float) -> tuple[list[dict[str, Any]], float]:
        cutoff = time.time() - ttl_s
        with self._lock:
            local_rows = [dict(row) for row in self._users.values()]
            surfaces_snap = {k: {sk: dict(sv) for sk, sv in v.items()} for k, v in self._surfaces.items()}
        return append_surface_only_presences(
            surfaces_snap,
            canonical_fallback_store.resolve_active_presences(local_rows, cutoff_epoch=cutoff, ttl_s=ttl_s),
        ), cutoff

    def snapshot_by_user_id(
        self, viewer: Mapping[str, Any], *, ttl_s: float = DEFAULT_PRESENCE_TTL_S
    ) -> dict[str, dict[str, Any]]:
        rows, cutoff = self._resolved_rows(ttl_s)
        return project_snapshot_map(rows, viewer, cutoff=cutoff)

    def list_active_users(
        self, viewer: Mapping[str, Any], *, ttl_s: float = DEFAULT_PRESENCE_TTL_S
    ) -> list[dict[str, Any]]:
        rows, cutoff = self._resolved_rows(ttl_s)
        return project_active_list(rows, viewer, cutoff=cutoff)

    def list_online_users_with_grace(
        self,
        viewer: Mapping[str, Any],
        *,
        grace_s: float = OFFLINE_GRACE_WINDOW_S,
        ttl_s: float = DEFAULT_PRESENCE_TTL_S,
    ) -> list[dict[str, Any]]:
        now = time.time()
        rows, cutoff = self._resolved_rows(ttl_s)
        active = project_active_list(rows, viewer, cutoff=cutoff)
        seen = {str(item.get("user_id") or "") for item in active}
        if grace_s <= 0.0:
            return active
        with self._lock:
            grace_rows = [
                dict(row)
                for uid, row in self._users.items()
                if uid not in seen
                and not row.get("is_online")
                and isinstance(row.get("offline_at_epoch"), (int, float))
                and (now - float(row["offline_at_epoch"])) <= grace_s
                and float(row.get("updated_epoch") or 0.0) >= cutoff
            ]
        for row in grace_rows:
            projected = project_presence_entry(row, viewer)
            projected["is_online"] = True
            projected["online_via_grace"] = True
            active.append(projected)
        return active

    def find_nearby_users(
        self,
        viewer: Mapping[str, Any],
        *,
        latitude: float,
        longitude: float,
        radius_m: float = 5000.0,
        role: str | None = None,
    ) -> list[dict[str, Any]]:
        rows, _ = self._resolved_rows(DEFAULT_PRESENCE_TTL_S)
        return project_nearby_candidates(
            canonical_fallback_store.find_nearby_user_ids(longitude, latitude, radius_m=radius_m),
            {str(r["user_id"]): r for r in rows},
            viewer,
            role=role,
        )


presence_service = PresenceService()
