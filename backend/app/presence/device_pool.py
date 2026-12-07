"""Multi-device responder location pool, Redis coordination, and anti-flood coalescing."""

from __future__ import annotations

from dataclasses import dataclass
import json
import logging
import time
from typing import Any
from collections.abc import Mapping

from ..cache import redis_client, safe_redis_call
from ..routing.geo import haversine_m

_LOGGER = logging.getLogger("commencys.presence.device_pool")
_POOL_PREFIX = "live:pool:"
_POOL_TTL_S = 120

MAX_DEVICES_PER_USER = 8
DEVICE_POOL_TTL_S = 120.0
FRESH_ARB_WINDOW_S = 20.0
ANTI_FLOOD_WINDOW_S = 2.5
ANTI_FLOOD_MIN_MOVE_M = 4.0


def _is_remote_redis_active() -> bool:
    if getattr(redis_client, "_force_memory", False) or redis_client.using_fallback:
        return False
    return bool(redis_client.transport and redis_client.transport.is_configured)


def sync_device_pool_to_redis(user_id: str, bucket: Mapping[str, Mapping[str, Any]]) -> None:
    """Persist compact device pool slots to Redis so other workers share multi-device arbitration."""
    if not user_id or not _is_remote_redis_active():
        return
    compact = {
        k: {
            "user_id": user_id,
            "device_id": v.get("device_id") or k,
            "device_platform": v.get("device_platform"),
            "client_surface": v.get("client_surface"),
            "location_source": v.get("location_source"),
            "latitude": v.get("latitude"),
            "longitude": v.get("longitude"),
            "accuracy_m": v.get("accuracy_m"),
            "speed_mps": v.get("speed_mps"),
            "incident_id": v.get("incident_id"),
            "updated_at": v.get("updated_at"),
            "updated_epoch": float(v.get("updated_epoch") or 0.0),
            "is_online": bool(v.get("is_online", True)),
        }
        for k, v in bucket.items()
    }
    safe_redis_call(
        lambda: redis_client.set(
            f"{_POOL_PREFIX}{user_id}", json.dumps(compact, separators=(",", ":")), ex=_POOL_TTL_S
        ),
        lambda: None,
    )


def merge_remote_device_pool(user_id: str, local_bucket: dict[str, dict[str, Any]], *, ttl_s: float = 120.0) -> None:
    """Merge fresher device slots stored by peer workers into `local_bucket`."""
    if not user_id or not _is_remote_redis_active():
        return
    raw = safe_redis_call(lambda: redis_client.get(f"{_POOL_PREFIX}{user_id}"), lambda: None)
    if not isinstance(raw, str) or not raw:
        return
    try:
        parsed = json.loads(raw)
    except ValueError:
        return
    if not isinstance(parsed, Mapping):
        return
    cutoff = time.time() - ttl_s
    for k, slot in parsed.items():
        if not isinstance(slot, Mapping):
            continue
        epoch = float(slot.get("updated_epoch") or 0.0)
        if epoch < cutoff:
            continue
        existing = local_bucket.get(str(k))
        if existing is None or epoch > float(existing.get("updated_epoch") or 0.0):
            local_bucket[str(k)] = dict(slot)


@dataclass(frozen=True)
class DeviceIngestOutcome:
    entry: dict[str, Any]
    deduplicated: bool
    skipped_reason: str | None
    pooled_device_count: int
    active_device_id: str


def _device_key(client_surface: str, device_id: str | None) -> str:
    clean = (device_id or "").strip()
    return clean or f"{client_surface or 'flutter_app'}:default"


def _source_rank(source: str, age_s: float) -> int:
    if source == "gps":
        return 3
    if source == "manual":
        return 3 if age_s <= 15.0 else 1
    if source == "simulated":
        return 0
    return 1


def _score_slot(slot: Mapping[str, Any], now: float, event_id: str | None) -> tuple[Any, ...]:
    epoch = float(slot.get("updated_epoch") or 0.0)
    age_s = max(0.0, now - epoch)
    inc = str(slot.get("incident_id") or "")
    fresh_tier = 1 if age_s <= FRESH_ARB_WINDOW_S else 0
    event_rank = 2 if (event_id and inc == event_id) else (1 if inc else 0)
    src_rank = _source_rank(str(slot.get("location_source") or "network"), age_s)
    moving = 1 if float(slot.get("speed_mps") or 0.0) >= 0.8 else 0
    acc_score = -min(float(slot.get("accuracy_m") or 120.0), 5000.0)
    return (fresh_tier, event_rank, src_rank, moving, acc_score, epoch)


class DeviceLocationPool:
    """Caller-locked multi-device presence pool with anti-flood deduplication."""

    def __init__(self) -> None:
        self._by_user: dict[str, dict[str, dict[str, Any]]] = {}

    def clear(self) -> None:
        self._by_user.clear()

    def remove_user(self, user_id: str) -> None:
        self._by_user.pop(user_id, None)

    def _prune_user(self, user_id: str, now: float) -> dict[str, dict[str, Any]]:
        bucket = self._by_user.setdefault(user_id, {})
        for k in [k for k, v in bucket.items() if now - float(v.get("updated_epoch") or 0.0) > DEVICE_POOL_TTL_S]:
            bucket.pop(k, None)
        while len(bucket) > MAX_DEVICES_PER_USER:
            oldest = min(bucket, key=lambda k: float(bucket[k].get("updated_epoch") or 0.0))
            bucket.pop(oldest, None)
        return bucket

    def record_update(self, entry: Mapping[str, Any], *, now: float | None = None) -> DeviceIngestOutcome:
        ts = time.time() if now is None else now
        uid = str(entry["user_id"])
        dev_key = _device_key(str(entry.get("client_surface") or "flutter_app"), entry.get("device_id"))
        bucket = self._prune_user(uid, ts)
        merge_remote_device_pool(uid, bucket, ttl_s=DEVICE_POOL_TTL_S)
        prev = bucket.get(dev_key)
        src = str(entry.get("location_source") or "gps")
        dedup, skip_reason = False, None
        if prev is not None and src != "manual":
            elapsed = max(0.0, ts - float(prev.get("updated_epoch") or 0.0))
            moved = haversine_m(
                float(prev["latitude"]), float(prev["longitude"]), float(entry["latitude"]), float(entry["longitude"])
            )
            same_inc = (prev.get("incident_id") or "") == (entry.get("incident_id") or "")
            spd_delta = abs(float(entry.get("speed_mps") or 0.0) - float(prev.get("speed_mps") or 0.0))
            prev_acc, cur_acc = float(prev.get("accuracy_m") or 999.0), float(entry.get("accuracy_m") or 999.0)
            if (
                elapsed < ANTI_FLOOD_WINDOW_S
                and moved < ANTI_FLOOD_MIN_MOVE_M
                and same_inc
                and spd_delta < 1.5
                and cur_acc >= prev_acc * 0.65
            ):
                prev["updated_epoch"], prev["updated_at"] = ts, entry["updated_at"]
                dedup, skip_reason = True, "stationary_cooldown"
        if not dedup:
            bucket[dev_key] = {**dict(entry), "device_id": dev_key, "updated_epoch": ts}
        self._prune_user(uid, ts)
        sync_device_pool_to_redis(uid, bucket)
        best = self.elect_best(uid, event_id=entry.get("incident_id"), now=ts) or {**dict(entry), "device_id": dev_key}
        return DeviceIngestOutcome(best, dedup, skip_reason, len(bucket), str(best.get("device_id") or dev_key))

    def elect_best(
        self, user_id: str, *, event_id: str | None = None, now: float | None = None
    ) -> dict[str, Any] | None:
        ts = time.time() if now is None else now
        bucket = self._by_user.setdefault(user_id, {})
        merge_remote_device_pool(user_id, bucket, ttl_s=DEVICE_POOL_TTL_S)
        if not bucket:
            return None
        live = [dict(s) for s in bucket.values() if ts - float(s.get("updated_epoch") or 0.0) <= DEVICE_POOL_TTL_S]
        return max(live, key=lambda s: _score_slot(s, ts, event_id)) if live else None

    def bind_incident(self, user_id: str, incident_id: str, *, device_id: str | None = None) -> None:
        for k, slot in (self._by_user.get(user_id) or {}).items():
            if device_id is None or k == device_id:
                slot["incident_id"] = incident_id

    def unbind_incident(self, user_id: str, incident_id: str) -> None:
        for slot in (self._by_user.get(user_id) or {}).values():
            if slot.get("incident_id") == incident_id:
                slot["incident_id"] = None

    def mark_device_offline(
        self, user_id: str, *, client_surface: str | None = None, device_id: str | None = None
    ) -> dict[str, Any] | None:
        bucket = self._by_user.get(user_id)
        if not bucket:
            return None
        if device_id:
            bucket.pop(device_id.strip(), None)
        elif client_surface:
            for k in [k for k, v in bucket.items() if v.get("client_surface") == client_surface]:
                bucket.pop(k, None)
        else:
            bucket.clear()
        sync_device_pool_to_redis(user_id, bucket)
        return self.elect_best(user_id)

    def summarize(self, user_id: str, *, now: float | None = None) -> dict[str, Any]:
        ts = time.time() if now is None else now
        bucket = self._prune_user(user_id, ts) if user_id in self._by_user else {}
        best = self.elect_best(user_id, now=ts)
        return {
            "pooled_device_count": len(bucket),
            "active_device_id": str(best.get("device_id") or "") if best else None,
            "active_device_platform": best.get("device_platform") if best else None,
        }
