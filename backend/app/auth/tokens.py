"""JWT access token construction/verification and single-use admin JIT token elevation."""

from __future__ import annotations

import logging
import time
from typing import Any
from collections.abc import Mapping
import uuid

from fastapi import HTTPException
import jwt

from ..cache import CONSUME_IF_MATCH_LUA, redis_client, safe_redis_call, session_micro_cache
from ..cache.transport import RedisTransportError
from ..config import get_settings
from ..security_guard.avatar_security import resolve_default_avatar_color, resolve_home_epithet
from .crypto import verify_password
from .validators import public_user

_LOGGER = logging.getLogger("commencys.auth.tokens")


def _active_jwt_kid(settings: Any) -> str:
    return (str(getattr(settings, "auth_jwt_key_id", "") or "").strip()) or "v1"


def _candidate_jwt_secrets(token: str, settings: Any) -> list[str]:
    """Resolve ordered HS256 secrets by JWT 'kid' header for zero-downtime dual-key rotation."""
    active_secret = settings.auth_jwt_secret.get_secret_value()
    active_kid = _active_jwt_kid(settings)
    prev_secret_obj = getattr(settings, "auth_jwt_previous_secret", None)
    prev_secret = prev_secret_obj.get_secret_value().strip() if prev_secret_obj is not None else ""
    prev_kid = str(getattr(settings, "auth_jwt_previous_key_id", "") or "").strip()

    try:
        header = jwt.get_unverified_header(token)
    except jwt.PyJWTError:
        return [s for s in (active_secret, prev_secret) if s]

    raw_kid = header.get("kid")
    if isinstance(raw_kid, str) and raw_kid.strip():
        kid = raw_kid.strip()
        if kid == active_kid:
            return [active_secret] if active_secret else []
        if prev_secret and (not prev_kid or kid == prev_kid):
            return [prev_secret]
        return []
    # Legacy pre-kid tokens verify against active key first, then previous key during rotation overlap.
    return [s for s in (active_secret, prev_secret) if s]


def _decode_jwt_with_rotation(
    token: str,
    settings: Any,
    *,
    options: Any = None,
    audience: str | None = None,
    issuer: str | None = None,
) -> dict[str, Any]:
    candidates = _candidate_jwt_secrets(token, settings)
    if not candidates:
        raise jwt.InvalidTokenError("Unknown JWT signing key id (kid).")
    last_exc: jwt.PyJWTError | None = None
    for secret in candidates:
        try:
            kwargs: dict[str, Any] = {"algorithms": ["HS256"], "options": options}
            if audience is not None:
                kwargs["audience"] = audience
            if issuer is not None:
                kwargs["issuer"] = issuer
            return dict(jwt.decode(token, secret, **kwargs))
        except jwt.PyJWTError as exc:
            last_exc = exc
    raise last_exc or jwt.InvalidTokenError("JWT signature verification failed.")


def build_auth_payload(user: Mapping[str, Any], *, survey: Mapping[str, Any] | None = None) -> dict[str, Any]:
    settings = get_settings()
    now = int(time.time())
    jti = uuid.uuid4().hex
    payload = {
        "sub": user["id"],
        "username": user["username"],
        "display_name": user.get("display_name") or user["username"],
        "role": user["role"],
        "phone": user.get("phone"),
        "email": user.get("email"),
        "verified": bool(user.get("verified", True)),
        "iat": now,
        "exp": now + settings.auth_jwt_ttl_s,
        "jti": jti,
    }
    token = jwt.encode(
        payload,
        settings.auth_jwt_secret.get_secret_value(),
        algorithm="HS256",
        headers={"kid": _active_jwt_kid(settings)},
    )
    session_micro_cache.register_session(str(user["id"]), jti, ttl_s=settings.auth_jwt_ttl_s)
    out: dict[str, Any] = {
        "access_token": token,
        "token_type": "bearer",
        "expires_in": settings.auth_jwt_ttl_s,
        "user": public_user(user),
        "avatar_color": resolve_default_avatar_color(user),
        "home_epithet": resolve_home_epithet(user),
    }
    if survey is not None:
        out["survey"] = dict(survey)
    return out


def decode_access_claims(token: str, *, verify_exp: bool = True) -> Mapping[str, Any] | None:
    settings = get_settings()
    options: Any = None if verify_exp else {"verify_exp": False}
    try:
        decoded = _decode_jwt_with_rotation(token, settings, options=options)
    except jwt.PyJWTError:
        return None
    if decoded.get("is_jit"):
        return None
    return decoded


def encode_jit_token(user: Mapping[str, Any]) -> tuple[dict[str, Any], str]:
    settings = get_settings()
    now = int(time.time())
    jti = uuid.uuid4().hex
    payload = {
        "sub": user["id"],
        "username": user["username"],
        "role": "admin",
        "is_jit": True,
        "aud": "commencys-admin-action",
        "iss": "commencys-api",
        "iat": now,
        "exp": now + settings.jit_ttl_s,
        "jti": jti,
    }
    token = jwt.encode(
        payload,
        settings.auth_jwt_secret.get_secret_value(),
        algorithm="HS256",
        headers={"kid": _active_jwt_kid(settings)},
    )
    return {"jit_token": token, "expires_in": settings.jit_ttl_s, "jti": jti}, jti


def decode_jit_jti(jit_token: str, expected_user_id: str) -> str:
    settings = get_settings()
    try:
        decoded = _decode_jwt_with_rotation(
            jit_token,
            settings,
            audience="commencys-admin-action",
            issuer="commencys-api",
        )
    except jwt.PyJWTError as exc:
        raise HTTPException(status_code=403, detail="Invalid or expired JIT token.") from exc

    if not decoded.get("is_jit") or decoded.get("sub") != expected_user_id:
        raise HTTPException(status_code=403, detail="Invalid JIT token subject.")
    jti = str(decoded.get("jti") or "")
    if not jti:
        raise HTTPException(status_code=403, detail="Invalid JIT token identifier.")
    return jti


def issue_admin_jit_token(
    users: Mapping[str, Mapping[str, Any]],
    active_jit: dict[str, str],
    user_id: str,
    password: str,
) -> dict[str, Any]:
    user = users.get(user_id)
    if user is None or user.get("role") != "admin":
        raise HTTPException(status_code=403, detail="Admin privilege required for JIT elevation.")
    if not verify_password(password, str(user.get("password_hash") or "")):
        raise HTTPException(status_code=401, detail="Invalid admin password for JIT verification.")
    payload, jti = encode_jit_token(user)
    uid = str(user["id"])
    ttl = max(1, int(get_settings().jit_ttl_s))
    stored_remote = safe_redis_call(lambda: redis_client.set(f"jit:token:{jti}", uid, ex=ttl), lambda: "FAIL")
    origin = "redis" if stored_remote == "OK" else "mem"
    active_jit[jti] = f"{uid}|{origin}"
    return payload


def consume_admin_jit_token(active_jit: dict[str, str], jit_token: str, expected_user_id: str) -> str:
    jti = decode_jit_jti(jit_token, expected_user_id)
    raw_entry = active_jit.pop(jti, None) or ""
    owner_id, _, origin = raw_entry.partition("|")
    owner_id = owner_id or raw_entry
    try:
        redis_consumed = int(redis_client.eval(CONSUME_IF_MATCH_LUA, 1, f"jit:token:{jti}", str(expected_user_id)) or 0)
        allowed = redis_consumed == 1 or (origin == "mem" and owner_id == expected_user_id)
    except (RedisTransportError, OSError, TimeoutError, RuntimeError, ValueError, TypeError) as exc:
        _LOGGER.warning("JIT Redis eval unavailable; falling back to local registry (%s)", type(exc).__name__)
        allowed = owner_id == expected_user_id
    if not allowed:
        raise HTTPException(status_code=403, detail="JIT token already used or expired.")
    return jti
