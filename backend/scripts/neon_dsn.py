"""Resolve Neon PostgreSQL migration DSN and non-secret API readiness from Settings."""

from __future__ import annotations

from typing import Any
import urllib.parse

import httpx

from backend.app.config import Settings

_NEON_API_BASE = "https://console.neon.tech/api/v2"


def extract_database_hints(raw_url: str) -> tuple[str | None, str | None]:
    """Return non-secret (endpoint_host_prefix, database_name) hints from a Postgres URL."""
    trimmed = raw_url.strip()
    if not trimmed.lower().startswith(("postgres://", "postgresql://")):
        return None, None
    parsed = urllib.parse.urlsplit(trimmed)
    host = (parsed.hostname or "").strip()
    prefix = host.split(".")[0].removesuffix("-pooler") if host else None
    db_name = parsed.path.lstrip("/").strip() or None
    return (prefix or None), db_name


def _select_project(
    projects: list[dict[str, Any]],
    client: httpx.Client,
    headers: dict[str, str],
    *,
    explicit_id: str,
    host_prefix: str | None,
    db_name: str | None,
) -> tuple[dict[str, Any], str]:
    if explicit_id:
        match = next((p for p in projects if p.get("id") == explicit_id), None)
        if match is None:
            raise RuntimeError(f"Neon project {explicit_id!r} was not found for this NEON_API_KEY.")
        ordered = [match]
    else:
        target_name = (db_name or "commensys").lower()
        ordered = sorted(
            projects,
            key=lambda p: (0 if str(p.get("name", "")).lower() == target_name else 1, str(p.get("id", ""))),
        )

    for proj in ordered:
        pid = str(proj["id"])
        ep_resp = client.get(f"{_NEON_API_BASE}/projects/{pid}/endpoints", headers=headers)
        ep_resp.raise_for_status()
        endpoints = ep_resp.json().get("endpoints", [])
        if host_prefix:
            hit = next(
                (
                    ep
                    for ep in endpoints
                    if str(ep.get("host", "")).split(".")[0].removesuffix("-pooler") == host_prefix
                ),
                None,
            )
            if hit is not None:
                return proj, str(hit["branch_id"])
        elif endpoints:
            return proj, str(endpoints[0]["branch_id"])

    if not explicit_id and ordered:
        pid = str(ordered[0]["id"])
        br_resp = client.get(f"{_NEON_API_BASE}/projects/{pid}/branches", headers=headers)
        br_resp.raise_for_status()
        branches = br_resp.json().get("branches", [])
        primary = next((b for b in branches if b.get("primary") or b.get("default")), branches[0])
        return ordered[0], str(primary["id"])
    raise RuntimeError("No matching Neon project/endpoint found for NEON_API_KEY.")


def resolve_neon_migration_dsn(
    settings: Settings,
    *,
    role_name: str = "commencys_owner",
    project_id: str = "",
    database_name: str = "",
    client: httpx.Client | None = None,
) -> tuple[str, dict[str, str]]:
    """Fetch an ephemeral migration connection URI via NEON_API_KEY without exposing secrets."""
    api_key = settings.neon_api_key.get_secret_value().strip()
    if not api_key:
        raise RuntimeError("NEON_API_KEY is not configured in Settings or .env.")
    host_prefix, url_db = extract_database_hints(settings.database_url.get_secret_value())
    db_name = database_name.strip() or url_db or settings.postgres_db or "commencys"
    headers = {"Authorization": f"Bearer {api_key}", "Accept": "application/json"}

    owned_client = client is None
    http = client or httpx.Client(timeout=15.0)
    try:
        resp = http.get(f"{_NEON_API_BASE}/projects", headers=headers)
        resp.raise_for_status()
        projects = resp.json().get("projects", [])
        if not projects:
            raise RuntimeError("NEON_API_KEY returned zero accessible Neon projects.")
        proj, branch_id = _select_project(
            projects,
            http,
            headers,
            explicit_id=project_id.strip(),
            host_prefix=host_prefix,
            db_name=db_name,
        )
        pid = str(proj["id"])
        for candidate_role in dict.fromkeys((role_name.strip() or "commencys_owner", "commencys_migrator")):
            uri_resp = http.get(
                f"{_NEON_API_BASE}/projects/{pid}/connection_uri",
                params={"branch_id": branch_id, "database_name": db_name, "role_name": candidate_role},
                headers=headers,
            )
            if uri_resp.status_code == 200 and (uri := str(uri_resp.json().get("uri") or "").strip()):
                return uri, {
                    "project_id": pid,
                    "project_name": str(proj.get("name") or ""),
                    "branch_id": branch_id,
                    "database_name": db_name,
                    "role_name": candidate_role,
                }
        raise RuntimeError(f"Unable to resolve Neon migration URI for role {role_name!r} on database {db_name!r}.")
    finally:
        if owned_client:
            http.close()


def collect_api_key_flags(settings: Settings) -> dict[str, bool]:
    """Return boolean readiness flags for external API keys without exposing secret values."""

    def _nonempty(val: Any) -> bool:
        raw = val.get_secret_value() if hasattr(val, "get_secret_value") else str(val or "")
        return bool(raw.strip())

    return {
        "database_url": _nonempty(settings.database_url),
        "neon_api_key": _nonempty(settings.neon_api_key),
        "resend_api_key": _nonempty(settings.resend_api_key),
        "email_auth_enabled": bool(settings.email_auth_enabled),
        "redis_configured": settings.is_redis_configured,
        "redis_api_key": _nonempty(settings.redis_api_key),
        "r2_configured": settings.is_r2_configured,
        "cloudflare_api_token": _nonempty(settings.cloudflare_api_token),
        "laya_api_key": _nonempty(settings.laya_api_key),
        "stt_api_key": _nonempty(settings.stt_api_key),
    }
