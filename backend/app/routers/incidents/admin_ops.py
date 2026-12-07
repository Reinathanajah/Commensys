"""Verified Admin event status adjustment & event purge operations with real notification recording."""

from __future__ import annotations

from typing import Any

from fastapi import HTTPException
from fastapi.concurrency import run_in_threadpool

from ... import presence_service, security
from ...audit import with_ticket_forensics
from ...cache import invalidate_hot_caches, redis_client, release_active_broadcast, safe_redis_call
from ...presence.event_binding import clear_arrival_milestones
from ...routing.responder_telemetry import invalidate_responder_telemetry
from ...incident_workflow import (
    STATUS_ACCEPTED,
    STATUS_ACKNOWLEDGED,
    STATUS_BROADCAST,
    STATUS_CANCELLED,
    STATUS_RESOLVED,
    audit_entry,
    bump,
    now_iso,
    public_view,
    record_pipeline_stage,
)
from ...matching.chatbox import (
    dispatch_admin_event_widget_notifications,
    dispatch_terminal_widget_notifications,
    record_admin_notification_event,
)
from ...presence import coordinates
from ...realtime.offer_sync import revoke_volunteers_on_terminal_event
from ...schemas import PurgeEventRequest, StatusAdjustRequest
from ...workflow import commit_guard, lifecycle_events, ticket_locks


def _release_event_redis_locks(ticket_id: str, ticket: dict[str, Any]) -> None:
    rep_ref = str(ticket.get("reporter_ref") or "").strip()
    if rep_ref:
        release_active_broadcast(rep_ref, expected_ticket_id=ticket_id)
    safe_redis_call(
        lambda: redis_client.delete(f"incident:offered:{ticket_id}", f"incident:accepted:{ticket_id}"),
        lambda: 0,
    )
    for vid in [str(v) for v in (ticket.get("accepted_volunteer_ids") or ()) if v] + (
        [str(ticket["accepted_by"])] if ticket.get("accepted_by") else []
    ):
        presence_service.presence_service.unbind_event(vid, ticket_id)
    invalidate_responder_telemetry(ticket_id)
    clear_arrival_milestones(ticket_id)


async def execute_admin_status_adjustment(
    rt: Any,
    ticket_id: str,
    body: dict[str, Any] | None,
    authorization: str | None,
) -> dict[str, Any]:
    def _prep() -> tuple[dict[str, Any] | None, StatusAdjustRequest, dict[str, Any]]:
        rt.ensure_store()
        return (
            rt.admin_actor(authorization),
            rt.validate(StatusAdjustRequest, body),
            rt.store_map if rt.store_map is not None else {},
        )

    actor, payload, store = await run_in_threadpool(_prep)

    async with ticket_locks.lock_for(ticket_id):
        ticket = store.get(ticket_id)
        if ticket is None or ticket.get("purged_by_admin"):
            raise HTTPException(status_code=404, detail="Incident not found.")
        snapshots = commit_guard.snapshot_tickets([ticket])
        prev_status = str(ticket.get("status") or STATUS_ACKNOWLEDGED)
        stamp = now_iso()
        actor_ref = security.actor_audit_ref(actor) if actor is not None else "coordinator:unverified"
        target = payload.status
        is_term = target in {STATUS_RESOLVED, STATUS_CANCELLED}
        rev_acc, all_rev = (
            revoke_volunteers_on_terminal_event(ticket, stamp, outcome=target, note=payload.reason)
            if is_term
            else ([], [])
        )
        ticket["status"] = STATUS_ACCEPTED if target == "accepted" else target
        ticket["updated_at"] = stamp
        if is_term:
            ticket["resolved_at" if target == STATUS_RESOLVED else "cancelled_at"] = stamp
        else:
            ticket["resolved_at"] = None
            ticket.pop("cancelled_at", None)
        record_pipeline_stage(
            ticket, "resolve" if target == STATUS_RESOLVED else target, actor_ref=actor_ref, recorded_at=stamp
        )
        bump(ticket)
        admin_evt = record_admin_notification_event(
            ticket,
            kind="admin_status_adjusted",
            new_value=target,
            previous_value=prev_status,
            previous_status=prev_status,
            reason=payload.reason,
            actor_ref=actor_ref,
            acted_at=stamp,
        )
        entry = audit_entry(
            ticket_id,
            actor_ref,
            "status_adjust",
            detail=with_ticket_forensics(
                ticket, {"previous_status": prev_status, "status": target, "reason": admin_evt["reason"]}
            ),
            model_version=None,
        )
        await commit_guard.commit_with_rollback(
            commit_fn=rt.commit_incident, record_fn=rt.record_audit, ticket=ticket, entry=entry, snapshots=snapshots
        )
        if is_term:
            await run_in_threadpool(_release_event_redis_locks, ticket_id, ticket)
        response_view = await run_in_threadpool(lambda: coordinates.present(public_view(ticket), actor))
        ws_frame = lifecycle_events.build_lifecycle_frame(
            "incident.status_adjusted",
            ticket,
            stage=target,
            extra={"previous_status": prev_status, "reason": admin_evt["reason"], "admin_notification": admin_evt},
        )
    if is_term:
        await dispatch_terminal_widget_notifications(
            broadcaster=rt.broadcaster,
            ticket=ticket,
            ws_frame=ws_frame,
            outcome=target,
            acted_at=stamp,
            revoked_acceptors=rev_acc,
            all_revoked=all_rev,
        )
    else:
        await dispatch_admin_event_widget_notifications(
            broadcaster=rt.broadcaster,
            ticket=ticket,
            ws_frame=ws_frame,
            admin_event=admin_evt,
        )
    return response_view


async def execute_admin_purge_event(
    rt: Any, ticket_id: str, body: dict[str, Any] | None, authorization: str | None
) -> dict[str, Any]:
    def _prep() -> tuple[dict[str, Any] | None, PurgeEventRequest, dict[str, Any]]:
        rt.ensure_store()
        return (
            rt.admin_actor(authorization),
            (rt.validate(PurgeEventRequest, body) if body else PurgeEventRequest()),
            rt.store_map if rt.store_map is not None else {},
        )

    actor, payload, store = await run_in_threadpool(_prep)

    async with ticket_locks.lock_for(ticket_id):
        ticket = store.get(ticket_id)
        if ticket is None or ticket.get("purged_by_admin"):
            raise HTTPException(status_code=404, detail="Incident not found.")
        snapshots = commit_guard.snapshot_tickets([ticket])
        prev_status, stamp = str(ticket.get("status") or STATUS_BROADCAST), now_iso()
        actor_ref = security.actor_audit_ref(actor) if actor is not None else "coordinator:unverified"
        reason = payload.reason or "Event dibatalkan dan dipurge oleh operator Admin."
        rev_acc, all_rev = revoke_volunteers_on_terminal_event(ticket, stamp, outcome=STATUS_CANCELLED, note=reason)
        ticket.update(
            {
                "purged_by_admin": True,
                "purged_at": stamp,
                "purged_previous_status": prev_status,
                "purged_reason": reason,
                "purged_actor": actor_ref,
                "status": STATUS_CANCELLED,
                "cancelled_at": stamp,
                "updated_at": stamp,
            }
        )
        record_pipeline_stage(ticket, "cancelled", actor_ref=actor_ref, recorded_at=stamp)
        bump(ticket)
        admin_evt = record_admin_notification_event(
            ticket,
            kind="admin_event_purged",
            new_value=STATUS_CANCELLED,
            previous_value=prev_status,
            previous_status=prev_status,
            reason=reason,
            actor_ref=actor_ref,
            acted_at=stamp,
        )
        entry = audit_entry(
            ticket_id,
            actor_ref,
            "admin_purge",
            detail=with_ticket_forensics(ticket, {"previous_status": prev_status, "reason": reason}),
            model_version=None,
        )
        await commit_guard.commit_with_rollback(
            commit_fn=rt.commit_incident, record_fn=rt.record_audit, ticket=ticket, entry=entry, snapshots=snapshots
        )

        def _cleanup_cache() -> None:
            invalidate_hot_caches(f"cache:incident:{ticket_id}")
            _release_event_redis_locks(ticket_id, ticket)

        await run_in_threadpool(_cleanup_cache)
        ws_frame = lifecycle_events.build_lifecycle_frame(
            "incident.purged",
            ticket,
            stage="cancelled",
            extra={
                "purged_by_admin": True,
                "previous_status": prev_status,
                "reason": reason,
                "admin_notification": admin_evt,
            },
        )
    await dispatch_terminal_widget_notifications(
        broadcaster=rt.broadcaster,
        ticket=ticket,
        ws_frame=ws_frame,
        outcome=STATUS_CANCELLED,
        acted_at=stamp,
        revoked_acceptors=rev_acc,
        all_revoked=all_rev,
    )
    return {"ok": True, "purged": True, "incident_id": ticket_id, "previous_status": prev_status, "reason": reason}
