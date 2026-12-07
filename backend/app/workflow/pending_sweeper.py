"""Startup crash-recovery & periodic sweeper for orphaned pending triage and retention GC."""

from __future__ import annotations

import asyncio
import logging
import time
from datetime import datetime, UTC
from typing import Any
from collections.abc import Awaitable, Callable, Mapping

from fastapi.concurrency import run_in_threadpool

_LOGGER = logging.getLogger("commencys.workflow.sweeper")
_TERMINAL_STATUSES = frozenset({"resolved", "cancelled"})
_SWEEP_STATE: dict[str, tuple[int, float]] = {}
_SWEEP_CONCURRENCY = 4


def reset_sweeper_state() -> None:
    """Clear per-ticket failure & backoff tracking (used by isolated test fixtures)."""
    _SWEEP_STATE.clear()


def _is_still_pending(ticket: Mapping[str, Any] | None) -> bool:
    return (
        ticket is not None
        and ticket.get("triage_status") == "pending"
        and ticket.get("status") not in _TERMINAL_STATUSES
        and not ticket.get("deduplicated_into")
    )


def _record_failure(tid: str, now: float, label: str, *, result: int = 0) -> int:
    fails = _SWEEP_STATE.get(tid, (0, 0.0))[0] + 1
    backoff = min(600.0, 30.0 * (2 ** max(0, min(fails - 1, 5))))
    _SWEEP_STATE[tid] = (fails, now + backoff)
    _LOGGER.warning("Pending triage sweep %s for %s (fails=%d)", label, tid, fails)
    return result


def _created_epoch(ticket: Mapping[str, Any]) -> float | None:
    raw = ticket.get("created_at")
    if not isinstance(raw, str) or not raw.strip():
        return None
    text = raw[:-1] + "+00:00" if (raw := raw.strip()).endswith("Z") else raw
    try:
        dt = datetime.fromisoformat(text)
    except ValueError:
        return None
    return (dt.replace(tzinfo=UTC) if dt.tzinfo is None else dt).timestamp()


async def _run_sweep_batch(
    store: Mapping[str, Mapping[str, Any]],
    enrich_fn: Callable[[str], Awaitable[None]],
    *,
    min_age_s: float,
    max_batch: int,
    now_epoch: float | None,
    active_ids: set[str] | None,
) -> tuple[int, int]:
    now = time.time() if now_epoch is None else float(now_epoch)
    inflight = active_ids if active_ids is not None else set()
    for stale_tid in set(_SWEEP_STATE) - {str(k) for k in store}:
        _SWEEP_STATE.pop(stale_tid, None)
    candidates: list[tuple[int, float, str]] = []
    for tid, ticket in list(store.items()):
        tid_str = str(tid)
        if tid in inflight or not _is_still_pending(ticket):
            if tid not in inflight:
                _SWEEP_STATE.pop(tid_str, None)
            continue
        fails, next_retry = _SWEEP_STATE.get(tid_str, (0, 0.0))
        if fails > 0 and now < next_retry:
            continue
        created = _created_epoch(ticket)
        if min_age_s > 0 and (created is None or (now - created) < min_age_s):
            continue
        candidates.append((fails, -(created or 0.0), tid_str))

    candidates.sort(key=lambda item: (item[0], item[1], item[2]))
    selected = [tid for _, _, tid in candidates[:max_batch]]
    if not selected:
        return 0, 0
    sem = asyncio.Semaphore(_SWEEP_CONCURRENCY)

    async def _run_one(tid: str) -> int:
        inflight.add(tid)
        async with sem:
            try:
                await enrich_fn(tid)
                if _is_still_pending(store.get(tid)):
                    return _record_failure(tid, now, "left ticket pending", result=1)
                _SWEEP_STATE.pop(tid, None)
                return 1
            except asyncio.CancelledError:
                raise
            except Exception as exc:  # broad-except-boundary: isolates poison tickets inside concurrent recovery batch with backoff via _record_failure
                return _record_failure(tid, now, f"failed ({type(exc).__name__})", result=0)
            finally:
                inflight.discard(tid)

    results = await asyncio.gather(*(_run_one(tid) for tid in selected))
    return sum(results), len(selected)


async def recover_pending_triage_tickets(
    store: Mapping[str, Mapping[str, Any]],
    enrich_fn: Callable[[str], Awaitable[None]],
    *,
    min_age_s: float = 0.0,
    max_batch: int = 20,
    now_epoch: float | None = None,
    active_ids: set[str] | None = None,
) -> int:
    """Re-run enrichment for non-terminal tickets stranded at triage_status='pending'."""
    recovered, _ = await _run_sweep_batch(
        store, enrich_fn, min_age_s=min_age_s, max_batch=max_batch, now_epoch=now_epoch, active_ids=active_ids
    )
    return recovered


async def drain_pending_triage_cycle(
    store: Mapping[str, Mapping[str, Any]],
    enrich_fn: Callable[[str], Awaitable[None]],
    *,
    min_age_s: float = 0.0,
    max_batch: int = 20,
    max_passes: int = 5,
    now_epoch: float | None = None,
    active_ids: set[str] | None = None,
) -> int:
    """Drain ready batches in one cycle so poison batches cannot delay healthy tickets behind them."""
    total_recovered = 0
    for _ in range(max(1, max_passes)):
        recovered, attempted = await _run_sweep_batch(
            store, enrich_fn, min_age_s=min_age_s, max_batch=max_batch, now_epoch=now_epoch, active_ids=active_ids
        )
        total_recovered += recovered
        if attempted < max_batch:
            break
    return total_recovered


async def run_maintenance_loop(
    *,
    interval_s: float,
    sweep_pending_fn: Callable[[], Awaitable[int]],
    promote_fn: Callable[[], Awaitable[int]] | None = None,
    purge_media_fn: Callable[[], dict[str, int]] | None = None,
    leader_fn: Callable[[], bool] | None = None,
) -> None:
    """Periodic non-blocking maintenance loop cancelled cleanly on lifespan exit."""
    if interval_s <= 0:
        return
    try:
        while True:
            await asyncio.sleep(interval_s)
            try:
                if leader_fn is not None and not await run_in_threadpool(leader_fn):
                    continue
                await sweep_pending_fn()
                if promote_fn is not None:
                    await promote_fn()
                if purge_media_fn is not None:
                    await run_in_threadpool(purge_media_fn)
            except asyncio.CancelledError:
                raise
            except (
                Exception
            ) as exc:  # broad-except-boundary: long-lived background maintenance loop survives transient sweep errors
                _LOGGER.warning("Maintenance sweep cycle warning: %s", type(exc).__name__)
    except asyncio.CancelledError:
        return
