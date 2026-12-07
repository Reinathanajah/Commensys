from __future__ import annotations

import re
from typing import Any
from collections.abc import Mapping

from backend.app.security_guard.avatar_security import (
    sanitize_validated_avatar_data,
)
from .social_links_validator import validate_social_link

_CONTROL_OR_BIDI_RE = re.compile(r"[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e]")
_ID_PHONE_CANONICAL_RE = re.compile(r"^\+62[1-9][0-9]{4,13}$")


def sanitize_indonesian_phone(raw: str | None, *, required: bool = True) -> str:
    """Reject injection/control characters and normalize Indonesia phone numbers to +62."""
    if raw is None or not str(raw).strip():
        if required:
            raise ValueError("Nomor telepon Indonesia (+62) wajib diisi.")
        return ""
    text = str(raw).strip()
    if _CONTROL_OR_BIDI_RE.search(text) or re.search(r"[^0-9+\-\s()]", text):
        raise ValueError("Nomor telepon hanya boleh berisi angka dan simbol telepon aman (+62).")
    compact = re.sub(r"[\s\-()]", "", text)
    if compact.startswith("+62"):
        normalized = "+62" + compact[3:].lstrip("0")
    elif compact.startswith("62"):
        normalized = "+62" + compact[2:].lstrip("0")
    elif compact.startswith("0"):
        normalized = "+62" + compact[1:].lstrip("0")
    elif compact.startswith("8"):
        normalized = "+62" + compact
    else:
        raise ValueError("Gunakan awalan Indonesia (+62 atau 08) yang valid.")
    if not _ID_PHONE_CANONICAL_RE.match(normalized):
        raise ValueError("Nomor telepon Indonesia (+62) minimal 5 digit setelah +62 (contoh: +628123456789).")
    return normalized


def normalize_phone_key(raw: str | None) -> str | None:
    if not raw or not raw.strip():
        return None
    digits = re.sub(r"[\s\-()]", "", raw.strip())
    if digits.startswith("+620"):
        return "+62" + digits[4:].lstrip("0")
    if digits.startswith("08"):
        return "+62" + digits[1:]
    if digits.startswith("628"):
        return "+" + digits
    return digits


def phones_match(provided: str | None, registered: str | None) -> bool:
    """Compare optional login phone against stored account phone using canonical Indonesian normalization."""
    if not provided or not provided.strip() or not registered or not str(registered).strip():
        return True
    left = normalize_phone_key(provided) or provided.strip()
    right = normalize_phone_key(str(registered)) or str(registered).strip()
    return left == right


def validate_avatar_data(raw: str | None) -> str | None:
    return sanitize_validated_avatar_data(raw)


def validate_whatsapp_number(raw: str | None) -> str | None:
    if raw is None:
        return None
    trimmed = raw.strip()
    if not trimmed:
        return ""
    if re.search(r"[^0-9+\-\s()]", trimmed):
        raise ValueError("Nomor WhatsApp tidak valid.")
    digits_only = re.sub(r"[\s\-()]", "", trimmed)
    if not re.match(r"^(?:08[1-9][0-9]{7,11}|\+?628[1-9][0-9]{7,11}|\+[1-9][0-9]{8,14})$", digits_only):
        raise ValueError("Format nomor WhatsApp harus valid (contoh: +6281... atau 081...).")
    return digits_only


def validate_instagram_handle(raw: str | None, *, verify_live: bool | None = None) -> str | None:
    return validate_social_link("instagram", raw, verify_live=verify_live)


def validate_linkedin_url(raw: str | None, *, verify_live: bool | None = None) -> str | None:
    return validate_social_link("linkedin", raw, verify_live=verify_live)


def validate_facebook_url(raw: str | None, *, verify_live: bool | None = None) -> str | None:
    return validate_social_link("facebook", raw, verify_live=verify_live)


def public_user(user: Mapping[str, Any]) -> dict[str, Any]:
    return {
        "id": user["id"],
        "username": user["username"],
        "display_name": user.get("display_name") or user["username"],
        "role": user["role"],
        "phone": user.get("phone"),
        "email": user.get("email"),
        "verified": bool(user.get("verified", True)),
        "bio": user.get("bio") or "",
        "linkedin": user.get("linkedin") or "",
        "instagram": user.get("instagram") or "",
        "facebook": user.get("facebook") or "",
        "avatar_data": user.get("avatar_data"),
        "is_dummy": bool(user.get("is_dummy", False)),
        "protected": bool(user.get("protected", False)),
        "initial_lat": user.get("initial_lat"),
        "initial_lng": user.get("initial_lng"),
        "created_at": user.get("created_at"),
        "updated_at": user.get("updated_at"),
    }
