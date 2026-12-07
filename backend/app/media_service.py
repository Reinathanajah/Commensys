# Backward-compatible facade for evidence media validation & storage.
from __future__ import annotations

from .media.hot_cache import resolve_media_payload
from .media.retention import purge_expired_incident_media
from .media.storage import (
    StoredMedia,
    bind_media_blob_store,
    delete_media_by_url,
    get_media_blob_metrics,
    reset_media_blob_metrics,
    resolve_media_file,
    save_base64_media,
    save_media_bytes,
)
from .media.validation import (
    MAX_AUDIO_BYTES,
    MAX_INCIDENT_MEDIA_FILES,
    MAX_INCIDENT_MEDIA_TOTAL_BYTES,
    MAX_PHOTO_BYTES,
    MAX_VIDEO_BYTES,
)

__all__ = [
    "MAX_AUDIO_BYTES",
    "MAX_INCIDENT_MEDIA_FILES",
    "MAX_INCIDENT_MEDIA_TOTAL_BYTES",
    "MAX_PHOTO_BYTES",
    "MAX_VIDEO_BYTES",
    "StoredMedia",
    "bind_media_blob_store",
    "delete_media_by_url",
    "get_media_blob_metrics",
    "purge_expired_incident_media",
    "reset_media_blob_metrics",
    "resolve_media_file",
    "resolve_media_payload",
    "save_base64_media",
    "save_media_bytes",
]
