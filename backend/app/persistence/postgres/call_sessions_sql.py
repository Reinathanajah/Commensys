"""PostgreSQL call_sessions CRUD mixin preserving SqliteCallSessionsMixin parity."""

from __future__ import annotations

import json
from datetime import UTC, datetime
from typing import Any

from .sql_contracts import PG_STORAGE_ERRORS, is_missing_table_error, run_in_savepoint

_SESSIONS_DDL = (
    "CREATE TABLE IF NOT EXISTS public.call_sessions ("
    "id TEXT PRIMARY KEY, incident_id TEXT NOT NULL, room_name TEXT, "
    "transport_mode TEXT NOT NULL DEFAULT 'p2p', media_type TEXT NOT NULL DEFAULT 'voice', "
    "status TEXT NOT NULL DEFAULT 'ringing', initiator_id TEXT NOT NULL, "
    "participant_ids JSONB NOT NULL DEFAULT '[]'::jsonb, merged_into_session_id TEXT, "
    "source_session_ids JSONB NOT NULL DEFAULT '[]'::jsonb, "
    "started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(), ended_at TIMESTAMPTZ, "
    "updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW())",
    "CREATE INDEX IF NOT EXISTS idx_call_sessions_status_updated ON public.call_sessions (status, updated_at DESC)",
    "CREATE INDEX IF NOT EXISTS idx_call_sessions_incident ON public.call_sessions (incident_id, updated_at DESC)",
)

_UPSERT_SQL = """
INSERT INTO public.call_sessions (
    id, incident_id, room_name, transport_mode, media_type, status,
    initiator_id, participant_ids, merged_into_session_id, source_session_ids,
    started_at, ended_at, updated_at
) VALUES (%s, %s, %s, %s, %s, %s, %s, %s::jsonb, %s, %s::jsonb, %s, %s, %s)
ON CONFLICT (id) DO UPDATE SET
    incident_id = EXCLUDED.incident_id,
    room_name = EXCLUDED.room_name,
    transport_mode = EXCLUDED.transport_mode,
    media_type = EXCLUDED.media_type,
    status = EXCLUDED.status,
    initiator_id = EXCLUDED.initiator_id,
    participant_ids = EXCLUDED.participant_ids,
    merged_into_session_id = EXCLUDED.merged_into_session_id,
    source_session_ids = EXCLUDED.source_session_ids,
    ended_at = EXCLUDED.ended_at,
    updated_at = EXCLUDED.updated_at
RETURNING id, incident_id, room_name, transport_mode, media_type, status,
    initiator_id, participant_ids, merged_into_session_id, source_session_ids,
    started_at, ended_at, updated_at
"""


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


def _iso_val(raw: Any) -> str | None:
    if raw is None:
        return None
    if isinstance(raw, datetime):
        return raw.astimezone(UTC).isoformat().replace("+00:00", "Z")
    return str(raw)


def _row_to_session(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": str(row["id"]),
        "incident_id": str(row["incident_id"]),
        "room_name": row.get("room_name"),
        "transport_mode": str(row["transport_mode"]),
        "media_type": str(row["media_type"]),
        "status": str(row["status"]),
        "initiator_id": str(row["initiator_id"]),
        "participant_ids": _clean_str_list(row.get("participant_ids")),
        "merged_into_session_id": row.get("merged_into_session_id"),
        "source_session_ids": _clean_str_list(row.get("source_session_ids")),
        "started_at": _iso_val(row.get("started_at")) or _utc_now_iso(),
        "ended_at": _iso_val(row.get("ended_at")),
        "updated_at": _iso_val(row.get("updated_at")) or _utc_now_iso(),
    }


def _exec_sp(conn: Any, sp: str, sql: str, params: tuple[Any, ...] = (), *, fetch: bool = False) -> Any:
    def _run() -> Any:
        cur = conn.execute(sql, params)
        return cur.fetchall() if fetch else None

    try:
        return run_in_savepoint(conn, sp, _run, reraise=True)
    except PG_STORAGE_ERRORS as exc:
        if is_missing_table_error(exc) or "does not exist" in str(exc):
            for stmt in _SESSIONS_DDL:
                conn.execute(stmt)
            cur = conn.execute(sql, params)
            return cur.fetchall() if fetch else None
        raise


class PostgresCallSessionsMixin:
    """PostgreSQL parity implementation for authoritative call session persistence."""

    _run_tx: Any

    def upsert_call_session(self, session: dict[str, Any]) -> dict[str, Any]:
        now = _utc_now_iso()
        participants = _clean_str_list(session.get("participant_ids"))
        sources = _clean_str_list(session.get("source_session_ids"))
        params = (
            str(session["id"]).strip(),
            str(session.get("incident_id") or "SYSTEM-DIRECTORY").strip(),
            session.get("room_name"),
            "livekit" if session.get("transport_mode") == "livekit" else "p2p",
            "video" if session.get("media_type") == "video" else "voice",
            str(session.get("status") or "ringing").strip(),
            str(session.get("initiator_id") or "").strip(),
            json.dumps(participants, ensure_ascii=False, separators=(",", ":")),
            session.get("merged_into_session_id"),
            json.dumps(sources, ensure_ascii=False, separators=(",", ":")),
            str(session.get("started_at") or now),
            session.get("ended_at"),
            str(session.get("updated_at") or now),
        )

        def _w(conn: Any) -> dict[str, Any]:
            rows = _exec_sp(conn, "cses_up", _UPSERT_SQL, params, fetch=True) or []
            return _row_to_session(dict(rows[0])) if rows else {}

        return dict(self._run_tx("call_sessions upsert", _w))

    def get_call_session(self, session_id: str) -> dict[str, Any] | None:
        sid = str(session_id or "").strip()
        if not sid:
            return None
        rows = (
            self._run_tx(
                "call_sessions get",
                lambda c: _exec_sp(
                    c,
                    "cses_get",
                    "SELECT id, incident_id, room_name, transport_mode, media_type, status, "
                    "initiator_id, participant_ids, merged_into_session_id, source_session_ids, "
                    "started_at, ended_at, updated_at FROM public.call_sessions WHERE id = %s",
                    (sid,),
                    fetch=True,
                ),
            )
            or []
        )
        return _row_to_session(dict(rows[0])) if rows else None

    def list_call_sessions(
        self,
        *,
        status: str | None = None,
        participant_id: str | None = None,
        limit: int = 50,
    ) -> list[dict[str, Any]]:
        cap = max(1, min(int(limit), 200))

        def _q(conn: Any) -> list[dict[str, Any]]:
            if status:
                rows = (
                    _exec_sp(
                        conn,
                        "cses_ls_s",
                        "SELECT id, incident_id, room_name, transport_mode, media_type, status, "
                        "initiator_id, participant_ids, merged_into_session_id, source_session_ids, "
                        "started_at, ended_at, updated_at FROM public.call_sessions "
                        "WHERE status = %s ORDER BY updated_at DESC LIMIT %s",
                        (status, cap),
                        fetch=True,
                    )
                    or []
                )
            else:
                rows = (
                    _exec_sp(
                        conn,
                        "cses_ls_a",
                        "SELECT id, incident_id, room_name, transport_mode, media_type, status, "
                        "initiator_id, participant_ids, merged_into_session_id, source_session_ids, "
                        "started_at, ended_at, updated_at FROM public.call_sessions "
                        "ORDER BY updated_at DESC LIMIT %s",
                        (cap,),
                        fetch=True,
                    )
                    or []
                )
            items = [_row_to_session(dict(r)) for r in rows]
            if participant_id:
                pid = str(participant_id).strip()
                items = [it for it in items if pid in it["participant_ids"]]
            return items

        return list(self._run_tx("call_sessions list", _q) or [])
