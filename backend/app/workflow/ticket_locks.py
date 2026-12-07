"""Per-ticket hybrid locking (in-process asyncio.Lock + cross-worker Redis fence)."""

from __future__ import annotations

import asyncio
from contextlib import AsyncExitStack, asynccontextmanager
from collections.abc import AsyncIterator, Iterable
from weakref import WeakKeyDictionary

from fastapi.concurrency import run_in_threadpool

from ..runtime.distributed_locks import (
    _is_remote_redis_active,
    release_redis_lock,
    try_acquire_redis_lock,
)

_LOOP_LOCKS: WeakKeyDictionary[asyncio.AbstractEventLoop, dict[str, asyncio.Lock]] = WeakKeyDictionary()


class _HybridTicketLock:
    """Async context manager pairing per-loop asyncio.Lock with cross-worker Redis NX lock."""

    def __init__(self, ticket_id: str, local_lock: asyncio.Lock) -> None:
        self._ticket_id = str(ticket_id)
        self._local = local_lock
        self._remote_tokens: list[str | None] = []

    async def __aenter__(self) -> _HybridTicketLock:
        await self._local.acquire()
        token: str | None = None
        if self._ticket_id and _is_remote_redis_active():
            try:
                token = await run_in_threadpool(
                    try_acquire_redis_lock, f"lock:ticket:{self._ticket_id}", ttl_ms=5000, wait_timeout_s=2.0
                )
            except (
                BaseException
            ):  # broad-except-boundary: releases local asyncio.Lock if remote Redis lock setup fails or cancels
                self._local.release()
                raise
        self._remote_tokens.append(token)
        return self

    async def __aexit__(self, *_exc: object) -> None:
        token = self._remote_tokens.pop() if self._remote_tokens else None
        try:
            if token and self._ticket_id:
                await run_in_threadpool(release_redis_lock, f"lock:ticket:{self._ticket_id}", token)
        finally:
            self._local.release()


def lock_for(ticket_id: str) -> _HybridTicketLock:
    """Return a hybrid ticket lock bound to the active event loop."""
    loop = asyncio.get_running_loop()
    bucket = _LOOP_LOCKS.setdefault(loop, {})
    local = bucket.get(ticket_id)
    if local is None:
        local = asyncio.Lock()
        bucket[ticket_id] = local
    return _HybridTicketLock(ticket_id, local)


@asynccontextmanager
async def lock_many(ticket_ids: Iterable[str]) -> AsyncIterator[None]:
    """Acquire locks for distinct ``ticket_ids`` in sorted order to avoid deadlocks."""
    ordered = sorted({str(tid) for tid in ticket_ids if tid})
    async with AsyncExitStack() as stack:
        for tid in ordered:
            await stack.enter_async_context(lock_for(tid))
        yield
