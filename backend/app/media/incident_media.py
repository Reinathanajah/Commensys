"""Incident evidence media persistence, multi-media quota checks, and photo metadata."""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
from typing import Any
from collections.abc import Sequence

from fastapi import HTTPException

from ..config import get_settings
from .hot_cache import resolve_media_payload
from .storage import StoredMedia, delete_media_by_url, save_base64_media
from .validation import MAX_INCIDENT_MEDIA_FILES, MAX_INCIDENT_MEDIA_TOTAL_BYTES, MEDIA_ID_PATTERN
from .video_optimizer import extract_photo_metadata

_LOCAL_MEDIA_URL_RE = re.compile(r"^/api/media/([a-f0-9]{32})$")
_MEDIA_POOL = ThreadPoolExecutor(max_workers=2, thread_name_prefix="commencys_media")


def _resolve_preuploaded_media(
    raw_url: str, *, expected_prefix: str, label: str
) -> tuple[str, str, bytes | None, Path | None]:
    match = _LOCAL_MEDIA_URL_RE.match(raw_url.strip())
    if not match or not MEDIA_ID_PATTERN.match(match.group(1)):
        raise HTTPException(status_code=422, detail=f"{label}_url harus berupa /api/media/<id> yang valid.")
    media_id = match.group(1)
    try:
        raw_bytes, path, mime = resolve_media_payload(media_id)
    except HTTPException as exc:
        raise HTTPException(status_code=422, detail=f"Media {label} tidak ditemukan.") from exc
    if not mime.startswith(expected_prefix):
        raise HTTPException(status_code=422, detail=f"Tipe media {label} tidak cocok ({mime}).")
    path_out = path if isinstance(path, Path) else None
    return f"/api/media/{media_id}", mime, raw_bytes, path_out


def _media_size_bytes(raw_bytes: bytes | None, path: Path | None) -> int:
    if raw_bytes is not None:
        return len(raw_bytes)
    return path.stat().st_size if isinstance(path, Path) and path.is_file() else 0


def _attr(obj: Any, key: str, default: Any = None) -> Any:
    return obj.get(key, default) if isinstance(obj, dict) else getattr(obj, key, default)


def _photo_meta_from_path(
    path: Path | None, mime: str, size_bytes: int, raw_bytes: bytes | None = None
) -> dict[str, Any]:
    head = (
        raw_bytes[:65536]
        if raw_bytes is not None
        else path.open("rb").read(65536)
        if (path is not None and path.is_file())
        else b""
    )
    meta = extract_photo_metadata(head, mime)
    meta["size_bytes"] = size_bytes
    return meta


def resolve_incident_media_items(
    raw_items: Sequence[Any] | None,
    *,
    legacy_photo: tuple[str, str, dict[str, Any] | None, int] | None = None,
    legacy_video_url: str | None = None,
) -> dict[str, Any]:
    """Resolve up to 5 media attachments while enforcing cumulative 10 MB upload cap."""
    cfg = get_settings()
    max_files = max(1, int(getattr(cfg, "max_incident_media_files", MAX_INCIDENT_MEDIA_FILES)))
    max_total = max(1, int(getattr(cfg, "max_incident_media_total_bytes", MAX_INCIDENT_MEDIA_TOTAL_BYTES)))
    items_in = list(raw_items or [])
    if len(items_in) > max_files:
        raise HTTPException(status_code=422, detail=f"Maksimal {max_files} file media per laporan.")

    resolved: list[dict[str, Any]] = []
    created_urls: list[str] = []
    total_bytes = 0
    try:
        for entry in items_in:
            kind = str(_attr(entry, "kind") or "").strip().lower()
            prefix = "video/" if kind == "video" else "image/"
            data_b64 = _attr(entry, "data_base64")
            url_val = _attr(entry, "url")
            mime_val = _attr(entry, "mime_type")
            trim_start, trim_end = _attr(entry, "trim_start_s"), _attr(entry, "trim_end_s")
            rot = _attr(entry, "rotation_deg")
            if isinstance(data_b64, str) and data_b64.strip():
                saved: StoredMedia = save_base64_media(
                    data_b64=data_b64,
                    mime_type=mime_val,
                    kind=kind,
                    trim_start_s=trim_start,
                    trim_end_s=trim_end,
                    rotation_deg=rot,
                )
                created_urls.append(saved.url)
                item_url, item_mime, item_size = saved.url, saved.mime_type, saved.size_bytes
                dur_val = saved.duration_s or _attr(entry, "duration_s")
            elif isinstance(url_val, str) and url_val.strip():
                item_url, item_mime, raw_b, path_b = _resolve_preuploaded_media(
                    url_val, expected_prefix=prefix, label=kind
                )
                item_size = _media_size_bytes(raw_b, path_b)
                dur_val = _attr(entry, "duration_s")
            else:
                raise HTTPException(status_code=422, detail="Setiap item media harus menyertakan url atau data_base64.")

            total_bytes += item_size
            if total_bytes > max_total:
                raise HTTPException(status_code=413, detail="Total ukuran media melebihi batas akumulasi 10 MB.")
            resolved.append(
                {
                    "kind": kind,
                    "url": item_url,
                    "mime_type": item_mime,
                    "size_bytes": item_size,
                    **({"file_name": str(_attr(entry, "file_name")).strip()} if _attr(entry, "file_name") else {}),
                    **({"duration_s": round(float(dur_val), 3)} if dur_val is not None else {}),
                    **({"trim_start_s": round(float(trim_start), 3)} if trim_start is not None else {}),
                    **({"trim_end_s": round(float(trim_end), 3)} if trim_end is not None else {}),
                    **({"rotation_deg": int(rot) % 360} if rot is not None else {}),
                }
            )

        if not resolved and legacy_photo is not None:
            p_url, p_mime, p_meta, p_size = legacy_photo
            total_bytes += p_size
            if total_bytes > max_total:
                raise HTTPException(status_code=413, detail="Total ukuran media melebihi batas akumulasi 10 MB.")
            resolved.append(
                {
                    "kind": "photo",
                    "url": p_url,
                    "mime_type": p_mime,
                    "size_bytes": p_size,
                    **({"meta": p_meta} if p_meta else {}),
                }
            )

        if legacy_video_url and legacy_video_url.strip() and not any(it["kind"] == "video" for it in resolved):
            if len(resolved) >= max_files:
                raise HTTPException(status_code=422, detail=f"Maksimal {max_files} file media per laporan.")
            v_url, v_mime, raw_v, path_v = _resolve_preuploaded_media(
                legacy_video_url, expected_prefix="video/", label="video"
            )
            v_size = _media_size_bytes(raw_v, path_v)
            total_bytes += v_size
            if total_bytes > max_total:
                raise HTTPException(status_code=413, detail="Total ukuran media melebihi batas akumulasi 10 MB.")
            resolved.append({"kind": "video", "url": v_url, "mime_type": v_mime, "size_bytes": v_size})
    except (
        Exception
    ):  # broad-except-boundary: cleans up partially uploaded files before re-raising validation or IO error
        for created in created_urls:
            delete_media_by_url(created)
        raise

    first_photo = next((it for it in resolved if it["kind"] == "photo"), None)
    first_video = next((it for it in resolved if it["kind"] == "video"), None)
    return {
        "media_items": resolved,
        "photo_url": first_photo["url"] if first_photo else None,
        "photo_mime_type": first_photo["mime_type"] if first_photo else None,
        "video_url": first_video["url"] if first_video else None,
        "video_mime_type": first_video["mime_type"] if first_video else None,
        "media_total_bytes": total_bytes,
        "created_urls": created_urls,
    }


def persist_incident_media(
    *,
    photo_data: str | None,
    photo_mime_type: str | None,
    voice_data: str | None,
    voice_mime_type: str | None,
    photo_url: str | None = None,
    voice_url: str | None = None,
    video_url: str | None = None,
    media_items: Any = None,
) -> dict[str, Any]:
    """Validate and persist/resolve incident photo/video/voice payloads in parallel worker threads."""
    result: dict[str, Any] = {
        "photo_url": None,
        "photo_mime_type": None,
        "photo_meta": None,
        "video_url": None,
        "video_mime_type": None,
        "media_items": [],
        "media_total_bytes": 0,
        "voice_url": None,
        "voice_mime_type": None,
        "created_urls": [],
    }
    has_p_inline, has_v_inline = bool(photo_data and photo_data.strip()), bool(voice_data and voice_data.strip())

    def _save_photo() -> tuple[str, str, dict[str, Any]]:
        saved = save_base64_media(data_b64=photo_data or "", mime_type=photo_mime_type, kind="photo")
        return (
            saved.url,
            saved.mime_type,
            _photo_meta_from_path(saved.path, saved.mime_type, saved.size_bytes, saved.head_bytes or None),
        )

    def _save_voice() -> tuple[str, str]:
        saved_v = save_base64_media(data_b64=voice_data or "", mime_type=voice_mime_type, kind="audio")
        return saved_v.url, saved_v.mime_type

    p_future = _MEDIA_POOL.submit(_save_photo) if has_p_inline and has_v_inline else None
    v_future = _MEDIA_POOL.submit(_save_voice) if has_p_inline and has_v_inline else None

    legacy_photo: tuple[str, str, dict[str, Any] | None, int] | None = None
    if has_p_inline:
        p_url, p_mime, p_meta = p_future.result() if p_future is not None else _save_photo()
        result["photo_url"], result["photo_mime_type"], result["photo_meta"] = p_url, p_mime, p_meta
        result["created_urls"].append(p_url)
        legacy_photo = (p_url, p_mime, p_meta, int((p_meta or {}).get("size_bytes") or 0))
    elif photo_url and photo_url.strip():
        url, mime, raw_bytes, path = _resolve_preuploaded_media(photo_url, expected_prefix="image/", label="photo")
        size = _media_size_bytes(raw_bytes, path)
        meta = _photo_meta_from_path(path, mime, size, raw_bytes)
        result["photo_url"], result["photo_mime_type"], result["photo_meta"] = url, mime, meta
        legacy_photo = (url, mime, meta, size)

    multi = resolve_incident_media_items(media_items, legacy_photo=legacy_photo, legacy_video_url=video_url)
    result["media_items"] = multi["media_items"]
    result["media_total_bytes"] = multi["media_total_bytes"]
    result["created_urls"].extend(multi["created_urls"])
    if multi["photo_url"] and not result["photo_url"]:
        result["photo_url"], result["photo_mime_type"] = multi["photo_url"], multi["photo_mime_type"]
    if multi["video_url"]:
        result["video_url"], result["video_mime_type"] = multi["video_url"], multi["video_mime_type"]

    if has_v_inline:
        v_url, v_mime = v_future.result() if v_future is not None else _save_voice()
        result["voice_url"], result["voice_mime_type"] = v_url, v_mime
        result["created_urls"].append(v_url)
    elif voice_url and voice_url.strip():
        v_url, v_mime, _, _ = _resolve_preuploaded_media(voice_url, expected_prefix="audio/", label="voice")
        result["voice_url"], result["voice_mime_type"] = v_url, v_mime
    return result
