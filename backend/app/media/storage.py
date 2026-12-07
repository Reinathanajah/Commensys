"""Evidence media storage, bounded R2 disk cache, and DB/R2 mirror orchestration."""

from __future__ import annotations

from dataclasses import dataclass
import logging
from pathlib import Path
import tempfile
import threading
from typing import Any
import uuid

from fastapi import HTTPException
import httpx

from ..config import get_settings
from ..persistence.storage import StateStorageError
from .hot_cache import cache_media_blob, evict_media_blob
from .r2_adapter import delete_store_r2_object, r2_put_object, resolve_store_media_bytes
from .validation import EXT_TO_MIME, MEDIA_ID_PATTERN, validate_media_payload, validate_raw_media_bytes
from .video_optimizer import infer_ebml_or_isobmff_mime, optimize_or_trim_video

_LOGGER = logging.getLogger("commencys.media.storage")
_blob_store: Any = None
_STATS_LOCK = threading.Lock()
_BLOB_WRITE_FAILURES = 0
_LAST_BLOB_ERROR: str | None = None

MIME_TO_EXT: dict[str, str] = {}
for _ext, _mime in EXT_TO_MIME.items():
    MIME_TO_EXT.setdefault(_mime, _ext)
MIME_TO_EXT["video/webm"] = ".webm"
MIME_TO_EXT["video/mp4"] = ".mp4"


def bind_media_blob_store(store: Any | None) -> None:
    """Bind active StateStore for cross-restart DB media blob persistence."""
    global _blob_store
    _blob_store = store


def get_media_blob_metrics() -> dict[str, Any]:
    with _STATS_LOCK:
        return {"write_failures": _BLOB_WRITE_FAILURES, "last_error": _LAST_BLOB_ERROR}


def reset_media_blob_metrics() -> None:
    global _BLOB_WRITE_FAILURES, _LAST_BLOB_ERROR
    with _STATS_LOCK:
        _BLOB_WRITE_FAILURES, _LAST_BLOB_ERROR = 0, None


def _record_blob_failure(reason: str) -> None:
    global _BLOB_WRITE_FAILURES, _LAST_BLOB_ERROR
    with _STATS_LOCK:
        _BLOB_WRITE_FAILURES += 1
        _LAST_BLOB_ERROR = reason


@dataclass(frozen=True)
class StoredMedia:
    """Metadata and disk location for validated evidence media."""

    media_id: str
    url: str
    mime_type: str
    size_bytes: int
    path: Path
    width: int | None = None
    height: int | None = None
    duration_s: float | None = None
    optimized: bool = False
    method: str = "raw"
    head_bytes: bytes = b""


def trim_local_r2_cache(target_dir: Path, keep_name: str, max_bytes: int) -> None:
    if max_bytes <= 0 or not target_dir.is_dir():
        return
    files = [p for p in target_dir.iterdir() if p.is_file() and not p.name.startswith(".")]
    total = sum(p.stat().st_size for p in files)
    if total <= max_bytes:
        return
    for old in sorted(files, key=lambda p: p.stat().st_mtime):
        if total <= max_bytes:
            break
        if old.name == keep_name:
            continue
        sz = old.stat().st_size
        old.unlink(missing_ok=True)
        total -= sz


def delete_media_from_stores(url_or_id: str | None, *, blob_store: Any | None, media_dir: Path | None = None) -> None:
    if not url_or_id:
        return
    clean_id = url_or_id.rsplit("/", 1)[-1].strip().lower()
    if not MEDIA_ID_PATTERN.match(clean_id):
        return
    if media_dir is None:
        evict_media_blob(clean_id)
    target_dir = media_dir or get_settings().resolved_media_dir
    if target_dir.exists():
        for ext in EXT_TO_MIME:
            (target_dir / f"{clean_id}{ext}").unlink(missing_ok=True)
    if blob_store is not None:
        delete_store_r2_object(blob_store, clean_id)
        if hasattr(blob_store, "delete_media_blob"):
            try:
                blob_store.delete_media_blob(clean_id)
            except (StateStorageError, RuntimeError, OSError, ValueError) as exc:
                _LOGGER.warning("DB media_blobs delete failed for %s: %s", clean_id, type(exc).__name__)


def resolve_media_from_stores(
    media_id: str, *, blob_store: Any | None, media_dir: Path | None = None
) -> tuple[Path, str]:
    clean_id = media_id.strip().lower()
    if not MEDIA_ID_PATTERN.match(clean_id):
        raise HTTPException(status_code=404, detail="Media not found.")
    cfg = get_settings()
    cloud_temp_dir = Path(tempfile.gettempdir()) / "commencys-media-cache"
    target_dir = media_dir or (
        cloud_temp_dir if cfg.resolved_media_storage_backend == "cloudflare_r2" else cfg.resolved_media_dir
    )
    if target_dir.exists():
        for ext, mime in EXT_TO_MIME.items():
            candidate = target_dir / f"{clean_id}{ext}"
            if candidate.is_file():
                entry = (
                    blob_store.load_media_entry(clean_id)
                    if (blob_store is not None and hasattr(blob_store, "load_media_entry"))
                    else None
                )
                if entry and entry.get("mime_type"):
                    return candidate, str(entry["mime_type"])
                if ext in {".webm", ".mp4"}:
                    with candidate.open("rb") as fh:
                        return candidate, infer_ebml_or_isobmff_mime(fh.read(8192), mime)
                return candidate, mime
    try:
        resolved = resolve_store_media_bytes(blob_store, clean_id)
    except (httpx.HTTPError, StateStorageError, RuntimeError, OSError, TimeoutError, ValueError) as exc:
        _LOGGER.warning("R2 download failed for %s: %s", clean_id, type(exc).__name__)
        raise HTTPException(status_code=503, detail="Upstream media storage unavailable.") from exc
    if resolved is None:
        raise HTTPException(status_code=404, detail="Media not found.")
    raw_bytes, mime = resolved
    hydrated = target_dir / f"{clean_id}{MIME_TO_EXT.get(mime, '.bin')}"
    target_dir.mkdir(parents=True, exist_ok=True)
    hydrated.write_bytes(raw_bytes)
    if media_dir is None and cfg.resolved_media_storage_backend == "cloudflare_r2":
        trim_local_r2_cache(target_dir, hydrated.name, cfg.r2_local_cache_bytes_max)
    return hydrated, mime


def save_media_bytes(
    *,
    raw_bytes: bytes,
    mime_type: str | None,
    kind: str,
    media_dir: Path | None = None,
    trim_start_s: float | None = None,
    trim_end_s: float | None = None,
    rotation_deg: int | None = None,
) -> StoredMedia:
    should_opt = kind == "video" and (
        (trim_start_s is not None and trim_end_s is not None) or (rotation_deg or 0) % 360 != 0
    )
    checked_bytes, canonical_mime, extension = validate_raw_media_bytes(
        raw_bytes, mime_type, kind, enforce_size=not should_opt
    )
    width: int | None = None
    height: int | None = None
    duration_s: float | None = None
    optimized, method = False, "raw"
    if kind == "video":
        opt = optimize_or_trim_video(
            checked_bytes,
            mime_type=canonical_mime,
            extension=extension,
            trim_start_s=trim_start_s,
            trim_end_s=trim_end_s,
            rotation_deg=rotation_deg,
        )
        checked_bytes, canonical_mime, extension = opt.data, opt.mime_type, opt.extension
        width, height, duration_s = opt.width, opt.height, opt.duration_s
        optimized, method = opt.optimized, opt.method
        validate_raw_media_bytes(checked_bytes, canonical_mime, "video", enforce_size=True)

    cfg = get_settings()
    target_dir = media_dir or cfg.resolved_media_dir
    media_id = uuid.uuid4().hex
    target_path = target_dir / f"{media_id}{extension}"

    r2_key: str | None = None
    if cfg.resolved_media_storage_backend == "cloudflare_r2":
        try:
            r2_key = r2_put_object(
                kind=kind,
                media_id=media_id,
                extension=extension,
                mime_type=canonical_mime,
                data=checked_bytes,
                settings=cfg,
            )
        except (httpx.HTTPError, OSError, TimeoutError, RuntimeError, ValueError) as exc:
            _record_blob_failure(f"r2_put_{type(exc).__name__}")
            _LOGGER.warning("R2 upload failed for %s (%s); falling back to DB blob", media_id, type(exc).__name__)
    if media_dir is not None or r2_key is None:
        target_dir.mkdir(parents=True, exist_ok=True)
        target_path.write_bytes(checked_bytes)
    if _blob_store is not None and hasattr(_blob_store, "save_media_blob"):
        try:
            kw = (
                {"storage_provider": "cloudflare_r2", "object_key": r2_key, "size_bytes": len(checked_bytes)}
                if r2_key
                else {}
            )
            if (
                _blob_store.save_media_blob(
                    media_id=media_id, kind=kind, mime_type=canonical_mime, data=b"" if r2_key else checked_bytes, **kw
                )
                is False
            ):
                _record_blob_failure("save_media_blob_returned_false")
                _LOGGER.warning("DB mirror save returned False for media %s (%s); disk copy kept", media_id, kind)
        except (StateStorageError, RuntimeError, OSError, ValueError) as exc:
            _record_blob_failure(type(exc).__name__)
            _LOGGER.warning("DB mirror save failed for media %s (%s): %s", media_id, kind, type(exc).__name__)
    if media_dir is None:
        cache_media_blob(media_id, checked_bytes, canonical_mime)
    return StoredMedia(
        media_id=media_id,
        url=f"/api/media/{media_id}",
        mime_type=canonical_mime,
        size_bytes=len(checked_bytes),
        path=target_path,
        width=width,
        height=height,
        duration_s=duration_s,
        optimized=optimized,
        method=method,
        head_bytes=checked_bytes[:65536],
    )


def save_base64_media(
    *,
    data_b64: str,
    mime_type: str | None,
    kind: str,
    media_dir: Path | None = None,
    trim_start_s: float | None = None,
    trim_end_s: float | None = None,
    rotation_deg: int | None = None,
) -> StoredMedia:
    allow_pretrim = kind == "video" and trim_start_s is not None and trim_end_s is not None
    raw_bytes, canonical_mime, _ = validate_media_payload(data_b64, mime_type, kind, enforce_size=not allow_pretrim)
    return save_media_bytes(
        raw_bytes=raw_bytes,
        mime_type=canonical_mime,
        kind=kind,
        media_dir=media_dir,
        trim_start_s=trim_start_s,
        trim_end_s=trim_end_s,
        rotation_deg=rotation_deg,
    )


def delete_media_by_url(url_or_id: str | None, *, media_dir: Path | None = None) -> None:
    delete_media_from_stores(url_or_id, blob_store=_blob_store, media_dir=media_dir)


def resolve_media_file(media_id: str, *, media_dir: Path | None = None) -> tuple[Path, str]:
    return resolve_media_from_stores(media_id, blob_store=_blob_store, media_dir=media_dir)
