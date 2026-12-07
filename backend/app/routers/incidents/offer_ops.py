"""Admin offer-assignment locking, delivery publishing, and transactional commit helper."""

from __future__ import annotations

from typing import Any

from fastapi import HTTPException
from fastapi.concurrency import run_in_threadpool

from ... import auth_service, presence_service, security
from ...audit import resolve_user_forensics, with_ticket_forensics
from ...config import get_settings
from ...matching import rank_candidates_for_ticket
from ...incident_workflow import (
    STATUS_CANCELLED,
    STATUS_RESOLVED,
    audit_entry,
    bump,
    new_ticket_id,
    now_iso,
    public_view,
    record_pipeline_stage,
)
from ...presence import coordinates
from ...realtime import offer_sync as notification_service, volunteer_queue
from ...schemas import OfferRequest
from ...workflow import commit_guard, lifecycle_events, ticket_locks


async def execute_offer_assignment(
    rt: Any,
    ticket_id: str,
    body: dict[str, Any] | None,
    authorization: str | None,
) -> dict[str, Any]:
    def _prep() -> tuple[dict[str, Any] | None, OfferRequest, dict[str, Any]]:
        rt.ensure_store()
        return (
            rt.admin_actor(authorization),
            rt.validate(OfferRequest, body),
            rt.store_map if rt.store_map is not None else {},
        )

    actor, payload, store = await run_in_threadpool(_prep)
    async with ticket_locks.lock_for(ticket_id):
        ticket = store.get(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        if actor is not None:
            security.require_incident_access(actor, ticket, action="offer")
        if ticket.get("status") in {STATUS_RESOLVED, STATUS_CANCELLED}:
            raise HTTPException(status_code=409, detail="Cannot offer a resolved or cancelled incident.")
        if get_settings().hitl_block_offer_while_pending and ticket.get("triage_status") == "pending":
            raise HTTPException(
                status_code=409,
                detail="Waiting for Laya triage analysis or manual admin correction (HITL active).",
            )
        snapshots = commit_guard.snapshot_tickets([ticket])
        raw_refs = [ref for ref in [payload.volunteer_ref, *(payload.volunteer_refs or [])] if ref]

        def _resolve_refs() -> list[str]:
            out = []
            for rr in raw_refs:
                mu = auth_service.auth_service.find_user(str(rr).strip())
                out.append(str(mu["id"]) if mu is not None else str(rr).strip())
            if not out and payload.auto_match:
                rp = getattr(presence_service.presence_service, "_by_user", None)
                out = [
                    i["user_id"]
                    for i in rank_candidates_for_ticket(
                        ticket, auth_service.auth_service.list_survey_responders(), presence_by_user=rp, limit=3
                    )
                ]
            return list(dict.fromkeys(r for r in out if r))

        target_refs = await run_in_threadpool(_resolve_refs)
        reporter_ref = str(ticket.get("reporter_ref") or "").strip()
        if reporter_ref and reporter_ref in target_refs:
            raise HTTPException(status_code=409, detail="Reporter cannot be offered their own reported incident.")
        offered_at = now_iso()
        actor_ref_str = actor["id"] if actor is not None else "coordinator:unverified"
        created_offers: list[dict[str, Any]] = []
        offer_ids_by_ref: dict[str, str] = {}
        offered_list = list(volunteer_queue.offered_volunteer_ids(ticket))
        targets_or_open: list[str | None] = list(target_refs) if target_refs else [None]
        for ref in targets_or_open:
            offer_id = new_ticket_id()
            offer: dict[str, Any] = {
                "id": offer_id,
                "incident_id": ticket_id,
                "volunteer_ref": ref,
                "offered_by": actor_ref_str,
                "status": "offered",
                "offered_at": offered_at,
                "responded_at": None,
                "response_note": payload.note,
            }
            ticket.setdefault("offers", []).append(offer)
            created_offers.append(offer)
            if ref:
                offer_ids_by_ref[ref] = offer_id
                ticket["offered_to"] = ref
                if ref not in offered_list:
                    offered_list.append(ref)
                if isinstance(ticket.get("rejected_by"), list) and ref in ticket["rejected_by"]:
                    ticket["rejected_by"] = [r for r in ticket["rejected_by"] if r != ref]
        ticket["offered_to_list"] = offered_list
        offer = created_offers[-1]
        record_pipeline_stage(ticket, "offered", actor_ref=actor_ref_str)
        bump(ticket)
        vol_name, _ = await run_in_threadpool(
            lambda: resolve_user_forensics(ticket.get("offered_to"), auth_svc=auth_service.auth_service)
        )
        offer_detail = with_ticket_forensics(
            ticket,
            {
                "offer_id": offer["id"],
                "volunteer_ref": ticket.get("offered_to"),
                "volunteer_refs": target_refs,
                **({"volunteer_name": vol_name} if vol_name else {}),
            },
        )
        entry = audit_entry(
            ticket_id,
            security.actor_audit_ref(actor) if actor is not None else "coordinator:unverified",
            "assignment_offer",
            detail=offer_detail,
            model_version=None,
        )
        recipients = await notification_service.select_recipients(ticket, target_refs=target_refs)
        delivery = await notification_service.publish_assignment(ticket, recipients, offer_ids_by_ref=offer_ids_by_ref)
        await commit_guard.commit_with_rollback(
            commit_fn=rt.commit_incident,
            record_fn=rt.record_audit,
            ticket=ticket,
            entry=entry,
            snapshots=snapshots,
            commit_kwargs={"deliveries": delivery["deliveries"]},
        )
        response_view = await run_in_threadpool(lambda: coordinates.present(public_view(ticket), actor))

    await rt.broadcaster.send(
        lifecycle_events.build_lifecycle_frame(
            "incident.offered",
            ticket,
            stage="offered",
            extra={"offered_to": ticket.get("offered_to"), "offered_to_list": ticket.get("offered_to_list") or []},
        )
    )
    return {
        **response_view,
        "offer": offer,
        "offers_created": created_offers,
        "notification_channel": delivery["channel"],
        "notification_status": delivery["status"],
        "notification_delivered": delivery["status"] == notification_service.DELIVERY_DELIVERED,
    }
