"""Volunteer accept, claim, reject, and abandon transition helpers."""

from __future__ import annotations

import logging
from typing import Any

from fastapi import HTTPException
from fastapi.concurrency import run_in_threadpool

from ... import presence_service, security
from ...cache.transport import RedisTransportError
from ...persistence.storage import StateStorageError
from ...audit import with_ticket_forensics
from ...calls import serialize_event_participants
from ...presence.event_binding import clear_arrival_milestones
from ...routing.responder_telemetry import invalidate_responder_telemetry
from ...incident_workflow import (
    STATUS_ACCEPTED,
    STATUS_CANCELLED,
    STATUS_RESOLVED,
    audit_entry,
    bump,
    can_transition_to_accepted,
    now_iso,
    public_view,
    record_pipeline_stage,
)
from ...matching import SYSTEM_SURVEY_MATCHER_ACTOR, reevaluate_ticket_selection
from ...matching.chatbox import dispatch_volunteer_realtime_notification, record_volunteer_action_event
from ...presence import coordinates
from ...realtime import volunteer_queue
from ...schemas import ResponderDecisionRequest
from ...workflow import commit_guard, lifecycle_events, ticket_locks

_LOGGER = logging.getLogger("commencys.incidents.decision")


async def _commit_decision_in_lock(
    rt: Any,
    *,
    ticket: dict[str, Any],
    ticket_id: str,
    actor: dict[str, Any],
    actor_ref: str,
    verified: bool,
    action: str,
    frame_type: str,
    stage: Any,
    note: str | None,
    snapshots: list[Any],
    extra: dict[str, Any] | None,
) -> tuple[dict[str, Any], str, dict[str, Any]]:
    bump(ticket)
    dec_detail = with_ticket_forensics(
        ticket,
        {"note": note} if note else {},
        extra={"volunteer_name": actor.get("display_name") or actor.get("username")},
    )
    entry = audit_entry(
        ticket_id, actor_ref if verified else f"{actor_ref}:unverified", action, detail=dec_detail, model_version=None
    )
    await commit_guard.commit_with_rollback(
        commit_fn=rt.commit_incident, record_fn=rt.record_audit, ticket=ticket, entry=entry, snapshots=snapshots
    )
    frame = lifecycle_events.build_lifecycle_frame(frame_type, ticket, stage=stage, extra=extra)

    def _build_res() -> tuple[dict[str, Any], str, dict[str, Any]]:
        if frame_type in {"incident.assignment_accepted", "incident.assignment_abandoned"}:
            snap = serialize_event_participants(rt, ticket, viewer=actor)
            frame["accepted_volunteer_ids"], frame["accepted_volunteer_profiles"] = (
                snap["accepted_volunteer_ids"],
                snap["volunteers"],
            )
        return coordinates.present(public_view(ticket), actor), str(ticket.get("reporter_ref") or ""), frame

    return await run_in_threadpool(_build_res)


def _prep_decision(rt: Any, body: dict[str, Any] | None, authorization: str | None) -> tuple[Any, Any, dict[str, Any]]:
    rt.ensure_store()
    return (
        security.require_authenticated_actor(authorization),
        rt.validate(ResponderDecisionRequest, body),
        rt.store_map if rt.store_map is not None else {},
    )


async def _emit_decision_realtime(
    rt: Any,
    *,
    ticket_id: str,
    rep_uid: str,
    ws_frame: dict[str, Any],
    extra: dict[str, Any] | None,
) -> None:
    if extra is not None:
        await dispatch_volunteer_realtime_notification(
            broadcaster=rt.broadcaster,
            recipient_uid=rep_uid,
            ws_frame=ws_frame,
            volunteer_event=extra["volunteer_notification"],
            tid=ticket_id,
        )
        return
    try:
        await rt.broadcaster.send(ws_frame)
    except (RedisTransportError, StateStorageError, RuntimeError, OSError, TimeoutError, ValueError) as exc:
        _LOGGER.warning("Incident decision WS fanout warning (%s): %s", ticket_id, type(exc).__name__)


def _should_cascade(ticket: dict[str, Any], *, include_accepted: bool = False) -> bool:
    statuses = {"broadcast", "accepted"} if include_accepted else {"broadcast"}
    return ticket.get("status") in statuses or any(
        str(o.get("offered_by") or "") == SYSTEM_SURVEY_MATCHER_ACTOR for o in (ticket.get("offers") or ())
    )


def _find_other_active_accepted_id(store: dict[str, Any], actor_ref: str, exclude_id: str) -> str | None:
    return next(
        (
            str(oid)
            for oid, row in store.items()
            if oid != exclude_id
            and isinstance(row, dict)
            and row.get("status") == STATUS_ACCEPTED
            and not row.get("purged_by_admin")
            and not row.get("deduplicated_into")
            and actor_ref in volunteer_queue.accepted_volunteer_ids(row)
        ),
        None,
    )


def _bind_decision_presence(*, actor_ref: str, ticket_id: str, bind: bool) -> None:
    if bind:
        presence_service.presence_service.bind_event_device(actor_ref, ticket_id)
    else:
        presence_service.presence_service.unbind_event(actor_ref, ticket_id)
        clear_arrival_milestones(ticket_id)
    invalidate_responder_telemetry(ticket_id)


async def execute_responder_decision(
    rt: Any, ticket_id: str, body: dict[str, Any] | None, authorization: str | None, *, accepted: bool
) -> dict[str, Any]:
    actor, payload, store = await run_in_threadpool(_prep_decision, rt, body, authorization)
    async with ticket_locks.lock_for(ticket_id):
        ticket = store.get(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        security.require_incident_access(actor, ticket, action="accept" if accepted else "reject")
        actor_ref, verified = str(actor["id"]), bool(actor.get("verified"))
        snapshots, should_cascade, stamp = commit_guard.snapshot_tickets([ticket]), _should_cascade(ticket), now_iso()
        if accepted:
            active_other = _find_other_active_accepted_id(store, actor_ref, ticket_id)
            if active_other:
                raise HTTPException(
                    status_code=409,
                    detail=f"Selesaikan event aktif ({active_other}) terlebih dahulu sebelum mengambil event lain.",
                )
            allowed, reason = can_transition_to_accepted(ticket, actor_ref=actor_ref)
            if not allowed:
                raise HTTPException(status_code=409, detail=reason)
            ticket["status"], ticket["accepted_by"], ticket["accepted_by_verified"] = (
                STATUS_ACCEPTED,
                ticket.get("accepted_by") or actor_ref,
                verified,
            )
            volunteer_queue.sync_offer_on_accept(ticket, actor_ref, stamp, payload.note)
            record_pipeline_stage(ticket, "accepted", actor_ref=actor_ref)
            vol_extra = record_volunteer_action_event(
                ticket,
                action="accepted",
                volunteer_ref=actor_ref,
                volunteer_name=str(actor.get("display_name") or "Relawan Commensys"),
                note=payload.note,
                acted_at=stamp,
            )
            await run_in_threadpool(_bind_decision_presence, actor_ref=actor_ref, ticket_id=ticket_id, bind=True)
            action = "assignment_accept"
        else:
            if ticket.get("status") in {
                STATUS_RESOLVED,
                STATUS_CANCELLED,
            } or actor_ref in volunteer_queue.accepted_volunteer_ids(ticket):
                raise HTTPException(status_code=409, detail="Assignment has already been accepted by you or resolved.")
            volunteer_queue.sync_offer_on_reject(ticket, actor_ref, stamp, payload.note)
            vol_extra, action = None, "assignment_reject"
        response_view, rep_uid, ws_frame = await _commit_decision_in_lock(
            rt,
            ticket=ticket,
            ticket_id=ticket_id,
            actor=actor,
            actor_ref=actor_ref,
            verified=verified,
            action=action,
            frame_type="incident.assignment_accepted" if accepted else "incident.assignment_rejected",
            stage="accepted" if accepted else ticket.get("status"),
            note=payload.note,
            snapshots=snapshots,
            extra=vol_extra,
        )
    await _emit_decision_realtime(rt, ticket_id=ticket_id, rep_uid=rep_uid, ws_frame=ws_frame, extra=vol_extra)
    if not accepted and should_cascade:
        await reevaluate_ticket_selection(rt, ticket_id)
    return response_view


async def execute_abandon_assignment(
    rt: Any, ticket_id: str, body: dict[str, Any] | None, authorization: str | None
) -> dict[str, Any]:
    actor, payload, store = await run_in_threadpool(_prep_decision, rt, body, authorization)
    actor_ref, verified = str(actor["id"]), bool(actor.get("verified"))
    async with ticket_locks.lock_for(ticket_id):
        ticket = store.get(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        security.require_incident_access(actor, ticket, action="abandon")
        if ticket.get("status") in {STATUS_RESOLVED, STATUS_CANCELLED}:
            raise HTTPException(status_code=409, detail="Incident is already resolved or cancelled.")
        if actor_ref not in volunteer_queue.accepted_volunteer_ids(ticket):
            raise HTTPException(status_code=409, detail="You have not accepted this assignment.")
        snapshots, should_cascade, stamp = (
            commit_guard.snapshot_tickets([ticket]),
            _should_cascade(ticket, include_accepted=True),
            now_iso(),
        )
        volunteer_queue.sync_offer_on_abandon(ticket, actor_ref, stamp, payload.note)
        await run_in_threadpool(_bind_decision_presence, actor_ref=actor_ref, ticket_id=ticket_id, bind=False)
        extra_ab = record_volunteer_action_event(
            ticket,
            action="abandoned",
            volunteer_ref=actor_ref,
            volunteer_name=str(actor.get("display_name") or "Relawan Commensys"),
            note=payload.note,
            acted_at=stamp,
        )
        response_view, rep_uid, ws_frame = await _commit_decision_in_lock(
            rt,
            ticket=ticket,
            ticket_id=ticket_id,
            actor=actor,
            actor_ref=actor_ref,
            verified=verified,
            action="assignment_abandon",
            frame_type="incident.assignment_abandoned",
            stage=ticket.get("status"),
            note=payload.note,
            snapshots=snapshots,
            extra=extra_ab,
        )
    await _emit_decision_realtime(rt, ticket_id=ticket_id, rep_uid=rep_uid, ws_frame=ws_frame, extra=extra_ab)
    if should_cascade:
        await reevaluate_ticket_selection(rt, ticket_id)
    return response_view
