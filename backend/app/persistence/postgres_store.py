"""PostgreSQL/PostGIS StateStore implementation delegating modular query helpers."""

from __future__ import annotations

import logging
import os
from typing import Any

from .db import (
    build_effective_database_url,
    resolve_db_pool_limits,
    resolve_db_pool_min_size,
    resolve_pg_pool_kwargs,
)
from .media_blob_store import pg_delete_media_blob, pg_load_media_blob, pg_load_media_entry, pg_save_media_blob
from .point_lookups import PostgresPointLookupMixin
from .postgres.aux_moderation_audit import (
    PostgresAdminDevicesMixin,
    pg_append_security_audit,
    pg_load_admin_config,
    pg_load_reported_accounts,
    pg_load_security_audit,
    pg_save_admin_config,
    pg_upsert_reported_account,
)
from .postgres.aux_users_presence import (
    pg_load_deleted_email_cooldowns,
    pg_load_password_history,
    pg_load_presence,
    pg_load_user_surveys,
    pg_load_users,
    pg_save_deleted_email_cooldowns,
    pg_save_password_history,
    pg_upsert_presence,
    pg_upsert_user,
    pg_upsert_user_survey,
)
from .postgres.call_sessions_sql import PostgresCallSessionsMixin
from .postgres.call_signals_sql import PostgresCallsMixin
from .postgres.encounters_sql import PostgresEncountersMixin
from .postgres.pdp_sql import PostgresPdpMixin
from .postgres.spatial_queries import (
    pg_find_dbscan_candidates,
    pg_find_incidents_within_polygon,
    pg_find_incidents_within_radius,
    pg_find_nearby_presence,
)
from .postgres.sql_contracts import _COLUMNS, PG_STORAGE_ERRORS, run_in_savepoint
from .postgres.state_ops import (
    pg_commit_batch,
    pg_commit_change,
    pg_load_state,
    pg_load_ticket,
    pg_read_state_watermark,
)
from .postgres.user_relations_sql import PostgresRelationsMixin
from .storage import StateConflictError, StateStorageError, StateStore

_LOGGER = logging.getLogger("commencys.postgres_store")
__all__ = ["_COLUMNS", "PostgresStateStore"]


class PostgresStateStore(
    PostgresAdminDevicesMixin,
    PostgresCallSessionsMixin,
    PostgresCallsMixin,
    PostgresEncountersMixin,
    PostgresPdpMixin,
    PostgresRelationsMixin,
    PostgresPointLookupMixin,
    StateStore,
):
    """PostGIS adapter implementing the shared StateStore contract."""

    def __init__(self, database_url: str, *, database: Any | None = None) -> None:
        self.database_url = database_url
        self._database = database
        self._owns_pool = database is None
        self._pool: Any | None = None

    def _connection(self) -> Any:
        if self._database is not None:
            return self._database.connection()
        if self._pool is None:
            from psycopg_pool import ConnectionPool

            conninfo = build_effective_database_url(self.database_url, os.environ)
            pool_max, pool_timeout = resolve_db_pool_limits(os.environ)
            self._pool = ConnectionPool(
                conninfo=conninfo,
                min_size=resolve_db_pool_min_size(os.environ, conninfo),
                max_size=pool_max,
                timeout=pool_timeout,
                open=True,
                kwargs=resolve_pg_pool_kwargs(os.environ),
            )
        return self._pool.connection(timeout=15.0)

    def close(self) -> None:
        if self._owns_pool and self._pool is not None:
            try:
                self._pool.close()
            except PG_STORAGE_ERRORS as exc:
                _LOGGER.warning("PostgreSQL store pool close warning: %s", type(exc).__name__)
            finally:
                self._pool = None

    def _run_read(self, label: str, fn: Any, *args: Any, **kwargs: Any) -> Any:
        try:
            with self._connection() as conn:
                return fn(conn, *args, **kwargs)
        except PG_STORAGE_ERRORS as exc:
            raise StateStorageError(f"PostgreSQL {label} failed: {type(exc).__name__}") from exc

    def _run_tx(self, label: str, fn: Any, *args: Any, **kwargs: Any) -> Any:
        try:
            with self._connection() as conn:
                with conn.transaction():
                    return fn(conn, *args, **kwargs)
        except StateConflictError:
            raise
        except PG_STORAGE_ERRORS as exc:
            raise StateStorageError(f"PostgreSQL {label} failed: {type(exc).__name__}") from exc

    def load(self) -> tuple[dict[str, dict[str, Any]], list[dict[str, Any]], dict[str, tuple[str, str, float]]]:
        return self._run_read("read", pg_load_state)

    def load_ticket(self, ticket_id: str) -> dict[str, Any] | None:
        return self._run_read("ticket read", pg_load_ticket, ticket_id)

    def read_watermark(self) -> tuple[int, ...]:
        return self._run_read("watermark read", pg_read_state_watermark)

    def commit_change(self, ticket_id: str, ticket: dict[str, Any], audit_entry: dict[str, Any], **kw: Any) -> None:
        self._run_tx("write", pg_commit_change, ticket_id, ticket, audit_entry, **kw)

    def commit_batch(self, tickets: list[dict[str, Any]], audit_entry: dict[str, Any]) -> None:
        self._run_tx("write", pg_commit_batch, tickets, audit_entry)

    def ping(self) -> None:
        try:
            with self._connection() as conn:
                conn.execute("SELECT 1").fetchone()
        except PG_STORAGE_ERRORS as exc:
            raise StateStorageError(f"PostgreSQL is not reachable: {type(exc).__name__}") from exc

    def load_users(self) -> list[dict[str, Any]]:
        return self._run_read("user read", pg_load_users)

    def upsert_user(self, user: dict[str, Any]) -> None:
        self._run_tx("user write", pg_upsert_user, user)

    def load_user_surveys(self) -> list[dict[str, Any]]:
        return self._run_tx("user_survey read", pg_load_user_surveys)

    def upsert_user_survey(self, survey: dict[str, Any]) -> None:
        self._run_tx("user_survey write", pg_upsert_user_survey, survey)

    def delete_user(self, user_id: str) -> None:
        def _del(conn: Any) -> None:
            run_in_savepoint(
                conn,
                "sp_commencys_del_survey",
                lambda: conn.execute("DELETE FROM public.user_surveys WHERE user_id = %s", (user_id,)),
                logger=_LOGGER,
                ignore_missing_table=True,
                log_msg=f"user_surveys delete skipped ({user_id})",
            )
            conn.execute("DELETE FROM public.users WHERE id = %s", (user_id,))
            conn.execute("DELETE FROM public.user_presence WHERE user_id = %s", (user_id,))
            self.purge_pg_relations(conn, user_id)
            self.purge_pg_encounters(conn, user_id)
            self.purge_pg_calls(conn, user_id)

        self._run_tx("user delete", _del)

    def load_presence(self) -> list[dict[str, Any]]:
        return self._run_read("presence read", pg_load_presence)

    def upsert_presence(self, entry: dict[str, Any]) -> None:
        self._run_tx("presence write", pg_upsert_presence, entry)

    def set_presence_offline(self, user_id: str) -> None:
        self._run_tx(
            "presence offline",
            lambda c: c.execute("UPDATE public.user_presence SET is_online = FALSE WHERE user_id = %s", (user_id,)),
        )

    def load_reported_accounts(self) -> list[dict[str, Any]]:
        return self._run_tx("reported_accounts read", pg_load_reported_accounts)

    def upsert_reported_account(self, entry: dict[str, Any]) -> None:
        self._run_tx("reported_accounts write", pg_upsert_reported_account, entry)

    def _run_tx_safe(self, label: str, fn: Any, *args: Any, default: Any = None, **kwargs: Any) -> Any:
        try:
            return self._run_tx(label, fn, *args, **kwargs)
        except StateStorageError as exc:
            _LOGGER.warning("%s failed: %s", label, exc)
            return default

    def append_security_audit(self, event: dict[str, Any]) -> None:
        self._run_tx_safe("security_audit write", pg_append_security_audit, event)

    def load_security_audit(self) -> list[dict[str, Any]]:
        return self._run_tx_safe("security_audit read", pg_load_security_audit, default=[])

    def load_admin_config(self) -> dict[str, Any] | None:
        return self._run_tx_safe("admin_config read", pg_load_admin_config)

    def save_admin_config(self, flows: dict[str, Any]) -> None:
        self._run_tx_safe("admin_config write", pg_save_admin_config, flows)

    def load_deleted_email_cooldowns(self) -> dict[str, float]:
        return dict(self._run_tx_safe("deleted_cooldowns read", pg_load_deleted_email_cooldowns, default={}) or {})

    def save_deleted_email_cooldowns(self, cooldowns: dict[str, float]) -> None:
        self._run_tx_safe("deleted_cooldowns write", pg_save_deleted_email_cooldowns, cooldowns)

    def load_password_history(self) -> dict[str, list[str]]:
        return dict(self._run_tx_safe("password_history read", pg_load_password_history, default={}) or {})

    def save_password_history(self, history: dict[str, list[str]]) -> None:
        self._run_tx_safe("password_history write", pg_save_password_history, history)

    def find_nearby_presence(self, **kw: Any) -> list[dict[str, Any]]:
        return self._run_tx("spatial presence", pg_find_nearby_presence, **kw)

    def find_dbscan_candidates(self, **kw: Any) -> list[dict[str, Any]]:
        return self._run_tx("spatial dbscan", pg_find_dbscan_candidates, **kw)

    def find_incidents_within_radius(self, **kw: Any) -> list[dict[str, Any]] | None:
        return self._run_tx_safe("spatial incidents", pg_find_incidents_within_radius, **kw)

    def find_incidents_within_polygon(self, **kw: Any) -> list[dict[str, Any]] | None:
        return self._run_tx_safe("spatial polygon", pg_find_incidents_within_polygon, **kw)

    def save_media_blob(
        self,
        *,
        media_id: str,
        kind: str,
        mime_type: str,
        data: bytes,
        storage_provider: str = "pg_bytea",
        object_key: str | None = None,
        size_bytes: int | None = None,
    ) -> bool:
        return bool(
            self._run_tx_safe(
                "media_blobs write",
                pg_save_media_blob,
                media_id=media_id,
                kind=kind,
                mime_type=mime_type,
                data=data,
                storage_provider=storage_provider,
                object_key=object_key,
                size_bytes=size_bytes,
                default=False,
            )
        )

    def load_media_blob(self, media_id: str) -> tuple[bytes, str] | None:
        return self._run_tx_safe("media_blobs read", pg_load_media_blob, media_id)

    def load_media_entry(self, media_id: str) -> dict[str, Any] | None:
        return self._run_tx_safe("media_blobs entry", pg_load_media_entry, media_id)

    def delete_media_blob(self, media_id: str) -> None:
        self._run_tx_safe("media_blobs delete", pg_delete_media_blob, media_id)
