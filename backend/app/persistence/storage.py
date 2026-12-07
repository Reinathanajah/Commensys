"""Storage contracts (StateStore / StateStorageError) and modular SQLiteStateStore facade."""

from __future__ import annotations

import json
import logging
import sqlite3
import threading
from pathlib import Path
from typing import Any, Protocol


class StateStorageError(RuntimeError):
    """Shared persistence failure translated by API transport into HTTP 503."""


class StateConflictError(StateStorageError):
    """Optimistic concurrency conflict translated by API transport into HTTP 409."""


from .media_blob_store import (
    sqlite_delete_media_blob,
    sqlite_load_media_blob,
    sqlite_load_media_entry,
    sqlite_save_media_blob,
)
from .sqlite.aux_admin_audit import (
    SqliteAdminDevicesMixin,
    sqlite_append_security_audit,
    sqlite_load_admin_config,
    sqlite_load_deleted_email_cooldowns,
    sqlite_load_password_history,
    sqlite_load_reported_accounts,
    sqlite_load_security_audit,
    sqlite_save_admin_config,
    sqlite_save_deleted_email_cooldowns,
    sqlite_save_password_history,
    sqlite_upsert_reported_account,
)
from .sqlite.aux_users_presence import (
    SqliteRelationsMixin,
    sqlite_delete_user,
    sqlite_load_presence,
    sqlite_load_user_surveys,
    sqlite_load_users,
    sqlite_set_presence_offline,
    sqlite_upsert_presence,
    sqlite_upsert_user,
    sqlite_upsert_user_survey,
)
from .sqlite.call_sessions_sql import SqliteCallSessionsMixin
from .sqlite.call_signals_sql import SqliteCallsMixin
from .sqlite.encounters_sql import SqliteEncountersMixin
from .sqlite.occ_ops import (
    SqlitePointLookupMixin,
    sqlite_commit_batch,
    sqlite_commit_change,
    sqlite_load_state,
    sqlite_load_ticket,
)
from .sqlite.pdp_sql import SqlitePdpMixin
from .sqlite.schema import open_sqlite_connection

_LOGGER = logging.getLogger("commencys.sqlite_store")


class StateStore(Protocol):
    def load(self) -> tuple[dict[str, dict[str, Any]], list[dict[str, Any]], dict[str, tuple[str, str, float]]]: ...
    def commit_change(
        self,
        ticket_id: str,
        ticket: dict[str, Any],
        audit_entry: dict[str, Any],
        *,
        idempotency_key: str | None = None,
        idempotency_value: tuple[str, str, float] | None = None,
        deliveries: list[dict[str, Any]] | None = None,
    ) -> None: ...
    def ping(self) -> None: ...


class SQLiteStateStore(
    SqliteAdminDevicesMixin,
    SqliteCallSessionsMixin,
    SqliteCallsMixin,
    SqliteEncountersMixin,
    SqlitePdpMixin,
    SqliteRelationsMixin,
    SqlitePointLookupMixin,
    StateStore,
):
    """Thread-safe local SQLite/WAL StateStore preserving exact PostgresStateStore parity."""

    def __init__(self, path: Path) -> None:
        self.path = path
        self._lock = threading.Lock()
        self._connection: sqlite3.Connection | None = None

    def _connect(self) -> sqlite3.Connection:
        if self._connection is None:
            self._connection = open_sqlite_connection(self.path)
        return self._connection

    def close(self) -> None:
        with self._lock:
            if self._connection is not None:
                try:
                    self._connection.close()
                except (sqlite3.Error, OSError) as exc:
                    _LOGGER.warning("SQLite close warning: %s", type(exc).__name__)
                finally:
                    self._connection = None

    def _run(self, label: str, fn: Any, *args: Any, **kwargs: Any) -> Any:
        try:
            with self._lock:
                return fn(self._connect(), *args, **kwargs)
        except (sqlite3.Error, OSError, ValueError, TypeError, json.JSONDecodeError) as exc:
            raise StateStorageError(f"SQLite {label} failed: {exc}") from exc

    def load(self) -> tuple[dict[str, dict[str, Any]], list[dict[str, Any]], dict[str, tuple[str, str, float]]]:
        return self._run("read", sqlite_load_state)

    def load_ticket(self, ticket_id: str) -> dict[str, Any] | None:
        return self._run("ticket read", sqlite_load_ticket, ticket_id)

    def commit_change(self, ticket_id: str, ticket: dict[str, Any], audit_entry: dict[str, Any], **kw: Any) -> None:
        self._run("write", sqlite_commit_change, ticket_id, ticket, audit_entry, **kw)

    def commit_batch(self, tickets: list[dict[str, Any]], audit_entry: dict[str, Any]) -> None:
        self._run("write", sqlite_commit_batch, tickets, audit_entry)

    def ping(self) -> None:
        self._run("ping", lambda c: c.execute("SELECT 1").fetchone())

    def load_users(self) -> list[dict[str, Any]]:
        return self._run("user read", sqlite_load_users)

    def upsert_user(self, user: dict[str, Any]) -> None:
        self._run("user write", sqlite_upsert_user, user)

    def load_user_surveys(self) -> list[dict[str, Any]]:
        return self._run("user_survey read", sqlite_load_user_surveys)

    def upsert_user_survey(self, survey: dict[str, Any]) -> None:
        self._run("user_survey write", sqlite_upsert_user_survey, survey)

    def delete_user(self, user_id: str) -> None:
        self._run("user delete", sqlite_delete_user, user_id)

    def load_presence(self) -> list[dict[str, Any]]:
        return self._run("presence read", sqlite_load_presence)

    def upsert_presence(self, entry: dict[str, Any]) -> None:
        self._run("presence write", sqlite_upsert_presence, entry)

    def set_presence_offline(self, user_id: str) -> None:
        self._run("presence offline", sqlite_set_presence_offline, user_id)

    def load_reported_accounts(self) -> list[dict[str, Any]]:
        return self._run("reported_accounts read", sqlite_load_reported_accounts)

    def upsert_reported_account(self, entry: dict[str, Any]) -> None:
        self._run("reported_accounts write", sqlite_upsert_reported_account, entry)

    def load_admin_config(self) -> dict[str, Any] | None:
        return self._run("admin_config read", sqlite_load_admin_config)

    def save_admin_config(self, flows: dict[str, Any]) -> None:
        self._run("admin_config write", sqlite_save_admin_config, flows)

    def load_deleted_email_cooldowns(self) -> dict[str, float]:
        return self._run("deleted_cooldowns read", sqlite_load_deleted_email_cooldowns)

    def save_deleted_email_cooldowns(self, cooldowns: dict[str, float]) -> None:
        self._run("deleted_cooldowns write", sqlite_save_deleted_email_cooldowns, cooldowns)

    def load_password_history(self) -> dict[str, list[str]]:
        return self._run("password_history read", sqlite_load_password_history)

    def save_password_history(self, history: dict[str, list[str]]) -> None:
        self._run("password_history write", sqlite_save_password_history, history)

    def append_security_audit(self, event: dict[str, Any]) -> None:
        self._run("security_audit write", sqlite_append_security_audit, event)

    def load_security_audit(self) -> list[dict[str, Any]]:
        return self._run("security_audit read", sqlite_load_security_audit)

    def save_media_blob(
        self,
        *,
        media_id: str,
        kind: str,
        mime_type: str,
        data: bytes,
        storage_provider: str = "sqlite",
        object_key: str | None = None,
        size_bytes: int | None = None,
    ) -> bool:
        self._run(
            "media_blobs write",
            sqlite_save_media_blob,
            media_id=media_id,
            kind=kind,
            mime_type=mime_type,
            data=data,
            storage_provider=storage_provider,
            object_key=object_key,
            size_bytes=size_bytes,
        )
        return True

    def load_media_entry(self, media_id: str) -> dict[str, Any] | None:
        try:
            with self._lock:
                return sqlite_load_media_entry(self._connect(), media_id)
        except (sqlite3.Error, OSError) as exc:
            _LOGGER.warning("SQLite media_blobs read failed: %s", type(exc).__name__)
            return None

    def load_media_blob(self, media_id: str) -> tuple[bytes, str] | None:
        try:
            with self._lock:
                return sqlite_load_media_blob(self._connect(), media_id)
        except (sqlite3.Error, OSError) as exc:
            _LOGGER.warning("SQLite media_blobs read failed: %s", type(exc).__name__)
            return None

    def delete_media_blob(self, media_id: str) -> None:
        try:
            with self._lock:
                conn = self._connect()
                with conn:
                    sqlite_delete_media_blob(conn, media_id)
        except (sqlite3.Error, OSError) as exc:
            _LOGGER.warning("SQLite media_blobs delete failed: %s", type(exc).__name__)
