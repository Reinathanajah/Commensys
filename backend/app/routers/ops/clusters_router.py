"""Router cluster DBSCAN, deduplikasi, & akses kontak."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException
from fastapi.concurrency import run_in_threadpool

from backend.app import auth_service, security
from backend.app.audit import with_ticket_forensics
from backend.app.presence import coordinates
from backend.app.triage.clustering import compute_dbscan_clusters, publish_sort_key
from ...config import get_settings
from ...incident_workflow import audit_entry, bump, now_iso, public_view
from ...workflow import commit_guard, lifecycle_events, ticket_locks
from ..runtime import get_router_runtime

router = APIRouter(tags=["clusters"])


@router.post("/api/clusters/recompute")
async def recompute_clusters(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    await run_in_threadpool(rt.ensure_store)
    if rt.sync_stale is not None:
        await rt.sync_stale()
    s, cfg = get_settings(), body or {}
    eps_m, window_min, min_samples = (
        float(cfg.get("eps_m") or s.dbscan_eps_meters),
        int(cfg.get("window_minutes") or s.dbscan_window_minutes),
        int(cfg.get("min_samples") or s.dbscan_min_samples),
    )

    def _compute_diff() -> tuple[Any, dict[str, Any], list[tuple[dict[str, Any], Any, Any]]]:
        actor, incidents = rt.admin_actor(authorization), rt.list_incidents()
        assignments = compute_dbscan_clusters(
            incidents, eps_m=eps_m, window_minutes=window_min, min_samples=min_samples
        )
        summary, updates = {}, []
        for t in incidents:
            tid = str(t.get("id") or "")
            if t.get("cluster_split_locked") or t.get("deduplicated_into"):
                continue
            info = assignments.get(tid) or {}
            cid, meta, dedup_ids = (
                info.get("cluster_id"),
                info.get("cluster_meta"),
                list((t.get("cluster_meta") or {}).get("deduplicated_ids") or []),
            )
            if meta and dedup_ids:
                meta = {**meta, "deduplicated_ids": dedup_ids}
            if cid and meta:
                summary[cid] = meta
            if t.get("cluster_id") != cid or t.get("cluster_meta") != meta:
                updates.append((t, cid, meta))
        return actor, summary, updates

    actor, clusters_summary, to_update = await run_in_threadpool(_compute_diff)
    actor_ref = security.actor_audit_ref(actor) if actor is not None else "coordinator:unverified"
    if to_update:
        async with ticket_locks.lock_many([str(t["id"]) for t, _, _ in to_update]):
            snapshots = commit_guard.snapshot_tickets([t for t, _, _ in to_update])
            for ticket, cid, meta in to_update:
                ticket["cluster_id"], ticket["cluster_meta"] = cid, meta
                bump(ticket)
            entry = audit_entry(
                str(to_update[0][0]["id"]),
                actor_ref,
                "cluster_recompute",
                detail={"cluster_id": to_update[0][1], "updated_count": len(to_update)},
            )
            if rt.commit_incident is not None:
                extra = [t for t, _, _ in to_update[1:]]
                await commit_guard.commit_with_rollback(
                    commit_fn=rt.commit_incident,
                    record_fn=rt.record_audit,
                    ticket=to_update[0][0],
                    entry=entry,
                    snapshots=snapshots,
                    commit_kwargs={"extra_tickets": extra} if extra else None,
                )
            else:
                await run_in_threadpool(rt.record_audit, entry)
    for cid, meta in clusters_summary.items():
        await rt.broadcaster.send(
            {
                "type": "incident.cluster_updated",
                "cluster_id": cid,
                "incident_ids": meta.get("peer_ids", []),
                "cluster_meta": meta,
            }
        )
    return {
        "status": "recomputed",
        "clusters": clusters_summary,
        "updated_count": len(to_update),
        "eps_m": eps_m,
        "window_minutes": window_min,
        "min_samples": min_samples,
    }


@router.post("/api/incidents/{ticket_id}/deduplicate")
async def deduplicate_incident_cluster(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    await run_in_threadpool(rt.ensure_store)
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _prep_dedup() -> tuple[Any, str, list[str]]:
        actor = rt.admin_actor(authorization)
        primary = rt.get_incident(ticket_id)
        if primary is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        if primary.get("deduplicated_into"):
            raise HTTPException(status_code=409, detail="Incident has already been merged into another primary ticket.")
        raw_dups = (body or {}).get("duplicate_ids") or []
        p_id = ticket_id
        r_ids = [str(i) for i in raw_dups if str(i) != p_id]
        if not raw_dups and primary.get("cluster_id"):
            peers = sorted(
                [
                    t
                    for t in rt.list_incidents()
                    if t.get("cluster_id") == primary.get("cluster_id") and not t.get("deduplicated_into")
                ],
                key=publish_sort_key,
            )
            if peers:
                p_id = str(peers[0]["id"])
                r_ids = [str(t["id"]) for t in peers[1:] if str(t["id"]) != p_id]
        return actor, p_id, r_ids

    actor, primary_id, req_ids = await run_in_threadpool(_prep_dedup)
    actor_ref = security.actor_audit_ref(actor) if actor is not None else "coordinator:unverified"
    merged: list[str] = []
    updated_dups: list[dict[str, Any]] = []
    async with ticket_locks.lock_many([primary_id, *req_ids]):
        primary_locked: Any = rt.get_incident(primary_id)
        if primary_locked is None:
            raise HTTPException(status_code=404, detail="Primary incident not found.")
        if primary_locked.get("deduplicated_into"):
            raise HTTPException(status_code=409, detail="Incident has already been merged into another primary ticket.")
        dups_to_merge: list[Any] = [
            d
            for d in (rt.get_incident(i) for i in req_ids)
            if d is not None and d.get("deduplicated_into") != primary_id
        ]
        if dups_to_merge:
            snapshots = commit_guard.snapshot_tickets([primary_locked, *dups_to_merge])
            meta = dict(primary_locked.get("cluster_meta") or {})
            dedup_ids = list(meta.get("deduplicated_ids") or [])
            for dup in dups_to_merge:
                dup["deduplicated_into"] = primary_id
                bump(dup)
                merged.append(str(dup["id"]))
                if dup["id"] not in dedup_ids:
                    dedup_ids.append(dup["id"])
                updated_dups.append(dup)
            meta["deduplicated_ids"] = dedup_ids
            primary_locked["cluster_meta"] = meta
            bump(primary_locked)
            entry = audit_entry(
                primary_id,
                actor_ref,
                "deduplicate",
                detail={"primary_incident_id": primary_id, "deduplicated_ids": merged},
            )
            if rt.commit_incident is not None:
                await commit_guard.commit_with_rollback(
                    commit_fn=rt.commit_incident,
                    record_fn=rt.record_audit,
                    ticket=primary_locked,
                    entry=entry,
                    snapshots=snapshots,
                    commit_kwargs={"extra_tickets": dups_to_merge},
                )
            else:
                await run_in_threadpool(rt.record_audit, entry)
    for dup in updated_dups:
        presented_dup = await run_in_threadpool(coordinates.present, public_view(dup), None)
        await rt.broadcaster.send(
            {
                "type": "incident.updated",
                "id": str(dup["id"]),
                "status": dup.get("status"),
                "cluster_id": dup.get("cluster_id"),
                "deduplicated_into": dup.get("deduplicated_into"),
                "incident": presented_dup,
                "_scope": lifecycle_events.build_ws_scope(dup),
            }
        )
    if merged:
        presented_primary = await run_in_threadpool(coordinates.present, public_view(primary_locked), None)
        await rt.broadcaster.send(
            {
                "type": "incident.updated",
                "id": str(primary_locked["id"]),
                "status": primary_locked.get("status"),
                "cluster_id": primary_locked.get("cluster_id"),
                "cluster_meta": primary_locked.get("cluster_meta"),
                "incident": presented_primary,
                "_scope": lifecycle_events.build_ws_scope(primary_locked),
            }
        )
    return {"status": "deduplicated", "primary_incident_id": primary_id, "deduplicated_ids": merged}


@router.post("/api/incidents/{ticket_id}/contact-access")
async def unmask_incident_contact(
    ticket_id: str,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _prep_unmask() -> tuple[Any, Any, dict[str, Any], dict[str, Any]]:
        rt.ensure_store()
        actor = rt.require_verified_admin(authorization)
        ticket = rt.get_incident(ticket_id)
        if ticket is None:
            raise HTTPException(status_code=404, detail="Incident not found.")
        rep_ref = str(ticket.get("reporter_ref") or "").strip()
        user = (
            (auth_service.auth_service.get_user(rep_ref) or auth_service.auth_service.find_user(rep_ref))
            if rep_ref
            else None
        )
        phone, email = (
            (user or {}).get("phone") or ticket.get("reporter_phone") or None,
            (user or {}).get("email") or None,
        )
        name = (user or {}).get("display_name") or (user or {}).get("username") or (rep_ref or "Anonim")
        is_call = isinstance(body, dict) and str(body.get("intent") or "").strip().lower() == "call"
        detail = with_ticket_forensics(
            ticket,
            {
                "has_phone": bool(phone),
                "target_display_name": name,
                "target_user_id": rep_ref or None,
                **({"intent": "call"} if is_call else {}),
            },
        )
        entry = audit_entry(
            ticket_id,
            security.actor_audit_ref(actor),
            "admin_call_user" if is_call else "contact_unmask",
            detail=detail,
        )
        if rt.commit_incident is None:
            rt.record_audit(entry)
        return (
            actor,
            ticket,
            entry,
            {
                "incident_id": ticket_id,
                "reporter_ref": rep_ref or None,
                "reporter_name": name,
                "reporter_phone": phone,
                "reporter_email": email,
                "has_contact": bool(phone or email),
                "revealed_at": now_iso(),
            },
        )

    actor, ticket, entry, result = await run_in_threadpool(_prep_unmask)
    if rt.commit_incident is not None:
        snapshots = commit_guard.snapshot_tickets([ticket])
        await commit_guard.commit_with_rollback(
            commit_fn=rt.commit_incident, record_fn=rt.record_audit, ticket=ticket, entry=entry, snapshots=snapshots
        )
    await rt.broadcaster.send(
        {
            "type": "incident.contact_unmasked",
            "incident_id": ticket_id,
            "actor": security.actor_audit_ref(actor),
            "has_contact": result["has_contact"],
        }
    )
    return result
