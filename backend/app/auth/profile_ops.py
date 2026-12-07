from __future__ import annotations

from collections.abc import Mapping
from datetime import datetime, UTC
from typing import Any

from fastapi import HTTPException

from .crypto import hash_password, verify_password
from .social_links_validator import (
    normalize_facebook_link,
    normalize_instagram_link,
    normalize_linkedin_link,
    verify_social_profile_live,
)
from .validators import (
    normalize_phone_key,
    validate_avatar_data,
    validate_whatsapp_number,
)


def _validate_social_if_changed(
    platform: str,
    raw: str | None,
    existing_value: str | None,
) -> str | None:
    if raw is None:
        return None
    if not raw.strip():
        return ""
    normalizers = {
        "linkedin": normalize_linkedin_link,
        "instagram": normalize_instagram_link,
        "facebook": normalize_facebook_link,
    }
    norm = normalizers[platform](raw)
    if norm is None:
        return ""
    prev = str(existing_value or "").strip()
    if prev and norm.stored_value.lower() == prev.lower():
        return norm.stored_value
    return verify_social_profile_live(norm)


def validate_profile_update_fields(
    *,
    existing_user: Mapping[str, Any] | None = None,
    phone: str | None = None,
    linkedin: str | None = None,
    instagram: str | None = None,
    facebook: str | None = None,
    avatar_data: str | None = None,
) -> dict[str, str | None]:
    if phone is not None and not phone.strip():
        raise HTTPException(status_code=422, detail="Nomor telepon wajib diisi (+62).")
    prev = existing_user or {}
    return {
        "phone": validate_whatsapp_number(phone) if phone is not None else None,
        "linkedin": _validate_social_if_changed("linkedin", linkedin, prev.get("linkedin")),
        "instagram": _validate_social_if_changed("instagram", instagram, prev.get("instagram")),
        "facebook": _validate_social_if_changed("facebook", facebook, prev.get("facebook")),
        "avatar_data": validate_avatar_data(avatar_data) if avatar_data is not None else None,
    }


def apply_profile_update(
    users: dict[str, dict[str, Any]],
    user_id: str,
    *,
    display_name: str | None = None,
    bio: str | None = None,
    phone: str | None = None,
    linkedin: str | None = None,
    instagram: str | None = None,
    facebook: str | None = None,
    avatar_data: str | None = None,
    prevalidated: Mapping[str, str | None] | None = None,
) -> dict[str, Any]:
    validated = (
        dict(prevalidated)
        if prevalidated is not None
        else validate_profile_update_fields(
            existing_user=users.get(user_id),
            phone=phone,
            linkedin=linkedin,
            instagram=instagram,
            facebook=facebook,
            avatar_data=avatar_data,
        )
    )
    clean_phone = validated.get("phone")
    clean_li = validated.get("linkedin")
    clean_ig = validated.get("instagram")
    clean_fb = validated.get("facebook")
    clean_avatar = validated.get("avatar_data")
    user = users.get(user_id)
    if user is None:
        raise HTTPException(status_code=404, detail="User not found.")
    if clean_phone:
        phone_key = normalize_phone_key(clean_phone)
        for uid, other in users.items():
            if uid != user_id and phone_key and normalize_phone_key(other.get("phone")) == phone_key:
                raise HTTPException(status_code=409, detail="Nomor WhatsApp sudah terdaftar oleh akun lain.")
    if display_name is not None:
        trimmed = display_name.strip()
        if not trimmed:
            raise HTTPException(status_code=422, detail="Display name cannot be blank.")
        user["display_name"] = trimmed[:50]
    if bio is not None:
        user["bio"] = bio.strip()[:120]
    if clean_phone is not None:
        user["phone"] = clean_phone or None
    if clean_li is not None:
        user["linkedin"] = clean_li or None
    if clean_ig is not None:
        user["instagram"] = clean_ig or None
    if clean_fb is not None:
        user["facebook"] = clean_fb or None
    if clean_avatar is not None:
        user["avatar_data"] = clean_avatar or None
    user["updated_at"] = datetime.now(UTC).isoformat()
    return dict(user)


def apply_password_change(
    users: dict[str, dict[str, Any]],
    user_id: str,
    *,
    current_password: str,
    new_password: str,
) -> dict[str, Any]:
    user = users.get(user_id)
    if user is None:
        raise HTTPException(status_code=404, detail="User not found.")
    if not verify_password(current_password, str(user.get("password_hash") or "")):
        raise HTTPException(status_code=401, detail="Kata sandi saat ini salah.")
    if len(new_password.strip()) < 8:
        raise HTTPException(status_code=422, detail="Kata sandi baru minimal 8 karakter.")
    user["password_hash"] = hash_password(new_password)
    user["updated_at"] = datetime.now(UTC).isoformat()
    return dict(user)


def remove_user_account(
    users: dict[str, dict[str, Any]],
    user_id: str,
    *,
    password: str | None = None,
    confirmed: bool = False,
) -> dict[str, Any]:
    user = users.get(user_id)
    if user is None:
        raise HTTPException(status_code=404, detail="User not found.")
    if password is not None:
        if not verify_password(password, str(user.get("password_hash") or "")):
            raise HTTPException(status_code=401, detail="Konfirmasi kata sandi salah.")
    elif not confirmed:
        raise HTTPException(status_code=400, detail="Konfirmasi penghapusan akun diperlukan.")
    if user.get("role") == "admin":
        admin_count = sum(1 for u in users.values() if u.get("role") == "admin")
        if admin_count <= 1:
            raise HTTPException(status_code=400, detail="The last admin account cannot be deleted.")
    if user.get("protected"):
        raise HTTPException(status_code=403, detail="Protected canonical accounts cannot be deleted.")
    return users.pop(user_id)


def suspend_user_account(users: dict[str, dict[str, Any]], user_id: str) -> dict[str, Any] | None:
    """Mark non-protected user unverified/suspended and return a snapshot to persist."""
    user = users.get(user_id)
    if user is None or user.get("protected"):
        return None
    user["verified"] = False
    return dict(user)
