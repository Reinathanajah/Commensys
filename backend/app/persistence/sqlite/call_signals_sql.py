"""SQLite call_signals and call_locks CRUD mixin matching PostgresCallsMixin parity."""

from __future__ import annotations

import json
import sqlite3
import time
from typing import Any

_UPSERT_LOCK_SQL = (
    "INSERT INTO call_locks (user_id, call_id, peer_user_id, event_id, media_type, expires_at) "
    "VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(user_id) DO UPDATE SET call_id = excluded.call_id, "
    "peer_user_id = excluded.peer_user_id, event_id = excluded.event_id, "
    "media_type = excluded.media_type, expires_at = excluded.expires_at"
)


class SqliteCallsMixin:
    """Durable fallback operations for WebRTC call signaling queues and busy locks."""

    _run: Any

    def enqueue_call_signal(self, packet: dict[str, Any], *, ttl_s: int = 90) -> None:
        now_s = int(time.time())
        exp = now_s + max(15, int(ttl_s))
        payload_str = json.dumps(packet.get("payload") or {}, ensure_ascii=False, separators=(",", ":"))
        created_ms = int(packet.get("created_at_ms") or packet.get("createdAtMs") or int(time.time() * 1000))

        def _w(conn: sqlite3.Connection) -> None:
            with conn:
                conn.execute("DELETE FROM call_signals WHERE expires_at <= ?", (now_s,))
                conn.execute(
                    "INSERT INTO call_signals (call_id, event_id, from_user_id, to_user_id, "
                    "signal_type, media_type, payload_json, created_at_ms, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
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

        self._run("call_signals write", _w)

    def pop_call_signals(self, user_id: str, *, after_ms: int = 0) -> list[dict[str, Any]]:
        now_s = int(time.time())

        def _pop(conn: sqlite3.Connection) -> list[dict[str, Any]]:
            with conn:
                conn.execute("DELETE FROM call_signals WHERE expires_at <= ?", (now_s,))
                rows = conn.execute(
                    "SELECT id, call_id, event_id, from_user_id, to_user_id, signal_type, media_type, payload_json, created_at_ms "
                    "FROM call_signals WHERE to_user_id = ? AND created_at_ms > ? ORDER BY id ASC LIMIT 60",
                    (user_id, int(after_ms)),
                ).fetchall()
                if rows:
                    ids = [int(r["id"]) for r in rows]
                    conn.execute(f"DELETE FROM call_signals WHERE id IN ({','.join('?' for _ in ids)})", ids)  # nosec B608  # noqa: S608
            return [
                {
                    "call_id": r["call_id"],
                    "event_id": r["event_id"],
                    "from_user_id": r["from_user_id"],
                    "to_user_id": r["to_user_id"],
                    "signal_type": r["signal_type"],
                    "media_type": r["media_type"],
                    "payload": json.loads(r["payload_json"] or "{}"),
                    "created_at_ms": int(r["created_at_ms"]),
                }
                for r in rows
            ]

        return list(self._run("call_signals pop", _pop))

    def clear_call_signals(self, user_id: str, *, call_id: str | None = None) -> None:
        sql = (
            "DELETE FROM call_signals WHERE to_user_id = ? AND call_id = ?"
            if call_id
            else "DELETE FROM call_signals WHERE to_user_id = ?"
        )
        args = (user_id, call_id) if call_id else (user_id,)
        self._run("call_signals clear", lambda c: c.execute(sql, args))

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
        marks = ",".join("?" for _ in target_ids)

        def _acq(conn: sqlite3.Connection) -> tuple[bool, dict[str, Any] | None]:
            with conn:
                conn.execute("DELETE FROM call_locks WHERE expires_at <= ?", (now_s,))
                rows = conn.execute(
                    f"SELECT user_id, call_id, peer_user_id, event_id, media_type, expires_at FROM call_locks WHERE user_id IN ({marks})",  # nosec B608  # noqa: S608
                    target_ids,
                ).fetchall()
                for row in rows:
                    if row["call_id"] != call_id:
                        return False, dict(row)
                for uid, peer in pairs:
                    conn.execute(_UPSERT_LOCK_SQL, (uid, call_id, peer, event_id, media_type, exp))
                return True, None

        return self._run("call_locks acquire", _acq)

    def get_call_lock(self, user_id: str) -> dict[str, Any] | None:
        now_s = int(time.time())
        row = self._run(
            "call_locks read",
            lambda c: c.execute(
                "SELECT user_id, call_id, peer_user_id, event_id, media_type, expires_at FROM call_locks WHERE user_id = ? AND expires_at > ?",
                (user_id, now_s),
            ).fetchone(),
        )
        return dict(row) if row is not None else None

    def refresh_call_locks(self, user_ids: tuple[str, ...], *, call_id: str, ttl_s: int = 60) -> None:
        cleaned = [u for u in user_ids if u]
        if not cleaned:
            return
        exp = int(time.time()) + max(15, int(ttl_s))
        marks = ",".join("?" for _ in cleaned)
        sql = f"UPDATE call_locks SET expires_at = ? WHERE call_id = ? AND user_id IN ({marks})"  # nosec B608  # noqa: S608
        self._run("call_locks refresh", lambda c: c.execute(sql, [exp, call_id, *cleaned]))

    def release_call_locks(self, *user_ids: str, call_id: str | None = None) -> None:
        cleaned = [u for u in user_ids if u]
        if not cleaned:
            return
        marks = ",".join("?" for _ in cleaned)
        sql = (
            f"DELETE FROM call_locks WHERE call_id = ? AND user_id IN ({marks})"  # nosec B608  # noqa: S608
            if call_id
            else f"DELETE FROM call_locks WHERE user_id IN ({marks})"  # nosec B608  # noqa: S608
        )
        args = [call_id, *cleaned] if call_id else cleaned
        self._run("call_locks release", lambda c: c.execute(sql, args))
