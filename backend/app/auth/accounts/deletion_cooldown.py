"""7-day self-delete cooldown & permanent admin-delete email registration ban tracking."""

from __future__ import annotations

from datetime import UTC, datetime
import hashlib
import time
from typing import Any

from fastapi import HTTPException

from ...cache import redis_client, safe_redis_call
from ...config import Settings, get_settings

SELF_DELETE_COOLDOWN_SECONDS = 7 * 86400
DELETED_EMAIL_COOLDOWN_SECONDS = SELF_DELETE_COOLDOWN_SECONDS
PERMANENT_BAN_SENTINEL = -1.0
_REDIS_PREFIX = "auth:delcooldown:"
_REDIS_PERMANENT_VALUE = "permanent"
_GENERIC_COOLDOWN_DETAIL = "Pendaftaran tidak dapat diproses saat ini. Silakan coba lagi nanti."


def resolve_self_delete_cooldown_seconds(settings: Settings | None = None) -> int:
    """Resolve configurable self-delete cooldown duration in seconds (default 7 days)."""
    cfg = settings or get_settings()
    days = max(1, int(getattr(cfg, "account_deletion_cooldown_days", 7) or 7))
    return days * 86400


def build_account_tombstone_record(
    *,
    user_id: str,
    email: str,
    reason: str = "self_delete",
    actor: str = "self",
) -> dict[str, Any]:
    """Build a PII-free tombstone record for post-restore deletion replay."""
    return {
        "user_id": str(user_id),
        "email_sha256": email_cooldown_digest(email) if str(email or "").strip() else "",
        "deleted_at": datetime.now(UTC).isoformat(),
        "reason": str(reason or "self_delete"),
        "actor": str(actor or "self"),
        "replayed_at": None,
    }


def email_cooldown_digest(email: str) -> str:
    clean = str(email or "").strip().lower()
    return hashlib.sha256(clean.encode("utf-8")).hexdigest()


def is_permanent_ban_value(exp: float | None) -> bool:
    return exp is not None and float(exp) < 0.0


def prune_expired_cooldowns(
    cooldowns: dict[str, float],
    *,
    now: float | None = None,
) -> dict[str, float]:
    now_ts = time.time() if now is None else float(now)
    for key in [k for k, exp in cooldowns.items() if not is_permanent_ban_value(exp) and float(exp) <= now_ts]:
        cooldowns.pop(key, None)
    return cooldowns


def hydrate_deleted_cooldowns(
    cooldowns: dict[str, float],
    store: Any | None,
    *,
    now: float | None = None,
) -> None:
    cooldowns.clear()
    if store is None or not hasattr(store, "load_deleted_email_cooldowns"):
        return
    loaded = store.load_deleted_email_cooldowns() or {}
    for key, exp in loaded.items():
        try:
            cooldowns[str(key)] = float(exp)
        except (TypeError, ValueError):
            continue
    prune_expired_cooldowns(cooldowns, now=now)


def is_email_in_deletion_cooldown(
    cooldowns: dict[str, float],
    email: str,
    *,
    now: float | None = None,
) -> bool:
    clean = str(email or "").strip().lower()
    if not clean:
        return False
    now_ts = time.time() if now is None else float(now)
    prune_expired_cooldowns(cooldowns, now=now_ts)
    digest = email_cooldown_digest(clean)
    local_exp = cooldowns.get(digest)
    if local_exp is not None and (is_permanent_ban_value(local_exp) or float(local_exp) > now_ts):
        return True
    raw = safe_redis_call(lambda: redis_client.get(f"{_REDIS_PREFIX}{digest}"), lambda: None)
    if raw is None:
        return False
    if str(raw).strip().lower() == _REDIS_PERMANENT_VALUE:
        return True
    try:
        val = float(raw)
        return is_permanent_ban_value(val) or val > now_ts
    except (TypeError, ValueError):
        return True


def assert_email_not_in_deletion_cooldown(
    cooldowns: dict[str, float],
    email: str,
    *,
    now: float | None = None,
) -> None:
    if is_email_in_deletion_cooldown(cooldowns, email, now=now):
        raise HTTPException(status_code=400, detail=_GENERIC_COOLDOWN_DETAIL)


def prepare_deleted_email_cooldown(
    cooldowns: dict[str, float],
    email: str,
    *,
    ttl_seconds: int = DELETED_EMAIL_COOLDOWN_SECONDS,
    permanent: bool = False,
    now: float | None = None,
) -> tuple[str, float, dict[str, float], int] | None:
    clean = str(email or "").strip().lower()
    if not clean:
        return None
    now_ts = time.time() if now is None else float(now)
    digest = email_cooldown_digest(clean)
    prev_exp = cooldowns.get(digest)
    if permanent or is_permanent_ban_value(prev_exp):
        cooldowns[digest] = PERMANENT_BAN_SENTINEL
        prune_expired_cooldowns(cooldowns, now=now_ts)
        return digest, PERMANENT_BAN_SENTINEL, dict(cooldowns), 0
    ttl = max(1, int(ttl_seconds))
    expires_at = max(float(prev_exp or 0.0), now_ts + ttl)
    effective_ttl = max(ttl, int(expires_at - now_ts))
    cooldowns[digest] = expires_at
    prune_expired_cooldowns(cooldowns, now=now_ts)
    return digest, expires_at, dict(cooldowns), effective_ttl


def persist_deleted_email_cooldown(
    digest: str,
    expires_at: float,
    snapshot: dict[str, float],
    ttl: int,
    *,
    store: Any | None = None,
) -> None:
    if is_permanent_ban_value(expires_at):
        safe_redis_call(
            lambda: redis_client.set(f"{_REDIS_PREFIX}{digest}", _REDIS_PERMANENT_VALUE),
            lambda: None,
        )
    else:
        safe_redis_call(
            lambda: redis_client.set(f"{_REDIS_PREFIX}{digest}", f"{expires_at:.3f}", ex=max(1, int(ttl))),
            lambda: None,
        )
    if store is not None and hasattr(store, "save_deleted_email_cooldowns"):
        store.save_deleted_email_cooldowns(snapshot)
