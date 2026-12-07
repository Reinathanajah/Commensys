"""SQLite call_sessions CRUD mixin matching PostgresCallSessionsMixin parity."""

from __future__ import annotations

import json
import sqlite3
from datetime import UTC, datetime
from typing import Any


def _utc_now_iso() -> str:
    return datetime.now(UTC).isoformat().replace("+00:00", "Z")


def _clean_str_list(raw: Any) -> list[str]:
    if isinstance(raw, str):
        try:
            raw = json.loads(raw)
        except json.JSONDecodeError:
            raw = []
    if not isinstance(raw, list):
        return []
    seen: list[str] = []
    for item in raw:
        val = str(item or "").strip()
        if val and val not in seen:
            seen.append(val)
    return seen


def _row_to_session(row: sqlite3.Row) -> dict[str, Any]:
    return {
        "id": str(row["id"]),
        "incident_id": str(row["incident_id"]),
        "room_name": row["room_name"],
        "transport_mode": str(row["transport_mode"]),
        "media_type": str(row["media_type"]),
        "status": str(row["status"]),
        "initiator_id": str(row["initiator_id"]),
        "participant_ids": _clean_str_list(row["participant_ids"]),
        "merged_into_session_id": row["merged_into_session_id"],
        "source_session_ids": _clean_str_list(row["source_session_ids"]),
        "started_at": str(row["started_at"]),
        "ended_at": row["ended_at"],
        "updated_at": str(row["updated_at"]),
    }


_UPSERT_SQL = """
INSERT INTO call_sessions (
    id, incident_id, room_name, transport_mode, media_type, status,
    initiator_id, participant_ids, merged_into_session_id, source_session_ids,
    started_at, ended_at, updated_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(id) DO UPDATE SET
    incident_id = excluded.incident_id,
    room_name = excluded.room_name,
    transport_mode = excluded.transport_mode,
    media_type = excluded.media_type,
    status = excluded.status,
    initiator_id = excluded.initiator_id,
    participant_ids = excluded.participant_ids,
    merged_into_session_id = excluded.merged_into_session_id,
    source_session_ids = excluded.source_session_ids,
    ended_at = excluded.ended_at,
    updated_at = excluded.updated_at
"""


class SqliteCallSessionsMixin:
    """Durable SQLite persistence for call session lifecycle (P2P, video upgrades, Lego merges)."""

    _run: Any

    def upsert_call_session(self, session: dict[str, Any]) -> dict[str, Any]:
        now = _utc_now_iso()
        sid = str(session["id"]).strip()
        started_at = str(session.get("started_at") or now)
        updated_at = str(session.get("updated_at") or now)
        participants = _clean_str_list(session.get("participant_ids"))
        sources = _clean_str_list(session.get("source_session_ids"))
        record = {
            "id": sid,
            "incident_id": str(session.get("incident_id") or "SYSTEM-DIRECTORY").strip(),
            "room_name": session.get("room_name"),
            "transport_mode": "livekit" if session.get("transport_mode") == "livekit" else "p2p",
            "media_type": "video" if session.get("media_type") == "video" else "voice",
            "status": str(session.get("status") or "ringing").strip(),
            "initiator_id": str(session.get("initiator_id") or "").strip(),
            "participant_ids": participants,
            "merged_into_session_id": session.get("merged_into_session_id"),
            "source_session_ids": sources,
            "started_at": started_at,
            "ended_at": session.get("ended_at"),
            "updated_at": updated_at,
        }

        def _w(conn: sqlite3.Connection) -> dict[str, Any]:
            with conn:
                conn.execute(
                    _UPSERT_SQL,
                    (
                        record["id"],
                        record["incident_id"],
                        record["room_name"],
                        record["transport_mode"],
                        record["media_type"],
                        record["status"],
                        record["initiator_id"],
                        json.dumps(participants, ensure_ascii=False, separators=(",", ":")),
                        record["merged_into_session_id"],
                        json.dumps(sources, ensure_ascii=False, separators=(",", ":")),
                        record["started_at"],
                        record["ended_at"],
                        record["updated_at"],
                    ),
                )
            row = conn.execute("SELECT * FROM call_sessions WHERE id = ?", (sid,)).fetchone()
            return _row_to_session(row) if row is not None else record

        return dict(self._run("call_sessions upsert", _w))

    def get_call_session(self, session_id: str) -> dict[str, Any] | None:
        sid = str(session_id or "").strip()
        if not sid:
            return None
        row = self._run(
            "call_sessions get",
            lambda c: c.execute("SELECT * FROM call_sessions WHERE id = ?", (sid,)).fetchone(),
        )
        return _row_to_session(row) if row is not None else None

    def list_call_sessions(
        self,
        *,
        status: str | None = None,
        participant_id: str | None = None,
        limit: int = 50,
    ) -> list[dict[str, Any]]:
        cap = max(1, min(int(limit), 200))

        def _q(conn: sqlite3.Connection) -> list[dict[str, Any]]:
            if status:
                rows = conn.execute(
                    "SELECT * FROM call_sessions WHERE status = ? ORDER BY updated_at DESC LIMIT ?",
                    (status, cap),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM call_sessions ORDER BY updated_at DESC LIMIT ?",
                    (cap,),
                ).fetchall()
            items = [_row_to_session(r) for r in rows]
            if participant_id:
                pid = str(participant_id).strip()
                items = [it for it in items if pid in it["participant_ids"]]
            return items

        return list(self._run("call_sessions list", _q))
