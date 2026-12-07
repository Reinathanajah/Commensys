"""Extended incident JSONB fields & savepoint compatibility helpers for 001/002 PostgreSQL."""

from __future__ import annotations

import json
import logging
from typing import Any
from collections.abc import Mapping, MutableMapping

from .sql_contracts import (
    _UPDATE_002_TYPED_SQL,
    build_002_typed_params,
    run_in_savepoint,
)

_LOGGER = logging.getLogger("commencys.postgres_ext")

_EXTENDED_KEYS: tuple[str, ...] = (
    "photo_url",
    "photo_mime_type",
    "photo_meta",
    "video_url",
    "video_mime_type",
    "media_items",
    "media_total_bytes",
    "voice_url",
    "voice_mime_type",
    "voice_duration",
    "is_voice_note",
    "voice_transcript",
    "media_context_summary",
    "location_name",
    "ai_rationale",
    "ai_model_version",
    "ai_provider",
    "reporter_verified",
    "triage_status",
    "laya_advice",
    "stage_timestamps",
    "pipeline_stages",
    "cluster_meta",
    "cluster_split_locked",
    "deduplicated_into",
    "reporter_phone",
    "reporter_name",
    "accepted_by_verified",
    "offered_to_list",
    "accepted_volunteer_ids",
    "survey_matches",
    "card_stripes",
    "tz_offset_minutes",
    "tz_name",
    "address_verified",
    "updated_at",
    "cancelled_at",
    "purged_by_admin",
    "purged_by_reporter",
    "purged_at",
    "purged_reason",
    "purged_previous_status",
    "purged_actor",
    "admin_notifications",
    "abandoned_events",
    "volunteer_notifications",
    "completed_volunteer_ids",
    "triage_appeal_status",
    "triage_appeal_reason",
    "triage_appeal_requested_at",
)

_EXTENDED_DEFAULTS: dict[str, Any] = {
    "photo_url": None,
    "photo_mime_type": None,
    "photo_meta": None,
    "video_url": None,
    "video_mime_type": None,
    "media_items": [],
    "media_total_bytes": 0,
    "voice_url": None,
    "voice_mime_type": None,
    "voice_duration": None,
    "is_voice_note": False,
    "voice_transcript": None,
    "media_context_summary": None,
    "location_name": None,
    "ai_rationale": None,
    "ai_model_version": None,
    "ai_provider": None,
    "reporter_verified": False,
    "triage_status": "pending",
    "laya_advice": None,
    "stage_timestamps": {},
    "pipeline_stages": [],
    "cluster_meta": None,
    "cluster_split_locked": False,
    "deduplicated_into": None,
    "reporter_phone": None,
    "reporter_name": None,
    "accepted_by_verified": False,
    "offered_to_list": [],
    "accepted_volunteer_ids": [],
    "survey_matches": {},
    "card_stripes": [],
    "tz_offset_minutes": None,
    "tz_name": None,
    "address_verified": False,
    "updated_at": None,
    "cancelled_at": None,
    "purged_by_admin": False,
    "purged_by_reporter": False,
    "purged_at": None,
    "purged_reason": None,
    "purged_previous_status": None,
    "purged_actor": None,
    "admin_notifications": [],
    "abandoned_events": [],
    "volunteer_notifications": [],
    "completed_volunteer_ids": [],
    "triage_appeal_status": None,
    "triage_appeal_reason": None,
    "triage_appeal_requested_at": None,
}


def extract_extra_fields(ticket: Mapping[str, Any]) -> dict[str, Any]:
    return {key: ticket[key] for key in _EXTENDED_KEYS if key in ticket and ticket[key] != _EXTENDED_DEFAULTS[key]}


def _normalize_voice_duration(val: Any) -> str | None:
    if val is None or isinstance(val, bool):
        return None
    if isinstance(val, (int, float)):
        secs = int(round(val))
        return f"{secs // 60:02d}:{secs % 60:02d}" if secs > 0 else None
    text = str(val).strip()
    return None if text in {"", "0"} else text


def hydrate_extended_incident_defaults(incident: MutableMapping[str, Any]) -> None:
    raw_ef = incident.pop("extra_fields", None)
    if isinstance(raw_ef, str) and raw_ef.strip():
        try:
            raw_ef = json.loads(raw_ef)
        except ValueError:
            raw_ef = None
    if isinstance(raw_ef, Mapping):
        for k, v in raw_ef.items():
            if k in _EXTENDED_KEYS and v is not None:
                incident[k] = v
    for k, dv in _EXTENDED_DEFAULTS.items():
        if k not in incident:
            incident[k] = dict(dv) if isinstance(dv, dict) else (list(dv) if isinstance(dv, list) else dv)
    incident["voice_duration"] = _normalize_voice_duration(incident.get("voice_duration"))


_TYPED_002_COLS: tuple[str, ...] = (
    "photo_url",
    "photo_mime_type",
    "voice_url",
    "voice_mime_type",
    "voice_duration",
    "is_voice_note",
    "location_name",
    "ai_rationale",
    "ai_model_version",
    "ai_provider",
    "reporter_verified",
    "triage_status",
    "laya_advice",
    "stage_timestamps",
    "pipeline_stages",
    "rejected_by",
)


def pg_load_extra_fields_map(conn: Any, ticket_id: str | None = None) -> dict[str, dict[str, Any]]:
    result: dict[str, dict[str, Any]] = {}
    params = (ticket_id,) if ticket_id else ()
    where_id = "WHERE id = %s AND " if ticket_id else "WHERE "

    def _read_extra() -> None:
        with conn.cursor() as cur:
            cur.execute(f"SELECT id, extra_fields FROM public.incidents {where_id}extra_fields IS NOT NULL", params)  # nosec B608  # noqa: S608
            for row in cur.fetchall():
                if not isinstance(row, Mapping) or "id" not in row:
                    continue
                raw_ef = row.get("extra_fields")
                if isinstance(raw_ef, str) and raw_ef.strip():
                    try:
                        raw_ef = json.loads(raw_ef)
                    except ValueError:
                        raw_ef = None
                if isinstance(raw_ef, Mapping):
                    result[str(row["id"])] = dict(raw_ef)

    def _read_002() -> None:
        with conn.cursor() as cur:
            sql_002 = (
                f"SELECT id, {', '.join(_TYPED_002_COLS)} FROM public.incidents{' WHERE id = %s' if ticket_id else ''}"  # nosec B608  # noqa: S608
            )
            cur.execute(sql_002, params)
            for row in cur.fetchall():
                if not isinstance(row, Mapping) or "id" not in row:
                    continue
                merged = result.setdefault(str(row["id"]), {})
                for col in _TYPED_002_COLS:
                    val = _normalize_voice_duration(row.get(col)) if col == "voice_duration" else row.get(col)
                    if val is not None and val != "" and col not in merged:
                        merged[col] = val

    run_in_savepoint(
        conn,
        "sp_commencys_extra_read",
        _read_extra,
        logger=_LOGGER,
        ignore_missing_column=True,
        log_msg="extra_fields read fallback",
    )
    run_in_savepoint(
        conn,
        "sp_commencys_002_read",
        _read_002,
        logger=_LOGGER,
        ignore_missing_column=True,
        log_msg="002 typed columns read fallback",
    )
    return result


def sync_extended_fields(
    conn: Any, ticket_id: str, extra: Mapping[str, Any], *, ticket: Mapping[str, Any] | None = None
) -> None:
    if not extra and ticket is None:
        return
    if extra:
        run_in_savepoint(
            conn,
            "sp_commencys_extra",
            lambda: conn.execute(
                "UPDATE public.incidents SET extra_fields = %s::jsonb WHERE id = %s", (json.dumps(extra), ticket_id)
            ),
            logger=_LOGGER,
            ignore_missing_column=True,
            reraise_psycopg_non_column=True,
            log_msg=f"Failed to persist extra_fields for {ticket_id}",
        )
    if ticket is not None:
        run_in_savepoint(
            conn,
            "sp_commencys_002_write",
            lambda: conn.execute(_UPDATE_002_TYPED_SQL, build_002_typed_params(ticket, ticket_id)),
            logger=_LOGGER,
            ignore_missing_column=True,
            reraise_psycopg_non_column=True,
            log_msg=f"Failed to persist 002 columns for {ticket_id}",
        )
