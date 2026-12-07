"""Authoritative call session lifecycle persistence for signals and media upgrades."""

from __future__ import annotations

import time
from collections.abc import Mapping
from typing import Any

from fastapi import HTTPException

from backend.app.auth import service as auth_service
from backend.app.incident_workflow import now_iso
from backend.app.persistence.storage import StateStorageError

from .signal_locks import enqueue_call_signal


def get_call_session_store(rt: Any) -> Any | None:
    try:
        store = rt.ensure_store() if callable(getattr(rt, "ensure_store", None)) else getattr(rt, "state_store", None)
    except (StateStorageError, RuntimeError):
        return None
    return store if store is not None and callable(getattr(store, "upsert_call_session", None)) else None


def dedupe_ids(values: list[str]) -> list[str]:
    out: list[str] = []
    for raw in values:
        val = str(raw or "").strip()
        if val and val not in out:
            out.append(val)
    return out


def effective_media(*candidates: str | None) -> str:
    return "video" if any(str(c or "").strip().lower() == "video" for c in candidates) else "voice"


def actor_display_name(user_id: str, fallback: str = "Commensys User") -> str:
    rec = auth_service.auth_service.get_user(user_id) or {}
    role = str(rec.get("role") or "").lower()
    if role == "admin" or user_id.startswith("usr_adm"):
        return "Commenmin"
    return str(rec.get("display_name") or rec.get("username") or fallback).strip() or fallback


def build_peer_signal_packet(
    *,
    call_id: str,
    event_id: str,
    admin_id: str,
    target_user_id: str,
    signal_type: str,
    media_type: str,
    payload: dict[str, Any],
) -> dict[str, Any]:
    return {
        "call_id": call_id,
        "event_id": event_id or "SYSTEM-DIRECTORY",
        "from_user_id": admin_id,
        "to_user_id": target_user_id,
        "signal_type": signal_type,
        "media_type": media_type,
        "payload": payload,
        "created_at_ms": int(time.time() * 1000),
        "caller_name": "Commenmin",
        "caller_avatar_data": "asset:logo_gambar",
        "caller_avatar_color": "#0B1E3D",
        "event_title": "Grup Panggilan Commenmin",
        "event_category": "komunitas",
    }


def _sync_merged_parent_on_member_end(
    rt: Any,
    store: Any,
    *,
    parent_id: str,
    ended_call_id: str,
    ended_participants: list[str],
    now: str,
) -> list[dict[str, Any]]:
    parent = store.get_call_session(parent_id)
    if parent is None or parent.get("status") == "ended":
        return []
    admin_id = str(parent.get("initiator_id") or "").strip()
    source_ids = [str(s) for s in (parent.get("source_session_ids") or []) if str(s).strip()]
    active_sources: list[dict[str, Any]] = []
    for sid in source_ids:
        if sid == ended_call_id:
            continue
        srow = store.get_call_session(sid)
        if srow is not None and str(srow.get("status") or "") != "ended":
            active_sources.append(srow)
    ended_peers = {u for u in ended_participants if u and u != admin_id}
    rem_participants = [u for u in (parent.get("participant_ids") or []) if u not in ended_peers]
    rem_source_ids = [str(r["id"]) for r in active_sources]
    leave_packets: list[dict[str, Any]] = []
    if len(active_sources) <= 1:
        store.upsert_call_session(
            {
                **parent,
                "participant_ids": rem_participants,
                "source_session_ids": rem_source_ids,
                "status": "ended",
                "ended_at": now,
                "updated_at": now,
            }
        )
        if len(active_sources) == 1:
            last_row = active_sources[0]
            last_peer = next((u for u in (last_row.get("participant_ids") or []) if u != admin_id), "")
            restored_media = "video" if parent.get("media_type") == "video" else "voice"
            store.upsert_call_session(
                {
                    **last_row,
                    "room_name": None,
                    "transport_mode": "p2p",
                    "media_type": restored_media,
                    "status": "active",
                    "merged_into_session_id": None,
                    "ended_at": None,
                    "updated_at": now,
                }
            )
            if parent.get("transport_mode") == "livekit" and last_peer:
                pkt = build_peer_signal_packet(
                    call_id=str(last_row["id"]),
                    event_id=str(last_row.get("incident_id") or parent.get("incident_id") or "SYSTEM-DIRECTORY"),
                    admin_id=admin_id,
                    target_user_id=last_peer,
                    signal_type="livekit_leave",
                    media_type=restored_media,
                    payload={"sessionId": str(last_row["id"]), "previousRoomName": parent.get("room_name")},
                )
                enqueue_call_signal(rt, last_peer, pkt)
                leave_packets.append(pkt)
        return leave_packets

    store.upsert_call_session(
        {
            **parent,
            "participant_ids": rem_participants,
            "source_session_ids": rem_source_ids,
            "updated_at": now,
        }
    )
    return leave_packets


def end_call_sessions_for_deleted_user(rt: Any, user_id: str) -> list[dict[str, Any]]:
    """Close active/ringing DB call sessions for a permanently deleted user and dissolve affected Lego groups."""
    store = get_call_session_store(rt)
    uid = str(user_id or "").strip()
    if store is None or not uid:
        return []
    now = now_iso()
    follow_ups: list[dict[str, Any]] = []
    rows = store.list_call_sessions(participant_id=uid, limit=50)
    for row in rows:
        if str(row.get("status") or "") == "ended" or row.get("source_session_ids"):
            continue
        store.upsert_call_session({**row, "status": "ended", "ended_at": now, "updated_at": now})
        parent_id = row.get("merged_into_session_id")
        if parent_id:
            follow_ups.extend(
                _sync_merged_parent_on_member_end(
                    rt,
                    store,
                    parent_id=str(parent_id),
                    ended_call_id=str(row["id"]),
                    ended_participants=[uid],
                    now=now,
                )
            )
    for row in store.list_call_sessions(participant_id=uid, limit=50):
        if str(row.get("status") or "") == "ended" or not row.get("source_session_ids"):
            continue
        follow_ups.extend(
            _sync_merged_parent_on_member_end(
                rt,
                store,
                parent_id=str(row["id"]),
                ended_call_id="",
                ended_participants=[uid],
                now=now,
            )
        )
    return follow_ups


def record_signal_session_transition(
    rt: Any,
    *,
    call_id: str,
    event_id: str,
    caller_id: str,
    target_id: str,
    signal_type: str,
    media_type: str,
    payload: Mapping[str, Any] | None = None,
) -> tuple[dict[str, Any] | None, list[dict[str, Any]]]:
    """Persist call session state transitions (ringing, active, voice->video upgrade, ended)."""
    if signal_type in {"candidate", "busy", "ringing"}:
        return None, []
    store = get_call_session_store(rt)
    if store is None or not call_id:
        return None, []
    now = now_iso()
    existing = store.get_call_session(call_id)
    prev_media = existing.get("media_type") if existing else None
    upgraded_payload = (payload or {}).get("media_type") or (payload or {}).get("mediaType")
    cam_turned_on = signal_type == "cam_state" and (payload or {}).get("enabled") is True
    if signal_type == "media_mode":
        raw_mode = str(upgraded_payload or media_type or "").strip().lower()
        next_media = "video" if raw_mode == "video" else "voice"
    else:
        next_media = effective_media(
            prev_media,
            media_type,
            str(upgraded_payload or ""),
            "video" if cam_turned_on else None,
        )
    participants = dedupe_ids([*(existing["participant_ids"] if existing else []), caller_id, target_id])

    if signal_type == "offer":
        next_status, ended_at = "ringing", None
    elif signal_type in {"answer", "renegotiate_offer", "renegotiate_answer", "media_mode"}:
        next_status, ended_at = "active", None
    elif signal_type in {"hangup", "reject"}:
        next_status, ended_at = "ended", now
    else:
        next_status = str(existing["status"]) if existing else "active"
        ended_at = existing.get("ended_at") if existing else None

    row = store.upsert_call_session(
        {
            "id": call_id,
            "incident_id": str((existing or {}).get("incident_id") or event_id or "SYSTEM-DIRECTORY"),
            "room_name": (existing or {}).get("room_name"),
            "transport_mode": (existing or {}).get("transport_mode") or "p2p",
            "media_type": next_media,
            "status": next_status,
            "initiator_id": str((existing or {}).get("initiator_id") or caller_id),
            "participant_ids": participants,
            "merged_into_session_id": (existing or {}).get("merged_into_session_id"),
            "source_session_ids": (existing or {}).get("source_session_ids") or [],
            "started_at": (existing or {}).get("started_at") or now,
            "ended_at": ended_at,
            "updated_at": now,
        }
    )

    follow_ups: list[dict[str, Any]] = []
    merged_parent_id = (existing or {}).get("merged_into_session_id")
    if merged_parent_id and signal_type in {"hangup", "reject"}:
        follow_ups = _sync_merged_parent_on_member_end(
            rt,
            store,
            parent_id=str(merged_parent_id),
            ended_call_id=call_id,
            ended_participants=participants,
            now=now,
        )
    elif merged_parent_id and (signal_type == "media_mode" or next_media == "video"):
        parent = store.get_call_session(str(merged_parent_id))
        if parent and parent.get("media_type") != next_media:
            parent["media_type"] = next_media
            parent["updated_at"] = now
            store.upsert_call_session(parent)
    return row, follow_ups


def update_call_session_media_mode(rt: Any, *, session_id: str, media_type: str) -> dict[str, Any]:
    """Update persisted media_type on a call session, its merged parent, and member sources."""
    store = get_call_session_store(rt)
    if store is None:
        raise HTTPException(status_code=503, detail="Call session store is unavailable.")
    existing = store.get_call_session(session_id)
    if existing is None:
        raise HTTPException(status_code=404, detail="Call session not found.")
    now = now_iso()
    next_media = "video" if str(media_type).strip().lower() == "video" else "voice"
    updated = store.upsert_call_session({**existing, "media_type": next_media, "updated_at": now})
    parent_id = existing.get("merged_into_session_id")
    if parent_id:
        parent = store.get_call_session(str(parent_id))
        if parent is not None:
            store.upsert_call_session({**parent, "media_type": next_media, "updated_at": now})
    for src_id in existing.get("source_session_ids") or []:
        src = store.get_call_session(str(src_id))
        if src is not None and src.get("merged_into_session_id") == session_id:
            store.upsert_call_session({**src, "media_type": next_media, "updated_at": now})
    return {"ok": True, "session": updated}
