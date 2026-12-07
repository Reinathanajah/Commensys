"""WebRTC ICE config, event-scoped call signal dispatch, and block-cleanup helpers."""

from __future__ import annotations

import json
import logging
import re
import time
from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException

from backend.app import security
from backend.app.audit.hash_chain import with_ticket_forensics
from backend.app.auth import service as auth_service
from backend.app.cache.transport import RedisTransportError
from backend.app.incident_workflow import audit_entry
from backend.app.persistence.storage import StateStorageError
from backend.app.schema_models import CallSignalRequest
from backend.app.security_guard.avatar_security import resolve_default_avatar_color

from .call_block_and_encounter import (
    build_shadow_drop_response,
    is_call_blocked_by_actor,
    is_shadow_blocked_by_target,
    record_call_interaction_encounter,
)
from .participants import assert_event_call_participants
from .session_service import record_signal_session_transition
from .signal_locks import (
    acquire_call_pair_lock,
    claim_signal_nonce,
    clear_call_signals,
    enqueue_call_signal,
    get_call_lock,
    refresh_call_locks,
    release_call_locks,
)

MAX_SIGNAL_PAYLOAD_BYTES = 24_000
_DEFAULT_STUN = ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"]
_LOGGER = logging.getLogger("commencys.calls.dispatch")


def _split_urls(raw: str) -> list[str]:
    return [part.strip() for part in re.split(r"[\s,]+", str(raw or "")) if part.strip()]


def build_webrtc_ice_config(settings: Any) -> dict[str, Any]:
    """Return normalized RTCPeerConnection iceServers without leaking empty credentials."""
    servers: list[dict[str, Any]] = []
    stun_urls = _split_urls(getattr(settings, "webrtc_stun_urls", ""))
    if stun_urls:
        servers.append({"urls": stun_urls if len(stun_urls) > 1 else stun_urls[0]})
    turn_urls = _split_urls(getattr(settings, "webrtc_turn_urls", ""))
    if turn_urls:
        entry: dict[str, Any] = {"urls": turn_urls if len(turn_urls) > 1 else turn_urls[0]}
        username = str(getattr(settings, "webrtc_turn_username", "") or "").strip()
        secret_obj = getattr(settings, "webrtc_turn_credential", None)
        credential = (
            secret_obj.get_secret_value().strip()
            if secret_obj is not None and hasattr(secret_obj, "get_secret_value")
            else str(secret_obj or "").strip()
        )
        if username:
            entry["username"] = username
        if credential:
            entry["credential"] = credential
        servers.append(entry)
    if not servers:
        servers.append({"urls": _DEFAULT_STUN})
    return {"iceServers": servers}


def _apply_signal_lock_policy(
    rt: Any,
    *,
    req: Any,
    caller_id: str,
    target_id: str,
    ticket_id: str,
    is_admin_actor: bool,
    target_is_admin: bool,
) -> bool:
    if req.signal_type == "offer":
        if not is_admin_actor and target_is_admin:
            raise HTTPException(
                status_code=403,
                detail="Pengguna aplikasi utama tidak dapat menelepon atau menambahkan admin.",
            )
        if not is_admin_actor:
            caller_lock = get_call_lock(rt, caller_id)
            if caller_lock and str(caller_lock.get("call_id") or "") != req.call_id:
                raise HTTPException(
                    status_code=409,
                    detail="Anda sudah berada dalam panggilan aktif. Akhiri panggilan sebelumnya terlebih dahulu.",
                )
        ok, conflict = acquire_call_pair_lock(
            rt,
            caller_id,
            target_id,
            call_id=req.call_id,
            event_id=ticket_id,
            media_type=req.media_type,
            caller_multi_line=is_admin_actor,
            callee_multi_line=target_is_admin,
        )
        if not ok:
            conflict_uid = str((conflict or {}).get("user_id") or "")
            if conflict_uid == target_id and (is_admin_actor or conflict_uid != caller_id):
                return True
            raise HTTPException(status_code=409, detail="Participant is currently in another call.")
    elif req.signal_type == "answer":
        acquire_call_pair_lock(
            rt,
            caller_id,
            target_id,
            call_id=req.call_id,
            event_id=ticket_id,
            media_type=req.media_type,
            caller_multi_line=is_admin_actor,
            callee_multi_line=target_is_admin,
        )
    elif req.signal_type in {"hangup", "reject"}:
        release_call_locks(rt, caller_id, target_id, call_id=req.call_id)
    elif req.signal_type != "busy":
        refresh_call_locks(rt, caller_id, target_id, call_id=req.call_id)
    return False


async def dispatch_call_signal(
    rt: Any,
    *,
    ticket_id: str,
    target_user_id: str,
    caller: Mapping[str, Any],
    raw_body: dict[str, Any] | None,
) -> dict[str, Any]:
    caller_id = str(caller.get("id") or "").strip()
    target_id = str(target_user_id or "").strip()
    if not caller_id or not target_id or caller_id == target_id:
        raise HTTPException(status_code=400, detail="Cannot initiate an in-app call with yourself.")

    from fastapi.concurrency import run_in_threadpool

    caller_role = str(caller.get("role") or "").strip().lower()
    is_admin_actor = caller_role == "admin" or caller_id.startswith("usr_adm")
    req = rt.validate(CallSignalRequest, raw_body)
    if (
        len(json.dumps(req.payload or {}, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))
        > MAX_SIGNAL_PAYLOAD_BYTES
    ):
        raise HTTPException(status_code=422, detail="Call signal payload exceeds 24 KB limit.")

    def _prepare_and_enqueue() -> tuple[dict[str, Any], dict[str, Any] | None, list[dict[str, Any]]]:
        target_rec = auth_service.auth_service.get_user(target_id) or {}
        target_is_admin = target_id.startswith("usr_adm") or str(target_rec.get("role") or "").lower() == "admin"
        admin_involved = is_admin_actor or target_is_admin
        ticket = rt.get_incident(ticket_id)
        if ticket is None and admin_involved:
            from backend.app.moderation.moderation_service import moderation_service as _mod_svc

            if _mod_svc.get_report(ticket_id) is not None or ticket_id in {"SYSTEM-MODERATION", "SYSTEM-DIRECTORY"}:
                ticket = {
                    "id": ticket_id,
                    "title": "Panggilan Admin Commensys" if ticket_id == "SYSTEM-DIRECTORY" else f"Laporan {ticket_id}",
                    "category": "komunitas" if ticket_id == "SYSTEM-DIRECTORY" else "moderasi",
                    "status": "broadcast",
                }
        if ticket is None:
            raise HTTPException(status_code=404, detail="Event not found.")
        assert_event_call_participants(ticket, caller_id=caller_id, target_user_id=target_id, caller_role=caller_role)
        if not claim_signal_nonce(caller_id, req.nonce):
            raise HTTPException(status_code=409, detail="Duplicate call signal nonce.")
        if is_call_blocked_by_actor(caller_id, target_id, ticket_id):
            raise HTTPException(status_code=403, detail="Unblock this user before placing an in-app call.")
        if is_shadow_blocked_by_target(caller_id, target_id, ticket_id):
            return (
                {},
                build_shadow_drop_response(
                    rt, caller_id=caller_id, target_id=target_id, call_id=req.call_id, signal_type=req.signal_type
                ),
                [],
            )
        in_another_call = _apply_signal_lock_policy(
            rt,
            req=req,
            caller_id=caller_id,
            target_id=target_id,
            ticket_id=ticket_id,
            is_admin_actor=is_admin_actor,
            target_is_admin=target_is_admin,
        )
        caller_rec = auth_service.auth_service.get_user(caller_id) or caller
        is_adm = (
            caller_role == "admin"
            or caller_id.startswith("usr_adm")
            or str(caller_rec.get("role") or "").lower() == "admin"
        )
        packet: dict[str, Any] = {
            "call_id": req.call_id,
            "event_id": ticket_id,
            "from_user_id": caller_id,
            "to_user_id": target_id,
            "signal_type": req.signal_type,
            "media_type": req.media_type,
            "payload": req.payload,
            "created_at_ms": int(time.time() * 1000),
            "caller_name": "Commenmin"
            if is_adm
            else str(caller_rec.get("display_name") or caller_rec.get("username") or "Commensys User").strip(),
            "caller_avatar_data": "asset:logo_gambar" if is_adm else caller_rec.get("avatar_data"),
            "caller_avatar_color": "#0B1E3D"
            if is_adm
            else (caller_rec.get("avatar_color") or resolve_default_avatar_color(caller_rec)),
            "event_title": str(ticket.get("title") or ticket.get("category") or "Event"),
            "event_category": str(ticket.get("category") or "komunitas"),
            "call_waiting": in_another_call,
        }
        if is_adm and req.signal_type == "offer" and hasattr(rt, "record_audit"):
            try:
                trec = auth_service.auth_service.get_user(target_id) or {}
                tname = str(
                    trec.get("display_name") or trec.get("username") or ticket.get("reporter_name") or target_id
                )
                detail = with_ticket_forensics(
                    ticket,
                    {
                        "intent": "call",
                        "media_type": req.media_type,
                        "target_user_id": target_id,
                        "target_display_name": tname,
                    },
                )
                rt.record_audit(
                    audit_entry(ticket_id, security.actor_audit_ref(caller), "admin_call_user", detail=detail)
                )
            except (StateStorageError, KeyError, RuntimeError, ValueError) as exc:
                _LOGGER.warning("Call offer audit log warning (%s): %s", ticket_id, type(exc).__name__)
        enqueue_call_signal(rt, target_id, packet)
        record_call_interaction_encounter(
            sender_id=caller_id,
            recipient_id=target_id,
            event_id=ticket_id,
            signal_type=req.signal_type,
            is_admin_involved=admin_involved,
        )
        follow_ups: list[dict[str, Any]] = []
        try:
            _, follow_ups = record_signal_session_transition(
                rt,
                call_id=req.call_id,
                event_id=ticket_id,
                caller_id=caller_id,
                target_id=target_id,
                signal_type=req.signal_type,
                media_type=req.media_type,
                payload=req.payload,
            )
        except (StateStorageError, KeyError, RuntimeError, ValueError) as exc:
            _LOGGER.warning("Call session persistence warning (%s): %s", req.call_id, type(exc).__name__)
        return packet, None, follow_ups

    packet, early, follow_ups = await run_in_threadpool(_prepare_and_enqueue)
    if early is not None:
        return early
    for ws_pkt in (packet, *follow_ups):
        try:
            await rt.broadcaster.send({"type": "call.signal", "target_user_id": ws_pkt["to_user_id"], "packet": ws_pkt})
        except (RedisTransportError, StateStorageError, RuntimeError, OSError, TimeoutError, ValueError) as exc:
            _LOGGER.warning("Call signal WS fanout warning (%s): %s", ticket_id, type(exc).__name__)
    resp: dict[str, Any] = {
        "ok": True,
        "delivered": True,
        "callId": req.call_id,
        "createdAtMs": packet["created_at_ms"],
    }
    if packet.get("call_waiting"):
        resp["inAnotherCall"] = True
        resp["callWaiting"] = True
        resp["busyReason"] = "in_another_call"
    return resp


async def cleanup_ties_on_block(rt: Any, *, blocker_id: str, blocked_id: str, event_id: str | None = None) -> None:
    """Release active P2P call locks and queued signals between blocker and blocked without removing events."""
    from fastapi.concurrency import run_in_threadpool

    a, b = str(blocker_id or "").strip(), str(blocked_id or "").strip()
    if not a or not b or a == b:
        return

    def _clear_locks_and_signals() -> None:
        for owner, peer in ((a, b), (b, a)):
            lock = get_call_lock(rt, owner)
            if not lock or str(lock.get("peer_user_id") or "") != peer:
                continue
            if event_id and str(lock.get("event_id") or "") != event_id:
                continue
            release_call_locks(rt, owner, peer, call_id=str(lock.get("call_id") or "") or None)
        clear_call_signals(rt, a, from_user_id=b)
        clear_call_signals(rt, b, from_user_id=a)

    await run_in_threadpool(_clear_locks_and_signals)
