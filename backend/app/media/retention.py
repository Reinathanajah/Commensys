"""Configurable TTL garbage collection for terminal incident media blobs & disk files."""

from __future__ import annotations

import logging
import time
from datetime import datetime, UTC
from pathlib import Path
from typing import Any
from collections.abc import Iterable, Mapping

import httpx

from ..persistence.storage import StateStorageError
from .r2_adapter import delete_store_r2_object
from .validation import EXT_TO_MIME, MEDIA_ID_PATTERN

_LOGGER = logging.getLogger("commencys.media.retention")
_TERMINAL_STATUSES = frozenset({"resolved", "cancelled"})


def _parse_iso_epoch(raw: Any) -> float | None:
    if not isinstance(raw, str) or not raw.strip():
        return None
    text = raw.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(text)
    except ValueError:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=UTC)
    return dt.timestamp()


def _extract_media_id(url: Any) -> str | None:
    if not isinstance(url, str) or not url.strip():
        return None
    candidate = url.rsplit("/", 1)[-1].strip().lower()
    return candidate if MEDIA_ID_PATTERN.match(candidate) else None


def _ticket_media_ids(ticket: Mapping[str, Any]) -> tuple[str, ...]:
    ids: list[str] = []
    urls: list[Any] = [ticket.get("photo_url"), ticket.get("video_url"), ticket.get("voice_url")]
    for item in ticket.get("media_items") or ():
        if isinstance(item, Mapping):
            urls.append(item.get("url"))
    for raw_url in urls:
        mid = _extract_media_id(raw_url)
        if mid and mid not in ids:
            ids.append(mid)
    return tuple(ids)


def _is_expired_terminal(ticket: Mapping[str, Any], *, cutoff_epoch: float) -> bool:
    if ticket.get("status") not in _TERMINAL_STATUSES:
        return False
    ts = (
        _parse_iso_epoch(ticket.get("resolved_at"))
        or _parse_iso_epoch(ticket.get("cancelled_at"))
        or _parse_iso_epoch(ticket.get("created_at"))
    )
    return ts is not None and ts < cutoff_epoch


def purge_expired_incident_media(
    incidents: Iterable[Mapping[str, Any]],
    *,
    media_dir: Path,
    blob_store: Any | None = None,
    retention_hours: float = 168.0,
    now_epoch: float | None = None,
) -> dict[str, int]:
    """Delete disk & DB blob payloads belonging exclusively to expired terminal incidents."""
    if retention_hours <= 0:
        return {"scanned_tickets": 0, "pruned_media": 0, "deleted_files": 0, "deleted_blobs": 0}

    now = time.time() if now_epoch is None else float(now_epoch)
    cutoff = now - float(retention_hours) * 3600.0
    snapshot = list(incidents)
    protected_ids: set[str] = set()
    purge_candidates: set[str] = set()

    for ticket in snapshot:
        mids = _ticket_media_ids(ticket)
        if not mids:
            continue
        if _is_expired_terminal(ticket, cutoff_epoch=cutoff):
            purge_candidates.update(mids)
        else:
            protected_ids.update(mids)

    targets = sorted(purge_candidates - protected_ids)
    deleted_files = 0
    deleted_blobs = 0
    for media_id in targets:
        if media_dir.exists():
            for ext in EXT_TO_MIME:
                candidate = media_dir / f"{media_id}{ext}"
                if candidate.is_file():
                    candidate.unlink(missing_ok=True)
                    deleted_files += 1
        if blob_store is not None and hasattr(blob_store, "delete_media_blob"):
            try:
                delete_store_r2_object(blob_store, media_id)
                blob_store.delete_media_blob(media_id)
                deleted_blobs += 1
            except (httpx.HTTPError, StateStorageError, RuntimeError, OSError, TimeoutError, ValueError) as exc:
                _LOGGER.warning("Retention media_blobs delete failed for %s: %s", media_id, type(exc).__name__)

    if deleted_files or deleted_blobs:
        _LOGGER.info(
            "Media retention sweep complete: candidates=%d deleted_files=%d deleted_blobs=%d",
            len(targets),
            deleted_files,
            deleted_blobs,
        )
    return {
        "scanned_tickets": len(snapshot),
        "pruned_media": len(targets),
        "deleted_files": deleted_files,
        "deleted_blobs": deleted_blobs,
    }
