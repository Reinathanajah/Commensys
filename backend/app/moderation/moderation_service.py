"""Real account reporting, anti-abuse guards, and admin moderation service."""

from __future__ import annotations

from collections.abc import Iterable, Mapping
import logging
import re
import secrets
import threading
from typing import Any

from fastapi import HTTPException

from backend.app import auth_service
from backend.app.incident_workflow import now_iso
from backend.app.persistence.storage import StateStorageError
from backend.app.presence import service as presence_service
from backend.app.realtime.redis_fanout import publish_state_sync_now
from .report_notifications import build_report_view, create_report_notification_entry

logger = logging.getLogger(__name__)
ACTIVE_REPORT_STATUSES = {"Pending", "Investigating", "Proceed"}


def _two_char_initial(user: Mapping[str, Any] | None, fallback: str = "") -> str:
    raw = str((user or {}).get("display_name") or (user or {}).get("username") or fallback or "").strip()
    words = [w for w in (re.sub(r"[^A-Za-z]", "", part) for part in raw.split()) if w]
    if words and len(words[0]) >= 2:
        return words[0][:2].upper()
    if len(words) >= 2:
        return f"{words[0][0]}{words[1][0]}".upper()
    letters = re.sub(r"[^A-Za-z]", "", raw).upper()
    return letters[:2] if len(letters) >= 2 else f"{letters}XX"[:2]


def generate_report_id(
    reporter: Mapping[str, Any] | None,
    target_user: Mapping[str, Any] | None,
    target_identifier: str,
    *,
    existing_ids: Iterable[str] = (),
) -> str:
    """Build `<Reporter 2-letter><Reported 2-letter><6 digits>` ID (e.g. DIWB806868)."""
    prefix = f"{_two_char_initial(reporter, 'US')}{_two_char_initial(target_user, target_identifier or 'XX')}"
    used = {str(x) for x in existing_ids}
    for _ in range(32):
        cand = f"{prefix}{secrets.randbelow(900000) + 100000:06d}"
        if cand not in used:
            return cand
    return f"{prefix}{secrets.randbelow(900000) + 100000:06d}"


def is_self_report(reporter: Mapping[str, Any], target: Mapping[str, Any] | None, target_identifier: str) -> bool:
    if target is not None and str(target.get("id") or "") == str(reporter.get("id") or ""):
        return True
    ident_low = target_identifier.strip().lower()
    if not ident_low:
        return False
    own_keys = {
        str(reporter.get(k) or "").strip().lower() for k in ("username", "email", "phone", "id") if reporter.get(k)
    }
    return ident_low in own_keys


def has_active_duplicate(
    reports: Iterable[Mapping[str, Any]],
    *,
    reporter_id: str,
    target_identifier: str,
    incident_id: str,
) -> bool:
    ident_low = target_identifier.strip().lower()
    for row in reports:
        if bool(row.get("dismissed_by_admin")) or row.get("status") not in ACTIVE_REPORT_STATUSES:
            continue
        if str(row.get("reporter_user_id") or "") != reporter_id:
            continue
        if str(row.get("target_identifier") or "").strip().lower() != ident_low:
            continue
        if str(row.get("incident_id") or "").strip() == incident_id:
            return True
    return False


class ModerationService:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._reports: dict[str, dict[str, Any]] = {}
        self._store_ref: Any = None

    def bind_store(self, store: Any | None) -> None:
        with self._lock:
            self._store_ref = store
            self._reports.clear()
            if store is not None and hasattr(store, "load_reported_accounts"):
                try:
                    for row in store.load_reported_accounts():
                        self._reports[str(row["id"])] = dict(row)
                except (StateStorageError, RuntimeError, OSError, KeyError, ValueError) as exc:
                    logger.warning("Failed to load reported accounts from store: %s", exc)

    def raw_reports(self) -> list[dict[str, Any]]:
        with self._lock:
            return [dict(r) for r in self._reports.values()]

    def get_report(self, report_id: str) -> dict[str, Any] | None:
        with self._lock:
            row = self._reports.get(report_id)
            return dict(row) if row is not None else None

    def refresh_from_store(self, *, report_id: str | None = None) -> None:
        with self._lock:
            store = self._store_ref
        if store is None:
            return
        if report_id and hasattr(store, "load_reported_account_by_id"):
            if (row := store.load_reported_account_by_id(report_id)) is not None:
                with self._lock:
                    self._reports[str(row["id"])] = dict(row)
        elif hasattr(store, "load_reported_accounts"):
            for row in store.load_reported_accounts():
                with self._lock:
                    self._reports[str(row["id"])] = dict(row)

    def _resolve_target_user(self, identifier: str, target_user_id: str | None) -> dict[str, Any] | None:
        if target_user_id:
            found = auth_service.auth_service.get_user(target_user_id)
            if found:
                return found
        return auth_service.auth_service.find_user(identifier)

    def _runtime_context(self) -> tuple[list[dict[str, Any]], dict[str, dict[str, Any]]]:
        try:
            from backend.app.routers.runtime import get_router_runtime

            incidents = list(get_router_runtime().list_incidents())
        except (ImportError, RuntimeError, AttributeError, ValueError) as exc:
            logger.debug("Moderation context incident lookup skipped: %s", type(exc).__name__)
            incidents = []
        try:
            pres = presence_service.presence_service.snapshot_by_user_id({"role": "admin"})
        except (StateStorageError, RuntimeError, AttributeError, ValueError) as exc:
            logger.debug("Moderation context presence lookup skipped: %s", type(exc).__name__)
            pres = {}
        return incidents, pres

    def _serialize(
        self,
        row: Mapping[str, Any],
        *,
        incidents: list[dict[str, Any]] | None = None,
        presence_map: dict[str, dict[str, Any]] | None = None,
    ) -> dict[str, Any]:
        if incidents is None or presence_map is None:
            ctx_inc, ctx_pres = self._runtime_context()
            incidents, presence_map = (
                (ctx_inc if incidents is None else incidents),
                (ctx_pres if presence_map is None else presence_map),
            )
        return build_report_view(
            row,
            reports=self._reports.values(),
            user_lookup=auth_service.auth_service.get_user,
            incidents=incidents,
            presence_map=presence_map,
        )

    def create_report(
        self,
        *,
        reporter: Mapping[str, Any],
        target_identifier: str,
        reason: str,
        target_user_id: str | None = None,
        incident_id: str | None = None,
    ) -> dict[str, Any]:
        clean_target, clean_inc = target_identifier.strip(), (incident_id or "").strip()
        target = self._resolve_target_user(clean_target, target_user_id)
        if is_self_report(reporter, target, clean_target):
            raise HTTPException(status_code=422, detail="Cannot report your own account.")
        with self._lock:
            if has_active_duplicate(
                self._reports.values(),
                reporter_id=str(reporter["id"]),
                target_identifier=clean_target,
                incident_id=clean_inc,
            ):
                raise HTTPException(status_code=409, detail="An active report for this target already exists.")
            report_id = generate_report_id(reporter, target, clean_target, existing_ids=self._reports.keys())
            record: dict[str, Any] = {
                "id": report_id,
                "target_user_id": target["id"] if target else None,
                "target_identifier": clean_target,
                "reporter_user_id": str(reporter["id"]),
                "incident_id": clean_inc,
                "reason": reason.strip(),
                "status": "Proceed",
                "admin_response": "",
                "reviewed_by": None,
                "reviewed_at": None,
                "created_at": now_iso(),
                "dismissed_by_admin": False,
                "dispatched_notifications": [],
            }
            self._reports[report_id] = record
            store, view = self._store_ref, self._serialize(record)
        if store is not None and hasattr(store, "upsert_reported_account"):
            store.upsert_reported_account(record)
        publish_state_sync_now(kind="moderation_report", extra={"report_id": report_id})
        return view

    def list_reports(self, *, reporter_id: str | None = None, include_dismissed: bool = False) -> list[dict[str, Any]]:
        incidents, pres = self._runtime_context()
        with self._lock:
            rows = [
                dict(r)
                for r in self._reports.values()
                if (reporter_id is None or r.get("reporter_user_id") == reporter_id)
                and (include_dismissed or not bool(r.get("dismissed_by_admin")))
            ]
            rows.sort(key=lambda r: str(r.get("created_at") or ""), reverse=True)
            return [self._serialize(r, incidents=incidents, presence_map=pres) for r in rows]

    def update_report(
        self,
        report_id: str,
        *,
        actor: Mapping[str, Any] | None,
        status: str | None = None,
        admin_response: str | None = None,
        dismissed_by_admin: bool | None = None,
        recipient_role: str | None = None,
        send_notification: bool = False,
    ) -> dict[str, Any]:
        dispatched_entry, acted_at = None, now_iso()
        if self.get_report(report_id) is None:
            self.refresh_from_store(report_id=report_id)
        with self._lock:
            row = self._reports.get(report_id)
            if row is None:
                raise HTTPException(status_code=404, detail="Reported account ticket not found.")
            if send_notification:
                history = list(row.get("dispatched_notifications") or ())
                msg_text = str(admin_response if admin_response is not None else row.get("admin_response") or "")
                dispatched_entry = create_report_notification_entry(
                    row, recipient_role=recipient_role, msg_text=msg_text, sent_at=acted_at, history_len=len(history)
                )
                history.append(dispatched_entry)
                row["dispatched_notifications"] = history
            if status is not None:
                row["status"] = status
            if admin_response is not None:
                row["admin_response"] = admin_response
            if dismissed_by_admin is not None:
                row["dismissed_by_admin"] = bool(dismissed_by_admin)
            row["reviewed_by"], row["reviewed_at"] = (str(actor["id"]) if actor else "coordinator:unverified"), acted_at
            snapshot, store, view = dict(row), self._store_ref, self._serialize(row)
        if dispatched_entry is not None:
            view["_dispatched_notification"] = dispatched_entry
        if store is not None and hasattr(store, "upsert_reported_account"):
            store.upsert_reported_account(snapshot)
        publish_state_sync_now(kind="moderation_report", extra={"report_id": report_id})
        if status == "Suspended" and snapshot.get("target_user_id"):
            tid = str(snapshot["target_user_id"])
            auth_service.auth_service.suspend_user(tid)
            presence_service.presence_service.mark_offline(tid)
        return view


moderation_service = ModerationService()
