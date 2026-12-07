"""SOS/incident idempotency fence, Rule C single-broadcast guard, and media rollback cleanup."""

from __future__ import annotations

import asyncio
import logging
import time
from typing import Any
from collections.abc import Callable, Mapping, MutableMapping

from fastapi import HTTPException
from fastapi.concurrency import run_in_threadpool
import httpx

from ..cache import get_active_broadcast, redis_client, release_active_broadcast, safe_redis_call
from ..incident_workflow import expires_at as _default_expires_at, new_ticket_id
from ..persistence.storage import StateStorageError
from ..runtime.distributed_locks import (
    claim_idempotency_fence,
    lookup_distributed_idempotency,
    release_idempotency_fence,
)
from .constants import STATUS_RESOLVED

_LOGGER = logging.getLogger("commencys.reporter_guard")
TERMINAL_REPORTER_STATUSES: frozenset[str] = frozenset({STATUS_RESOLVED, "resolved", "closed", "cancelled", "archived"})


async def reserve_idempotency_key(
    *,
    cache: MutableMapping[str, tuple[str, str, float]],
    pending_locks: MutableMapping[str, asyncio.Event],
    store: Mapping[str, dict[str, Any]] | MutableMapping[str, dict[str, Any]],
    idempotency_key: str | None,
    fingerprint: str,
    ticket_id_factory: Callable[[], str] | None = None,
) -> tuple[str, dict[str, Any] | None]:
    """Reserve an idempotency key or wait/return existing ticket on replay."""
    make_id = ticket_id_factory or new_ticket_id
    if not idempotency_key:
        return make_id(), None

    while True:
        now = time.time()
        expired = [k for k, (_, _, exp) in cache.items() if exp <= now]
        for stale_key in expired:
            cache.pop(stale_key, None)
        if expired:
            expired_redis_keys = [f"sos:idemp:{k}" for k in expired]

            def _purge_expired(keys: list[str] = expired_redis_keys) -> int:
                return safe_redis_call(lambda: redis_client.delete(*keys), lambda: 0)

            await run_in_threadpool(_purge_expired)

        existing = cache.get(idempotency_key)
        if existing is None:
            post_restart = cache.get(fingerprint)
            if post_restart is not None and post_restart[0] == fingerprint:
                existing = post_restart

        if existing is not None:
            stored_hash, stored_ticket_id, _expires = existing
            if stored_hash != fingerprint:
                raise HTTPException(
                    status_code=409,
                    detail="This Idempotency-Key was already used with a different request.",
                )
            return stored_ticket_id, store.get(stored_ticket_id)

        pending = pending_locks.get(idempotency_key)
        if pending is None:
            pending_locks[idempotency_key] = asyncio.Event()
            return make_id(), None

        await pending.wait()


def release_idempotency_key(
    pending_locks: MutableMapping[str, asyncio.Event],
    idempotency_key: str | None,
) -> None:
    """Wake any concurrent duplicate request waiting on an in-flight key."""
    if not idempotency_key:
        return
    pending = pending_locks.pop(idempotency_key, None)
    if pending is not None:
        pending.set()


def build_idempotency_record(
    idempotency_key: str | None,
    fingerprint: str,
    ticket_id: str,
) -> tuple[str, str, float] | None:
    if not idempotency_key:
        return None
    return (fingerprint, ticket_id, _default_expires_at())


async def resolve_distributed_replay(
    rt: Any,
    *,
    cache: MutableMapping[str, tuple[str, str, float]],
    store: MutableMapping[str, dict[str, Any]],
    idempotency_key: str | None,
    fingerprint: str,
) -> tuple[str | None, dict[str, Any] | None]:
    """Acquire cross-worker idempotency fence and return any ticket committed while waiting."""
    if not idempotency_key:
        return None, None
    fence_token = await run_in_threadpool(claim_idempotency_fence, idempotency_key)
    dist = await run_in_threadpool(lookup_distributed_idempotency, idempotency_key)
    if dist is not None:
        dist_hash, dist_tid = dist
        if dist_hash != fingerprint:
            await run_in_threadpool(release_idempotency_fence, idempotency_key, fence_token)
            raise HTTPException(
                status_code=409, detail="This Idempotency-Key was already used with a different request."
            )
        replay = store.get(dist_tid)
        if replay is None and rt.refresh_ticket is not None:
            await rt.refresh_ticket(dist_tid)
            replay = store.get(dist_tid)
        if replay is not None:
            cache[idempotency_key] = (dist_hash, dist_tid, _default_expires_at())
            await run_in_threadpool(release_idempotency_fence, idempotency_key, fence_token)
            return None, replay
    return fence_token, None


async def release_distributed_fence(idempotency_key: str | None, fence_token: str | None) -> None:
    if idempotency_key and fence_token:
        await run_in_threadpool(release_idempotency_fence, idempotency_key, fence_token)


def find_active_reporter_incident(
    store: Mapping[str, Mapping[str, Any]],
    reporter_ref: str | None,
) -> Mapping[str, Any] | None:
    """Return an active non-terminal incident owned by ``reporter_ref``, if present."""
    if not reporter_ref:
        return None
    for ticket in store.values():
        if (
            ticket.get("purged_by_admin")
            or ticket.get("purged_by_reporter")
            or str(ticket.get("reporter_ref") or "") != reporter_ref
        ):
            continue
        dedup_primary_id = str(ticket.get("deduplicated_into") or "").strip()
        if dedup_primary_id:
            primary = store.get(dedup_primary_id)
            p_status = str((primary or {}).get("status") or "").lower()
            if primary is not None and p_status and p_status not in TERMINAL_REPORTER_STATUSES:
                return primary
            continue
        status = str(ticket.get("status") or "").lower()
        if status and status not in TERMINAL_REPORTER_STATUSES:
            return ticket
    return None


def assert_single_active_reporter_broadcast(
    store: Mapping[str, Mapping[str, Any]],
    reporter_ref: str | None,
) -> None:
    """Reject concurrent active broadcasts from the same authenticated reporter across store & Redis."""
    active = find_active_reporter_incident(store, reporter_ref)
    if active is None and reporter_ref:
        redis_tid = get_active_broadcast(reporter_ref)
        if redis_tid:
            candidate = store.get(redis_tid)
            c_status = str((candidate or {}).get("status") or "").lower()
            if candidate is not None and c_status and c_status not in TERMINAL_REPORTER_STATUSES:
                raise HTTPException(
                    status_code=409,
                    detail=f"Active incident already exists ({redis_tid}). Resolve it before sending another.",
                )
            if candidate is None:
                _LOGGER.warning("Releasing orphan active_broadcast lock (%s) for reporter=%s", redis_tid, reporter_ref)
            release_active_broadcast(reporter_ref, expected_ticket_id=redis_tid)
    if active is None:
        return
    raise HTTPException(
        status_code=409,
        detail=f"Active incident already exists ({active.get('id')}). Resolve it before sending another.",
    )


def cleanup_media_urls(
    *urls: str | None,
    deleter: Callable[[str | None], None],
) -> None:
    """Remove uploaded media files/blobs when incident persistence rolls back."""
    for url in urls:
        if url:
            try:
                deleter(url)
            except (HTTPException, StateStorageError, httpx.HTTPError, RuntimeError, OSError, ValueError) as exc:
                _LOGGER.warning("Media rollback cleanup skipped (%s): %s", url, type(exc).__name__)
