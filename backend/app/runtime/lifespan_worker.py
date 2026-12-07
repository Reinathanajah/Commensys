"""FastAPI lifespan builder, event-loop lag sampler, background warmup, pubsub, and cleanup."""

from __future__ import annotations

import asyncio
from collections import deque
from contextlib import asynccontextmanager, suppress
import threading
from typing import Any
from collections.abc import AsyncIterator, Awaitable, Callable

from fastapi import FastAPI
from fastapi.concurrency import run_in_threadpool

from backend.app import admin_control
from backend.app.incident_workflow import STATUS_CANCELLED, STATUS_RESOLVED
from backend.app.realtime.redis_fanout import WORKER_ID, is_remote_pubsub_enabled, run_resp_pubsub_loop
from backend.app.runtime.distributed_locks import acquire_maintenance_leader_lease
from backend.app.security_guard.http_policies import assert_production_security_invariants
from backend.app.triage.laya_client import probe_and_warmup_laya
from backend.app.triage.laya_transport import close_pooled_clients
from backend.app.workflow.pending_sweeper import drain_pending_triage_cycle, run_maintenance_loop

_INTERVAL_S = 0.25
_DEGRADED_LAG_MS = 100.0
_LOCK = threading.Lock()
_SAMPLES_MS: deque[float] = deque(maxlen=120)
_CURRENT_MS = 0.0
_MAX_MS = 0.0


def record_loop_lag_ms(lag_ms: float) -> None:
    global _CURRENT_MS, _MAX_MS
    clean = round(max(0.0, float(lag_ms)), 3)
    with _LOCK:
        _SAMPLES_MS.append(clean)
        _CURRENT_MS = clean
        if clean > _MAX_MS:
            _MAX_MS = clean


def get_loop_lag_snapshot() -> dict[str, Any]:
    """Return lock-safe O(1) snapshot of recent asyncio event-loop scheduling lag."""
    with _LOCK:
        samples = list(_SAMPLES_MS)
        current_ms = _CURRENT_MS
        max_ms = _MAX_MS
    count = len(samples)
    if count:
        ordered = sorted(samples)
        avg_ms = round(sum(samples) / count, 3)
        p95_idx = min(count - 1, max(0, int(0.95 * (count - 1))))
        p95_ms = round(ordered[p95_idx], 3)
    else:
        avg_ms = 0.0
        p95_ms = 0.0
    return {
        "current_ms": round(current_ms, 3),
        "avg_ms": avg_ms,
        "p95_ms": p95_ms,
        "max_ms": round(max_ms, 3),
        "samples": count,
        "status": "degraded" if current_ms >= _DEGRADED_LAG_MS else "ok",
    }


def reset_loop_lag_stats() -> None:
    global _CURRENT_MS, _MAX_MS
    with _LOCK:
        _SAMPLES_MS.clear()
        _CURRENT_MS = 0.0
        _MAX_MS = 0.0


async def _sample_loop_lag_forever() -> None:
    loop = asyncio.get_running_loop()
    next_deadline = loop.time() + _INTERVAL_S
    try:
        while True:
            await asyncio.sleep(_INTERVAL_S)
            now = loop.time()
            record_loop_lag_ms(max(0.0, (now - next_deadline) * 1000.0))
            next_deadline = max(now + _INTERVAL_S, next_deadline + _INTERVAL_S)
    except asyncio.CancelledError:
        return


def start_loop_lag_monitor() -> asyncio.Task[None]:
    """Launch background asyncio task tracking event-loop responsiveness."""
    reset_loop_lag_stats()
    return asyncio.create_task(_sample_loop_lag_forever(), name="commencys-loop-lag-monitor")


async def stop_loop_lag_monitor(task: asyncio.Task[None] | None) -> None:
    if task is None or task.done():
        return
    task.cancel()
    try:
        await task
    except asyncio.CancelledError:
        return


def build_app_lifespan(
    *,
    database: Any,
    ensure_store_fn: Callable[[], Any],
    get_state_store_fn: Callable[[], Any],
    get_settings_fn: Callable[[], Any],
    store: dict[str, dict[str, Any]],
    active_triage_ids: set[str],
    enrich_fn: Callable[[str], Awaitable[None]],
    promote_fn: Callable[[], Awaitable[int]],
    refresh_fn: Callable[[str], Awaitable[None]],
    purge_media_fn: Callable[[], dict[str, int]],
    broadcaster: Any,
) -> Any:
    @asynccontextmanager
    async def lifespan(_app: FastAPI) -> AsyncIterator[None]:
        def _startup_sync() -> tuple[Any, str]:
            assert_production_security_invariants(get_settings_fn())
            database.open()
            ensure_store_fn()
            s = get_settings_fn()
            p_laya = str(admin_control.admin_control.get_flows().get("policy", {}).get("laya_base_url") or "").strip()
            return s, p_laya

        settings, policy_laya = await run_in_threadpool(_startup_sync)
        lag_task = start_loop_lag_monitor()
        tasks: list[asyncio.Task[Any]] = []
        if settings.laya_warmup_on_startup and (policy_laya or settings.laya_base_url.strip()):
            tasks.append(asyncio.create_task(probe_and_warmup_laya(settings=settings)))
        if any(
            t.get("triage_status") == "pending"
            and not t.get("deduplicated_into")
            and t.get("status") not in {STATUS_RESOLVED, STATUS_CANCELLED}
            for t in list(dict(store).values())
        ):
            tasks.append(
                asyncio.create_task(
                    drain_pending_triage_cycle(store, enrich_fn, min_age_s=0.0, active_ids=active_triage_ids)
                )
            )
        redis_url = settings.redis_url.get_secret_value().strip()
        if is_remote_pubsub_enabled(settings) and redis_url:
            tasks.append(
                asyncio.create_task(run_resp_pubsub_loop(redis_url, broadcaster=broadcaster, refresh_fn=refresh_fn))
            )
        if settings.triage_sweep_interval_s > 0:
            tasks.append(asyncio.create_task(run_in_threadpool(purge_media_fn)))
            min_age = max(15.0, float(settings.laya_timeout_s) + 5.0)

            async def _maintenance_promote() -> int:
                await broadcaster.refresh_worker_presence()
                return await promote_fn()

            tasks.append(
                asyncio.create_task(
                    run_maintenance_loop(
                        interval_s=settings.triage_sweep_interval_s,
                        sweep_pending_fn=lambda: drain_pending_triage_cycle(
                            store, enrich_fn, min_age_s=min_age, active_ids=active_triage_ids
                        ),
                        promote_fn=_maintenance_promote,
                        purge_media_fn=purge_media_fn,
                        leader_fn=lambda: acquire_maintenance_leader_lease(
                            worker_id=WORKER_ID, state_store=get_state_store_fn()
                        ),
                    )
                )
            )
        try:
            yield
        finally:
            if hasattr(broadcaster, "close_all"):
                with suppress(asyncio.TimeoutError, Exception):
                    await asyncio.wait_for(broadcaster.close_all(code=1012, reason="Service restart"), timeout=2.5)
            for task in tasks:
                if not task.done():
                    task.cancel()
                    with suppress(asyncio.CancelledError):
                        await task
            await stop_loop_lag_monitor(lag_task)
            await close_pooled_clients()

            def _shutdown_sync() -> None:
                current_store = get_state_store_fn()
                if current_store is not None and hasattr(current_store, "close"):
                    current_store.close()
                database.close()

            await run_in_threadpool(_shutdown_sync)

    return lifespan
