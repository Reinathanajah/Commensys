"""Event-scoped participant resolution, coordinate masking, and authorization for calls."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException

from backend.app.auth import service as auth_service
from backend.app.cache import canonical_fallback_store
from backend.app.cache.invariants.relation_sync import sync_fallback_relations_once
from backend.app.config import get_settings
from backend.app.moderation import moderation_service
from backend.app.moderation.report_notifications import counts_for
from backend.app.presence import service as presence_service
from backend.app.presence.coordinates import COARSE_DECIMALS
from backend.app.presence.telemetry_progression import sync_responder_route_progression
from backend.app.realtime import volunteer_queue
from backend.app.security_guard.avatar_security import resolve_default_avatar_color
from backend.app.workflow.user_profile_enrichment import build_rich_user_profile_extras

INACTIVE_CALL_EVENT_STATUSES = frozenset({"resolved", "rejected", "cancelled", "purged"})


def resolve_participant_coordinates(
    user: Mapping[str, Any] | None,
    presence_entry: Mapping[str, Any] | None,
    *,
    may_view_exact: bool,
    ticket: Mapping[str, Any] | None = None,
    uid: str = "",
    persist_store: Any = None,
) -> tuple[float | None, float | None, str]:
    """Return viewer-safe participant coordinates from presence or user record (or gated dev simulation)."""
    cfg = get_settings()
    if cfg.enable_telemetry_simulation and not cfg.is_production_env:
        progressed = sync_responder_route_progression(
            ticket,
            uid or str((user or {}).get("id") or ""),
            user=user,
            presence_entry=presence_entry,
            presence_svc=presence_service.presence_service,
            persist_store=persist_store,
        )
        if progressed is not None:
            p_lat, p_lng, _ = progressed
            if may_view_exact:
                return p_lat, p_lng, "exact"
            return round(p_lat, COARSE_DECIMALS), round(p_lng, COARSE_DECIMALS), "coarse"
    lat_raw = (presence_entry or {}).get("latitude")
    lng_raw = (presence_entry or {}).get("longitude")
    precision = str((presence_entry or {}).get("location_precision") or "").strip().lower()
    if lat_raw is None or lng_raw is None:
        lat_raw = (user or {}).get("initial_lat")
        lng_raw = (user or {}).get("initial_lng")
        precision = ""
    try:
        if lat_raw is None or lng_raw is None:
            return None, None, "none"
        lat, lng = float(lat_raw), float(lng_raw)
    except (TypeError, ValueError):
        return None, None, "none"
    if may_view_exact:
        return lat, lng, (precision or "exact")
    return round(lat, COARSE_DECIMALS), round(lng, COARSE_DECIMALS), "coarse"


def resolve_event_participant_ids(ticket: Mapping[str, Any]) -> tuple[str, list[str]]:
    """Return (reporter_ref, active_accepted_volunteer_ids) with duplicates removed."""
    reporter_ref = str(ticket.get("reporter_ref") or "").strip()
    if not reporter_ref and ticket.get("reporter_name"):
        rep_u = auth_service.auth_service.find_user(str(ticket.get("reporter_name")))
        if rep_u:
            reporter_ref = str(rep_u["id"])
    volunteers = [uid for uid in volunteer_queue.accepted_volunteer_ids(ticket) if uid and uid != reporter_ref]
    return reporter_ref, volunteers


def _is_admin_uid(uid: str, explicit_role: str | None = None) -> bool:
    if str(explicit_role or "").strip().lower() == "admin" or str(uid or "").startswith("usr_adm"):
        return True
    u = _lookup_user(uid)
    return str((u or {}).get("role") or "").strip().lower() == "admin"


def assert_event_call_participants(
    ticket: Mapping[str, Any],
    *,
    caller_id: str,
    target_user_id: str,
    caller_role: str | None = None,
) -> tuple[str, list[str]]:
    """Event-driven call gate: allow calls strictly while the event is active to any event participant."""
    reporter_ref, active_volunteers = resolve_event_participant_ids(ticket)
    admin_involved = _is_admin_uid(caller_id, caller_role) or _is_admin_uid(target_user_id)
    status = str(ticket.get("status") or "").strip().lower()
    if status in INACTIVE_CALL_EVENT_STATUSES and not admin_involved:
        raise HTTPException(status_code=409, detail="In-app calls are only available while the event is active.")
    allowed = ({reporter_ref} if reporter_ref else set()) | set(active_volunteers)
    if admin_involved:
        other_uid = target_user_id if _is_admin_uid(caller_id, caller_role) else caller_id
        if not allowed or other_uid in allowed or _lookup_user(other_uid) is not None:
            return reporter_ref, active_volunteers
    if target_user_id not in allowed:
        raise HTTPException(
            status_code=403,
            detail="Panggilan hanya terbuka untuk peserta yang terdaftar pada event aktif ini.",
        )
    return reporter_ref, active_volunteers


def _lookup_user(uid: str) -> dict[str, Any] | None:
    svc = auth_service.auth_service
    return svc.get_user(uid) or svc.find_user(uid) if uid else None


def _admin_participant_extras(
    user: Mapping[str, Any] | None,
    uid: str,
    *,
    viewer_id: str,
    reports: list[dict[str, Any]] | None,
) -> dict[str, Any]:
    role = str((user or {}).get("role") or "volunteer").strip().lower()
    alts = [str((user or {}).get(k)) for k in ("username", "email", "phone") if (user or {}).get(k)]
    rep_cnt, _ = counts_for(reports or [], uid, (user or {}).get("username"), alt_identifiers=alts)
    joined_raw = str((user or {}).get("created_at") or "").strip()
    return {
        "email": (user or {}).get("email"),
        "joined_at": joined_raw or None,
        "reported_accu": int(rep_cnt),
        "reported_count": int(rep_cnt),
        "can_delete_user": bool(uid and uid != viewer_id and role != "admin"),
    }


def build_public_participant_summary(
    uid: str,
    *,
    incidents: list[dict[str, Any]],
    presence_map: Mapping[str, Mapping[str, Any]],
    fallback_name: str = "Relawan Commensys",
    viewer_id: str = "",
    active: bool = True,
    is_reporter: bool = False,
    viewer_is_participant: bool = False,
    viewer_is_admin: bool = False,
    ticket: Mapping[str, Any] | None = None,
    reports: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Serialize public profile summary, viewer-safe coordinates, & call eligibility for one participant."""
    user = _lookup_user(uid)
    extras = build_rich_user_profile_extras(incidents, user, fallback_ref=uid)
    name = (
        str((user or {}).get("display_name") or (user or {}).get("username") or fallback_name).strip() or fallback_name
    )
    avatar_color = (user or {}).get("avatar_color") or (
        resolve_default_avatar_color(user) if user else resolve_default_avatar_color(uid)
    )
    pres = presence_map.get(uid) or {}
    is_self = bool(viewer_id and viewer_id == uid)
    lat, lng, loc_prec = resolve_participant_coordinates(
        user,
        pres,
        may_view_exact=bool(is_self or viewer_is_participant or viewer_is_admin),
        ticket=ticket,
        uid=uid,
        persist_store=presence_service.presence_service._store_ref,
    )
    event_id = str((ticket or {}).get("id") or "").strip()
    blk_me = bool(viewer_id and not is_self and canonical_fallback_store.is_directed_block(viewer_id, uid, fresh=False))
    event_blk_me = bool(
        viewer_id
        and event_id
        and not is_self
        and canonical_fallback_store.is_event_call_blocked(viewer_id, uid, event_id, fresh=False)
    )
    muted = bool(viewer_id and not is_self and canonical_fallback_store.is_muted_user(viewer_id, uid, fresh=False))
    target_is_admin = _is_admin_uid(uid, str((user or {}).get("role") or ""))
    blocked_by_viewer = blk_me or event_blk_me
    summary: dict[str, Any] = {
        "user_id": uid,
        "display_name": name,
        "username": (user or {}).get("username") or uid,
        "role": (user or {}).get("role") or "volunteer",
        "avatar_data": (user or {}).get("avatar_data"),
        "avatar_color": avatar_color,
        "joined_at": (user or {}).get("created_at"),
        "bio": extras["bio"],
        "profession": extras["profession"],
        "interest_text": extras["interest_text"],
        "last_event": extras["last_event"],
        "linkedin": extras["linkedin"],
        "instagram": extras["instagram"],
        "facebook": extras["facebook"],
        "is_online": bool(pres.get("is_online", False)),
        "latitude": lat,
        "longitude": lng,
        "location_precision": loc_prec,
        "request_ticket_count": extras["request_ticket_count"],
        "volunteering_done_count": extras["volunteering_done_count"],
        "is_muted_by_me": muted,
        "is_call_blocked_by_me": blk_me,
        "is_event_call_blocked_by_me": event_blk_me,
        "is_blocked_by_user": False,
        "is_call_blocked": blocked_by_viewer,
        "can_call": bool(
            active and viewer_id and not is_self and not blocked_by_viewer and (viewer_is_admin or not target_is_admin)
        ),
    }
    if viewer_is_admin:
        summary.update(_admin_participant_extras(user, uid, viewer_id=viewer_id, reports=reports))
    return summary


def _snapshot_reports_if_admin(viewer_is_admin: bool) -> list[dict[str, Any]] | None:
    if not viewer_is_admin:
        return None
    with moderation_service.moderation_service._lock:
        return [dict(r) for r in moderation_service.moderation_service._reports.values()]


def serialize_event_participants(
    rt: Any,
    ticket: Mapping[str, Any],
    *,
    viewer: Mapping[str, Any] | None = None,
) -> dict[str, Any]:
    """Build Event Detail volunteer grid + call eligibility payload."""
    status = str(ticket.get("status") or "").strip().lower()
    active = status not in INACTIVE_CALL_EVENT_STATUSES
    reporter_ref, active_volunteers = resolve_event_participant_ids(ticket)
    completed = [
        str(x).strip()
        for x in (ticket.get("completed_volunteer_ids") or ())
        if str(x).strip() and str(x).strip() != reporter_ref
    ]
    volunteer_ids = active_volunteers if active else (completed or active_volunteers)
    incidents = rt.list_incidents()
    presence_map = presence_service.presence_service.snapshot_by_user_id(
        viewer or {"id": reporter_ref, "role": "volunteer"}
    )
    viewer_id = str((viewer or {}).get("id") or "").strip()
    if viewer_id:
        sync_fallback_relations_once(canonical_fallback_store, viewer_id=viewer_id)
    viewer_is_admin = _is_admin_uid(viewer_id, str((viewer or {}).get("role") or "")) if viewer else False
    admin_reports = _snapshot_reports_if_admin(viewer_is_admin)
    active_set = ({reporter_ref} if reporter_ref else set()) | set(active_volunteers)
    v_part = bool(viewer_id and viewer_id in active_set)
    reporter = (
        build_public_participant_summary(
            reporter_ref,
            incidents=incidents,
            presence_map=presence_map,
            fallback_name=str(ticket.get("reporter_name") or "Pelapor Commensys"),
            viewer_id=viewer_id,
            active=active,
            is_reporter=True,
            viewer_is_participant=v_part,
            viewer_is_admin=viewer_is_admin,
            ticket=ticket,
            reports=admin_reports,
        )
        if reporter_ref
        else None
    )
    volunteers = [
        build_public_participant_summary(
            uid,
            incidents=incidents,
            presence_map=presence_map,
            viewer_id=viewer_id,
            active=active,
            is_reporter=False,
            viewer_is_participant=v_part,
            viewer_is_admin=viewer_is_admin,
            ticket=ticket,
            reports=admin_reports,
        )
        for uid in volunteer_ids
        if viewer_is_admin or not _is_admin_uid(uid)
    ]
    can_call_reporter = bool(reporter_ref and viewer_id != reporter_ref)
    can_call_any_volunteer = any(v["user_id"] != viewer_id for v in volunteers)
    return {
        "event_id": str(ticket.get("id") or ""),
        "status": status,
        "active": active,
        "reporter_id": reporter_ref or None,
        "reporter": reporter,
        "volunteers": volunteers,
        "accepted_volunteer_ids": active_volunteers,
        "participant_ids": ([reporter_ref] if reporter_ref else []) + active_volunteers,
        "can_viewer_call": bool(active and viewer_id and (can_call_reporter or can_call_any_volunteer)),
    }
