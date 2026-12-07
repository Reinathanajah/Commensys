"""Admin CAD Broadcast Message preview & spatial online-user dispatch router."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException, Request

from backend.app import audit as audit_service, auth_service, presence_service, security, security_guards
from backend.app.config import get_settings
from backend.app.matching.chatbox.admin_broadcast import (
    MAX_BROADCAST_MESSAGE_LEN,
    dispatch_admin_broadcast_message,
    parse_broadcast_scope,
    resolve_broadcast_recipients,
)
from backend.app.matching.chatbox.admin_direct_message import (
    MAX_DIRECT_MESSAGE_LEN,
    dispatch_admin_direct_message,
)
from backend.app.security_guards import inspect_and_sanitize_text
from ..runtime import get_router_runtime, prep_admin_actor, run_sync

router = APIRouter(tags=["admin-broadcast"])


def _sanitize_broadcast_text(raw: Any) -> str:
    if not isinstance(raw, str):
        raise HTTPException(status_code=422, detail="Pesan broadcast wajib berupa teks.")
    trimmed = raw.strip()
    if not trimmed:
        raise HTTPException(status_code=422, detail="Pesan broadcast tidak boleh kosong.")
    if len(trimmed) > MAX_BROADCAST_MESSAGE_LEN:
        raise HTTPException(
            status_code=422,
            detail=f"Pesan broadcast maksimal {MAX_BROADCAST_MESSAGE_LEN} karakter.",
        )
    clean = inspect_and_sanitize_text(trimmed, max_len=MAX_BROADCAST_MESSAGE_LEN, field_name="message").strip()
    if not clean:
        raise HTTPException(status_code=422, detail="Pesan broadcast tidak valid setelah sanitasi.")
    return clean


@router.post("/api/admin/broadcast-messages/preview")
async def preview_admin_broadcast_targets(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    actor = await prep_admin_actor(rt, authorization)
    payload = body if isinstance(body, dict) else {}
    scope = await parse_broadcast_scope(payload)
    viewer = dict(actor) if actor is not None else {"id": "admin", "role": security.ADMIN_ROLE, "verified": True}
    recipients = await resolve_broadcast_recipients(presence_service.presence_service, viewer, scope)
    return {
        "ok": True,
        "recipient_count": len(recipients),
        "scope_mode": scope["scope_mode"],
        "location_label": scope["location_label"],
        "distance_km": scope["distance_km"],
        "distance_kind": scope["distance_kind"],
        "requires_outer_distance": bool(scope["requires_outer_distance"]),
    }


@router.post("/api/admin/broadcast-messages")
async def send_admin_broadcast_message(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    actor = await prep_admin_actor(rt, authorization)
    payload = body if isinstance(body, dict) else {}
    clean_message = _sanitize_broadcast_text(payload.get("message"))
    scope = await parse_broadcast_scope(payload)
    if scope.get("requires_outer_distance"):
        raise HTTPException(
            status_code=422,
            detail="Pilih Jarak Terluar terlebih dahulu untuk filter Kecamatan atau Kelurahan.",
        )
    viewer = dict(actor) if actor is not None else {"id": "admin", "role": security.ADMIN_ROLE, "verified": True}
    recipients = await resolve_broadcast_recipients(presence_service.presence_service, viewer, scope)
    result = await dispatch_admin_broadcast_message(
        rt,
        message_text=clean_message,
        scope=scope,
        recipients=recipients,
    )
    cache_bucket = getattr(request.app.state, "notif_cache", None)
    if isinstance(cache_bucket, dict):
        cache_bucket.clear()

    def _audit() -> None:
        fp = security_guards.resolve_client_fingerprint(
            request, trusted_proxies=get_settings().resolved_trusted_proxies
        )
        audit_service.record_security_event(
            actor=security.actor_audit_ref(viewer),
            action="admin_broadcast_message",
            incident_id=str(result["broadcast_id"]),
            detail={
                "scope_mode": result["scope_mode"],
                "location_label": result["location_label"],
                "distance_km": result["distance_km"],
                "recipient_count": result["recipient_count"],
                "message_len": len(clean_message),
            },
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface="admin_web",
        )

    await run_sync(_audit)
    return result


def _sanitize_direct_message_text(raw: Any) -> str:
    if not isinstance(raw, str):
        raise HTTPException(status_code=422, detail="Direct Message wajib berupa teks.")
    trimmed = raw.strip()
    if not trimmed:
        raise HTTPException(status_code=422, detail="Direct Message tidak boleh kosong atau hanya spasi.")
    if len(trimmed) > MAX_DIRECT_MESSAGE_LEN:
        raise HTTPException(
            status_code=422,
            detail=f"Direct Message maksimal {MAX_DIRECT_MESSAGE_LEN} karakter.",
        )
    clean = inspect_and_sanitize_text(trimmed, max_len=MAX_DIRECT_MESSAGE_LEN, field_name="message").strip()
    if not clean:
        raise HTTPException(status_code=422, detail="Direct Message tidak valid setelah sanitasi.")
    return clean


@router.post("/api/admin/direct-messages")
async def send_admin_direct_message(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    actor = await prep_admin_actor(rt, authorization)
    payload = body if isinstance(body, dict) else {}
    target_uid = str(payload.get("target_user_id") or "").strip()
    if not target_uid:
        raise HTTPException(status_code=422, detail="target_user_id wajib diisi.")
    clean_message = _sanitize_direct_message_text(payload.get("message"))

    def _lookup_target() -> dict[str, Any] | None:
        return auth_service.auth_service.get_user(target_uid) or auth_service.auth_service.find_user(target_uid)

    target_user = await run_sync(_lookup_target)
    if target_user is None:
        raise HTTPException(status_code=404, detail="Pengguna tujuan tidak ditemukan.")
    viewer = dict(actor) if actor is not None else {"id": "admin", "role": security.ADMIN_ROLE, "verified": True}
    result = await dispatch_admin_direct_message(rt, target_user=target_user, message_text=clean_message)
    cache_bucket = getattr(request.app.state, "notif_cache", None)
    if isinstance(cache_bucket, dict):
        cache_bucket.clear()

    def _audit() -> None:
        fp = security_guards.resolve_client_fingerprint(
            request, trusted_proxies=get_settings().resolved_trusted_proxies
        )
        audit_service.record_security_event(
            actor=security.actor_audit_ref(viewer),
            action="admin_direct_message",
            incident_id=str(result["direct_message_id"]),
            detail={
                "target_user_id": result["target_user_id"],
                "target_display_name": result["target_display_name"],
                "message_len": len(clean_message),
            },
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface="admin_web",
        )

    await run_sync(_audit)
    return result
