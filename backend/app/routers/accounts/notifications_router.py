"""Personalized per-user incoming card notification & selective recommendation endpoint."""

from __future__ import annotations

import hashlib
import json
import time
from typing import Any

from fastapi import APIRouter, Body, Header, Query, Request, Response
from fastapi.concurrency import run_in_threadpool

from backend.app import admin_control, auth_service, presence_service, security
from backend.app.cache import canonical_fallback_store
from backend.app.config import get_settings
from backend.app.matching import build_user_notification_feed
from backend.app.matching.chatbox import (
    get_seen_notification_watermark,
    get_user_notification_seq,
    set_seen_notification_watermark,
)
from backend.app.realtime.broadcaster import parse_coord_pair
from ..runtime import get_router_runtime
from ..user_relations_router import resolve_and_sync_request_tz

router = APIRouter(tags=["notifications"])
_NOTIF_CACHE_TTL_S = 3.0
_NOTIF_CACHE_MAX = 128


def _effective_radius_m() -> float:
    pol = admin_control.admin_control.get_broadcast_radius_m()
    if pol is not None:
        return max(500.0, min(50000.0, pol))
    return float(get_settings().broadcast_radius_m)


def _compute_feed_for_actor(
    rt: Any,
    actor: Any,
    *,
    from_lat: float | None = None,
    from_lng: float | None = None,
    recommended_only: bool = False,
    limit: int = 50,
    since_ver: str | None = None,
    tz_offset_minutes: int | None = None,
    cache_bucket: dict[str, tuple[float, bytes]] | None = None,
) -> bytes | dict[str, Any]:
    actor_id = str(actor.get("id") or "")
    actor_full = auth_service.auth_service.get_user_with_survey(actor_id) or actor
    o_lat, o_lng = parse_coord_pair(from_lat, from_lng)
    if o_lat is None or o_lng is None:
        entry = presence_service.presence_service.get_raw_entry(actor_id)
        if entry and (time.time() - float(entry.get("updated_epoch") or 0.0)) <= 300.0:
            o_lat, o_lng = parse_coord_pair(entry.get("latitude"), entry.get("longitude"))
    raw_map = rt.snapshot_store() if hasattr(rt, "snapshot_store") else {}
    all_rows = list(raw_map.values()) if raw_map else rt.list_incidents()
    radius_m = _effective_radius_m()
    cache_key: str | None = None
    now = time.monotonic()
    if cache_bucket is not None:
        seen_ver = get_seen_notification_watermark(actor_id)
        notif_seq = get_user_notification_seq(actor_id)
        t_sig = [
            (
                t.get("id"),
                t.get("version"),
                t.get("updated_at"),
                t.get("status"),
                t.get("triage_status"),
                len(t.get("offers") or ()),
                len(t.get("accepted_volunteer_ids") or ()),
            )
            for t in all_rows
        ]
        sig_payload = json.dumps(
            {
                "u": (
                    actor_id,
                    actor_full.get("role"),
                    actor_full.get("survey_updated_at"),
                    actor_full.get("survey_completed"),
                    actor_full.get("profession"),
                ),
                "q": (
                    round(o_lat, 4) if o_lat is not None else None,
                    round(o_lng, 4) if o_lng is not None else None,
                    radius_m,
                    recommended_only,
                    limit,
                    since_ver or "",
                    tz_offset_minutes,
                ),
                "w": (
                    seen_ver,
                    notif_seq,
                    canonical_fallback_store._rel_ver.get(actor_id, 0),
                    len(canonical_fallback_store._blocks),
                    len(canonical_fallback_store._mutes),
                ),
                "t": t_sig,
            },
            separators=(",", ":"),
            default=str,
        ).encode("utf-8")
        cache_key = hashlib.sha256(sig_payload).hexdigest()[:28]
        cached = cache_bucket.get(cache_key)
        if cached is not None and cached[0] > now:
            return cached[1]
    tickets = sorted(all_rows, key=lambda t: t.get("created_at", ""), reverse=True)
    feed = build_user_notification_feed(
        tickets,
        actor_full,
        from_lat=o_lat,
        from_lng=o_lng,
        radius_m=radius_m,
        recommended_only=recommended_only,
        limit=limit,
        since_ver=since_ver,
        tz_offset_minutes=tz_offset_minutes,
    )
    if cache_bucket is not None and cache_key is not None:
        encoded = json.dumps(feed, ensure_ascii=False, separators=(",", ":"), default=str).encode("utf-8")
        if len(cache_bucket) >= _NOTIF_CACHE_MAX:
            for k in [k for k, (exp, _) in list(cache_bucket.items()) if exp <= now]:
                cache_bucket.pop(k, None)
            if len(cache_bucket) >= _NOTIF_CACHE_MAX:
                cache_bucket.clear()
        cache_bucket[cache_key] = (now + _NOTIF_CACHE_TTL_S, encoded)
        return encoded
    return feed


@router.get("/api/notifications")
async def list_personalized_notifications(
    request: Request,
    recommended_only: bool = Query(default=False),
    from_lat: float | None = Query(default=None),
    from_lng: float | None = Query(default=None),
    limit: int = Query(default=200, ge=1, le=1000),
    since_ver: str | None = Query(default=None),
    tz_offset_minutes: int | None = Query(default=None, ge=-720, le=840),
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> Response:
    rt = get_router_runtime()
    if rt.sync_stale is not None:
        await rt.sync_stale()
    cache_bucket = getattr(request.app.state, "notif_cache", None)

    def _load() -> bytes:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        effective_tz, _ = resolve_and_sync_request_tz(
            actor,
            explicit_tz=tz_offset_minutes if isinstance(tz_offset_minutes, int) else None,
            header_tz=x_device_tz_offset,
            persist=False,
        )
        res = _compute_feed_for_actor(
            rt,
            actor,
            from_lat=from_lat,
            from_lng=from_lng,
            recommended_only=recommended_only if isinstance(recommended_only, bool) else False,
            limit=limit if isinstance(limit, int) else 200,
            since_ver=since_ver if isinstance(since_ver, str) else None,
            tz_offset_minutes=effective_tz,
            cache_bucket=cache_bucket if isinstance(cache_bucket, dict) else None,
        )
        if isinstance(res, bytes):
            return res
        return json.dumps(res, ensure_ascii=False, separators=(",", ":"), default=str).encode("utf-8")

    return Response(content=await run_in_threadpool(_load), media_type="application/json")


@router.post("/api/notifications/seen")
async def acknowledge_notifications_seen(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    await run_in_threadpool(rt.ensure_store)
    if rt.sync_stale is not None:
        await rt.sync_stale()
    cache_bucket = getattr(request.app.state, "notif_cache", None)

    def _ack() -> dict[str, Any]:
        actor = security.require_authenticated_actor(authorization)
        effective_tz, _ = resolve_and_sync_request_tz(actor, header_tz=x_device_tz_offset)
        actor_id = str(actor.get("id") or "")
        target_ver = str((body or {}).get("ver") or "").strip()
        if not target_ver:
            feed = _compute_feed_for_actor(rt, actor, tz_offset_minutes=effective_tz)
            target_ver = str((feed.get("ver") if isinstance(feed, dict) else None) or "v0")
        stored = set_seen_notification_watermark(actor_id, target_ver)
        if isinstance(cache_bucket, dict):
            cache_bucket.clear()
        return {"ok": True, "seen_ver": stored, "has_unread": False}

    return await run_in_threadpool(_ack)
