"""SQLite optimistic concurrency (`version`), point lookups, & atomic store transactions."""

from __future__ import annotations

from datetime import datetime, UTC
import json
import sqlite3
import time
from typing import Any
from collections.abc import Mapping, MutableMapping

from ..storage import StateConflictError
from .aux_users_presence import _parse_profile_json


def _utc_now_iso() -> str:
    return datetime.now(UTC).isoformat()


def _row_to_user(row: sqlite3.Row) -> dict[str, Any]:
    return {
        "id": row["id"],
        "username": row["username"],
        "display_name": row["display_name"],
        "password_hash": row["password_hash"],
        "phone": row["phone"],
        "email": row["email"],
        "role": row["role"],
        "verified": bool(row["verified"]),
        "bio": row["bio"],
        "linkedin": row["linkedin"] if "linkedin" in row.keys() else None,
        "instagram": row["instagram"],
        "facebook": row["facebook"] if "facebook" in row.keys() else None,
        "avatar_data": row["avatar_data"],
        "is_dummy": bool(row["is_dummy"]),
        "protected": bool(row["protected"]),
        "initial_lat": row["initial_lat"],
        "initial_lng": row["initial_lng"],
        "created_at": row["created_at"],
        "updated_at": row["updated_at"],
    }


def sqlite_load_user_by_id(conn: sqlite3.Connection, user_id: str) -> dict[str, Any] | None:
    row = conn.execute("SELECT * FROM users WHERE id = ?", (user_id,)).fetchone()
    return _row_to_user(row) if row is not None else None


def sqlite_load_user_candidates(
    conn: sqlite3.Connection, identifier: str, *, phone_variants: tuple[str, ...] = ()
) -> list[dict[str, Any]]:
    needle = identifier.strip()
    if not needle:
        return []
    low = needle.lower()
    clauses = ["id = ?", "LOWER(username) = ?", "LOWER(email) = ?", "LOWER(TRIM(display_name)) = ?", "phone = ?"]
    params: list[Any] = [needle, low, low, low, needle]
    for variant in phone_variants:
        if variant and variant != needle:
            clauses.append("phone = ?")
            params.append(variant)
    rows = conn.execute(f"SELECT * FROM users WHERE {' OR '.join(clauses)} LIMIT 10", params).fetchall()  # nosec B608  # noqa: S608
    return [_row_to_user(r) for r in rows]


def sqlite_load_user_survey(conn: sqlite3.Connection, user_id: str) -> dict[str, Any] | None:
    row = conn.execute("SELECT * FROM user_surveys WHERE user_id = ?", (user_id,)).fetchone()
    if row is None:
        return None
    return {
        "user_id": row["user_id"],
        "profession": row["profession"] or "",
        "interest_text": row["interest_text"] or "",
        "survey_completed": bool(row["survey_completed"]),
        "survey_completed_at": row["survey_completed_at"],
        "survey_profile": _parse_profile_json(row["survey_profile"]),
        "offer_opt_in": bool(row["offer_opt_in"]),
        "updated_at": row["updated_at"],
    }


def sqlite_load_presence_by_user(conn: sqlite3.Connection, user_id: str) -> dict[str, Any] | None:
    row = conn.execute("SELECT * FROM user_presence WHERE user_id = ?", (user_id,)).fetchone()
    if row is None:
        return None
    return {
        "user_id": row["user_id"],
        "username": row["username"],
        "display_name": row["display_name"],
        "role": row["role"],
        "latitude": float(row["latitude"]),
        "longitude": float(row["longitude"]),
        "accuracy_m": row["accuracy_m"],
        "heading": row["heading"],
        "speed_mps": row["speed_mps"],
        "incident_id": row["incident_id"],
        "client_surface": row["client_surface"],
        "device_id": row["device_id"],
        "location_source": row["location_source"],
        "updated_at": row["updated_at"],
        "updated_epoch": float(row["updated_epoch"]),
        "is_online": bool(row["is_online"]),
    }


def sqlite_load_reported_account_by_id(conn: sqlite3.Connection, report_id: str) -> dict[str, Any] | None:
    row = conn.execute("SELECT * FROM reported_accounts WHERE id = ?", (report_id,)).fetchone()
    if row is None:
        return None
    item = dict(row)
    item["dismissed_by_admin"] = bool(item.get("dismissed_by_admin"))
    raw_notifs = item.get("dispatched_notifications")
    if isinstance(raw_notifs, str):
        try:
            parsed = json.loads(raw_notifs)
            item["dispatched_notifications"] = (
                [dict(x) for x in parsed if isinstance(x, Mapping)] if isinstance(parsed, list) else []
            )
        except ValueError:
            item["dispatched_notifications"] = []
    return item


def sqlite_commit_incident_row(
    conn: sqlite3.Connection,
    ticket_id: str,
    ticket: MutableMapping[str, Any],
    *,
    clean_payload_json: str,
    conflict_cls: type[Exception],
) -> int:
    """Persist SQLite incident row enforcing optimistic version check on updates."""
    raw_expected = ticket.get("_persisted_version")
    now_iso = _utc_now_iso()
    if raw_expected is None:
        next_ver = max(1, int(ticket.get("version") or 1))
        conn.execute(
            "INSERT INTO incidents (id, payload, version, updated_at) VALUES (?, ?, ?, ?) "
            "ON CONFLICT(id) DO UPDATE SET payload = excluded.payload, version = excluded.version, updated_at = excluded.updated_at",
            (ticket_id, clean_payload_json, next_ver, now_iso),
        )
        return next_ver

    expected_ver = max(1, int(raw_expected))
    next_ver = max(expected_ver + 1, int(ticket.get("version") or (expected_ver + 1)))
    cur = conn.execute(
        "UPDATE incidents SET payload = ?, version = ?, updated_at = ? WHERE id = ? AND COALESCE(version, 1) = ?",
        (clean_payload_json, next_ver, now_iso, ticket_id, expected_ver),
    )
    if cur.rowcount == 0:
        exists = conn.execute("SELECT COALESCE(version, 1) FROM incidents WHERE id = ?", (ticket_id,)).fetchone()
        if exists is not None:
            raise conflict_cls(
                f"Concurrent update on incident {ticket_id}: expected version {expected_ver}, found {exists[0]}"
            )
        conn.execute(
            "INSERT INTO incidents (id, payload, version, updated_at) VALUES (?, ?, ?, ?)",
            (ticket_id, clean_payload_json, next_ver, now_iso),
        )
    return next_ver


class SqlitePointLookupMixin:
    """Point-lookup mixin for SQLiteStateStore without bloating storage.py."""

    def load_user_by_id(self: Any, user_id: str) -> dict[str, Any] | None:
        return self._run("user point read", sqlite_load_user_by_id, user_id)

    def load_user_candidates(
        self: Any, identifier: str, *, phone_variants: tuple[str, ...] = ()
    ) -> list[dict[str, Any]]:
        return self._run("user lookup", sqlite_load_user_candidates, identifier, phone_variants=phone_variants)

    def load_user_survey(self: Any, user_id: str) -> dict[str, Any] | None:
        return self._run("user_survey point read", sqlite_load_user_survey, user_id)

    def load_presence_by_user(self: Any, user_id: str) -> dict[str, Any] | None:
        return self._run("presence point read", sqlite_load_presence_by_user, user_id)

    def load_reported_account_by_id(self: Any, report_id: str) -> dict[str, Any] | None:
        return self._run("reported_account point read", sqlite_load_reported_account_by_id, report_id)


def _hydrate_loaded_ticket(raw_payload: str, row_version: Any = None) -> dict[str, Any]:
    ticket = json.loads(raw_payload)
    ver = max(1, int(row_version if row_version is not None else (ticket.get("version") or 1)))
    ticket["version"] = ver
    ticket["_persisted_version"] = ver
    return ticket


def sqlite_load_ticket(conn: sqlite3.Connection, ticket_id: str) -> dict[str, Any] | None:
    row = conn.execute("SELECT payload, version FROM incidents WHERE id = ?", (ticket_id,)).fetchone()
    return _hydrate_loaded_ticket(row["payload"], row["version"]) if row is not None else None


def sqlite_load_state(
    conn: sqlite3.Connection,
) -> tuple[dict[str, dict[str, Any]], list[dict[str, Any]], dict[str, tuple[str, str, float]]]:
    with conn:
        incidents = {
            row["id"]: _hydrate_loaded_ticket(row["payload"], row["version"])
            for row in conn.execute("SELECT id, payload, version FROM incidents")
        }
        audit = [
            {
                "seq": row["seq"],
                "incident_id": row["incident_id"],
                "actor": row["actor"],
                "action": row["action"],
                "model_version": row["model_version"],
                "detail": json.loads(row["detail"]),
                "at": row["at"],
                **({"device_id": row["device_id"]} if "device_id" in row.keys() and row["device_id"] else {}),
            }
            for row in conn.execute("SELECT * FROM audit_log ORDER BY seq")
        ]
        now = time.time()
        idempotency = {
            row["key"]: (row["request_hash"], row["ticket_id"], float(row["expires_at"]))
            for row in conn.execute("SELECT * FROM sos_idempotency WHERE expires_at > ?", (now,))
        }
    return incidents, audit, idempotency


def sqlite_commit_change(
    conn: sqlite3.Connection,
    ticket_id: str,
    ticket: dict[str, Any],
    audit_entry: dict[str, Any],
    *,
    idempotency_key: str | None = None,
    idempotency_value: tuple[str, str, float] | None = None,
    deliveries: list[dict[str, Any]] | None = None,
) -> None:
    with conn:
        clean_json = json.dumps({k: v for k, v in ticket.items() if k != "_persisted_version"})
        next_ver = sqlite_commit_incident_row(
            conn, ticket_id, ticket, clean_payload_json=clean_json, conflict_cls=StateConflictError
        )
        conn.execute(
            "INSERT INTO audit_log (incident_id, actor, action, model_version, detail, at, device_id) "
            "VALUES (?, ?, ?, ?, ?, ?, ?)",
            (
                audit_entry["incident_id"],
                audit_entry["actor"],
                audit_entry["action"],
                audit_entry.get("model_version"),
                json.dumps(audit_entry.get("detail", {})),
                audit_entry["at"],
                audit_entry.get("device_id"),
            ),
        )
        for delivery in deliveries or []:
            conn.execute(
                "INSERT INTO notification_deliveries "
                "(id, offer_id, channel, status, attempted_at, delivered_at) "
                "VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO NOTHING",
                (
                    delivery["id"],
                    delivery["offer_id"],
                    delivery["channel"],
                    delivery["status"],
                    delivery["attempted_at"],
                    delivery.get("delivered_at"),
                ),
            )
        if idempotency_key is not None and idempotency_value is not None:
            request_hash, stored_ticket_id, expires_at = idempotency_value
            conn.execute(
                "INSERT INTO sos_idempotency (key, request_hash, ticket_id, expires_at) VALUES (?, ?, ?, ?) "
                "ON CONFLICT(key) DO UPDATE SET request_hash = excluded.request_hash, "
                "ticket_id = excluded.ticket_id, expires_at = excluded.expires_at",
                (idempotency_key, request_hash, stored_ticket_id, expires_at),
            )
    ticket["version"] = next_ver
    ticket["_persisted_version"] = next_ver


def sqlite_commit_batch(
    conn: sqlite3.Connection,
    tickets: list[dict[str, Any]],
    audit_entry: dict[str, Any],
) -> None:
    if not tickets:
        return
    committed: list[tuple[dict[str, Any], int]] = []
    with conn:
        for item in tickets:
            clean_json = json.dumps({k: v for k, v in item.items() if k != "_persisted_version"})
            next_ver = sqlite_commit_incident_row(
                conn, str(item["id"]), item, clean_payload_json=clean_json, conflict_cls=StateConflictError
            )
            committed.append((item, next_ver))
        conn.execute(
            "INSERT INTO audit_log (incident_id, actor, action, model_version, detail, at, device_id) "
            "VALUES (?, ?, ?, ?, ?, ?, ?)",
            (
                audit_entry["incident_id"],
                audit_entry["actor"],
                audit_entry["action"],
                audit_entry.get("model_version"),
                json.dumps(audit_entry.get("detail", {})),
                audit_entry["at"],
                audit_entry.get("device_id"),
            ),
        )
    for item, ver in committed:
        item["version"] = ver
        item["_persisted_version"] = ver
