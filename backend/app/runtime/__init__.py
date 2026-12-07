"""Modular runtime helpers extracted from backend.app.main."""

from .app_factory import build_fastapi_app, get_app_runtime
from .lifespan_worker import (
    build_app_lifespan,
    get_loop_lag_snapshot,
    record_loop_lag_ms,
    reset_loop_lag_stats,
    start_loop_lag_monitor,
    stop_loop_lag_monitor,
)
from .store_sync import (
    build_default_state_store,
    commit_incident_change,
    format_database_report,
    is_store_ready,
    refresh_ticket_from_store,
    reload_services_and_store,
    require_verified_admin,
    resolve_admin_actor,
    run_media_retention_snapshot,
    storage_unavailable,
    sync_cluster_store_if_needed,
    validate_payload,
)

__all__ = [
    "build_app_lifespan",
    "build_default_state_store",
    "build_fastapi_app",
    "commit_incident_change",
    "format_database_report",
    "get_app_runtime",
    "get_loop_lag_snapshot",
    "is_store_ready",
    "record_loop_lag_ms",
    "refresh_ticket_from_store",
    "reload_services_and_store",
    "require_verified_admin",
    "reset_loop_lag_stats",
    "resolve_admin_actor",
    "run_media_retention_snapshot",
    "start_loop_lag_monitor",
    "stop_loop_lag_monitor",
    "storage_unavailable",
    "sync_cluster_store_if_needed",
    "validate_payload",
]
