"""Admin triage retry endpoints (single ticket & Laya SystemOne batch)."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException

from backend.app import security
from backend.app.config import get_settings
from backend.app.matching import reevaluate_ticket_selection
from backend.app.media.media_enrichment import enrich_ticket_media_context
from backend.app.presence import coordinates
from backend.app.triage.enrich_runner import emit_ai_frame, enrich_ticket
from backend.app.triage.laya_client import try_laya_batch_classify
from ...incident_workflow import apply_classification, audit_entry, public_view, record_pipeline_stage
from ...workflow import commit_guard, ticket_locks
from ..runtime import get_router_runtime, run_sync

router = APIRouter(tags=["triage"])


@router.post("/api/incidents/{ticket_id}/triage/retry")
async def retry_incident_triage(
    ticket_id: str,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _prep() -> tuple[Any, Any]:
        rt.ensure_store()
        actor = rt.admin_actor(authorization)
        ticket = rt.get_incident(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        return actor, ticket

    actor, ticket = await run_sync(_prep)
    if rt.commit_incident is not None:
        await enrich_ticket(
            ticket_id,
            store=rt.store_map or {},
            commit_fn=rt.commit_incident,
            record_fn=rt.record_audit,
            broadcaster=rt.broadcaster,
        )
    return await run_sync(lambda: coordinates.present(public_view(rt.get_incident(ticket_id) or ticket), actor))


@router.post("/api/triage/retry-batch")
async def retry_batch_triage(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    req_ids = {str(i) for i in ((body or {}).get("incident_ids") or [])}

    def _prep() -> tuple[Any, list[dict[str, Any]]]:
        rt.ensure_store()
        actor = rt.admin_actor(authorization)
        items = [
            t
            for t in rt.list_incidents()
            if (t["id"] in req_ids if req_ids else t.get("triage_status") in {"pending", "fallback"})
        ]
        return actor, items

    actor, candidates = await run_sync(_prep)
    if not candidates:
        return {"status": "empty", "updated_ids": []}
    cfg = get_settings()
    snapshots_in: list[dict[str, Any]] = []
    for ticket in candidates:
        media_ctx = await enrich_ticket_media_context(ticket, stt_url=cfg.stt_base_url, stt_timeout_s=cfg.stt_timeout_s)
        snapshots_in.append({**ticket, **{k: v for k, v in media_ctx.items() if v is not None}})
    results = await try_laya_batch_classify(snapshots_in, settings=cfg)
    updated: list[str] = []
    actor_ref = security.actor_audit_ref(actor) if actor is not None else "system:triage"
    for ticket, snap, (classified, reason) in zip(candidates, snapshots_in, results):
        if classified is None:
            continue
        for k in ("voice_transcript", "media_context_summary"):
            if snap.get(k) is not None and k not in classified:
                classified[k] = snap[k]
        tid = str(ticket["id"])
        async with ticket_locks.lock_for(tid):
            snapshots = commit_guard.snapshot_tickets([ticket])
            applied = apply_classification(ticket, classified)
            record_pipeline_stage(ticket, "triaged", actor_ref=actor_ref)
            entry = audit_entry(
                tid,
                actor_ref,
                "ai_classify",
                detail={
                    "applied": True,
                    "batch": True,
                    "provider": ticket.get("ai_provider"),
                    "fallback_reason": reason if reason != "laya_private" else None,
                    **applied,
                },
                model_version=classified.get("ai_model_version"),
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
            updated.append(tid)
        await emit_ai_frame(rt.broadcaster, ticket)
        await reevaluate_ticket_selection(rt, tid)
    return {"status": "completed", "updated_ids": updated}
