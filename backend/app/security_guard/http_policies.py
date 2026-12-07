"""CSRF double-submit, strict origin validation, anti-SSRF/DNS-rebinding check, & security headers."""

from __future__ import annotations

import hmac
import ipaddress
import re
import secrets
import socket
from typing import Any
from collections.abc import Iterable
from urllib.parse import urlparse

from fastapi import Request, Response
from fastapi.responses import JSONResponse

from .client_resolver import enforce_edge_and_surface_policy, resolve_client_fingerprint
from .payload_inspector import inspect_json_body_safely
from .rate_limiter import rate_limiter, security_telemetry

CSRF_COOKIE_NAME = "commencys_csrf"
CSRF_TTL_SECONDS = 24 * 60 * 60
_SAFE_METHODS = frozenset({"GET", "HEAD", "OPTIONS"})
_BLOCKED_METADATA_HOSTS = frozenset({"metadata.google.internal", "169.254.169.254", "instance-data"})
_DEFAULT_JWT_SECRET = "commencys-local-dev-jwt-secret-change-in-prod"  # noqa: S105
_DEFAULT_ADMIN_CREDENTIAL_SECRET = "commencys-local-nodered-cred-secret-change-in-prod"  # noqa: S105
_WIDE_PROXY_CIDRS = frozenset({"10.0.0.0/8", "172.16.0.0/12", "100.64.0.0/10", "0.0.0.0/0", "::/0"})


def _read_secret(value: Any) -> str:
    if hasattr(value, "get_secret_value"):
        return str(value.get_secret_value()).strip()
    return str(value or "").strip()


def assert_production_security_invariants(settings: Any) -> None:
    """Abort production startup when weak defaults or unsafe public debug surfaces are active."""
    if not getattr(settings, "is_production_env", False):
        return
    violations: list[str] = []
    jwt_secret = _read_secret(getattr(settings, "auth_jwt_secret", ""))
    if not jwt_secret or jwt_secret == _DEFAULT_JWT_SECRET or len(jwt_secret) < 32:
        violations.append("AUTH_JWT_SECRET must be a non-default secret of at least 32 characters in production.")
    prev_jwt_secret = _read_secret(getattr(settings, "auth_jwt_previous_secret", ""))
    if prev_jwt_secret:
        if prev_jwt_secret == _DEFAULT_JWT_SECRET or len(prev_jwt_secret) < 32:
            violations.append("AUTH_JWT_PREVIOUS_SECRET must be a non-default secret of at least 32 characters.")
        elif prev_jwt_secret == jwt_secret:
            violations.append("AUTH_JWT_PREVIOUS_SECRET must differ from AUTH_JWT_SECRET.")
        active_kid = str(getattr(settings, "auth_jwt_key_id", "") or "v1").strip()
        prev_kid = str(getattr(settings, "auth_jwt_previous_key_id", "") or "").strip()
        if prev_kid and prev_kid == active_kid:
            violations.append("AUTH_JWT_PREVIOUS_KEY_ID must differ from AUTH_JWT_KEY_ID.")
    admin_secret = _read_secret(getattr(settings, "admin_credential_secret", ""))
    if not admin_secret or admin_secret == _DEFAULT_ADMIN_CREDENTIAL_SECRET or len(admin_secret) < 24:
        violations.append(
            "ADMIN_CREDENTIAL_SECRET must be a non-default secret of at least 24 characters in production."
        )
    if bool(getattr(settings, "otp_dev_hint_enabled", False)):
        violations.append("OTP_DEV_HINT_ENABLED must be false in production.")
    if bool(getattr(settings, "serve_docs_on_public", False)):
        violations.append("SERVE_DOCS_ON_PUBLIC must be false in production.")
    if bool(getattr(settings, "serve_public_web", False)):
        violations.append("SERVE_PUBLIC_WEB must be false in production.")
    proxies = set(getattr(settings, "resolved_trusted_proxies", set()) or set())
    origin_secret = _read_secret(getattr(settings, "cloudflare_origin_verify_secret", ""))
    if (proxies & _WIDE_PROXY_CIDRS) and not origin_secret:
        violations.append("Wide proxy CIDRs in TRUSTED_PROXIES require CLOUDFLARE_ORIGIN_VERIFY_SECRET in production.")
    if bool(getattr(settings, "email_auth_enabled", False)):
        from ..auth.email_mailer import is_resend_key_configured, is_routable_sender_domain

        if not is_resend_key_configured(_read_secret(getattr(settings, "resend_api_key", ""))):
            violations.append("EMAIL_AUTH_ENABLED=true requires a valid RESEND_API_KEY in production.")
        if not is_routable_sender_domain(str(getattr(settings, "email_from", "") or "")):
            violations.append("EMAIL_AUTH_ENABLED=true requires a routable verified EMAIL_FROM domain in production.")
    if violations:
        raise RuntimeError("Production security invariants violated: " + " | ".join(violations))


def check_dns_rebinding(
    host: str,
    *,
    allow_private_hosts: bool,
    allow_set: set[str],
) -> tuple[bool, str | None]:
    """Pastikan hasil resolusi DNS hostname tidak mengarah ke IP metadata atau privat terlarang."""
    if host == "localhost" and not (allow_private_hosts or host in allow_set):
        return False, "Localhost target requires explicit admin allowlist."
    try:
        infos = socket.getaddrinfo(host, None, type=socket.SOCK_STREAM)
    except OSError:
        return True, None
    for info in infos:
        raw_ip = str(info[4][0]).split("%")[0]
        try:
            ip_obj = ipaddress.ip_address(raw_ip)
        except ValueError:
            continue
        if ip_obj.is_link_local or ip_obj.is_multicast or ip_obj.is_unspecified:
            return False, "Resolved DNS target points to forbidden link-local/multicast address."
        if (ip_obj.is_private or ip_obj.is_loopback) and not (
            allow_private_hosts or host in allow_set or raw_ip in allow_set
        ):
            return False, "Resolved DNS target points to private/loopback IP without allowlist."
    return True, None


def issue_csrf_token_value() -> str:
    return secrets.token_hex(32)


def verify_csrf_header(cookie_token: str | None, header_token: str | None) -> bool:
    if not cookie_token or not header_token or len(cookie_token) != len(header_token):
        return False
    return hmac.compare_digest(cookie_token.encode("utf-8"), header_token.encode("utf-8"))


def should_enforce_csrf(request: Request) -> bool:
    if request.method.upper() in _SAFE_METHODS or request.headers.get("authorization"):
        return False
    return (
        bool(request.cookies.get(CSRF_COOKIE_NAME))
        or request.headers.get("x-surface", "").lower() == "admin-web-cookie"
    )


def is_allowed_origin(origin: str | None, extra_allowed: Iterable[str] = ()) -> bool:
    if not origin:
        return True
    normalized = origin.strip().rstrip("/")
    if normalized in {item.strip().rstrip("/") for item in extra_allowed if item.strip()}:
        return True
    try:
        parsed = urlparse(normalized)
    except ValueError:
        return False
    if parsed.scheme not in {"http", "https"}:
        return False
    hostname = (parsed.hostname or "").lower()
    return hostname in {"localhost", "127.0.0.1", "::1", "commensys.ui.ac.id", "commensys.my.id"} or hostname.endswith(
        (".local", ".commensys.ui.ac.id", ".commensys.my.id")
    )


def validate_service_url(
    raw_url: str, *, allow_private_hosts: bool = False, allowlisted_hosts: Iterable[str] = ()
) -> tuple[bool, str | None]:
    if not isinstance(raw_url, str) or not raw_url.strip():
        return False, "Service URL must not be empty."
    candidate = raw_url.strip()
    if "\x00" in candidate or "%00" in candidate.lower():
        return False, "Null bytes are not allowed in URL."
    if ".." in candidate:
        return False, "Path traversal sequence '..' is not allowed."
    if re.search(r"[<>'\"`\\]", candidate):
        return False, "Unsafe characters detected in URL."
    try:
        parsed = urlparse(candidate)
    except ValueError:
        return False, "Malformed URL."
    if parsed.scheme.lower() not in {"http", "https"}:
        return False, f"Scheme '{parsed.scheme}' is not permitted."
    host = (parsed.hostname or "").lower()
    if not host:
        return False, "Missing target hostname."
    if host in _BLOCKED_METADATA_HOSTS or host.startswith("169.254."):
        return False, "Cloud metadata / link-local endpoints are forbidden."
    allow_set = {item.strip().lower() for item in allowlisted_hosts if item.strip()}
    try:
        ip_obj = ipaddress.ip_address(host)
        if ip_obj.is_link_local or ip_obj.is_multicast:
            return False, "Link-local or multicast IP targets are forbidden."
        if (ip_obj.is_private or ip_obj.is_loopback) and not (allow_private_hosts or host in allow_set):
            return False, "Private or loopback host requires explicit admin allowlist."
    except ValueError:
        return check_dns_rebinding(host, allow_private_hosts=allow_private_hosts, allow_set=allow_set)
    return True, None


def apply_security_headers(response: Response, path: str) -> Response:
    response.headers.setdefault("X-Content-Type-Options", "nosniff")
    response.headers.setdefault("X-Frame-Options", "DENY")
    response.headers.setdefault("Referrer-Policy", "strict-origin-when-cross-origin")
    response.headers.setdefault("Strict-Transport-Security", "max-age=31536000; includeSubDomains")
    if path.startswith(("/api/", "/ws/")):
        response.headers.setdefault(
            "Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'; base-uri 'none'"
        )
        response.headers.setdefault("Cache-Control", "private, no-store")
    else:
        if path in {"/", "/admin"} or path.endswith((".js", ".css")):
            response.headers["Cache-Control"] = "no-store, must-revalidate"
        response.headers.setdefault(
            "Content-Security-Policy",
            "default-src 'self'; script-src 'self'; "
            "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; "
            "font-src 'self' https://fonts.gstatic.com data:; "
            "img-src 'self' data: blob: https://*.tile.openstreetmap.org https://tile.openstreetmap.org https://*.basemaps.cartocdn.com; media-src 'self' data: blob: mediastream:; "
            "connect-src 'self' ws: wss: http://127.0.0.1:* http://localhost:* https://*.commensys.my.id wss://*.commensys.my.id https://*.livekit.cloud wss://*.livekit.cloud; "
            "object-src 'none'; frame-ancestors 'none'; form-action 'self'; base-uri 'self'",
        )
    return response


async def run_security_middleware(request: Request, call_next: Any, *, settings: Any) -> Response:
    if violation := enforce_edge_and_surface_policy(request, settings):
        security_telemetry.inc(violation[1])
        return JSONResponse(status_code=violation[0], content={"detail": violation[2]})
    origin = request.headers.get("origin")
    if origin and not is_allowed_origin(origin, settings.resolved_cors_origins):
        security_telemetry.inc("origin_rejected")
        return JSONResponse(status_code=403, content={"detail": "Origin is not allowed."})
    fp = resolve_client_fingerprint(request, trusted_proxies=settings.resolved_trusted_proxies)
    if request.url.path.startswith("/api/") and request.url.path not in {"/api/health", "/api/health/dependencies"}:
        from fastapi.concurrency import run_in_threadpool

        dec = await run_in_threadpool(
            rate_limiter.check,
            bucket="api-general",
            identity=f"ip:{fp['ip'] or '127.0.0.1'}",
            max_requests=3600,
            window_seconds=900,
        )
        if not dec.allowed:
            return JSONResponse(
                status_code=429,
                content={"detail": "Too many requests. Please slow down."},
                headers={
                    "Retry-After": str(dec.retry_after),
                    "RateLimit-Limit": str(dec.limit),
                    "RateLimit-Remaining": "0",
                },
            )
    if should_enforce_csrf(request) and not verify_csrf_header(
        request.cookies.get(CSRF_COOKIE_NAME), request.headers.get("x-csrf-token")
    ):
        security_telemetry.inc("csrf_rejected")
        return JSONResponse(status_code=403, content={"detail": "Request CSRF verification failed."})
    if rejection := await inspect_json_body_safely(request):
        return rejection
    return apply_security_headers(await call_next(request), request.url.path)
