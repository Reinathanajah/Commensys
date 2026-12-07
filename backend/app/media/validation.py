"""Validated evidence media (photo, audio, video) magic-byte & size limits."""

from __future__ import annotations

import base64
import binascii
import re
from collections.abc import Callable
from dataclasses import dataclass

from fastapi import HTTPException

from .video_optimizer import VIDEO_EXTENSIONS, canonical_video_mime, matches_video_magic

MAX_PHOTO_BYTES = 5 * 1024 * 1024
MAX_AUDIO_BYTES = 10 * 1024 * 1024
MAX_VIDEO_BYTES = 10 * 1024 * 1024
MAX_INCIDENT_MEDIA_FILES = 5
MAX_INCIDENT_MEDIA_TOTAL_BYTES = 10 * 1024 * 1024

MEDIA_ID_PATTERN = re.compile(r"^[a-f0-9]{32}$")
_DATA_URI_PREFIX = re.compile(r"^data:([^;]+);base64,", re.IGNORECASE)
_PHOTO_EXTENSIONS = {"image/jpeg": ".jpg", "image/jpg": ".jpg", "image/png": ".png", "image/webp": ".webp"}
_AUDIO_EXTENSIONS = {
    "audio/mp4": ".m4a",
    "audio/m4a": ".m4a",
    "audio/x-m4a": ".m4a",
    "audio/aac": ".aac",
    "audio/mpeg": ".mp3",
    "audio/mp3": ".mp3",
    "audio/webm": ".webm",
    "audio/ogg": ".ogg",
    "audio/wav": ".wav",
    "audio/x-wav": ".wav",
}
EXT_TO_MIME = {
    ".jpg": "image/jpeg",
    ".png": "image/png",
    ".webp": "image/webp",
    ".m4a": "audio/mp4",
    ".aac": "audio/aac",
    ".mp3": "audio/mpeg",
    ".webm": "audio/webm",
    ".ogg": "audio/ogg",
    ".wav": "audio/wav",
    ".mp4": "video/mp4",
    ".mov": "video/quicktime",
    ".m4v": "video/x-m4v",
    ".3gp": "video/3gpp",
    ".mkv": "video/x-matroska",
}


@dataclass(frozen=True)
class _MediaKindSpec:
    label: str
    max_bytes: int
    size_error: str
    extensions: dict[str, str]
    canonicalize: Callable[[str], str]
    magic_check: Callable[[bytes, str], bool]


def _canonical_photo_mime(mime_type: str) -> str:
    lowered = mime_type.strip().lower().split(";")[0]
    return "image/jpeg" if lowered == "image/jpg" else lowered


def _canonical_audio_mime(mime_type: str) -> str:
    lowered = mime_type.strip().lower().split(";")[0]
    if lowered in {"audio/m4a", "audio/x-m4a"}:
        return "audio/mp4"
    if lowered == "audio/mp3":
        return "audio/mpeg"
    return "audio/wav" if lowered == "audio/x-wav" else lowered


def _matches_photo_magic(data: bytes, mime_type: str) -> bool:
    if mime_type == "image/jpeg":
        return data.startswith(b"\xff\xd8\xff")
    if mime_type == "image/png":
        return data.startswith(b"\x89PNG\r\n\x1a\n")
    if mime_type == "image/webp":
        return len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP"
    return False


def _matches_audio_magic(data: bytes, mime_type: str) -> bool:
    if mime_type == "audio/mp4":
        return len(data) >= 12 and b"ftyp" in data[:16]
    if mime_type == "audio/aac":
        return data.startswith((b"\xff\xf1", b"\xff\xf9", b"ADIF"))
    if mime_type == "audio/mpeg":
        return data.startswith((b"ID3", b"\xff\xfb", b"\xff\xf3", b"\xff\xf2"))
    if mime_type == "audio/webm":
        return data.startswith(b"\x1a\x45\xdf\xa3")
    if mime_type == "audio/ogg":
        return data.startswith(b"OggS")
    if mime_type == "audio/wav":
        return len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WAVE"
    return False


_KIND_SPECS = {
    "photo": _MediaKindSpec(
        "Photo",
        MAX_PHOTO_BYTES,
        "Photo exceeds maximum size of 5 MB.",
        _PHOTO_EXTENSIONS,
        _canonical_photo_mime,
        _matches_photo_magic,
    ),
    "audio": _MediaKindSpec(
        "Audio note",
        MAX_AUDIO_BYTES,
        "Audio note exceeds maximum size of 10 MB.",
        _AUDIO_EXTENSIONS,
        _canonical_audio_mime,
        _matches_audio_magic,
    ),
    "video": _MediaKindSpec(
        "Video",
        MAX_VIDEO_BYTES,
        "Video exceeds maximum size of 10 MB.",
        VIDEO_EXTENSIONS,
        canonical_video_mime,
        matches_video_magic,
    ),
}


def decode_base64_payload(raw_data: str) -> tuple[bytes, str | None]:
    trimmed = raw_data.strip()
    if not trimmed:
        raise HTTPException(status_code=422, detail="Media payload cannot be empty.")
    inline_mime: str | None = None
    match = _DATA_URI_PREFIX.match(trimmed)
    if match:
        inline_mime = match.group(1).strip().lower()
        trimmed = trimmed[match.end() :]
    try:
        decoded = base64.b64decode(trimmed, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise HTTPException(status_code=422, detail="Invalid base64 media payload.") from exc
    if not decoded:
        raise HTTPException(status_code=422, detail="Decoded media payload is empty.")
    return decoded, inline_mime


def validate_raw_media_bytes(
    raw_bytes: bytes, mime_type: str | None, kind: str, *, enforce_size: bool = True
) -> tuple[bytes, str, str]:
    if not raw_bytes:
        raise HTTPException(status_code=422, detail="Media payload cannot be empty.")
    effective_mime = (mime_type or "").strip()
    if not effective_mime:
        raise HTTPException(status_code=422, detail="Media mime_type is required.")
    spec = _KIND_SPECS.get(kind)
    if spec is None:
        raise HTTPException(status_code=422, detail=f"Unsupported media kind: {kind}")
    canonical_mime = spec.canonicalize(effective_mime)
    if canonical_mime not in spec.extensions:
        raise HTTPException(status_code=422, detail=f"Unsupported {kind} mime_type: {effective_mime}")
    if enforce_size and len(raw_bytes) > spec.max_bytes:
        raise HTTPException(status_code=413, detail=spec.size_error)
    if not spec.magic_check(raw_bytes, canonical_mime):
        raise HTTPException(
            status_code=422, detail=f"{spec.label.split()[0]} bytes do not match declared mime_type {canonical_mime}."
        )
    return raw_bytes, canonical_mime, spec.extensions[canonical_mime]


def validate_media_payload(
    data_b64: str, mime_type: str | None, kind: str, *, enforce_size: bool = True
) -> tuple[bytes, str, str]:
    raw_bytes, inline_mime = decode_base64_payload(data_b64)
    effective_mime = (mime_type or inline_mime or "").strip()
    return validate_raw_media_bytes(raw_bytes, effective_mime, kind, enforce_size=enforce_size)
