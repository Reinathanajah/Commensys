"""Liveness, database readiness, and non-blocking dependency health endpoints."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Header, HTTPException, Request, Response, WebSocket
from fastapi.concurrency import run_in_threadpool

from backend.app import admin_control, security, security_guards
from backend.app.config import get_settings
from backend.app.persistence import health_probes
from backend.app.realtime import ws_alerts
from backend.app.runtime.observability import render_prometheus_metrics
from backend.app.security_guard.client_resolver import clean_ip_string, is_loopback_ip, is_public_cad_blocked
from ..runtime import get_router_runtime

router = APIRouter(tags=["health"])


@router.get("/health")
async def health() -> dict[str, Any]:
    """Process liveness probe."""
    return {"status": "ok", "service": "commencys-mvp"}


@router.get("/health/database")
async def health_database() -> dict[str, Any]:
    """Readiness probe checking both database pool reachability and state store."""
    rt = get_router_runtime()
    db = rt.get_database()
    status = await run_in_threadpool(db.status)
    store_ok = await run_in_threadpool(rt.store_ready)
    return {
        "ready": bool(status.reachable and store_ok),
        "storage_backend": get_settings().resolved_state_backend,
        "storage_reachable": store_ok,
        "database": rt.database_report(status),
    }


@router.get("/api/health")
async def api_health() -> dict[str, Any]:
    """API-prefixed storage health summary."""
    rt = get_router_runtime()
    store_ok = await run_in_threadpool(rt.store_ready)
    return {
        "status": "ok" if store_ok else "degraded",
        "service": "commencys-mvp",
        "storage_backend": get_settings().resolved_state_backend,
        "ready": bool(store_ok),
    }


@router.get("/health/dependencies")
@router.get("/api/health/dependencies")
async def health_dependencies() -> dict[str, Any]:
    """Aggregated non-blocking dependency telemetry across storage, Redis, OSRM, Laya, email OTP, and media."""
    rt = get_router_runtime()
    return await health_probes.collect_dependency_health(
        settings=get_settings(),
        database=rt.get_database(),
        store_ready_fn=rt.store_ready,
        database_report_fn=rt.database_report,
    )


def _require_metrics_access(request: Request, authorization: str | None) -> None:
    rt = get_router_runtime()
    if authorization and authorization.strip():
        rt.require_verified_admin(authorization)
        return
    settings = get_settings()
    peer = clean_ip_string(request.client.host if request.client else "")
    host = (request.headers.get("host") or "").split(":", 1)[0].strip().lower()
    has_proxy = any(request.headers.get(h) for h in ("cf-connecting-ip", "x-forwarded-for", "x-real-ip", "forwarded"))
    resolved_ip = security_guards.resolve_client_ip(request, trusted_proxies=settings.resolved_trusted_proxies)
    public_host = bool(host and not is_loopback_ip(host) and (settings.is_production_env or host != "testserver"))
    if not is_loopback_ip(peer) or (has_proxy and not is_loopback_ip(resolved_ip)) or public_host:
        raise HTTPException(
            status_code=401,
            detail="Metrics endpoint requires loopback access or verified admin credentials.",
            headers={"WWW-Authenticate": "Bearer"},
        )


@router.get("/metrics")
@router.get("/api/admin/metrics")
async def prometheus_metrics(
    request: Request,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> Response:
    """Prometheus text v0.0.4 metrics restricted to loopback collectors or verified admins."""
    await run_in_threadpool(_require_metrics_access, request, authorization)
    rt = get_router_runtime()
    body = render_prometheus_metrics(
        broadcaster=rt.broadcaster,
        state_store=getattr(rt.get_database(), "_store", None),
        database=rt.get_database(),
        store_map=rt.store_map,
    )
    return Response(content=body, media_type="text/plain; version=0.0.4; charset=utf-8")


@router.websocket("/ws/alerts")
async def alerts(websocket: WebSocket) -> None:
    settings = get_settings()
    await ws_alerts.handle_alerts_websocket(
        websocket,
        broadcaster=get_router_runtime().broadcaster,
        allowed_origins=settings.resolved_cors_origins,
        is_allowed_origin=security_guards.is_allowed_origin,
        on_origin_rejected=lambda: security_guards.security_telemetry.inc("origin_rejected"),
        resolve_actor=security.resolve_actor,
        require_auth=bool(settings.strict_admin_auth or security.is_strict_auth_active()),
    )


@router.websocket("/ws/cad")
async def cad_alerts(websocket: WebSocket) -> None:
    settings = get_settings()
    await ws_alerts.handle_alerts_websocket(
        websocket,
        broadcaster=get_router_runtime().broadcaster,
        allowed_origins=settings.resolved_cors_origins,
        is_allowed_origin=security_guards.is_allowed_origin,
        on_origin_rejected=lambda: security_guards.security_telemetry.inc("origin_rejected"),
        resolve_actor=security.resolve_actor,
        require_auth=True,
        required_roles=("admin",),
    )


@router.get("/")
@router.get("/admin")
def dynamic_cad_entry(request: Request) -> Any:
    if is_public_cad_blocked(request):
        raise HTTPException(status_code=403, detail="Admin CAD surface is restricted to loopback CLI.")
    base = str(request.base_url).rstrip("/")
    return admin_control.stream_dynamic_cad_shell(base_url=base)
