"""Unified SOS & regular incident creation helper preserving atomic rollback."""

from __future__ import annotations

import time
from typing import Any
from collections.abc import Mapping

from fastapi import BackgroundTasks, HTTPException
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import JSONResponse

from ... import media_service, security
from ...audit import with_ticket_forensics
from ...incident_workflow import (
    DEFAULT_URGENCY,
    SOS_CATEGORY,
    SOS_SEVERITY,
    SOS_TITLE,
    SOS_URGENCY,
    URGENCY_SOURCE_REPORTER,
    URGENCY_SOURCE_SOS,
    audit_entry,
    base_ticket,
    new_ticket_id,
    public_view,
    request_hash,
)
from ...media.incident_media import persist_incident_media
from ...presence import coordinates
from ...realtime.redis_fanout import is_remote_pubsub_enabled
from ...realtime.ws_alerts import can_reach_cluster_subscribers
from ...routing.geocoder import normalize_ticket_location_sync, verify_location_token
from ...schemas import EventIntakeRequest, SosRequest
from ...security import UNVERIFIED_REPORTER_REF
from ...workflow import idempotency_guard, lifecycle_events
from ..user_relations_router import annotate_ticket_time_view, resolve_and_sync_request_tz
from .lifecycle_ops import mark_broadcast


def _replay_json_response(
    replay: dict[str, Any],
    *,
    effective_sos: bool,
    started: float,
    budget_s: float,
    actor: Mapping[str, Any] | None,
    tz_offset: int,
) -> JSONResponse:
    if effective_sos:
        return sos_response(
            replay,
            200,
            started,
            budget_s=budget_s,
            actor=actor,
            headers={"Idempotency-Replayed": "true"},
            tz_offset=tz_offset,
        )
    return JSONResponse(
        status_code=200,
        content=annotate_ticket_time_view(coordinates.present(public_view(replay), actor), tz_offset),
        headers={"Idempotency-Replayed": "true"},
    )


def sos_response(
    ticket: dict[str, Any],
    status_code: int,
    started: float,
    *,
    budget_s: float,
    actor: Mapping[str, Any] | None = None,
    headers: dict[str, str] | None = None,
    tz_offset: int = 420,
) -> JSONResponse:
    response_headers = {
        "X-Process-Time-Ms": f"{(time.perf_counter() - started) * 1000:.3f}",
        "X-SOS-Budget-S": f"{budget_s:.1f}",
        **(headers or {}),
    }
    return JSONResponse(
        status_code=status_code,
        content=annotate_ticket_time_view(coordinates.present(public_view(ticket), actor), tz_offset),
        headers=response_headers,
    )


async def _emit_creation_frames(rt: Any, ticket: dict[str, Any], *, is_sos: bool) -> None:
    initial_type = "incident.sos" if is_sos else "incident.created"
    await rt.broadcaster.send(lifecycle_events.build_lifecycle_frame(initial_type, ticket, stage="acknowledged"))
    if await can_reach_cluster_subscribers(rt, pubsub_enabled=is_remote_pubsub_enabled()) and await mark_broadcast(
        ticket, commit_fn=rt.commit_incident, record_audit=rt.record_audit
    ):
        await rt.broadcaster.send(
            lifecycle_events.build_lifecycle_frame("incident.broadcast", ticket, stage="broadcast")
        )


async def create_or_replay_ticket(
    rt: Any,
    *,
    is_sos: bool,
    background_tasks: BackgroundTasks,
    body: dict[str, Any] | None,
    idempotency_key: str | None,
    authorization: str | None,
    header_tz_offset: str | None = None,
) -> JSONResponse:
    started = time.perf_counter()

    def _prep() -> tuple[Mapping[str, Any] | None, Any, int, str, str]:
        rt.ensure_store()
        actor = security.resolve_actor(authorization)
        payload = rt.validate(SosRequest if is_sos else EventIntakeRequest, body)
        tz_off, tz_name = resolve_and_sync_request_tz(
            actor, explicit_tz=payload.tz_offset_minutes, header_tz=header_tz_offset, tz_name=payload.tz_name or ""
        )
        fp = request_hash({"channel": "sos" if is_sos else payload.channel, **payload.model_dump()})
        return actor, payload, tz_off, tz_name, fp

    actor, payload, tz_offset, tz_name, fingerprint = await run_in_threadpool(_prep)
    effective_sos = bool(is_sos or payload.channel == "sos" or payload.quick_sos)
    resolved_category = (payload.category or SOS_CATEGORY) if effective_sos else payload.category
    resolved_severity = (
        (payload.severity if "severity" in payload.model_fields_set else SOS_SEVERITY)
        if effective_sos
        else payload.severity
    )
    effective_display = payload.reporter_name or (
        str(actor.get("display_name") or actor.get("username") or "") if actor else ""
    )
    normalized_key = idempotency_key.strip() if isinstance(idempotency_key, str) and idempotency_key.strip() else None
    store = rt.store_map if rt.store_map is not None else {}
    idemp_cache = rt.sos_idempotency if rt.sos_idempotency is not None else {}
    pending_locks = rt.sos_pending if rt.sos_pending is not None else {}
    ticket_id, replay = await idempotency_guard.reserve_idempotency_key(
        cache=idemp_cache,
        pending_locks=pending_locks,
        store=store,
        idempotency_key=normalized_key,
        fingerprint=fingerprint,
        ticket_id_factory=lambda: new_ticket_id(
            category=resolved_category, display_name=effective_display, existing_ids=store
        ),
    )
    if replay is not None:
        return await run_in_threadpool(
            _replay_json_response,
            replay,
            effective_sos=effective_sos,
            started=started,
            budget_s=rt.sos_budget_s,
            actor=actor,
            tz_offset=tz_offset,
        )

    reporter_verified = bool(actor and actor.get("verified"))
    reporter_ref = str(actor["id"]) if (actor is not None and reporter_verified) else None
    audit_actor = str(actor["id"]) if (actor is not None and reporter_verified) else UNVERIFIED_REPORTER_REF
    media_fn = rt.persist_media or persist_incident_media
    fence_token: str | None = None
    try:
        fence_token, dist_replay = await idempotency_guard.resolve_distributed_replay(
            rt, cache=idemp_cache, store=store, idempotency_key=normalized_key, fingerprint=fingerprint
        )
        if dist_replay is not None:
            return await run_in_threadpool(
                _replay_json_response,
                dist_replay,
                effective_sos=effective_sos,
                started=started,
                budget_s=rt.sos_budget_s,
                actor=actor,
                tz_offset=tz_offset,
            )
        idempotency_guard.assert_single_active_reporter_broadcast(store, reporter_ref)
        media_saved = await run_in_threadpool(
            media_fn,
            photo_data=payload.photo_data,
            photo_mime_type=payload.photo_mime_type,
            photo_url=payload.photo_url,
            video_url=payload.video_url,
            media_items=payload.media_items,
            voice_data=payload.voice_data,
            voice_mime_type=payload.voice_mime_type,
            voice_url=payload.voice_url,
        )
        created_urls = list(media_saved.get("created_urls") or [])
        loc_verified = bool(
            payload.location_token
            and payload.location_name
            and verify_location_token(
                payload.location_name, payload.location_token, payload.latitude, payload.longitude
            )
        )
        loc_name = (
            payload.location_name.strip()
            if loc_verified
            else normalize_ticket_location_sync(payload.location_name, payload.latitude, payload.longitude)
        )
        ticket = base_ticket(
            ticket_id=ticket_id,
            title=payload.title or SOS_TITLE,
            description=payload.description,
            category=resolved_category,
            severity=resolved_severity,
            latitude=payload.latitude,
            longitude=payload.longitude,
            location_source=payload.location_source,
            accuracy_m=payload.accuracy_m,
            reporter_name=effective_display or None,
            reporter_ref=reporter_ref,
            reporter_verified=reporter_verified,
            location_name=loc_name,
            photo_url=media_saved["photo_url"],
            photo_mime_type=media_saved["photo_mime_type"],
            photo_meta=media_saved["photo_meta"],
            video_url=media_saved.get("video_url"),
            video_mime_type=media_saved.get("video_mime_type"),
            media_items=media_saved.get("media_items"),
            media_total_bytes=int(media_saved.get("media_total_bytes") or 0),
            voice_url=media_saved["voice_url"],
            voice_mime_type=media_saved["voice_mime_type"],
            voice_duration=payload.voice_duration,
            voice_transcript=payload.voice_transcript,
            is_voice_note=bool(media_saved["voice_url"] or payload.voice_duration),
            urgency=SOS_URGENCY if effective_sos else DEFAULT_URGENCY,
            urgency_source=URGENCY_SOURCE_SOS if effective_sos else URGENCY_SOURCE_REPORTER,
        )
        ticket["_idempotency_key"] = normalized_key
        ticket["tz_offset_minutes"], ticket["tz_name"], ticket["address_verified"] = tz_offset, tz_name, loc_verified
        detail = with_ticket_forensics(
            ticket,
            {
                "channel": "sos" if is_sos else payload.channel,
                "quick_sos": effective_sos,
                "category": resolved_category,
                "location_source": payload.location_source,
            },
        )
        entry = audit_entry(ticket_id, audit_actor, "create", detail=detail, model_version=None)
        stored_key = idempotency_guard.build_idempotency_record(normalized_key, fingerprint, ticket_id)
        store[ticket_id] = ticket
        try:
            await rt.commit_incident(ticket, entry, idempotency_key=normalized_key, idempotency_value=stored_key)
        except HTTPException:
            store.pop(ticket_id, None)
            if normalized_key:
                idemp_cache.pop(normalized_key, None)
            await run_in_threadpool(
                idempotency_guard.cleanup_media_urls, *created_urls, deleter=media_service.delete_media_by_url
            )
            raise
        await run_in_threadpool(rt.record_audit, entry)
        if normalized_key and stored_key is not None:
            idemp_cache[normalized_key] = stored_key
    finally:
        await idempotency_guard.release_distributed_fence(normalized_key, fence_token)
        idempotency_guard.release_idempotency_key(pending_locks, normalized_key)

    await _emit_creation_frames(rt, ticket, is_sos=effective_sos)
    if rt.enrich_ticket is not None:
        background_tasks.add_task(rt.enrich_ticket, ticket_id)
    if effective_sos:
        return await run_in_threadpool(
            sos_response, ticket, 201, started, budget_s=rt.sos_budget_s, actor=actor, tz_offset=tz_offset
        )
    return JSONResponse(
        status_code=201,
        content=await run_in_threadpool(
            lambda: annotate_ticket_time_view(coordinates.present(public_view(ticket), actor), tz_offset)
        ),
    )
