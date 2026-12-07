"""Lego group split & dissolution persistence helper."""

from __future__ import annotations

from collections.abc import Mapping
from typing import Any

from fastapi import HTTPException

from backend.app.incident_workflow import now_iso

from .session_service import build_peer_signal_packet, dedupe_ids, get_call_session_store
from .signal_locks import enqueue_call_signal


def make_call_session_record(
    *,
    sid: str,
    incident_id: str,
    initiator_id: str,
    participants: list[str],
    media_type: str,
    status: str,
    now: str,
    started_at: str | None = None,
    transport_mode: str = "p2p",
    room_name: str | None = None,
    merged_into: str | None = None,
    sources: list[str] | None = None,
    ended_at: str | None = None,
) -> dict[str, Any]:
    return {
        "id": sid,
        "incident_id": incident_id or "SYSTEM-DIRECTORY",
        "room_name": room_name,
        "transport_mode": transport_mode,
        "media_type": media_type,
        "status": status,
        "initiator_id": initiator_id,
        "participant_ids": participants,
        "merged_into_session_id": merged_into,
        "source_session_ids": sources or [],
        "started_at": started_at or now,
        "ended_at": ended_at,
        "updated_at": now,
    }


def _dissolve_group_remainder(
    rt: Any,
    store: Any,
    *,
    merged: dict[str, Any],
    admin_id: str,
    rem_sources: list[str],
    rem_participants: list[str],
    was_livekit: bool,
    now: str,
) -> tuple[dict[str, Any], dict[str, Any] | None, dict[str, Any] | None]:
    updated_group = store.upsert_call_session(
        {
            **merged,
            "participant_ids": rem_participants,
            "source_session_ids": rem_sources,
            "status": "ended",
            "ended_at": now,
            "updated_at": now,
        }
    )
    if not rem_sources:
        return updated_group, None, None
    last_id = rem_sources[0]
    last_row = store.get_call_session(last_id)
    last_peer = next((u for u in rem_participants if u != admin_id), "")
    restored_media = str(merged.get("media_type") or (last_row or {}).get("media_type") or "voice").strip().lower()
    restored = store.upsert_call_session(
        make_call_session_record(
            sid=last_id,
            incident_id=str((last_row or {}).get("incident_id") or merged.get("incident_id") or "SYSTEM-DIRECTORY"),
            initiator_id=str((last_row or {}).get("initiator_id") or admin_id),
            participants=dedupe_ids([admin_id, last_peer]),
            media_type="video" if restored_media == "video" else "voice",
            status="active",
            now=now,
            started_at=(last_row or {}).get("started_at"),
        )
    )
    leave_pkt: dict[str, Any] | None = None
    if was_livekit and last_peer:
        leave_pkt = build_peer_signal_packet(
            call_id=last_id,
            event_id=str(restored["incident_id"]),
            admin_id=admin_id,
            target_user_id=last_peer,
            signal_type="livekit_leave",
            media_type=str(restored["media_type"]),
            payload={"sessionId": last_id, "previousRoomName": merged.get("room_name")},
        )
        enqueue_call_signal(rt, last_peer, leave_pkt)
    return updated_group, restored, leave_pkt


def split_call_session_from_group(
    rt: Any,
    *,
    actor: Mapping[str, Any],
    merged_session_id: str,
    detached_call_id: str,
    detached_user_id: str,
    media_type: str | None = None,
    remaining_call_ids: list[str] | None = None,
) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    """Detach one call from a merged Lego group in DB and emit livekit_leave handovers."""
    store = get_call_session_store(rt)
    if store is None:
        raise HTTPException(status_code=503, detail="Call session store is unavailable.")
    admin_id = str(actor.get("id") or "").strip()
    now = now_iso()
    merged = store.get_call_session(merged_session_id)
    prev_detached = store.get_call_session(detached_call_id)
    raw_detached = (
        str(media_type or (merged or {}).get("media_type") or (prev_detached or {}).get("media_type") or "voice")
        .strip()
        .lower()
    )
    detached_media = "video" if raw_detached == "video" else "voice"
    detached_inc = str(
        (prev_detached or {}).get("incident_id") or (merged or {}).get("incident_id") or "SYSTEM-DIRECTORY"
    )

    detached_row = store.upsert_call_session(
        make_call_session_record(
            sid=detached_call_id,
            incident_id=detached_inc,
            initiator_id=str((prev_detached or {}).get("initiator_id") or admin_id),
            participants=dedupe_ids([admin_id, detached_user_id]),
            media_type=detached_media,
            status="active",
            now=now,
            started_at=(prev_detached or {}).get("started_at"),
        )
    )

    leave_packets: list[dict[str, Any]] = []
    was_livekit = bool(merged and merged.get("transport_mode") == "livekit")
    if was_livekit and detached_user_id:
        pkt = build_peer_signal_packet(
            call_id=detached_call_id,
            event_id=detached_inc,
            admin_id=admin_id,
            target_user_id=detached_user_id,
            signal_type="livekit_leave",
            media_type=detached_media,
            payload={"sessionId": detached_call_id, "previousRoomName": merged.get("room_name") if merged else None},
        )
        enqueue_call_signal(rt, detached_user_id, pkt)
        leave_packets.append(pkt)

    updated_group: dict[str, Any] | None = None
    dissolved_remaining: dict[str, Any] | None = None
    if merged is not None:
        source_pool = remaining_call_ids if remaining_call_ids is not None else (merged.get("source_session_ids") or [])
        rem_sources = dedupe_ids([cid for cid in source_pool if cid != detached_call_id])
        rem_participants = [uid for uid in (merged.get("participant_ids") or []) if uid != detached_user_id]
        if len(rem_sources) <= 1 or len(rem_participants) < 3:
            updated_group, dissolved_remaining, rem_pkt = _dissolve_group_remainder(
                rt,
                store,
                merged=merged,
                admin_id=admin_id,
                rem_sources=rem_sources,
                rem_participants=rem_participants,
                was_livekit=was_livekit,
                now=now,
            )
            if rem_pkt is not None:
                leave_packets.append(rem_pkt)
        else:
            updated_group = store.upsert_call_session(
                {
                    **merged,
                    "participant_ids": rem_participants,
                    "source_session_ids": rem_sources,
                    "status": "active",
                    "updated_at": now,
                }
            )

    return {
        "ok": True,
        "detachedSession": detached_row,
        "groupSession": updated_group,
        "restoredStandaloneSession": dissolved_remaining,
    }, leave_packets
