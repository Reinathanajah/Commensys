from __future__ import annotations

import hashlib
from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException, Request, Response
from fastapi.concurrency import run_in_threadpool

from backend.app import auth_service, security, security_guards
from backend.app import audit as audit_service
from ...config import get_settings
from ...schemas import JitAuthRequest, LoginRequest, RegisterRequest, RequestOtpRequest, VerifyOtpRequest
from ..runtime import get_router_runtime

router = APIRouter(tags=["auth"])


def _cookie_is_secure(request: Request) -> bool:
    proto = request.headers.get("x-forwarded-proto", "").split(",", 1)[0].strip().lower()
    return get_settings().is_production_env or request.url.scheme == "https" or proto == "https"


@router.get("/api/auth/csrf")
async def auth_csrf(request: Request, response: Response) -> dict[str, str]:
    token = security_guards.issue_csrf_token_value()
    response.set_cookie(
        key=security_guards.CSRF_COOKIE_NAME,
        value=token,
        httponly=False,
        secure=_cookie_is_secure(request),
        samesite="lax",
        max_age=security_guards.CSRF_TTL_SECONDS,
        path="/",
    )
    response.headers["Cache-Control"] = "no-store"
    return {"csrfToken": token, "csrf_token": token}


def _set_media_auth_cookie(request: Request, response: Response, result: dict[str, Any]) -> None:
    if request.headers.get("x-commensys-web-session") != "1":
        return
    tok = result.get("access_token")
    if isinstance(tok, str) and tok.strip() and not result.get("otp_required"):
        response.set_cookie(
            key="commensys_access_token",
            value=tok.strip(),
            httponly=True,
            secure=_cookie_is_secure(request),
            samesite="lax",
            path="/",
        )


@router.post("/api/auth/login")
async def auth_login(
    request: Request, response: Response, body: dict[str, Any] | None = Body(default=None)
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _login() -> dict[str, Any]:
        rt.ensure_store()
        trusted = get_settings().resolved_trusted_proxies
        ip = security_guards.resolve_client_ip(request, trusted_proxies=trusted)
        if not (
            ip_dec := security_guards.rate_limiter.check(
                bucket="login-ip", identity=ip, max_requests=60, window_seconds=900
            )
        ).allowed:
            raise HTTPException(
                status_code=429,
                detail="Too many login attempts from this IP. Please try again later.",
                headers={"Retry-After": str(ip_dec.retry_after)},
            )
        payload = rt.validate(LoginRequest, body)
        if not (
            id_dec := security_guards.rate_limiter.check(
                bucket="login-identity", identity=payload.username_or_email, max_requests=15, window_seconds=900
            )
        ).allowed:
            raise HTTPException(
                status_code=429,
                detail="Too many login attempts for this account. Please try again later.",
                headers={"Retry-After": str(id_dec.retry_after)},
            )
        res = auth_service.auth_service.authenticate(
            identifier=payload.username_or_email,
            password=payload.password,
            phone=payload.phone,
            require_otp=payload.require_otp or payload.otp_channel == "email",
        )
        fp = security_guards.resolve_client_fingerprint(request, trusted_proxies=trusted)
        if res["user"]["role"] == "admin":
            from backend.app.auth.devices.attestation import bind_local_dev_device_if_unset

            bind_local_dev_device_if_unset()
        audit_service.record_security_event(
            actor=f"{res['user']['role']}:{res['user']['id']}",
            action="auth_login_otp_requested" if res.get("otp_required") else "auth_login",
            detail={
                "username": res["user"]["username"],
                "display_name": res["user"].get("display_name") or res["user"]["username"],
                "role": res["user"]["role"],
                "otp_required": bool(res.get("otp_required")),
            },
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface="auth_api",
        )
        return res

    result = await run_in_threadpool(_login)
    _set_media_auth_cookie(request, response, result)
    return result


@router.post("/api/auth/jit")
async def auth_jit(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _jit() -> dict[str, Any]:
        rt.ensure_store()
        actor = rt.require_verified_admin(authorization)
        fp = security_guards.resolve_client_fingerprint(
            request, trusted_proxies=get_settings().resolved_trusted_proxies
        )
        if not (
            jit_dec := security_guards.rate_limiter.check(
                bucket="jit-ip", identity=fp["ip"] or "127.0.0.1", max_requests=20, window_seconds=900
            )
        ).allowed:
            raise HTTPException(
                status_code=429,
                detail="Too many JIT verification attempts.",
                headers={"Retry-After": str(jit_dec.retry_after)},
            )
        payload = rt.validate(JitAuthRequest, body)
        issued = auth_service.auth_service.issue_jit_token(str(actor["id"]), payload.password)
        audit_service.record_security_event(
            actor=security.actor_audit_ref(actor),
            action="jit_elevate",
            detail={"jti": issued["jti"]},
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface="admin_security",
        )
        return issued

    return await run_in_threadpool(_jit)


@router.post("/api/auth/register", status_code=201)
async def auth_register(request: Request, body: dict[str, Any] | None = Body(default=None)) -> dict[str, Any]:
    rt = get_router_runtime()

    def _reg() -> dict[str, Any]:
        rt.ensure_store()
        trusted = get_settings().resolved_trusted_proxies
        ip = security_guards.resolve_client_ip(request, trusted_proxies=trusted)
        if not (
            ip_dec := security_guards.rate_limiter.check(
                bucket="register-ip", identity=ip, max_requests=20, window_seconds=900
            )
        ).allowed:
            raise HTTPException(
                status_code=429,
                detail="Too many registration attempts from this IP. Please try again later.",
                headers={"Retry-After": str(ip_dec.retry_after)},
            )
        payload = rt.validate(RegisterRequest, body)
        if not (
            id_dec := security_guards.rate_limiter.check(
                bucket="register-id", identity=payload.email, max_requests=8, window_seconds=900
            )
        ).allowed:
            raise HTTPException(
                status_code=429,
                detail="Too many registration attempts for this email. Please try again later.",
                headers={"Retry-After": str(id_dec.retry_after)},
            )
        consent_meta: dict[str, Any] | None = None
        if payload.accepted_privacy_terms is True:
            consent_meta = {
                "accepted": True,
                "privacy_policy_version": payload.privacy_policy_version,
                "terms_version": payload.terms_version,
                "ip_hash": hashlib.sha256(ip.encode("utf-8")).hexdigest() if ip else "",
                "user_agent": (request.headers.get("user-agent") or "")[:256],
            }
        return auth_service.auth_service.start_registration(
            username=payload.username,
            phone=payload.phone,
            email=payload.email,
            password=payload.password,
            consent=consent_meta,
        )

    return await run_in_threadpool(_reg)


@router.post("/api/auth/request-otp")
async def auth_request_otp(request: Request, body: dict[str, Any] | None = Body(default=None)) -> dict[str, Any]:
    rt = get_router_runtime()

    def _otp() -> dict[str, Any]:
        rt.ensure_store()
        trusted = get_settings().resolved_trusted_proxies
        ip = security_guards.resolve_client_ip(request, trusted_proxies=trusted)
        if not (
            otp_dec := security_guards.rate_limiter.check(
                bucket="otp-request", identity=ip, max_requests=30, window_seconds=900
            )
        ).allowed:
            raise HTTPException(
                status_code=429,
                detail="Too many OTP requests. Please try again later.",
                headers={"Retry-After": str(otp_dec.retry_after)},
            )
        payload = rt.validate(RequestOtpRequest, body)
        return auth_service.auth_service.request_otp(identifier=payload.identifier, purpose=payload.purpose)

    return await run_in_threadpool(_otp)


@router.post("/api/auth/verify-otp")
async def auth_verify_otp(
    request: Request, response: Response, body: dict[str, Any] | None = Body(default=None)
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _verify() -> dict[str, Any]:
        rt.ensure_store()
        trusted = get_settings().resolved_trusted_proxies
        ip = security_guards.resolve_client_ip(request, trusted_proxies=trusted)
        if not (
            ip_dec := security_guards.rate_limiter.check(
                bucket="verify-otp-ip", identity=ip, max_requests=60, window_seconds=900
            )
        ).allowed:
            raise HTTPException(
                status_code=429,
                detail="Too many OTP verification attempts. Please try again later.",
                headers={"Retry-After": str(ip_dec.retry_after)},
            )
        payload = rt.validate(VerifyOtpRequest, body)
        if not (
            id_dec := security_guards.rate_limiter.check(
                bucket="verify-otp-id", identity=payload.identifier.lower(), max_requests=15, window_seconds=900
            )
        ).allowed:
            raise HTTPException(
                status_code=429,
                detail="Too many OTP verification attempts for this identifier. Please try again later.",
                headers={"Retry-After": str(id_dec.retry_after)},
            )
        res = auth_service.auth_service.verify_otp(identifier=payload.identifier, otp_code=payload.otp_code)
        from backend.app.cache import invalidate_hot_caches

        invalidate_hot_caches()
        return res

    result = await run_in_threadpool(_verify)
    _set_media_auth_cookie(request, response, result)
    return result
