"""Multi-volunteer incident release & full incident purge on account deletion/suspension."""

from __future__ import annotations

from typing import Any
from collections.abc import Iterable, Mapping

from fastapi.concurrency import run_in_threadpool

from backend.app import media_service
from backend.app.audit import with_ticket_forensics
from backend.app.cache import (
    invalidate_hot_caches,
    is_purged_incident,
    redis_client,
    release_active_broadcast,
    safe_redis_call,
)
from backend.app.incident_workflow import (
    STATUS_ACKNOWLEDGED,
    STATUS_BROADCAST,
    STATUS_CANCELLED,
    STATUS_RESOLVED,
    audit_entry,
    bump,
    now_iso,
    record_pipeline_stage,
)
from backend.app.matching.chatbox import dispatch_terminal_widget_notifications
from backend.app.presence import coordinates
from backend.app.realtime.offer_sync import (
    accepted_volunteer_ids,
    offered_volunteer_ids,
    revoke_volunteers_on_terminal_event,
    sync_offer_on_abandon,
    sync_offer_on_reject,
)
from backend.app.workflow import commit_guard, idempotency_guard, lifecycle_events, ticket_locks

_TERMINAL_STATUSES = frozenset({STATUS_RESOLVED, STATUS_CANCELLED})
_OPEN_REPORT_STATUSES = frozenset({STATUS_ACKNOWLEDGED, STATUS_BROADCAST, "offered"})


def _collect_media_urls(ticket: Mapping[str, Any]) -> list[str]:
    urls = [ticket.get("photo_url"), ticket.get("video_url"), ticket.get("voice_url")]
    for item in ticket.get("media_items") or ():
        if isinstance(item, Mapping):
            urls.append(item.get("url"))
    return [str(u).strip() for u in urls if isinstance(u, str) and str(u).strip()]


def _scrub_ticket_attributes(ticket: dict[str, Any], stamp: str) -> None:
    ticket.update(
        {
            "status": STATUS_CANCELLED,
            "purged_by_admin": True,
            "purged_by_reporter": True,
            "purged_at": stamp,
            "cancelled_at": stamp,
            "updated_at": stamp,
            "purged_reason": "account_deleted_by_admin",
            "title": "Event Dihapus",
            "description": "",
            "location_name": "",
            "reporter_name": "",
            "reporter_ref": "",
            "reporter_phone": None,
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
            "accepted_by": None,
            "extra_fields": {},
        }
    )


def _release_locks_and_caches(ticket_id: str, refs: Iterable[str], idemp_key: str | None) -> None:
    for ref in refs:
        if ref:
            release_active_broadcast(ref, expected_ticket_id=ticket_id)
    if idemp_key:
        safe_redis_call(lambda: redis_client.delete(f"sos:idemp:{idemp_key}"), lambda: 0)
    safe_redis_call(
        lambda: redis_client.delete(f"incident:offered:{ticket_id}", f"incident:accepted:{ticket_id}"), lambda: 0
    )
    invalidate_hot_caches(f"cache:incident:{ticket_id}")


async def purge_all_incidents_for_deleted_user(
    rt: Any,
    user_id: str,
    actor: Mapping[str, Any],
    *,
    user_record: Mapping[str, Any] | None = None,
) -> list[str]:
    """Scrub, evict, and broadcast incident.purged + volunteer cancel alerts for all user tickets."""
    store_map = rt.store_map
    if store_map is None:
        return []
    refs = {str(user_id or "").strip(), str((user_record or {}).get("username") or "").strip()} - {""}
    if not refs:
        return []
    purged_ids: list[str] = []
    stamp = now_iso()
    actor_ref = str(actor.get("id") or actor.get("username") or "coordinator:admin")
    for tid, live in list(store_map.items()):
        if is_purged_incident(live) or str(live.get("reporter_ref") or "").strip() not in refs:
            continue
        async with ticket_locks.lock_for(str(tid)):
            ticket = store_map.get(tid)
            if ticket is None or is_purged_incident(ticket):
                continue
            snapshots = commit_guard.snapshot_tickets([ticket])
            orig_title = str(ticket.get("title") or "Laporan Insiden").strip() or "Laporan Insiden"
            prev_urls = _collect_media_urls(ticket)
            idemp_key = str(ticket.get("_idempotency_key") or "").strip() or None
            rev_acc, all_rev = revoke_volunteers_on_terminal_event(
                ticket, stamp, outcome=STATUS_CANCELLED, note="Akun pelapor dihapus oleh Admin."
            )
            ws_ticket = {
                **ticket,
                "title": orig_title,
                "status": STATUS_CANCELLED,
                "purged_by_admin": True,
                "purged_by_reporter": True,
            }
            ws_frame = lifecycle_events.build_lifecycle_frame(
                "incident.purged",
                ws_ticket,
                stage="cancelled",
                extra={"purged": True, "purged_by_admin": True, "purged_by_user_delete": True},
            )
            _scrub_ticket_attributes(ticket, stamp)
            record_pipeline_stage(ticket, "cancelled", actor_ref=actor_ref, recorded_at=stamp)
            bump(ticket)
            entry = audit_entry(
                str(tid), actor_ref, "admin_user_deleted_purge", detail={"deleted_user_id": user_id}, model_version=None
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
                rt.record_audit(entry)
            store_map.pop(tid, None)
            if idemp_key and rt.sos_idempotency is not None:
                rt.sos_idempotency.pop(idemp_key, None)
            await run_in_threadpool(_release_locks_and_caches, str(tid), refs, idemp_key)
        if prev_urls:
            await run_in_threadpool(
                idempotency_guard.cleanup_media_urls, *prev_urls, deleter=media_service.delete_media_by_url
            )
        await dispatch_terminal_widget_notifications(
            broadcaster=rt.broadcaster,
            ticket=ws_ticket,
            ws_frame=ws_frame,
            outcome=STATUS_CANCELLED,
            acted_at=stamp,
            revoked_acceptors=rev_acc,
            all_revoked=all_rev,
            notify_owner_in_queue=False,
        )
        purged_ids.append(str(tid))
    return purged_ids


async def release_user_from_incidents(
    rt: Any,
    user_id: str,
    *,
    reason: str = "account_removed",
    cancel_open_reported: bool = True,
) -> list[dict[str, Any]]:
    """Release user offers/acceptances without dropping peer volunteers; cancel orphan broadcasts."""
    uid = str(user_id or "").strip()
    if not uid:
        return []
    store_map = rt.store_map
    if store_map is None:
        return []
    modified: list[dict[str, Any]] = []
    ts = now_iso()

    for tid, live_ticket in list(store_map.items()):
        if str(live_ticket.get("status") or "") in _TERMINAL_STATUSES:
            continue
        in_accepted = uid in accepted_volunteer_ids(live_ticket) or live_ticket.get("accepted_by") == uid
        in_offered = uid in offered_volunteer_ids(live_ticket) or live_ticket.get("offered_to") == uid
        is_open_reporter = (
            cancel_open_reported
            and live_ticket.get("reporter_ref") == uid
            and live_ticket.get("status") in _OPEN_REPORT_STATUSES
        )
        if not (in_accepted or in_offered or is_open_reporter):
            continue

        async with ticket_locks.lock_for(str(tid)):
            ticket = store_map.get(tid)
            if ticket is None or str(ticket.get("status") or "") in _TERMINAL_STATUSES:
                continue
            snapshots = commit_guard.snapshot_tickets([ticket])
            if uid in accepted_volunteer_ids(ticket) or ticket.get("accepted_by") == uid:
                sync_offer_on_abandon(ticket, uid, ts, note=reason)
            if uid in offered_volunteer_ids(ticket) or ticket.get("offered_to") == uid:
                sync_offer_on_reject(ticket, uid, ts, note=reason)
            if (
                cancel_open_reported
                and ticket.get("reporter_ref") == uid
                and ticket.get("status") in _OPEN_REPORT_STATUSES
            ):
                ticket["status"] = STATUS_CANCELLED
                ticket["resolved_at"] = ts
            bump(ticket)
            entry = audit_entry(
                str(tid), uid, reason, detail=with_ticket_forensics(ticket, {"status": ticket.get("status")})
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
                rt.record_audit(entry)
            modified.append(dict(ticket))
    return modified


async def broadcast_incident_cleanup_frames(rt: Any, tickets: list[dict[str, Any]], actor: dict[str, Any]) -> None:
    """Broadcast updated/cancelled frames for incidents mutated by account removal/suspension."""
    for ticket in tickets:
        frame_type = "incident.cancelled" if ticket.get("status") == STATUS_CANCELLED else "incident.updated"
        await rt.broadcaster.send({"type": frame_type, "incident": coordinates.present(ticket, actor)})


async def _cleanup_deleted_user_calls(rt: Any, user_id: str, *, pre_lock: dict[str, Any] | None = None) -> None:
    from backend.app.calls.session_service import end_call_sessions_for_deleted_user
    from backend.app.calls.signal_locks import clear_call_signals, get_call_lock, release_call_locks

    def _clear() -> tuple[dict[str, Any] | None, list[dict[str, Any]]]:
        lock = get_call_lock(rt, user_id) or pre_lock
        peer_uid = str((lock or {}).get("peer_user_id") or "").strip()
        call_id = str((lock or {}).get("call_id") or "").strip() or None
        release_call_locks(rt, user_id)
        clear_call_signals(rt, user_id)
        if peer_uid:
            release_call_locks(rt, peer_uid, call_id=call_id)
            clear_call_signals(rt, peer_uid, call_id=call_id, from_user_id=user_id)
        follow_ups = end_call_sessions_for_deleted_user(rt, user_id)
        return lock, follow_ups

    lock, follow_ups = await run_in_threadpool(_clear)
    peer_uid = str((lock or {}).get("peer_user_id") or "").strip()
    call_id = str((lock or {}).get("call_id") or "").strip()
    if peer_uid and call_id:
        await rt.broadcaster.send(
            {
                "type": "call.signal",
                "target_user_id": peer_uid,
                "packet": {
                    "call_id": call_id,
                    "event_id": str((lock or {}).get("event_id") or ""),
                    "from_user_id": user_id,
                    "to_user_id": peer_uid,
                    "signal_type": "hangup",
                    "media_type": str((lock or {}).get("media_type") or "voice"),
                    "payload": {"reason": "account_deleted"},
                },
            }
        )
    for pkt in follow_ups:
        await rt.broadcaster.send({"type": "call.signal", "target_user_id": pkt["to_user_id"], "packet": pkt})


async def finalize_deleted_user_runtime(
    rt: Any,
    user_id: str,
    actor: dict[str, Any],
    *,
    reason: str = "account_deleted",
    presence_svc: Any = None,
    auth_svc: Any = None,
    broadcast_users_fn: Any = None,
    purge_all_reported_incidents: bool = False,
    deleted_user_snapshot: dict[str, Any] | None = None,
    active_call_lock: dict[str, Any] | None = None,
) -> list[str]:
    """Release or purge user incidents, clear presence & calls, and emit live eviction updates."""
    if presence_svc is not None:
        await run_in_threadpool(presence_svc.remove_user, user_id)
    await _cleanup_deleted_user_calls(rt, user_id, pre_lock=active_call_lock)
    purged_ids: list[str] = []
    if purge_all_reported_incidents:
        purged_ids = await purge_all_incidents_for_deleted_user(rt, user_id, actor, user_record=deleted_user_snapshot)
    mutated = await release_user_from_incidents(
        rt,
        user_id,
        reason=reason,
        cancel_open_reported=not purge_all_reported_incidents,
    )
    await broadcast_incident_cleanup_frames(rt, mutated, dict(actor))
    await rt.broadcaster.send(
        {
            "type": "account.deleted",
            "target_user_id": user_id,
            "user_id": user_id,
            "reason": reason,
            "message": "Akun Anda telah dihapus oleh Admin.",
        }
    )
    await rt.broadcaster.send({"type": "presence.offline", "user_id": user_id})
    if presence_svc is not None and auth_svc is not None:
        telemetry = await run_in_threadpool(lambda: presence_svc.telemetry_snapshot(auth_svc.list_user_ids()))
        await rt.broadcaster.send({"type": "telemetry.presence_updated", **telemetry})
    if broadcast_users_fn is not None:
        await broadcast_users_fn("user_deleted", user_id)
    return purged_ids
