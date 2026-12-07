"""PostgreSQL persistence mixin for durable user encounters and event-scoped call blocks."""

from __future__ import annotations

from datetime import datetime, UTC
import logging
from typing import Any

from .sql_contracts import PG_STORAGE_ERRORS, is_missing_table_error, run_in_savepoint

_LOGGER = logging.getLogger("commencys.postgres_encounters")

_CREATE_DDL = (
    "CREATE TABLE IF NOT EXISTS public.user_encounters ("
    "viewer_id TEXT NOT NULL, target_id TEXT NOT NULL, last_event_id TEXT, "
    "source TEXT NOT NULL DEFAULT 'profile_view', encountered_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), "
    "PRIMARY KEY (viewer_id, target_id))",
    "CREATE INDEX IF NOT EXISTS idx_user_encounters_viewer_recent "
    "ON public.user_encounters (viewer_id, encountered_at DESC)",
    "CREATE TABLE IF NOT EXISTS public.event_call_blocks ("
    "blocker_id TEXT NOT NULL, blocked_id TEXT NOT NULL, event_id TEXT NOT NULL, "
    "created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), PRIMARY KEY (blocker_id, blocked_id, event_id))",
    "CREATE INDEX IF NOT EXISTS idx_event_call_blocks_blocked_event ON public.event_call_blocks (blocked_id, event_id)",
)


def _run_ddl(conn: Any) -> None:
    for ddl in _CREATE_DDL:

        def _exec(query: str = ddl) -> Any:
            return conn.execute(query)

        run_in_savepoint(
            conn,
            "sp_commencys_enc_ddl",
            _exec,
            logger=_LOGGER,
            ignore_missing_table=False,
            reraise=True,
        )


def _write_with_ddl(conn: Any, label: str, sql: str, params: tuple[Any, ...]) -> None:
    try:
        run_in_savepoint(
            conn,
            f"sp_commencys_{label}",
            lambda: conn.execute(sql, params),
            logger=_LOGGER,
            ignore_missing_table=False,
            reraise=True,
        )
    except PG_STORAGE_ERRORS as exc:
        if not is_missing_table_error(exc):
            raise
        _LOGGER.debug("%s retry after DDL creation: %s", label, type(exc).__name__)
        _run_ddl(conn)
        run_in_savepoint(
            conn,
            f"sp_commencys_{label}2",
            lambda: conn.execute(sql, params),
            logger=_LOGGER,
            ignore_missing_table=False,
            reraise=True,
        )


class PostgresEncountersMixin:
    """PostgreSQL mixin preserving SQLite parity for user_encounters and event_call_blocks."""

    _run_tx: Any

    def load_event_call_blocks(self) -> list[tuple[str, str, str]]:
        def _query(conn: Any) -> list[tuple[str, str, str]]:
            with conn.cursor() as cur:
                cur.execute("SELECT blocker_id, blocked_id, event_id FROM public.event_call_blocks")
                return [(str(r["blocker_id"]), str(r["blocked_id"]), str(r["event_id"])) for r in cur.fetchall()]

        return list(
            self._run_tx(
                "event_call_blocks read",
                lambda c: run_in_savepoint(
                    c, "sp_commencys_ecb_r", lambda: _query(c), logger=_LOGGER, ignore_missing_table=True, default=[]
                ),
            )
            or []
        )

    def upsert_event_call_block(self, blocker_id: str, blocked_id: str, event_id: str) -> None:
        sql = (
            "INSERT INTO public.event_call_blocks (blocker_id, blocked_id, event_id) "
            "VALUES (%s, %s, %s) ON CONFLICT DO NOTHING"
        )
        self._run_tx(
            "event_call_blocks write", lambda c: _write_with_ddl(c, "ecb_w", sql, (blocker_id, blocked_id, event_id))
        )

    def delete_event_call_block(self, blocker_id: str, blocked_id: str, event_id: str) -> None:
        sql = "DELETE FROM public.event_call_blocks WHERE blocker_id = %s AND blocked_id = %s AND event_id = %s"
        self._run_tx(
            "event_call_blocks delete",
            lambda c: run_in_savepoint(
                c,
                "sp_commencys_ecb_d",
                lambda: c.execute(sql, (blocker_id, blocked_id, event_id)),
                logger=_LOGGER,
                ignore_missing_table=True,
            ),
        )

    def load_user_encounters(self) -> list[dict[str, Any]]:
        def _query(conn: Any) -> list[dict[str, Any]]:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT viewer_id, target_id, last_event_id, source, encountered_at "
                    "FROM public.user_encounters ORDER BY encountered_at DESC"
                )
                rows: list[dict[str, Any]] = []
                for r in cur.fetchall():
                    ts = r.get("encountered_at")
                    ts_str = ts.isoformat() if hasattr(ts, "isoformat") else str(ts or "")
                    rows.append(
                        {
                            "viewer_id": str(r["viewer_id"]),
                            "target_id": str(r["target_id"]),
                            "last_event_id": str(r["last_event_id"]) if r.get("last_event_id") is not None else None,
                            "source": str(r.get("source") or "profile_view"),
                            "encountered_at": ts_str,
                        }
                    )
                return rows

        return list(
            self._run_tx(
                "user_encounters read",
                lambda c: run_in_savepoint(
                    c, "sp_commencys_enc_r", lambda: _query(c), logger=_LOGGER, ignore_missing_table=True, default=[]
                ),
            )
            or []
        )

    def upsert_user_encounter(
        self,
        viewer_id: str,
        target_id: str,
        *,
        event_id: str | None = None,
        source: str = "profile_view",
        encountered_at: str | None = None,
    ) -> dict[str, Any]:
        stamp = encountered_at or datetime.now(UTC).isoformat()
        sql = (
            "INSERT INTO public.user_encounters (viewer_id, target_id, last_event_id, source, encountered_at) "
            "VALUES (%s, %s, %s, %s, %s) ON CONFLICT (viewer_id, target_id) DO UPDATE SET "
            "last_event_id = COALESCE(EXCLUDED.last_event_id, public.user_encounters.last_event_id), "
            "source = EXCLUDED.source, encountered_at = EXCLUDED.encountered_at"
        )
        self._run_tx(
            "user_encounters write",
            lambda c: _write_with_ddl(c, "enc_w", sql, (viewer_id, target_id, event_id, source, stamp)),
        )
        return {
            "viewer_id": viewer_id,
            "target_id": target_id,
            "last_event_id": event_id,
            "source": source,
            "encountered_at": stamp,
        }

    @staticmethod
    def purge_pg_encounters(conn: Any, user_id: str) -> None:
        run_in_savepoint(
            conn,
            "sp_commencys_enc_purge",
            lambda: conn.execute(
                "DELETE FROM public.user_encounters WHERE viewer_id = %s OR target_id = %s",
                (user_id, user_id),
            ),
            logger=_LOGGER,
            ignore_missing_table=True,
        )
        run_in_savepoint(
            conn,
            "sp_commencys_ecb_purge",
            lambda: conn.execute(
                "DELETE FROM public.event_call_blocks WHERE blocker_id = %s OR blocked_id = %s",
                (user_id, user_id),
            ),
            logger=_LOGGER,
            ignore_missing_table=True,
        )
