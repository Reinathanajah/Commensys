"""OTP challenge model, cross-worker 3-tier Redis challenge storage, & login OTP orchestration."""

from __future__ import annotations

from dataclasses import dataclass, field
import hmac
import json
import logging
import secrets
import time
import uuid
from typing import Any

from fastapi import HTTPException

from ..cache import CONSUME_IF_MATCH_LUA, redis_client, safe_redis_call
from ..config import Settings, get_settings
from .email_mailer import EmailDeliveryError, send_otp_email

_LOGGER = logging.getLogger("commencys.otp.challenge_store")
_OTP_PAYLOAD_PREFIX = "otp:payload:"
DEV_BYPASS_OTP_CODE = "676767"


def matches_otp_code(submitted: str, expected: str, settings: Settings | None = None) -> bool:
    """Verify submitted 6-digit OTP against expected code or non-production mock bypass."""
    clean = submitted.strip()
    if hmac.compare_digest(clean, expected):
        return True
    cfg = settings or get_settings()
    return (not cfg.is_production_env) and hmac.compare_digest(clean, DEV_BYPASS_OTP_CODE)


@dataclass
class OtpChallenge:
    challenge_id: str
    purpose: str
    email: str
    username: str
    otp_code: str
    expires_at: float
    lookup_keys: tuple[str, ...]
    user_id: str | None = None
    phone: str | None = None
    attempts: int = 0
    max_attempts: int = 5
    extra: dict[str, Any] = field(default_factory=dict)


def generate_otp_code() -> str:
    """Generate a cryptographically random 6-digit numeric OTP."""
    return str(secrets.randbelow(900_000) + 100_000)


def _serialize_challenge(challenge: OtpChallenge) -> str:
    return json.dumps(
        {
            "challenge_id": challenge.challenge_id,
            "purpose": challenge.purpose,
            "email": challenge.email,
            "username": challenge.username,
            "otp_code": challenge.otp_code,
            "expires_at": challenge.expires_at,
            "lookup_keys": list(challenge.lookup_keys),
            "user_id": challenge.user_id,
            "phone": challenge.phone,
            "attempts": challenge.attempts,
            "max_attempts": challenge.max_attempts,
            "extra": challenge.extra,
        }
    )


def store_challenge(registry: dict[str, OtpChallenge], challenge: OtpChallenge) -> None:
    for key in challenge.lookup_keys:
        if (stale := registry.get(key)) is not None and stale is not challenge:
            pop_challenge(registry, stale)
    for key in challenge.lookup_keys:
        registry[key] = challenge
    ttl = max(1, int(challenge.expires_at - time.time()))
    blob = _serialize_challenge(challenge)
    pipe = redis_client.pipeline().set(f"otp:{challenge.purpose}:{challenge.challenge_id}", challenge.otp_code, ex=ttl)
    if challenge.user_id:
        pipe.set(f"otp:{challenge.purpose}:{challenge.user_id}", challenge.otp_code, ex=ttl)
        tracked = [
            f"otp:{challenge.purpose}:{challenge.challenge_id}",
            *[f"{_OTP_PAYLOAD_PREFIX}{k}" for k in challenge.lookup_keys],
        ]
        pipe.sadd(f"otp:user-keys:{challenge.user_id}", *tracked).expire(f"otp:user-keys:{challenge.user_id}", ttl)
    for key in challenge.lookup_keys:
        pipe.set(f"{_OTP_PAYLOAD_PREFIX}{key}", blob, ex=ttl)
    safe_redis_call(pipe.execute, list)


def pop_challenge(registry: dict[str, OtpChallenge], challenge: OtpChallenge) -> None:
    for key in challenge.lookup_keys:
        if registry.get(key) is challenge:
            registry.pop(key, None)
    keys = [
        f"otp:{challenge.purpose}:{challenge.challenge_id}",
        *[f"{_OTP_PAYLOAD_PREFIX}{k}" for k in challenge.lookup_keys],
    ]
    if challenge.user_id:
        keys.append(f"otp:{challenge.purpose}:{challenge.user_id}")
    safe_redis_call(lambda: redis_client.delete(*keys), lambda: 0)


def consume_challenge_redis(challenge: OtpChallenge, otp_code: str) -> None:
    consumed = safe_redis_call(
        lambda: int(
            redis_client.eval(
                CONSUME_IF_MATCH_LUA, 1, f"otp:{challenge.purpose}:{challenge.challenge_id}", otp_code.strip()
            )
            or 0
        ),
        lambda: 0,
    )
    extra_keys = [f"{_OTP_PAYLOAD_PREFIX}{k}" for k in challenge.lookup_keys]
    if challenge.user_id:
        extra_keys.append(f"otp:{challenge.purpose}:{challenge.user_id}")
    safe_redis_call(lambda: redis_client.delete(*extra_keys), lambda: 0)
    if consumed != 1:
        raise HTTPException(status_code=400, detail="OTP code already used or expired.")


def lookup_challenge(registry: dict[str, OtpChallenge], identifier: str) -> OtpChallenge | None:
    raw = identifier.strip()
    if (cached := registry.get(raw) or registry.get(raw.lower())) is not None:
        return cached
    for candidate in (raw, raw.lower()):
        key = f"{_OTP_PAYLOAD_PREFIX}{candidate}"
        raw_json = safe_redis_call(lambda k=key: redis_client.get(k), lambda: None)  # type: ignore[misc]
        if isinstance(raw_json, str) and raw_json:
            try:
                d = json.loads(raw_json)
                restored = OtpChallenge(
                    challenge_id=d["challenge_id"],
                    purpose=d["purpose"],
                    email=d["email"],
                    username=d["username"],
                    otp_code=d["otp_code"],
                    expires_at=float(d["expires_at"]),
                    lookup_keys=tuple(d["lookup_keys"]),
                    user_id=d.get("user_id"),
                    phone=d.get("phone"),
                    attempts=int(d.get("attempts", 0)),
                    max_attempts=int(d.get("max_attempts", 5)),
                    extra=dict(d.get("extra") or {}),
                )
                for key in restored.lookup_keys:
                    registry[key] = restored
                return restored
            except (json.JSONDecodeError, KeyError, TypeError, ValueError) as exc:
                _LOGGER.warning("Discarding corrupt OTP payload for %s: %s", candidate, type(exc).__name__)
                return None
    return None


def dispatch_login_otp(
    registry: dict[str, OtpChallenge],
    *,
    user: dict[str, Any],
    settings: Settings | None = None,
) -> dict[str, Any]:
    """Generate and email a single-use login OTP challenge; roll back if mail send fails."""
    cfg = settings or get_settings()
    email = str(user.get("email") or "").strip().lower()
    if not email:
        raise HTTPException(
            status_code=400,
            detail="Account has no registered email address for email OTP.",
        )
    challenge_id = f"otp_login_{uuid.uuid4().hex[:12]}"
    otp_code = generate_otp_code()
    ttl = max(60, int(cfg.otp_ttl_seconds))
    phone = str(user.get("phone") or "").strip() or None
    keys = tuple(k for k in (challenge_id, email, phone, str(user.get("username", "")).strip().lower()) if k)
    challenge = OtpChallenge(
        challenge_id=challenge_id,
        purpose="login",
        user_id=str(user["id"]),
        email=email,
        phone=phone,
        username=str(user["username"]),
        otp_code=otp_code,
        expires_at=time.time() + ttl,
        lookup_keys=keys,
    )
    store_challenge(registry, challenge)
    try:
        mail_res = send_otp_email(
            recipient=email,
            otp_code=otp_code,
            purpose="login",
            username=challenge.username,
            ttl_seconds=ttl,
            settings=cfg,
        )
    except EmailDeliveryError as exc:
        pop_challenge(registry, challenge)
        raise HTTPException(status_code=503, detail=f"Failed to deliver login OTP email: {exc}") from exc

    payload: dict[str, Any] = {
        "status": "otp_required",
        "otp_required": True,
        "purpose": "login",
        "challenge_id": challenge_id,
        "identifier": email,
        "email": email,
        "expires_in_s": ttl,
        "email_provider": mail_res.provider,
        "email_auth_enabled": bool(cfg.email_auth_enabled),
    }
    if cfg.otp_dev_hint_enabled:
        payload["dev_otp_hint"] = otp_code
    return payload


def verify_login_challenge(
    users: dict[str, dict[str, Any]],
    registry: dict[str, OtpChallenge],
    *,
    identifier: str,
    otp_code: str,
) -> dict[str, Any]:
    """Verify a pending login email OTP challenge atomically (single-use)."""
    challenge = lookup_challenge(registry, identifier)
    if challenge is None or challenge.purpose != "login":
        raise HTTPException(status_code=404, detail="No pending login OTP challenge found.")
    if time.time() > challenge.expires_at:
        pop_challenge(registry, challenge)
        raise HTTPException(status_code=400, detail="OTP code has expired.")
    challenge.attempts += 1
    if not matches_otp_code(otp_code, challenge.otp_code):
        if challenge.attempts >= challenge.max_attempts:
            pop_challenge(registry, challenge)
            raise HTTPException(status_code=400, detail="Too many invalid OTP attempts.")
        store_challenge(registry, challenge)
        raise HTTPException(status_code=400, detail="Invalid OTP code.")
    consume_challenge_redis(challenge, challenge.otp_code)
    pop_challenge(registry, challenge)
    user = users.get(str(challenge.user_id))
    if user is None:
        raise HTTPException(status_code=404, detail="User account no longer exists.")
    return user


def resolve_otp_request(
    users: dict[str, dict[str, Any]],
    pending: dict[str, Any],
    login_challenges: dict[str, OtpChallenge],
    *,
    identifier: str,
    purpose: str,
    find_user: Any,
    resend_pending: Any,
) -> tuple[dict[str, Any], dict[str, Any] | None]:
    from .accounts.registration import lookup_pending_entry

    raw = identifier.strip()
    if purpose in {"auto", "register"} and lookup_pending_entry(pending, raw) is not None:
        return resend_pending(pending, identifier=raw), None
    if purpose == "register":
        raise HTTPException(status_code=404, detail="No pending registration found.")
    existing = lookup_challenge(login_challenges, raw)
    target = users.get(str(existing.user_id)) if existing else find_user(raw)
    if target is None:
        raise HTTPException(status_code=404, detail="No account found for OTP request.")
    return dispatch_login_otp(login_challenges, user=target), target
