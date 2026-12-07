"""Late-bound RouterRuntime callbacks and threadpool async bridge helpers."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any, TypeVar
from collections.abc import Callable, Mapping

from fastapi.concurrency import run_in_threadpool

_T = TypeVar("_T")
_RUNTIME: RouterRuntime | None = None


@dataclass(frozen=True)
class RouterRuntime:
    """Late-bound callbacks from main.py to keep modular routers decoupled."""

    ensure_store: Callable[[], Any]
    validate: Callable[[type, Any], Any]
    require_verified_admin: Callable[..., Mapping[str, Any]]
    broadcaster: Any
    get_incident: Callable[[str], Mapping[str, Any] | None] = lambda _ticket_id: None
    list_incidents: Callable[[], list[dict[str, Any]]] = list
    admin_actor: Callable[..., Mapping[str, Any] | None] = lambda _auth: None
    commit_incident: Callable[..., Any] | None = None
    record_audit: Callable[[dict[str, Any]], dict[str, Any]] = lambda entry: entry
    list_audit_log: Callable[[], list[dict[str, Any]]] = list
    snapshot_store: Callable[[], Mapping[str, Mapping[str, Any]]] = dict
    store_map: dict[str, dict[str, Any]] | None = None
    web_directory: Path = Path(__file__).resolve().parents[3] / "web"
    store_ready: Callable[[], bool] = lambda: False
    database_report: Callable[[Any], dict[str, Any]] = lambda _st: {}
    get_database: Callable[[], Any] = lambda: None
    enrich_ticket: Callable[[str], Any] | None = None
    promote_pending: Callable[[], Any] | None = None
    persist_media: Callable[..., dict[str, Any]] | None = None
    sos_idempotency: dict[str, tuple[str, str, float]] | None = None
    sos_pending: dict[str, Any] | None = None
    sos_budget_s: float = 5.0
    sync_stale: Callable[[], Any] | None = None


def bind_router_runtime(runtime: RouterRuntime) -> None:
    global _RUNTIME
    _RUNTIME = runtime


def get_router_runtime() -> RouterRuntime:
    if _RUNTIME is None:
        raise RuntimeError("RouterRuntime has not been bound by main.py")
    return _RUNTIME


async def run_sync(fn: Callable[..., _T], *args: Any, **kwargs: Any) -> _T:
    """Execute a blocking helper cleanly on AnyIO's worker threadpool."""
    return await run_in_threadpool(fn, *args, **kwargs)


async def prep_admin_actor(
    rt: Any,
    authorization: str | None,
    *,
    verified: bool = False,
    x_jit_token: str | None = None,
    require_jit: bool = False,
    ensure_store: bool = True,
) -> Mapping[str, Any] | None:
    """Ensure store and verify admin/JIT credentials off the asyncio event loop."""

    def _run() -> Mapping[str, Any] | None:
        if ensure_store:
            rt.ensure_store()
        if verified:
            return rt.require_verified_admin(authorization, x_jit_token=x_jit_token, require_jit=require_jit)
        return rt.admin_actor(authorization)

    return await run_in_threadpool(_run)
