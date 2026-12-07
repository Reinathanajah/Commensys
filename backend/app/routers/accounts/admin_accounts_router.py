"""Router khusus pengelolaan multi-admin dinamis tanpa kebutuhan username statis."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Body, Header, Query, Request
from fastapi.concurrency import run_in_threadpool

from ... import audit as audit_service, auth_service, presence_service, security, security_guards
from ...audit import user_delete_detail
from ...config import get_settings
from ...moderation import moderation_service
from ...moderation.report_notifications import counts_for
from ...schema_models import AdminCreateRequest
from ...security_guard.avatar_security import resolve_default_avatar_color
from ...workflow.user_stats import summarize_actor_activity_counts
from ..runtime import get_router_runtime, prep_admin_actor, run_sync

router = APIRouter()


def _serialize_admin_directory_user(
    user: dict[str, Any],
    *,
    actor_id: str,
    incidents: list[dict[str, Any]],
    reports: list[dict[str, Any]],
    presence_map: dict[str, dict[str, Any]],
) -> dict[str, Any]:
    uid = str(user.get("id") or "").strip()
    role = str(user.get("role") or "reporter").strip().lower()
    display_name = str(user.get("display_name") or user.get("username") or "Warga Siaga").strip()
    alts = [str(user.get(k)) for k in ("username", "email", "phone") if user.get(k)]
    rep_cnt, resp_cnt = counts_for(reports, uid, user.get("username"), alt_identifiers=alts)
    req_cnt, vol_cnt = summarize_actor_activity_counts(incidents, user, fallback_ref=uid)
    is_online = bool((presence_map.get(uid) or {}).get("is_online", False))
    avatar_color = user.get("avatar_color") or resolve_default_avatar_color(user)
    can_delete = bool(uid and uid != actor_id and role != security.ADMIN_ROLE)
    joined_raw = str(user.get("created_at") or "")
    return {
        "id": uid,
        "userId": uid,
        "user_id": uid,
        "username": user.get("username") or uid,
        "displayName": display_name,
        "display_name": display_name,
        "email": user.get("email"),
        "phone": user.get("phone"),
        "role": role,
        "joinedIn": joined_raw[:10],
        "joined_at": joined_raw or None,
        "avatarData": user.get("avatar_data"),
        "avatar_data": user.get("avatar_data"),
        "avatarColor": avatar_color,
        "avatar_color": avatar_color,
        "isOnline": is_online,
        "is_online": is_online,
        "requestTicketCount": int(req_cnt),
        "request_ticket_count": int(req_cnt),
        "volunteeringDoneCount": int(vol_cnt),
        "volunteering_done_count": int(vol_cnt),
        "reportedCount": int(rep_cnt),
        "reportedAccu": int(rep_cnt),
        "respondedCount": int(resp_cnt),
        "isCallBlocked": False,
        "is_call_blocked": False,
        "canDeleteUser": can_delete,
        "can_delete_user": can_delete,
    }


def _matches_user_query(entry: dict[str, Any], query: str) -> bool:
    if not query:
        return True
    haystack = " ".join(str(entry.get(k) or "") for k in ("displayName", "username", "email", "userId")).lower()
    return query in haystack


@router.get("/api/admin/users")
async def list_admin_directory_users(
    q: str | None = Query(default=None),
    include_admins: bool = Query(default=False),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> list[dict[str, Any]]:
    rt = get_router_runtime()
    actor = await prep_admin_actor(rt, authorization)
    if rt.sync_stale is not None:
        await rt.sync_stale()
    clean_q = str(q or "").strip().lower()

    def _load() -> list[dict[str, Any]]:
        actor_id = str((actor or {}).get("id") or "").strip()
        viewer = dict(actor) if actor is not None else {"id": "admin", "role": security.ADMIN_ROLE}
        incidents = rt.list_incidents()
        pres_map = presence_service.presence_service.snapshot_by_user_id(viewer)
        with moderation_service.moderation_service._lock:
            reports = [dict(r) for r in moderation_service.moderation_service._reports.values()]
        users = auth_service.auth_service.list_users()
        out: list[dict[str, Any]] = []
        for u in users:
            role = str(u.get("role") or "").strip().lower()
            if not include_admins and role == security.ADMIN_ROLE:
                continue
            item = _serialize_admin_directory_user(
                u,
                actor_id=actor_id,
                incidents=incidents,
                reports=reports,
                presence_map=pres_map,
            )
            if _matches_user_query(item, clean_q):
                out.append(item)
        out.sort(key=lambda r: (str(r["displayName"]).lower(), str(r["userId"])))
        return out

    return await run_sync(_load)


async def broadcast_users_updated(action: str, user_id: str | None = None) -> None:
    """Siarkan mutasi roster admin/pengguna ke semua Admin Console secara realtime."""
    rt = get_router_runtime()
    admins = await run_in_threadpool(lambda: auth_service.auth_service.list_users(role="admin"))
    await rt.broadcaster.send(
        {
            "type": "admin.users_updated",
            "action": action,
            "user_id": user_id,
            "admin_count": len(admins),
            "admins": admins,
        }
    )


@router.get("/api/admin/admins")
def list_admin_accounts(authorization: str | None = Header(default=None, alias="Authorization")) -> dict[str, Any]:
    rt = get_router_runtime()
    actor = rt.require_verified_admin(authorization)
    admins = auth_service.auth_service.list_users(role="admin")
    return {"admins": admins, "admin_count": len(admins), "active_admin_id": actor["id"]}


def _requires_admin_jit(x_jit_token: str | None) -> bool:
    return bool(x_jit_token) or (
        security.is_strict_auth_active() and bool(auth_service.auth_service.list_users(role="admin"))
    )


@router.post("/api/admin/admins", status_code=201)
async def create_admin_account(
    request: Request,
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
    x_jit_token: str | None = Header(default=None, alias="X-JIT-Token"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _create() -> dict[str, Any]:
        actor = rt.require_verified_admin(
            authorization, x_jit_token=x_jit_token, require_jit=_requires_admin_jit(x_jit_token)
        )
        payload = rt.validate(AdminCreateRequest, body)
        default_name = get_settings().seed_admin_display_name.strip() or "Admin"
        created = auth_service.auth_service.create_managed_user(
            username=None,
            password=payload.password,
            display_name=(payload.display_name or "").strip() or default_name,
            role="admin",
            is_dummy=False,
        )
        fp = security_guards.resolve_client_fingerprint(
            request, trusted_proxies=get_settings().resolved_trusted_proxies
        )
        audit_service.record_security_event(
            actor=security.actor_audit_ref(actor),
            action="admin_account_created",
            detail={"target_id": created["id"], "display_name": created["display_name"]},
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface="admin_web",
        )
        return created

    created = await run_in_threadpool(_create)
    await broadcast_users_updated("admin_created", created["id"])
    admins = await run_in_threadpool(lambda: auth_service.auth_service.list_users(role="admin"))
    return {"admin": created, "admin_count": len(admins)}


@router.delete("/api/admin/admins/{user_id}")
async def delete_admin_account(
    user_id: str,
    request: Request,
    authorization: str | None = Header(default=None, alias="Authorization"),
    x_jit_token: str | None = Header(default=None, alias="X-JIT-Token"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _delete() -> dict[str, Any]:
        actor = rt.require_verified_admin(
            authorization, x_jit_token=x_jit_token, require_jit=_requires_admin_jit(x_jit_token)
        )
        target_snap = auth_service.auth_service.get_user(user_id)
        result = auth_service.auth_service.delete_managed_user(user_id, force=True, dummy_only=False)
        fp = security_guards.resolve_client_fingerprint(
            request, trusted_proxies=get_settings().resolved_trusted_proxies
        )
        audit_service.record_security_event(
            actor=security.actor_audit_ref(actor),
            action="admin_account_deleted",
            detail=user_delete_detail(user_id, target_snap, force=True),
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface="admin_web",
        )
        return result

    result = await run_in_threadpool(_delete)
    await broadcast_users_updated("admin_deleted", user_id)
    admins = await run_in_threadpool(lambda: auth_service.auth_service.list_users(role="admin"))
    return {**result, "admin_count": len(admins)}
