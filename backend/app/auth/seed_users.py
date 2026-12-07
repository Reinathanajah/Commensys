"""Pembangun akun awal (.env) & resolusi identitas multi-admin dinamis."""

from __future__ import annotations

import logging
import os
from typing import Any
from collections.abc import Mapping
import uuid

from ..config import Settings, get_settings
from ..incident_workflow import now_iso
from .crypto import _scrypt_cost_n, hash_password

_LOGGER = logging.getLogger("commencys.seed_users")
_DEFAULT_SEED_USERS_CACHE: dict[tuple[Any, ...], list[dict[str, Any]]] = {}

_SEED_ROLE_SPECS: tuple[tuple[str, str, str], ...] = (
    ("reporter", "seed_reporter", "11" * 16),
    ("volunteer", "seed_volunteer", "22" * 16),
)


def _deterministic_seed_id(fallback_hex: str, username: str) -> str:
    try:
        return f"usr_{username.split('-', 1)[0]}_{uuid.uuid5(uuid.NAMESPACE_DNS, username).hex[:10]}"
    except (ValueError, TypeError, AttributeError) as exc:
        _LOGGER.debug("Fallback deterministic seed user ID used: %s", type(exc).__name__)
        return f"usr_{fallback_hex[:10]}"


def _bootstrap_admin_id(display_name: str) -> str:
    return f"usr_adm_{uuid.uuid5(uuid.NAMESPACE_DNS, f'commensys:bootstrap-admin:{display_name.strip().lower()}').hex[:12]}"


def _build_user_record(
    *,
    user_id: str,
    username: str,
    display_name: str,
    password: str,
    role: str,
    phone: str | None,
    email: str | None,
    created_at: str,
) -> dict[str, Any]:
    return {
        "id": user_id,
        "username": username,
        "display_name": display_name,
        "password_hash": hash_password(password),
        "phone": phone,
        "email": email,
        "role": role,
        "verified": True,
        "bio": "",
        "linkedin": "",
        "instagram": "",
        "facebook": "",
        "avatar_data": None,
        "is_dummy": False,
        "protected": True,
        "initial_lat": None,
        "initial_lng": None,
        "created_at": created_at,
        "updated_at": created_at,
    }


def _bootstrap_admin_user(cfg: Settings, created_at: str) -> dict[str, Any] | None:
    display_name, password = cfg.seed_admin_display_name.strip(), cfg.seed_admin_password.get_secret_value().strip()
    if not display_name or not password:
        return None
    admin_id = _bootstrap_admin_id(display_name)
    return _build_user_record(
        user_id=admin_id,
        username=admin_id,
        display_name=display_name,
        password=password,
        role="admin",
        phone=None,
        email=None,
        created_at=created_at,
    )


def _seed_aliases(cfg: Settings) -> dict[str, str]:
    aliases: dict[str, str] = {}
    for _, prefix, _ in _SEED_ROLE_SPECS:
        username = str(getattr(cfg, f"{prefix}_username", "") or "").strip()
        raw_aliases = str(getattr(cfg, f"{prefix}_aliases", "") or "").strip()
        if not username or not raw_aliases:
            continue
        for token in raw_aliases.split(","):
            if norm := token.strip().lower():
                aliases[norm] = username.lower()
    return aliases


def canonical_protected_ids(settings: Settings | None = None) -> frozenset[str]:
    cfg = settings or get_settings()
    ids: list[str] = []
    if not cfg.is_production_env:
        for _, prefix, fallback_hex in _SEED_ROLE_SPECS:
            username = str(getattr(cfg, f"{prefix}_username", "") or "").strip()
            password = getattr(cfg, f"{prefix}_password").get_secret_value().strip()
            if username and password:
                explicit_id = str(getattr(cfg, f"{prefix}_id", "") or "").strip()
                ids.append(explicit_id or _deterministic_seed_id(fallback_hex, username))
    if cfg.seed_admin_display_name.strip() and cfg.seed_admin_password.get_secret_value().strip():
        ids.append(_bootstrap_admin_id(cfg.seed_admin_display_name))
    return frozenset(ids)


def _seed_cache_key(cfg: Settings, cost_n: int) -> tuple[Any, ...]:
    vals: list[Any] = [
        cfg.is_production_env,
        cost_n,
        cfg.seed_admin_display_name.strip(),
        cfg.seed_admin_password.get_secret_value().strip(),
    ]
    if not cfg.is_production_env:
        for _, pfx, _ in _SEED_ROLE_SPECS:
            vals.extend(
                [
                    *(
                        str(getattr(cfg, f"{pfx}_{f}", "") or "").strip()
                        for f in ("id", "username", "display_name", "phone", "email")
                    ),
                    getattr(cfg, f"{pfx}_password").get_secret_value().strip(),
                ]
            )
    return tuple(vals)


def default_seed_users(settings: Settings | None = None) -> list[dict[str, Any]]:
    """Build bootstrap users from `.env`; production permits bootstrap admin only."""
    cfg = settings or get_settings()
    key = _seed_cache_key(cfg, _scrypt_cost_n())
    if (cached := _DEFAULT_SEED_USERS_CACHE.get(key)) is not None:
        return [dict(item) for item in cached]
    ts, rows = now_iso(), []
    if not cfg.is_production_env:
        for role, prefix, fallback_hex in _SEED_ROLE_SPECS:
            username, password = (
                str(getattr(cfg, f"{prefix}_username", "") or "").strip(),
                getattr(cfg, f"{prefix}_password").get_secret_value().strip(),
            )
            if not username or not password:
                continue
            explicit_id = str(getattr(cfg, f"{prefix}_id", "") or "").strip()
            rows.append(
                _build_user_record(
                    user_id=explicit_id or _deterministic_seed_id(fallback_hex, username),
                    username=username,
                    display_name=str(getattr(cfg, f"{prefix}_display_name", "") or "").strip() or username,
                    password=password,
                    role=role,
                    phone=str(getattr(cfg, f"{prefix}_phone", "") or "").strip() or None,
                    email=(str(getattr(cfg, f"{prefix}_email", "") or "").strip().lower() or None),
                    created_at=ts,
                )
            )
    if (admin_row := _bootstrap_admin_user(cfg, ts)) is not None:
        rows.append(admin_row)
    _DEFAULT_SEED_USERS_CACHE[key] = [dict(item) for item in rows]
    return [dict(item) for item in rows]


def find_user_candidates(
    users: Mapping[str, dict[str, Any]], identifier: str, settings: Settings | None = None
) -> list[dict[str, Any]]:
    """Temukan kandidat akun berdasarkan ID unik, username/email/phone/alias, atau display_name bersama."""
    from .validators import normalize_phone_key

    needle = identifier.strip()
    if not needle:
        return []
    seen_ids: set[str] = set()
    matches: list[dict[str, Any]] = []

    def _add(u: dict[str, Any] | None) -> None:
        if u is not None and u["id"] not in seen_ids:
            seen_ids.add(u["id"])
            matches.append(u)

    _add(users.get(needle))
    lowered, p_key = (
        _seed_aliases(settings or get_settings()).get(needle.lower(), needle.lower()),
        normalize_phone_key(needle),
    )
    for user in users.values():
        if (
            user["username"].lower() == lowered
            or (user.get("email") or "").lower() == lowered
            or user.get("phone") == needle
            or (p_key and normalize_phone_key(str(user.get("phone") or "")) == p_key)
        ):
            _add(user)
    for user in users.values():
        if (user.get("display_name") or "").strip().lower() == needle.lower():
            _add(user)
    return matches


def find_user_by_identifier(
    users: Mapping[str, dict[str, Any]], identifier: str, settings: Settings | None = None
) -> dict[str, Any] | None:
    candidates = find_user_candidates(users, identifier, settings=settings)
    return candidates[0] if candidates else None


def hydrate_users_from_store(users: dict[str, dict[str, Any]], store: Any | None) -> None:
    if store is None or not hasattr(store, "load_users"):
        return
    loaded_rows = store.load_users()
    db_ids = {str(row["id"]) for row in loaded_rows if row.get("id")}
    for row in loaded_rows:
        if row.get("id"):
            users[row["id"]] = row
    cfg, in_pytest = get_settings(), "PYTEST_CURRENT_TEST" in os.environ
    has_active_admin = any(str(r.get("role") or "") == "admin" for r in loaded_rows)
    for seed in default_seed_users(cfg):
        if cfg.is_production_env and (seed.get("role") != "admin" or has_active_admin):
            continue
        if not in_pytest and loaded_rows and seed.get("role") != "admin":
            continue
        if seed["id"] not in users:
            users[seed["id"]] = seed
        if seed["id"] not in db_ids and hasattr(store, "upsert_user"):
            store.upsert_user(seed)
