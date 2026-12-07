# Backward-compatible facade for Commencys user auth, JWT, and JIT elevation.
from __future__ import annotations

from .auth.crypto import _scrypt_cost_n, hash_password, verify_password
from .auth.seed_users import default_seed_users as _default_seed_users
from .auth.service import AuthService, auth_service
from .auth.validators import (
    public_user,
    validate_instagram_handle,
    validate_whatsapp_number,
)

__all__ = [
    "AuthService",
    "_default_seed_users",
    "_scrypt_cost_n",
    "auth_service",
    "hash_password",
    "public_user",
    "validate_instagram_handle",
    "validate_whatsapp_number",
    "verify_password",
]
