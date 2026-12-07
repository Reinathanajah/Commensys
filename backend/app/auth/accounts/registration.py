from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, UTC
import json
import time
import uuid
from typing import Any
from collections.abc import Callable, Mapping

from fastapi import HTTPException

from ...cache import redis_client, safe_redis_call
from ...config import Settings, get_settings
from ..crypto import hash_password
from ..email_mailer import EmailDeliveryError, send_otp_email
from ..otp_service import generate_otp_code, matches_otp_code
from ..validators import normalize_phone_key, sanitize_indonesian_phone

_REDIS_PREFIX = "otp:reg:pending:"


@dataclass
class PendingRegistration:
    challenge_id: str
    user: dict[str, Any]
    otp_code: str
    expires_at: float
    lookup_keys: tuple[str, ...]
    attempts: int = 0
    max_attempts: int = 5


def clear_pending_keys(pending: dict[str, PendingRegistration], entry: PendingRegistration) -> None:
    for key in entry.lookup_keys:
        if pending.get(key) is entry:
            pending.pop(key, None)
    safe_redis_call(lambda: redis_client.delete(*[f"{_REDIS_PREFIX}{k}" for k in entry.lookup_keys]), lambda: 0)


def store_pending_entry(pending: dict[str, PendingRegistration], entry: PendingRegistration) -> None:
    for key in entry.lookup_keys:
        if (stale := pending.get(key)) is not None and stale is not entry:
            clear_pending_keys(pending, stale)
    for key in entry.lookup_keys:
        pending[key] = entry
    ttl = max(1, int(entry.expires_at - time.time()))
    blob = json.dumps(
        {
            "challenge_id": entry.challenge_id,
            "user": entry.user,
            "otp_code": entry.otp_code,
            "expires_at": entry.expires_at,
            "lookup_keys": list(entry.lookup_keys),
            "attempts": entry.attempts,
            "max_attempts": entry.max_attempts,
        }
    )
    pipe = redis_client.pipeline()
    for key in entry.lookup_keys:
        pipe.set(f"{_REDIS_PREFIX}{key}", blob, ex=ttl)
    safe_redis_call(pipe.execute, list)


def lookup_pending_entry(pending: dict[str, PendingRegistration], identifier: str) -> PendingRegistration | None:
    raw = identifier.strip()
    candidates = [raw, raw.lower()]
    p_key = normalize_phone_key(raw)
    if p_key and p_key.startswith("+62") and len(p_key) >= 8:
        candidates.extend([p_key, f"0{p_key[3:]}", p_key[1:]])
    for candidate in candidates:
        if (entry := pending.get(candidate)) is not None:
            return entry
    for candidate in candidates:
        r_key = f"{_REDIS_PREFIX}{candidate}"
        raw_json = safe_redis_call(lambda k=r_key: redis_client.get(k), lambda: None)  # type: ignore[misc]
        if isinstance(raw_json, str) and raw_json:
            try:
                data = json.loads(raw_json)
                restored = PendingRegistration(
                    challenge_id=data["challenge_id"],
                    user=dict(data["user"]),
                    otp_code=data["otp_code"],
                    expires_at=float(data["expires_at"]),
                    lookup_keys=tuple(data["lookup_keys"]),
                    attempts=int(data.get("attempts", 0)),
                    max_attempts=int(data.get("max_attempts", 5)),
                )
                for k in restored.lookup_keys:
                    pending[k] = restored
                return restored
            except (json.JSONDecodeError, KeyError, TypeError, ValueError):
                return None
    return None


def assert_unique_user_fields(users: Mapping[str, dict[str, Any]], *, username: str, email: str, phone: str) -> None:
    u_low, e_low = username.strip().lower(), email.strip().lower()
    p_key = normalize_phone_key(phone) or phone.strip()
    for existing in users.values():
        if str(existing.get("username", "")).lower() == u_low:
            raise HTTPException(status_code=409, detail="Username is already registered.")
        if existing.get("email") and str(existing["email"]).lower() == e_low:
            raise HTTPException(status_code=409, detail="Email is already registered.")
        ex_phone = normalize_phone_key(str(existing.get("phone") or "")) or str(existing.get("phone") or "").strip()
        if ex_phone and p_key and ex_phone == p_key:
            raise HTTPException(status_code=409, detail="Phone number is already registered.")


def otp_response_meta(entry: PendingRegistration, *, ttl: int, provider: str, cfg: Settings) -> dict[str, Any]:
    resp: dict[str, Any] = {
        "status": "otp_sent",
        "purpose": "register",
        "challenge_id": entry.challenge_id,
        "identifier": entry.user.get("phone") or entry.user["email"],
        "email": entry.user["email"],
        "expires_in_s": ttl,
        "email_provider": provider,
        "email_auth_enabled": bool(cfg.email_auth_enabled),
    }
    if cfg.otp_dev_hint_enabled:
        resp["dev_otp_hint"] = entry.otp_code
    return resp


def build_new_user_record(
    *, user_id: str, username: str, phone: str, email: str, password: str, now_iso: str
) -> dict[str, Any]:
    return {
        "id": user_id,
        "username": username,
        "display_name": username,
        "password_hash": hash_password(password),
        "phone": phone,
        "email": email,
        "role": "reporter",
        "verified": True,
        "bio": "",
        "linkedin": "",
        "instagram": "",
        "facebook": "",
        "avatar_data": None,
        "is_dummy": False,
        "protected": False,
        "initial_lat": None,
        "initial_lng": None,
        "created_at": now_iso,
        "updated_at": now_iso,
    }


def enqueue_registration(
    users: dict[str, dict[str, Any]],
    pending: dict[str, PendingRegistration],
    *,
    username: str,
    phone: str | None = None,
    email: str,
    password: str,
    consent: Mapping[str, Any] | None = None,
    settings: Settings | None = None,
    cooldown_checker: Callable[[str], None] | None = None,
) -> dict[str, Any]:
    cfg = settings or get_settings()
    if cfg.require_registration_consent and not (consent and consent.get("accepted") is True):
        raise HTTPException(
            status_code=422,
            detail="Persetujuan Kebijakan Privasi dan Syarat & Ketentuan wajib diberikan.",
        )
    raw_phone = str(phone or "").strip()
    if raw_phone and raw_phone != "+62":
        try:
            clean_phone = sanitize_indonesian_phone(raw_phone, required=True)
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc
    else:
        clean_phone = ""
    clean_username, clean_email = username.strip(), email.strip().lower()
    if cooldown_checker is not None:
        cooldown_checker(clean_email)
    assert_unique_user_fields(users, username=clean_username, email=clean_email, phone=clean_phone)

    now_iso = datetime.now(UTC).isoformat()
    challenge_id = f"otp_reg_{uuid.uuid4().hex[:12]}"
    ttl = max(60, int(cfg.otp_ttl_seconds))
    lookup = (
        (challenge_id, clean_email, clean_phone, clean_username.lower())
        if clean_phone
        else (challenge_id, clean_email, clean_username.lower())
    )
    user_record = build_new_user_record(
        user_id=f"usr_{uuid.uuid4().hex[:12]}",
        username=clean_username,
        phone=clean_phone,
        email=clean_email,
        password=password,
        now_iso=now_iso,
    )
    if consent and consent.get("accepted") is True:
        user_record["_pending_consent"] = {
            "privacy_policy_version": str(consent.get("privacy_policy_version") or cfg.privacy_policy_version),
            "terms_version": str(consent.get("terms_version") or cfg.terms_version),
            "accepted_at": now_iso,
            "ip_hash": str(consent.get("ip_hash") or ""),
            "user_agent": str(consent.get("user_agent") or "")[:256],
        }
    entry = PendingRegistration(
        challenge_id=challenge_id,
        user=user_record,
        otp_code=generate_otp_code(),
        expires_at=time.time() + ttl,
        lookup_keys=lookup,
    )
    store_pending_entry(pending, entry)
    try:
        mail_res = send_otp_email(
            recipient=clean_email,
            otp_code=entry.otp_code,
            purpose="register",
            username=clean_username,
            ttl_seconds=ttl,
            settings=cfg,
        )
    except EmailDeliveryError as exc:
        clear_pending_keys(pending, entry)
        raise HTTPException(status_code=503, detail=f"Failed to send verification email: {exc}") from exc
    return otp_response_meta(entry, ttl=ttl, provider=mail_res.provider, cfg=cfg)


def resend_pending_otp(
    pending: dict[str, PendingRegistration],
    *,
    identifier: str,
    settings: Settings | None = None,
) -> dict[str, Any]:
    entry = lookup_pending_entry(pending, identifier)
    if entry is None:
        raise HTTPException(status_code=404, detail="No pending registration found.")
    cfg = settings or get_settings()
    ttl = max(60, int(cfg.otp_ttl_seconds))
    prev_code, prev_exp, prev_attempts = entry.otp_code, entry.expires_at, entry.attempts
    entry.otp_code, entry.expires_at, entry.attempts = generate_otp_code(), time.time() + ttl, 0
    store_pending_entry(pending, entry)
    try:
        mail_res = send_otp_email(
            recipient=str(entry.user["email"]),
            otp_code=entry.otp_code,
            purpose="register",
            username=str(entry.user["username"]),
            ttl_seconds=ttl,
            settings=cfg,
        )
    except EmailDeliveryError as exc:
        entry.otp_code, entry.expires_at, entry.attempts = prev_code, prev_exp, prev_attempts
        store_pending_entry(pending, entry)
        raise HTTPException(status_code=503, detail=f"Failed to resend verification email: {exc}") from exc
    return otp_response_meta(entry, ttl=ttl, provider=mail_res.provider, cfg=cfg)


def complete_pending_otp(
    users: dict[str, dict[str, Any]],
    pending: dict[str, PendingRegistration],
    *,
    identifier: str,
    otp_code: str,
    find_existing: Callable[[str], dict[str, Any] | None],
    cooldown_checker: Callable[[str], None] | None = None,
) -> tuple[dict[str, Any], bool]:
    entry = lookup_pending_entry(pending, identifier)
    if entry is None:
        raise HTTPException(status_code=404, detail="No pending registration found.")
    if time.time() > entry.expires_at:
        clear_pending_keys(pending, entry)
        raise HTTPException(status_code=400, detail="OTP code has expired.")
    entry.attempts += 1
    if not matches_otp_code(otp_code, entry.otp_code):
        if entry.attempts >= entry.max_attempts:
            clear_pending_keys(pending, entry)
            raise HTTPException(status_code=400, detail="Too many invalid OTP attempts.")
        store_pending_entry(pending, entry)
        raise HTTPException(status_code=400, detail="Invalid OTP code.")

    u_name = str(entry.user.get("username", ""))
    u_email = str(entry.user.get("email", ""))
    u_phone = str(entry.user.get("phone", ""))
    if cooldown_checker is not None:
        cooldown_checker(u_email)
    assert_unique_user_fields(users, username=u_name, email=u_email, phone=u_phone)
    for probe in (u_name, u_email, u_phone):
        if probe and find_existing(probe) is not None:
            clear_pending_keys(pending, entry)
            raise HTTPException(status_code=409, detail="Account identifier is already registered.")
    user = dict(entry.user)
    pending_consent = user.pop("_pending_consent", None)
    user["verified"] = True
    user["updated_at"] = datetime.now(UTC).isoformat()
    users[user["id"]] = user
    if isinstance(pending_consent, Mapping):
        user["_verified_consent"] = dict(pending_consent)
    clear_pending_keys(pending, entry)
    return user, True


def persist_registration_consents(store: Any | None, user_id: str, consent: Mapping[str, Any]) -> None:
    if store is None or not hasattr(store, "record_user_consent"):
        return
    for policy_type, ver_key in (("privacy", "privacy_policy_version"), ("terms", "terms_version")):
        store.record_user_consent(
            {
                "user_id": user_id,
                "policy_type": policy_type,
                "policy_version": str(consent.get(ver_key) or ""),
                "accepted_at": consent.get("accepted_at"),
                "ip_hash": str(consent.get("ip_hash") or ""),
                "user_agent": str(consent.get("user_agent") or ""),
            }
        )
