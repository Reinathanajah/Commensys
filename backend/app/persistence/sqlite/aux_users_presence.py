"""SQLite user & real-time telemetry presence persistence helpers."""

from __future__ import annotations

from datetime import datetime, UTC
import json
import sqlite3
from typing import Any


def _parse_profile_json(raw: Any) -> dict[str, Any]:
    if isinstance(raw, str) and raw.strip():
        try:
            loaded = json.loads(raw)
            return dict(loaded) if isinstance(loaded, dict) else {}
        except ValueError:
            return {}
    return dict(raw) if isinstance(raw, dict) else {}


def sqlite_load_users(conn: sqlite3.Connection) -> list[dict[str, Any]]:
    rows = conn.execute("SELECT * FROM users").fetchall()
    return [
        {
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
        for row in rows
    ]


def sqlite_upsert_user(conn: sqlite3.Connection, user: dict[str, Any]) -> None:
    with conn:
        conn.execute(
            "INSERT INTO users (id, username, display_name, password_hash, phone, email, role, "
            "verified, bio, linkedin, instagram, facebook, avatar_data, is_dummy, protected, "
            "initial_lat, initial_lng, created_at, updated_at) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT(id) DO UPDATE SET "
            "username = excluded.username, display_name = excluded.display_name, "
            "password_hash = excluded.password_hash, phone = excluded.phone, email = excluded.email, "
            "role = excluded.role, verified = excluded.verified, bio = excluded.bio, "
            "linkedin = excluded.linkedin, instagram = excluded.instagram, facebook = excluded.facebook, "
            "avatar_data = excluded.avatar_data, "
            "is_dummy = excluded.is_dummy, protected = excluded.protected, "
            "initial_lat = excluded.initial_lat, initial_lng = excluded.initial_lng, "
            "created_at = COALESCE(users.created_at, excluded.created_at), updated_at = excluded.updated_at",
            (
                user["id"],
                user["username"],
                user.get("display_name") or user["username"],
                user["password_hash"],
                user.get("phone"),
                user.get("email"),
                user["role"],
                1 if user.get("verified", True) else 0,
                user.get("bio"),
                user.get("linkedin"),
                user.get("instagram"),
                user.get("facebook"),
                user.get("avatar_data"),
                1 if user.get("is_dummy", False) else 0,
                1 if user.get("protected", False) else 0,
                user.get("initial_lat"),
                user.get("initial_lng"),
                user.get("created_at"),
                user.get("updated_at"),
            ),
        )


def sqlite_load_user_surveys(conn: sqlite3.Connection) -> list[dict[str, Any]]:
    rows = conn.execute("SELECT * FROM user_surveys").fetchall()
    return [
        {
            "user_id": row["user_id"],
            "profession": row["profession"] or "",
            "interest_text": row["interest_text"] or "",
            "survey_completed": bool(row["survey_completed"]),
            "survey_completed_at": row["survey_completed_at"],
            "survey_profile": _parse_profile_json(row["survey_profile"]),
            "offer_opt_in": bool(row["offer_opt_in"]),
            "updated_at": row["updated_at"],
        }
        for row in rows
    ]


def sqlite_upsert_user_survey(conn: sqlite3.Connection, survey: dict[str, Any]) -> None:
    prof_json = json.dumps(survey.get("survey_profile") or {}, ensure_ascii=False, separators=(",", ":"))
    with conn:
        conn.execute(
            "INSERT INTO user_surveys (user_id, profession, interest_text, survey_completed, survey_completed_at, "
            "survey_profile, offer_opt_in, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT(user_id) DO UPDATE SET profession = excluded.profession, interest_text = excluded.interest_text, "
            "survey_completed = excluded.survey_completed, survey_completed_at = excluded.survey_completed_at, "
            "survey_profile = excluded.survey_profile, offer_opt_in = excluded.offer_opt_in, updated_at = excluded.updated_at",
            (
                survey["user_id"],
                str(survey.get("profession") or ""),
                str(survey.get("interest_text") or ""),
                1 if survey.get("survey_completed", False) else 0,
                survey.get("survey_completed_at"),
                prof_json,
                1 if survey.get("offer_opt_in", True) else 0,
                survey.get("updated_at"),
            ),
        )


def sqlite_delete_user(conn: sqlite3.Connection, user_id: str) -> None:
    with conn:
        conn.execute("DELETE FROM user_surveys WHERE user_id = ?", (user_id,))
        conn.execute("DELETE FROM user_blocks WHERE blocker_id = ? OR blocked_id = ?", (user_id, user_id))
        conn.execute("DELETE FROM user_mutes WHERE muter_id = ? OR muted_id = ?", (user_id, user_id))
        conn.execute("DELETE FROM event_call_blocks WHERE blocker_id = ? OR blocked_id = ?", (user_id, user_id))
        conn.execute("DELETE FROM user_encounters WHERE viewer_id = ? OR target_id = ?", (user_id, user_id))
        conn.execute("DELETE FROM user_timezones WHERE user_id = ?", (user_id,))
        conn.execute("DELETE FROM call_locks WHERE user_id = ? OR peer_user_id = ?", (user_id, user_id))
        conn.execute("DELETE FROM call_signals WHERE from_user_id = ? OR to_user_id = ?", (user_id, user_id))
        conn.execute("DELETE FROM users WHERE id = ?", (user_id,))
        conn.execute("DELETE FROM user_presence WHERE user_id = ?", (user_id,))


def sqlite_load_presence(conn: sqlite3.Connection) -> list[dict[str, Any]]:
    rows = conn.execute("SELECT * FROM user_presence").fetchall()
    return [
        {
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
        for row in rows
    ]


def sqlite_upsert_presence(conn: sqlite3.Connection, entry: dict[str, Any]) -> None:
    with conn:
        conn.execute(
            "INSERT INTO user_presence "
            "(user_id, username, display_name, role, latitude, longitude, accuracy_m, heading, "
            "speed_mps, incident_id, client_surface, device_id, location_source, updated_at, updated_epoch, is_online) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT(user_id) DO UPDATE SET "
            "username = excluded.username, display_name = excluded.display_name, role = excluded.role, "
            "latitude = excluded.latitude, longitude = excluded.longitude, accuracy_m = excluded.accuracy_m, "
            "heading = excluded.heading, speed_mps = excluded.speed_mps, incident_id = excluded.incident_id, "
            "client_surface = excluded.client_surface, device_id = excluded.device_id, "
            "location_source = excluded.location_source, updated_at = excluded.updated_at, "
            "updated_epoch = excluded.updated_epoch, is_online = excluded.is_online",
            (
                entry["user_id"],
                entry["username"],
                entry.get("display_name") or entry["username"],
                entry["role"],
                float(entry["latitude"]),
                float(entry["longitude"]),
                entry.get("accuracy_m"),
                entry.get("heading"),
                entry.get("speed_mps"),
                entry.get("incident_id"),
                entry.get("client_surface"),
                entry.get("device_id"),
                entry["location_source"],
                entry["updated_at"],
                float(entry["updated_epoch"]),
                1 if entry.get("is_online", True) else 0,
            ),
        )


def sqlite_set_presence_offline(conn: sqlite3.Connection, user_id: str) -> None:
    with conn:
        conn.execute("UPDATE user_presence SET is_online = 0 WHERE user_id = ?", (user_id,))


def _iso_now() -> str:
    return datetime.now(UTC).isoformat()


class SqliteRelationsMixin:
    """SQLite persistence mixin for durable user blocks, mutes, and timezones."""

    _run: Any

    def load_user_blocks(self) -> list[tuple[str, str]]:
        return list(
            self._run(
                "user_blocks read",
                lambda c: [
                    (str(r[0]), str(r[1]))
                    for r in c.execute("SELECT blocker_id, blocked_id FROM user_blocks").fetchall()
                ],
            )
        )

    def upsert_user_block(self, blocker_id: str, blocked_id: str) -> None:
        def _w(c: sqlite3.Connection) -> None:
            with c:
                c.execute(
                    "INSERT INTO user_blocks (blocker_id, blocked_id, created_at) VALUES (?, ?, ?) ON CONFLICT(blocker_id, blocked_id) DO NOTHING",
                    (blocker_id, blocked_id, _iso_now()),
                )

        self._run("user_blocks write", _w)

    def delete_user_block(self, blocker_id: str, blocked_id: str) -> None:
        def _d(c: sqlite3.Connection) -> None:
            with c:
                c.execute("DELETE FROM user_blocks WHERE blocker_id = ? AND blocked_id = ?", (blocker_id, blocked_id))

        self._run("user_blocks delete", _d)

    def load_user_mutes(self) -> list[tuple[str, str]]:
        return list(
            self._run(
                "user_mutes read",
                lambda c: [
                    (str(r[0]), str(r[1])) for r in c.execute("SELECT muter_id, muted_id FROM user_mutes").fetchall()
                ],
            )
        )

    def upsert_user_mute(self, muter_id: str, muted_id: str) -> None:
        def _w(c: sqlite3.Connection) -> None:
            with c:
                c.execute(
                    "INSERT INTO user_mutes (muter_id, muted_id, created_at) VALUES (?, ?, ?) ON CONFLICT(muter_id, muted_id) DO NOTHING",
                    (muter_id, muted_id, _iso_now()),
                )

        self._run("user_mutes write", _w)

    def delete_user_mute(self, muter_id: str, muted_id: str) -> None:
        def _d(c: sqlite3.Connection) -> None:
            with c:
                c.execute("DELETE FROM user_mutes WHERE muter_id = ? AND muted_id = ?", (muter_id, muted_id))

        self._run("user_mutes delete", _d)

    def load_user_timezones(self) -> dict[str, tuple[int, str]]:
        def _q(c: sqlite3.Connection) -> dict[str, tuple[int, str]]:
            return {
                str(r[0]): (int(r[1]), str(r[2] or ""))
                for r in c.execute("SELECT user_id, tz_offset_minutes, tz_name FROM user_timezones").fetchall()
            }

        return dict(self._run("user_timezones read", _q))

    def upsert_user_timezone(self, user_id: str, tz_offset_minutes: int, tz_name: str = "") -> None:
        def _w(c: sqlite3.Connection) -> None:
            with c:
                c.execute(
                    "INSERT INTO user_timezones (user_id, tz_offset_minutes, tz_name, updated_at) VALUES (?, ?, ?, ?) "
                    "ON CONFLICT(user_id) DO UPDATE SET tz_offset_minutes = excluded.tz_offset_minutes, tz_name = excluded.tz_name, updated_at = excluded.updated_at",
                    (user_id, int(tz_offset_minutes), str(tz_name or "")[:64], _iso_now()),
                )

        self._run("user_timezones write", _w)
