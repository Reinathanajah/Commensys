"""Canonical Fallback Store coordinating Redis hot state, PostgreSQL/SQLite StateStore, and data invariants."""

from __future__ import annotations

import json
import threading
import time
from typing import Any
from collections.abc import Iterable

from .invariants import (
    ACTIVE_WINDOW_S,
    PRUNE_INTERVAL_S,
    execute_user_footprint_purge,
    resolve_union_presences,
    valid_coords,
)
from .invariants.block_pairs import (
    BLOCK_FWD,
    MUTE_FWD,
    check_blocked_pair,
    check_directed_relation,
    record_block_pair,
    record_mute_pair,
    unrecord_block_pair,
    unrecord_mute_pair,
)
from .invariants.encounters_and_event_blocks import (
    EncountersFallbackMixin,
    hydrate_encounters_and_event_blocks,
    list_event_blocks_for_blocker,
)
from .invariants.relation_sync import (
    collect_user_relations,
    hydrate_relations,
    resolve_user_timezone,
    sync_user_timezone,
)
from .memory import haversine_distance
from .redis_client import RedisClientProxy, redis_client, safe_redis_call


class CanonicalFallbackStore(EncountersFallbackMixin):
    """Kalceria-grade dual-write & complementary union read-through coordinator."""

    def __init__(self, client: RedisClientProxy = redis_client) -> None:
        self._lock = threading.RLock()
        self._client = client
        self._presences: dict[str, dict[str, Any]] = {}
        self._blocks: set[tuple[str, str]] = set()
        self._mutes: set[tuple[str, str]] = set()
        self._event_call_blocks: set[tuple[str, str, str]] = set()
        self._encounters: dict[str, dict[str, dict[str, Any]]] = {}
        self._rel_ver: dict[str, int] = {}
        self._rel_sync_at: dict[str, float] = {}
        self._tz_by_user: dict[str, tuple[int, str]] = {}
        self._store_ref: Any = None
        self._last_prune_epoch: float = 0.0

    def _maybe_prune(self, now: float, cutoff_epoch: float) -> None:
        if now - self._last_prune_epoch < PRUNE_INTERVAL_S:
            return
        self._last_prune_epoch = now
        stale = [
            uid
            for uid, row in self._presences.items()
            if not row.get("is_online", True) or float(row.get("updated_epoch") or 0.0) < cutoff_epoch
        ]
        for uid in stale:
            self._presences.pop(uid, None)

    def acquire_broadcast_cooldown(self, user_id: str, *, cooldown_s: float = 3.0) -> bool:
        px = max(100, int(float(cooldown_s) * 1000))
        return (
            safe_redis_call(lambda: self._client.set(f"live:cooldown:{user_id}", "1", px=px, nx=True), lambda: "OK")
            == "OK"
        )

    def release_broadcast_cooldown(self, user_id: str) -> None:
        safe_redis_call(lambda: self._client.delete(f"live:cooldown:{user_id}"), lambda: 0)

    def record_live_presence(self, entry: dict[str, Any], *, ttl_s: float = ACTIVE_WINDOW_S) -> None:
        if not valid_coords(entry):
            return
        uid, snap = str(entry["user_id"]), dict(entry)
        epoch_ms = int(float(snap.get("updated_epoch") or time.time()) * 1000)
        with self._lock:
            self._presences[uid] = snap
        pipe = (
            self._client.pipeline()
            .zadd("active_users", epoch_ms, uid)
            .geoadd("active_users:geo", float(snap["longitude"]), float(snap["latitude"]), uid)
            .set(f"live:user:{uid}", json.dumps(snap), ex=max(1, int(ttl_s)))
        )
        safe_redis_call(pipe.execute, list)

    def remove_local_footprint(self, user_id: str) -> None:
        uid = str(user_id)
        with self._lock:
            self._presences.pop(uid, None)
            self._blocks = {p for p in self._blocks if uid not in p}
            self._mutes = {p for p in self._mutes if uid not in p}
            self._event_call_blocks = {p for p in self._event_call_blocks if uid not in (p[0], p[1])}
            self._encounters.pop(uid, None)
            for targets in self._encounters.values():
                targets.pop(uid, None)
            self._rel_ver.pop(uid, None)
            self._tz_by_user.pop(uid, None)

    def remove_live_presence(self, user_id: str) -> None:
        uid = str(user_id)
        with self._lock:
            self._presences.pop(uid, None)
        pipe = (
            self._client.pipeline()
            .zrem("active_users", uid)
            .zrem("active_users:geo", uid)
            .delete(f"live:user:{uid}", f"live:cooldown:{uid}")
        )
        safe_redis_call(pipe.execute, list)

    def resolve_active_presences(
        self, canonical_rows: Iterable[dict[str, Any]], *, cutoff_epoch: float, ttl_s: float = ACTIVE_WINDOW_S
    ) -> list[dict[str, Any]]:
        now = time.time()
        with self._lock:
            self._maybe_prune(now, cutoff_epoch)
            fallback_rows = [dict(r) for r in self._presences.values()]
        return resolve_union_presences(
            self._client, canonical_rows, fallback_rows, cutoff_epoch=cutoff_epoch, ttl_s=ttl_s
        )

    def find_nearby_user_ids(
        self, longitude: float, latitude: float, *, radius_m: float = 5000.0
    ) -> list[tuple[str, float]]:
        hits = safe_redis_call(
            lambda: self._client.georadius("active_users:geo", float(longitude), float(latitude), float(radius_m), "m"),
            list,
        )
        if hits:
            out: list[tuple[str, float]] = []
            for item in hits:
                if isinstance(item, (list, tuple)) and len(item) >= 2:
                    out.append((str(item[0]), float(item[1])))
                elif item:
                    out.append((str(item), 0.0))
            return out
        cutoff = time.time() - ACTIVE_WINDOW_S
        with self._lock:
            local = [
                (uid, haversine_distance(latitude, longitude, float(r["latitude"]), float(r["longitude"]), "m"))
                for uid, r in self._presences.items()
                if r.get("is_online", True) and valid_coords(r) and float(r.get("updated_epoch") or 0.0) >= cutoff
            ]
        return sorted([(uid, round(d, 2)) for uid, d in local if d <= radius_m], key=lambda x: x[1])

    def bind_relations_store(self, store: Any | None) -> None:
        with self._lock:
            self._store_ref = store
            self._blocks.clear()
            self._mutes.clear()
            self._event_call_blocks.clear()
            self._encounters.clear()
            self._rel_ver.clear()
            self._rel_sync_at.clear()
            self._tz_by_user.clear()
            hydrate_relations(
                self._blocks, self._mutes, self._client, store, tz_map=self._tz_by_user, sync_at=self._rel_sync_at
            )
            hydrate_encounters_and_event_blocks(
                self._event_call_blocks, self._encounters, self._client, store, sync_at=self._rel_sync_at
            )

    def record_user_timezone(self, user_id: str, tz_offset_minutes: int, tz_name: str = "") -> tuple[int, str]:
        with self._lock:
            return sync_user_timezone(
                self._tz_by_user, self._client, self._store_ref, user_id, tz_offset_minutes, tz_name
            )

    def get_user_timezone(self, user_id: str, *, default_offset: int = 420) -> tuple[int, str]:
        with self._lock:
            return resolve_user_timezone(
                self._tz_by_user, self._client, self._store_ref, user_id, default_offset=default_offset
            )

    def record_block(self, blocker_id: str, blocked_id: str) -> int:
        with self._lock:
            return record_block_pair(
                self._blocks, self._client, blocker_id, blocked_id, store=self._store_ref, versions=self._rel_ver
            )

    def unrecord_block(self, blocker_id: str, blocked_id: str) -> int:
        with self._lock:
            return unrecord_block_pair(
                self._blocks, self._client, blocker_id, blocked_id, store=self._store_ref, versions=self._rel_ver
            )

    def record_mute(self, muter_id: str, muted_id: str) -> int:
        with self._lock:
            return record_mute_pair(
                self._mutes, self._client, muter_id, muted_id, store=self._store_ref, versions=self._rel_ver
            )

    def unrecord_mute(self, muter_id: str, muted_id: str) -> int:
        with self._lock:
            return unrecord_mute_pair(
                self._mutes, self._client, muter_id, muted_id, store=self._store_ref, versions=self._rel_ver
            )

    def is_blocked_pair(self, user_a: str, user_b: str, *, fresh: bool = False) -> bool:
        with self._lock:
            return check_blocked_pair(
                self._blocks,
                self._client,
                user_a,
                user_b,
                store=self._store_ref,
                sync_at=self._rel_sync_at,
                fresh=fresh,
            )

    def is_directed_block(self, blocker_id: str, target_id: str, *, fresh: bool = False) -> bool:
        with self._lock:
            return check_directed_relation(
                self._blocks,
                self._client,
                blocker_id,
                target_id,
                fwd=BLOCK_FWD,
                load_fn="load_user_blocks",
                store=self._store_ref,
                sync_at=self._rel_sync_at,
                fresh=fresh,
            )

    def is_muted_user(self, muter_id: str, author_id: str, *, fresh: bool = False) -> bool:
        with self._lock:
            return check_directed_relation(
                self._mutes,
                self._client,
                muter_id,
                author_id,
                fwd=MUTE_FWD,
                load_fn="load_user_mutes",
                store=self._store_ref,
                sync_at=self._rel_sync_at,
                fresh=fresh,
            )

    def get_user_relations(self, user_id: str) -> dict[str, Any]:
        with self._lock:
            snap = collect_user_relations(
                self._blocks,
                self._mutes,
                self._client,
                self._store_ref,
                self._rel_ver,
                user_id,
                sync_at=self._rel_sync_at,
            )
            snap["event_call_blocks"] = list_event_blocks_for_blocker(
                self._event_call_blocks, self._client, user_id, store=self._store_ref, sync_at=self._rel_sync_at
            )
            return snap

    def clear(self) -> None:
        from backend.app.matching.chatbox import clear_notification_watermarks

        clear_notification_watermarks()
        with self._lock:
            self._presences.clear()
            self._blocks.clear()
            self._mutes.clear()
            self._event_call_blocks.clear()
            self._encounters.clear()
            self._rel_ver.clear()
            self._rel_sync_at.clear()
            self._tz_by_user.clear()
            self._last_prune_epoch = 0.0


canonical_fallback_store = CanonicalFallbackStore()


def purge_user_redis_footprint(user_id: str, *, canonical_revoked: set[str] | None = None) -> None:
    execute_user_footprint_purge(canonical_fallback_store, user_id, canonical_revoked=canonical_revoked)
