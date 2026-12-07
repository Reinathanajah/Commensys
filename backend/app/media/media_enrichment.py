"""Voice transcript and photo metadata enrichment bridge into Laya /v1/systemone."""

from __future__ import annotations

import asyncio
import logging
import re
from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException
import httpx

from backend.app.persistence.storage import StateStorageError
from backend.app.security_guards import validate_service_url
from .storage import resolve_media_file

_LOGGER = logging.getLogger("commencys.media_enrichment")
_TAG_RE = re.compile(r"<[^>]+>")


def sanitize_transcript(raw: Any) -> str | None:
    if not isinstance(raw, str):
        return None
    cleaned = " ".join(_TAG_RE.sub("", raw).split()).strip()
    return cleaned[:1200] if cleaned else None


def _read_audio_bytes(media_id: str) -> tuple[str, str, bytes]:
    path, mime = resolve_media_file(media_id)
    return path.name, mime, path.read_bytes()


async def _transcribe_via_stt(
    voice_url: str,
    *,
    stt_url: str,
    timeout_s: float,
    stt_api_key: str = "",
) -> str | None:
    base = stt_url.strip().rstrip("/")
    if not base:
        return None
    ok, reason = await asyncio.to_thread(
        validate_service_url,
        base,
        allow_private_hosts=True,
        allowlisted_hosts=("127.0.0.1", "localhost", "::1"),
    )
    if not ok:
        _LOGGER.warning("Blocked unsafe STT_BASE_URL: %s", reason)
        return None
    media_id = voice_url.rsplit("/", 1)[-1].strip()
    if not media_id:
        return None
    try:
        file_name, mime_type, audio_bytes = await asyncio.to_thread(_read_audio_bytes, media_id)
    except (HTTPException, StateStorageError, OSError, RuntimeError, ValueError) as exc:
        _LOGGER.warning("Audio enrichment media read skipped for %s: %s", media_id, type(exc).__name__)
        return None
    endpoint = base if base.endswith(("/transcribe", "/transcriptions")) else f"{base}/transcribe"
    headers = {"Authorization": f"Bearer {stt_api_key.strip()}"} if stt_api_key.strip() else {}
    try:
        async with httpx.AsyncClient(timeout=max(0.5, float(timeout_s)), follow_redirects=False) as client:
            resp = await client.post(
                endpoint, headers=headers, files={"file": (file_name, audio_bytes, mime_type)}, data={"language": "id"}
            )
        if resp.status_code >= 400:
            _LOGGER.warning("Optional STT HTTP %s for %s", resp.status_code, media_id)
            return None
        payload = resp.json()
        if isinstance(payload, Mapping):
            return sanitize_transcript(payload.get("transcript") or payload.get("text"))
    except (httpx.HTTPError, OSError, TimeoutError, ValueError, TypeError) as exc:
        _LOGGER.info("Optional STT enrichment skipped (%s)", type(exc).__name__)
    return None


def build_media_context_summary(
    ticket: Mapping[str, Any],
    *,
    voice_transcript: str | None = None,
) -> str | None:
    parts: list[str] = []
    if voice_transcript:
        parts.append(f"Transkripsi Suara: {voice_transcript}")
    elif ticket.get("is_voice_note") or ticket.get("voice_url"):
        dur = str(ticket.get("voice_duration") or "").strip()
        parts.append(f"[Catatan Suara Darurat: durasi {dur}]" if dur else "[Catatan Suara Darurat terlampir]")

    photo_meta = ticket.get("photo_meta")
    media_items = [m for m in (ticket.get("media_items") or ()) if isinstance(m, Mapping)]
    if media_items:
        p_cnt = sum(1 for m in media_items if m.get("kind") == "photo")
        v_cnt = sum(1 for m in media_items if m.get("kind") == "video")
        if p_cnt:
            parts.append(f"[Bukti Foto: {p_cnt} file]")
        if v_cnt:
            parts.append(f"[Bukti Video: {v_cnt} file]")
    elif isinstance(photo_meta, Mapping) and (photo_meta.get("width") or photo_meta.get("mime_type")):
        w, h = photo_meta.get("width"), photo_meta.get("height")
        dims = f" {w}x{h}" if w and h else ""
        parts.append(f"[Bukti Foto: {photo_meta.get('mime_type', 'image')}{dims}]")
    elif ticket.get("photo_url"):
        parts.append("[Bukti Foto terlampir]")
    elif ticket.get("video_url"):
        parts.append("[Bukti Video terlampir]")
    return " | ".join(parts) if parts else None


async def enrich_ticket_media_context(
    ticket: Mapping[str, Any],
    *,
    stt_url: str = "",
    stt_timeout_s: float = 2.5,
    stt_api_key: str = "",
) -> dict[str, Any]:
    """Resolve voice transcript (client or optional STT) plus compact media context for Laya."""
    transcript = sanitize_transcript(ticket.get("voice_transcript"))
    voice_url = str(ticket.get("voice_url") or "").strip()
    if transcript is None and voice_url and stt_url.strip():
        transcript = await _transcribe_via_stt(
            voice_url, stt_url=stt_url, timeout_s=stt_timeout_s, stt_api_key=stt_api_key
        )
    summary = build_media_context_summary(ticket, voice_transcript=transcript)
    return {"voice_transcript": transcript, "media_context_summary": summary}
