"""Authentication & authorization boundary facade for Commencys actors."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException

REPORTER_ROLE = "reporter"
VOLUNTEER_ROLE = "volunteer"
ADMIN_ROLE = "admin"

ANONYMOUS_ACTOR: Mapping[str, Any] = {
    "id": "anonymous",
    "role": REPORTER_ROLE,
    "verified": False,
}
UNVERIFIED_REPORTER_REF = "reporter:unverified"

_DEV_SCHEME = "dev"
_BEARER_SCHEME = "bearer"


def require_role(actor: Mapping[str, Any], required_role: str) -> None:
    if actor.get("role") != required_role:
        raise HTTPException(status_code=403, detail=f"This operation requires the '{required_role}' role.")


def require_incident_access(actor: Mapping[str, Any], incident: Mapping[str, Any], *, action: str) -> None:
    role = actor.get("role")
    if action in {"correct", "split", "offer", "review"} and role != ADMIN_ROLE:
        raise HTTPException(status_code=403, detail=f"The '{action}' action requires the '{ADMIN_ROLE}' role.")
    if action in {"accept", "reject"}:
        if role == ADMIN_ROLE:
            return
        actor_id = str(actor.get("id") or "")
        offered_to = incident.get("offered_to")
        offered_list = incident.get("offered_to_list") or ()
        all_offered = [str(v) for v in (offered_to, *offered_list) if v]
        is_explicit_offer = (
            bool(actor.get("verified"))
            and actor_id
            and actor_id != str(incident.get("reporter_ref") or "")
            and actor_id in all_offered
        )
        from backend.app.matching.queue_ranker import has_exclusive_manual_offer

        manual_lock = has_exclusive_manual_offer(incident, all_offered)
        is_open_status = str(incident.get("status") or "") in {"broadcast", "accepted"}
        is_verified_community_helper = (
            action == "accept"
            and bool(actor.get("verified"))
            and bool(actor_id)
            and actor_id != str(incident.get("reporter_ref") or "")
            and is_open_status
            and not manual_lock
            and not all_offered
        )
        if role != VOLUNTEER_ROLE and not is_explicit_offer and not is_verified_community_helper:
            raise HTTPException(status_code=403, detail=f"The '{action}' action requires the '{VOLUNTEER_ROLE}' role.")
        if (
            manual_lock or (bool(all_offered) and (not is_open_status or role != VOLUNTEER_ROLE))
        ) and actor_id not in all_offered:
            raise HTTPException(status_code=403, detail="This assignment was offered to a different volunteer.")
    if action in {"resolve", "abandon"}:
        if role == ADMIN_ROLE:
            return
        actor_id = str(actor.get("id") or "")
        accepted_ids = incident.get("accepted_volunteer_ids") or ()
        is_assigned_responder = bool(actor_id) and (incident.get("accepted_by") == actor_id or actor_id in accepted_ids)
        if is_assigned_responder and (role == VOLUNTEER_ROLE or bool(actor.get("verified"))):
            return
        reporter_ref = incident.get("reporter_ref")
        if action == "resolve" and bool(actor.get("verified")) and bool(actor_id) and reporter_ref == actor_id:
            return
        raise HTTPException(
            status_code=403,
            detail="Only an assigned volunteer, owning reporter, or an admin can perform this action."
            if action == "resolve"
            else "Only an assigned volunteer or an admin can abandon this assignment.",
        )
    if action == "cancel":
        if role == ADMIN_ROLE:
            return
        actor_id = str(actor.get("id") or "")
        if actor.get("verified") is True and incident.get("reporter_ref") and incident.get("reporter_ref") == actor_id:
            return
        raise HTTPException(status_code=403, detail="Only the owning reporter or an admin can cancel this incident.")


def actor_audit_ref(actor: Mapping[str, Any], *, fallback_name: str | None = None) -> str:
    if actor.get("verified"):
        return str(actor["id"])
    if actor.get("id") not in {None, ANONYMOUS_ACTOR["id"]}:
        return f"{actor['id']}:unverified"
    if fallback_name:
        return f"{fallback_name}:unverified"
    return UNVERIFIED_REPORTER_REF


def _unauthorized(detail: str) -> HTTPException:
    return HTTPException(status_code=401, detail=detail, headers={"WWW-Authenticate": "Dev"})


def is_strict_auth_active() -> bool:
    """Return True when production or strict admin auth policy forbids unverified Dev headers."""
    from . import admin_control
    from .config import get_settings

    cfg = get_settings()
    if cfg.is_production_env or cfg.strict_admin_auth:
        return True
    return bool(admin_control.admin_control.get_flows().get("policy", {}).get("strict_admin_auth"))


def _parse_dev_actor(authorization: str) -> Mapping[str, Any] | None:
    if is_strict_auth_active():
        return None
    parts = authorization.split(None, 1)
    if len(parts) != 2 or parts[0].lower() != _DEV_SCHEME:
        return None
    role, separator, actor_id = parts[1].strip().partition(":")
    if not separator:
        return None
    role = role.strip().lower()
    actor_id = actor_id.strip()
    if role not in {REPORTER_ROLE, VOLUNTEER_ROLE, ADMIN_ROLE} or not actor_id:
        return None
    return {"id": actor_id, "role": role, "verified": False}


def _parse_bearer_actor(authorization: str) -> Mapping[str, Any] | None:
    parts = authorization.split(None, 1)
    if len(parts) != 2 or parts[0].lower() != _BEARER_SCHEME:
        return None
    token = parts[1].strip()
    if not token:
        return None
    from .auth_service import auth_service

    return auth_service.verify_jwt(token)


def extract_bearer_token(authorization: str | None) -> str | None:
    if not isinstance(authorization, str):
        return None
    parts = authorization.split(None, 1)
    if len(parts) != 2 or parts[0].lower() != _BEARER_SCHEME:
        return None
    return parts[1].strip() or None


def resolve_actor(authorization: str | None) -> Mapping[str, Any] | None:
    if not isinstance(authorization, str) or not authorization.strip():
        return None
    actor = _parse_bearer_actor(authorization) or _parse_dev_actor(authorization)
    if actor is None:
        raise _unauthorized(
            "Unrecognized or expired Authorization header. Accepts 'Bearer <jwt>' or 'Dev <role>:<actor-id>'."
        )
    return actor


def require_authenticated_actor(authorization: str | None) -> Mapping[str, Any]:
    actor = resolve_actor(authorization)
    if actor is None:
        raise _unauthorized("Authentication is required for this operation.")
    return actor


def optional_actor(authorization: str | None) -> Mapping[str, Any]:
    return resolve_actor(authorization) or ANONYMOUS_ACTOR


def resolve_scoped_actor(token: str | None, *, expected_scopes: tuple[str, ...] | set[str]) -> Mapping[str, Any] | None:
    """Resolve an ephemeral scoped URL ticket cleanly without accepting long-lived secrets."""
    from .security_guard.ephemeral_tokens import verify_scoped_url_token

    return verify_scoped_url_token(token, expected_scopes=expected_scopes)


__all__ = [
    "ADMIN_ROLE",
    "ANONYMOUS_ACTOR",
    "REPORTER_ROLE",
    "UNVERIFIED_REPORTER_REF",
    "VOLUNTEER_ROLE",
    "_parse_bearer_actor",
    "_parse_dev_actor",
    "_unauthorized",
    "actor_audit_ref",
    "extract_bearer_token",
    "is_strict_auth_active",
    "optional_actor",
    "require_authenticated_actor",
    "require_incident_access",
    "require_role",
    "resolve_actor",
    "resolve_scoped_actor",
]
