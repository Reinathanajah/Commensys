from __future__ import annotations

import threading
from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException

from ..cache import invalidate_hot_caches, purge_user_redis_footprint, session_micro_cache
from ..config import get_settings
from ..realtime.redis_fanout import publish_state_sync_now
from .accounts import deletion_cooldown as del_cd
from .accounts.hydrate_ops import empty_survey_record, point_lookup_candidates, point_lookup_user_by_id
from .accounts.password_reset import (
    PasswordResetServiceMixin,
    PasswordResetState,
    hydrate_password_histories,
    is_password_in_history,
    push_password_history,
)
from .accounts.registration import (
    PendingRegistration,
    complete_pending_otp,
    enqueue_registration,
    persist_registration_consents,
    resend_pending_otp,
)
from .accounts.survey_ops import SurveyServiceMixin
from .crypto import verify_password
from .email_mailer import notify_account_deleted_safe
from .otp_service import OtpChallenge, dispatch_login_otp, lookup_challenge, resolve_otp_request, verify_login_challenge
from .profile_ops import (
    apply_password_change,
    apply_profile_update,
    remove_user_account,
    suspend_user_account,
    validate_profile_update_fields,
)
from .seed_users import default_seed_users, find_user_by_identifier, find_user_candidates, hydrate_users_from_store
from .service_admin_mixin import AdminUserServiceMixin
from .tokens import build_auth_payload, consume_admin_jit_token, decode_access_claims, issue_admin_jit_token
from .validators import phones_match, public_user


class AuthService(AdminUserServiceMixin, PasswordResetServiceMixin, SurveyServiceMixin):
    def __init__(self) -> None:
        self._lock, self._hydrate_lock = threading.Lock(), threading.Lock()
        self._users_by_id: dict[str, dict[str, Any]] = {}
        self._surveys_by_user: dict[str, dict[str, Any]] = {}
        self._pending: dict[str, PendingRegistration] = {}
        self._login_challenges: dict[str, OtpChallenge] = {}
        self._deleted_email_cooldowns: dict[str, float] = {}
        self._reset_state = PasswordResetState()
        self._revoked_jti: set[str] = set()
        self._active_jit_jti: dict[str, str] = {}
        self._miss_cache: dict[str, float] = {}
        self._store_ref: Any = None
        self._seed_defaults()

    def _seed_defaults(self) -> None:
        for user in default_seed_users():
            self._users_by_id.setdefault(user["id"], dict(user))

    def _auth_response(self, user: Mapping[str, Any]) -> dict[str, Any]:
        return build_auth_payload(
            user, survey=self._surveys_by_user.get(str(user["id"])) or empty_survey_record(user["id"])
        )

    def bind_store(self, store: Any | None) -> None:
        with self._lock:
            self._store_ref = store
            self._users_by_id.clear()
            self._pending.clear()
            self._login_challenges.clear()
            self._reset_state.clear()
            self._revoked_jti.clear()
            self._active_jit_jti.clear()
            self._miss_cache.clear()
            session_micro_cache.clear()
            self._seed_defaults()
            hydrate_users_from_store(self._users_by_id, store)
            self._hydrate_surveys(store)
            del_cd.hydrate_deleted_cooldowns(self._deleted_email_cooldowns, store)
            hydrate_password_histories(self._reset_state.history, store)

    def _find_by_identifier(self, identifier: str) -> dict[str, Any] | None:
        return find_user_by_identifier(self._users_by_id, identifier)

    def authenticate(
        self, *, identifier: str, password: str, phone: str | None = None, require_otp: bool = False
    ) -> dict[str, Any]:
        with self._lock:
            candidates, store = [dict(u) for u in find_user_candidates(self._users_by_id, identifier)], self._store_ref
        if not candidates and store is not None:
            candidates = point_lookup_candidates(
                self._users_by_id,
                self._surveys_by_user,
                self._lock,
                self._hydrate_lock,
                store,
                identifier,
                miss_cache=self._miss_cache,
            )
        matched = next((u for u in candidates if verify_password(password, u["password_hash"])), None)
        if matched is None:
            raise HTTPException(
                status_code=401, detail="Invalid username/email or password.", headers={"WWW-Authenticate": "Bearer"}
            )
        if not phones_match(phone, matched.get("phone")):
            raise HTTPException(
                status_code=401,
                detail="Phone number does not match the registered account.",
                headers={"WWW-Authenticate": "Bearer"},
            )
        with self._lock:
            user = dict(self._users_by_id.get(str(matched["id"])) or matched)
            if require_otp or get_settings().auth_login_email_otp:
                return {**dispatch_login_otp(self._login_challenges, user=user), "user": public_user(user)}
            survey = dict(self._surveys_by_user[str(user["id"])]) if str(user["id"]) in self._surveys_by_user else None
        return build_auth_payload(user, survey=survey or empty_survey_record(user["id"]))

    def _check_email_cooldown(self, email: str) -> None:
        del_cd.assert_email_not_in_deletion_cooldown(self._deleted_email_cooldowns, email)

    def start_registration(
        self,
        *,
        username: str,
        phone: str | None = None,
        email: str,
        password: str,
        consent: Mapping[str, Any] | None = None,
    ) -> dict[str, Any]:
        with self._lock:
            return enqueue_registration(
                self._users_by_id,
                self._pending,
                username=username,
                phone=phone,
                email=email,
                password=password,
                consent=consent,
                cooldown_checker=self._check_email_cooldown,
            )

    def request_otp(self, *, identifier: str, purpose: str = "auto") -> dict[str, Any]:
        if (reset_payload := self.resend_reset_if_matching(identifier=identifier, purpose=purpose)) is not None:
            return reset_payload
        with self._lock:
            payload, target = resolve_otp_request(
                self._users_by_id,
                self._pending,
                self._login_challenges,
                identifier=identifier,
                purpose=purpose,
                find_user=self._find_by_identifier,
                resend_pending=resend_pending_otp,
            )
            return {**payload, "user": public_user(target)} if target is not None else payload

    def verify_otp(self, *, identifier: str, otp_code: str) -> dict[str, Any]:
        with self._lock:
            if lookup_challenge(self._login_challenges, identifier) is not None:
                return self._auth_response(
                    verify_login_challenge(
                        self._users_by_id, self._login_challenges, identifier=identifier, otp_code=otp_code
                    )
                )
            user, should_persist = complete_pending_otp(
                self._users_by_id,
                self._pending,
                identifier=identifier,
                otp_code=otp_code,
                find_existing=self._find_by_identifier,
                cooldown_checker=self._check_email_cooldown,
            )
            verified_consent = user.pop("_verified_consent", None)
            store = self._store_ref
            resp = self._auth_response(user)
        if should_persist and store is not None and hasattr(store, "upsert_user"):
            store.upsert_user(user)
        if should_persist and isinstance(verified_consent, Mapping):
            persist_registration_consents(store, str(user["id"]), verified_consent)
        if should_persist:
            self._miss_cache.clear()
            invalidate_hot_caches()
            publish_state_sync_now(kind="auth_user", extra={"user_id": str(user["id"])})
        return resp

    def list_user_consents(self, user_id: str) -> list[dict[str, Any]]:
        with self._lock:
            store = self._store_ref
        if store is not None and hasattr(store, "load_user_consents"):
            return list(store.load_user_consents(user_id) or [])
        return []

    def verify_jwt(self, token: str) -> Mapping[str, Any] | None:
        if (decoded := decode_access_claims(token)) is None:
            return None
        jti, uid = decoded.get("jti"), str(decoded.get("sub") or "")
        with self._lock:
            rev_hit = bool(jti and str(jti) in self._revoked_jti)
            cand, store = (None if rev_hit else self._users_by_id.get(uid)), self._store_ref
            user = dict(cand) if (cand is not None and bool(cand.get("verified", True))) else None
        if user is None and not rev_hit and store is not None and self._can_rehydrate_missing(uid):
            loaded = point_lookup_user_by_id(
                self._users_by_id,
                self._surveys_by_user,
                self._lock,
                self._hydrate_lock,
                store,
                uid,
                miss_cache=self._miss_cache,
            )
            user = loaded if (loaded is not None and bool(loaded.get("verified", True))) else None
        if user is None:
            return None
        if session_micro_cache.is_session_revoked(uid, str(jti) if jti else None, None, issued_at=decoded.get("iat")):
            if jti:
                with self._lock:
                    self._revoked_jti.add(str(jti))
            return None
        return {**public_user(user), "jti": jti}

    def issue_jit_token(self, user_id: str, password: str) -> dict[str, Any]:
        with self._lock:
            return issue_admin_jit_token(self._users_by_id, self._active_jit_jti, user_id, password)

    def verify_and_consume_jit_token(self, jit_token: str, expected_user_id: str) -> str:
        with self._lock:
            return consume_admin_jit_token(self._active_jit_jti, jit_token, expected_user_id)

    def update_profile(self, user_id: str, **kwargs: Any) -> dict[str, Any]:
        with self._lock:
            existing = dict(self._users_by_id[user_id]) if user_id in self._users_by_id else None
        # Probe external social links outside the auth lock so HTTP I/O cannot stall other requests.
        prevalidated = validate_profile_update_fields(
            existing_user=existing,
            **{k: kwargs.get(k) for k in ("phone", "linkedin", "instagram", "facebook", "avatar_data")},
        )
        with self._lock:
            snapshot, store = (
                apply_profile_update(self._users_by_id, user_id, prevalidated=prevalidated, **kwargs),
                self._store_ref,
            )
        return self._persist_and_public(store, snapshot)

    def change_password(
        self, user_id: str, *, current_password: str, new_password: str, token: str | None = None
    ) -> dict[str, Any]:
        with self._lock:
            existing = self._users_by_id.get(user_id)
            if existing is not None and is_password_in_history(self._reset_state.history, existing, new_password):
                raise HTTPException(
                    status_code=400, detail="Password baru tidak boleh sama dengan password yang pernah digunakan."
                )
            prev_hash = str((existing or {}).get("password_hash") or "")
            snapshot, store = (
                apply_password_change(
                    self._users_by_id, user_id, current_password=current_password, new_password=new_password
                ),
                self._store_ref,
            )
            push_password_history(self._reset_state.history, user_id, prev_hash, store=store)
        self._persist_and_public(store, snapshot)
        if token:
            self.revoke_jwt(token)
        with self._lock:
            session_micro_cache.revoke_all_user_sessions(user_id, canonical_revoked=self._revoked_jti)
        return {"status": "password_updated", **build_auth_payload(snapshot)}

    def delete_account(
        self, user_id: str, *, password: str | None = None, confirmed: bool = False, token: str | None = None
    ) -> dict[str, str]:
        with self._lock:
            removed = remove_user_account(self._users_by_id, user_id, password=password, confirmed=confirmed)
            self._surveys_by_user.pop(user_id, None)
            removed_email = str(removed.get("email") or "")
            removed_username = str(removed.get("username") or "")
            cd_write = del_cd.prepare_deleted_email_cooldown(
                self._deleted_email_cooldowns,
                removed_email,
                ttl_seconds=del_cd.resolve_self_delete_cooldown_seconds(),
                permanent=False,
            )
            store = self._store_ref
            purge_user_redis_footprint(user_id, canonical_revoked=self._revoked_jti)
        if token:
            self.revoke_jwt(token)
        if cd_write is not None:
            del_cd.persist_deleted_email_cooldown(*cd_write, store=store)
        if store is not None and hasattr(store, "record_account_tombstone"):
            store.record_account_tombstone(
                del_cd.build_account_tombstone_record(
                    user_id=user_id, email=removed_email, reason="self_delete", actor="self"
                )
            )
        if store is not None and hasattr(store, "delete_user"):
            store.delete_user(user_id)
        notify_account_deleted_safe(
            recipient=removed_email,
            username=removed_username,
            deleted_by_admin=False,
        )
        publish_state_sync_now(kind="auth_user", extra={"user_id": user_id, "deleted": True})
        return {"status": "account_deleted", "user_id": user_id}

    def revoke_jwt(self, token: str) -> None:
        if (decoded := decode_access_claims(token, verify_exp=False) or {}) and (jti := decoded.get("jti")):
            with self._lock:
                session_micro_cache.revoke_jti(
                    str(jti), user_id=str(decoded.get("sub") or ""), canonical_revoked=self._revoked_jti
                )

    def suspend_user(self, user_id: str) -> bool:
        with self._lock:
            snapshot, store = suspend_user_account(self._users_by_id, user_id), self._store_ref
            cd_write = (
                del_cd.prepare_deleted_email_cooldown(
                    self._deleted_email_cooldowns,
                    str(snapshot.get("email") or ""),
                    permanent=True,
                )
                if snapshot is not None
                else None
            )
        if snapshot is None:
            return False
        if cd_write is not None:
            del_cd.persist_deleted_email_cooldown(*cd_write, store=store)
        self._persist_and_public(store, snapshot)
        with self._lock:
            purge_user_redis_footprint(user_id, canonical_revoked=self._revoked_jti)
        notify_account_deleted_safe(
            recipient=str(snapshot.get("email") or ""),
            username=str(snapshot.get("username") or ""),
            deleted_by_admin=True,
        )
        invalidate_hot_caches()
        return True


auth_service = AuthService()
