"""FastAPI application assembly with production docs/static surface gating."""

from __future__ import annotations

from pathlib import Path
from typing import Any
from collections.abc import Callable

from fastapi import FastAPI, Request, Response
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

from backend.app import admin_control, security_guards
from backend.app.runtime.observability import run_http_observability
from backend.app.auth.devices import (
    is_direct_local_dev_loopback,
    reset_verified_device_id,
    set_verified_device_id,
    verify_request_device_attestation,
)
from backend.app.auth.devices.attestation import _IS_LOCAL_DEV_LOOPBACK


def _resolve_all_routers() -> tuple[Any, ...]:
    from backend.app.routers import (
        admin_accounts_router,
        admin_security_router,
        audit_router,
        auth_profile_router,
        auth_session_router,
        broadcast_router,
        calendar_history_router,
        calls_router,
        clusters_router,
        directory_router,
        dummy_users_router,
        encounters_router,
        geo_router,
        health_router,
        intake_router,
        media_router,
        moderation_router,
        notifications_router,
        password_reset_router,
        presence_router,
        privacy_rights_router,
        resolution_router,
        routing_router,
        survey_router,
        triage_router,
        user_relations_router,
        volunteer_router,
    )

    return (
        admin_accounts_router,
        admin_security_router,
        audit_router,
        auth_session_router,
        auth_profile_router,
        broadcast_router,
        calendar_history_router,
        calls_router,
        clusters_router,
        directory_router,
        dummy_users_router,
        encounters_router,
        geo_router,
        health_router,
        media_router,
        moderation_router,
        notifications_router,
        password_reset_router,
        presence_router,
        privacy_rights_router,
        routing_router,
        survey_router,
        triage_router,
        intake_router,
        user_relations_router,
        volunteer_router,
        resolution_router,
    )


def get_app_runtime(request: Request) -> Any:
    """Resolve bound RouterRuntime from FastAPI app.state DI container."""
    from backend.app.routers.runtime import get_router_runtime

    return getattr(request.app.state, "runtime", None) or get_router_runtime()


def build_fastapi_app(
    *,
    lifespan: Any,
    get_settings_fn: Callable[[], Any],
    web_directory: Path,
    runtime: Any | None = None,
    database: Any | None = None,
    broadcaster: Any | None = None,
) -> FastAPI:
    settings = get_settings_fn()
    expose_docs = (not settings.is_production_env) or settings.serve_docs_on_public
    app = FastAPI(
        title="Commencys",
        version="0.2.0-api",
        lifespan=lifespan,
        docs_url="/docs" if expose_docs else None,
        redoc_url="/redoc" if expose_docs else None,
        openapi_url="/openapi.json" if expose_docs else None,
    )
    from backend.app import auth_service as auth_mod
    from backend.app.audit import archiver as audit_mod
    from backend.app.moderation import moderation_service as moderation_mod
    from backend.app.presence import service as presence_mod

    app.state.runtime = runtime
    app.state.database = database
    app.state.broadcaster = broadcaster
    app.state.auth_service = auth_mod.auth_service
    app.state.admin_control = admin_control.admin_control
    app.state.presence_service = presence_mod.presence_service
    app.state.moderation_service = moderation_mod.moderation_service
    app.state.audit_archiver = audit_mod
    app.state.notif_cache = {}
    app.add_middleware(GZipMiddleware, minimum_size=1024, compresslevel=4)
    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.resolved_cors_origins,
        allow_origin_regex=r"^https?://(127\.0\.0\.1|localhost)(:\d+)?$",
        allow_credentials=True,
        allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
        allow_headers=[
            "Authorization",
            "Content-Type",
            "Idempotency-Key",
            "X-CSRF-Token",
            "X-JIT-Token",
            "X-Client-Fingerprint",
            "X-Admin-Device-Id",
            "X-Admin-Device-Ts",
            "X-Admin-Device-Nonce",
            "X-Admin-Device-Sig",
            "X-Device-Tz-Offset",
            "X-Surface",
            "Range",
        ],
    )

    @app.middleware("http")
    async def security_defense_middleware(request: Request, call_next: Any) -> Response:
        async def _observed_next(req: Request) -> Response:
            cur_settings = get_settings_fn()
            dev_ok, dev_id, dev_reason = verify_request_device_attestation(req, cur_settings)
            if not dev_ok:
                security_guards.security_telemetry.inc("blocked_device_attestation")
                return JSONResponse(
                    status_code=403, content={"detail": f"Admin device verification failed: {dev_reason}"}
                )
            dev_tok = set_verified_device_id(dev_id)
            local_tok = _IS_LOCAL_DEV_LOOPBACK.set(is_direct_local_dev_loopback(req, cur_settings))
            try:

                async def _guarded_next(inner_req: Request) -> Response:
                    if inner_req.method.upper() not in {"GET", "HEAD", "OPTIONS"} and not inner_req.url.path.startswith(
                        ("/api/admin/", "/api/auth/")
                    ):
                        checker = getattr(admin_control.admin_control, "is_remote_freeze_active", None)
                        if callable(checker):
                            frozen = bool(checker())
                        else:
                            from fastapi.concurrency import run_in_threadpool

                            frozen = bool(
                                await run_in_threadpool(
                                    lambda: admin_control.admin_control.get_flows()["policy"].get("remote_freeze")
                                )
                            )
                        if frozen:
                            return JSONResponse(
                                status_code=503,
                                content={"detail": "Sistem sedang dibekukan sementara oleh administrator."},
                            )
                    return await call_next(inner_req)

                return await security_guards.run_security_middleware(req, _guarded_next, settings=cur_settings)
            finally:
                _IS_LOCAL_DEV_LOOPBACK.reset(local_tok)
                reset_verified_device_id(dev_tok)

        return await run_http_observability(request, _observed_next)

    for router in _resolve_all_routers():
        app.include_router(router)
    if settings.serve_public_web and web_directory.exists():
        app.mount("/", StaticFiles(directory=web_directory), name="web")
    return app
