"""Lego multi-call DB session merge & LiveKit SFU room promotion (n >= 3 participants)."""

from __future__ import annotations

import re
from collections.abc import Mapping
from typing import Any

from fastapi import HTTPException

from backend.app.config import get_settings
from backend.app.incident_workflow import now_iso

from .group_split import make_call_session_record, split_call_session_from_group
from .livekit_tokens import is_livekit_ready, mint_livekit_participant_token, normalize_livekit_room_name
from .session_service import (
    actor_display_name,
    build_peer_signal_packet,
    dedupe_ids,
    get_call_session_store,
)
from .signal_locks import enqueue_call_signal

_ID_SAFE_RE = re.compile(r"[^a-zA-Z0-9_-]+")
__all__ = ["merge_call_sessions_for_group", "resolve_lego_merge_media_mode", "split_call_session_from_group"]


def _norm_mode(raw: Any) -> str:
    return "video" if str(raw or "").strip().lower() == "video" else "voice"


def resolve_lego_merge_media_mode(
    source_rows: list[dict[str, Any]],
    *,
    major_block_ids: list[str] | None = None,
    existing_merged: dict[str, Any] | None = None,
) -> tuple[str, dict[str, Any]]:
    """Resolve Lego merge media conflict: 1v1/tie conflict defaults to voice; major-block video majority wins."""
    by_id = {str(r.get("id") or ""): r for r in source_rows}
    existing_ids = [str(sid) for sid in ((existing_merged or {}).get("source_session_ids") or []) if str(sid) in by_id]
    existing_mode = _norm_mode((existing_merged or {}).get("media_type")) if existing_merged else None

    mode_by_id: dict[str, str] = {}
    for sid, row in by_id.items():
        if existing_mode and sid in existing_ids:
            mode_by_id[sid] = existing_mode
        else:
            mode_by_id[sid] = _norm_mode(row.get("media_type"))

    total_video = sum(1 for m in mode_by_id.values() if m == "video")
    total_voice = len(mode_by_id) - total_video
    if total_video == 0:
        return "voice", {"reason": "unanimous_voice", "videoCount": 0, "voiceCount": total_voice}
    if total_voice == 0:
        return "video", {"reason": "unanimous_video", "videoCount": total_video, "voiceCount": 0}

    clean_major = dedupe_ids([sid for sid in (major_block_ids or []) if sid in by_id])
    if len(clean_major) < 2 and len(existing_ids) >= 2:
        clean_major = existing_ids
    minor_count = len(by_id) - len(clean_major)
    if len(clean_major) >= 2 and len(clean_major) > minor_count:
        major_video = sum(1 for sid in clean_major if mode_by_id[sid] == "video")
        major_voice = len(clean_major) - major_video
        if major_video > major_voice:
            return "video", {
                "reason": "major_video_majority",
                "videoCount": total_video,
                "voiceCount": total_voice,
                "majorVideoCount": major_video,
                "majorVoiceCount": major_voice,
            }
        return "voice", {
            "reason": "major_voice_majority",
            "videoCount": total_video,
            "voiceCount": total_voice,
            "majorVideoCount": major_video,
            "majorVoiceCount": major_voice,
        }

    return "voice", {
        "reason": "conflict_default_voice",
        "videoCount": total_video,
        "voiceCount": total_voice,
    }


def _collect_merge_sources(
    store: Any,
    *,
    admin_id: str,
    clean_ids: list[str],
    existing_merged: dict[str, Any] | None,
    participants_hint: list[dict[str, Any]] | None,
    now: str,
) -> tuple[list[dict[str, Any]], list[str], str, dict[str, tuple[str, str]]]:
    hint_by_call = {
        str(p.get("callId") or p.get("call_id") or "").strip(): p
        for p in (participants_hint or [])
        if isinstance(p, dict)
    }
    source_rows: list[dict[str, Any]] = []
    all_participants: list[str] = [admin_id]
    incident_id = str((existing_merged or {}).get("incident_id") or "SYSTEM-DIRECTORY")
    peer_map: dict[str, tuple[str, str]] = {}

    for sid in clean_ids:
        row = store.get_call_session(sid)
        hint = hint_by_call.get(sid) or {}
        hint_uid = str(hint.get("userId") or hint.get("user_id") or "").strip()
        hint_inc = str(hint.get("incidentId") or hint.get("incident_id") or "SYSTEM-DIRECTORY").strip()
        hint_media = _norm_mode(hint.get("mediaType") or hint.get("media_type"))
        if row is None:
            row = store.upsert_call_session(
                make_call_session_record(
                    sid=sid,
                    incident_id=hint_inc,
                    initiator_id=admin_id,
                    participants=dedupe_ids([admin_id, hint_uid]),
                    media_type=hint_media,
                    status="active",
                    now=now,
                )
            )
        source_rows.append(row)
        if incident_id == "SYSTEM-DIRECTORY" and row.get("incident_id"):
            incident_id = str(row["incident_id"])
        for uid in row.get("participant_ids") or []:
            if uid and uid not in all_participants:
                all_participants.append(uid)
            if uid and uid != admin_id:
                peer_map[uid] = (sid, str(row.get("incident_id") or incident_id))
        if hint_uid and hint_uid != admin_id:
            if hint_uid not in all_participants:
                all_participants.append(hint_uid)
            peer_map.setdefault(hint_uid, (sid, hint_inc))

    return source_rows, all_participants, incident_id, peer_map


def _emit_group_peer_packets(
    rt: Any,
    *,
    settings: Any,
    use_livekit: bool,
    peer_map: dict[str, tuple[str, str]],
    room_name: str,
    merged_id: str,
    group_id: str,
    admin_id: str,
    merged_media: str,
    resolution: dict[str, Any],
    participant_count: int,
) -> list[dict[str, Any]]:
    packets: list[dict[str, Any]] = []
    for uid, (peer_call_id, peer_inc_id) in peer_map.items():
        if use_livekit:
            peer_lk = mint_livekit_participant_token(
                settings,
                room_name=room_name,
                identity=uid,
                display_name=actor_display_name(uid),
                role="participant",
            )
            pkt = build_peer_signal_packet(
                call_id=peer_call_id,
                event_id=peer_inc_id,
                admin_id=admin_id,
                target_user_id=uid,
                signal_type="livekit_join",
                media_type=merged_media,
                payload={
                    "roomName": room_name,
                    "url": peer_lk["url"],
                    "token": peer_lk["token"],
                    "identity": uid,
                    "sessionId": merged_id,
                    "groupId": group_id,
                    "mediaType": merged_media,
                    "autoEnableCamera": merged_media == "video",
                    "resolutionReason": resolution["reason"],
                    "participantCount": participant_count,
                },
            )
        else:
            pkt = build_peer_signal_packet(
                call_id=peer_call_id,
                event_id=peer_inc_id,
                admin_id=admin_id,
                target_user_id=uid,
                signal_type="media_mode",
                media_type=merged_media,
                payload={
                    "mediaType": merged_media,
                    "sessionId": merged_id,
                    "groupId": group_id,
                    "resolutionReason": resolution["reason"],
                },
            )
        enqueue_call_signal(rt, uid, pkt)
        packets.append(pkt)
    return packets


def merge_call_sessions_for_group(
    rt: Any,
    *,
    actor: Mapping[str, Any],
    group_id: str,
    session_ids: list[str],
    media_type: str | None = None,
    major_block_session_ids: list[str] | None = None,
    participants_hint: list[dict[str, Any]] | None = None,
) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    """Merge 2+ call sessions into one canonical DB session with conflict/majority media resolution & LiveKit SFU."""
    store = get_call_session_store(rt)
    if store is None:
        raise HTTPException(status_code=503, detail="Call session store is unavailable.")
    admin_id = str(actor.get("id") or "").strip()
    clean_ids = dedupe_ids(session_ids)
    if len(clean_ids) < 2:
        raise HTTPException(status_code=422, detail="At least 2 call sessions are required to merge.")

    safe_gid = _ID_SAFE_RE.sub("_", group_id).strip("_")[:48]
    merged_id = safe_gid if safe_gid.startswith("lego_") else f"lego_{safe_gid}"
    existing_merged = store.get_call_session(merged_id)
    now = now_iso()
    source_rows, all_participants, incident_id, peer_map = _collect_merge_sources(
        store,
        admin_id=admin_id,
        clean_ids=clean_ids,
        existing_merged=existing_merged,
        participants_hint=participants_hint,
        now=now,
    )
    merged_media, resolution = resolve_lego_merge_media_mode(
        source_rows,
        major_block_ids=major_block_session_ids,
        existing_merged=existing_merged,
    )
    if media_type is not None and resolution["reason"] in {"unanimous_voice", "unanimous_video"}:
        merged_media = _norm_mode(media_type)

    settings = get_settings()
    use_livekit = len(all_participants) >= 3 and is_livekit_ready(settings)
    transport_mode = "livekit" if use_livekit else "p2p"
    room_name = normalize_livekit_room_name(f"commensys-{merged_id}")
    all_sources = dedupe_ids([*((existing_merged or {}).get("source_session_ids") or []), *clean_ids])

    merged_row = store.upsert_call_session(
        make_call_session_record(
            sid=merged_id,
            incident_id=incident_id,
            initiator_id=admin_id,
            participants=all_participants,
            media_type=merged_media,
            status="active",
            now=now,
            started_at=(existing_merged or {}).get("started_at"),
            transport_mode=transport_mode,
            room_name=room_name,
            sources=all_sources,
        )
    )
    for src in source_rows:
        store.upsert_call_session(
            {
                **src,
                "room_name": room_name,
                "transport_mode": transport_mode,
                "media_type": merged_media,
                "status": "merged",
                "merged_into_session_id": merged_id,
                "ended_at": None,
                "updated_at": now,
            }
        )

    admin_lk = (
        mint_livekit_participant_token(
            settings,
            room_name=room_name,
            identity=admin_id,
            display_name="Commenmin",
            role="admin",
        )
        if use_livekit
        else {"configured": False, "url": "", "roomName": room_name, "token": "", "identity": admin_id}
    )
    peer_packets = _emit_group_peer_packets(
        rt,
        settings=settings,
        use_livekit=use_livekit,
        peer_map=peer_map,
        room_name=room_name,
        merged_id=merged_id,
        group_id=group_id,
        admin_id=admin_id,
        merged_media=merged_media,
        resolution=resolution,
        participant_count=len(all_participants),
    )

    return {
        "ok": True,
        "session": merged_row,
        "mergedFrom": clean_ids,
        "participantCount": len(all_participants),
        "mediaResolution": {"mode": merged_media, **resolution},
        "livekit": admin_lk,
    }, peer_packets
