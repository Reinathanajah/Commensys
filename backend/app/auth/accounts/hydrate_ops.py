"""Double-checked auth user hydration preventing lock starvation and thundering herds."""

from __future__ import annotations

import threading
import time
from typing import Any
from collections.abc import Callable

from ...config import get_settings
from ..seed_users import _seed_aliases, find_user_candidates, hydrate_users_from_store
from ..validators import normalize_phone_key

_NEG_MISS_TTL_S = 0.4


def empty_survey_record(user_id: Any) -> dict[str, Any]:
    """Return canonical blank survey record for newly logged-in or unsurveyed accounts."""
    return {
        "user_id": user_id,
        "profession": "",
        "interest_text": "",
        "survey_completed": False,
        "survey_completed_at": None,
        "survey_profile": {},
        "offer_opt_in": True,
    }


def hydrate_missing_snapshot(
    users_by_id: dict[str, dict[str, Any]],
    users_lock: threading.Lock,
    hydrate_lock: threading.Lock,
    store: Any | None,
    finder: Callable[[dict[str, dict[str, Any]]], list[dict[str, Any]]],
) -> list[dict[str, Any]]:
    """Hydrate missing users from backing store outside users_lock under a dedicated hydrate lock."""
    with hydrate_lock:
        with users_lock:
            existing = finder(users_by_id)
            if existing:
                return [dict(item) for item in existing]
        if store is None:
            return []
        staged: dict[str, dict[str, Any]] = {}
        hydrate_users_from_store(staged, store)
        with users_lock:
            for uid, record in staged.items():
                users_by_id.setdefault(uid, record)
            return [dict(item) for item in finder(users_by_id)]


def _phone_variants(raw: str) -> tuple[str, ...]:
    p_key = normalize_phone_key(raw)
    if p_key and p_key.startswith("+62") and len(p_key) >= 8:
        return (p_key, f"0{p_key[3:]}", p_key[1:])
    return (p_key,) if p_key else ()


def point_lookup_user_by_id(
    users_by_id: dict[str, dict[str, Any]],
    surveys_by_user: dict[str, dict[str, Any]] | None,
    users_lock: threading.Lock,
    hydrate_lock: threading.Lock,
    store: Any | None,
    user_id: str,
    *,
    miss_cache: dict[str, float] | None = None,
) -> dict[str, Any] | None:
    """Load one missing user cleanly by ID via point SQL query before full-table fallback."""
    if not user_id or store is None:
        return None
    if miss_cache is not None and (time.monotonic() - miss_cache.get(f"id:{user_id}", 0.0)) < _NEG_MISS_TTL_S:
        return None
    if hasattr(store, "load_user_by_id"):
        row = store.load_user_by_id(user_id)
        if row is None:
            if miss_cache is not None:
                miss_cache[f"id:{user_id}"] = time.monotonic()
            return None
        survey = store.load_user_survey(user_id) if hasattr(store, "load_user_survey") else None
        with users_lock:
            users_by_id[user_id] = row
            if surveys_by_user is not None and survey is not None:
                surveys_by_user[user_id] = survey
        if miss_cache is not None:
            miss_cache.pop(f"id:{user_id}", None)
        return dict(row)
    hits = hydrate_missing_snapshot(
        users_by_id, users_lock, hydrate_lock, store, lambda m: [m[user_id]] if user_id in m else []
    )
    return hits[0] if hits else None


def point_lookup_candidates(
    users_by_id: dict[str, dict[str, Any]],
    surveys_by_user: dict[str, dict[str, Any]] | None,
    users_lock: threading.Lock,
    hydrate_lock: threading.Lock,
    store: Any | None,
    identifier: str,
    *,
    miss_cache: dict[str, float] | None = None,
) -> list[dict[str, Any]]:
    """Resolve user candidates across workers via single indexed SQL query."""
    clean = identifier.strip()
    if not clean or store is None:
        return []
    miss_key = f"ident:{clean.lower()}"
    if miss_cache is not None and (time.monotonic() - miss_cache.get(miss_key, 0.0)) < _NEG_MISS_TTL_S:
        return []
    if hasattr(store, "load_user_candidates"):
        aliased = _seed_aliases(get_settings()).get(clean.lower(), clean)
        rows = store.load_user_candidates(aliased, phone_variants=_phone_variants(clean))
        if not rows:
            if miss_cache is not None:
                miss_cache[miss_key] = time.monotonic()
            return []
        with users_lock:
            for row in rows:
                users_by_id[str(row["id"])] = row
        if surveys_by_user is not None and hasattr(store, "load_user_survey"):
            for row in rows:
                if (sv := store.load_user_survey(str(row["id"]))) is not None:
                    with users_lock:
                        surveys_by_user[str(row["id"])] = sv
        if miss_cache is not None:
            miss_cache.pop(miss_key, None)
        return [dict(r) for r in rows]
    return hydrate_missing_snapshot(
        users_by_id, users_lock, hydrate_lock, store, lambda m: find_user_candidates(m, identifier)
    )
