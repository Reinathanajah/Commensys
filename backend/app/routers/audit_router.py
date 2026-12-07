"""Router audit log, query, dan ekspor aman CSV/JSONL (Bagian 8)."""

from __future__ import annotations

from typing import Annotated, Any

from fastapi import APIRouter, Header, Query, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import PlainTextResponse

from backend.app import security, security_guards
from backend.app import audit as audit_service
from backend.app import auth_service
from backend.app.audit import hydrate_audit_rows
from ..config import get_settings
from .runtime import get_router_runtime

router = APIRouter(tags=["audit"])


@router.get("/api/audit")
async def audit(
    incident_id: str | None = None,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> list[dict[str, Any]]:
    rt = get_router_runtime()
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _load() -> list[dict[str, Any]]:
        security.optional_actor(authorization)
        entries = hydrate_audit_rows(rt.list_audit_log(), store_map=rt.store_map, auth_svc=auth_service.auth_service)
        return entries if incident_id is None else [e for e in entries if e.get("incident_id") == incident_id]

    return await run_in_threadpool(_load)


@router.get("/api/audit/query")
async def audit_query(
    incident_id: str | None = None,
    actor: str | None = None,
    action: str | None = None,
    surface: str | None = None,
    source: str | None = None,
    q: str | None = None,
    since: str | None = None,
    until: str | None = None,
    limit: Annotated[int, Query(ge=1, le=500)] = 100,
    offset: Annotated[int, Query(ge=0)] = 0,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    await run_in_threadpool(rt.require_verified_admin, authorization)
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _query() -> dict[str, Any]:
        result = audit_service.query_audit_logs(
            rt.list_audit_log(),
            incident_id=incident_id,
            actor=actor,
            action=action,
            surface=surface,
            source=source,
            q=q,
            since=since,
            until=until,
            limit=limit,
            offset=offset,
        )
        if isinstance(result.get("items"), list):
            result["items"] = hydrate_audit_rows(
                result["items"], store_map=rt.store_map, auth_svc=auth_service.auth_service
            )
        return result

    return await run_in_threadpool(_query)


@router.get("/api/audit/export")
async def audit_export(
    request: Request,
    fmt: Annotated[str, Query(pattern="^(json|jsonl|csv)$")] = "json",
    mode: Annotated[str, Query(pattern="^(standard|privileged)$")] = "standard",
    incident_id: str | None = None,
    actor: str | None = None,
    action: str | None = None,
    surface: str | None = None,
    source: str | None = None,
    q: str | None = None,
    since: str | None = None,
    until: str | None = None,
    limit: Annotated[int, Query(ge=1, le=5000)] = 1000,
    offset: Annotated[int, Query(ge=0)] = 0,
    filename: str | None = None,
    authorization: str | None = Header(default=None, alias="Authorization"),
    x_jit_token: str | None = Header(default=None, alias="X-JIT-Token"),
) -> PlainTextResponse:
    rt = get_router_runtime()
    admin_actor = await run_in_threadpool(
        lambda: rt.require_verified_admin(authorization, x_jit_token=x_jit_token, require_jit=(mode == "privileged"))
    )
    if rt.sync_stale is not None:
        await rt.sync_stale()

    def _build_export() -> tuple[str, str, dict[str, str]]:
        cfg = get_settings()
        logs = rt.list_audit_log()
        arch = audit_service.archive_expired_audit_logs(
            logs, archive_dir=cfg.resolved_audit_archive_dir, retention_days=cfg.audit_archive_days, settings=cfg
        )
        result = audit_service.query_audit_logs(
            logs,
            incident_id=incident_id,
            actor=actor,
            action=action,
            surface=surface,
            source=source,
            q=q,
            since=since,
            until=until,
            limit=limit,
            offset=offset,
            max_limit=5000,
        )
        hydrated_items = hydrate_audit_rows(result["items"], store_map=rt.store_map, auth_svc=auth_service.auth_service)
        meta = {
            "exported_at": audit_service.hash_chain.now_iso(),
            "retention_days": cfg.audit_archive_days,
            "chain_valid": result["chain_valid"],
            "archive_catalog": {
                "archived_this_run": arch["archived_count"],
                "catalog_batches": arch["catalog_batches"],
                "archives": arch["catalog"][-5:],
            },
        }
        body, media_type, default_fn = audit_service.export_audit_logs(hydrated_items, fmt=fmt, meta=meta)
        ext = "csv" if fmt == "csv" else ("jsonl" if fmt == "jsonl" else "json")
        clean_stem = "".join(ch for ch in str(filename or "").strip() if ch.isalnum() or ch in ("_", "-")).strip("_-")
        safe_fn = f"{clean_stem}.{ext}" if clean_stem.startswith("Log_Commensys_") else default_fn
        fp = security_guards.resolve_client_fingerprint(request, trusted_proxies=cfg.resolved_trusted_proxies)
        audit_service.record_security_event(
            actor=security.actor_audit_ref(admin_actor),
            action="audit_export",
            detail={"format": fmt, "mode": mode, "count": len(hydrated_items), "archived_new": arch["archived_count"]},
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface="admin_web",
        )
        return (
            body,
            media_type,
            {
                "Content-Disposition": f'attachment; filename="{safe_fn}"',
                "X-Content-Type-Options": "nosniff",
                "X-Audit-Archive-Batches": str(arch["catalog_batches"]),
                "X-Audit-Archived-New": str(arch["archived_count"]),
            },
        )

    body, media_type, headers = await run_in_threadpool(_build_export)
    return PlainTextResponse(content=body, media_type=media_type, headers=headers)


@router.get("/api/audit/archives")
def list_audit_archives(
    check: bool = True, authorization: str | None = Header(default=None, alias="Authorization")
) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.require_verified_admin(authorization)
    cfg = get_settings()
    if check:
        arch = audit_service.archive_expired_audit_logs(
            rt.list_audit_log(),
            archive_dir=cfg.resolved_audit_archive_dir,
            retention_days=cfg.audit_archive_days,
            settings=cfg,
        )
        return {
            "retention_days": cfg.audit_archive_days,
            "archived_this_run": arch["archived_count"],
            "catalog_batches": arch["catalog_batches"],
            "archives": arch["catalog"],
        }
    cat = audit_service.load_audit_catalog(cfg.resolved_audit_archive_dir, settings=cfg)
    return {
        "retention_days": cfg.audit_archive_days,
        "archived_this_run": 0,
        "catalog_batches": len(cat["catalog"]),
        "archives": cat["catalog"],
    }


@router.post("/api/audit/archives/run")
def run_audit_archives_now(authorization: str | None = Header(default=None, alias="Authorization")) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.require_verified_admin(authorization)
    cfg = get_settings()
    return audit_service.archive_expired_audit_logs(
        rt.list_audit_log(),
        archive_dir=cfg.resolved_audit_archive_dir,
        retention_days=cfg.audit_archive_days,
        settings=cfg,
    )


@router.get("/api/audit/archives/{archive_id}")
def get_audit_archive_dump(
    archive_id: str, authorization: str | None = Header(default=None, alias="Authorization")
) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.require_verified_admin(authorization)
    dump = audit_service.read_audit_archive_dump(
        get_settings().resolved_audit_archive_dir, archive_id, settings=get_settings()
    )
    if dump is None:
        from fastapi import HTTPException

        raise HTTPException(status_code=404, detail="Audit archive dump not found.")
    return dump
