"""SQLite DDL schema, pragmatic WAL/busy_timeout configuration, and column upgrades."""

from __future__ import annotations

import sqlite3
from pathlib import Path

_SQLITE_SCHEMA = """
CREATE TABLE IF NOT EXISTS incidents (
    id TEXT PRIMARY KEY,
    payload TEXT NOT NULL,
    version INTEGER NOT NULL DEFAULT 1,
    updated_at TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS audit_log (
    seq INTEGER PRIMARY KEY AUTOINCREMENT, incident_id TEXT NOT NULL, actor TEXT NOT NULL,
    action TEXT NOT NULL, model_version TEXT, detail TEXT NOT NULL, at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS sos_idempotency (
    key TEXT PRIMARY KEY, request_hash TEXT NOT NULL, ticket_id TEXT NOT NULL, expires_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS notification_deliveries (
    id TEXT PRIMARY KEY, offer_id TEXT NOT NULL, channel TEXT NOT NULL,
    status TEXT NOT NULL, attempted_at TEXT NOT NULL, delivered_at TEXT
);
CREATE TABLE IF NOT EXISTS users (
    id TEXT PRIMARY KEY, username TEXT NOT NULL UNIQUE, display_name TEXT NOT NULL,
    password_hash TEXT NOT NULL, phone TEXT, email TEXT, role TEXT NOT NULL,
    verified INTEGER NOT NULL DEFAULT 1, bio TEXT, linkedin TEXT, instagram TEXT, facebook TEXT,
    avatar_data TEXT,
    is_dummy INTEGER NOT NULL DEFAULT 0, protected INTEGER NOT NULL DEFAULT 0,
    initial_lat REAL, initial_lng REAL, created_at TEXT, updated_at TEXT
);
CREATE TABLE IF NOT EXISTS user_surveys (
    user_id TEXT PRIMARY KEY, profession TEXT NOT NULL DEFAULT '', interest_text TEXT NOT NULL DEFAULT '',
    survey_completed INTEGER NOT NULL DEFAULT 0, survey_completed_at TEXT,
    survey_profile TEXT NOT NULL DEFAULT '{}', offer_opt_in INTEGER NOT NULL DEFAULT 1, updated_at TEXT
);
CREATE TABLE IF NOT EXISTS user_presence (
    user_id TEXT PRIMARY KEY, username TEXT NOT NULL, display_name TEXT NOT NULL, role TEXT NOT NULL,
    latitude REAL NOT NULL, longitude REAL NOT NULL, accuracy_m REAL,
    heading REAL, speed_mps REAL, incident_id TEXT, client_surface TEXT, device_id TEXT,
    location_source TEXT NOT NULL, updated_at TEXT NOT NULL, updated_epoch REAL NOT NULL,
    is_online INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE IF NOT EXISTS system_config (key TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS reported_accounts (
    id TEXT PRIMARY KEY, reporter_user_id TEXT NOT NULL, target_identifier TEXT NOT NULL,
    target_user_id TEXT, incident_id TEXT, reason TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'Pending', admin_response TEXT NOT NULL DEFAULT '',
    reviewed_by TEXT, created_at TEXT NOT NULL, reviewed_at TEXT,
    dismissed_by_admin INTEGER NOT NULL DEFAULT 0, dispatched_notifications TEXT NOT NULL DEFAULT '[]'
);
CREATE TABLE IF NOT EXISTS security_audit_log (
    seq INTEGER PRIMARY KEY AUTOINCREMENT, incident_id TEXT NOT NULL, actor TEXT NOT NULL,
    action TEXT NOT NULL, model_version TEXT, at TEXT NOT NULL, detail TEXT NOT NULL,
    surface TEXT, ip TEXT, fingerprint TEXT, prev_hash TEXT NOT NULL, entry_hash TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS media_blobs (
    media_id TEXT PRIMARY KEY, kind TEXT NOT NULL, mime_type TEXT NOT NULL,
    data BLOB NOT NULL, size_bytes INTEGER NOT NULL, created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS user_blocks (
    blocker_id TEXT NOT NULL, blocked_id TEXT NOT NULL, created_at TEXT NOT NULL,
    PRIMARY KEY (blocker_id, blocked_id)
);
CREATE TABLE IF NOT EXISTS user_mutes (
    muter_id TEXT NOT NULL, muted_id TEXT NOT NULL, created_at TEXT NOT NULL,
    PRIMARY KEY (muter_id, muted_id)
);
CREATE TABLE IF NOT EXISTS event_call_blocks (
    blocker_id TEXT NOT NULL, blocked_id TEXT NOT NULL, event_id TEXT NOT NULL, created_at TEXT NOT NULL,
    PRIMARY KEY (blocker_id, blocked_id, event_id)
);
CREATE TABLE IF NOT EXISTS user_encounters (
    viewer_id TEXT NOT NULL, target_id TEXT NOT NULL, last_event_id TEXT,
    source TEXT NOT NULL DEFAULT 'profile_view', encountered_at TEXT NOT NULL,
    PRIMARY KEY (viewer_id, target_id)
);
CREATE TABLE IF NOT EXISTS user_timezones (
    user_id TEXT PRIMARY KEY, tz_offset_minutes INTEGER NOT NULL DEFAULT 420,
    tz_name TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS call_signals (
    id INTEGER PRIMARY KEY AUTOINCREMENT, call_id TEXT NOT NULL, event_id TEXT NOT NULL,
    from_user_id TEXT NOT NULL, to_user_id TEXT NOT NULL, signal_type TEXT NOT NULL,
    media_type TEXT NOT NULL DEFAULT 'voice', payload_json TEXT NOT NULL,
    created_at_ms INTEGER NOT NULL, expires_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS call_locks (
    user_id TEXT PRIMARY KEY, call_id TEXT NOT NULL, peer_user_id TEXT NOT NULL,
    event_id TEXT NOT NULL, media_type TEXT NOT NULL DEFAULT 'voice', expires_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS call_sessions (
    id TEXT PRIMARY KEY,
    incident_id TEXT NOT NULL,
    room_name TEXT,
    transport_mode TEXT NOT NULL DEFAULT 'p2p',
    media_type TEXT NOT NULL DEFAULT 'voice',
    status TEXT NOT NULL DEFAULT 'ringing',
    initiator_id TEXT NOT NULL,
    participant_ids TEXT NOT NULL DEFAULT '[]',
    merged_into_session_id TEXT,
    source_session_ids TEXT NOT NULL DEFAULT '[]',
    started_at TEXT NOT NULL,
    ended_at TEXT,
    updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS admin_devices (
    device_id TEXT PRIMARY KEY, owner_user_id TEXT NOT NULL, public_key_spki TEXT NOT NULL,
    platform TEXT NOT NULL DEFAULT '', arch TEXT NOT NULL DEFAULT '',
    registered_at TEXT NOT NULL, last_seen_at TEXT NOT NULL, revoked INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS deleted_account_tombstones (
    user_id TEXT PRIMARY KEY, email_sha256 TEXT NOT NULL, deleted_at TEXT NOT NULL,
    reason TEXT NOT NULL DEFAULT 'self_delete', actor TEXT NOT NULL DEFAULT 'self', replayed_at TEXT
);
CREATE TABLE IF NOT EXISTS user_consents (
    id INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT NOT NULL, policy_type TEXT NOT NULL,
    policy_version TEXT NOT NULL, accepted_at TEXT NOT NULL, ip_hash TEXT, user_agent TEXT
);
CREATE INDEX IF NOT EXISTS idx_sqlite_user_blocks_blocked ON user_blocks (blocked_id);
CREATE INDEX IF NOT EXISTS idx_sqlite_user_mutes_muted ON user_mutes (muted_id);
CREATE INDEX IF NOT EXISTS idx_sqlite_event_call_blocks_blocked ON event_call_blocks (blocked_id, event_id);
CREATE INDEX IF NOT EXISTS idx_sqlite_user_encounters_viewer ON user_encounters (viewer_id, encountered_at DESC);
CREATE INDEX IF NOT EXISTS idx_sqlite_call_signals_to_exp ON call_signals (to_user_id, expires_at);
CREATE INDEX IF NOT EXISTS idx_sqlite_call_sessions_status ON call_sessions (status, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_sqlite_call_sessions_merged ON call_sessions (merged_into_session_id);
CREATE INDEX IF NOT EXISTS idx_sqlite_tombstones_deleted_at ON deleted_account_tombstones (deleted_at DESC);
CREATE INDEX IF NOT EXISTS idx_sqlite_user_consents_user ON user_consents (user_id, accepted_at DESC);
"""


def _ensure_columns(conn: sqlite3.Connection, table: str, specs: tuple[tuple[str, str], ...]) -> None:
    existing = {row["name"] for row in conn.execute(f"PRAGMA table_info({table})").fetchall()}
    for col_name, col_type in specs:
        if col_name not in existing:
            conn.execute(f"ALTER TABLE {table} ADD COLUMN {col_name} {col_type}")


def open_sqlite_connection(path: Path) -> sqlite3.Connection:
    path.parent.mkdir(parents=True, exist_ok=True)
    connection = sqlite3.connect(str(path), check_same_thread=False)
    connection.row_factory = sqlite3.Row
    connection.execute("PRAGMA journal_mode=WAL")
    connection.execute("PRAGMA busy_timeout=5000")
    connection.execute("PRAGMA synchronous=NORMAL")
    connection.execute("PRAGMA foreign_keys=ON")
    connection.executescript(_SQLITE_SCHEMA)
    _ensure_columns(
        connection,
        "users",
        (
            ("bio", "TEXT"),
            ("linkedin", "TEXT"),
            ("instagram", "TEXT"),
            ("facebook", "TEXT"),
            ("avatar_data", "TEXT"),
            ("is_dummy", "INTEGER NOT NULL DEFAULT 0"),
            ("protected", "INTEGER NOT NULL DEFAULT 0"),
            ("initial_lat", "REAL"),
            ("initial_lng", "REAL"),
            ("created_at", "TEXT"),
            ("updated_at", "TEXT"),
        ),
    )
    _ensure_columns(
        connection,
        "user_presence",
        (
            ("heading", "REAL"),
            ("speed_mps", "REAL"),
            ("incident_id", "TEXT"),
            ("client_surface", "TEXT"),
            ("device_id", "TEXT"),
        ),
    )
    _ensure_columns(
        connection,
        "media_blobs",
        (("storage_provider", "TEXT NOT NULL DEFAULT 'sqlite'"), ("object_key", "TEXT")),
    )
    _ensure_columns(connection, "audit_log", (("device_id", "TEXT"),))
    _ensure_columns(connection, "security_audit_log", (("device_id", "TEXT"),))
    _ensure_columns(
        connection,
        "incidents",
        (("version", "INTEGER NOT NULL DEFAULT 1"), ("updated_at", "TEXT NOT NULL DEFAULT ''")),
    )
    _ensure_columns(
        connection,
        "reported_accounts",
        (
            ("dismissed_by_admin", "INTEGER NOT NULL DEFAULT 0"),
            ("dispatched_notifications", "TEXT NOT NULL DEFAULT '[]'"),
        ),
    )
    connection.commit()
    return connection
