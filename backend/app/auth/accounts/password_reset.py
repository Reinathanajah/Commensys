"""Controlled password reset flow (magic link + OTP), reset token state, & full password retention."""

from __future__ import annotations

from datetime import UTC, datetime
import json
import secrets
import time
from typing import Any
from urllib.parse import quote, urlparse

from fastapi import HTTPException

from ...cache import redis_client, safe_redis_call, session_micro_cache
from ...config import Settings, get_settings
from ..crypto import hash_password, verify_password
from ..email_mailer import EmailDeliveryError, send_password_reset_email
from .password_history import (
    PASSWORD_CHECK_REGEX,
    generate_commensys_strong_password,
    hydrate_password_histories,
    is_password_in_history,
    load_password_history,
    push_password_history,
    recommend_password_for_user,
)

__all__ = [
    "PASSWORD_CHECK_REGEX",
    "PasswordResetServiceMixin",
    "PasswordResetState",
    "build_magic_reset_url",
    "consume_reset_token",
    "generate_commensys_strong_password",
    "hydrate_password_histories",
    "is_password_in_history",
    "load_password_history",
    "lookup_token_user",
    "pop_reset_token",
    "push_password_history",
    "recommend_password_for_user",
    "store_reset_token",
]

_TOKEN_PREFIX = "auth:pwdreset:tok:"  # noqa: S105
_STATUS_PREFIX = "auth:pwdreset:status:"


class PasswordResetState:
    def __init__(self) -> None:
        self.tokens: dict[str, tuple[str, float]] = {}
        self.history: dict[str, list[str]] = {}
        self.statuses: dict[str, tuple[dict[str, Any], float]] = {}

    def clear(self) -> None:
        self.tokens.clear()
        self.history.clear()
        self.statuses.clear()


def _resolve_magic_link_origin(raw_origin: str | None, cfg: Settings) -> str:
    for candidate in (raw_origin or "", cfg.public_web_origin or ""):
        clean = candidate.strip().rstrip("/")
        if not clean:
            continue
        try:
            parsed = urlparse(clean)
        except ValueError:
            continue
        host = (parsed.hostname or "").lower()
        if parsed.scheme in {"http", "https"} and (
            host in {"localhost", "127.0.0.1", "::1", "commensys.my.id"} or host.endswith(".commensys.my.id")
        ):
            return f"{parsed.scheme}://{parsed.netloc}"
    return "https://api.commensys.my.id"


def build_magic_reset_url(*, origin: str, token: str, email: str) -> str:
    return f"{origin.rstrip('/')}/auth?mode=reset-password&reset_token={quote(token)}&email={quote(email)}"


def store_reset_token(state: PasswordResetState, token: str, user_id: str, ttl: int = 60) -> None:
    state.tokens[token] = (user_id, time.time() + ttl)
    safe_redis_call(lambda: redis_client.set(f"{_TOKEN_PREFIX}{token}", user_id, ex=ttl), lambda: False)


def pop_reset_token(state: PasswordResetState, token: str) -> None:
    state.tokens.pop(token, None)
    safe_redis_call(lambda: redis_client.delete(f"{_TOKEN_PREFIX}{token}"), lambda: 0)


def consume_reset_token(state: PasswordResetState, token: str) -> str | None:
    mem_entry = state.tokens.pop(token, None)
    redis_uid = safe_redis_call(
        lambda: redis_client.eval(
            "local v = redis.call('GET', KEYS[1]); if v then redis.call('DEL', KEYS[1]); end; return v",
            1,
            f"{_TOKEN_PREFIX}{token}",
        ),
        lambda: None,
    )
    if isinstance(redis_uid, str) and redis_uid:
        return redis_uid
    return mem_entry[0] if (mem_entry is not None and time.time() <= mem_entry[1]) else None


def lookup_token_user(state: PasswordResetState, users: dict[str, dict[str, Any]], token: str) -> dict[str, Any] | None:
    clean = token.strip()
    if not clean:
        return None
    entry = state.tokens.get(clean)
    if entry and time.time() <= entry[1]:
        return users.get(entry[0])
    uid = safe_redis_call(lambda: redis_client.get(f"{_TOKEN_PREFIX}{clean}"), lambda: None)
    return users.get(str(uid)) if uid else None


def _store_reset_status(state: PasswordResetState, email: str, payload: dict[str, Any], ttl: int) -> None:
    clean = email.strip().lower()
    state.statuses[clean] = (dict(payload), time.time() + ttl)
    safe_redis_call(lambda: redis_client.set(f"{_STATUS_PREFIX}{clean}", json.dumps(payload), ex=ttl), lambda: False)


def _read_reset_status(state: PasswordResetState, email: str) -> dict[str, Any]:
    clean = email.strip().lower()
    if not clean:
        return {"status": "none"}
    raw = safe_redis_call(lambda: redis_client.get(f"{_STATUS_PREFIX}{clean}"), lambda: None)
    if isinstance(raw, str) and raw:
        try:
            parsed = json.loads(raw)
            if isinstance(parsed, dict):
                return {k: v for k, v in parsed.items() if k not in {"token", "reset_token", "session_token"}}
        except json.JSONDecodeError:
            pass
    mem = state.statuses.get(clean)
    if mem is not None and time.time() <= mem[1]:
        return dict(mem[0])
    state.statuses.pop(clean, None)
    return {"status": "none"}


class PasswordResetServiceMixin:
    """Password recommendation, magic-link + OTP forgot-password reset, & full password retention."""

    _lock: Any
    _users_by_id: dict[str, dict[str, Any]]
    _reset_state: PasswordResetState
    _revoked_jti: set[str]
    _store_ref: Any
    _find_by_identifier: Any

    def recommend_password(self, *, email: str | None = None, token: str | None = None) -> dict[str, str]:
        with self._lock:
            target = lookup_token_user(self._reset_state, self._users_by_id, token) if token else None
            if target is None and email:
                target = self._find_by_identifier(email.strip().lower())
            return {"password": recommend_password_for_user(self._reset_state.history, target)}

    def verify_current_password(self, *, user_id: str, current_password: str) -> dict[str, Any]:
        with self._lock:
            user = self._users_by_id.get(user_id)
            if user is None:
                raise HTTPException(status_code=404, detail="User not found.")
            if not verify_password(current_password, str(user.get("password_hash") or "")):
                raise HTTPException(status_code=401, detail="Kata sandi saat ini salah.")
            token = secrets.token_hex(32)
            store_reset_token(self._reset_state, token, str(user["id"]), ttl=300)
        return {
            "status": "current_password_verified",
            "reset_token": token,
            "email": user.get("email"),
            "expires_in_s": 300,
        }

    def start_password_reset(
        self, *, email: str, client_origin: str | None = None, settings: Settings | None = None
    ) -> dict[str, Any]:
        cfg = settings or get_settings()
        clean_email = email.strip().lower()
        ttl = max(60, int(cfg.otp_ttl_seconds))
        base_resp: dict[str, Any] = {
            "status": "reset_link_sent",
            "purpose": "reset",
            "reset_mode": "magic_link",
            "magic_link_sent": True,
            "message": "Jika email terdaftar, tautan pemulihan kata sandi telah dikirim (berlaku 1 menit).",
            "email_auth_enabled": bool(cfg.email_auth_enabled),
            "email_provider": "resend" if cfg.email_auth_enabled else "local_outbox",
            "expires_in_s": ttl,
        }
        with self._lock:
            user = next(
                (u for u in self._users_by_id.values() if str(u.get("email") or "").lower() == clean_email), None
            )
            if user is None:
                return base_resp
            magic_token = secrets.token_hex(32)
            origin = _resolve_magic_link_origin(client_origin, cfg)
            magic_link = build_magic_reset_url(origin=origin, token=magic_token, email=clean_email)
            store_reset_token(self._reset_state, magic_token, str(user["id"]), ttl=ttl)
            try:
                mail_res = send_password_reset_email(
                    recipient=clean_email,
                    magic_link=magic_link,
                    username=str(user.get("username") or ""),
                    ttl_seconds=ttl,
                    settings=cfg,
                )
            except EmailDeliveryError as exc:
                pop_reset_token(self._reset_state, magic_token)
                raise HTTPException(status_code=503, detail=f"Gagal mengirim email pemulihan: {exc}") from exc
            _store_reset_status(self._reset_state, clean_email, {"status": "waiting", "email": clean_email}, ttl=ttl)
        resp = {
            **base_resp,
            "identifier": clean_email,
            "email": clean_email,
            "email_provider": mail_res.provider,
        }
        if cfg.otp_dev_hint_enabled:
            resp["dev_reset_token"] = magic_token
        return resp

    def validate_password_reset_token(self, *, token: str) -> dict[str, Any]:
        with self._lock:
            user = lookup_token_user(self._reset_state, self._users_by_id, token)
            if user is None:
                raise HTTPException(status_code=400, detail="Tautan pemulihan tidak valid atau sudah kedaluwarsa.")
            return {"valid": True, "email": user.get("email"), "username": user.get("username")}

    def get_password_reset_status(self, *, email: str) -> dict[str, Any]:
        with self._lock:
            return _read_reset_status(self._reset_state, email)

    def verify_password_reset_otp(self, *, identifier: str, otp_code: str) -> dict[str, Any]:
        del identifier, otp_code
        raise HTTPException(
            status_code=400,
            detail="Pemulihan kata sandi hanya menggunakan tautan magic link yang dikirim ke email Anda.",
        )

    def complete_password_reset(self, *, token: str, new_password: str) -> dict[str, Any]:
        clean_tok = token.strip()
        if not PASSWORD_CHECK_REGEX.match(new_password):
            raise HTTPException(status_code=400, detail="Password tidak memenuhi 4 syarat keamanan.")
        with self._lock:
            uid = consume_reset_token(self._reset_state, clean_tok)
            user = self._users_by_id.get(str(uid)) if uid else None
            if user is None:
                raise HTTPException(status_code=400, detail="Token reset password tidak valid atau kedaluwarsa.")
            if is_password_in_history(self._reset_state.history, user, new_password):
                store_reset_token(self._reset_state, clean_tok, str(user["id"]), ttl=120)
                raise HTTPException(
                    status_code=400, detail="Password baru tidak boleh sama dengan password yang pernah digunakan."
                )
            old_hash = str(user.get("password_hash") or "")
            store = self._store_ref
            push_password_history(self._reset_state.history, str(user["id"]), old_hash, store=store)
            user["password_hash"] = hash_password(new_password)
            user["updated_at"] = datetime.now(UTC).isoformat()
            snapshot = dict(user)
            session_micro_cache.revoke_all_user_sessions(str(user["id"]), canonical_revoked=self._revoked_jti)
            if email := str(snapshot.get("email") or "").strip().lower():
                _store_reset_status(
                    self._reset_state,
                    email,
                    {"status": "completed", "email": email, "username": snapshot.get("username")},
                    ttl=300,
                )
        if store is not None and hasattr(store, "upsert_user"):
            store.upsert_user(snapshot)
        return {
            "status": "password_reset_complete",
            "message": "Password berhasil diubah. Silakan masuk kembali.",
            "email": snapshot.get("email"),
            "username": snapshot.get("username"),
        }

    def resend_reset_if_matching(
        self, *, identifier: str, purpose: str, client_origin: str | None = None
    ) -> dict[str, Any] | None:
        raw = identifier.strip()
        if purpose == "reset":
            return self.start_password_reset(email=raw, client_origin=client_origin)
        if purpose == "auto" and "@" in raw:
            with self._lock:
                st = _read_reset_status(self._reset_state, raw)
            if st.get("status") == "waiting":
                return self.start_password_reset(email=raw, client_origin=client_origin)
        return None
