"""PostgreSQL call_signals and call_locks CRUD mixin preserving SqliteCallsMixin parity."""

from __future__ import annotations

import json
import time
from typing import Any

from .sql_contracts import PG_STORAGE_ERRORS, is_missing_table_error, run_in_savepoint

_CALL_DDL = (
    "CREATE TABLE IF NOT EXISTS public.call_signals ("
    "id BIGSERIAL PRIMARY KEY, call_id TEXT NOT NULL, event_id TEXT NOT NULL, "
    "from_user_id TEXT NOT NULL, to_user_id TEXT NOT NULL, signal_type TEXT NOT NULL, "
    "media_type TEXT NOT NULL DEFAULT 'voice', payload_json JSONB NOT NULL DEFAULT '{}'::jsonb, "
    "created_at_ms BIGINT NOT NULL, expires_at BIGINT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS public.call_locks ("
    "user_id TEXT PRIMARY KEY, call_id TEXT NOT NULL, peer_user_id TEXT NOT NULL, "
    "event_id TEXT NOT NULL, media_type TEXT NOT NULL DEFAULT 'voice', expires_at BIGINT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_call_signals_to_exp ON public.call_signals (to_user_id, expires_at)",
)


def _exec_sp(conn: Any, sp: str, sql: str, params: tuple[Any, ...] = (), *, fetch: bool = False) -> Any:
    def _run() -> Any:
        cur = conn.execute(sql, params)
        return cur.fetchall() if fetch else None

    try:
        return run_in_savepoint(conn, sp, _run, reraise=True)
    except PG_STORAGE_ERRORS as exc:
        if is_missing_table_error(exc) or "does not exist" in str(exc):
            for stmt in _CALL_DDL:
                conn.execute(stmt)
            cur = conn.execute(sql, params)
            return cur.fetchall() if fetch else None
        raise


class PostgresCallsMixin:
    """PostgreSQL parity implementation for durable WebRTC call signals and locks."""

    _run_tx: Any

    def enqueue_call_signal(self, packet: dict[str, Any], *, ttl_s: int = 90) -> None:
        now_s = int(time.time())
        exp = now_s + max(15, int(ttl_s))
        payload_str = json.dumps(packet.get("payload") or {}, ensure_ascii=False, separators=(",", ":"))
        created_ms = int(packet.get("created_at_ms") or packet.get("createdAtMs") or int(time.time() * 1000))

        def _w(conn: Any) -> None:
            _exec_sp(conn, "cs_pr", "DELETE FROM public.call_signals WHERE expires_at <= %s", (now_s,))
            _exec_sp(
                conn,
                "cs_ins",
                "INSERT INTO public.call_signals (call_id, event_id, from_user_id, to_user_id, "
                "signal_type, media_type, payload_json, created_at_ms, expires_at) "
                "VALUES (%s, %s, %s, %s, %s, %s, %s::jsonb, %s, %s)",
                (
                    str(packet.get("call_id") or ""),
                    str(packet.get("event_id") or ""),
                    str(packet.get("from_user_id") or ""),
                    str(packet.get("to_user_id") or ""),
                    str(packet.get("signal_type") or ""),
                    str(packet.get("media_type") or "voice"),
                    payload_str,
                    created_ms,
                    exp,
                ),
            )

        self._run_tx("call_signals write", _w)

    def pop_call_signals(self, user_id: str, *, after_ms: int = 0) -> list[dict[str, Any]]:
        now_s = int(time.time())

        def _pop(conn: Any) -> list[dict[str, Any]]:
            _exec_sp(conn, "cs_cl", "DELETE FROM public.call_signals WHERE expires_at <= %s", (now_s,))
            rows = (
                _exec_sp(
                    conn,
                    "cs_sel",
                    "SELECT id, call_id, event_id, from_user_id, to_user_id, signal_type, media_type, "
                    "payload_json, created_at_ms FROM public.call_signals "
                    "WHERE to_user_id = %s AND created_at_ms > %s ORDER BY id ASC LIMIT 60",
                    (user_id, int(after_ms)),
                    fetch=True,
                )
                or []
            )
            if rows:
                ids = [int(r["id"]) for r in rows]
                _exec_sp(conn, "cs_del", "DELETE FROM public.call_signals WHERE id = ANY(%s)", (ids,))
            return [
                {
                    "call_id": r["call_id"],
                    "event_id": r["event_id"],
                    "from_user_id": r["from_user_id"],
                    "to_user_id": r["to_user_id"],
                    "signal_type": r["signal_type"],
                    "media_type": r["media_type"],
                    "payload": r["payload_json"]
                    if isinstance(r["payload_json"], dict)
                    else json.loads(r["payload_json"] or "{}"),
                    "created_at_ms": int(r["created_at_ms"]),
                }
                for r in rows
            ]

        return list(self._run_tx("call_signals pop", _pop) or [])

    def clear_call_signals(self, user_id: str, *, call_id: str | None = None) -> None:
        if call_id:
            self._run_tx(
                "call_signals clear",
                lambda c: _exec_sp(
                    c,
                    "cs_c1",
                    "DELETE FROM public.call_signals WHERE to_user_id = %s AND call_id = %s",
                    (user_id, call_id),
                ),
            )
        else:
            self._run_tx(
                "call_signals clear",
                lambda c: _exec_sp(c, "cs_c0", "DELETE FROM public.call_signals WHERE to_user_id = %s", (user_id,)),
            )

    def acquire_call_pair_lock(
        self,
        caller_id: str,
        callee_id: str,
        *,
        call_id: str,
        event_id: str,
        media_type: str,
        ttl_s: int = 60,
        caller_multi_line: bool = False,
        callee_multi_line: bool = False,
    ) -> tuple[bool, dict[str, Any] | None]:
        pairs = [
            (uid, peer)
            for uid, peer, skip in (
                (caller_id, callee_id, caller_multi_line),
                (callee_id, caller_id, callee_multi_line),
            )
            if not skip
        ]
        if not pairs:
            return True, None
        now_s = int(time.time())
        exp = now_s + max(15, int(ttl_s))
        target_ids = [uid for uid, _ in pairs]

        def _acq(conn: Any) -> tuple[bool, dict[str, Any] | None]:
            _exec_sp(conn, "cl_cl", "DELETE FROM public.call_locks WHERE expires_at <= %s", (now_s,))
            rows = (
                _exec_sp(
                    conn,
                    "cl_sel",
                    "SELECT user_id, call_id, peer_user_id, event_id, media_type, expires_at FROM public.call_locks WHERE user_id = ANY(%s)",
                    (target_ids,),
                    fetch=True,
                )
                or []
            )
            for row in rows:
                if row["call_id"] != call_id:
                    return False, dict(row)
            sql = "INSERT INTO public.call_locks (user_id, call_id, peer_user_id, event_id, media_type, expires_at) VALUES (%s, %s, %s, %s, %s, %s) ON CONFLICT (user_id) DO UPDATE SET call_id = EXCLUDED.call_id, peer_user_id = EXCLUDED.peer_user_id, event_id = EXCLUDED.event_id, media_type = EXCLUDED.media_type, expires_at = EXCLUDED.expires_at"
            for idx, (uid, peer) in enumerate(pairs, start=1):
                _exec_sp(conn, f"cl_u{idx}", sql, (uid, call_id, peer, event_id, media_type, exp))
            return True, None

        return self._run_tx("call_locks acquire", _acq)

    def get_call_lock(self, user_id: str) -> dict[str, Any] | None:
        now_s = int(time.time())
        rows = (
            self._run_tx(
                "call_locks read",
                lambda c: _exec_sp(
                    c,
                    "cl_get",
                    "SELECT user_id, call_id, peer_user_id, event_id, media_type, expires_at FROM public.call_locks WHERE user_id = %s AND expires_at > %s",
                    (user_id, now_s),
                    fetch=True,
                ),
            )
            or []
        )
        return dict(rows[0]) if rows else None

    def refresh_call_locks(self, user_ids: tuple[str, ...], *, call_id: str, ttl_s: int = 60) -> None:
        cleaned = [u for u in user_ids if u]
        if cleaned:
            exp = int(time.time()) + max(15, int(ttl_s))
            self._run_tx(
                "call_locks refresh",
                lambda c: _exec_sp(
                    c,
                    "cl_ref",
                    "UPDATE public.call_locks SET expires_at = %s WHERE call_id = %s AND user_id = ANY(%s)",
                    (exp, call_id, cleaned),
                ),
            )

    def release_call_locks(self, *user_ids: str, call_id: str | None = None) -> None:
        cleaned = [u for u in user_ids if u]
        if not cleaned:
            return
        if call_id:
            self._run_tx(
                "call_locks rel",
                lambda c: _exec_sp(
                    c,
                    "cl_r1",
                    "DELETE FROM public.call_locks WHERE call_id = %s AND user_id = ANY(%s)",
                    (call_id, cleaned),
                ),
            )
        else:
            self._run_tx(
                "call_locks rel",
                lambda c: _exec_sp(c, "cl_r0", "DELETE FROM public.call_locks WHERE user_id = ANY(%s)", (cleaned,)),
            )

    def purge_pg_calls(self, conn: Any, user_id: str) -> None:
        _exec_sp(
            conn, "cl_pu", "DELETE FROM public.call_locks WHERE user_id = %s OR peer_user_id = %s", (user_id, user_id)
        )
        _exec_sp(
            conn,
            "cs_pu",
            "DELETE FROM public.call_signals WHERE from_user_id = %s OR to_user_id = %s",
            (user_id, user_id),
        )
