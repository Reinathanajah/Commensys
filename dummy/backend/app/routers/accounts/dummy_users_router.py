"""Admin CRUD endpoints for dynamic dummy & managed test users (Bagian 04)."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Body, Header, HTTPException, Query, Request
from fastapi.concurrency import run_in_threadpool

from backend.app import audit as audit_service, auth_service, presence_service, security, security_guards
from backend.app.audit import user_delete_detail
from backend.app.auth.accounts.account_cleanup import finalize_deleted_user_runtime
from backend.app.config import get_settings
from backend.app.routers.accounts.admin_accounts_router import broadcast_users_updated
from backend.app.routers.runtime import get_router_runtime
from backend.app.schemas import DummyUserCreateRequest, DummyUserUpdateRequest

router = APIRouter(tags=["users-admin"])


def _require_admin(authorization: str | None, *, dummy_endpoint: bool = False) -> dict[str, Any]:
    if dummy_endpoint and get_settings().is_production_env:
        raise HTTPException(status_code=403, detail="Dummy accounts API is disabled in production.")
    rt = get_router_runtime()
    rt.ensure_store()
    if security.is_strict_auth_active():
        return dict(rt.require_verified_admin(authorization))
    actor = security.require_authenticated_actor(authorization)
    security.require_role(actor, security.ADMIN_ROLE)
    return dict(actor)


def _client_ip(request: Request | None) -> str:
    if request is None:
        return "127.0.0.1"
    return security_guards.resolve_client_ip(request, trusted_proxies=get_settings().resolved_trusted_proxies)


def _sync_dummy_presence(user_record: dict[str, Any]) -> None:
    lat = user_record.get("initial_lat")
    lng = user_record.get("initial_lng")
    if lat is not None and lng is not None:
        presence_service.presence_service.update_location(
            user_record,
            latitude=float(lat),
            longitude=float(lng),
            location_source="admin_seed",
            client_surface="admin_dummy",
        )
    else:
        presence_service.presence_service.update_user_metadata(
            str(user_record["id"]),
            display_name=user_record.get("display_name"),
            role=user_record.get("role"),
        )


async def _handle_create(
    body: dict[str, Any] | None,
    authorization: str | None,
    *,
    request: Request | None = None,
    dummy_endpoint: bool = False,
) -> dict[str, Any]:
    def _exec() -> dict[str, Any]:
        actor = _require_admin(authorization, dummy_endpoint=dummy_endpoint)
        payload = get_router_runtime().validate(DummyUserCreateRequest, body)
        created = auth_service.auth_service.create_managed_user(
            username=payload.username,
            password=payload.password,
            display_name=payload.display_name,
            role=payload.role,
            phone=payload.phone,
            email=payload.email,
            verified=payload.verified,
            initial_lat=payload.initial_lat,
            initial_lng=payload.initial_lng,
            is_dummy=True,
        )
        _sync_dummy_presence(created)
        audit_service.record_security_event(
            actor=security.actor_audit_ref(actor),
            action="managed_user_created",
            detail={
                "target_id": created["id"],
                "target_display_name": created.get("display_name"),
                "target_email": created.get("email"),
                "role": created.get("role"),
            },
            ip=_client_ip(request),
            fingerprint=str(actor.get("id") or ""),
            surface="admin_web",
        )
        return created

    created = await run_in_threadpool(_exec)
    await broadcast_users_updated("user_created", created["id"])
    return created


async def _handle_update(
    user_id: str,
    body: dict[str, Any] | None,
    *,
    dummy_only: bool,
    authorization: str | None,
    request: Request | None = None,
) -> dict[str, Any]:
    def _exec() -> dict[str, Any]:
        actor = _require_admin(authorization, dummy_endpoint=dummy_only)
        payload = get_router_runtime().validate(DummyUserUpdateRequest, body)
        updated = auth_service.auth_service.update_managed_user(
            user_id, dummy_only=dummy_only, **payload.model_dump(exclude_unset=True)
        )
        _sync_dummy_presence(updated)
        audit_service.record_security_event(
            actor=security.actor_audit_ref(actor),
            action="managed_user_updated",
            detail={
                "target_id": user_id,
                "target_display_name": updated.get("display_name"),
                "target_email": updated.get("email"),
            },
            ip=_client_ip(request),
            fingerprint=str(actor.get("id") or ""),
            surface="admin_web",
        )
        return updated

    updated = await run_in_threadpool(_exec)
    await broadcast_users_updated("user_updated", user_id)
    return updated


async def _handle_delete(
    user_id: str, *, force: bool, dummy_only: bool, authorization: str | None, request: Request | None = None
) -> dict[str, Any]:
    from backend.app.calls.signal_locks import get_call_lock

    rt = get_router_runtime()

    def _exec() -> tuple[dict[str, Any], dict[str, Any] | None, dict[str, Any] | None, dict[str, Any]]:
        actor = _require_admin(authorization, dummy_endpoint=dummy_only)
        target_snap = auth_service.auth_service.get_user(user_id)
        active_call_lock = get_call_lock(rt, user_id)
        result = auth_service.auth_service.delete_managed_user(user_id, force=force, dummy_only=dummy_only)
        audit_service.record_security_event(
            actor=security.actor_audit_ref(actor),
            action="managed_user_deleted",
            detail=user_delete_detail(user_id, target_snap, force=force),
            ip=_client_ip(request),
            fingerprint=str(actor.get("id") or ""),
            surface="admin_web",
        )
        return actor, target_snap, active_call_lock, result

    actor, target_snap, active_call_lock, result = await run_in_threadpool(_exec)
    purged_ids = await finalize_deleted_user_runtime(
        rt,
        user_id,
        actor,
        reason="managed_user_deleted",
        presence_svc=presence_service.presence_service,
        auth_svc=auth_service.auth_service,
        broadcast_users_fn=broadcast_users_updated,
        purge_all_reported_incidents=True,
        deleted_user_snapshot=target_snap,
        active_call_lock=active_call_lock,
    )
    return {**result, "purged_incident_ids": purged_ids}


@router.get("/api/users")
def list_users_admin(
    dummy_only: bool = False,
    role: str | None = None,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> list[dict[str, Any]]:
    _require_admin(authorization)
    return auth_service.auth_service.list_users(dummy_only=dummy_only, role=role)


@router.post("/api/users", status_code=201)
async def create_user_admin(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await _handle_create(body, authorization, request=request)


@router.patch("/api/users/{user_id}")
async def update_user_admin(
    user_id: str,
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await _handle_update(user_id, body, dummy_only=False, authorization=authorization, request=request)


@router.delete("/api/users/{user_id}")
async def delete_user_admin(
    user_id: str,
    request: Request,
    force: bool = Query(default=False),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await _handle_delete(user_id, force=force, dummy_only=False, authorization=authorization, request=request)


@router.get("/api/admin/dummy-users")
def list_dummy_users(
    role: str | None = None, authorization: str | None = Header(default=None, alias="Authorization")
) -> list[dict[str, Any]]:
    _require_admin(authorization, dummy_endpoint=True)
    return auth_service.auth_service.list_users(dummy_only=True, role=role)


@router.post("/api/admin/dummy-users", status_code=201)
async def create_dummy_user(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await _handle_create(body, authorization, request=request, dummy_endpoint=True)


@router.patch("/api/admin/dummy-users/{user_id}")
async def update_dummy_user(
    user_id: str,
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    return await _handle_update(user_id, body, dummy_only=True, authorization=authorization, request=request)


@router.delete("/api/admin/dummy-users/{user_id}")
async def delete_dummy_user(
    user_id: str, request: Request, authorization: str | None = Header(default=None, alias="Authorization")
) -> dict[str, Any]:
    return await _handle_delete(user_id, force=False, dummy_only=True, authorization=authorization, request=request)
