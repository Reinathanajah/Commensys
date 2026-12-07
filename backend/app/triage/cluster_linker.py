"""Atomic multi-ticket DBSCAN spatial-temporal peer linking helper."""

from __future__ import annotations

import asyncio
import inspect
import logging
from typing import Any
from collections.abc import Awaitable, Callable

from backend.app import admin_control
from backend.app.config import get_settings
from backend.app.incident_workflow import audit_entry, bump
from fastapi import HTTPException

from backend.app.persistence.storage import StateStorageError
from backend.app.triage.ai_pipeline import HEURISTIC_MODEL_VERSION, cluster
from backend.app.triage.clustering import compute_dbscan_clusters
from backend.app.workflow import commit_guard, ticket_locks

_LOGGER = logging.getLogger("commencys.cluster_linker")


def sync_store_dbscan_clusters(store: dict[str, dict[str, Any]], settings: Any) -> int:
    """Propagate DBSCAN cluster metadata and publish-time priority across all eligible stored events."""
    if not (store and getattr(settings, "dbscan_auto_link", True)):
        return 0
    assignments = compute_dbscan_clusters(
        list(store.values()),
        eps_m=float(getattr(settings, "dbscan_eps_meters", 150.0)),
        window_minutes=int(getattr(settings, "dbscan_window_minutes", 30)),
        min_samples=int(getattr(settings, "dbscan_min_samples", 2)),
    )
    updated = 0
    for tid, ticket in store.items():
        if ticket.get("cluster_split_locked") or ticket.get("deduplicated_into"):
            continue
        info = assignments.get(str(tid)) or {}
        cid, meta = info.get("cluster_id"), info.get("cluster_meta")
        dedup_ids = list((ticket.get("cluster_meta") or {}).get("deduplicated_ids") or [])
        if dedup_ids:
            meta = {**(meta or {}), "deduplicated_ids": dedup_ids}
        if ticket.get("cluster_id") != cid or ticket.get("cluster_meta") != meta:
            ticket["cluster_id"], ticket["cluster_meta"] = cid, meta
            updated += 1
    return updated


async def link_related_ticket(
    ticket_id: str,
    *,
    store: dict[str, dict[str, Any]],
    commit_fn: Callable[..., Awaitable[None]],
    record_fn: Callable[[dict[str, Any]], dict[str, Any]],
    broadcaster: Any,
    cluster_fn: Callable[..., Awaitable[Any]] = cluster,
) -> None:
    ticket = store.get(ticket_id)
    if ticket is None or ticket.get("cluster_split_locked") or ticket.get("deduplicated_into"):
        return
    settings = get_settings()
    policy = await asyncio.to_thread(lambda: admin_control.admin_control.get_flows().get("policy", {}))
    if not (policy.get("dbscan_auto_link", True) and settings.dbscan_auto_link):
        return

    revision = ticket.get("_revision", 0)
    neighbours = [
        dict(other)
        for other_id, other in store.items()
        if other_id != ticket_id and not other.get("cluster_split_locked") and not other.get("deduplicated_into")
    ]
    probe = dict(ticket)
    try:
        sig = inspect.signature(cluster_fn)
        accepts_kw = any(p.kind == inspect.Parameter.VAR_KEYWORD for p in sig.parameters.values())
        cluster_kwargs: dict[str, Any] = {}
        for k, v in (
            ("eps_m", settings.dbscan_eps_meters),
            ("window_minutes", settings.dbscan_window_minutes),
            ("min_samples", settings.dbscan_min_samples),
        ):
            if accepts_kw or k in sig.parameters:
                cluster_kwargs[k] = v
        peer_ids = await cluster_fn(probe, neighbours, **cluster_kwargs)
    except NotImplementedError:
        return
    new_cid, new_meta = probe.get("cluster_id"), probe.get("cluster_meta")
    if not new_cid:
        return

    candidate_peer_ids = [
        pid
        for pid in (peer_ids or [])
        if (p := store.get(pid)) is not None and not p.get("cluster_split_locked") and not p.get("deduplicated_into")
    ]
    linked_peers: list[str] = []
    async with ticket_locks.lock_many([ticket_id, *candidate_peer_ids]):
        if (
            ticket.get("_revision", 0) != revision
            or ticket.get("cluster_split_locked")
            or ticket.get("deduplicated_into")
        ):
            return
        if new_cid == ticket.get("cluster_id") and new_meta == ticket.get("cluster_meta"):
            return
        peers_to_update = [
            peer
            for pid in candidate_peer_ids
            if (peer := store.get(pid)) is not None
            and not peer.get("cluster_split_locked")
            and not peer.get("deduplicated_into")
        ]
        dissolved_cids = sorted(
            {
                str(peer.get("cluster_id"))
                for peer in peers_to_update
                if peer.get("cluster_id") and str(peer.get("cluster_id")) != str(new_cid)
            }
        )
        dedup_ids = list(
            dict.fromkeys(
                str(x)
                for t in (ticket, *peers_to_update)
                for x in ((t.get("cluster_meta") or {}).get("deduplicated_ids") or [])
            )
        )
        if new_meta is not None and dedup_ids:
            new_meta = {**new_meta, "deduplicated_ids": dedup_ids}
        snapshots = commit_guard.snapshot_tickets([ticket, *peers_to_update])
        ticket["cluster_id"], ticket["cluster_meta"] = new_cid, new_meta
        bump(ticket)
        for peer in peers_to_update:
            peer["cluster_id"] = new_cid
            if new_meta is not None:
                peer["cluster_meta"] = {**new_meta}
            bump(peer)
            linked_peers.append(str(peer["id"]))
        entry = audit_entry(
            ticket_id,
            "system:triage",
            "cluster_link",
            detail={"cluster_id": new_cid, "peers": linked_peers, "merged_from_clusters": dissolved_cids},
            model_version=HEURISTIC_MODEL_VERSION,
        )
        try:
            await commit_guard.commit_with_rollback(
                commit_fn=commit_fn,
                record_fn=record_fn,
                ticket=ticket,
                entry=entry,
                snapshots=snapshots,
                commit_kwargs={"extra_tickets": peers_to_update} if peers_to_update else None,
            )
        except (HTTPException, StateStorageError, RuntimeError, OSError, ValueError) as exc:
            _LOGGER.warning("Cluster link persist aborted for %s: %s", ticket_id, type(exc).__name__)
            return
    await broadcaster.send(
        {
            "type": "incident.cluster_updated",
            "cluster_id": new_cid,
            "incident_ids": [ticket_id, *linked_peers],
            "dissolved_cluster_ids": dissolved_cids,
            "cluster_meta": new_meta,
        }
    )
