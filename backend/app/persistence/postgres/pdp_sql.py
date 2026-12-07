"""PostgreSQL persistence helpers for UU PDP user consents and deleted account tombstones."""

from __future__ import annotations

from datetime import UTC, datetime
import logging
from typing import Any

from .sql_contracts import run_in_savepoint

_LOGGER = logging.getLogger("commencys.postgres_pdp")


def _iso_now() -> str:
    return datetime.now(UTC).isoformat()


def _ts_to_iso(val: Any) -> str | None:
    if val is None:
        return None
    return val.isoformat() if hasattr(val, "isoformat") else str(val)


def pg_record_user_consent(conn: Any, entry: dict[str, Any]) -> None:
    accepted_at = str(entry.get("accepted_at") or _iso_now())
    run_in_savepoint(
        conn,
        "sp_commencys_consent_ins",
        lambda: conn.execute(
            """
            INSERT INTO public.user_consents (user_id, policy_type, policy_version, accepted_at, ip_hash, user_agent)
            VALUES (%s, %s, %s, %s::timestamptz, %s, %s)
            """,
            (
                str(entry["user_id"]),
                str(entry["policy_type"]),
                str(entry["policy_version"]),
                accepted_at,
                str(entry.get("ip_hash") or ""),
                str(entry.get("user_agent") or "")[:256],
            ),
        ),
        logger=_LOGGER,
        ignore_missing_table=True,
        log_msg="user_consents insert skipped (migration 013 pending)",
    )


def pg_load_user_consents(conn: Any, user_id: str) -> list[dict[str, Any]]:
    rows_out: list[dict[str, Any]] = []

    def _read() -> None:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT id, user_id, policy_type, policy_version, accepted_at, ip_hash, user_agent
                FROM public.user_consents
                WHERE user_id = %s
                ORDER BY accepted_at DESC, id DESC
                """,
                (str(user_id),),
            )
            for row in cur.fetchall():
                rows_out.append(
                    {
                        "id": row["id"],
                        "user_id": row["user_id"],
                        "policy_type": row["policy_type"],
                        "policy_version": row["policy_version"],
                        "accepted_at": _ts_to_iso(row.get("accepted_at")),
                        "ip_hash": row.get("ip_hash") or "",
                        "user_agent": row.get("user_agent") or "",
                    }
                )

    run_in_savepoint(
        conn,
        "sp_commencys_consent_read",
        _read,
        logger=_LOGGER,
        ignore_missing_table=True,
        log_msg="user_consents read skipped (migration 013 pending)",
    )
    return rows_out


def pg_record_account_tombstone(conn: Any, entry: dict[str, Any]) -> None:
    deleted_at = str(entry.get("deleted_at") or _iso_now())
    run_in_savepoint(
        conn,
        "sp_commencys_tombstone_ins",
        lambda: conn.execute(
            """
            INSERT INTO public.deleted_account_tombstones (
                user_id, email_sha256, deleted_at, reason, actor, replayed_at
            ) VALUES (%s, %s, %s::timestamptz, %s, %s, %s::timestamptz)
            ON CONFLICT (user_id) DO UPDATE SET
                email_sha256 = EXCLUDED.email_sha256,
                deleted_at = EXCLUDED.deleted_at,
                reason = EXCLUDED.reason,
                actor = EXCLUDED.actor,
                replayed_at = COALESCE(EXCLUDED.replayed_at, public.deleted_account_tombstones.replayed_at)
            """,
            (
                str(entry["user_id"]),
                str(entry.get("email_sha256") or ""),
                deleted_at,
                str(entry.get("reason") or "self_delete"),
                str(entry.get("actor") or "self"),
                entry.get("replayed_at"),
            ),
        ),
        logger=_LOGGER,
        ignore_missing_table=True,
        log_msg="deleted_account_tombstones insert skipped (migration 013 pending)",
    )


def pg_load_account_tombstones(conn: Any) -> list[dict[str, Any]]:
    rows_out: list[dict[str, Any]] = []

    def _read() -> None:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT user_id, email_sha256, deleted_at, reason, actor, replayed_at
                FROM public.deleted_account_tombstones
                ORDER BY deleted_at DESC
                """
            )
            for row in cur.fetchall():
                rows_out.append(
                    {
                        "user_id": row["user_id"],
                        "email_sha256": row["email_sha256"],
                        "deleted_at": _ts_to_iso(row.get("deleted_at")),
                        "reason": row["reason"],
                        "actor": row["actor"],
                        "replayed_at": _ts_to_iso(row.get("replayed_at")),
                    }
                )

    run_in_savepoint(
        conn,
        "sp_commencys_tombstone_read",
        _read,
        logger=_LOGGER,
        ignore_missing_table=True,
        log_msg="deleted_account_tombstones read skipped (migration 013 pending)",
    )
    return rows_out


def pg_purge_expired_pdp_records(
    conn: Any,
    *,
    now_epoch: float,
    presence_cutoff_epoch: float,
) -> dict[str, int]:
    now_s = int(now_epoch)
    counts = {
        "purged_call_signals": 0,
        "purged_call_locks": 0,
        "purged_stale_presence": 0,
        "purged_sos_idempotency": 0,
    }
    specs = (
        ("sp_pdp_cs", "purged_call_signals", "DELETE FROM public.call_signals WHERE expires_at <= %s", (now_s,)),
        ("sp_pdp_cl", "purged_call_locks", "DELETE FROM public.call_locks WHERE expires_at <= %s", (now_s,)),
        (
            "sp_pdp_pr",
            "purged_stale_presence",
            "DELETE FROM public.user_presence WHERE is_online = FALSE AND updated_epoch < %s",
            (float(presence_cutoff_epoch),),
        ),
        (
            "sp_pdp_si",
            "purged_sos_idempotency",
            "DELETE FROM public.sos_idempotency WHERE expires_at <= to_timestamp(%s)",
            (float(now_epoch),),
        ),
    )
    for sp, key, sql, params in specs:

        def _exec(q: str = sql, p: tuple[Any, ...] = params, k: str = key) -> None:
            cur = conn.execute(q, p)
            counts[k] = max(0, int(getattr(cur, "rowcount", 0) or 0))

        run_in_savepoint(
            conn,
            sp,
            _exec,
            logger=_LOGGER,
            ignore_missing_table=True,
            ignore_missing_column=True,
            log_msg=f"PDP retention skip ({key})",
        )
    return counts


class PostgresPdpMixin:
    """Mixin exposing consent ledger and account deletion tombstones on PostgresStateStore."""

    def _run_tx_safe(self, label: str, fn: Any, *args: Any, default: Any = None, **kwargs: Any) -> Any: ...

    def record_user_consent(self, entry: dict[str, Any]) -> None:
        self._run_tx_safe("user_consents write", pg_record_user_consent, entry)

    def load_user_consents(self, user_id: str) -> list[dict[str, Any]]:
        return list(self._run_tx_safe("user_consents read", pg_load_user_consents, user_id, default=[]) or [])

    def record_account_tombstone(self, entry: dict[str, Any]) -> None:
        self._run_tx_safe("tombstones write", pg_record_account_tombstone, entry)

    def load_account_tombstones(self) -> list[dict[str, Any]]:
        return list(self._run_tx_safe("tombstones read", pg_load_account_tombstones, default=[]) or [])

    def purge_expired_pdp_records(self, *, now_epoch: float, presence_cutoff_epoch: float) -> dict[str, int]:
        return dict(
            self._run_tx_safe(
                "pdp retention purge",
                pg_purge_expired_pdp_records,
                now_epoch=now_epoch,
                presence_cutoff_epoch=presence_cutoff_epoch,
                default={},
            )
            or {}
        )
