"""Shared broadcast promotion & cluster split helpers for incident lifecycle."""

from __future__ import annotations

from typing import Any
from collections.abc import Awaitable, Callable, Mapping

from fastapi import HTTPException
from fastapi.concurrency import run_in_threadpool
from fastapi.params import Param
from pydantic.fields import FieldInfo

from ... import security
from ...audit import with_ticket_forensics
from ...incident_workflow import (
    STATUS_ACKNOWLEDGED,
    STATUS_BROADCAST,
    audit_entry,
    bump,
    public_view,
    record_pipeline_stage,
)
from ...presence import coordinates
from ...schemas import SplitRequest
from ...workflow import commit_guard, lifecycle_events, ticket_locks


async def mark_broadcast(
    ticket: dict[str, Any],
    *,
    commit_fn: Callable[..., Awaitable[None]],
    record_audit: Callable[[dict[str, Any]], dict[str, Any]],
) -> bool:
    """Promote an acknowledged ticket to broadcast and commit before WS emission."""
    if ticket.get("status") != STATUS_ACKNOWLEDGED:
        return False
    snapshots = commit_guard.snapshot_tickets([ticket])
    ticket["status"] = STATUS_BROADCAST
    record_pipeline_stage(ticket, "broadcast", actor_ref="system:broadcast")
    bump(ticket)
    entry = audit_entry(
        ticket["id"],
        "system:broadcast",
        "broadcast",
        detail=with_ticket_forensics(ticket, {"channel": "websocket"}),
        model_version=None,
    )
    try:
        await commit_guard.commit_with_rollback(
            commit_fn=commit_fn, record_fn=record_audit, ticket=ticket, entry=entry, snapshots=snapshots
        )
        return True
    except HTTPException:
        return False


def _eligible_for_broadcast(candidate: Mapping[str, Any]) -> bool:
    return (
        candidate.get("status") == STATUS_ACKNOWLEDGED
        and not candidate.get("deduplicated_into")
        and not candidate.get("offered_to")
        and not candidate.get("offered_to_list")
    )


async def promote_pending_acknowledged(
    store: Mapping[str, dict[str, Any]],
    *,
    commit_fn: Callable[..., Awaitable[None]],
    record_audit: Callable[[dict[str, Any]], dict[str, Any]],
    broadcaster: Any,
) -> int:
    """Promote queued unassigned offline/acknowledged non-duplicate tickets to broadcast."""
    promoted = 0
    for candidate in list(store.values()):
        if not _eligible_for_broadcast(candidate):
            continue
        async with ticket_locks.lock_for(str(candidate["id"])):
            if not _eligible_for_broadcast(candidate):
                continue
            if await mark_broadcast(candidate, commit_fn=commit_fn, record_audit=record_audit):
                promoted += 1
                await broadcaster.send(
                    lifecycle_events.build_lifecycle_frame("incident.broadcast", candidate, stage="broadcast")
                )
    return promoted


async def execute_cluster_split(
    rt: Any,
    ticket_id: str,
    body: dict[str, Any] | None,
    authorization: str | None,
) -> dict[str, Any]:
    def _prep() -> tuple[dict[str, Any] | None, SplitRequest, dict[str, Any], list[str]]:
        rt.ensure_store()
        actor = rt.admin_actor(authorization)
        raw_body = None if isinstance(body, (Param, FieldInfo)) else body
        payload = rt.validate(SplitRequest, raw_body) if raw_body else SplitRequest()
        store = rt.store_map if rt.store_map is not None else {}
        seed = store.get(ticket_id)
        if seed is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        prev_hint = seed.get("cluster_id")
        hints = (
            [str(o["id"]) for o in store.values() if o.get("id") != ticket_id and o.get("cluster_id") == prev_hint]
            if prev_hint is not None
            else []
        )
        return actor, payload, store, hints

    actor, payload, store, sibling_hints = await run_in_threadpool(_prep)
    siblings: list[dict[str, Any]] = []
    async with ticket_locks.lock_many([ticket_id, *sibling_hints]):
        ticket = store.get(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        previous_cluster = ticket.get("cluster_id")
        siblings = (
            [o for o in store.values() if o.get("id") != ticket_id and o.get("cluster_id") == previous_cluster]
            if previous_cluster is not None
            else []
        )
        snapshots = commit_guard.snapshot_tickets([ticket, *siblings])
        for target in (ticket, *siblings):
            target["cluster_id"] = None
            target["cluster_meta"] = None
            target["cluster_split_locked"] = True
            bump(target)
        actor_ref = security.actor_audit_ref(actor) if actor is not None else "coordinator:unverified"
        detail: dict[str, Any] = {"released_cluster_id": previous_cluster}
        if payload.reason:
            detail["reason"] = payload.reason
        entry = audit_entry(
            ticket_id, actor_ref, "split", detail=with_ticket_forensics(ticket, detail), model_version=None
        )
        await commit_guard.commit_with_rollback(
            commit_fn=rt.commit_incident,
            record_fn=rt.record_audit,
            ticket=ticket,
            entry=entry,
            snapshots=snapshots,
            commit_kwargs={"extra_tickets": siblings} if siblings else None,
        )
        response_view = coordinates.present(public_view(ticket), actor)

    await rt.broadcaster.send(
        lifecycle_events.build_lifecycle_frame(
            "incident.cluster_split", ticket, extra={"released_cluster_id": previous_cluster, "reason": payload.reason}
        )
    )
    for other in siblings:
        presented = coordinates.present(public_view(other), None)
        await rt.broadcaster.send(
            {
                "type": "incident.updated",
                "id": str(other["id"]),
                "status": other.get("status"),
                "cluster_id": None,
                "cluster_meta": None,
                "cluster_split_locked": True,
                "incident": presented,
                "_scope": lifecycle_events.build_ws_scope(other),
            }
        )
    return response_view
