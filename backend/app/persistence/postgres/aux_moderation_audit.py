"""PostgreSQL reported accounts, system config, and security audit ledger queries."""

from __future__ import annotations

import json
import logging
from typing import Any
from collections.abc import Mapping

from .sql_contracts import iso_or_none, run_in_savepoint

_LOGGER = logging.getLogger("commencys.postgres_moderation")


def pack_audit_detail(entry: Mapping[str, Any]) -> str:
    """Serialize audit detail JSON while preserving verified device_id across pre-009 PG schemas."""
    detail = dict(entry.get("detail") or {})
    did = str(entry.get("device_id") or "").strip()
    if did:
        detail["_device_id"] = did
    return json.dumps(detail)


def unpack_audit_row(row: dict[str, Any]) -> dict[str, Any]:
    """Hydrate optional top-level device_id cleanly without polluting returned audit detail."""
    raw_detail = row.get("detail")
    detail = json.loads(raw_detail) if isinstance(raw_detail, str) else dict(raw_detail or {})
    stored_did = row.get("device_id") or detail.pop("_device_id", None)
    row["detail"] = detail
    if stored_did:
        row["device_id"] = str(stored_did)
    else:
        row.pop("device_id", None)
    return row


def pg_load_admin_devices(conn: Any) -> list[dict[str, Any]]:
    def _query() -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM public.admin_devices ORDER BY last_seen_at DESC")
            return [
                {
                    "device_id": r["device_id"],
                    "owner_user_id": r["owner_user_id"],
                    "public_key_spki": r["public_key_spki"],
                    "platform": r.get("platform") or "",
                    "arch": r.get("arch") or "",
                    "registered_at": iso_or_none(r.get("registered_at")),
                    "last_seen_at": iso_or_none(r.get("last_seen_at")),
                    "revoked": bool(r.get("revoked")),
                }
                for r in cur.fetchall()
            ]

    return list(
        run_in_savepoint(
            conn,
            "sp_commencys_admin_dev_read",
            _query,
            logger=_LOGGER,
            ignore_missing_table=True,
            log_msg="admin_devices read fallback",
            default=[],
        )
        or []
    )


def pg_upsert_admin_device(conn: Any, entry: Mapping[str, Any]) -> None:
    sql = (
        "INSERT INTO public.admin_devices "
        "(device_id, owner_user_id, public_key_spki, platform, arch, registered_at, last_seen_at, revoked) "
        "VALUES (%s, %s, %s, %s, %s, %s::timestamptz, %s::timestamptz, %s) "
        "ON CONFLICT (device_id) DO UPDATE SET owner_user_id = EXCLUDED.owner_user_id, "
        "public_key_spki = EXCLUDED.public_key_spki, platform = EXCLUDED.platform, "
        "arch = EXCLUDED.arch, last_seen_at = EXCLUDED.last_seen_at, revoked = EXCLUDED.revoked"
    )
    params = (
        entry["device_id"],
        entry["owner_user_id"],
        entry["public_key_spki"],
        entry.get("platform") or "",
        entry.get("arch") or "",
        entry["registered_at"],
        entry["last_seen_at"],
        bool(entry.get("revoked")),
    )
    run_in_savepoint(
        conn,
        "sp_commencys_admin_dev_write",
        lambda: conn.execute(sql, params),
        logger=_LOGGER,
        ignore_missing_table=True,
        log_msg="admin_devices write skipped",
    )


class PostgresAdminDevicesMixin:
    """Mixin adding admin_devices persistence methods to PostgresStateStore."""

    _run_tx_safe: Any

    def load_admin_devices(self) -> list[dict[str, Any]]:
        return list(self._run_tx_safe("admin_devices read", pg_load_admin_devices, default=[]) or [])

    def upsert_admin_device(self, entry: Mapping[str, Any]) -> None:
        self._run_tx_safe("admin_devices write", pg_upsert_admin_device, entry)


def _decode_notifs(raw: Any) -> list[dict[str, Any]]:
    if isinstance(raw, str) and raw.strip():
        try:
            raw = json.loads(raw)
        except ValueError:
            return []
    return [dict(x) for x in raw if isinstance(x, Mapping)] if isinstance(raw, list) else []


def _exec_savepoint(conn: Any, sp: str, fn: Any, default: Any, msg: str) -> Any:
    return run_in_savepoint(conn, sp, fn, logger=_LOGGER, ignore_missing_table=True, log_msg=msg, default=default)


def pg_load_reported_accounts(conn: Any) -> list[dict[str, Any]]:
    def _q() -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM public.reported_accounts ORDER BY created_at DESC")
            return [
                {
                    "id": r["id"],
                    "reporter_user_id": r["reporter_user_id"],
                    "target_identifier": r.get("target_identifier") or r.get("target_user_id") or "",
                    "target_user_id": r.get("target_user_id") or None,
                    "incident_id": r.get("incident_id") or None,
                    "reason": r["reason"],
                    "status": r.get("status") or "Pending",
                    "admin_response": r.get("admin_response")
                    if r.get("admin_response") is not None
                    else (r.get("resolution_note") or ""),
                    "reviewed_by": r.get("reviewed_by") or None,
                    "created_at": iso_or_none(r.get("created_at")),
                    "reviewed_at": iso_or_none(
                        r.get("reviewed_at") if r.get("reviewed_at") is not None else r.get("resolved_at")
                    ),
                    "dismissed_by_admin": bool(r.get("dismissed_by_admin", False)),
                    "dispatched_notifications": _decode_notifs(r.get("dispatched_notifications")),
                }
                for r in cur.fetchall()
            ]

    return list(
        run_in_savepoint(
            conn, "sp_commencys_reported_read", _q, logger=_LOGGER, ignore_missing_table=True, reraise=True, default=[]
        )
        or []
    )


def pg_upsert_reported_account(conn: Any, e: Mapping[str, Any]) -> None:
    notifs_json = json.dumps(
        e.get("dispatched_notifications") if isinstance(e.get("dispatched_notifications"), list) else [],
        separators=(",", ":"),
    )
    conn.execute(
        "INSERT INTO public.reported_accounts (id, target_user_id, target_identifier, reporter_user_id, "
        "incident_id, reason, status, admin_response, reviewed_by, created_at, reviewed_at, "
        "dismissed_by_admin, dispatched_notifications) "
        "VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s::timestamptz, %s::timestamptz, %s, %s::jsonb) "
        "ON CONFLICT (id) DO UPDATE SET status = EXCLUDED.status, admin_response = EXCLUDED.admin_response, "
        "reviewed_by = EXCLUDED.reviewed_by, reviewed_at = EXCLUDED.reviewed_at, target_user_id = EXCLUDED.target_user_id, "
        "dismissed_by_admin = EXCLUDED.dismissed_by_admin, dispatched_notifications = EXCLUDED.dispatched_notifications",
        (
            e["id"],
            e.get("target_user_id") or None,
            e["target_identifier"],
            e["reporter_user_id"],
            e.get("incident_id") or "",
            e["reason"],
            e.get("status") or "Pending",
            e.get("admin_response") or "",
            e.get("reviewed_by") or None,
            e["created_at"],
            e.get("reviewed_at") or None,
            bool(e.get("dismissed_by_admin", False)),
            notifs_json,
        ),
    )


def pg_load_admin_config(conn: Any) -> dict[str, Any] | None:
    def _q() -> dict[str, Any] | None:
        with conn.cursor() as cur:
            cur.execute("SELECT value FROM public.system_config WHERE key = %s", ("admin_flows",))
            row = cur.fetchone()
        if not row:
            return None
        val = json.loads(row["value"]) if isinstance(row.get("value"), str) else row.get("value")
        return dict(val) if isinstance(val, Mapping) else None

    return _exec_savepoint(conn, "sp_commencys_syscfg_read", _q, None, "Failed to load admin config")


def pg_save_admin_config(conn: Any, flows: Mapping[str, Any]) -> None:
    _exec_savepoint(
        conn,
        "sp_commencys_syscfg_write",
        lambda: conn.execute(
            "INSERT INTO public.system_config (key, value, updated_at) VALUES (%s, %s::jsonb, NOW()) "
            "ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = NOW()",
            ("admin_flows", json.dumps(dict(flows))),
        ),
        None,
        "Failed to save admin config",
    )


def pg_append_security_audit(conn: Any, event: Mapping[str, Any]) -> None:
    _exec_savepoint(
        conn,
        "sp_commencys_secaudit_write",
        lambda: conn.execute(
            "INSERT INTO public.security_audit_log (seq, incident_id, actor, action, model_version, "
            "at, detail, surface, ip, fingerprint, prev_hash, entry_hash) "
            "VALUES (%s, %s, %s, %s, %s, %s::timestamptz, %s::jsonb, %s, %s, %s, %s, %s) ON CONFLICT DO NOTHING",
            (
                event.get("seq"),
                event.get("incident_id") or "SYSTEM-ADMIN",
                event["actor"],
                event["action"],
                event.get("model_version"),
                event["at"],
                pack_audit_detail(event),
                event.get("surface") or "admin_web",
                event.get("ip"),
                event.get("fingerprint"),
                event["prev_hash"],
                event["entry_hash"],
            ),
        ),
        None,
        "security_audit_log append skipped",
    )


def pg_load_security_audit(conn: Any) -> list[dict[str, Any]]:
    def _q() -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM public.security_audit_log ORDER BY seq ASC")
            rows = cur.fetchall()
        return [
            unpack_audit_row(
                {
                    "seq": r["seq"],
                    "incident_id": r["incident_id"],
                    "actor": r["actor"],
                    "action": r["action"],
                    "model_version": r.get("model_version"),
                    "at": iso_or_none(r.get("at")),
                    "detail": r.get("detail"),
                    "device_id": r.get("device_id"),
                    "surface": r.get("surface") or "admin_web",
                    "ip": r.get("ip"),
                    "fingerprint": r.get("fingerprint"),
                    "prev_hash": r.get("prev_hash"),
                    "entry_hash": r.get("entry_hash"),
                }
            )
            for r in rows
        ]

    return _exec_savepoint(conn, "sp_commencys_secaudit_read", _q, [], "security_audit_log read fallback")
