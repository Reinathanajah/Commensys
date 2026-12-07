"""UU PDP rights endpoints: legal disclosure, personal data export, and AI triage appeal."""

from __future__ import annotations

from collections.abc import MutableMapping
from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException, Request, Response
from fastapi.concurrency import run_in_threadpool

from backend.app import audit as audit_service
from backend.app import auth_service, security, security_guards
from backend.app.auth.data_export import build_user_data_export
from backend.app.auth.legal_versions import build_legal_current_payload
from backend.app.cache import is_purged_incident
from backend.app.config import get_settings
from backend.app.incident_workflow import STATUS_CANCELLED, STATUS_RESOLVED, audit_entry, bump, now_iso, public_view
from backend.app.presence import coordinates
from backend.app.schemas import TriageAppealRequest
from backend.app.workflow import commit_guard, ticket_locks
from ..runtime import get_router_runtime, run_sync

router = APIRouter(tags=["privacy-rights"])
_TERMINAL_APPEAL_STATUSES = frozenset({STATUS_RESOLVED, STATUS_CANCELLED})


@router.get("/api/legal/current")
def get_legal_current(response: Response) -> dict[str, Any]:
    """Return active Privacy Policy & Terms metadata without requiring authentication."""
    response.headers["Cache-Control"] = "public, max-age=300"
    return build_legal_current_payload(get_settings())


@router.get("/api/auth/me/export")
async def export_my_personal_data(
    request: Request,
    response: Response,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    """Export authenticated user's personal data snapshot (UU PDP Pasal 13, 5 req / 24h)."""
    rt = get_router_runtime()

    def _export() -> dict[str, Any]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        uid = str(actor["id"])
        cfg = get_settings()
        decision = security_guards.rate_limiter.check(
            bucket="pdp-export-user",
            identity=uid,
            max_requests=5,
            window_seconds=86400,
        )
        if not decision.allowed:
            raise HTTPException(
                status_code=429,
                detail="Batas ekspor data pribadi (5 kali per 24 jam) telah tercapai. Coba lagi nanti.",
                headers={"Retry-After": str(decision.retry_after)},
            )
        user_record = auth_service.auth_service.get_user(uid) or dict(actor)
        survey = auth_service.auth_service.get_user_survey(uid)
        consents = auth_service.auth_service.list_user_consents(uid)
        incidents = rt.list_incidents()
        audits = rt.list_audit_log()
        payload = build_user_data_export(
            user=user_record,
            survey=survey,
            consents=consents,
            incidents=incidents,
            audit_entries=audits,
            settings=cfg,
        )
        fp = security_guards.resolve_client_fingerprint(request, trusted_proxies=cfg.resolved_trusted_proxies)
        audit_service.record_security_event(
            actor=security.actor_audit_ref(actor),
            action="pdp_data_export",
            detail={
                "reported_count": len(payload["incidents_reported"]),
                "participated_count": len(payload["incidents_participated"]),
                "consent_count": len(payload["consents"]),
            },
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface="privacy_rights",
        )
        return payload

    result = await run_in_threadpool(_export)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post("/api/incidents/{ticket_id}/triage-appeal")
async def request_incident_triage_appeal(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    """Allow incident reporter or admin to appeal automated AI triage for manual review (UU PDP Pasal 10)."""
    rt = get_router_runtime()

    def _validate() -> tuple[dict[str, Any], TriageAppealRequest]:
        rt.ensure_store()
        actor = dict(security.require_authenticated_actor(authorization))
        payload = rt.validate(TriageAppealRequest, body)
        return actor, payload

    actor, payload = await run_sync(_validate)
    uid = str(actor["id"])
    uname = str(actor.get("username") or "")
    is_admin = str(actor.get("role") or "") == "admin"

    async with ticket_locks.lock_for(ticket_id):
        raw_ticket = await run_sync(rt.get_incident, ticket_id)
        if not isinstance(raw_ticket, MutableMapping) or is_purged_incident(raw_ticket):
            raise HTTPException(status_code=404, detail="Incident not found.")
        ticket: MutableMapping[str, Any] = raw_ticket
        owner_ref = str(ticket.get("reporter_ref") or "").strip()
        if not is_admin and owner_ref not in {uid, uname}:
            raise HTTPException(
                status_code=403,
                detail="Hanya pelapor pemilik insiden atau admin yang dapat mengajukan banding triase.",
            )
        if str(ticket.get("status") or "") in _TERMINAL_APPEAL_STATUSES:
            raise HTTPException(
                status_code=409,
                detail="Insiden yang sudah selesai atau dibatalkan tidak dapat diajukan banding triase.",
            )
        if str(ticket.get("triage_appeal_status") or "") == "requested":
            raise HTTPException(
                status_code=409,
                detail="Permintaan review manual triase sudah diajukan untuk insiden ini.",
            )

        snapshots = commit_guard.snapshot_tickets([ticket])
        stamp = now_iso()
        ticket["triage_appeal_status"] = "requested"
        ticket["triage_appeal_reason"] = payload.reason.strip()
        ticket["triage_appeal_requested_at"] = stamp
        ticket["needs_review"] = True
        ticket["updated_at"] = stamp
        bump(ticket)

        actor_ref = security.actor_audit_ref(actor)
        entry = audit_entry(
            ticket_id,
            actor_ref,
            "triage_appeal_requested",
            detail={"reason": ticket["triage_appeal_reason"], "requested_at": stamp},
            model_version=ticket.get("ai_model_version"),
        )
        if rt.commit_incident is not None:
            await commit_guard.commit_with_rollback(
                commit_fn=rt.commit_incident,
                record_fn=rt.record_audit,
                ticket=ticket,
                entry=entry,
                snapshots=snapshots,
            )
        else:
            await run_sync(rt.record_audit, entry)
        presented = await run_sync(lambda: coordinates.present(public_view(ticket), actor))

    await rt.broadcaster.send({"type": "incident.updated", "incident": presented})
    return {
        "status": "appeal_requested",
        "incident_id": ticket_id,
        "triage_appeal_status": "requested",
        "triage_appeal_reason": presented.get("triage_appeal_reason"),
        "triage_appeal_requested_at": presented.get("triage_appeal_requested_at"),
        "needs_review": True,
        "incident": presented,
    }
