"""PostgreSQL persistence mixin for durable user blocks and event mutes."""

from __future__ import annotations

import logging
from typing import Any

from .sql_contracts import PG_STORAGE_ERRORS, is_missing_table_error, run_in_savepoint

_LOGGER = logging.getLogger("commencys.postgres_relations")

_CREATE_DDL = (
    "CREATE TABLE IF NOT EXISTS public.user_blocks ("
    "blocker_id TEXT NOT NULL, blocked_id TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), PRIMARY KEY (blocker_id, blocked_id))",
    "CREATE TABLE IF NOT EXISTS public.user_mutes ("
    "muter_id TEXT NOT NULL, muted_id TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), PRIMARY KEY (muter_id, muted_id))",
    "CREATE TABLE IF NOT EXISTS public.user_timezones ("
    "user_id TEXT PRIMARY KEY, tz_offset_minutes INTEGER NOT NULL DEFAULT 420, tz_name TEXT NOT NULL DEFAULT '', updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW())",
)


def _exec_sp(
    conn: Any,
    label: str,
    sql: str,
    params: tuple[Any, ...] = (),
    *,
    fetch: bool = False,
    ignore_missing_table: bool = True,
) -> list[tuple[str, str]]:
    def _run() -> list[tuple[str, str]]:
        if fetch:
            with conn.cursor() as cur:
                cur.execute(sql, params)
                return [(str(r["c1"]), str(r["c2"])) for r in cur.fetchall()]
        conn.execute(sql, params)
        return []

    return list(
        run_in_savepoint(
            conn,
            f"sp_commencys_{label}",
            _run,
            logger=_LOGGER,
            ignore_missing_table=ignore_missing_table,
            reraise=not ignore_missing_table,
            default=[],
        )
        or []
    )


def _try_ensure_tables(conn: Any) -> None:
    for ddl in _CREATE_DDL:
        _exec_sp(conn, "rel_ddl", ddl, ignore_missing_table=False)


def _upsert_with_ddl(conn: Any, label: str, sql: str, params: tuple[Any, ...]) -> None:
    try:
        _exec_sp(conn, label, sql, params, ignore_missing_table=False)
    except PG_STORAGE_ERRORS as exc:
        if not is_missing_table_error(exc):
            raise
        _LOGGER.debug("%s retry after DDL creation: %s", label, type(exc).__name__)
        _try_ensure_tables(conn)
        _exec_sp(conn, f"{label}2", sql, params, ignore_missing_table=False)


class PostgresRelationsMixin:
    _run_tx: Any

    def load_user_blocks(self) -> list[tuple[str, str]]:
        return _exec_sp_read(
            self._run_tx,
            "user_blocks read",
            "rel_b_read",
            "SELECT blocker_id AS c1, blocked_id AS c2 FROM public.user_blocks",
        )

    def upsert_user_block(self, blocker_id: str, blocked_id: str) -> None:
        sql = "INSERT INTO public.user_blocks (blocker_id, blocked_id) VALUES (%s, %s) ON CONFLICT DO NOTHING"
        self._run_tx("user_blocks write", lambda c: _upsert_with_ddl(c, "rel_b_w", sql, (blocker_id, blocked_id)))

    def delete_user_block(self, blocker_id: str, blocked_id: str) -> None:
        self._run_tx(
            "user_blocks delete",
            lambda c: _exec_sp(
                c,
                "rel_b_del",
                "DELETE FROM public.user_blocks WHERE blocker_id = %s AND blocked_id = %s",
                (blocker_id, blocked_id),
            ),
        )

    def load_user_mutes(self) -> list[tuple[str, str]]:
        return _exec_sp_read(
            self._run_tx,
            "user_mutes read",
            "rel_m_read",
            "SELECT muter_id AS c1, muted_id AS c2 FROM public.user_mutes",
        )

    def upsert_user_mute(self, muter_id: str, muted_id: str) -> None:
        sql = "INSERT INTO public.user_mutes (muter_id, muted_id) VALUES (%s, %s) ON CONFLICT DO NOTHING"
        self._run_tx("user_mutes write", lambda c: _upsert_with_ddl(c, "rel_m_w", sql, (muter_id, muted_id)))

    def delete_user_mute(self, muter_id: str, muted_id: str) -> None:
        self._run_tx(
            "user_mutes delete",
            lambda c: _exec_sp(
                c,
                "rel_m_del",
                "DELETE FROM public.user_mutes WHERE muter_id = %s AND muted_id = %s",
                (muter_id, muted_id),
            ),
        )

    def load_user_timezones(self) -> dict[str, tuple[int, str]]:
        def _query(conn: Any) -> dict[str, tuple[int, str]]:
            with conn.cursor() as cur:
                cur.execute("SELECT user_id, tz_offset_minutes, tz_name FROM public.user_timezones")
                return {
                    str(r["user_id"]): (int(r["tz_offset_minutes"]), str(r.get("tz_name") or ""))
                    for r in cur.fetchall()
                }

        return dict(
            self._run_tx(
                "user_timezones read",
                lambda c: run_in_savepoint(
                    c, "sp_commencys_rel_tz_r", lambda: _query(c), logger=_LOGGER, ignore_missing_table=True, default={}
                ),
            )
            or {}
        )

    def upsert_user_timezone(self, user_id: str, tz_offset_minutes: int, tz_name: str = "") -> None:
        sql = (
            "INSERT INTO public.user_timezones (user_id, tz_offset_minutes, tz_name, updated_at) "
            "VALUES (%s, %s, %s, NOW()) ON CONFLICT (user_id) DO UPDATE SET "
            "tz_offset_minutes = EXCLUDED.tz_offset_minutes, tz_name = EXCLUDED.tz_name, updated_at = NOW()"
        )
        self._run_tx(
            "user_timezones write",
            lambda c: _upsert_with_ddl(c, "rel_tz_w", sql, (user_id, int(tz_offset_minutes), str(tz_name or "")[:64])),
        )

    @staticmethod
    def purge_pg_relations(conn: Any, user_id: str) -> None:
        _exec_sp(
            conn,
            "rel_b_purge",
            "DELETE FROM public.user_blocks WHERE blocker_id = %s OR blocked_id = %s",
            (user_id, user_id),
        )
        _exec_sp(
            conn,
            "rel_m_purge",
            "DELETE FROM public.user_mutes WHERE muter_id = %s OR muted_id = %s",
            (user_id, user_id),
        )
        _exec_sp(conn, "rel_tz_purge", "DELETE FROM public.user_timezones WHERE user_id = %s", (user_id,))


def _exec_sp_read(run_tx: Any, tx_label: str, sp_label: str, sql: str) -> list[tuple[str, str]]:
    return list(run_tx(tx_label, lambda c: _exec_sp(c, sp_label, sql, fetch=True)) or [])
