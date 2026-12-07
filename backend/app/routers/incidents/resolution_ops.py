"""Shared terminal status transition, cancel purge, and admin triage correction helpers."""

from __future__ import annotations

from typing import Any

from fastapi import BackgroundTasks, HTTPException
from fastapi.concurrency import run_in_threadpool

from ... import media_service, security
from ...audit import with_ticket_forensics
from ...cache import invalidate_hot_caches, is_purged_incident, redis_client, safe_redis_call
from ...incident_workflow import (
    STATUS_CANCELLED,
    STATUS_RESOLVED,
    apply_correction,
    audit_entry,
    bump,
    can_transition_to_cancelled,
    can_transition_to_resolved,
    now_iso,
    public_view,
    record_pipeline_stage,
)
from ...matching import reevaluate_ticket_selection
from ...matching.chatbox import (
    dispatch_admin_event_widget_notifications,
    dispatch_terminal_widget_notifications,
    record_admin_notification_event,
)
from ...presence import coordinates
from ...realtime.offer_sync import revoke_volunteers_on_terminal_event
from ...schemas import CorrectionRequest, ResolveRequest
from ...workflow import commit_guard, idempotency_guard, lifecycle_events, ticket_locks
from .admin_ops import _release_event_redis_locks


def _apply_cancel_purge_fields(ticket: dict[str, Any], stamp: str) -> None:
    ticket.update(
        {
            "status": STATUS_CANCELLED,
            "cancelled_at": stamp,
            "updated_at": stamp,
            "purged_by_reporter": True,
            "purged_at": stamp,
            "photo_url": None,
            "photo_mime_type": None,
            "photo_meta": None,
            "video_url": None,
            "video_mime_type": None,
            "media_items": [],
            "media_total_bytes": 0,
            "voice_url": None,
            "voice_mime_type": None,
            "voice_duration": None,
            "voice_transcript": None,
            "media_context_summary": None,
            "laya_advice": None,
            "offers": [],
            "offered_to": None,
            "offered_to_list": [],
            "accepted_volunteer_ids": [],
        }
    )


async def _evict_cancelled_ticket(
    rt: Any,
    ticket_id: str,
    ticket: dict[str, Any],
    store: dict[str, dict[str, Any]],
    media_urls: list[str],
    idemp_key: str | None,
    background_tasks: BackgroundTasks | None,
) -> None:
    def _evict_sync() -> None:
        store.pop(ticket_id, None)
        if idemp_key:
            if rt.sos_idempotency is not None:
                rt.sos_idempotency.pop(idemp_key, None)
            safe_redis_call(lambda: redis_client.delete(f"sos:idemp:{idemp_key}"), lambda: 0)
        invalidate_hot_caches(f"cache:incident:{ticket_id}")
        _release_event_redis_locks(ticket_id, ticket)

    await run_in_threadpool(_evict_sync)
    if media_urls:
        if background_tasks is not None:
            background_tasks.add_task(
                idempotency_guard.cleanup_media_urls, *media_urls, deleter=media_service.delete_media_by_url
            )
        else:
            await run_in_threadpool(
                idempotency_guard.cleanup_media_urls, *media_urls, deleter=media_service.delete_media_by_url
            )


async def execute_terminal_transition(
    rt: Any,
    ticket_id: str,
    body: dict[str, Any] | None,
    authorization: str | None,
    *,
    target_status: str,
    background_tasks: BackgroundTasks | None = None,
) -> dict[str, Any]:
    def _prep() -> tuple[Any, ResolveRequest, dict[str, Any]]:
        rt.ensure_store()
        return (
            security.require_authenticated_actor(authorization),
            rt.validate(ResolveRequest, body),
            rt.store_map if rt.store_map is not None else {},
        )

    actor, payload, store = await run_in_threadpool(_prep)
    is_resolve = target_status == STATUS_RESOLVED
    action = "resolve" if is_resolve else "cancel"

    async with ticket_locks.lock_for(ticket_id):
        ticket = store.get(ticket_id)
        if ticket is None or is_purged_incident(ticket):
            raise HTTPException(status_code=404, detail="Incident not found.")
        security.require_incident_access(actor, ticket, action=action)
        is_owner = bool(
            actor.get("verified")
            and ticket.get("reporter_ref")
            and str(ticket.get("reporter_ref")) == str(actor.get("id") or "")
        )
        allowed, reason = (
            can_transition_to_resolved(ticket, is_owner=is_owner) if is_resolve else can_transition_to_cancelled(ticket)
        )
        if not allowed:
            raise HTTPException(status_code=409, detail=reason)
        snapshots = commit_guard.snapshot_tickets([ticket])
        prev_urls = [
            str(u)
            for u in (
                ticket.get("photo_url"),
                ticket.get("video_url"),
                ticket.get("voice_url"),
                *[m.get("url") for m in (ticket.get("media_items") or ()) if isinstance(m, dict)],
            )
            if u
        ]
        idemp_key = str(ticket.get("_idempotency_key") or "").strip() or None
        stamp = now_iso()
        outcome = STATUS_RESOLVED if is_resolve else STATUS_CANCELLED
        revoked_acceptors, all_revoked = revoke_volunteers_on_terminal_event(
            ticket, stamp, outcome=outcome, note=payload.note
        )
        if is_resolve:
            ticket["status"] = STATUS_RESOLVED
            ticket["resolved_at"] = stamp
            ticket["updated_at"] = stamp
        else:
            _apply_cancel_purge_fields(ticket, stamp)
        actor_ref = security.actor_audit_ref(actor)
        record_pipeline_stage(ticket, action if is_resolve else "cancelled", actor_ref=actor_ref, recorded_at=stamp)
        bump(ticket)
        entry = audit_entry(
            ticket_id,
            actor_ref,
            action,
            detail=with_ticket_forensics(ticket, {"note": payload.note} if payload.note else {}),
            model_version=None,
        )
        await commit_guard.commit_with_rollback(
            commit_fn=rt.commit_incident, record_fn=rt.record_audit, ticket=ticket, entry=entry, snapshots=snapshots
        )
        response_view = await run_in_threadpool(lambda: coordinates.present(public_view(ticket), actor))
        if not is_resolve:
            ws_frame = lifecycle_events.build_lifecycle_frame(
                "incident.cancelled", ticket, stage="cancelled", extra={"purged": True, "purged_by_reporter": True}
            )
            await _evict_cancelled_ticket(rt, ticket_id, ticket, store, prev_urls, idemp_key, background_tasks)
            response_view = {**response_view, "purged": True, "purged_by_reporter": True}
        else:

            def _cleanup_resolve_cache() -> None:
                invalidate_hot_caches(f"cache:incident:{ticket_id}")
                _release_event_redis_locks(ticket_id, ticket)

            await run_in_threadpool(_cleanup_resolve_cache)
            ws_frame = lifecycle_events.build_lifecycle_frame("incident.resolved", ticket, stage="resolved")

    await dispatch_terminal_widget_notifications(
        broadcaster=rt.broadcaster,
        ticket=ticket,
        ws_frame=ws_frame,
        outcome=outcome,
        acted_at=stamp,
        revoked_acceptors=revoked_acceptors,
        all_revoked=all_revoked,
        notify_owner_in_queue=True,
    )
    return response_view


async def execute_correction(
    rt: Any, ticket_id: str, body: dict[str, Any] | None, authorization: str | None
) -> dict[str, Any]:
    def _prep() -> tuple[dict[str, Any] | None, CorrectionRequest, dict[str, Any]]:
        rt.ensure_store()
        return (
            rt.admin_actor(authorization),
            rt.validate(CorrectionRequest, body),
            rt.store_map if rt.store_map is not None else {},
        )

    actor, payload, store = await run_in_threadpool(_prep)
    async with ticket_locks.lock_for(ticket_id):
        ticket = store.get(ticket_id)
        if ticket is None or is_purged_incident(ticket):
            raise HTTPException(status_code=404, detail="Incident not found.")
        snapshots = commit_guard.snapshot_tickets([ticket])
        prev_urgency, prev_status = str(ticket.get("urgency") or "P3"), str(ticket.get("status") or "acknowledged")
        changes = payload.model_dump(exclude_none=True)
        reason = changes.pop("reason", None)
        applied = apply_correction(ticket, changes)
        stamp = now_iso()
        ticket["updated_at"] = stamp
        detail = with_ticket_forensics(
            ticket, applied, extra={"previous_urgency": prev_urgency, **({"reason": reason} if reason else {})}
        )
        actor_ref = security.actor_audit_ref(actor) if actor is not None else "coordinator:unverified"
        admin_evt = (
            record_admin_notification_event(
                ticket,
                kind="admin_triage_updated",
                new_value=str(ticket.get("urgency") or prev_urgency),
                previous_value=prev_urgency,
                previous_status=prev_status,
                reason=reason,
                actor_ref=actor_ref,
                acted_at=stamp,
            )
            if ("urgency" in changes or reason)
            else None
        )
        entry = audit_entry(ticket_id, actor_ref, "correct", detail=detail, model_version=None)
        await commit_guard.commit_with_rollback(
            commit_fn=rt.commit_incident, record_fn=rt.record_audit, ticket=ticket, entry=entry, snapshots=snapshots
        )
        response_view = await run_in_threadpool(lambda: coordinates.present(public_view(ticket), actor))
        ws_frame = lifecycle_events.build_lifecycle_frame(
            "incident.corrected",
            ticket,
            extra={
                "needs_review": ticket.get("needs_review"),
                "urgency": ticket.get("urgency"),
                "urgency_source": ticket.get("urgency_source"),
                "category": ticket.get("category"),
                "ai_category": ticket.get("ai_category"),
                "ai_suggested_urgency": ticket.get("ai_suggested_urgency"),
                "triage_status": ticket.get("triage_status"),
                **({"admin_notification": admin_evt} if admin_evt else {}),
            },
        )
    await dispatch_admin_event_widget_notifications(
        broadcaster=rt.broadcaster,
        ticket=ticket,
        ws_frame=ws_frame,
        admin_event=admin_evt,
    )
    await reevaluate_ticket_selection(rt, ticket_id, force_after_review=True)
    return response_view
