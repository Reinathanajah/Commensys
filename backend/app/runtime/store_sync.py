"""Shared runtime validation, admin auth resolution, store sync, and commit helpers."""

from __future__ import annotations

import logging
import os
from pathlib import Path
import time
from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException
from fastapi.concurrency import run_in_threadpool
from fastapi.params import Param
from pydantic import BaseModel, ValidationError
from pydantic.fields import FieldInfo

from backend.app import admin_control, audit as audit_service, auth_service, media_service, presence_service, security
from backend.app.auth.devices import device_registry
from backend.app.auth.devices.attestation import bind_local_dev_device_if_unset
from backend.app.cache import (
    canonical_fallback_store,
    invalidate_hot_caches,
    redis_client,
    safe_redis_call,
    sync_incident_volunteer_sets,
)
from backend.app.moderation import moderation_service
from backend.app.persistence.db import DatabaseStatus
from backend.app.persistence.storage import SQLiteStateStore, StateConflictError, StateStorageError, StateStore
from backend.app.realtime.redis_fanout import is_remote_pubsub_enabled, publish_state_sync
from backend.app.security import ADMIN_ROLE
from backend.app.triage.cluster_linker import sync_store_dbscan_clusters
from backend.app.workflow import ticket_locks
from .cluster_sync import sync_cluster_store_if_needed  # noqa: F401

_LOGGER = logging.getLogger("commencys.runtime.store_sync")


def storage_unavailable() -> HTTPException:
    return HTTPException(
        status_code=503,
        detail="Persistent state is temporarily unavailable",
        headers={"Retry-After": "5"},
    )


def state_conflict() -> HTTPException:
    return HTTPException(
        status_code=409,
        detail="Incident state was updated concurrently; please refresh and retry.",
    )


def json_safe(value: Any) -> Any:
    if isinstance(value, float):
        return repr(value) if (value != value or value in (float("inf"), float("-inf"))) else value
    if isinstance(value, dict):
        return {k: json_safe(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [json_safe(v) for v in value]
    return value if isinstance(value, (str, int, bool)) or value is None else repr(value)


def validate_payload(model: type[BaseModel], payload: Any) -> Any:
    if isinstance(payload, (Param, FieldInfo)):
        payload = None
    try:
        return model.model_validate(payload or {})
    except ValidationError as exc:
        raise HTTPException(
            status_code=422, detail=json_safe(exc.errors(include_url=False, include_context=False))
        ) from exc


def resolve_admin_actor(authorization: str | None, *, settings: Any) -> Mapping[str, Any] | None:
    strict = bool(
        getattr(settings, "is_production_env", False)
        or settings.strict_admin_auth
        or admin_control.admin_control.get_flows().get("policy", {}).get("strict_admin_auth")
    )
    actor = security.resolve_actor(authorization)
    if actor is not None:
        security.require_role(actor, ADMIN_ROLE)
        if strict and not actor.get("verified", False):
            raise HTTPException(
                status_code=403,
                detail="Verified admin Bearer JWT is required in strict mode.",
            )
        bind_local_dev_device_if_unset()
        return actor
    if strict:
        raise HTTPException(
            status_code=401,
            detail="Admin authentication required in strict mode.",
            headers={"WWW-Authenticate": "Bearer"},
        )
    bind_local_dev_device_if_unset()
    return None


def require_verified_admin(
    authorization: str | None, *, x_jit_token: str | None = None, require_jit: bool = False
) -> Mapping[str, Any]:
    actor = security.require_authenticated_actor(authorization)
    security.require_role(actor, ADMIN_ROLE)
    if not actor.get("verified", False):
        raise HTTPException(status_code=403, detail="Verified admin Bearer JWT is required.")
    if require_jit:
        if not x_jit_token:
            raise HTTPException(status_code=403, detail="JIT token required for this action.")
        auth_service.auth_service.verify_and_consume_jit_token(x_jit_token, str(actor["id"]))
    bind_local_dev_device_if_unset()
    return actor


def format_database_report(status: DatabaseStatus) -> dict[str, Any]:
    report: dict[str, Any] = {"configured": status.configured, "reachable": status.reachable, "detail": status.detail}
    if status.reachable:
        report.update(
            server_version=status.server_version,
            postgis_version=status.postgis_version,
            role=status.role,
            tls=status.tls,
        )
    if isinstance(status.extra.get("pool"), dict):
        report["pool"] = dict(status.extra["pool"])
    return report


def is_store_ready(state_store: Any) -> bool:
    if state_store is None:
        return False
    try:
        state_store.ping()
    except StateStorageError:
        return False
    return True


def build_default_state_store(settings: Any, database: Any, local_path: Path) -> StateStore:
    if settings.resolved_state_backend == "postgres":
        from backend.app.persistence.postgres_store import PostgresStateStore

        return PostgresStateStore(settings.app_database_url(), database=database)
    return SQLiteStateStore(Path(settings.state_path) if settings.state_path else local_path)


def reload_services_and_store(
    state_store: Any,
    settings: Any,
    store: dict[str, dict[str, Any]],
    audit_log: list[dict[str, Any]],
    sos_idempotency: dict[str, tuple[str, str, float]],
) -> None:
    redis_client.configure(
        redis_url=settings.redis_url.get_secret_value(),
        rest_url=settings.upstash_redis_rest_url,
        rest_token=settings.upstash_redis_rest_token.get_secret_value(),
        timeout_s=settings.redis_command_timeout_s,
        force_memory=(settings.resolved_state_backend == "sqlite" and not settings.redis_force_live),
        fallback_cooldown_s=300.0,
    )
    for svc in (
        auth_service.auth_service,
        presence_service.presence_service,
        moderation_service.moderation_service,
        admin_control.admin_control,
        device_registry,
    ):
        svc.bind_store(state_store)
    canonical_fallback_store.bind_relations_store(state_store)
    media_service.bind_media_blob_store(state_store)
    audit_service.bind_security_audit_store(state_store)
    if state_store is None:
        return
    try:
        incidents, audit, idempotency = state_store.load()
    except StateStorageError as exc:
        _LOGGER.error("Initial store load failed (%s): %s", type(exc).__name__, exc, exc_info=True)
        return
    if (
        not settings.is_production_env
        and "PYTEST_CURRENT_TEST" not in os.environ
        and os.environ.get("COMMENCYS_SEED_DEV_FIXTURES") == "1"
        and hasattr(state_store, "commit_batch")
    ):
        try:
            from backend.app.presence.telemetry_progression import reset_telemetry_progression
            from dummy.backend.scripts.seeds.runner import run_explicit_dev_fixtures

            reset_telemetry_progression()
            run_explicit_dev_fixtures(state_store)
            auth_service.auth_service.bind_store(state_store)
            presence_service.presence_service.bind_store(state_store)
            incidents, audit, idempotency = state_store.load()
        except (StateStorageError, RuntimeError, OSError, ValueError):
            _LOGGER.exception("Explicit development fixture seeding failed.")
    store.clear()
    store.update({tid: t for tid, t in incidents.items() if not t.get("purged_by_reporter")})
    audit_log.clear()
    audit_log.extend(audit)
    sos_idempotency.clear()
    sos_idempotency.update(idempotency)
    for ticket in store.values():
        sync_incident_volunteer_sets(ticket)
    sync_store_dbscan_clusters(store, settings)


def run_media_retention_snapshot(
    store: dict[str, dict[str, Any]], state_store: Any, *, settings: Any, audit_log: list[dict[str, Any]] | None = None
) -> dict[str, int]:
    from backend.app.workflow.retention_sweeper import run_pdp_retention_sweep

    return run_pdp_retention_sweep(
        incidents=list(dict(store).values()),
        state_store=state_store,
        settings=settings,
        audit_log=audit_log,
    )


async def refresh_ticket_from_store(state_store: Any, store: dict[str, dict[str, Any]], ticket_id: str) -> None:
    if state_store is None:
        return
    try:
        fresh = (
            await run_in_threadpool(state_store.load_ticket, ticket_id)
            if hasattr(state_store, "load_ticket")
            else (await run_in_threadpool(state_store.load))[0].get(ticket_id)
        )
    except StateStorageError as exc:
        _LOGGER.warning("Ticket refresh failed for %s (%s): %s", ticket_id, type(exc).__name__, exc)
        return
    if fresh is None:
        return
    async with ticket_locks.lock_for(ticket_id):
        if fresh.get("purged_by_reporter"):
            store.pop(ticket_id, None)
            invalidate_hot_caches(f"cache:incident:{ticket_id}")
        else:
            store[ticket_id] = fresh
            sync_incident_volunteer_sets(fresh)


async def commit_incident_change(
    state_store: Any,
    settings: Any,
    ticket: dict[str, Any],
    entry: dict[str, Any],
    *,
    idempotency_key: str | None = None,
    idempotency_value: tuple[str, str, float] | None = None,
    deliveries: list[dict[str, Any]] | None = None,
    extra_tickets: list[dict[str, Any]] | None = None,
) -> None:
    try:
        if extra_tickets and hasattr(state_store, "commit_batch"):
            await run_in_threadpool(state_store.commit_batch, [ticket, *extra_tickets], entry)
        else:
            await run_in_threadpool(
                state_store.commit_change,
                ticket["id"],
                ticket,
                entry,
                idempotency_key=idempotency_key,
                idempotency_value=idempotency_value,
                deliveries=deliveries,
            )
            for extra in extra_tickets or []:
                await run_in_threadpool(state_store.commit_change, extra["id"], extra, entry)
    except StateConflictError as exc:
        raise state_conflict() from exc
    except StateStorageError as exc:
        raise storage_unavailable() from exc

    def _post_commit() -> None:
        invalidate_hot_caches(f"cache:incident:{ticket['id']}")
        sync_incident_volunteer_sets(ticket)
        for extra in extra_tickets or []:
            invalidate_hot_caches(f"cache:incident:{extra['id']}")
            sync_incident_volunteer_sets(extra)
        if idempotency_key and idempotency_value:
            req_hash, t_id, exp_at = idempotency_value
            ttl = max(1, int(exp_at - time.time()))
            safe_redis_call(
                lambda: redis_client.set(f"sos:idemp:{idempotency_key}", f"{req_hash}:{t_id}", ex=ttl), lambda: "OK"
            )

    await run_in_threadpool(_post_commit)
    if is_remote_pubsub_enabled(settings):
        await publish_state_sync(str(ticket["id"]), settings=settings)
