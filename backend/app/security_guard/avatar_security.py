"""Default avatar color palette and strict raster avatar validation."""

from __future__ import annotations

import base64
import binascii
import hashlib
import re
from typing import Any
from collections.abc import Mapping

MAX_AVATAR_BYTES = 1_500_000
MAX_AVATAR_URI_LEN = 2_000_000
MAX_AVATAR_DIMENSION = 4096

HOME_EPITHETS: tuple[str, ...] = (
    "Sniveling Veteran",
    "Raincoat Pathfinder",
    "Nightshift Neighbor",
    "Coffee-Fueled Scout",
    "Sidewalk Navigator",
    "Crosswalk Watcher",
    "Umbrella Tactician",
    "Midnight Lamp Helper",
    "Cornerstone Local",
    "Stormwatch Regular",
    "Lantern Carrier",
    "Calm Signal Runner",
)

DEFAULT_AVATAR_COLORS: tuple[str, ...] = (
    "#1D4ED8",
    "#0E295E",
    "#0369A1",
    "#0F766E",
    "#3730A3",
    "#1E40AF",
    "#0E7490",
    "#334155",
)

_AVATAR_DATA_URI_RE = re.compile(
    r"^data:image/(png|jpeg|jpg|webp);base64,([A-Za-z0-9+/=\s]+)$",
    flags=re.IGNORECASE,
)
_POLYGLOT_MARKER_RE = re.compile(
    rb"<script|</script|<svg|<!doctype|<html|<iframe|<object|<embed|<\?php|"
    rb"javascript:|vbscript:|on(?:error|load|click|mouseover)\s*=",
    flags=re.IGNORECASE,
)


def resolve_default_avatar_color(user: Mapping[str, Any] | str | None) -> str:
    """Deterministic WCAG-AA verified color paired with white foreground when avatar is unset."""
    raw = (
        (user.get("id") or user.get("username") or user.get("display_name") or "")
        if isinstance(user, Mapping)
        else str(user or "")
    )
    key = str(raw).strip().lstrip("@").lower() or "commensys"
    checksum = sum(ord(ch) for ch in key)
    return DEFAULT_AVATAR_COLORS[checksum % len(DEFAULT_AVATAR_COLORS)]


def resolve_home_epithet(user: Mapping[str, Any] | str | None) -> str:
    """Deterministic civic epithet derived per user id without DB schema changes."""
    raw = (
        (user.get("id") or user.get("username") or user.get("display_name") or "")
        if isinstance(user, Mapping)
        else str(user or "")
    )
    key = str(raw).strip().lower() or "commensys"
    digest = hashlib.sha256(key.encode("utf-8")).digest()
    idx = int.from_bytes(digest[:4], "big") % len(HOME_EPITHETS)
    return HOME_EPITHETS[idx]


def _canonical_mime_sub(raw_sub: str) -> str:
    lowered = raw_sub.strip().lower()
    return "jpeg" if lowered == "jpg" else lowered


def _matches_raster_magic(data: bytes, mime_sub: str) -> bool:
    if mime_sub == "png":
        return data.startswith(b"\x89PNG\r\n\x1a\n")
    if mime_sub == "jpeg":
        return data.startswith(b"\xff\xd8\xff")
    if mime_sub == "webp":
        return len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP"
    return False


def _validate_dimensions_if_present(data: bytes, mime_sub: str) -> None:
    if mime_sub == "png" and len(data) >= 24 and data[12:16] == b"IHDR":
        width = int.from_bytes(data[16:20], "big")
        height = int.from_bytes(data[20:24], "big")
        if width < 1 or height < 1 or width > MAX_AVATAR_DIMENSION or height > MAX_AVATAR_DIMENSION:
            raise ValueError("Dimensi gambar avatar tidak valid atau melebihi batas aman.")


def sanitize_validated_avatar_data(raw: str | None) -> str | None:
    """Validate static raster image data URI using strict magic bytes and polyglot checks."""
    if raw is None:
        return None
    trimmed = raw.strip()
    if not trimmed:
        return ""
    if len(trimmed) > MAX_AVATAR_URI_LEN:
        raise ValueError("Ukuran gambar avatar melebihi batas maksimal 1.5 MB.")
    match = _AVATAR_DATA_URI_RE.match(trimmed)
    if not match:
        raise ValueError("Format avatar harus data URI gambar PNG, JPEG, atau WebP valid.")
    payload = re.sub(r"\s+", "", match.group(2))
    try:
        decoded = base64.b64decode(payload, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise ValueError("Data base64 avatar tidak valid.") from exc
    if not decoded or len(decoded) > MAX_AVATAR_BYTES:
        raise ValueError("Ukuran gambar avatar melebihi batas maksimal 1.5 MB.")
    mime_sub = _canonical_mime_sub(match.group(1))
    if not _matches_raster_magic(decoded, mime_sub):
        raise ValueError("Isi biner avatar tidak sesuai dengan tipe gambar yang dideklarasikan.")
    if _POLYGLOT_MARKER_RE.search(decoded):
        raise ValueError("Konten berbahaya terdeteksi di dalam berkas gambar avatar.")
    _validate_dimensions_if_present(decoded, mime_sub)
    return f"data:image/{mime_sub};base64,{payload}"
