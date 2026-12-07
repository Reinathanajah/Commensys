"""Optimistic concurrency (`version`) commits and incremental delta sync for Cloud Postgres."""

from __future__ import annotations

from datetime import datetime, UTC
import logging
from typing import Any
from collections.abc import Callable, Mapping, MutableMapping, Sequence

from .postgres.extended_fields import hydrate_extended_incident_defaults, pg_load_extra_fields_map
from .postgres.sql_contracts import (
    _COL_LIST,
    _COLUMNS,
    _SELECT_OFFERS_SQL,
    PG_STORAGE_ERRORS,
    hydrate_incident_offers,
    is_missing_column_error,
    iso_or_none,
    normalize_row_timestamps,
    run_in_savepoint,
)
from .storage import StateConflictError

_LOGGER = logging.getLogger("commencys.pg_delta_sync")
_NON_ID_COLS = tuple(c for c in _COLUMNS if c != "id")
_SET_CLAUSE = ", ".join(f"{col} = %s" for col in _NON_ID_COLS)
_OPT_UPDATE_SQL = f"UPDATE public.incidents SET {_SET_CLAUSE}, geom = ST_SetSRID(ST_MakePoint(%s, %s), 4326)::geography, version = %s, updated_at = NOW() WHERE id = %s AND version = %s"  # nosec B608  # noqa: S608
_DELTA_INCIDENTS_SQL = f"SELECT {_COL_LIST}, version, updated_at, ST_Y(geom::geometry) AS latitude, ST_X(geom::geometry) AS longitude FROM public.incidents WHERE updated_at > %s::timestamptz ORDER BY updated_at ASC, id ASC LIMIT %s"  # nosec B608  # noqa: S608
_DELTA_FALLBACK_SQL = f"SELECT {_COL_LIST}, created_at AS updated_at, 1 AS version, ST_Y(geom::geometry) AS latitude, ST_X(geom::geometry) AS longitude FROM public.incidents ORDER BY created_at DESC LIMIT %s"  # nosec B608  # noqa: S608
_EPOCH_ISO = datetime.fromtimestamp(0, tz=UTC).isoformat()


def unpack_pg_incident_row(row: Mapping[str, Any]) -> dict[str, Any]:
    incident = normalize_row_timestamps(dict(row), "created_at", "resolved_at")
    ver = max(1, int(row.get("version") or incident.get("version") or 1))
    incident["version"] = ver
    incident["_persisted_version"] = ver
    hydrate_extended_incident_defaults(incident)
    return incident


def pg_commit_incident_row(
    conn: Any, ticket: MutableMapping[str, Any], *, insert_sql: str, insert_params: Sequence[Any]
) -> int:
    """Persist incident with optimistic version check when updating an existing row."""
    raw_expected, raw_next = ticket.get("_persisted_version"), ticket.get("version")
    if raw_expected is None:
        conn.execute(insert_sql, tuple(insert_params))
        return max(1, int(raw_next or 1))

    expected_ver = max(1, int(raw_expected))
    next_ver = max(expected_ver + 1, int(raw_next or (expected_ver + 1)))
    params = (*insert_params[1:], next_ver, ticket["id"], expected_ver)
    conn.execute("SAVEPOINT sp_commencys_inc_occ")
    try:
        cur = conn.execute(_OPT_UPDATE_SQL, params)
        rc = getattr(cur, "rowcount", 1)
        outcome = "missing" if isinstance(rc, int) and rc == 0 else "updated"
        conn.execute("RELEASE SAVEPOINT sp_commencys_inc_occ")
    except PG_STORAGE_ERRORS as exc:
        conn.execute("ROLLBACK TO SAVEPOINT sp_commencys_inc_occ")
        if is_missing_column_error(exc):
            conn.execute(insert_sql, tuple(insert_params))
            return next_ver
        raise

    if outcome == "missing":
        row = conn.execute("SELECT version FROM public.incidents WHERE id = %s", (ticket["id"],)).fetchone()
        if row is not None:
            actual = int((row.get("version") if isinstance(row, Mapping) else row[0]) or 1)
            raise StateConflictError(
                f"Concurrent update on incident {ticket['id']}: expected version {expected_ver}, found {actual}"
            )
        conn.execute(insert_sql, tuple(insert_params))
    return next_ver


def pg_load_incidents_delta(
    conn: Any,
    *,
    since_updated_at: str | None,
    since_audit_seq: int = 0,
    limit: int = 200,
    row_mapper: Callable[[Mapping[str, Any]], dict[str, Any]] = unpack_pg_incident_row,
) -> tuple[list[dict[str, Any]], str | None, list[dict[str, Any]], int]:
    """Load incidents updated after `since_updated_at` and audit rows after `since_audit_seq`."""
    cursor_iso, capped = since_updated_at or _EPOCH_ISO, max(1, min(int(limit), 500))

    def _fetch() -> list[Mapping[str, Any]]:
        with conn.cursor() as cur:
            cur.execute(_DELTA_INCIDENTS_SQL, (cursor_iso, capped))
            return list(cur.fetchall())

    rows = run_in_savepoint(
        conn, "sp_commencys_delta_inc", _fetch, logger=_LOGGER, ignore_missing_column=True, default=None
    )
    if rows is None:
        with conn.cursor() as cur:
            cur.execute(_DELTA_FALLBACK_SQL, (capped,))
            rows = list(cur.fetchall())
    audit_rows, max_seq = _fetch_audit_since(conn, since_audit_seq, capped)
    if not rows:
        return [], since_updated_at, audit_rows, max_seq

    ids = [str(r["id"]) for r in rows]
    ext_by_id = pg_load_extra_fields_map(conn)
    offers_by_id = _fetch_offers_for_ids(conn, ids)
    max_ts, tickets = since_updated_at, []
    for row in rows:
        ticket = row_mapper(row)
        if ticket["id"] in ext_by_id:
            ticket["extra_fields"] = ext_by_id[ticket["id"]]
            hydrate_extended_incident_defaults(ticket)
        hydrate_incident_offers(ticket, offers_by_id.get(ticket["id"], []))
        tickets.append(ticket)
        ts_val = iso_or_none(row.get("updated_at")) or iso_or_none(row.get("created_at"))
        if ts_val and (max_ts is None or ts_val > max_ts):
            max_ts = ts_val
    return tickets, max_ts, audit_rows, max_seq


def _fetch_offers_for_ids(conn: Any, ids: list[str]) -> dict[str, list[dict[str, Any]]]:
    def _q() -> dict[str, list[dict[str, Any]]]:
        sql = _SELECT_OFFERS_SQL.replace("ORDER BY", "WHERE incident_id = ANY(%s) ORDER BY")
        grouped: dict[str, list[dict[str, Any]]] = {}
        with conn.cursor() as cur:
            cur.execute(sql, (ids,))
            for r in cur.fetchall():
                grouped.setdefault(str(r["incident_id"]), []).append(
                    {
                        "id": r["id"],
                        "incident_id": r["incident_id"],
                        "volunteer_ref": r["volunteer_ref"],
                        "offered_by": r.get("offered_by"),
                        "status": r["status"],
                        "offered_at": iso_or_none(r.get("offered_at")),
                        "responded_at": iso_or_none(r.get("responded_at")),
                        "response_note": r.get("response_note") or "",
                    }
                )
        return grouped

    return dict(
        run_in_savepoint(conn, "sp_commencys_delta_offers", _q, logger=_LOGGER, ignore_missing_table=True, default={})
        or {}
    )


def _fetch_audit_since(conn: Any, since_seq: int, limit: int) -> tuple[list[dict[str, Any]], int]:
    with conn.cursor() as cur:
        cur.execute(
            "SELECT seq, incident_id, actor, action, model_version, detail, at FROM public.audit_log WHERE seq > %s ORDER BY seq ASC LIMIT %s",
            (max(0, int(since_seq)), limit),
        )
        rows = list(cur.fetchall())
    out = [
        {
            "seq": r.get("seq"),
            "incident_id": r["incident_id"],
            "actor": r["actor"],
            "action": r["action"],
            "model_version": r.get("model_version"),
            "detail": dict(r["detail"] or {}) if isinstance(r.get("detail"), Mapping) else {},
            "at": iso_or_none(r["at"]),
        }
        for r in rows
    ]
    return out, max((int(r.get("seq") or 0) for r in rows), default=int(since_seq))
