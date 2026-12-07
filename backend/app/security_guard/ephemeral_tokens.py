"""Scoped short-lived HMAC URL tokens and query-token log redaction helpers."""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import re
import secrets
import time
from typing import Any
from collections.abc import Iterable

from ..config import get_settings

DEFAULT_EPHEMERAL_TTL_S = 60
MAX_EPHEMERAL_TTL_S = 300
_DOMAIN_CONTEXT = b"commensys-scoped-url-token-v1:"
_TOKEN_QUERY_RE = re.compile(r"([?&](?:access_)?token=)[^&\s\"']+", re.IGNORECASE)
_JIT_QUERY_RE = re.compile(r"([?&](?:x[-_]?jit[-_]?token|secret|password)=)[^&\s\"']+", re.IGNORECASE)
_BEARER_LOG_RE = re.compile(r"\b(Bearer|Dev)\s+[A-Za-z0-9._:/-]+", re.IGNORECASE)


def redact_url_tokens(text: str) -> str:
    """Mask ?token= query secrets and raw auth headers before writing logs."""
    if not text:
        return ""
    masked = _TOKEN_QUERY_RE.sub(r"\1[REDACTED]", text)
    masked = _JIT_QUERY_RE.sub(r"\1[REDACTED]", masked)
    return _BEARER_LOG_RE.sub(r"\1 [REDACTED]", masked)


def mask_email_for_log(email: str) -> str:
    """Mask local-part of an email address for operational logs (e.g. w***@gmail.com)."""
    clean = (email or "").strip()
    if not clean or "@" not in clean:
        return "[REDACTED_EMAIL]"
    local, domain = clean.rsplit("@", 1)
    prefix = local[:1] if local else ""
    return f"{prefix}***@{domain.lower()}"


def _b64url_encode(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")


def _b64url_decode(segment: str) -> bytes | None:
    if not segment or not re.fullmatch(r"[A-Za-z0-9_-]+", segment):
        return None
    pad = "=" * (-len(segment) % 4)
    try:
        return base64.urlsafe_b64decode((segment + pad).encode("ascii"))
    except ValueError:
        return None


def _signing_key(secret: str | None = None) -> bytes:
    raw = secret if secret is not None else get_settings().auth_jwt_secret.get_secret_value()
    return hashlib.sha256(_DOMAIN_CONTEXT + raw.encode("utf-8")).digest()


def _verification_signing_keys(secret: str | None = None) -> list[bytes]:
    if secret is not None:
        return [_signing_key(secret)]
    cfg = get_settings()
    keys = [_signing_key(cfg.auth_jwt_secret.get_secret_value())]
    prev = cfg.auth_jwt_previous_secret.get_secret_value().strip()
    if prev:
        keys.append(_signing_key(prev))
    return keys


def issue_scoped_url_token(
    *,
    user_id: str,
    role: str,
    scope: str,
    ttl_s: int = DEFAULT_EPHEMERAL_TTL_S,
    secret: str | None = None,
) -> dict[str, Any]:
    """Mint a short-lived HMAC-signed ticket bound to a single media or WebSocket scope."""
    ttl = max(5, min(ttl_s, MAX_EPHEMERAL_TTL_S))
    now = int(time.time())
    exp = now + ttl
    payload = {
        "sub": user_id,
        "role": role,
        "scope": scope,
        "exp": exp,
        "nonce": secrets.token_hex(8),
    }
    encoded_body = _b64url_encode(json.dumps(payload, separators=(",", ":"), sort_keys=True).encode("utf-8"))
    sig = hmac.new(_signing_key(secret), encoded_body.encode("ascii"), hashlib.sha256).digest()
    return {
        "token": f"cst1.{encoded_body}.{_b64url_encode(sig)}",
        "scope": payload["scope"],
        "ttl_s": ttl,
        "expires_at": exp,
    }


def verify_scoped_url_token(
    token: str | None,
    *,
    expected_scopes: Iterable[str],
    secret: str | None = None,
    now_ts: int | None = None,
) -> dict[str, Any] | None:
    """Verify scoped ticket signature, expiry, allowed scope, and active user record."""
    if not isinstance(token, str):
        return None
    parts = token.strip().split(".")
    if len(parts) != 3 or parts[0] != "cst1":
        return None
    encoded_body, encoded_sig = parts[1], parts[2]
    provided_sig = _b64url_decode(encoded_sig)
    if provided_sig is None:
        return None
    matched = any(
        hmac.compare_digest(
            provided_sig,
            hmac.new(key_bytes, encoded_body.encode("ascii"), hashlib.sha256).digest(),
        )
        for key_bytes in _verification_signing_keys(secret)
    )
    if not matched:
        return None
    raw_body = _b64url_decode(encoded_body)
    if raw_body is None:
        return None
    try:
        claims = json.loads(raw_body.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return None
    if not isinstance(claims, dict):
        return None
    now = int(time.time()) if now_ts is None else now_ts
    if int(claims.get("exp") or 0) < now:
        return None
    if str(claims.get("scope") or "") not in set(expected_scopes):
        return None
    uid = str(claims.get("sub") or "").strip()
    if not uid:
        return None
    from ..auth_service import auth_service

    user = auth_service.get_user(uid)
    if user is None or not bool(user.get("verified", True)):
        return None
    return {
        "id": str(user["id"]),
        "role": str(user.get("role") or claims.get("role") or ""),
        "verified": True,
        "token_scope": str(claims["scope"]),
    }
