"""Commencys FastAPI transport entrypoint, shared runtime wiring, and resilient lifespan."""

from __future__ import annotations

import asyncio
from pathlib import Path
from typing import Any

from fastapi import FastAPI

from backend.app import auth_service  # noqa: F401
from backend.app.cache import is_purged_incident, redis_client
from backend.app.media.incident_media import persist_incident_media as _persist_incident_media
from backend.app.persistence.db import Database
from backend.app.persistence.storage import SQLiteStateStore, StateStore
from backend.app.realtime.broadcaster import IncidentBroadcaster
from backend.app.realtime.redis_fanout import is_remote_pubsub_enabled, publish_ws_frame
from backend.app.routers import RouterRuntime, bind_router_runtime
from backend.app.routers.incidents import correct, promote_pending_acknowledged, split_cluster  # noqa: F401
from backend.app.runtime import (
    build_app_lifespan,
    build_default_state_store,
    build_fastapi_app as _build_http_app,
    commit_incident_change,
    format_database_report,
    is_store_ready,
    refresh_ticket_from_store,
    reload_services_and_store,
    require_verified_admin,
    resolve_admin_actor,
    run_media_retention_snapshot,
    sync_cluster_store_if_needed,
    validate_payload,
)
from backend.app.runtime.cluster_sync import mark_watermark_baseline, sync_cluster_if_stale
from backend.app.triage.ai_pipeline import classify, cluster
from backend.app.triage.enrich_runner import enrich_ticket
from .config import get_settings

SOS_BUDGET_S = 5.0
_Broadcaster = IncidentBroadcaster
_database = Database(get_settings())
_store: dict[str, dict[str, Any]] = {}
_audit_log: list[dict[str, Any]] = []
_sos_idempotency: dict[str, tuple[str, str, float]] = {}
_sos_pending: dict[str, asyncio.Event] = {}
_active_triage_ids: set[str] = set()
_state_store: StateStore | None = None
_LOCAL_STATE_PATH = Path(__file__).resolve().parents[2] / ".local" / "commencys-state.sqlite3"
_web_directory = Path(__file__).resolve().parents[2] / "web"


async def _publish_ws_hook(frame: dict[str, Any]) -> None:
    if is_remote_pubsub_enabled(get_settings()):
        await publish_ws_frame(frame, settings=get_settings())


_broadcaster = IncidentBroadcaster(on_publish=_publish_ws_hook)


def _ensure_store() -> StateStore:
    global _state_store
    if _state_store is None:
        _state_store = build_default_state_store(get_settings(), _database, _LOCAL_STATE_PATH)
        _reload_from_store()
    return _state_store


def _swap_store(new_store: StateStore, *, clear_redis: bool = False) -> None:
    global _state_store
    if _state_store is not None and hasattr(_state_store, "close"):
        _state_store.close()
    if clear_redis:
        redis_client.memory_store.clear()
    _state_store = new_store
    _reload_from_store()


def configure_state_store(path: Path) -> None:
    _swap_store(SQLiteStateStore(path), clear_redis=True)


def _reload_from_store() -> None:
    reload_services_and_store(_state_store, get_settings(), _store, _audit_log, _sos_idempotency)
    mark_watermark_baseline(_state_store)


def _require_store() -> StateStore:
    return _ensure_store()


async def _refresh_ticket_from_store(ticket_id: str) -> None:
    await refresh_ticket_from_store(_state_store, _store, ticket_id)


async def _commit(ticket: dict[str, Any], entry: dict[str, Any], **kwargs: Any) -> None:
    await commit_incident_change(_require_store(), get_settings(), ticket, entry, **kwargs)


def _record(entry: dict[str, Any]) -> dict[str, Any]:
    entry["seq"] = len(_audit_log) + 1
    _audit_log.append(entry)
    return entry


async def _commit_dyn(*args: Any, **kwargs: Any) -> None:
    await _commit(*args, **kwargs)


async def _enrich_dyn(ticket_id: str) -> None:
    await _enrich(ticket_id)


async def _promote_dyn() -> int:
    return await promote_pending_acknowledged_tickets()


async def promote_pending_acknowledged_tickets() -> int:
    await sync_cluster_store_if_needed(_state_store, get_settings(), _store, active_ids=_active_triage_ids)
    return await promote_pending_acknowledged(
        _store, commit_fn=_commit_dyn, record_audit=_record, broadcaster=_broadcaster
    )


async def _enrich(ticket_id: str) -> None:
    _active_triage_ids.add(ticket_id)
    try:
        await enrich_ticket(
            ticket_id,
            store=_store,
            commit_fn=_commit_dyn,
            record_fn=_record,
            broadcaster=_broadcaster,
            classify_fn=classify,
            cluster_fn=cluster,
        )
    finally:
        _active_triage_ids.discard(ticket_id)


def _run_media_retention() -> dict[str, int]:
    return run_media_retention_snapshot(_store, _state_store, settings=get_settings(), audit_log=_audit_log)


lifespan = build_app_lifespan(
    database=_database,
    ensure_store_fn=_ensure_store,
    get_state_store_fn=lambda: _state_store,
    get_settings_fn=get_settings,
    store=_store,
    active_triage_ids=_active_triage_ids,
    enrich_fn=_enrich_dyn,
    promote_fn=_promote_dyn,
    refresh_fn=_refresh_ticket_from_store,
    purge_media_fn=_run_media_retention,
    broadcaster=_broadcaster,
)

_router_runtime = RouterRuntime(
    ensure_store=_ensure_store,
    validate=validate_payload,
    require_verified_admin=require_verified_admin,
    broadcaster=_broadcaster,
    get_incident=lambda tid: None if is_purged_incident(_store.get(tid)) else _store.get(tid),
    list_incidents=lambda: [t for t in _store.values() if not is_purged_incident(t)],
    admin_actor=lambda auth: resolve_admin_actor(auth, settings=get_settings()),
    commit_incident=_commit_dyn,
    record_audit=_record,
    list_audit_log=lambda: list(_audit_log),
    snapshot_store=lambda: dict(_store),
    store_map=_store,
    web_directory=_web_directory,
    store_ready=lambda: is_store_ready(_state_store),
    database_report=format_database_report,
    get_database=lambda: _database,
    enrich_ticket=_enrich_dyn,
    promote_pending=_promote_dyn,
    persist_media=_persist_incident_media,
    sos_idempotency=_sos_idempotency,
    sos_pending=_sos_pending,
    sos_budget_s=SOS_BUDGET_S,
    sync_stale=lambda: sync_cluster_if_stale(
        _state_store,
        get_settings(),
        _store,
        active_ids=_active_triage_ids,
        audit_log=_audit_log,
        sos_idempotency=_sos_idempotency,
    ),
)
bind_router_runtime(_router_runtime)


def build_fastapi_app() -> FastAPI:
    return _build_http_app(
        lifespan=lifespan,
        get_settings_fn=get_settings,
        web_directory=_web_directory,
        runtime=_router_runtime,
        database=_database,
        broadcaster=_broadcaster,
    )


app = build_fastapi_app()
