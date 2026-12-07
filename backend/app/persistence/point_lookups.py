"""Single-row Postgres point lookups & delta sync mixin for PostgresStateStore."""

from __future__ import annotations

import json
import logging
from typing import Any
from collections.abc import Mapping

from .postgres.aux_moderation_audit import _decode_notifs
from .postgres.sql_contracts import iso_or_none, run_in_savepoint

_LOGGER = logging.getLogger("commencys.pg_point_lookups")


def _row_to_pg_user(r: Mapping[str, Any]) -> dict[str, Any]:
    return {
        "id": str(r["id"]),
        "username": str(r["username"]),
        "display_name": str(r.get("display_name") or r["username"]),
        "password_hash": str(r["password_hash"]),
        "phone": r.get("phone"),
        "email": r.get("email"),
        "role": str(r.get("role") or "reporter"),
        "verified": bool(r.get("verified", True)),
        "bio": r.get("bio") or "",
        "linkedin": r.get("linkedin") or "",
        "instagram": r.get("instagram") or "",
        "facebook": r.get("facebook") or "",
        "avatar_data": r.get("avatar_data"),
        "is_dummy": bool(r.get("is_dummy", False)),
        "protected": bool(r.get("protected", False)),
        "initial_lat": float(r["initial_lat"]) if r.get("initial_lat") is not None else None,
        "initial_lng": float(r["initial_lng"]) if r.get("initial_lng") is not None else None,
        "created_at": iso_or_none(r.get("created_at")),
        "updated_at": iso_or_none(r.get("updated_at")),
    }


def pg_load_user_by_id(conn: Any, user_id: str) -> dict[str, Any] | None:
    def _q() -> dict[str, Any] | None:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM public.users WHERE id = %s", (user_id,))
            row = cur.fetchone()
        return _row_to_pg_user(row) if row else None

    return run_in_savepoint(
        conn, "sp_commencys_user_by_id", _q, logger=_LOGGER, ignore_missing_table=True, default=None
    )


def pg_load_user_candidates(
    conn: Any, identifier: str, *, phone_variants: tuple[str, ...] = ()
) -> list[dict[str, Any]]:
    needle = identifier.strip()
    if not needle:
        return []
    low = needle.lower()
    clauses = ["id = %s", "LOWER(username) = %s", "LOWER(email) = %s", "LOWER(TRIM(display_name)) = %s", "phone = %s"]
    params: list[Any] = [needle, low, low, low, needle]
    for variant in phone_variants:
        if variant and variant != needle:
            clauses.append("phone = %s")
            params.append(variant)

    def _q() -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            cur.execute(f"SELECT * FROM public.users WHERE {' OR '.join(clauses)} LIMIT 10", tuple(params))  # nosec B608  # noqa: S608
            return [_row_to_pg_user(r) for r in cur.fetchall()]

    return list(
        run_in_savepoint(conn, "sp_commencys_user_lookup", _q, logger=_LOGGER, ignore_missing_table=True, default=[])
        or []
    )


def pg_load_presence_by_user(conn: Any, user_id: str) -> dict[str, Any] | None:
    def _q() -> dict[str, Any] | None:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM public.user_presence WHERE user_id = %s", (user_id,))
            r = cur.fetchone()
        if not r:
            return None
        return {
            "user_id": str(r["user_id"]),
            "username": str(r.get("username") or r["user_id"]),
            "display_name": str(r.get("display_name") or r.get("username") or r["user_id"]),
            "role": str(r.get("role") or "volunteer"),
            "latitude": float(r["latitude"]),
            "longitude": float(r["longitude"]),
            "accuracy_m": float(r["accuracy_m"]) if r.get("accuracy_m") is not None else None,
            "heading": float(r["heading"]) if r.get("heading") is not None else None,
            "speed_mps": float(r["speed_mps"]) if r.get("speed_mps") is not None else None,
            "incident_id": r.get("incident_id"),
            "client_surface": r.get("client_surface"),
            "device_id": r.get("device_id"),
            "location_source": str(r.get("location_source") or "gps"),
            "updated_at": iso_or_none(r.get("updated_at")),
            "updated_epoch": float(r.get("updated_epoch") or 0.0),
            "is_online": bool(r.get("is_online", True)),
        }

    return run_in_savepoint(
        conn, "sp_commencys_pres_by_uid", _q, logger=_LOGGER, ignore_missing_table=True, default=None
    )


def pg_load_reported_account_by_id(conn: Any, report_id: str) -> dict[str, Any] | None:
    def _q() -> dict[str, Any] | None:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM public.reported_accounts WHERE id = %s", (report_id,))
            r = cur.fetchone()
        if not r:
            return None
        return {
            "id": r["id"],
            "reporter_user_id": r["reporter_user_id"],
            "target_identifier": r.get("target_identifier") or r.get("target_user_id") or "",
            "target_user_id": r.get("target_user_id") or None,
            "incident_id": r.get("incident_id") or None,
            "reason": r["reason"],
            "status": r.get("status") or "Pending",
            "admin_response": r.get("admin_response")
            if r.get("admin_response") is not None
            else (r.get("resolution_note") or ""),
            "reviewed_by": r.get("reviewed_by") or None,
            "created_at": iso_or_none(r.get("created_at")),
            "reviewed_at": iso_or_none(
                r.get("reviewed_at") if r.get("reviewed_at") is not None else r.get("resolved_at")
            ),
            "dismissed_by_admin": bool(r.get("dismissed_by_admin", False)),
            "dispatched_notifications": _decode_notifs(r.get("dispatched_notifications")),
        }

    return run_in_savepoint(conn, "sp_commencys_rep_by_id", _q, logger=_LOGGER, ignore_missing_table=True, default=None)


def pg_load_user_survey(conn: Any, user_id: str) -> dict[str, Any] | None:
    def _q() -> dict[str, Any] | None:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM public.user_surveys WHERE user_id = %s", (user_id,))
            r = cur.fetchone()
        if not r:
            return None
        raw_prof = r.get("survey_profile")
        prof = (
            json.loads(raw_prof)
            if isinstance(raw_prof, str)
            else (dict(raw_prof) if isinstance(raw_prof, Mapping) else {})
        )
        return {
            "user_id": str(r["user_id"]),
            "profession": str(r.get("profession") or ""),
            "interest_text": str(r.get("interest_text") or ""),
            "survey_completed": bool(r.get("survey_completed", False)),
            "survey_completed_at": iso_or_none(r.get("survey_completed_at")),
            "survey_profile": prof if isinstance(prof, dict) else {},
            "offer_opt_in": bool(r.get("offer_opt_in", True)),
            "updated_at": iso_or_none(r.get("updated_at")),
        }

    return run_in_savepoint(
        conn, "sp_commencys_survey_by_id", _q, logger=_LOGGER, ignore_missing_table=True, default=None
    )


class PostgresPointLookupMixin:
    """Single-row point lookups and delta sync exposed on PostgresStateStore."""

    def load_user_by_id(self: Any, user_id: str) -> dict[str, Any] | None:
        return self._run_tx_safe("user point read", pg_load_user_by_id, user_id)

    def load_user_candidates(
        self: Any, identifier: str, *, phone_variants: tuple[str, ...] = ()
    ) -> list[dict[str, Any]]:
        return list(
            self._run_tx_safe(
                "user lookup", pg_load_user_candidates, identifier, phone_variants=phone_variants, default=[]
            )
            or []
        )

    def load_user_survey(self: Any, user_id: str) -> dict[str, Any] | None:
        return self._run_tx_safe("user_survey point read", pg_load_user_survey, user_id)

    def load_presence_by_user(self: Any, user_id: str) -> dict[str, Any] | None:
        return self._run_tx_safe("presence point read", pg_load_presence_by_user, user_id)

    def load_reported_account_by_id(self: Any, report_id: str) -> dict[str, Any] | None:
        return self._run_tx_safe("reported_account point read", pg_load_reported_account_by_id, report_id)

    def load_incidents_delta(
        self: Any, since_updated_at: str | None = None, *, since_audit_seq: int = 0, limit: int = 200
    ) -> tuple[list[dict[str, Any]], str | None, list[dict[str, Any]], int]:
        from .pg_delta_sync import pg_load_incidents_delta
        from .postgres.state_ops import unpack_pg_incident_row

        return self._run_tx(
            "delta read",
            pg_load_incidents_delta,
            since_updated_at=since_updated_at,
            since_audit_seq=since_audit_seq,
            limit=limit,
            row_mapper=unpack_pg_incident_row,
        )
