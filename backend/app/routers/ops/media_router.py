from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Body, Header, Query, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import Response

from ... import media_service, security
from ...config import get_settings
from ...media.hot_cache import stream_bytes_range, stream_file_range
from ...schemas import MediaUploadRequest
from ...security_guard.payload_inspector import read_bounded_body
from ...security_guard.ephemeral_tokens import issue_scoped_url_token
from ..runtime import get_router_runtime

router = APIRouter(tags=["media"])


def _etag_matches(if_none_match: str | None, etag: str) -> bool:
    if not if_none_match:
        return False
    for raw_tag in if_none_match.split(","):
        tag = raw_tag.strip()
        if tag in {"*", etag, f"W/{etag}"}:
            return True
    return False


def _media_upload_json(stored: media_service.StoredMedia, kind: str) -> dict[str, Any]:
    return {
        "media_id": stored.media_id,
        "url": stored.url,
        "kind": kind,
        "mime_type": stored.mime_type,
        "size_bytes": stored.size_bytes,
        "width": stored.width,
        "height": stored.height,
        "duration_s": stored.duration_s,
        "optimized": stored.optimized,
        "method": stored.method,
    }


@router.get("/api/media/config")
async def get_media_storage_config() -> dict[str, Any]:
    cfg = get_settings()
    return {
        "storage_backend": cfg.resolved_media_storage_backend,
        "r2_configured": cfg.is_r2_configured,
        "max_files": cfg.max_incident_media_files,
        "max_total_bytes": cfg.max_incident_media_total_bytes,
        "max_photo_bytes": media_service.MAX_PHOTO_BYTES,
        "max_video_bytes": cfg.max_video_bytes,
        "max_audio_bytes": media_service.MAX_AUDIO_BYTES,
        "retention_hours": cfg.media_retention_hours,
        "r2_local_cache_bytes_max": cfg.r2_local_cache_bytes_max,
    }


@router.post("/api/media/upload", status_code=201)
async def upload_media(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    def _prep() -> MediaUploadRequest:
        security.require_authenticated_actor(authorization)
        return get_router_runtime().validate(MediaUploadRequest, body)

    payload = await run_in_threadpool(_prep)
    stored = await run_in_threadpool(
        media_service.save_base64_media,
        data_b64=payload.data_base64,
        mime_type=payload.mime_type,
        kind=payload.kind,
        trim_start_s=payload.trim_start_s,
        trim_end_s=payload.trim_end_s,
        rotation_deg=payload.rotation_deg,
    )
    return _media_upload_json(stored, payload.kind)


@router.post("/api/media/upload-raw", status_code=201)
async def upload_media_raw(
    request: Request,
    kind: str = Query(default="video"),
    mime_type: str | None = Query(default=None),
    trim_start_s: float | None = Query(default=None, ge=0.0, le=600.0),
    trim_end_s: float | None = Query(default=None, ge=0.0, le=600.0),
    rotation_deg: int | None = Query(default=None, ge=0, le=270),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    await run_in_threadpool(security.require_authenticated_actor, authorization)
    cfg = get_settings()
    needs_opt = kind == "video" and (
        (trim_start_s is not None and trim_end_s is not None) or (rotation_deg or 0) % 360 != 0
    )
    raw_cap = (
        (50 * 1024 * 1024)
        if needs_opt
        else {
            "photo": media_service.MAX_PHOTO_BYTES,
            "audio": media_service.MAX_AUDIO_BYTES,
            "video": cfg.max_video_bytes,
        }.get(kind, cfg.max_incident_media_total_bytes)
    )
    raw = await read_bounded_body(request, raw_cap, detail=f"{kind.title()} payload exceeds maximum upload size.")
    effective_mime = (mime_type or request.headers.get("content-type") or "").split(";", 1)[0].strip()
    stored = await run_in_threadpool(
        media_service.save_media_bytes,
        raw_bytes=raw,
        mime_type=effective_mime,
        kind=kind,
        trim_start_s=trim_start_s,
        trim_end_s=trim_end_s,
        rotation_deg=rotation_deg,
    )
    return _media_upload_json(stored, kind)


@router.post("/api/media/ticket")
async def issue_media_url_ticket(
    media_id: str | None = Query(default=None),
    scope: str | None = Query(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    actor = await run_in_threadpool(security.require_authenticated_actor, authorization)
    resolved_scope = (
        f"media:{media_id.strip().lower()}" if media_id and media_id.strip() else (scope or "media:*").strip()
    )
    if resolved_scope not in {"media:*", "ws:alerts", "ws:cad"} and not resolved_scope.startswith("media:"):
        resolved_scope = "media:*"
    return issue_scoped_url_token(user_id=str(actor["id"]), role=str(actor.get("role") or ""), scope=resolved_scope)


@router.get("/api/media/{media_id}")
async def get_media(
    media_id: str,
    request: Request,
    authorization: str | None = Header(default=None, alias="Authorization"),
    token: str | None = Query(default=None),
) -> Response:
    def _resolve_and_authorize() -> tuple[bytes | None, Any, str]:
        get_router_runtime().ensure_store()
        clean_id = media_id.strip().lower()
        scoped_actor = security.resolve_scoped_actor(token, expected_scopes=(f"media:{clean_id}", "media:*"))
        if scoped_actor is None:
            cookie_tok = request.cookies.get("commensys_access_token")
            bearer_q = f"Bearer {token.strip()}" if isinstance(token, str) and token.strip() else None
            bearer_c = f"Bearer {cookie_tok.strip()}" if isinstance(cookie_tok, str) and cookie_tok.strip() else None
            security.require_authenticated_actor(authorization or bearer_q or bearer_c)
        return media_service.resolve_media_payload(media_id)

    raw_bytes, file_path, mime_type = await run_in_threadpool(_resolve_and_authorize)
    etag = f'"{media_id.strip().lower()}"'
    range_header = request.headers.get("range")
    if not range_header and _etag_matches(request.headers.get("if-none-match"), etag):
        return Response(
            status_code=304,
            headers={
                "ETag": etag,
                "Cache-Control": "private, max-age=86400, immutable",
                "X-Content-Type-Options": "nosniff",
            },
        )
    if raw_bytes is not None:
        return stream_bytes_range(raw_bytes, mime_type, range_header, etag=etag)
    assert file_path is not None
    return await run_in_threadpool(stream_file_range, file_path, mime_type, range_header, etag=etag)
