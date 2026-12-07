"""Persistent SQLite and PostgreSQL blob & R2 pointer storage helpers for uploaded evidence media."""

from __future__ import annotations

import logging
from datetime import datetime, UTC
from typing import Any

from .postgres.sql_contracts import PG_STORAGE_ERRORS, is_missing_column_error, run_in_savepoint

_LOGGER = logging.getLogger("commencys.persistence.media_blobs")


def sqlite_save_media_blob(
    conn: Any,
    *,
    media_id: str,
    kind: str,
    mime_type: str,
    data: bytes,
    storage_provider: str = "sqlite",
    object_key: str | None = None,
    size_bytes: int | None = None,
) -> None:
    now_iso = datetime.now(UTC).isoformat()
    sz = int(size_bytes) if size_bytes is not None else len(data)
    conn.execute(
        "INSERT INTO media_blobs (media_id, kind, mime_type, data, size_bytes, created_at, storage_provider, object_key) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(media_id) DO NOTHING",
        (media_id, kind, mime_type, data, sz, now_iso, storage_provider, object_key),
    )


def sqlite_load_media_entry(conn: Any, media_id: str) -> dict[str, Any] | None:
    row = conn.execute(
        "SELECT data, mime_type, storage_provider, object_key FROM media_blobs WHERE media_id = ?", (media_id,)
    ).fetchone()
    if row is None:
        return None
    raw = bytes(row["data"] or b"")
    return {
        "data": raw,
        "mime_type": str(row["mime_type"]),
        "storage_provider": row["storage_provider"] or "sqlite",
        "object_key": row["object_key"],
    }


def sqlite_load_media_blob(conn: Any, media_id: str) -> tuple[bytes, str] | None:
    entry = sqlite_load_media_entry(conn, media_id)
    if entry is None or not entry["data"]:
        return None
    return entry["data"], entry["mime_type"]


def sqlite_delete_media_blob(conn: Any, media_id: str) -> None:
    conn.execute("DELETE FROM media_blobs WHERE media_id = ?", (media_id,))


def pg_save_media_blob(
    conn: Any,
    *,
    media_id: str,
    kind: str,
    mime_type: str,
    data: bytes,
    storage_provider: str = "pg_bytea",
    object_key: str | None = None,
    size_bytes: int | None = None,
) -> bool:
    sz = int(size_bytes) if size_bytes is not None else len(data)
    sql_full = (
        "INSERT INTO public.media_blobs (media_id, kind, mime_type, data, size_bytes, storage_provider, object_key) "
        "VALUES (%s, %s, %s, %s, %s, %s, %s) ON CONFLICT (media_id) DO NOTHING"
    )
    sql_leg = "INSERT INTO public.media_blobs (media_id, kind, mime_type, data, size_bytes) VALUES (%s, %s, %s, %s, %s) ON CONFLICT (media_id) DO NOTHING"
    try:
        return bool(
            run_in_savepoint(
                conn,
                "sp_commencys_media_write",
                lambda: (
                    conn.execute(sql_full, (media_id, kind, mime_type, data, sz, storage_provider, object_key)) or True
                ),
                logger=_LOGGER,
                reraise=True,
            )
        )
    except PG_STORAGE_ERRORS as exc:
        if is_missing_column_error(exc) and data:
            return bool(
                run_in_savepoint(
                    conn,
                    "sp_commencys_media_legacy",
                    lambda: conn.execute(sql_leg, (media_id, kind, mime_type, data, sz)) or True,
                    logger=_LOGGER,
                    log_msg=f"PostgreSQL legacy media write failed for {media_id}",
                    default=False,
                )
            )
        _LOGGER.warning("PostgreSQL media_blobs write failed for %s: %s", media_id, type(exc).__name__)
        return False


def _read_media_row(conn: Any, sql: str, media_id: str, *, legacy: bool) -> dict[str, Any] | None:
    with conn.cursor() as cur:
        cur.execute(sql, (media_id,))
        row = cur.fetchone()
    if not row:
        return None
    return {
        "data": bytes(row["data"] or b""),
        "mime_type": str(row["mime_type"]),
        "storage_provider": "pg_bytea" if legacy else (row.get("storage_provider") or "pg_bytea"),
        "object_key": None if legacy else row.get("object_key"),
    }


def pg_load_media_entry(conn: Any, media_id: str) -> dict[str, Any] | None:
    sql_full = "SELECT data, mime_type, storage_provider, object_key FROM public.media_blobs WHERE media_id = %s"
    sql_leg = "SELECT data, mime_type FROM public.media_blobs WHERE media_id = %s"
    try:
        return run_in_savepoint(
            conn,
            "sp_commencys_media_read",
            lambda: _read_media_row(conn, sql_full, media_id, legacy=False),
            logger=_LOGGER,
            reraise=True,
        )
    except PG_STORAGE_ERRORS as exc:
        if is_missing_column_error(exc):
            return run_in_savepoint(
                conn,
                "sp_commencys_media_read_legacy",
                lambda: _read_media_row(conn, sql_leg, media_id, legacy=True),
                logger=_LOGGER,
                log_msg=f"PostgreSQL legacy media read failed for {media_id}",
                default=None,
            )
        _LOGGER.warning("PostgreSQL media_blobs read failed for %s: %s", media_id, type(exc).__name__)
        return None


def pg_load_media_blob(conn: Any, media_id: str) -> tuple[bytes, str] | None:
    entry = pg_load_media_entry(conn, media_id)
    if entry is None or not entry["data"]:
        return None
    return entry["data"], entry["mime_type"]


def pg_delete_media_blob(conn: Any, media_id: str) -> None:
    run_in_savepoint(
        conn,
        "sp_commencys_media_del",
        lambda: conn.execute("DELETE FROM public.media_blobs WHERE media_id = %s", (media_id,)),
        logger=_LOGGER,
        log_msg=f"PostgreSQL media_blobs delete failed for {media_id}",
    )
