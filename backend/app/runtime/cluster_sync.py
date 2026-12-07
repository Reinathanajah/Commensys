"""Postgres cluster reconciliation, watermark delta sync, and non-inflight ticket refresh."""

from __future__ import annotations

import asyncio
import logging
import os
import time
from typing import Any

from fastapi.concurrency import run_in_threadpool

from backend.app import admin_control, audit as audit_service, auth_service
from backend.app.cache import canonical_fallback_store, sync_incident_volunteer_sets
from backend.app.moderation import moderation_service
from backend.app.persistence.storage import StateStorageError
from backend.app.realtime.redis_fanout import is_remote_pubsub_enabled
from backend.app.workflow import ticket_locks

_LOGGER = logging.getLogger("commencys.runtime.cluster_sync")
_SYNC_LOCK: asyncio.Lock | None = None
_LAST_CHECK_AT: float = 0.0
_LAST_WATERMARK: tuple[int, ...] | None = None
_LAST_INC_UPDATED_AT: str | None = None
_LAST_AUDIT_SEQ: int = 0


def _get_lock() -> asyncio.Lock:
    global _SYNC_LOCK
    if _SYNC_LOCK is None:
        _SYNC_LOCK = asyncio.Lock()
    return _SYNC_LOCK


def mark_watermark_baseline(state_store: Any) -> None:
    global _LAST_CHECK_AT, _LAST_WATERMARK
    _LAST_CHECK_AT = time.monotonic()
    _LAST_WATERMARK = state_store.read_watermark() if hasattr(state_store, "read_watermark") else None


def invalidate_cluster_sync_cache() -> None:
    global _LAST_CHECK_AT, _LAST_WATERMARK, _LAST_INC_UPDATED_AT, _LAST_AUDIT_SEQ
    _LAST_CHECK_AT = 0.0
    _LAST_WATERMARK = None
    _LAST_INC_UPDATED_AT = None
    _LAST_AUDIT_SEQ = 0


def _rebind_aux_services(state_store: Any) -> None:
    for svc in (auth_service.auth_service, moderation_service.moderation_service, admin_control.admin_control):
        svc.bind_store(state_store)
    canonical_fallback_store.bind_relations_store(state_store)
    audit_service.bind_security_audit_store(state_store)


def _split_watermark(wm: tuple[int, ...] | None) -> tuple[tuple[int, ...] | None, int | None]:
    if not wm:
        return None, None
    return (wm[:4] + wm[5:]) if len(wm) >= 5 else wm, (wm[4] if len(wm) >= 5 else None)


async def apply_delta_sync(
    state_store: Any,
    store: dict[str, dict[str, Any]],
    *,
    active_ids: set[str] | None,
    audit_log: list[dict[str, Any]] | None,
    since_updated_at: str | None,
    since_audit_seq: int,
    rebind_fn: Any,
) -> tuple[bool, str | None, int]:
    """Pull only incidents/audits modified after watermark cursor."""
    try:
        incidents, max_ts, new_audits, max_seq = await run_in_threadpool(
            state_store.load_incidents_delta, since_updated_at, since_audit_seq=since_audit_seq
        )
        await run_in_threadpool(rebind_fn, state_store)
    except StateStorageError:
        return False, since_updated_at, since_audit_seq
    inflight = active_ids or set()
    changed = False
    for fresh in incidents:
        tid = str(fresh.get("id") or "")
        if not tid or tid in inflight:
            continue
        async with ticket_locks.lock_for(tid):
            if tid not in inflight:
                changed = True
                if fresh.get("purged_by_reporter"):
                    store.pop(tid, None)
                else:
                    store[tid] = fresh
                    sync_incident_volunteer_sets(fresh)
    next_ts = max_ts or since_updated_at
    if new_audits:
        if audit_log is not None:
            known = {int(e.get("seq") or 0) for e in audit_log if e.get("seq") is not None}
            for row in new_audits:
                if row.get("seq") is None or int(row["seq"]) not in known:
                    audit_log.append(row)
        since_audit_seq = max(since_audit_seq, max_seq)
        changed = True
    return changed, next_ts, since_audit_seq


async def sync_cluster_store_if_needed(
    state_store: Any,
    settings: Any,
    store: dict[str, dict[str, Any]],
    *,
    active_ids: set[str] | None = None,
) -> None:
    """Refresh non-inflight incidents from Postgres using incremental delta when supported."""
    if state_store is None or settings.resolved_state_backend != "postgres" or is_remote_pubsub_enabled(settings):
        return
    try:
        if hasattr(state_store, "load_incidents_delta"):
            delta, _, _, _ = await run_in_threadpool(state_store.load_incidents_delta, None)
            incidents = {str(item["id"]): item for item in delta if item.get("id")}
        else:
            incidents, _, _ = await run_in_threadpool(state_store.load)
    except StateStorageError as exc:
        _LOGGER.warning("Cluster store sync failed (%s): %s", type(exc).__name__, exc)
        return
    inflight = active_ids or set()
    for tid, fresh in incidents.items():
        if tid in inflight:
            continue
        async with ticket_locks.lock_for(tid):
            if tid not in inflight:
                if fresh.get("purged_by_reporter"):
                    store.pop(tid, None)
                else:
                    store[tid] = fresh
                    sync_incident_volunteer_sets(fresh)


async def sync_cluster_if_stale(
    state_store: Any,
    settings: Any,
    store: dict[str, dict[str, Any]],
    *,
    active_ids: set[str] | None = None,
    audit_log: list[dict[str, Any]] | None = None,
    sos_idempotency: dict[str, tuple[str, str, float]] | None = None,
    min_interval_s: float = 8.0,
) -> bool:
    """Reconcile runtime state with Postgres via watermark + incremental delta sync."""
    global _LAST_CHECK_AT, _LAST_WATERMARK, _LAST_INC_UPDATED_AT, _LAST_AUDIT_SEQ
    pubsub_on = is_remote_pubsub_enabled(settings)
    if "PYTEST_CURRENT_TEST" in os.environ or state_store is None or settings.resolved_state_backend != "postgres":
        return False
    if pubsub_on and not hasattr(state_store, "load_incidents_delta"):
        return False
    eff_interval = max(float(min_interval_s), 25.0) if pubsub_on else min_interval_s
    now = time.monotonic()
    if (now - _LAST_CHECK_AT) < eff_interval:
        return False
    async with _get_lock():
        now_locked = time.monotonic()
        if (now_locked - _LAST_CHECK_AT) < eff_interval:
            return False
        _LAST_CHECK_AT = now_locked
        try:
            current_wm = (
                await run_in_threadpool(state_store.read_watermark) if hasattr(state_store, "read_watermark") else None
            )
        except StateStorageError:
            return False
        if _LAST_WATERMARK is not None and current_wm == _LAST_WATERMARK:
            return False
        prev_core, _ = _split_watermark(_LAST_WATERMARK)
        curr_core, _ = _split_watermark(current_wm)
        if prev_core is not None and curr_core == prev_core:
            await run_in_threadpool(audit_service.bind_security_audit_store, state_store)
            _LAST_WATERMARK = current_wm
            return False
        if hasattr(state_store, "load_incidents_delta"):
            updated, _LAST_INC_UPDATED_AT, _LAST_AUDIT_SEQ = await apply_delta_sync(
                state_store,
                store,
                active_ids=active_ids,
                audit_log=audit_log,
                since_updated_at=_LAST_INC_UPDATED_AT,
                since_audit_seq=_LAST_AUDIT_SEQ,
                rebind_fn=_rebind_aux_services,
            )
            _LAST_WATERMARK = current_wm
            return updated
        try:
            incidents, audit, idempotency = await run_in_threadpool(state_store.load)
            await run_in_threadpool(_rebind_aux_services, state_store)
        except StateStorageError:
            return False
        inflight = active_ids or set()
        for tid, fresh in incidents.items():
            if tid in inflight:
                continue
            async with ticket_locks.lock_for(tid):
                if tid in inflight:
                    continue
                if fresh.get("purged_by_reporter"):
                    store.pop(tid, None)
                else:
                    store[tid] = fresh
                    sync_incident_volunteer_sets(fresh)
        for existing_tid in list(store.keys()):
            if existing_tid not in incidents and existing_tid not in inflight:
                store.pop(existing_tid, None)
        if audit_log is not None:
            audit_log.clear()
            audit_log.extend(audit)
        if sos_idempotency is not None:
            sos_idempotency.clear()
            sos_idempotency.update(idempotency)
        _LAST_WATERMARK = current_wm
        return True
