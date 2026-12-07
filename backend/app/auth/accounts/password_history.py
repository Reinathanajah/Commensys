"""Persistent password-history retention and strong-password recommendation helpers."""

from __future__ import annotations

import json
import re
import secrets
from typing import Any

from ...cache import redis_client, safe_redis_call
from ..crypto import verify_password

PASSWORD_CHECK_REGEX = re.compile(r"^(?=.*[A-Z])(?=.*\d)(?=.*[!@#$%^&*(),.?\":{}|<>_\-\[\]\\/+=~`;']).{8,128}$")
_HISTORY_PREFIX = "auth:pwdhist:"
_HISTORY_MAX = 500
_HISTORY_REDIS_TTL_S = 10 * 365 * 86400
_PRIMARY_WORDS = ("Warga", "Siaga", "Cepat", "Bantu", "Peta", "Aman", "Kawal", "Posko", "Tanggap", "Lapor")
_CORE_WORDS = ("Prima", "Solid", "Aktif", "Kuat", "Sigap", "Sedia", "Maju", "Jelas", "Dekat", "Terang")
_SYMBOLS = ("!", "@", "#", "$", "%", "&", "*", "?")


def generate_commensys_strong_password() -> str:
    """Generate a memorable strong password matching 4 complexity checks via CSPRNG."""
    for _ in range(8):
        w1, w2, sym = secrets.choice(_PRIMARY_WORDS), secrets.choice(_CORE_WORDS), secrets.choice(_SYMBOLS)
        candidate = f"{w1}{w2}{sym}{secrets.randbelow(900) + 100}"
        if PASSWORD_CHECK_REGEX.match(candidate):
            return candidate
    return "WargaSiaga#842"


def hydrate_password_histories(history_store: dict[str, list[str]], store: Any | None) -> None:
    history_store.clear()
    if store is None or not hasattr(store, "load_password_history"):
        return
    loaded = store.load_password_history() or {}
    if isinstance(loaded, dict):
        for uid, items in loaded.items():
            if isinstance(items, list):
                history_store[str(uid)] = [str(h) for h in items if isinstance(h, str) and h][:_HISTORY_MAX]


def load_password_history(history_store: dict[str, list[str]], user_id: str) -> list[str]:
    cached = list(history_store.get(user_id) or [])
    raw = safe_redis_call(lambda: redis_client.get(f"{_HISTORY_PREFIX}{user_id}"), lambda: None)
    if isinstance(raw, str) and raw:
        try:
            parsed = [h for h in json.loads(raw) if isinstance(h, str) and h]
            merged = list(dict.fromkeys([*cached, *parsed]))[:_HISTORY_MAX]
            history_store[user_id] = merged
            return list(merged)
        except (json.JSONDecodeError, TypeError):
            pass
    return cached


def push_password_history(
    history_store: dict[str, list[str]], user_id: str, old_hash: str, *, store: Any | None = None
) -> list[str]:
    items = [h for h in load_password_history(history_store, user_id) if h != old_hash]
    if old_hash:
        items.insert(0, old_hash)
    updated = items[:_HISTORY_MAX]
    history_store[user_id] = updated
    safe_redis_call(
        lambda: redis_client.set(f"{_HISTORY_PREFIX}{user_id}", json.dumps(updated), ex=_HISTORY_REDIS_TTL_S),
        lambda: False,
    )
    if store is not None and hasattr(store, "save_password_history"):
        store.save_password_history({k: list(v) for k, v in history_store.items()})
    return updated


def is_password_in_history(history_store: dict[str, list[str]], user: dict[str, Any], candidate: str) -> bool:
    current_hash = str(user.get("password_hash") or "")
    if current_hash and verify_password(candidate, current_hash):
        return True
    return any(verify_password(candidate, h) for h in load_password_history(history_store, str(user.get("id") or "")))


def recommend_password_for_user(history_store: dict[str, list[str]], user: dict[str, Any] | None) -> str:
    candidate = generate_commensys_strong_password()
    if user is None:
        return candidate
    for _ in range(4):
        if not is_password_in_history(history_store, user, candidate):
            return candidate
        candidate = generate_commensys_strong_password()
    return candidate
