"""SQLite persistence helpers for UU PDP user consents and deleted account tombstones."""

from __future__ import annotations

from datetime import UTC, datetime
import sqlite3
from typing import Any


def _iso_now() -> str:
    return datetime.now(UTC).isoformat()


def sqlite_record_user_consent(conn: sqlite3.Connection, entry: dict[str, Any]) -> None:
    accepted_at = str(entry.get("accepted_at") or _iso_now())
    with conn:
        conn.execute(
            """
            INSERT INTO user_consents (user_id, policy_type, policy_version, accepted_at, ip_hash, user_agent)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            (
                str(entry["user_id"]),
                str(entry["policy_type"]),
                str(entry["policy_version"]),
                accepted_at,
                str(entry.get("ip_hash") or ""),
                str(entry.get("user_agent") or "")[:256],
            ),
        )


def sqlite_load_user_consents(conn: sqlite3.Connection, user_id: str) -> list[dict[str, Any]]:
    rows = conn.execute(
        """
        SELECT id, user_id, policy_type, policy_version, accepted_at, ip_hash, user_agent
        FROM user_consents
        WHERE user_id = ?
        ORDER BY accepted_at DESC, id DESC
        """,
        (str(user_id),),
    ).fetchall()
    return [dict(row) for row in rows]


def sqlite_record_account_tombstone(conn: sqlite3.Connection, entry: dict[str, Any]) -> None:
    deleted_at = str(entry.get("deleted_at") or _iso_now())
    with conn:
        conn.execute(
            """
            INSERT INTO deleted_account_tombstones (user_id, email_sha256, deleted_at, reason, actor, replayed_at)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(user_id) DO UPDATE SET
                email_sha256 = excluded.email_sha256,
                deleted_at = excluded.deleted_at,
                reason = excluded.reason,
                actor = excluded.actor,
                replayed_at = COALESCE(excluded.replayed_at, deleted_account_tombstones.replayed_at)
            """,
            (
                str(entry["user_id"]),
                str(entry.get("email_sha256") or ""),
                deleted_at,
                str(entry.get("reason") or "self_delete"),
                str(entry.get("actor") or "self"),
                entry.get("replayed_at"),
            ),
        )


def sqlite_load_account_tombstones(conn: sqlite3.Connection) -> list[dict[str, Any]]:
    rows = conn.execute(
        """
        SELECT user_id, email_sha256, deleted_at, reason, actor, replayed_at
        FROM deleted_account_tombstones
        ORDER BY deleted_at DESC
        """
    ).fetchall()
    return [dict(row) for row in rows]


def sqlite_purge_expired_pdp_records(
    conn: sqlite3.Connection,
    *,
    now_epoch: float,
    presence_cutoff_epoch: float,
) -> dict[str, int]:
    now_s = int(now_epoch)
    with conn:
        cs = conn.execute("DELETE FROM call_signals WHERE expires_at <= ?", (now_s,)).rowcount
        cl = conn.execute("DELETE FROM call_locks WHERE expires_at <= ?", (now_s,)).rowcount
        pr = conn.execute(
            "DELETE FROM user_presence WHERE is_online = 0 AND updated_epoch < ?",
            (float(presence_cutoff_epoch),),
        ).rowcount
        si = conn.execute("DELETE FROM sos_idempotency WHERE expires_at <= ?", (float(now_epoch),)).rowcount
    return {
        "purged_call_signals": max(0, int(cs or 0)),
        "purged_call_locks": max(0, int(cl or 0)),
        "purged_stale_presence": max(0, int(pr or 0)),
        "purged_sos_idempotency": max(0, int(si or 0)),
    }


class SqlitePdpMixin:
    """Mixin exposing consent ledger and account deletion tombstones on SQLiteStateStore."""

    def _run(self, label: str, fn: Any, *args: Any, **kwargs: Any) -> Any: ...

    def record_user_consent(self, entry: dict[str, Any]) -> None:
        self._run("user_consents write", sqlite_record_user_consent, entry)

    def load_user_consents(self, user_id: str) -> list[dict[str, Any]]:
        return list(self._run("user_consents read", sqlite_load_user_consents, user_id))

    def record_account_tombstone(self, entry: dict[str, Any]) -> None:
        self._run("tombstones write", sqlite_record_account_tombstone, entry)

    def load_account_tombstones(self) -> list[dict[str, Any]]:
        return list(self._run("tombstones read", sqlite_load_account_tombstones))

    def purge_expired_pdp_records(self, *, now_epoch: float, presence_cutoff_epoch: float) -> dict[str, int]:
        return dict(
            self._run(
                "pdp retention purge",
                sqlite_purge_expired_pdp_records,
                now_epoch=now_epoch,
                presence_cutoff_epoch=presence_cutoff_epoch,
            )
        )
