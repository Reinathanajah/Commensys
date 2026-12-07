"""Router kontrol Admin Package, Graph Topologi, Probe Laya, & Remote Control (Bagian 8)."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping

from fastapi import APIRouter, Body, Header, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, ConfigDict, Field

from backend.app import admin_control, security, security_guards
from backend.app import audit as audit_service
from backend.app.admin.flows_persistence import emit_admin_control_event
from backend.app.auth.devices import device_registry, reset_verified_device_id, set_verified_device_id
from ..config import get_settings
from ..schemas import AdminFlowUpdateRequest, LayaProbeRequest, RemoteControlRequest
from .runtime import get_router_runtime, run_sync

router = APIRouter(tags=["admin-security"])


class AdminDeviceRegisterRequest(BaseModel):
    model_config = ConfigDict(extra="ignore")
    device_id: str = Field(..., min_length=12, max_length=24)
    public_key_spki: str = Field(..., min_length=20, max_length=256)
    platform: str = Field(default="", max_length=32)
    arch: str = Field(default="", max_length=24)
    signature: str | None = Field(default=None, max_length=256)


def _client_fp(request: Request) -> dict[str, Any]:
    return security_guards.resolve_client_fingerprint(request, trusted_proxies=get_settings().resolved_trusted_proxies)


@router.get("/api/admin/package/manifest")
def admin_package_manifest(
    request: Request,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.require_verified_admin(authorization)
    fp = _client_fp(request)
    pkg_decision = security_guards.rate_limiter.check(
        bucket="package-admin", identity=fp["ip"] or "127.0.0.1", max_requests=30, window_seconds=900
    )
    if not pkg_decision.allowed:
        raise HTTPException(
            status_code=429,
            detail="Package download rate limit exceeded.",
            headers={"Retry-After": str(pkg_decision.retry_after)},
        )
    return admin_control.get_package_manifest(rt.web_directory)


@router.get("/api/admin/package/bundle")
def admin_package_bundle(
    request: Request,
    authorization: str | None = Header(default=None, alias="Authorization"),
    x_jit_token: str | None = Header(default=None, alias="X-JIT-Token"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    admin_actor = rt.require_verified_admin(authorization, x_jit_token=x_jit_token, require_jit=True)
    bundle = admin_control.build_package_bundle(
        rt.web_directory, actor_username=str(admin_actor.get("username") or admin_actor["id"])
    )
    fp = _client_fp(request)
    audit_service.record_security_event(
        actor=security.actor_audit_ref(admin_actor),
        action="admin_package_download",
        detail={
            "package": bundle["package_name"],
            "file_count": bundle["file_count"],
            "bundle_sha256": bundle["bundle_sha256"],
        },
        ip=fp["ip"],
        fingerprint=fp["fingerprint"],
        surface="admin_cli",
    )
    return bundle


@router.get("/api/admin/security/status")
def admin_security_status(authorization: str | None = Header(default=None, alias="Authorization")) -> dict[str, Any]:
    get_router_runtime().require_verified_admin(authorization)
    return admin_control.admin_control.security_status()


@router.get("/api/admin/graph")
async def admin_live_graph(authorization: str | None = Header(default=None, alias="Authorization")) -> dict[str, Any]:
    rt = get_router_runtime()
    await run_in_threadpool(rt.ensure_store)
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _build() -> dict[str, Any]:
        admin_actor = rt.require_verified_admin(authorization)
        return admin_control.build_live_topology_graph(
            store=rt.snapshot_store(), audit_count=len(rt.list_audit_log()), actor=admin_actor
        )

    return await run_in_threadpool(_build)


@router.post("/api/admin/graph/flows")
async def admin_update_flows(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
    x_jit_token: str | None = Header(default=None, alias="X-JIT-Token"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _save() -> tuple[Mapping[str, Any], Any, dict[str, Any]]:
        admin_actor = rt.require_verified_admin(authorization, x_jit_token=x_jit_token, require_jit=True)
        payload = rt.validate(AdminFlowUpdateRequest, body)
        updated = admin_control.admin_control.update_flows(
            payload.model_dump(exclude_none=True), actor_id=admin_actor["id"]
        )
        return admin_actor, payload, updated

    admin_actor, payload, updated = await run_in_threadpool(_save)
    await emit_admin_control_event(
        rt,
        request,
        admin_actor,
        action="graph_flow_update",
        detail=payload.model_dump(exclude_none=True),
        surface="admin_web",
        ws_frame={
            "type": "admin.graph_updated",
            "version": updated.get("version", 1),
            "updated_by": updated.get("updated_by"),
            "updated_at": updated["updated_at"],
            "flows": updated,
        },
    )
    return updated


@router.post("/api/admin/laya/probe")
async def admin_laya_probe(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _probe() -> tuple[Mapping[str, Any], dict[str, Any], dict[str, Any]]:
        admin_actor = rt.require_verified_admin(authorization)
        payload = rt.validate(LayaProbeRequest, body)
        result = admin_control.admin_control.probe_laya(payload.url, warmup=payload.warmup)
        return admin_actor, result, admin_control.admin_control.get_flows()

    admin_actor, result, flows_snapshot = await run_in_threadpool(_probe)
    await emit_admin_control_event(
        rt,
        request,
        admin_actor,
        action="laya_probe",
        detail={"url": result["url"], "reachable": result["reachable"], "status": result["status_code"]},
        surface="admin_web",
        ws_frame={
            "type": "admin.graph_updated",
            "version": flows_snapshot.get("version", 1),
            "updated_by": flows_snapshot.get("updated_by"),
            "updated_at": flows_snapshot.get("updated_at"),
            "flows": flows_snapshot,
            "laya": result,
        },
    )
    return result


@router.post("/api/admin/remote/control")
async def admin_remote_control(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
    x_jit_token: str | None = Header(default=None, alias="X-JIT-Token"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    cmd_map = {
        "freeze": {"remote_freeze": True},
        "unfreeze": {"remote_freeze": False},
        "enable_strict_admin": {"strict_admin_auth": True},
        "disable_strict_admin": {"strict_admin_auth": False},
    }

    def _exec() -> tuple[Mapping[str, Any], Any, dict[str, Any]]:
        admin_actor = rt.require_verified_admin(authorization, x_jit_token=x_jit_token, require_jit=True)
        payload = rt.validate(RemoteControlRequest, body)
        outcome: dict[str, Any] = (
            {"flows": admin_control.admin_control.update_flows(cmd_map[payload.command], actor_id=admin_actor["id"])}
            if payload.command in cmd_map
            else {"laya": admin_control.admin_control.probe_laya(payload.target_url)}
        )
        return admin_actor, payload, outcome

    admin_actor, payload, outcome = await run_in_threadpool(_exec)
    await emit_admin_control_event(
        rt,
        request,
        admin_actor,
        action="remote_control",
        detail={"command": payload.command, "note": payload.note},
        surface="admin_remote",
        ws_frame={
            "type": "admin.remote_control",
            "command": payload.command,
            "version": outcome.get("flows", {}).get("version"),
            "updated_by": outcome.get("flows", {}).get("updated_by"),
            "flows": outcome.get("flows"),
            "laya": outcome.get("laya"),
        },
    )
    return {"status": "ok", "command": payload.command, **outcome}


@router.post("/api/admin/devices/register")
async def register_admin_device(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _register() -> dict[str, Any]:
        rt.ensure_store()
        actor = rt.require_verified_admin(authorization)
        payload = rt.validate(AdminDeviceRegisterRequest, body)
        rec = device_registry.register_device(
            device_id=payload.device_id,
            owner_user_id=str(actor["id"]),
            public_key_spki=payload.public_key_spki,
            platform=payload.platform,
            arch=payload.arch,
            signature_b64url=payload.signature,
        )
        tok = set_verified_device_id(rec["device_id"])
        try:
            fp = _client_fp(request)
            audit_service.record_security_event(
                actor=security.actor_audit_ref(actor),
                action="admin_device_registered",
                detail={"device_id": rec["device_id"], "platform": rec["platform"], "arch": rec["arch"]},
                ip=fp["ip"],
                fingerprint=fp["fingerprint"],
                surface="admin_cli",
            )
        finally:
            reset_verified_device_id(tok)
        return rec

    rec = await run_sync(_register)
    await rt.broadcaster.send({"type": "admin.devices_updated", "action": "registered", "device_id": rec["device_id"]})
    return rec


@router.get("/api/admin/devices")
async def list_admin_devices(
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _list() -> dict[str, Any]:
        rt.ensure_store()
        rt.require_verified_admin(authorization)
        return {"devices": device_registry.list_devices()}

    return await run_sync(_list)


@router.post("/api/admin/devices/{device_id}/revoke")
async def revoke_admin_device(
    device_id: str,
    request: Request,
    authorization: str | None = Header(default=None, alias="Authorization"),
    x_jit_token: str | None = Header(default=None, alias="X-JIT-Token"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _revoke() -> dict[str, Any]:
        rt.ensure_store()
        actor = rt.require_verified_admin(authorization, x_jit_token=x_jit_token, require_jit=True)
        rec = device_registry.revoke_device(device_id)
        fp = _client_fp(request)
        audit_service.record_security_event(
            actor=security.actor_audit_ref(actor),
            action="admin_device_revoked",
            detail={"revoked_device_id": rec["device_id"]},
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface="admin_security",
        )
        return rec

    rec = await run_sync(_revoke)
    await rt.broadcaster.send({"type": "admin.devices_updated", "action": "revoked", "device_id": rec["device_id"]})
    return rec
