from __future__ import annotations

from typing import Any

from ..cache import invalidate_hot_caches, purge_user_redis_footprint
from ..realtime.redis_fanout import publish_state_sync_now
from .accounts import deletion_cooldown as del_cd
from .email_mailer import notify_account_deleted_safe
from dummy.backend.app.auth.accounts.dummy_ops import create_managed_user, delete_managed_user, update_managed_user
from .accounts.hydrate_ops import point_lookup_candidates, point_lookup_user_by_id
from .validators import public_user


class AdminUserServiceMixin:
    """Admin-managed, directory lookup, and dummy user operations mixed into AuthService."""

    _lock: Any
    _users_by_id: dict[str, dict[str, Any]]
    _store_ref: Any

    def _find_by_identifier(self, identifier: str) -> dict[str, Any] | None: ...

    @staticmethod
    def _persist_and_public(store: Any, snapshot: dict[str, Any]) -> dict[str, Any]:
        if store is not None and hasattr(store, "upsert_user"):
            store.upsert_user(snapshot)
        invalidate_hot_caches()
        publish_state_sync_now(kind="auth_user", extra={"user_id": str(snapshot["id"])})
        return public_user(snapshot)

    def sync_user_from_store(self, user_id: str, *, deleted: bool = False) -> None:
        if not user_id:
            return
        if (mc := getattr(self, "_miss_cache", None)) is not None:
            mc.clear()
        with self._lock:
            store = self._store_ref
            surveys = getattr(self, "_surveys_by_user", None)
            if deleted:
                self._users_by_id.pop(user_id, None)
                if isinstance(surveys, dict):
                    surveys.pop(user_id, None)
                purge_user_redis_footprint(user_id, canonical_revoked=getattr(self, "_revoked_jti", None))
                return
        if store is not None:
            point_lookup_user_by_id(
                self._users_by_id, surveys, self._lock, getattr(self, "_hydrate_lock", self._lock), store, user_id
            )

    def list_public_users(self) -> list[dict[str, Any]]:
        with self._lock:
            return [public_user(u) for u in self._users_by_id.values()]

    def _can_rehydrate_missing(self, token: str) -> bool:
        clean = str(token or "").strip()
        return bool(clean and not clean.startswith("system:"))

    def get_user(self, user_id: str, *, rehydrate_if_missing: bool = True) -> dict[str, Any] | None:
        with self._lock:
            user = self._users_by_id.get(user_id)
            store = self._store_ref
        if user is None and rehydrate_if_missing and store is not None and self._can_rehydrate_missing(user_id):
            user = point_lookup_user_by_id(
                self._users_by_id,
                getattr(self, "_surveys_by_user", None),
                self._lock,
                getattr(self, "_hydrate_lock", self._lock),
                store,
                user_id,
                miss_cache=getattr(self, "_miss_cache", None),
            )
        return public_user(user) if user is not None else None

    def find_user(self, identifier: str, *, rehydrate_if_missing: bool = True) -> dict[str, Any] | None:
        with self._lock:
            user, store = self._find_by_identifier(identifier), self._store_ref
        if user is None and rehydrate_if_missing and store is not None and self._can_rehydrate_missing(identifier):
            hits = point_lookup_candidates(
                self._users_by_id,
                getattr(self, "_surveys_by_user", None),
                self._lock,
                getattr(self, "_hydrate_lock", self._lock),
                store,
                identifier,
                miss_cache=getattr(self, "_miss_cache", None),
            )
            user = hits[0] if hits else None
        return public_user(user) if user is not None else None

    @staticmethod
    def _find_by_identifier_in(users_map: dict[str, dict[str, Any]], identifier: str) -> dict[str, Any] | None:
        from .seed_users import find_user_by_identifier

        return find_user_by_identifier(users_map, identifier)

    def list_user_ids(self) -> list[str]:
        with self._lock:
            return list(self._users_by_id.keys())

    def list_users(self, *, dummy_only: bool = False, role: str | None = None) -> list[dict[str, Any]]:
        with self._lock:
            rows = [
                u
                for u in self._users_by_id.values()
                if (not dummy_only or u.get("is_dummy")) and (not role or u.get("role") == role)
            ]
        return [public_user(u) for u in rows]

    def _run_with_user_rollback(self, user_id: str, previous: dict[str, Any] | None, fn: Any) -> Any:
        try:
            return fn()
        except Exception:  # broad-except-boundary: restores in-memory user map on persist failure before re-raising
            with self._lock:
                if previous is None:
                    self._users_by_id.pop(user_id, None)
                else:
                    self._users_by_id[user_id] = previous
            raise

    def create_managed_user(self, **kwargs: Any) -> dict[str, Any]:
        with self._lock:
            snapshot, store = create_managed_user(self._users_by_id, **kwargs), self._store_ref
        return self._run_with_user_rollback(snapshot["id"], None, lambda: self._persist_and_public(store, snapshot))

    def update_managed_user(self, user_id: str, *, dummy_only: bool = False, **kwargs: Any) -> dict[str, Any]:
        with self._lock:
            previous = dict(self._users_by_id[user_id]) if user_id in self._users_by_id else None
            snapshot = update_managed_user(self._users_by_id, user_id, dummy_only=dummy_only, **kwargs)
            store = self._store_ref
        return self._run_with_user_rollback(user_id, previous, lambda: self._persist_and_public(store, snapshot))

    def delete_managed_user(self, user_id: str, *, force: bool = False, dummy_only: bool = False) -> dict[str, str]:
        with self._lock:
            previous = dict(self._users_by_id[user_id]) if user_id in self._users_by_id else None
            removed = delete_managed_user(self._users_by_id, user_id, force=force, dummy_only=dummy_only)
            surveys = getattr(self, "_surveys_by_user", None)
            if isinstance(surveys, dict):
                surveys.pop(user_id, None)
            cooldowns = getattr(self, "_deleted_email_cooldowns", None)
            removed_email = str(removed.get("email") or "")
            removed_username = str(removed.get("username") or "")
            cd_write = (
                del_cd.prepare_deleted_email_cooldown(
                    cooldowns,
                    removed_email,
                    permanent=True,
                )
                if isinstance(cooldowns, dict)
                else None
            )
            store = self._store_ref

        def _persist_delete() -> None:
            if cd_write is not None:
                del_cd.persist_deleted_email_cooldown(*cd_write, store=store)
            if store is not None and hasattr(store, "record_account_tombstone"):
                store.record_account_tombstone(
                    del_cd.build_account_tombstone_record(
                        user_id=user_id, email=removed_email, reason="admin_delete", actor="admin"
                    )
                )
            if store is not None and hasattr(store, "delete_user"):
                store.delete_user(user_id)

        self._run_with_user_rollback(user_id, previous, _persist_delete)
        with self._lock:
            purge_user_redis_footprint(user_id, canonical_revoked=getattr(self, "_revoked_jti", None))
        notify_account_deleted_safe(
            recipient=removed_email,
            username=removed_username,
            deleted_by_admin=True,
        )
        invalidate_hot_caches()
        publish_state_sync_now(kind="auth_user", extra={"user_id": user_id, "deleted": True})
        return {"status": "user_deleted", "user_id": user_id}
