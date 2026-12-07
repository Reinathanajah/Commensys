"""REST routes for Account Reporting & Admin Moderation vertical slice."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Body, Header, Request

from backend.app import auth_service, presence_service, security, security_guards
from backend.app import audit as audit_service
from backend.app.auth.accounts.account_cleanup import broadcast_incident_cleanup_frames, release_user_from_incidents
from backend.app.config import get_settings
from backend.app.moderation import moderation_service
from backend.app.moderation.report_notifications import dispatch_report_notification
from ...schema_models import ReportAccountCreateRequest, ReportAccountUpdateRequest
from ...security_guards import inspect_and_sanitize_text
from ..accounts.admin_accounts_router import broadcast_users_updated
from ..runtime import get_router_runtime, prep_admin_actor, run_sync

router = APIRouter(tags=["moderation"])


@router.post("/api/reported-accounts", status_code=201)
@router.post("/api/accounts/report", status_code=201)
async def create_account_report(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _create() -> dict[str, Any]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        payload = rt.validate(ReportAccountCreateRequest, body)
        clean_target = inspect_and_sanitize_text(payload.target_identifier, max_len=120, field_name="target_identifier")
        clean_reason = inspect_and_sanitize_text(payload.reason, max_len=2000, field_name="reason")
        view = moderation_service.moderation_service.create_report(
            reporter=actor,
            target_identifier=clean_target,
            reason=clean_reason,
            target_user_id=payload.target_user_id,
            incident_id=payload.incident_id,
        )
        fp = security_guards.resolve_client_fingerprint(
            request, trusted_proxies=get_settings().resolved_trusted_proxies
        )
        audit_service.record_security_event(
            actor=security.actor_audit_ref(actor),
            action="reported_account_create",
            incident_id=view["reportId"],
            detail={"target": clean_target},
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface="moderation",
        )
        return view

    view = await run_sync(_create)
    await rt.broadcaster.send({"type": "reported_account.created", "report": view})
    return view


@router.get("/api/reported-accounts/mine")
async def list_my_account_reports(
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> list[dict[str, Any]]:
    rt = get_router_runtime()
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _load() -> list[dict[str, Any]]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        return moderation_service.moderation_service.list_reports(reporter_id=str(actor["id"]), include_dismissed=True)

    return await run_sync(_load)


@router.get("/api/reported-accounts")
@router.get("/api/admin/reported-accounts")
async def list_reported_accounts(
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> list[dict[str, Any]]:
    rt = get_router_runtime()
    await prep_admin_actor(rt, authorization)
    if rt.sync_stale is not None:
        await rt.sync_stale()
    return await run_sync(moderation_service.moderation_service.list_reports)


async def _apply_report_update(
    report_id: str,
    request: Request,
    payload: ReportAccountUpdateRequest,
    authorization: str | None,
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _apply() -> tuple[Any, dict[str, Any], dict[str, Any] | None]:
        rt.ensure_store()
        actor = rt.require_verified_admin(authorization)
        resp_text = payload.admin_response if payload.admin_response is not None else payload.resolution_note
        clean_resp = (
            inspect_and_sanitize_text(resp_text, max_len=2000, field_name="admin_response")
            if resp_text is not None
            else None
        )
        view = moderation_service.moderation_service.update_report(
            report_id,
            actor=actor,
            status=payload.status,
            admin_response=clean_resp,
            dismissed_by_admin=payload.dismissed_by_admin,
            recipient_role=payload.recipient_role,
            send_notification=payload.send_notification,
        )
        dispatched = view.pop("_dispatched_notification", None)
        fp = security_guards.resolve_client_fingerprint(
            request, trusted_proxies=get_settings().resolved_trusted_proxies
        )
        action_name = (
            "reported_account_notify"
            if dispatched
            else ("reported_account_archive" if payload.dismissed_by_admin else "reported_account_update")
        )
        rec_party = view.get("reportedUser") if payload.recipient_role == "reported" else view.get("reporterUser")
        rec_name = (rec_party or {}).get("displayName") if isinstance(rec_party, dict) else None
        audit_service.record_security_event(
            actor=security.actor_audit_ref(actor),
            action=action_name,
            incident_id=report_id,
            detail={
                "status": view["status"],
                **(
                    {
                        "recipient_role": payload.recipient_role,
                        "recipient_display_name": rec_name,
                        "dispatch_seq": dispatched.get("seq"),
                    }
                    if dispatched
                    else {}
                ),
            },
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface="moderation",
        )
        return actor, view, dispatched

    actor, view, dispatched = await run_sync(_apply)
    if view.get("dismissedByAdmin"):
        await rt.broadcaster.send({"type": "reported_account.archived", "report_id": report_id})
    await rt.broadcaster.send({"type": "reported_account.updated", "report": view})
    if dispatched:
        await dispatch_report_notification(rt, entry=dispatched)
        cache_bucket = getattr(request.app.state, "notif_cache", None)
        if isinstance(cache_bucket, dict):
            cache_bucket.clear()
    raw_reported = view.get("reportedUser")
    reported_user: dict[str, Any] = raw_reported if isinstance(raw_reported, dict) else {}
    target_id = str(reported_user.get("userId") or view.get("targetUserId") or view.get("target_user_id") or "")
    if view.get("status") == "Suspended" and target_id:
        mutated = await release_user_from_incidents(rt, target_id, reason="account_suspended")
        await broadcast_incident_cleanup_frames(rt, mutated, dict(actor))
        await rt.broadcaster.send({"type": "presence.offline", "user_id": target_id})
        telemetry = await run_sync(
            lambda: presence_service.presence_service.telemetry_snapshot(auth_service.auth_service.list_user_ids())
        )
        await rt.broadcaster.send({"type": "telemetry.presence_updated", **telemetry})
        await broadcast_users_updated("user_suspended", target_id)
    return view


@router.patch("/api/reported-accounts/{report_id}")
@router.post("/api/admin/reported-accounts/{report_id}/resolve")
async def update_reported_account(
    report_id: str,
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    return await _apply_report_update(report_id, request, rt.validate(ReportAccountUpdateRequest, body), authorization)


@router.post("/api/reported-accounts/{report_id}/hide")
async def hide_reported_account(
    report_id: str,
    request: Request,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await _apply_report_update(
        report_id, request, ReportAccountUpdateRequest(dismissed_by_admin=True), authorization
    )
