"""Router profil pengguna mandiri, ganti password, & danger zone delete (Bagian 9)."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping

from fastapi import APIRouter, Body, Header, HTTPException
from fastapi.concurrency import run_in_threadpool

from .. import auth_service, presence_service, security
from ..auth.accounts.account_cleanup import finalize_deleted_user_runtime
from ..schemas import ChangePasswordRequest, DeleteAccountRequest, ProfileUpdateRequest
from ..security_guard.avatar_security import resolve_default_avatar_color, resolve_home_epithet
from .accounts.admin_accounts_router import broadcast_users_updated
from .runtime import get_router_runtime
from .user_relations_router import resolve_and_sync_request_tz

router = APIRouter(tags=["auth-profile"])


def merge_profile_survey(user: dict[str, Any], survey: dict[str, Any]) -> dict[str, Any]:
    return {
        **user,
        "avatar_color": resolve_default_avatar_color(user),
        "home_epithet": resolve_home_epithet(user),
        "profession": str(survey.get("profession") or ""),
        "interest_text": str(survey.get("interest_text") or ""),
        "survey_completed": bool(survey.get("survey_completed", False)),
        "survey_completed_at": survey.get("survey_completed_at"),
        "survey_profile": dict(survey.get("survey_profile") or {}),
        "survey_offer_opt_in": bool(survey.get("offer_opt_in", True)),
    }


def apply_survey_profile_patch(
    auth_svc: Any,
    uid: str,
    *,
    profession: str | None,
    interest_text: str | None,
    offer_opt_in: bool | None,
) -> dict[str, Any] | None:
    if profession is None and interest_text is None and offer_opt_in is None:
        return None
    curr = auth_svc.get_user_survey(uid)
    _, survey_out = auth_svc.submit_user_survey(
        uid,
        profession=profession if profession is not None else str(curr.get("profession") or ""),
        interest_text=interest_text if interest_text is not None else str(curr.get("interest_text") or ""),
        offer_opt_in=offer_opt_in if offer_opt_in is not None else bool(curr.get("offer_opt_in", True)),
    )
    return survey_out


@router.get("/api/auth/me")
@router.get("/api/users/me")
def auth_me(
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    get_router_runtime().ensure_store()
    actor = security.require_authenticated_actor(authorization)
    uid = str(actor["id"])
    tz_off, tz_name = resolve_and_sync_request_tz(actor, header_tz=x_device_tz_offset, persist=False)
    stored = auth_service.auth_service.get_user(uid)
    if stored is not None:
        return {
            **merge_profile_survey(stored, auth_service.auth_service.get_user_survey(uid)),
            "tz_offset_minutes": tz_off,
            "tz_name": tz_name,
        }
    return {
        "id": uid,
        "username": actor.get("username") or uid,
        "display_name": actor.get("display_name") or uid,
        "role": actor["role"],
        "verified": bool(actor.get("verified", False)),
        "avatar_color": resolve_default_avatar_color(actor),
        "home_epithet": resolve_home_epithet(actor),
        "tz_offset_minutes": tz_off,
        "tz_name": tz_name,
    }


@router.post("/api/auth/logout")
async def auth_logout(authorization: str | None = Header(default=None, alias="Authorization")) -> dict[str, Any]:
    rt = get_router_runtime()

    def _logout() -> tuple[str | None, dict[str, Any] | None]:
        rt.ensure_store()
        actor = security.resolve_actor(authorization)
        token = security.extract_bearer_token(authorization)
        if token:
            auth_service.auth_service.revoke_jwt(token)
        if actor is None:
            return None, None
        uid = str(actor["id"])
        presence_service.presence_service.mark_offline(uid)
        return uid, presence_service.presence_service.telemetry_snapshot(auth_service.auth_service.list_user_ids())

    uid, telemetry = await run_in_threadpool(_logout)
    if uid is not None and telemetry is not None:
        await rt.broadcaster.send({"type": "presence.offline", "user_id": uid})
        await rt.broadcaster.send({"type": "telemetry.presence_updated", **telemetry})
    return {"status": "logged_out"}


@router.patch("/api/auth/me")
@router.put("/api/users/me")
@router.patch("/api/users/me")
async def update_auth_me(
    body: dict[str, Any] | None = Body(default=None),
    x_device_tz_offset: str | None = Header(default=None, alias="X-Device-Tz-Offset"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _update() -> tuple[str, dict[str, Any], dict[str, Any], int, str, dict[str, Any]]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        payload = rt.validate(ProfileUpdateRequest, body)
        uid = str(actor["id"])
        tz_off, tz_name = resolve_and_sync_request_tz(
            actor, explicit_tz=payload.tz_offset_minutes, header_tz=x_device_tz_offset, tz_name=payload.tz_name or ""
        )
        try:
            updated = auth_service.auth_service.update_profile(
                uid,
                display_name=payload.display_name,
                bio=payload.bio,
                phone=payload.phone,
                linkedin=payload.linkedin,
                instagram=payload.instagram,
                facebook=payload.facebook,
                avatar_data=payload.avatar_data,
            )
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc
        if payload.profession is not None and 0 < len(payload.profession.strip()) < 2:
            raise HTTPException(status_code=422, detail="Profesi minimal 2 karakter.")
        survey_out = apply_survey_profile_patch(
            auth_service.auth_service,
            uid,
            profession=payload.profession,
            interest_text=payload.interest_text,
            offer_opt_in=payload.survey_offer_opt_in,
        )
        merged_survey = survey_out if survey_out is not None else auth_service.auth_service.get_user_survey(uid)
        user_view = merge_profile_survey(updated, merged_survey)
        presence_service.presence_service.update_user_metadata(
            uid,
            display_name=user_view["display_name"],
            phone=user_view.get("phone"),
            bio=user_view.get("bio"),
            linkedin=user_view.get("linkedin"),
            instagram=user_view.get("instagram"),
            facebook=user_view.get("facebook"),
            avatar_data=user_view.get("avatar_data"),
            avatar_color=user_view.get("avatar_color"),
            profession=user_view.get("profession"),
            interest_text=user_view.get("interest_text"),
        )
        return uid, updated, merged_survey, tz_off, tz_name, user_view

    uid, updated, merged_survey, tz_off, tz_name, user_view = await run_in_threadpool(_update)
    await rt.broadcaster.send({"type": "presence.updated", "user_id": uid, "user": user_view})
    await broadcast_users_updated("user_updated", uid)
    return {
        "user": updated,
        "avatar_color": user_view["avatar_color"],
        "home_epithet": user_view["home_epithet"],
        "tz_offset_minutes": tz_off,
        "tz_name": tz_name,
        **({"survey": merged_survey} if merged_survey else {}),
    }


@router.post("/api/auth/change-password")
@router.post("/api/users/me/password")
def auth_change_password(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()
    rt.ensure_store()
    actor = security.require_authenticated_actor(authorization)
    payload = rt.validate(ChangePasswordRequest, body)
    token = security.extract_bearer_token(authorization)
    return auth_service.auth_service.change_password(
        str(actor["id"]),
        current_password=payload.current_password,
        new_password=payload.new_password,
        token=token,
    )


@router.delete("/api/auth/me")
@router.delete("/api/users/me")
async def delete_auth_me(
    body: dict[str, Any] | None = Body(default=None),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict[str, Any]:
    rt = get_router_runtime()

    def _delete() -> tuple[Mapping[str, Any], str, dict[str, Any]]:
        rt.ensure_store()
        actor = security.require_authenticated_actor(authorization)
        payload = rt.validate(DeleteAccountRequest, body)
        token = security.extract_bearer_token(authorization)
        uid = str(actor["id"])
        result = auth_service.auth_service.delete_account(
            uid, password=payload.password, confirmed=payload.confirmed, token=token
        )
        return actor, uid, result

    actor, uid, result = await run_in_threadpool(_delete)
    await finalize_deleted_user_runtime(
        rt,
        uid,
        dict(actor),
        reason="account_deleted",
        presence_svc=presence_service.presence_service,
        auth_svc=auth_service.auth_service,
        broadcast_users_fn=broadcast_users_updated,
    )
    return result
