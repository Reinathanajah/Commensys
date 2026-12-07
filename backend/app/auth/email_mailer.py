"""Commensys 6-digit OTP & magic-link email rendering, Resend transport, and local outbox."""

from __future__ import annotations

from collections import deque
from collections.abc import Callable
from dataclasses import dataclass
from datetime import UTC, datetime
import json
import logging
import re
from typing import Any
import uuid

import httpx

from ..config import Settings, get_settings
from ..schema_models import STRICT_EMAIL_RE
from ..security_guard.ephemeral_tokens import mask_email_for_log
from .email_templates import (
    build_account_deleted_content,
    build_otp_content,
    build_password_reset_magic_link_content,
    load_email_logo_attachment,
)

_LOGGER = logging.getLogger(__name__)
_EMAIL_OUTBOX: deque[dict[str, Any]] = deque(maxlen=100)
_CUSTOM_SENDER: Callable[[dict[str, Any]], str | None] | None = None
_MOCK_EMAIL_SUFFIXES = (".local", ".test", ".invalid", "@example.com", "@example.org", "@example.net")
_UNROUTABLE_DOMAIN_SUFFIXES = (".local", ".test", ".invalid", "example.com", "example.org", "example.net")
_PLACEHOLDER_PREFIXES = ("your_", "re_placeholder", "changeme", "xxx", "<")
_DEFAULT_SENDER = "Commensys Security <no-reply@commensys.my.id>"
_TRANSIENT_RESEND_STATUSES = frozenset({502, 503, 504})


class EmailDeliveryError(RuntimeError):
    """Raised when sending an authentication email fails."""


def resolve_sender_address(cfg: Settings) -> str:
    raw = cfg.email_from.strip() or _DEFAULT_SENDER
    return re.sub(r"(\S)<", r"\1 <", raw, count=1)


def extract_sender_domain(raw_from: str) -> str:
    """Extract lowercase sender domain from 'Name <user@domain>' or bare address."""
    clean = raw_from.strip()
    angle = re.search(r"<([^<>]+)>", clean)
    addr = (angle.group(1) if angle else clean).strip().lower()
    if "@" not in addr:
        return ""
    return addr.rsplit("@", 1)[1].strip().rstrip(".")


def is_routable_sender_domain(raw_from: str) -> bool:
    """Return True when sender uses a real public domain accepted by Resend."""
    domain = extract_sender_domain(raw_from)
    if not domain or "." not in domain:
        return False
    return not any(domain == sfx.lstrip(".") or domain.endswith(sfx) for sfx in _UNROUTABLE_DOMAIN_SUFFIXES)


def is_resend_key_configured(raw_key: str) -> bool:
    clean = raw_key.strip()
    if len(clean) < 8:
        return False
    low = clean.lower()
    if any(low.startswith(prefix) for prefix in _PLACEHOLDER_PREFIXES):
        return False
    return not (clean.startswith("<") and clean.endswith(">"))


def evaluate_email_readiness(settings: Settings) -> dict[str, Any]:
    """Summarize non-secret email OTP capability across Resend and local outbox modes."""
    resend_key = settings.resend_api_key.get_secret_value().strip()
    resend_ok = is_resend_key_configured(resend_key)
    enabled = bool(settings.email_auth_enabled)
    sender_raw = resolve_sender_address(settings)
    sender_domain = extract_sender_domain(sender_raw)
    sender_ok = bool(sender_domain)
    sender_routable = is_routable_sender_domain(sender_raw)
    base = {
        "email_auth_enabled": enabled,
        "resend_configured": resend_ok,
        "otp_dev_hint_enabled": bool(settings.otp_dev_hint_enabled),
        "otp_ttl_seconds": max(60, int(settings.otp_ttl_seconds)),
        "sender_configured": sender_ok,
        "sender_domain": sender_domain,
        "sender_domain_routable": sender_routable,
    }
    if enabled and not resend_ok:
        return {
            "ready": False,
            "mode": "misconfigured",
            **base,
            "detail": "EMAIL_AUTH_ENABLED=true but RESEND_API_KEY is missing or placeholder.",
        }
    if enabled and not sender_routable:
        return {
            "ready": False,
            "mode": "misconfigured",
            **base,
            "detail": f"EMAIL_AUTH_ENABLED=true requires a routable verified sender domain, got {sender_domain or 'empty'!r}.",
        }
    mode = "resend" if (enabled and resend_ok) else "local_outbox"
    detail = (
        "ok"
        if mode == "resend"
        else (
            "local_outbox ready (EMAIL_AUTH_ENABLED=false; RESEND_API_KEY configured)"
            if resend_ok
            else "local_outbox ready (RESEND_API_KEY not configured)"
        )
    )
    return {"ready": True, "mode": mode, **base, "detail": detail}


def _extract_resend_error_detail(raw_content: bytes | str | None) -> str:
    if not raw_content:
        return ""
    try:
        text = raw_content.decode("utf-8", errors="ignore") if isinstance(raw_content, bytes) else str(raw_content)
        parsed = json.loads(text)
    except (ValueError, TypeError):
        return ""
    if not isinstance(parsed, dict):
        return ""
    name = str(parsed.get("name") or "").strip()
    message = str(parsed.get("message") or "").strip()
    combined = f"{name}: {message}" if (name and message) else (message or name)
    return combined[:160]


def send_via_resend(api_key: str, payload: dict[str, Any], *, httpx_mod: Any) -> str:
    idempotency_key = f"commensys-otp-{uuid.uuid4().hex}"
    headers = {
        "Authorization": f"Bearer {api_key}",
        "Content-Type": "application/json",
        "Idempotency-Key": idempotency_key,
    }
    body: dict[str, Any] = {
        "from": payload["from"],
        "to": [payload["to"]],
        "subject": payload["subject"],
        "text": payload["text"],
        "html": payload["html"],
        "tags": [
            {"name": "service", "value": "commensys"},
            {"name": "purpose", "value": str(payload.get("purpose") or "otp")},
        ],
    }
    if payload.get("attachments"):
        body["attachments"] = payload["attachments"]
    last_exc: Exception | None = None
    for attempt in range(2):
        try:
            resp = httpx_mod.post("https://api.resend.com/emails", headers=headers, json=body, timeout=10.0)
            if resp.status_code in _TRANSIENT_RESEND_STATUSES and attempt == 0:
                continue
            if resp.status_code >= 400:
                reason = _extract_resend_error_detail(getattr(resp, "content", b""))
                suffix = f" ({reason})" if reason else ""
                raise EmailDeliveryError(f"Resend API returned HTTP {resp.status_code}{suffix}")
            data = resp.json() if getattr(resp, "content", None) else {}
            return str(data.get("id") or f"resend-{uuid.uuid4().hex[:10]}")
        except httpx_mod.HTTPError as exc:
            last_exc = exc
            if attempt == 0:
                continue
            raise EmailDeliveryError(f"Resend HTTP delivery failed: {exc}") from exc
    raise EmailDeliveryError(f"Resend HTTP delivery failed: {last_exc}")


@dataclass(frozen=True)
class EmailSendResult:
    provider: str
    message_id: str
    sent_at: str


def set_custom_email_sender(sender: Callable[[dict[str, Any]], str | None] | None) -> None:
    """Register or clear a test/adapter hook invoked during email dispatch."""
    global _CUSTOM_SENDER
    _CUSTOM_SENDER = sender


def get_email_outbox() -> list[dict[str, Any]]:
    """Return a snapshot list of captured authentication emails."""
    return list(_EMAIL_OUTBOX)


def clear_email_outbox() -> None:
    _EMAIL_OUTBOX.clear()


def _record_outbox(payload: dict[str, Any], provider: str, message_id: str, sent_at: str) -> EmailSendResult:
    _EMAIL_OUTBOX.append({**payload, "provider": provider, "message_id": message_id, "sent_at": sent_at})
    return EmailSendResult(provider=provider, message_id=message_id, sent_at=sent_at)


def _dispatch_email_payload(clean_recipient: str, payload: dict[str, Any], cfg: Settings) -> EmailSendResult:
    sent_at = datetime.now(UTC).isoformat()
    if _CUSTOM_SENDER is not None:
        return _record_outbox(
            payload, "custom_hook", _CUSTOM_SENDER(dict(payload)) or f"hook-{uuid.uuid4().hex[:10]}", sent_at
        )
    if not cfg.email_auth_enabled:
        return _record_outbox(payload, "local_outbox", f"local-{uuid.uuid4().hex[:10]}", sent_at)

    resend_key = cfg.resend_api_key.get_secret_value().strip()
    if is_resend_key_configured(resend_key):
        if (not cfg.is_production_env) and clean_recipient.endswith(_MOCK_EMAIL_SUFFIXES):
            return _record_outbox(payload, "local_outbox", f"mock-{uuid.uuid4().hex[:10]}", sent_at)
        try:
            return _record_outbox(payload, "resend", send_via_resend(resend_key, payload, httpx_mod=httpx), sent_at)
        except EmailDeliveryError as exc:
            if cfg.is_production_env:
                raise
            _LOGGER.warning("Resend delivery failed in non-production (%s); falling back to local_outbox", exc)
            return _record_outbox(payload, "resend_local_fallback", f"local-fb-{uuid.uuid4().hex[:10]}", sent_at)

    raise EmailDeliveryError("EMAIL_AUTH_ENABLED is true but RESEND_API_KEY is missing or placeholder.")


def _validate_recipient(recipient: str) -> str:
    clean_recipient = recipient.strip().lower()
    if len(clean_recipient) > 254 or ".." in clean_recipient or not STRICT_EMAIL_RE.match(clean_recipient):
        raise EmailDeliveryError(f"Invalid recipient email: {recipient!r}")
    return clean_recipient


def send_otp_email(
    *,
    recipient: str,
    otp_code: str,
    purpose: str,
    username: str,
    ttl_seconds: int,
    settings: Settings | None = None,
) -> EmailSendResult:
    """Deliver a Commensys 6-digit OTP email via custom hook, Resend API, or local outbox."""
    clean_recipient = _validate_recipient(recipient)
    cfg = settings or get_settings()
    subject, text_body, html_body = build_otp_content(
        otp_code=otp_code,
        purpose=purpose,
        username=username,
        ttl_seconds=ttl_seconds,
    )
    logo_att = load_email_logo_attachment()
    payload: dict[str, Any] = {
        "from": resolve_sender_address(cfg),
        "to": clean_recipient,
        "subject": subject,
        "text": text_body,
        "html": html_body,
        "otp_code": otp_code,
        "purpose": purpose,
    }
    if logo_att is not None:
        payload["attachments"] = [logo_att]
    return _dispatch_email_payload(clean_recipient, payload, cfg)


def send_password_reset_email(
    *,
    recipient: str,
    magic_link: str,
    username: str,
    ttl_seconds: int,
    settings: Settings | None = None,
) -> EmailSendResult:
    """Deliver a Commensys password-reset magic link email."""
    clean_recipient = _validate_recipient(recipient)
    cfg = settings or get_settings()
    subject, text_body, html_body = build_password_reset_magic_link_content(
        magic_link=magic_link,
        username=username,
        ttl_seconds=ttl_seconds,
    )
    logo_att = load_email_logo_attachment()
    payload: dict[str, Any] = {
        "from": resolve_sender_address(cfg),
        "to": clean_recipient,
        "subject": subject,
        "text": text_body,
        "html": html_body,
        "magic_link": magic_link,
        "purpose": "reset",
    }
    if logo_att is not None:
        payload["attachments"] = [logo_att]
    return _dispatch_email_payload(clean_recipient, payload, cfg)


def send_account_deleted_email(
    *,
    recipient: str,
    username: str,
    deleted_by_admin: bool,
    settings: Settings | None = None,
) -> EmailSendResult:
    """Deliver a Commensys account deletion/suspension notice with cooldown policy."""
    clean_recipient = _validate_recipient(recipient)
    cfg = settings or get_settings()
    subject, text_body, html_body = build_account_deleted_content(
        username=username,
        deleted_by_admin=deleted_by_admin,
    )
    logo_att = load_email_logo_attachment()
    payload: dict[str, Any] = {
        "from": resolve_sender_address(cfg),
        "to": clean_recipient,
        "subject": subject,
        "text": text_body,
        "html": html_body,
        "deleted_by_admin": deleted_by_admin,
        "purpose": "account_deleted_admin" if deleted_by_admin else "account_deleted_self",
    }
    if logo_att is not None:
        payload["attachments"] = [logo_att]
    return _dispatch_email_payload(clean_recipient, payload, cfg)


def notify_account_deleted_safe(
    *,
    recipient: str,
    username: str,
    deleted_by_admin: bool,
    settings: Settings | None = None,
) -> EmailSendResult | None:
    """Send account deletion notice without failing account cleanup when email is absent/unreachable."""
    clean = str(recipient or "").strip()
    if not clean:
        return None
    try:
        return send_account_deleted_email(
            recipient=clean,
            username=username,
            deleted_by_admin=deleted_by_admin,
            settings=settings,
        )
    except EmailDeliveryError as exc:
        _LOGGER.warning("Account deletion notice email skipped/failed for %s: %s", mask_email_for_log(clean), exc)
        return None
