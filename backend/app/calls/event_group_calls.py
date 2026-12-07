"""Main App Event Group Call orchestration (free-for-all registered participants, zero-admin, >=2 persistence)."""

from __future__ import annotations

from collections.abc import Mapping
from typing import Any

from fastapi import HTTPException

from backend.app.config import get_settings
from backend.app.incident_workflow import now_iso

from .call_block_and_encounter import (
    is_call_blocked_by_actor,
    is_shadow_blocked_by_target,
    record_group_call_encounters,
)
from .event_group_helpers import (
    assert_active_event_and_citizens,
    build_citizen_signal_packet,
    build_group_roster,
    emit_event_group_add_packets,
    emit_event_group_end_packets,
    encode_source_tokens,
    mint_optional_event_livekit,
    resolve_or_promote_group_session,
    split_source_tokens,
)
from .group_split import make_call_session_record
from .livekit_tokens import is_livekit_ready, normalize_livekit_room_name
from .participants import _is_admin_uid
from .session_service import dedupe_ids, get_call_session_store
from .signal_locks import enqueue_call_signal, get_call_lock, release_call_locks, set_user_group_call_lock


def add_event_group_participant(
    rt: Any,
    *,
    ticket: Mapping[str, Any],
    actor: Mapping[str, Any],
    call_id: str,
    target_user_id: str,
    media_type_hint: str | None = None,
) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    """Add a registered event participant into an ongoing Main App P2P or event group call."""
    store = get_call_session_store(rt)
    if store is None:
        raise HTTPException(status_code=503, detail="Call session store is unavailable.")
    caller_id = str(actor.get("id") or "").strip()
    caller_role = str(actor.get("role") or "").strip().lower()
    target_id = str(target_user_id or "").strip()
    ticket_id = str(ticket.get("id") or "").strip()
    assert_active_event_and_citizens(ticket, caller_id=caller_id, caller_role=caller_role, target_id=target_id)

    # Middleman passthrough: check call block ONLY between the inviting caller and target_id,
    # never between existing group peers so a middleman can connect blocked pairs smoothly.
    if is_call_blocked_by_actor(caller_id, target_id, ticket_id):
        raise HTTPException(status_code=403, detail="Buka blokir pengguna ini sebelum menambahkannya ke panggilan.")
    if is_shadow_blocked_by_target(caller_id, target_id, ticket_id):
        return {"ok": True, "delivered": True, "targetUserId": target_id}, []

    group_id, prev_row, active_ids, base_calls, ringing_uids, eff_media, initiator_id = (
        resolve_or_promote_group_session(
            store,
            call_id=call_id,
            caller_id=caller_id,
            media_type_hint=media_type_hint,
        )
    )
    if target_id in active_ids or target_id in ringing_uids:
        raise HTTPException(status_code=409, detail="Pengguna sudah berada atau sedang dipanggil dalam panggilan ini.")

    target_lock = get_call_lock(rt, target_id)
    target_busy = bool(target_lock and str(target_lock.get("call_id") or "") not in {group_id, call_id, *base_calls})
    if not target_busy:
        set_user_group_call_lock(rt, target_id, call_id=group_id, event_id=ticket_id, media_type=eff_media)

    replace_cid = str(prev_row["id"]) if prev_row is not None else call_id
    for uid in active_ids:
        set_user_group_call_lock(
            rt, uid, call_id=group_id, event_id=ticket_id, media_type=eff_media, replace_call_id=replace_cid
        )

    next_ringing = dedupe_ids([*ringing_uids, target_id])
    settings = get_settings()
    use_livekit = is_livekit_ready(settings)
    transport_mode = "livekit" if use_livekit else "p2p"
    room_name = normalize_livekit_room_name(f"commensys-ev-{group_id}")
    now = now_iso()

    group_row = store.upsert_call_session(
        make_call_session_record(
            sid=group_id,
            incident_id=ticket_id,
            initiator_id=initiator_id,
            participants=active_ids,
            media_type=eff_media,
            status="active",
            now=now,
            started_at=(prev_row or {}).get("started_at"),
            transport_mode=transport_mode,
            room_name=room_name,
            sources=encode_source_tokens(base_calls, next_ringing),
        )
    )
    if prev_row is not None and str(prev_row["id"]) != group_id:
        store.upsert_call_session(
            {
                **prev_row,
                "room_name": room_name,
                "transport_mode": transport_mode,
                "media_type": eff_media,
                "status": "merged",
                "merged_into_session_id": group_id,
                "ended_at": None,
                "updated_at": now,
            }
        )

    roster = build_group_roster(active_ids, next_ringing, busy_ids={target_id} if target_busy else None)
    ws_packets = emit_event_group_add_packets(
        rt,
        settings=settings,
        use_livekit=use_livekit,
        actor=actor,
        ticket=ticket,
        group_id=group_id,
        base_calls=base_calls,
        active_ids=active_ids,
        target_id=target_id,
        target_busy=target_busy,
        room_name=room_name,
        eff_media=eff_media,
        initiator_id=initiator_id,
        roster=roster,
    )
    caller_lk = mint_optional_event_livekit(settings, use_livekit=use_livekit, room_name=room_name, uid=caller_id)
    return {
        "ok": True,
        "delivered": True,
        "groupSessionId": group_id,
        "roomName": room_name,
        "mediaType": eff_media,
        "transportMode": transport_mode,
        "initiatorId": initiator_id,
        "targetUserId": target_id,
        "inAnotherCall": target_busy,
        "callWaiting": target_busy,
        "roster": roster,
        "livekit": caller_lk,
        "session": group_row,
    }, ws_packets


def join_event_group_call(
    rt: Any,
    *,
    ticket: Mapping[str, Any],
    actor: Mapping[str, Any],
    group_session_id: str,
) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    """Accept an event group call invite, promote member from ringing -> active, & fan out roster."""
    store = get_call_session_store(rt)
    if store is None:
        raise HTTPException(status_code=503, detail="Call session store is unavailable.")
    uid = str(actor.get("id") or "").strip()
    ticket_id = str(ticket.get("id") or "").strip()
    assert_active_event_and_citizens(ticket, caller_id=uid, caller_role=str(actor.get("role") or "").lower())

    row = store.get_call_session(group_session_id)
    if row is None or str(row.get("status") or "") == "ended":
        raise HTTPException(status_code=404, detail="Panggilan grup sudah berakhir atau tidak ditemukan.")
    if any(_is_admin_uid(u) for u in (row.get("participant_ids") or [])) or _is_admin_uid(
        str(row.get("initiator_id") or "")
    ):
        raise HTTPException(status_code=403, detail="Panggilan admin tidak mendukung penggabungan grup aplikasi utama.")

    active_ids = dedupe_ids([*(row.get("participant_ids") or []), uid])
    base_calls, ringing_uids = split_source_tokens(row.get("source_session_ids"))
    next_ringing = [u for u in ringing_uids if u != uid]
    eff_media = "video" if str(row.get("media_type") or "").lower() == "video" else "voice"
    ok_lock, _ = set_user_group_call_lock(rt, uid, call_id=group_session_id, event_id=ticket_id, media_type=eff_media)
    if not ok_lock:
        release_call_locks(rt, uid)
        set_user_group_call_lock(rt, uid, call_id=group_session_id, event_id=ticket_id, media_type=eff_media)

    settings = get_settings()
    use_livekit = is_livekit_ready(settings)
    room_name = str(row.get("room_name") or normalize_livekit_room_name(f"commensys-ev-{group_session_id}"))
    updated = store.upsert_call_session(
        {
            **row,
            "room_name": room_name,
            "transport_mode": "livekit" if use_livekit else "p2p",
            "participant_ids": active_ids,
            "source_session_ids": encode_source_tokens(base_calls, next_ringing),
            "status": "active",
            "ended_at": None,
            "updated_at": now_iso(),
        }
    )
    roster = build_group_roster(active_ids, next_ringing)
    record_group_call_encounters(
        actor_id=uid,
        peer_ids=[p for p in active_ids if p != uid],
        event_id=ticket_id,
        source="call_answered",
    )
    ws_packets: list[dict[str, Any]] = []
    for peer in dedupe_ids([*active_ids, *next_ringing]):
        if peer == uid:
            continue
        pkt = build_citizen_signal_packet(
            call_id=group_session_id,
            event_id=ticket_id,
            from_actor=actor,
            to_user_id=peer,
            signal_type="group_roster",
            media_type=eff_media,
            ticket=ticket,
            payload={
                "groupMode": "event_group",
                "groupSessionId": group_session_id,
                "roomName": room_name,
                "mediaType": eff_media,
                "initiatorId": str(row.get("initiator_id") or ""),
                "event": "member_joined",
                "joinedUserId": uid,
                "roster": roster,
            },
        )
        enqueue_call_signal(rt, peer, pkt)
        ws_packets.append(pkt)
    user_lk = mint_optional_event_livekit(settings, use_livekit=use_livekit, room_name=room_name, uid=uid)
    return {
        "ok": True,
        "groupSessionId": group_session_id,
        "roomName": room_name,
        "mediaType": eff_media,
        "transportMode": "livekit" if use_livekit else "p2p",
        "initiatorId": str(row.get("initiator_id") or ""),
        "roster": roster,
        "livekit": user_lk,
        "session": updated,
    }, ws_packets


def leave_event_group_call(
    rt: Any,
    *,
    ticket: Mapping[str, Any] | None,
    ticket_id: str,
    actor: Mapping[str, Any],
    group_session_id: str,
    reason: str = "left",
) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    """Leave or reject an event group call: keep call alive as long as >= 2 members remain."""
    store = get_call_session_store(rt)
    if store is None:
        raise HTTPException(status_code=503, detail="Call session store is unavailable.")
    uid = str(actor.get("id") or "").strip()
    row = store.get_call_session(group_session_id)
    release_call_locks(rt, uid, call_id=group_session_id)
    if row is None or str(row.get("status") or "") == "ended":
        return {"ok": True, "groupEnded": True, "remainingCount": 0, "roster": []}, []

    base_calls, ringing_uids = split_source_tokens(row.get("source_session_ids"))
    for cid in base_calls:
        release_call_locks(rt, uid, call_id=cid)
    rem_active = [u for u in (row.get("participant_ids") or []) if str(u).strip() and u != uid]
    rem_ringing = [u for u in ringing_uids if u != uid]
    if reason == "reject":
        record_group_call_encounters(
            actor_id=uid,
            peer_ids=[str(row.get("initiator_id") or "")],
            event_id=ticket_id,
            source="call_declined",
        )
    eff_media = "video" if str(row.get("media_type") or "").lower() == "video" else "voice"
    room_name = str(row.get("room_name") or "")
    now = now_iso()
    ticket_meta = ticket or {"id": ticket_id, "title": "Event Commensys", "category": "komunitas"}
    keep_alive = len(rem_active) >= 2 or (len(rem_active) == 1 and len(rem_ringing) >= 1)
    ws_packets: list[dict[str, Any]] = []

    if keep_alive:
        store.upsert_call_session(
            {
                **row,
                "participant_ids": rem_active,
                "source_session_ids": encode_source_tokens(base_calls, rem_ringing),
                "status": "active",
                "updated_at": now,
            }
        )
        roster = build_group_roster(rem_active, rem_ringing)
        leave_payload = {
            "groupMode": "event_group",
            "groupSessionId": group_session_id,
            "roomName": room_name,
            "mediaType": eff_media,
            "initiatorId": str(row.get("initiator_id") or ""),
            "event": "member_left",
            "leftUserId": uid,
            "reason": reason,
            "roster": roster,
        }
        for peer in dedupe_ids([*rem_active, *rem_ringing]):
            pkt = build_citizen_signal_packet(
                call_id=group_session_id,
                event_id=ticket_id,
                from_actor=actor,
                to_user_id=peer,
                signal_type="group_roster",
                media_type=eff_media,
                ticket=ticket_meta,
                payload=leave_payload,
            )
            enqueue_call_signal(rt, peer, pkt)
            ws_packets.append(pkt)
        return {
            "ok": True,
            "groupEnded": False,
            "remainingCount": len(rem_active),
            "ringingCount": len(rem_ringing),
            "roster": roster,
        }, ws_packets

    store.upsert_call_session(
        {
            **row,
            "participant_ids": rem_active,
            "source_session_ids": encode_source_tokens(base_calls, []),
            "status": "ended",
            "ended_at": now,
            "updated_at": now,
        }
    )
    ws_packets = emit_event_group_end_packets(
        rt,
        rem_active=rem_active,
        group_session_id=group_session_id,
        base_calls=base_calls,
        ticket_id=ticket_id,
        actor=actor,
        eff_media=eff_media,
        ticket_meta=ticket_meta,
        release_fn=release_call_locks,
    )
    return {"ok": True, "groupEnded": True, "remainingCount": len(rem_active), "roster": []}, ws_packets
