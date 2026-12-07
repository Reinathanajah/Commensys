"""Shared SQL contracts, savepoint guards, and timestamp helpers for PostgresStateStore."""

from __future__ import annotations

import json
import logging
from typing import Any, TypeVar
from collections.abc import Callable, Mapping

from psycopg import Error as PsycopgError
from psycopg_pool import PoolTimeout

T = TypeVar("T")
PG_STORAGE_ERRORS: tuple[type[BaseException], ...] = (
    PsycopgError,
    PoolTimeout,
    RuntimeError,
    TimeoutError,
    OSError,
    ValueError,
)


def _sqlstate(exc: BaseException) -> str | None:
    return getattr(exc, "sqlstate", None) or getattr(exc, "pgcode", None)


def is_missing_column_error(exc: BaseException) -> bool:
    return _sqlstate(exc) == "42703" or "UndefinedColumn" in type(exc).__name__


def is_missing_table_error(exc: BaseException) -> bool:
    return _sqlstate(exc) == "42P01" or "UndefinedTable" in type(exc).__name__


def is_pg_storage_error(exc: BaseException) -> bool:
    return isinstance(exc, PG_STORAGE_ERRORS) or is_missing_column_error(exc) or is_missing_table_error(exc)


def run_in_savepoint(
    conn: Any,
    sp_name: str,
    fn: Callable[[], T],
    *,
    logger: logging.Logger | None = None,
    ignore_missing_column: bool = False,
    ignore_missing_table: bool = False,
    log_msg: str | None = None,
    default: Any = None,
    reraise: bool = False,
    reraise_psycopg_non_column: bool = False,
) -> Any:
    conn.execute(f"SAVEPOINT {sp_name}")
    try:
        out = fn()
        conn.execute(f"RELEASE SAVEPOINT {sp_name}")
        return out
    except (
        Exception
    ) as exc:  # broad-except-boundary: accepts custom test schema errors while re-raising non-DB logic bugs
        try:
            conn.execute(f"ROLLBACK TO SAVEPOINT {sp_name}")
        except PG_STORAGE_ERRORS as rb_exc:
            if logger:
                logger.warning("Savepoint rollback failed (%s): %s", sp_name, type(rb_exc).__name__)
        if not is_pg_storage_error(exc):
            raise
        if (reraise and not (ignore_missing_table and is_missing_table_error(exc))) or (
            reraise_psycopg_non_column and isinstance(exc, PsycopgError) and not is_missing_column_error(exc)
        ):
            raise
        suppressed = (ignore_missing_column and is_missing_column_error(exc)) or (
            ignore_missing_table and is_missing_table_error(exc)
        )
        if logger and not suppressed and log_msg:
            logger.warning("%s: %s", log_msg, type(exc).__name__)
        return default


_COLUMNS = (
    "id",
    "title",
    "description",
    "category",
    "severity",
    "accuracy_m",
    "location_source",
    "reporter_ref",
    "urgency",
    "urgency_source",
    "status",
    "accepted_by",
    "resolved_at",
    "ai_category",
    "ai_confidence",
    "ai_suggested_urgency",
    "ai_urgency_conf",
    "needs_review",
    "cluster_id",
    "created_at",
)
_COL_LIST = ", ".join(_COLUMNS)
_UPD_LIST = ", ".join(f"{col} = EXCLUDED.{col}" for col in _COLUMNS if col != "id")
_INSERT_SQL = f"INSERT INTO public.incidents ({_COL_LIST}, geom) VALUES ({', '.join('%s' for _ in _COLUMNS)}, ST_SetSRID(ST_MakePoint(%s, %s), 4326)::geography) ON CONFLICT (id) DO UPDATE SET {_UPD_LIST}, geom = EXCLUDED.geom"  # nosec B608  # noqa: S608
_SELECT_SQL = (
    f"SELECT {_COL_LIST}, ST_Y(geom::geometry) AS latitude, ST_X(geom::geometry) AS longitude FROM public.incidents"  # nosec B608  # noqa: S608
)
_SELECT_VERSIONED_SQL = f"SELECT {_COL_LIST}, version, updated_at, ST_Y(geom::geometry) AS latitude, ST_X(geom::geometry) AS longitude FROM public.incidents"  # nosec B608  # noqa: S608
_SELECT_TICKET_SQL = f"{_SELECT_SQL} WHERE id = %s"
_SELECT_TICKET_VERSIONED_SQL = f"{_SELECT_VERSIONED_SQL} WHERE id = %s"
_OFFER_COLUMNS = (
    "id",
    "incident_id",
    "volunteer_ref",
    "offered_by",
    "status",
    "offered_at",
    "responded_at",
    "response_note",
)
_OFFER_UPD = "volunteer_ref = EXCLUDED.volunteer_ref, offered_by = EXCLUDED.offered_by, status = EXCLUDED.status, responded_at = EXCLUDED.responded_at, response_note = EXCLUDED.response_note"
_INSERT_OFFER_SQL = f"INSERT INTO public.assignment_offers ({', '.join(_OFFER_COLUMNS)}) VALUES ({', '.join('%s' for _ in _OFFER_COLUMNS)}) ON CONFLICT (id) DO UPDATE SET {_OFFER_UPD}"  # nosec B608  # noqa: S608

_SELECT_OFFERS_SQL = """
SELECT id, incident_id, volunteer_ref, offered_by, status,
       offered_at, responded_at, response_note
FROM public.assignment_offers
ORDER BY offered_at, id
"""
_SELECT_TICKET_OFFERS_SQL = """
SELECT id, incident_id, volunteer_ref, offered_by, status,
       offered_at, responded_at, response_note
FROM public.assignment_offers
WHERE incident_id = %s
ORDER BY offered_at, id
"""


def hydrate_incident_offers(incident: dict[str, Any], incident_offers: list[dict[str, Any]]) -> None:
    incident["offers"] = incident_offers
    incident["rejected_by"] = list(
        dict.fromkeys(
            str(o["volunteer_ref"]) for o in incident_offers if o.get("status") == "rejected" and o.get("volunteer_ref")
        )
    )
    open_offered = list(
        dict.fromkeys(
            str(o["volunteer_ref"]) for o in incident_offers if o.get("status") == "offered" and o.get("volunteer_ref")
        )
    )
    for ref in incident.get("offered_to_list") or ():
        if str(ref) and str(ref) not in open_offered and str(ref) not in incident["rejected_by"]:
            open_offered.append(str(ref))
    incident["offered_to_list"] = open_offered
    incident["offered_to"] = open_offered[-1] if open_offered else None
    accepted_list = list(incident.get("accepted_volunteer_ids") or ())
    if incident.get("accepted_by") and str(incident["accepted_by"]) not in accepted_list:
        accepted_list.insert(0, str(incident["accepted_by"]))
    for offer in incident_offers:
        if offer.get("status") == "accepted" and offer.get("volunteer_ref"):
            ref = str(offer["volunteer_ref"])
            if ref not in accepted_list:
                accepted_list.append(ref)
    incident["accepted_volunteer_ids"] = list(dict.fromkeys(str(v) for v in accepted_list if v))


_UPDATE_002_TYPED_SQL = (
    "UPDATE public.incidents SET photo_url = %s, photo_mime_type = %s, voice_url = %s, "
    "voice_mime_type = %s, voice_duration = %s, is_voice_note = %s, location_name = %s, "
    "ai_rationale = %s, ai_model_version = %s, ai_provider = %s, reporter_verified = %s, "
    "triage_status = %s, laya_advice = %s::jsonb, stage_timestamps = %s::jsonb, "
    "pipeline_stages = %s::jsonb, rejected_by = %s::jsonb WHERE id = %s"
)


def build_002_typed_params(src: Mapping[str, Any], ticket_id: str) -> tuple[Any, ...]:
    return (
        str(src.get("photo_url") or ""),
        str(src.get("photo_mime_type") or ""),
        str(src.get("voice_url") or ""),
        str(src.get("voice_mime_type") or ""),
        str(src.get("voice_duration") or ""),
        bool(src.get("is_voice_note", False)),
        str(src.get("location_name") or ""),
        str(src.get("ai_rationale") or ""),
        str(src.get("ai_model_version") or ""),
        str(src.get("ai_provider") or ""),
        bool(src.get("reporter_verified", False)),
        str(src.get("triage_status") or "pending"),
        json.dumps(src.get("laya_advice")) if src.get("laya_advice") is not None else None,
        json.dumps(src.get("stage_timestamps") or {}),
        json.dumps(src.get("pipeline_stages") or []),
        json.dumps(src.get("rejected_by") or []),
        ticket_id,
    )


def iso_or_none(value: Any) -> str | None:
    if value is None:
        return None
    return value.isoformat() if hasattr(value, "isoformat") else str(value)


def normalize_row_timestamps(row: dict[str, Any], *keys: str) -> dict[str, Any]:
    for key in keys:
        if key in row and row[key] is not None:
            row[key] = iso_or_none(row[key])
    return row
