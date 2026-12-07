"""Managed CRUD operations for operator-created dummy and QA user accounts."""

from __future__ import annotations

import uuid
from datetime import datetime, UTC
from typing import Any

from fastapi import HTTPException

from backend.app.auth.crypto import hash_password
from backend.app.auth.seed_users import canonical_protected_ids
from backend.app.auth.validators import validate_instagram_handle, validate_whatsapp_number


def _assert_unique_contact(
    users: dict[str, dict[str, Any]],
    *,
    email: str | None,
    phone: str | None,
    exclude_user_id: str | None = None,
) -> None:
    if email:
        lower_email = email.lower()
        if any(
            uid != exclude_user_id and str(u.get("email") or "").strip().lower() == lower_email
            for uid, u in users.items()
        ):
            raise HTTPException(status_code=409, detail="Email is already registered.")
    if phone:
        if any(uid != exclude_user_id and str(u.get("phone") or "").strip() == phone for uid, u in users.items()):
            raise HTTPException(status_code=409, detail="Phone number is already registered.")


def create_managed_user(
    users: dict[str, dict[str, Any]],
    *,
    username: str | None = None,
    password: str,
    role: str = "volunteer",
    display_name: str | None = None,
    phone: str | None = None,
    email: str | None = None,
    verified: bool = True,
    initial_lat: float | None = None,
    initial_lng: float | None = None,
    is_dummy: bool = True,
) -> dict[str, Any]:
    """Create and insert a new managed/dummy account after uniqueness validation."""
    effective_dummy = False if role == "admin" else bool(is_dummy)
    clean_phone = validate_whatsapp_number(phone) if phone else None
    clean_email = (email or "").strip() or None
    prefix = "usr_adm_" if role == "admin" else ("usr_dummy_" if effective_dummy else "usr_")
    user_id = f"{prefix}{uuid.uuid4().hex[:10]}"
    raw_username = (username or "").strip()
    if role != "admin" and not raw_username:
        raise HTTPException(status_code=422, detail="Username is required for non-admin users.")
    clean_username = raw_username or user_id
    if any(str(u.get("username", "")).lower() == clean_username.lower() for u in users.values()):
        raise HTTPException(status_code=409, detail="Username is already registered.")
    _assert_unique_contact(users, email=clean_email, phone=clean_phone)
    now_iso = datetime.now(UTC).isoformat()
    record: dict[str, Any] = {
        "id": user_id,
        "username": clean_username,
        "display_name": (display_name or "").strip() or clean_username,
        "password_hash": hash_password(password),
        "phone": clean_phone,
        "email": clean_email,
        "role": role,
        "verified": bool(verified),
        "bio": "",
        "instagram": "",
        "avatar_data": None,
        "is_dummy": effective_dummy,
        "protected": False,
        "initial_lat": initial_lat,
        "initial_lng": initial_lng,
        "created_at": now_iso,
        "updated_at": now_iso,
    }
    users[user_id] = record
    return dict(record)


def update_managed_user(
    users: dict[str, dict[str, Any]],
    user_id: str,
    *,
    dummy_only: bool = False,
    **updates: Any,
) -> dict[str, Any]:
    """Patch fields on an existing managed user while guarding canonical accounts."""
    user = users.get(user_id)
    if user is None:
        raise HTTPException(status_code=404, detail="User not found.")
    is_protected = bool(user.get("protected")) or user_id in canonical_protected_ids()
    if dummy_only and (is_protected or not user.get("is_dummy", False)):
        raise HTTPException(status_code=403, detail="Canonical or non-dummy user cannot be modified here.")
    if is_protected and updates.get("role") not in (None, user.get("role")):
        raise HTTPException(status_code=403, detail="Cannot change role of a canonical protected user.")
    if user.get("role") == "admin" and updates.get("role") not in (None, "admin"):
        if sum(1 for u in users.values() if u.get("role") == "admin") <= 1:
            raise HTTPException(status_code=409, detail="The last admin account cannot be demoted.")
    clean_phone = validate_whatsapp_number(str(updates["phone"])) if updates.get("phone") is not None else None
    clean_email = (str(updates["email"]).strip() or None) if updates.get("email") is not None else None
    _assert_unique_contact(users, email=clean_email, phone=clean_phone, exclude_user_id=user_id)
    if updates.get("display_name") is not None:
        user["display_name"] = str(updates["display_name"]).strip() or user["username"]
    if updates.get("password") is not None:
        user["password_hash"] = hash_password(str(updates["password"]))
    if updates.get("role") is not None:
        user["role"] = str(updates["role"])
    if updates.get("phone") is not None:
        user["phone"] = clean_phone
    if updates.get("email") is not None:
        user["email"] = clean_email
    if updates.get("verified") is not None:
        user["verified"] = bool(updates["verified"])
    for coord_key in ("initial_lat", "initial_lng"):
        if updates.get(coord_key) is not None:
            user[coord_key] = float(updates[coord_key])
    if updates.get("instagram") is not None:
        user["instagram"] = validate_instagram_handle(str(updates["instagram"])) or ""
    user["updated_at"] = datetime.now(UTC).isoformat()
    return dict(user)


def delete_managed_user(
    users: dict[str, dict[str, Any]],
    user_id: str,
    *,
    force: bool = False,
    dummy_only: bool = False,
) -> dict[str, Any]:
    """Delete a managed/dummy user unless guarded by canonical protection rules."""
    user = users.get(user_id)
    if user is None:
        raise HTTPException(status_code=404, detail="User not found.")
    is_protected = bool(user.get("protected")) or user_id in canonical_protected_ids()
    if dummy_only and (is_protected or not user.get("is_dummy", False)):
        raise HTTPException(status_code=403, detail="Canonical or non-dummy account cannot be deleted here.")
    if is_protected and not force:
        raise HTTPException(status_code=400, detail="Protected canonical account requires force=true to delete.")
    if user.get("role") == "admin" and sum(1 for u in users.values() if u.get("role") == "admin") <= 1:
        raise HTTPException(status_code=409, detail="The last admin account cannot be deleted.")
    return users.pop(user_id)
