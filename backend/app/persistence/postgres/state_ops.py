"""PostgreSQL transactional load/commit state operations for PostgresStateStore."""

from __future__ import annotations

from typing import Any

from ..pg_delta_sync import pg_commit_incident_row, unpack_pg_incident_row
from .aux_moderation_audit import pack_audit_detail, unpack_audit_row
from .extended_fields import (
    extract_extra_fields,
    hydrate_extended_incident_defaults,
    pg_load_extra_fields_map,
    sync_extended_fields,
)
from .sql_contracts import (
    _COLUMNS,
    _INSERT_OFFER_SQL,
    _INSERT_SQL,
    _OFFER_COLUMNS,
    _SELECT_OFFERS_SQL,
    _SELECT_SQL,
    _SELECT_TICKET_OFFERS_SQL,
    _SELECT_TICKET_SQL,
    _SELECT_TICKET_VERSIONED_SQL,
    _SELECT_VERSIONED_SQL,
    hydrate_incident_offers,
    normalize_row_timestamps,
    run_in_savepoint,
)


def pg_read_state_watermark(conn: Any) -> tuple[int, ...]:
    with conn.cursor() as cur:
        cur.execute(
            "SELECT "
            "(SELECT COUNT(*) FROM public.incidents) AS inc_cnt, "
            "(SELECT COALESCE(MAX(seq), 0) FROM public.audit_log) AS max_audit_seq, "
            "(SELECT COUNT(*) FROM public.reported_accounts) AS rep_cnt, "
            "(SELECT COUNT(*) FROM public.users) AS user_cnt, "
            "(SELECT COALESCE(MAX(seq), 0) FROM public.security_audit_log) AS max_sec_seq, "
            "(SELECT EXTRACT(EPOCH FROM COALESCE(MAX(updated_at), to_timestamp(0)))::bigint FROM public.system_config) AS max_cfg_ts"
        )
        row = cur.fetchone() or {}
        return tuple(
            int(row.get(k) or 0)
            for k in ("inc_cnt", "max_audit_seq", "rep_cnt", "user_cnt", "max_sec_seq", "max_cfg_ts")
        )


def _fetch_incident_row(conn: Any, ticket_id: str) -> dict[str, Any] | None:
    def _versioned() -> Any:
        with conn.cursor() as cur:
            cur.execute(_SELECT_TICKET_VERSIONED_SQL, (ticket_id,))
            return cur.fetchone()

    row = run_in_savepoint(
        conn, "sp_commencys_load_ticket_ver", _versioned, ignore_missing_column=True, default="__fallback__"
    )
    if row == "__fallback__":
        with conn.cursor() as cur:
            cur.execute(_SELECT_TICKET_SQL, (ticket_id,))
            row = cur.fetchone()
    return row


def _fetch_all_incident_rows(conn: Any) -> list[Any]:
    def _versioned() -> list[Any]:
        with conn.cursor() as cur:
            cur.execute(_SELECT_VERSIONED_SQL)
            return list(cur.fetchall())

    rows = run_in_savepoint(conn, "sp_commencys_load_all_ver", _versioned, ignore_missing_column=True, default=None)
    if rows is None:
        with conn.cursor() as cur:
            cur.execute(_SELECT_SQL)
            return list(cur.fetchall())
    return rows


def pg_load_ticket(conn: Any, ticket_id: str) -> dict[str, Any] | None:
    with conn.transaction():
        conn.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
        row = _fetch_incident_row(conn, ticket_id)
        if row is None:
            return None
        incident = unpack_pg_incident_row(row)
        with conn.cursor() as cur:
            cur.execute(_SELECT_TICKET_OFFERS_SQL, (ticket_id,))
            offers = [normalize_row_timestamps(dict(r), "offered_at", "responded_at") for r in cur.fetchall()]
        extra_map = pg_load_extra_fields_map(conn, ticket_id=ticket_id)
        if ticket_id in extra_map:
            incident["extra_fields"] = extra_map[ticket_id]
            hydrate_extended_incident_defaults(incident)
        hydrate_incident_offers(incident, offers)
        return incident


def pg_load_state(
    conn: Any,
) -> tuple[dict[str, dict[str, Any]], list[dict[str, Any]], dict[str, tuple[str, str, float]]]:
    with conn.transaction():
        conn.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
        incidents = {row["id"]: unpack_pg_incident_row(row) for row in _fetch_all_incident_rows(conn)}
        with conn.cursor() as cur:
            cur.execute(
                "SELECT seq, incident_id, actor, action, model_version, detail, at FROM public.audit_log ORDER BY seq"
            )
            audit = [unpack_audit_row(normalize_row_timestamps(dict(row), "at")) for row in cur.fetchall()]
            cur.execute(
                "SELECT ticket_id, request_hash, EXTRACT(EPOCH FROM expires_at) AS expires_at "
                "FROM public.sos_idempotency WHERE expires_at > now()"
            )
            idempotency = {
                row["request_hash"]: (row["request_hash"], row["ticket_id"], float(row["expires_at"]))
                for row in cur.fetchall()
            }
            cur.execute(_SELECT_OFFERS_SQL)
            offers: dict[str, list[dict[str, Any]]] = {}
            for row in cur.fetchall():
                offer = normalize_row_timestamps(dict(row), "offered_at", "responded_at")
                offers.setdefault(offer["incident_id"], []).append(offer)
            extra_map = pg_load_extra_fields_map(conn)
            for incident_id, incident in incidents.items():
                if incident_id in extra_map:
                    incident["extra_fields"] = extra_map[incident_id]
                hydrate_extended_incident_defaults(incident)
                hydrate_incident_offers(incident, offers.get(incident_id, []))
    return incidents, audit, idempotency


def pg_commit_change(
    conn: Any,
    ticket_id: str,
    ticket: dict[str, Any],
    audit_entry: dict[str, Any],
    *,
    idempotency_key: str | None = None,
    idempotency_value: tuple[str, str, float] | None = None,
    deliveries: list[dict[str, Any]] | None = None,
) -> None:
    params = [ticket.get(col) for col in _COLUMNS] + [ticket["longitude"], ticket["latitude"]]
    offers = list(ticket.get("offers") or [])
    extra = extract_extra_fields(ticket)
    with conn.transaction():
        next_ver = pg_commit_incident_row(conn, ticket, insert_sql=_INSERT_SQL, insert_params=params)
        sync_extended_fields(conn, ticket_id, extra, ticket=ticket)
        conn.execute(
            "INSERT INTO public.audit_log (incident_id, actor, action, model_version, detail, at) "
            "VALUES (%s, %s, %s, %s, %s, %s)",
            (
                audit_entry["incident_id"],
                audit_entry["actor"],
                audit_entry["action"],
                audit_entry.get("model_version"),
                pack_audit_detail(audit_entry),
                audit_entry["at"],
            ),
        )
        for offer in offers:
            conn.execute(_INSERT_OFFER_SQL, tuple(offer.get(col) for col in _OFFER_COLUMNS))
        for delivery in deliveries or []:
            conn.execute(
                "INSERT INTO public.notification_deliveries "
                "(id, offer_id, channel, status, attempted_at, delivered_at) "
                "VALUES (%s, %s, %s, %s, %s, %s) ON CONFLICT (id) DO NOTHING",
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
            _request_hash, stored_ticket_id, expires_at = idempotency_value
            conn.execute(
                "INSERT INTO public.sos_idempotency (ticket_id, request_hash, expires_at) "
                "VALUES (%s, %s, to_timestamp(%s)) ON CONFLICT (request_hash) DO UPDATE SET "
                "ticket_id = EXCLUDED.ticket_id, expires_at = EXCLUDED.expires_at",
                (stored_ticket_id, _request_hash, expires_at),
            )
            conn.execute("DELETE FROM public.sos_idempotency WHERE expires_at <= now()")
    ticket["version"] = next_ver
    ticket["_persisted_version"] = next_ver


def pg_commit_batch(conn: Any, tickets: list[dict[str, Any]], audit_entry: dict[str, Any]) -> None:
    if not tickets:
        return
    committed: list[tuple[dict[str, Any], int]] = []
    with conn.transaction():
        for item in tickets:
            params = [item.get(col) for col in _COLUMNS] + [item["longitude"], item["latitude"]]
            committed.append((item, pg_commit_incident_row(conn, item, insert_sql=_INSERT_SQL, insert_params=params)))
            sync_extended_fields(conn, str(item["id"]), extract_extra_fields(item), ticket=item)
        conn.execute(
            "INSERT INTO public.audit_log (incident_id, actor, action, model_version, detail, at) VALUES (%s, %s, %s, %s, %s, %s)",
            (
                audit_entry["incident_id"],
                audit_entry["actor"],
                audit_entry["action"],
                audit_entry.get("model_version"),
                pack_audit_detail(audit_entry),
                audit_entry["at"],
            ),
        )
    for item, ver in committed:
        item["version"], item["_persisted_version"] = ver, ver
