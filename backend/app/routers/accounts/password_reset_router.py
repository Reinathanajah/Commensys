from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException, Query, Request

from backend.app import auth_service, security, security_guards
from ...auth.email_mailer import evaluate_email_readiness
from ...config import get_settings
from ...schemas import (
    PasswordResetConfirmPayload,
    PasswordResetRequestPayload,
    PasswordResetVerifyOtpPayload,
    VerifyCurrentPasswordPayload,
)
from ..runtime import get_router_runtime

router = APIRouter(tags=["auth"])


@router.get("/api/auth/email-status")
def auth_email_status() -> dict[str, Any]:
    """Non-secret email OTP transport readiness (local_outbox when Resend key is unset)."""
    return evaluate_email_readiness(get_settings())


@router.post("/api/auth/password/verify-current")
def auth_password_verify_current(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.ensure_store()
    actor = security.require_authenticated_actor(authorization)
    ip = security_guards.resolve_client_ip(request, trusted_proxies=get_settings().resolved_trusted_proxies)
    dec = security_guards.rate_limiter.check(
        bucket="pwd-verify-cur-ip", identity=ip, max_requests=20, window_seconds=900
    )
    if not dec.allowed:
        raise HTTPException(
            status_code=429,
            detail="Terlalu banyak percobaan verifikasi sandi.",
            headers={"Retry-After": str(dec.retry_after)},
        )
    payload = rt.validate(VerifyCurrentPasswordPayload, body)
    return auth_service.auth_service.verify_current_password(
        user_id=str(actor["id"]), current_password=payload.current_password
    )


@router.get("/api/auth/password/recommend")
def auth_recommend_password(
    request: Request,
    email: str | None = Query(default=None, max_length=254),
    token: str | None = Query(default=None, max_length=128),
) -> dict[str, str]:
    rt = get_router_runtime()
    rt.ensure_store()
    ip = security_guards.resolve_client_ip(request, trusted_proxies=get_settings().resolved_trusted_proxies)
    security_guards.rate_limiter.check(bucket="pwd-recommend", identity=ip, max_requests=60, window_seconds=900)
    return auth_service.auth_service.recommend_password(email=email, token=token)


@router.post("/api/auth/password/reset-request")
def auth_password_reset_request(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.ensure_store()
    ip = security_guards.resolve_client_ip(request, trusted_proxies=get_settings().resolved_trusted_proxies)
    dec = security_guards.rate_limiter.check(bucket="pwd-reset-ip", identity=ip, max_requests=20, window_seconds=900)
    if not dec.allowed:
        from fastapi import HTTPException

        raise HTTPException(
            status_code=429,
            detail="Terlalu banyak permintaan reset sandi. Coba lagi nanti.",
            headers={"Retry-After": str(dec.retry_after)},
        )
    payload = rt.validate(PasswordResetRequestPayload, body)
    origin_hint = payload.client_origin or request.headers.get("origin") or request.headers.get("referer")
    return auth_service.auth_service.start_password_reset(email=payload.email, client_origin=origin_hint)


@router.get("/api/auth/password/validate-token")
def auth_password_validate_token(
    token: str = Query(..., min_length=16, max_length=128),
) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.ensure_store()
    return auth_service.auth_service.validate_password_reset_token(token=token)


@router.get("/api/auth/password/reset-status")
def auth_password_reset_status(
    email: str = Query(..., min_length=3, max_length=254),
) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.ensure_store()
    return auth_service.auth_service.get_password_reset_status(email=email)


@router.post("/api/auth/password/verify-otp")
def auth_password_verify_otp(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.ensure_store()
    ip = security_guards.resolve_client_ip(request, trusted_proxies=get_settings().resolved_trusted_proxies)
    dec = security_guards.rate_limiter.check(bucket="pwd-verify-ip", identity=ip, max_requests=30, window_seconds=900)
    if not dec.allowed:
        from fastapi import HTTPException

        raise HTTPException(
            status_code=429,
            detail="Terlalu banyak percobaan OTP. Coba lagi nanti.",
            headers={"Retry-After": str(dec.retry_after)},
        )
    payload = rt.validate(PasswordResetVerifyOtpPayload, body)
    return auth_service.auth_service.verify_password_reset_otp(
        identifier=payload.identifier,
        otp_code=payload.otp_code,
    )


@router.post("/api/auth/password/reset")
def auth_password_reset_confirm(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.ensure_store()
    ip = security_guards.resolve_client_ip(request, trusted_proxies=get_settings().resolved_trusted_proxies)
    dec = security_guards.rate_limiter.check(bucket="pwd-confirm-ip", identity=ip, max_requests=20, window_seconds=900)
    if not dec.allowed:
        from fastapi import HTTPException

        raise HTTPException(
            status_code=429,
            detail="Terlalu banyak percobaan ubah sandi.",
            headers={"Retry-After": str(dec.retry_after)},
        )
    payload = rt.validate(PasswordResetConfirmPayload, body)
    result = auth_service.auth_service.complete_password_reset(
        token=payload.token,
        new_password=payload.new_password,
    )
    from backend.app.cache import invalidate_hot_caches

    invalidate_hot_caches()
    return result
