"""Router direktori komunitas & anggota aktif (/api/users/directory & /api/directory/community)."""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Header, HTTPException
from fastapi.concurrency import run_in_threadpool

from .. import auth_service, presence_service, security
from backend.app.cache import canonical_fallback_store, directory_micro_cache
from backend.app.calls import cleanup_ties_on_block
from backend.app.security_guard.avatar_security import resolve_default_avatar_color
from backend.app.triage.ai_pipeline import haversine_m
from .runtime import get_router_runtime
from .user_relations_router import broadcast_relation_change

router = APIRouter(tags=["directory"])


def _relative_distance_m(self_presence: dict[str, Any] | None, target_presence: dict[str, Any] | None) -> float | None:
    if not self_presence or not target_presence:
        return None
    lat1, lng1 = self_presence.get("latitude"), self_presence.get("longitude")
    lat2, lng2 = target_presence.get("latitude"), target_presence.get("longitude")
    if lat1 is None or lng1 is None or lat2 is None or lng2 is None:
        return None
    return round(haversine_m(float(lat1), float(lng1), float(lat2), float(lng2)), 1)


@router.get("/api/users/directory")
@router.get("/api/directory/community")
def list_users_directory(
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> list[dict[str, Any]]:
    get_router_runtime().ensure_store()
    actor = security.require_authenticated_actor(authorization)
    actor_id = str(actor["id"])
    is_admin = actor.get("role") == security.ADMIN_ROLE
    presence_map = presence_service.presence_service.snapshot_by_user_id(actor)
    self_presence = presence_map.get(actor_id)
    base_users = directory_micro_cache.get_or_build(auth_service.auth_service.list_public_users)
    entries: list[dict[str, Any]] = []
    for user in base_users:
        uid = str(user["id"])
        p = presence_map.get(uid)
        srv = auth_service.auth_service.get_user_survey(uid)
        is_self = uid == actor_id
        if not is_self and not is_admin and canonical_fallback_store.is_blocked_pair(actor_id, uid):
            continue
        online = bool(p and p.get("is_online"))
        entries.append(
            {
                "id": uid,
                "username": user["username"],
                "display_name": user["display_name"],
                "role": user["role"],
                "bio": user.get("bio") or "",
                "linkedin": user.get("linkedin") or "",
                "instagram": user.get("instagram") or "",
                "facebook": user.get("facebook") or "",
                "profession": srv.get("profession") or "",
                "interest_text": srv.get("interest_text") or "",
                "detected_labels": list((srv.get("survey_profile") or {}).get("detected_labels") or []),
                "survey_completed": bool(srv.get("survey_completed", False)),
                "phone": user.get("phone") if (is_self or is_admin) else None,
                "avatar_data": user.get("avatar_data"),
                "avatar_color": user.get("avatar_color") or resolve_default_avatar_color(user),
                "is_online": online,
                "is_self": is_self,
                "latitude": p.get("latitude") if (p and online) else None,
                "longitude": p.get("longitude") if (p and online) else None,
                "accuracy_m": p.get("accuracy_m") if (p and online) else None,
                "distance_m": None if is_self or not online else _relative_distance_m(self_presence, p),
                "updated_at": p.get("updated_at") if p else None,
            }
        )
    entries.sort(key=lambda item: (not item["is_online"], str(item["display_name"]).lower()))
    return entries


@router.post("/api/users/{target_user_id}/block")
async def block_directory_user(
    target_user_id: str, authorization: str | None = Header(default=None, alias="Authorization")
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _block() -> tuple[str, str, int]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        actor_id = str(actor["id"])
        target_user = auth_service.auth_service.get_user(target_user_id) or auth_service.auth_service.find_user(
            target_user_id
        )
        if target_user is None:
            raise HTTPException(status_code=404, detail="Target user not found.")
        resolved_id = str(target_user["id"])
        if actor_id == resolved_id:
            raise HTTPException(status_code=422, detail="Cannot block your own account.")
        ver = canonical_fallback_store.record_block(actor_id, resolved_id)
        return actor_id, resolved_id, ver

    actor_id, resolved_id, ver = await run_in_threadpool(_block)
    await cleanup_ties_on_block(rt, blocker_id=actor_id, blocked_id=resolved_id)
    await broadcast_relation_change(
        rt, actor_id=actor_id, target_id=resolved_id, relation="block", active=True, version=ver
    )
    return {"status": "blocked", "blocker_id": actor_id, "blocked_id": resolved_id, "blocked": True, "version": ver}


@router.delete("/api/users/{target_user_id}/block")
async def unblock_directory_user(
    target_user_id: str, authorization: str | None = Header(default=None, alias="Authorization")
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _unblock() -> tuple[str, str, int]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        actor_id = str(actor["id"])
        target_user = auth_service.auth_service.get_user(target_user_id) or auth_service.auth_service.find_user(
            target_user_id
        )
        resolved_id = str(target_user["id"]) if target_user is not None else target_user_id
        ver = canonical_fallback_store.unrecord_block(actor_id, resolved_id)
        return actor_id, resolved_id, ver

    actor_id, resolved_id, ver = await run_in_threadpool(_unblock)
    await broadcast_relation_change(
        rt, actor_id=actor_id, target_id=resolved_id, relation="block", active=False, version=ver
    )
    return {"status": "unblocked", "blocker_id": actor_id, "blocked_id": resolved_id, "blocked": False, "version": ver}
