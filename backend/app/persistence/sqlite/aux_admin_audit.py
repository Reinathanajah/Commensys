"""SQLite reported accounts, admin system config, and security audit ledger helpers."""

from __future__ import annotations

import json
import sqlite3
from typing import Any
from collections.abc import Mapping
from datetime import UTC


def _parse_json_list(raw: Any) -> list[dict[str, Any]]:
    if isinstance(raw, list):
        return [dict(x) for x in raw if isinstance(x, dict)]
    if isinstance(raw, str) and raw.strip():
        try:
            parsed = json.loads(raw)
            return [dict(x) for x in parsed if isinstance(x, dict)] if isinstance(parsed, list) else []
        except ValueError:
            return []
    return []


def sqlite_load_reported_accounts(conn: sqlite3.Connection) -> list[dict[str, Any]]:
    rows = conn.execute("SELECT * FROM reported_accounts ORDER BY created_at DESC").fetchall()
    out: list[dict[str, Any]] = []
    for row in rows:
        item = dict(row)
        item["dismissed_by_admin"] = bool(item.get("dismissed_by_admin"))
        item["dispatched_notifications"] = _parse_json_list(item.get("dispatched_notifications"))
        out.append(item)
    return out


def sqlite_upsert_reported_account(conn: sqlite3.Connection, entry: dict[str, Any]) -> None:
    notifs = entry.get("dispatched_notifications")
    notifs_json = json.dumps(notifs if isinstance(notifs, list) else [], separators=(",", ":"))
    with conn:
        conn.execute(
            "INSERT INTO reported_accounts "
            "(id, reporter_user_id, target_identifier, target_user_id, incident_id, reason, "
            "status, admin_response, reviewed_by, created_at, reviewed_at, dismissed_by_admin, dispatched_notifications) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT(id) DO UPDATE SET status = excluded.status, "
            "admin_response = excluded.admin_response, reviewed_by = excluded.reviewed_by, "
            "reviewed_at = excluded.reviewed_at, target_user_id = excluded.target_user_id, "
            "dismissed_by_admin = excluded.dismissed_by_admin, "
            "dispatched_notifications = excluded.dispatched_notifications",
            (
                entry["id"],
                entry["reporter_user_id"],
                entry["target_identifier"],
                entry.get("target_user_id") or None,
                entry.get("incident_id") or None,
                entry["reason"],
                entry.get("status") or "Pending",
                entry.get("admin_response") or "",
                entry.get("reviewed_by") or None,
                entry["created_at"],
                entry.get("reviewed_at") or None,
                1 if entry.get("dismissed_by_admin") else 0,
                notifs_json,
            ),
        )


def sqlite_load_admin_config(conn: sqlite3.Connection) -> dict[str, Any] | None:
    row = conn.execute("SELECT value FROM system_config WHERE key = ?", ("admin_flows",)).fetchone()
    if row is None:
        return None
    parsed = json.loads(row["value"])
    return parsed if isinstance(parsed, dict) else None


def sqlite_save_admin_config(conn: sqlite3.Connection, flows: dict[str, Any]) -> None:
    updated_at = str(flows.get("updated_at") or "")
    with conn:
        conn.execute(
            "INSERT INTO system_config (key, value, updated_at) VALUES (?, ?, ?) "
            "ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at",
            ("admin_flows", json.dumps(flows), updated_at),
        )


def sqlite_load_deleted_email_cooldowns(conn: sqlite3.Connection) -> dict[str, float]:
    row = conn.execute("SELECT value FROM system_config WHERE key = ?", ("deleted_email_cooldowns",)).fetchone()
    if row is None:
        return {}
    parsed = json.loads(row["value"])
    return {str(k): float(v) for k, v in parsed.items()} if isinstance(parsed, dict) else {}


def sqlite_save_deleted_email_cooldowns(conn: sqlite3.Connection, cooldowns: dict[str, float]) -> None:
    from datetime import datetime

    updated_at = datetime.now(UTC).isoformat()
    with conn:
        conn.execute(
            "INSERT INTO system_config (key, value, updated_at) VALUES (?, ?, ?) "
            "ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at",
            ("deleted_email_cooldowns", json.dumps(dict(cooldowns)), updated_at),
        )


def sqlite_load_password_history(conn: sqlite3.Connection) -> dict[str, list[str]]:
    row = conn.execute("SELECT value FROM system_config WHERE key = ?", ("password_history",)).fetchone()
    if row is None:
        return {}
    parsed = json.loads(row["value"])
    if not isinstance(parsed, dict):
        return {}
    return {str(k): [str(h) for h in v if isinstance(h, str) and h] for k, v in parsed.items() if isinstance(v, list)}


def sqlite_save_password_history(conn: sqlite3.Connection, history: dict[str, list[str]]) -> None:
    from datetime import datetime

    updated_at = datetime.now(UTC).isoformat()
    with conn:
        conn.execute(
            "INSERT INTO system_config (key, value, updated_at) VALUES (?, ?, ?) "
            "ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at",
            ("password_history", json.dumps({str(k): list(v) for k, v in history.items()}), updated_at),
        )


def sqlite_append_security_audit(conn: sqlite3.Connection, event: dict[str, Any]) -> None:
    with conn:
        conn.execute(
            "INSERT INTO security_audit_log "
            "(seq, incident_id, actor, action, model_version, at, detail, surface, ip, fingerprint, prev_hash, entry_hash, device_id) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(seq) DO NOTHING",
            (
                event.get("seq"),
                event.get("incident_id") or "SYSTEM-ADMIN",
                event["actor"],
                event["action"],
                event.get("model_version"),
                event["at"],
                json.dumps(event.get("detail") or {}),
                event.get("surface") or "admin_web",
                event.get("ip"),
                event.get("fingerprint"),
                event["prev_hash"],
                event["entry_hash"],
                event.get("device_id"),
            ),
        )


def sqlite_load_security_audit(conn: sqlite3.Connection) -> list[dict[str, Any]]:
    rows = conn.execute("SELECT * FROM security_audit_log ORDER BY seq ASC").fetchall()
    return [
        {
            "seq": row["seq"],
            "incident_id": row["incident_id"],
            "actor": row["actor"],
            "action": row["action"],
            "model_version": row["model_version"],
            "at": row["at"],
            "detail": json.loads(row["detail"]),
            "surface": row["surface"],
            "ip": row["ip"],
            "fingerprint": row["fingerprint"],
            "prev_hash": row["prev_hash"],
            "entry_hash": row["entry_hash"],
            **({"device_id": row["device_id"]} if "device_id" in row.keys() and row["device_id"] else {}),
        }
        for row in rows
    ]


def _sqlite_load_devices(conn: sqlite3.Connection) -> list[dict[str, Any]]:
    rows = conn.execute("SELECT * FROM admin_devices ORDER BY last_seen_at DESC").fetchall()
    return [
        {
            "device_id": row["device_id"],
            "owner_user_id": row["owner_user_id"],
            "public_key_spki": row["public_key_spki"],
            "platform": row["platform"] or "",
            "arch": row["arch"] or "",
            "registered_at": row["registered_at"],
            "last_seen_at": row["last_seen_at"],
            "revoked": bool(row["revoked"]),
        }
        for row in rows
    ]


def _sqlite_upsert_device(conn: sqlite3.Connection, entry: Mapping[str, Any]) -> None:
    with conn:
        conn.execute(
            "INSERT INTO admin_devices "
            "(device_id, owner_user_id, public_key_spki, platform, arch, registered_at, last_seen_at, revoked) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT(device_id) DO UPDATE SET owner_user_id = excluded.owner_user_id, "
            "public_key_spki = excluded.public_key_spki, platform = excluded.platform, "
            "arch = excluded.arch, last_seen_at = excluded.last_seen_at, revoked = excluded.revoked",
            (
                entry["device_id"],
                entry["owner_user_id"],
                entry["public_key_spki"],
                entry.get("platform") or "",
                entry.get("arch") or "",
                entry["registered_at"],
                entry["last_seen_at"],
                1 if entry.get("revoked") else 0,
            ),
        )


class SqliteAdminDevicesMixin:
    """Mixin adding admin_devices load & upsert methods to SQLiteStateStore."""

    _run: Any

    def load_admin_devices(self) -> list[dict[str, Any]]:
        return list(self._run("admin_devices read", _sqlite_load_devices))

    def upsert_admin_device(self, entry: Mapping[str, Any]) -> None:
        self._run("admin_devices write", _sqlite_upsert_device, entry)
