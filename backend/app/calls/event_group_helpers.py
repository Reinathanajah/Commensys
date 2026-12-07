"""Pure validation, roster serialization, & LiveKit minting helpers for Main App event group calls."""

from __future__ import annotations

import time
from collections.abc import Mapping
from typing import Any

from fastapi import HTTPException

from backend.app.auth import service as auth_service
from backend.app.security_guard.avatar_security import resolve_default_avatar_color

from .livekit_tokens import mint_livekit_participant_token
from .participants import INACTIVE_CALL_EVENT_STATUSES, _is_admin_uid, resolve_event_participant_ids
from .session_service import dedupe_ids
from .signal_locks import enqueue_call_signal

RING_PREFIX = "ring:"


def user_profile_card(uid: str, *, state: str) -> dict[str, Any]:
    rec = auth_service.auth_service.get_user(uid) or {}
    name = str(rec.get("display_name") or rec.get("username") or "Relawan Event").strip() or "Relawan Event"
    color = rec.get("avatar_color") or resolve_default_avatar_color(rec or uid)
    return {
        "userId": uid,
        "displayName": name,
        "avatarData": rec.get("avatar_data"),
        "avatarColor": color,
        "state": state,
    }


def split_source_tokens(sources: list[str] | None) -> tuple[list[str], list[str]]:
    base_calls: list[str] = []
    ringing_uids: list[str] = []
    for raw in sources or []:
        tok = str(raw or "").strip()
        if not tok:
            continue
        if tok.startswith(RING_PREFIX):
            uid = tok[len(RING_PREFIX) :].strip()
            if uid and uid not in ringing_uids:
                ringing_uids.append(uid)
        elif tok not in base_calls:
            base_calls.append(tok)
    return base_calls, ringing_uids


def encode_source_tokens(base_calls: list[str], ringing_uids: list[str]) -> list[str]:
    clean_base = dedupe_ids(base_calls)
    clean_ring = [f"{RING_PREFIX}{u}" for u in dedupe_ids(ringing_uids)]
    return [*clean_base, *clean_ring]


def build_group_roster(
    active_ids: list[str],
    ringing_ids: list[str],
    *,
    busy_ids: set[str] | None = None,
) -> list[dict[str, Any]]:
    busy = busy_ids or set()
    roster: list[dict[str, Any]] = []
    seen: set[str] = set()
    for uid in active_ids:
        if not uid or uid in seen or _is_admin_uid(uid):
            continue
        seen.add(uid)
        roster.append(user_profile_card(uid, state="active"))
    for uid in ringing_ids:
        if not uid or uid in seen or _is_admin_uid(uid):
            continue
        seen.add(uid)
        roster.append(user_profile_card(uid, state="busy" if uid in busy else "ringing"))
    return roster


def build_citizen_signal_packet(
    *,
    call_id: str,
    event_id: str,
    from_actor: Mapping[str, Any],
    to_user_id: str,
    signal_type: str,
    media_type: str,
    ticket: Mapping[str, Any],
    payload: dict[str, Any],
    call_waiting: bool = False,
) -> dict[str, Any]:
    from_id = str(from_actor.get("id") or "").strip()
    rec = auth_service.auth_service.get_user(from_id) or from_actor
    name = str(rec.get("display_name") or rec.get("username") or "Peserta Event").strip() or "Peserta Event"
    color = rec.get("avatar_color") or resolve_default_avatar_color(rec or from_id)
    return {
        "call_id": call_id,
        "event_id": event_id,
        "from_user_id": from_id,
        "to_user_id": to_user_id,
        "signal_type": signal_type,
        "media_type": media_type,
        "payload": payload,
        "created_at_ms": int(time.time() * 1000),
        "caller_name": name,
        "caller_avatar_data": rec.get("avatar_data"),
        "caller_avatar_color": color,
        "event_title": str(ticket.get("title") or ticket.get("category") or "Event Commensys"),
        "event_category": str(ticket.get("category") or "komunitas"),
        "call_waiting": call_waiting,
    }


def assert_active_event_and_citizens(
    ticket: Mapping[str, Any],
    *,
    caller_id: str,
    caller_role: str,
    target_id: str | None = None,
) -> set[str]:
    if _is_admin_uid(caller_id, caller_role):
        raise HTTPException(status_code=403, detail="Admin tidak dapat menggunakan panggilan grup aplikasi utama.")
    if target_id is not None:
        if caller_id == target_id:
            raise HTTPException(status_code=400, detail="Tidak dapat menambahkan diri sendiri ke panggilan.")
        if _is_admin_uid(target_id):
            raise HTTPException(status_code=403, detail="Admin tidak dapat ditambahkan ke panggilan grup event.")
    status = str(ticket.get("status") or "").strip().lower()
    if status in INACTIVE_CALL_EVENT_STATUSES:
        raise HTTPException(status_code=409, detail="Panggilan grup hanya tersedia saat event aktif.")
    reporter_ref, active_volunteers = resolve_event_participant_ids(ticket)
    allowed = ({reporter_ref} if reporter_ref else set()) | set(active_volunteers)
    allowed = {u for u in allowed if u and not _is_admin_uid(u)}
    if caller_id not in allowed:
        raise HTTPException(
            status_code=403,
            detail="Hanya peserta terdaftar pada event aktif yang dapat mengelola panggilan grup.",
        )
    if target_id is not None and target_id not in allowed:
        raise HTTPException(
            status_code=403,
            detail="Hanya peserta yang terdaftar pada event aktif yang dapat ditambahkan.",
        )
    return allowed


def resolve_or_promote_group_session(
    store: Any,
    *,
    call_id: str,
    caller_id: str,
    media_type_hint: str | None,
) -> tuple[str, dict[str, Any] | None, list[str], list[str], list[str], str, str]:
    row = store.get_call_session(call_id)
    if row is not None and row.get("merged_into_session_id"):
        parent = store.get_call_session(str(row["merged_into_session_id"]))
        if parent is not None:
            row = parent
    if row is None:
        group_id = call_id if call_id.startswith("evgrp_") else f"evgrp_{call_id}"
        eff_media = "video" if str(media_type_hint or "").lower() == "video" else "voice"
        return group_id, None, [caller_id], [call_id], [], eff_media, caller_id

    participants_all = [str(u) for u in (row.get("participant_ids") or []) if str(u).strip()]
    initiator = str(row.get("initiator_id") or "")
    has_admin = _is_admin_uid(initiator) or any(_is_admin_uid(u) for u in participants_all)
    if has_admin or str(row["id"]).startswith("lego_"):
        raise HTTPException(
            status_code=403,
            detail="Panggilan dari admin atau sistem tidak dapat ditambahkan peserta lain.",
        )
    if str(row.get("status") or "") == "ended":
        raise HTTPException(status_code=409, detail="Sesi panggilan ini sudah berakhir.")
    if caller_id not in participants_all:
        raise HTTPException(status_code=403, detail="Anda bukan anggota aktif dari panggilan ini.")
    base_calls, ringing_uids = split_source_tokens(row.get("source_session_ids"))
    is_already_group = str(row["id"]).startswith("evgrp_")
    group_id = str(row["id"]) if is_already_group else f"evgrp_{row['id']}"
    if not is_already_group and str(row["id"]) not in base_calls:
        base_calls.append(str(row["id"]))
    eff_media = "video" if str(row.get("media_type") or "").lower() == "video" else "voice"
    return group_id, row, dedupe_ids(participants_all), base_calls, ringing_uids, eff_media, initiator or caller_id


def mint_optional_event_livekit(settings: Any, *, use_livekit: bool, room_name: str, uid: str) -> dict[str, Any]:
    if not use_livekit:
        return {"configured": False, "url": "", "roomName": room_name, "token": "", "identity": uid}
    rec = auth_service.auth_service.get_user(uid) or {}
    name = str(rec.get("display_name") or rec.get("username") or uid).strip()
    return mint_livekit_participant_token(
        settings,
        room_name=room_name,
        identity=uid,
        display_name=name,
        role="event_participant",
    )


def emit_event_group_add_packets(
    rt: Any,
    *,
    settings: Any,
    use_livekit: bool,
    actor: Mapping[str, Any],
    ticket: Mapping[str, Any],
    group_id: str,
    base_calls: list[str],
    active_ids: list[str],
    target_id: str,
    target_busy: bool,
    room_name: str,
    eff_media: str,
    initiator_id: str,
    roster: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    caller_id = str(actor.get("id") or "").strip()
    ticket_id = str(ticket.get("id") or "").strip()
    ws_packets: list[dict[str, Any]] = []
    for uid in active_ids:
        if uid == caller_id:
            continue
        sig_call_id = base_calls[0] if base_calls else group_id
        if use_livekit:
            lk_tok = mint_optional_event_livekit(settings, use_livekit=True, room_name=room_name, uid=uid)
            pkt = build_citizen_signal_packet(
                call_id=sig_call_id,
                event_id=ticket_id,
                from_actor=actor,
                to_user_id=uid,
                signal_type="livekit_join",
                media_type=eff_media,
                ticket=ticket,
                payload={
                    "groupMode": "event_group",
                    "groupSessionId": group_id,
                    "roomName": room_name,
                    "url": lk_tok["url"],
                    "token": lk_tok["token"],
                    "identity": uid,
                    "mediaType": eff_media,
                    "autoEnableCamera": eff_media == "video",
                    "initiatorId": initiator_id,
                    "roster": roster,
                    "addedUserId": target_id,
                    "inAnotherCall": target_busy,
                },
            )
        else:
            pkt = build_citizen_signal_packet(
                call_id=sig_call_id,
                event_id=ticket_id,
                from_actor=actor,
                to_user_id=uid,
                signal_type="group_roster",
                media_type=eff_media,
                ticket=ticket,
                payload={
                    "groupMode": "event_group",
                    "groupSessionId": group_id,
                    "roomName": room_name,
                    "mediaType": eff_media,
                    "initiatorId": initiator_id,
                    "event": "member_invited",
                    "addedUserId": target_id,
                    "inAnotherCall": target_busy,
                    "roster": roster,
                },
            )
        enqueue_call_signal(rt, uid, pkt)
        ws_packets.append(pkt)

    target_lk = mint_optional_event_livekit(settings, use_livekit=use_livekit, room_name=room_name, uid=target_id)
    invite_pkt = build_citizen_signal_packet(
        call_id=group_id,
        event_id=ticket_id,
        from_actor=actor,
        to_user_id=target_id,
        signal_type="offer",
        media_type=eff_media,
        ticket=ticket,
        call_waiting=target_busy,
        payload={
            "sdp": {"type": "offer", "sdp": "v=0\r\n"},
            "isEventGroup": True,
            "groupMode": "event_group",
            "groupSessionId": group_id,
            "roomName": room_name,
            "mediaType": eff_media,
            "initiatorId": initiator_id,
            "livekit": target_lk,
            "roster": roster,
        },
    )
    enqueue_call_signal(rt, target_id, invite_pkt)
    ws_packets.append(invite_pkt)
    return ws_packets


def emit_event_group_end_packets(
    rt: Any,
    *,
    rem_active: list[str],
    group_session_id: str,
    base_calls: list[str],
    ticket_id: str,
    actor: Mapping[str, Any],
    eff_media: str,
    ticket_meta: Mapping[str, Any],
    release_fn: Any,
) -> list[dict[str, Any]]:
    ws_packets: list[dict[str, Any]] = []
    for last_uid in rem_active:
        release_fn(rt, last_uid, call_id=group_session_id)
        for cid in base_calls:
            release_fn(rt, last_uid, call_id=cid)
        end_pkt = build_citizen_signal_packet(
            call_id=group_session_id,
            event_id=ticket_id,
            from_actor=actor,
            to_user_id=last_uid,
            signal_type="hangup",
            media_type=eff_media,
            ticket=ticket_meta,
            payload={"groupSessionId": group_session_id, "reason": "group_ended_last_member"},
        )
        enqueue_call_signal(rt, last_uid, end_pkt)
        ws_packets.append(end_pkt)
    return ws_packets
