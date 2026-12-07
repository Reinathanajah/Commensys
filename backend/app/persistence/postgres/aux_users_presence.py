"""PostgreSQL user & real-time telemetry presence queries."""

from __future__ import annotations

from datetime import datetime, UTC
import json
import logging
from typing import Any
from collections.abc import Mapping

from .sql_contracts import PG_STORAGE_ERRORS, is_missing_column_error, iso_or_none, run_in_savepoint

_LOGGER = logging.getLogger("commencys.postgres_users")
_COOLDOWN_CONFIG_KEY = "deleted_email_cooldowns"


def pg_load_users(conn: Any) -> list[dict[str, Any]]:
    with conn.cursor() as cur:
        cur.execute("SELECT * FROM public.users")
        return [
            {
                **dict(r),
                "phone": r.get("phone") or None,
                "email": r.get("email") or None,
                "bio": r.get("bio") or "",
                "linkedin": r.get("linkedin") or "",
                "instagram": r.get("instagram") or "",
                "facebook": r.get("facebook") or "",
                "avatar_data": r.get("avatar_data") or None,
                "verified": bool(r.get("verified")),
                "is_dummy": bool(r.get("is_dummy")),
                "protected": bool(r.get("protected")),
                "created_at": iso_or_none(r.get("created_at")),
                "updated_at": iso_or_none(r.get("updated_at")),
            }
            for r in cur.fetchall()
        ]


def pg_upsert_user(conn: Any, user: Mapping[str, Any]) -> None:
    now_iso = datetime.now(UTC).isoformat()
    base_params = (
        user["id"],
        user["username"],
        user.get("display_name") or user["username"],
        user["password_hash"],
        user.get("phone") or "",
        user.get("email") or "",
        user["role"],
        bool(user.get("verified", True)),
        user.get("bio") or "",
        user.get("instagram") or "",
        user.get("avatar_data") or "",
        bool(user.get("is_dummy", False)),
        bool(user.get("protected", False)),
        user.get("initial_lat"),
        user.get("initial_lng"),
        user.get("created_at") or now_iso,
        user.get("updated_at") or now_iso,
    )
    full_sql = (
        "INSERT INTO public.users (id, username, display_name, password_hash, phone, email, role, "
        "verified, bio, linkedin, instagram, facebook, avatar_data, is_dummy, protected, "
        "initial_lat, initial_lng, created_at, updated_at) "
        "VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s) "
        "ON CONFLICT (id) DO UPDATE SET username = EXCLUDED.username, display_name = EXCLUDED.display_name, "
        "password_hash = EXCLUDED.password_hash, phone = EXCLUDED.phone, email = EXCLUDED.email, role = EXCLUDED.role, "
        "verified = EXCLUDED.verified, bio = EXCLUDED.bio, linkedin = EXCLUDED.linkedin, instagram = EXCLUDED.instagram, "
        "facebook = EXCLUDED.facebook, avatar_data = EXCLUDED.avatar_data, is_dummy = EXCLUDED.is_dummy, "
        "protected = EXCLUDED.protected, initial_lat = EXCLUDED.initial_lat, initial_lng = EXCLUDED.initial_lng, "
        "created_at = COALESCE(public.users.created_at, EXCLUDED.created_at), updated_at = EXCLUDED.updated_at"
    )
    full_params = (
        base_params[:9] + (user.get("linkedin") or "", base_params[9], user.get("facebook") or "") + base_params[10:]
    )
    try:
        run_in_savepoint(
            conn, "sp_commencys_user_write", lambda: conn.execute(full_sql, full_params), logger=_LOGGER, reraise=True
        )
    except PG_STORAGE_ERRORS as exc:
        if not is_missing_column_error(exc):
            raise
        conn.execute(
            "INSERT INTO public.users (id, username, display_name, password_hash, phone, email, role, "
            "verified, bio, instagram, avatar_data, is_dummy, protected, initial_lat, initial_lng, created_at, updated_at) "
            "VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s) "
            "ON CONFLICT (id) DO UPDATE SET username = EXCLUDED.username, display_name = EXCLUDED.display_name, "
            "password_hash = EXCLUDED.password_hash, phone = EXCLUDED.phone, email = EXCLUDED.email, role = EXCLUDED.role, "
            "verified = EXCLUDED.verified, bio = EXCLUDED.bio, instagram = EXCLUDED.instagram, avatar_data = EXCLUDED.avatar_data, "
            "is_dummy = EXCLUDED.is_dummy, protected = EXCLUDED.protected, initial_lat = EXCLUDED.initial_lat, "
            "initial_lng = EXCLUDED.initial_lng, created_at = COALESCE(public.users.created_at, EXCLUDED.created_at), "
            "updated_at = EXCLUDED.updated_at",
            base_params,
        )


def pg_load_presence(conn: Any) -> list[dict[str, Any]]:
    with conn.cursor() as cur:
        cur.execute("SELECT * FROM public.user_presence")
        return [
            {
                **dict(r),
                "latitude": float(r["latitude"]),
                "longitude": float(r["longitude"]),
                "heading": r.get("heading"),
                "speed_mps": r.get("speed_mps"),
                "incident_id": r.get("incident_id"),
                "client_surface": r.get("client_surface"),
                "device_id": r.get("device_id"),
                "updated_at": iso_or_none(r.get("updated_at")),
                "is_online": bool(r.get("is_online")),
            }
            for r in cur.fetchall()
        ]


def pg_upsert_presence(conn: Any, entry: Mapping[str, Any]) -> None:
    acc = entry.get("accuracy_m")
    base_params = (
        entry["user_id"],
        entry["username"],
        entry.get("display_name") or entry["username"],
        entry["role"],
        float(entry["latitude"]),
        float(entry["longitude"]),
        float(acc) if acc is not None else None,
        entry["location_source"],
        entry["updated_at"],
        float(entry["updated_epoch"]),
        bool(entry.get("is_online", True)),
    )
    full_sql = (
        "INSERT INTO public.user_presence (user_id, username, display_name, role, latitude, longitude, "
        "accuracy_m, heading, speed_mps, incident_id, client_surface, device_id, location_source, updated_at, updated_epoch, is_online) "
        "VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s) ON CONFLICT (user_id) DO UPDATE SET "
        "username = EXCLUDED.username, display_name = EXCLUDED.display_name, role = EXCLUDED.role, "
        "latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude, accuracy_m = EXCLUDED.accuracy_m, "
        "heading = EXCLUDED.heading, speed_mps = EXCLUDED.speed_mps, incident_id = EXCLUDED.incident_id, "
        "client_surface = EXCLUDED.client_surface, device_id = EXCLUDED.device_id, "
        "location_source = EXCLUDED.location_source, updated_at = EXCLUDED.updated_at, "
        "updated_epoch = EXCLUDED.updated_epoch, is_online = EXCLUDED.is_online"
    )
    full_params = (
        base_params[:7]
        + (
            entry.get("heading"),
            entry.get("speed_mps"),
            entry.get("incident_id"),
            entry.get("client_surface"),
            entry.get("device_id"),
        )
        + base_params[7:]
    )
    try:
        run_in_savepoint(
            conn,
            "sp_commencys_presence_write",
            lambda: conn.execute(full_sql, full_params),
            logger=_LOGGER,
            reraise=True,
        )
    except PG_STORAGE_ERRORS as exc:
        if not is_missing_column_error(exc):
            raise
        conn.execute(
            "INSERT INTO public.user_presence (user_id, username, display_name, role, latitude, longitude, "
            "accuracy_m, location_source, updated_at, updated_epoch, is_online) "
            "VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s) ON CONFLICT (user_id) DO UPDATE SET "
            "username = EXCLUDED.username, display_name = EXCLUDED.display_name, role = EXCLUDED.role, "
            "latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude, accuracy_m = EXCLUDED.accuracy_m, "
            "location_source = EXCLUDED.location_source, updated_at = EXCLUDED.updated_at, "
            "updated_epoch = EXCLUDED.updated_epoch, is_online = EXCLUDED.is_online",
            base_params,
        )
    _sync_presence_geom(conn, entry)


def _sync_presence_geom(conn: Any, entry: Mapping[str, Any]) -> None:
    lat, lng = float(entry["latitude"]), float(entry["longitude"])
    if not (-90.0 <= lat <= 90.0 and -180.0 <= lng <= 180.0):
        return
    run_in_savepoint(
        conn,
        "sp_commencys_presence_geom",
        lambda: conn.execute(
            "UPDATE public.user_presence SET geom = ST_SetSRID(ST_MakePoint(%s, %s), 4326)::geography WHERE user_id = %s",
            (lng, lat, entry["user_id"]),
        ),
        logger=_LOGGER,
        ignore_missing_column=True,
        log_msg="Failed updating user_presence.geom",
    )


def pg_load_user_surveys(conn: Any) -> list[dict[str, Any]]:
    def _query() -> list[Any]:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM public.user_surveys")
            return list(cur.fetchall())

    rows = run_in_savepoint(
        conn,
        "sp_commencys_survey_read",
        _query,
        logger=_LOGGER,
        ignore_missing_table=True,
        reraise=True,
        default=None,
    )
    if rows is None:
        return []
    out: list[dict[str, Any]] = []
    for r in rows:
        raw_prof = r.get("survey_profile")
        if isinstance(raw_prof, str) and raw_prof.strip():
            try:
                raw_prof = json.loads(raw_prof)
            except ValueError:
                raw_prof = {}
        out.append(
            {
                "user_id": str(r["user_id"]),
                "profession": str(r.get("profession") or ""),
                "interest_text": str(r.get("interest_text") or ""),
                "survey_completed": bool(r.get("survey_completed", False)),
                "survey_completed_at": iso_or_none(r.get("survey_completed_at")),
                "survey_profile": dict(raw_prof) if isinstance(raw_prof, Mapping) else {},
                "offer_opt_in": bool(r.get("offer_opt_in", True)),
                "updated_at": iso_or_none(r.get("updated_at")),
            }
        )
    return out


def pg_upsert_user_survey(conn: Any, survey: Mapping[str, Any]) -> None:
    now_iso = datetime.now(UTC).isoformat()
    profile_json = json.dumps(survey.get("survey_profile") or {}, ensure_ascii=False, separators=(",", ":"))
    conn.execute(
        "INSERT INTO public.user_surveys "
        "(user_id, profession, interest_text, survey_completed, survey_completed_at, survey_profile, offer_opt_in, updated_at) "
        "VALUES (%s, %s, %s, %s, %s, %s::jsonb, %s, %s) "
        "ON CONFLICT (user_id) DO UPDATE SET "
        "profession = EXCLUDED.profession, interest_text = EXCLUDED.interest_text, "
        "survey_completed = EXCLUDED.survey_completed, survey_completed_at = EXCLUDED.survey_completed_at, "
        "survey_profile = EXCLUDED.survey_profile, offer_opt_in = EXCLUDED.offer_opt_in, "
        "updated_at = EXCLUDED.updated_at",
        (
            str(survey["user_id"]),
            str(survey.get("profession") or ""),
            str(survey.get("interest_text") or ""),
            bool(survey.get("survey_completed", False)),
            survey.get("survey_completed_at"),
            profile_json,
            bool(survey.get("offer_opt_in", True)),
            survey.get("updated_at") or now_iso,
        ),
    )


def pg_load_deleted_email_cooldowns(conn: Any) -> dict[str, float]:
    def _query() -> dict[str, float]:
        with conn.cursor() as cur:
            cur.execute("SELECT value FROM public.system_config WHERE key = %s", (_COOLDOWN_CONFIG_KEY,))
            row = cur.fetchone()
        if not row:
            return {}
        val = row["value"]
        parsed = json.loads(val) if isinstance(val, str) else val
        if not isinstance(parsed, dict):
            return {}
        return {str(k): float(v) for k, v in parsed.items()}

    return dict(
        run_in_savepoint(
            conn,
            "sp_commencys_del_cooldown_read",
            _query,
            logger=_LOGGER,
            ignore_missing_table=True,
            log_msg="Failed to load deleted cooldowns from PostgreSQL",
            default={},
        )
        or {}
    )


def pg_save_deleted_email_cooldowns(conn: Any, cooldowns: Mapping[str, float]) -> None:
    sql = (
        "INSERT INTO public.system_config (key, value, updated_at) VALUES (%s, %s::jsonb, NOW()) "
        "ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = NOW()"
    )
    run_in_savepoint(
        conn,
        "sp_commencys_del_cooldown_write",
        lambda: conn.execute(sql, (_COOLDOWN_CONFIG_KEY, json.dumps(dict(cooldowns)))),
        logger=_LOGGER,
        ignore_missing_table=True,
        log_msg="Failed to save deleted cooldowns to PostgreSQL",
    )


def pg_load_password_history(conn: Any) -> dict[str, list[str]]:
    def _query() -> dict[str, list[str]]:
        with conn.cursor() as cur:
            cur.execute("SELECT value FROM public.system_config WHERE key = %s", ("password_history",))
            row = cur.fetchone()
        if not row:
            return {}
        val = row["value"]
        parsed = json.loads(val) if isinstance(val, str) else val
        if not isinstance(parsed, dict):
            return {}
        return {
            str(k): [str(h) for h in v if isinstance(h, str) and h] for k, v in parsed.items() if isinstance(v, list)
        }

    return dict(
        run_in_savepoint(
            conn,
            "sp_commencys_pwd_history_read",
            _query,
            logger=_LOGGER,
            ignore_missing_table=True,
            log_msg="Failed to load password history from PostgreSQL",
            default={},
        )
        or {}
    )


def pg_save_password_history(conn: Any, history: Mapping[str, list[str]]) -> None:
    sql = (
        "INSERT INTO public.system_config (key, value, updated_at) VALUES (%s, %s::jsonb, NOW()) "
        "ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = NOW()"
    )
    payload = json.dumps({str(k): list(v) for k, v in history.items()})
    run_in_savepoint(
        conn,
        "sp_commencys_pwd_history_write",
        lambda: conn.execute(sql, ("password_history", payload)),
        logger=_LOGGER,
        ignore_missing_table=True,
        log_msg="Failed to save password history to PostgreSQL",
    )
