"""SHA-256 tamper-evident security audit ledger & forensic metadata enrichment."""

from __future__ import annotations

import hashlib
import json
import logging
import re
import threading
from typing import Any
from collections.abc import Iterable, Mapping

from ..incident_workflow import now_iso
from ..persistence.storage import StateStorageError

_LOGGER = logging.getLogger("commencys.audit_chain")
_AUDIT_CHAIN_LOCK = threading.Lock()
_GENESIS_HASH = "GENESIS-COMMENCYS-AUDIT-V1"
_SECURITY_AUDIT_EVENTS: list[dict[str, Any]] = []
_CHAIN_HEAD_HASH = _GENESIS_HASH
_AUDIT_STORE_REF: Any = None
_ROLE_TAG_RE = re.compile(r"\s*\((?:reporter|pelapor|admin|volunteer|relawan)\)\s*", re.IGNORECASE)


def canonical_hash(payload: Mapping[str, Any], prev_hash: str) -> str:
    data: dict[str, Any] = {
        "seq": payload.get("seq"),
        "incident_id": payload.get("incident_id"),
        "actor": payload.get("actor"),
        "action": payload.get("action"),
        "at": payload.get("at"),
        "detail": payload.get("detail"),
        "prev_hash": prev_hash,
    }
    if payload.get("device_id"):
        data["device_id"] = payload["device_id"]
    body = json.dumps(data, sort_keys=True, ensure_ascii=False, default=str)
    return hashlib.sha256(body.encode("utf-8")).hexdigest()


def bind_security_audit_store(store: Any | None) -> None:
    """Bind persistent StateStore and hydrate persisted security audit chain."""
    global _AUDIT_STORE_REF, _CHAIN_HEAD_HASH
    with _AUDIT_CHAIN_LOCK:
        _AUDIT_STORE_REF = store
        if store is None or not hasattr(store, "load_security_audit"):
            return
        try:
            persisted = list(store.load_security_audit() or [])
        except (StateStorageError, RuntimeError, OSError, ValueError, TypeError) as exc:
            _LOGGER.warning("Failed to load security audit chain: %s", type(exc).__name__)
            return
        _SECURITY_AUDIT_EVENTS.clear()
        _CHAIN_HEAD_HASH = _GENESIS_HASH
        for row in persisted:
            _SECURITY_AUDIT_EVENTS.append(dict(row))
            if row.get("entry_hash"):
                _CHAIN_HEAD_HASH = str(row["entry_hash"])


def enrich_audit_entry(
    entry: Mapping[str, Any],
    *,
    surface: str = "admin_web",
    ip: str | None = None,
    fingerprint: str | None = None,
) -> dict[str, Any]:
    enriched = dict(entry)
    enriched.setdefault("surface", surface)
    if ip is not None:
        enriched.setdefault("ip", ip)
    if fingerprint is not None:
        enriched.setdefault("fingerprint", fingerprint)
    return enriched


def record_security_event(
    *,
    actor: str,
    action: str,
    detail: Mapping[str, Any] | None = None,
    incident_id: str = "SYSTEM-ADMIN",
    ip: str | None = None,
    fingerprint: str | None = None,
    surface: str = "admin_web",
) -> dict[str, Any]:
    global _CHAIN_HEAD_HASH
    from backend.app.auth.devices import get_verified_device_id

    dev_id = get_verified_device_id()
    with _AUDIT_CHAIN_LOCK:
        prev_hash = _CHAIN_HEAD_HASH
        next_seq = (_SECURITY_AUDIT_EVENTS[-1]["seq"] + 1) if _SECURITY_AUDIT_EVENTS else 1
        event: dict[str, Any] = {
            "seq": next_seq,
            "incident_id": incident_id,
            "actor": actor,
            "action": action,
            "model_version": None,
            "at": now_iso(),
            "detail": dict(detail or {}),
            "surface": surface,
            "ip": ip,
            "fingerprint": fingerprint,
            "prev_hash": prev_hash,
        }
        if dev_id:
            event["device_id"] = dev_id
        event["entry_hash"] = canonical_hash(event, prev_hash)
        _CHAIN_HEAD_HASH = event["entry_hash"]
        _SECURITY_AUDIT_EVENTS.append(event)
        store = _AUDIT_STORE_REF
    if store is not None and hasattr(store, "append_security_audit"):
        try:
            store.append_security_audit(event)
        except (StateStorageError, RuntimeError, OSError, ValueError, TypeError) as exc:
            _LOGGER.warning("Security audit store append warning: %s", type(exc).__name__)
    return dict(event)


def clear_security_events() -> None:
    global _CHAIN_HEAD_HASH
    with _AUDIT_CHAIN_LOCK:
        _SECURITY_AUDIT_EVENTS.clear()
        _CHAIN_HEAD_HASH = _GENESIS_HASH


def verify_security_chain() -> bool:
    with _AUDIT_CHAIN_LOCK:
        prev = _GENESIS_HASH
        for item in _SECURITY_AUDIT_EVENTS:
            if item.get("prev_hash") != prev:
                return False
            expected = canonical_hash(item, prev)
            if item.get("entry_hash") != expected:
                return False
            prev = expected
        return True


def list_combined_audit(incident_audit_log: Iterable[Mapping[str, Any]]) -> list[dict[str, Any]]:
    combined = [enrich_audit_entry(item, surface="incident_pipeline") for item in incident_audit_log]
    with _AUDIT_CHAIN_LOCK:
        for item in _SECURITY_AUDIT_EVENTS:
            combined.append(dict(item))
    combined.sort(key=lambda r: (str(r.get("at") or ""), int(r.get("seq") or 0)))
    return combined


def clean_actor_name(value: Any) -> str | None:
    """Return a clean human display name without internal role suffixes."""
    raw = _ROLE_TAG_RE.sub(" ", str(value or "")).strip()
    return raw or None


def resolve_user_forensics(
    user_ref: Any,
    *,
    snapshot: Mapping[str, Any] | None = None,
    auth_svc: Any = None,
) -> tuple[str | None, str | None]:
    """Resolve `(display_name, full_email)` from a user snapshot or auth service safely."""
    record = dict(snapshot) if isinstance(snapshot, Mapping) else None
    ref = str(user_ref or "").strip()
    if record is None and ref and auth_svc is not None:
        try:
            record = auth_svc.get_user(ref) or auth_svc.find_user(ref)
        except (StateStorageError, RuntimeError, LookupError, ValueError) as exc:
            _LOGGER.warning("Audit user forensics lookup failed (%s): %s", ref, type(exc).__name__)
            record = None
    if not isinstance(record, Mapping):
        return (None, None)
    display_name = clean_actor_name(record.get("display_name") or record.get("username"))
    email = str(record.get("email") or "").strip() or None
    return (display_name, email)


def _get_default_auth() -> Any:
    try:
        from backend.app import auth_service

        return auth_service.auth_service
    except (ImportError, AttributeError):
        return None


def with_ticket_forensics(
    ticket: Mapping[str, Any] | None,
    detail: Mapping[str, Any] | None = None,
    *,
    extra: Mapping[str, Any] | None = None,
    auth_svc: Any = None,
) -> dict[str, Any]:
    """Attach permanent `event_title` & `reporter_name` onto an audit detail dict."""
    merged: dict[str, Any] = dict(detail or {})
    if extra:
        merged.update(extra)
    if not isinstance(ticket, Mapping):
        return merged
    svc = auth_svc or _get_default_auth()
    title = str(ticket.get("title") or ticket.get("category") or ticket.get("id") or "").strip()
    if title and not merged.get("event_title"):
        merged["event_title"] = title
    rep_name = clean_actor_name(ticket.get("reporter_name"))
    if not rep_name:
        rep_name, _ = resolve_user_forensics(ticket.get("reporter_ref"), auth_svc=svc)
    if not rep_name:
        rep_ref = str(ticket.get("reporter_ref") or "").strip()
        rep_name = "Anonim" if (not rep_ref or rep_ref.startswith("reporter:")) else rep_ref
    if rep_name and not merged.get("reporter_name"):
        merged["reporter_name"] = rep_name
    return merged


def user_delete_detail(
    user_id: str,
    snapshot: Mapping[str, Any] | None = None,
    *,
    force: bool = True,
    auth_svc: Any = None,
) -> dict[str, Any]:
    """Capture non-repudiable display name & full email before user deletion."""
    svc = auth_svc or _get_default_auth()
    display_name, email = resolve_user_forensics(user_id, snapshot=snapshot, auth_svc=svc)
    out: dict[str, Any] = {"target_id": user_id, "force": force}
    if display_name:
        out["target_display_name"] = display_name
    if email:
        out["target_email"] = email
    return out


def hydrate_audit_rows(
    entries: Iterable[Mapping[str, Any]],
    *,
    store_map: Mapping[str, Mapping[str, Any]] | None = None,
    auth_svc: Any = None,
) -> list[dict[str, Any]]:
    """Backfill readable forensic metadata onto shallow copies of returned audit entries."""
    svc = auth_svc or _get_default_auth()
    hydrated: list[dict[str, Any]] = []
    for raw in entries:
        row = dict(raw)
        raw_detail = row.get("detail")
        detail = dict(raw_detail) if isinstance(raw_detail, Mapping) else {}
        inc_id = str(row.get("incident_id") or "").strip()
        ticket = store_map.get(inc_id) if (store_map and inc_id and inc_id != "SYSTEM-ADMIN") else None
        if ticket is not None:
            detail = with_ticket_forensics(ticket, detail, auth_svc=svc)
        action = str(row.get("action") or "").lower()
        if action in {
            "assignment_offer",
            "assignment_accept",
            "assignment_reject",
            "assignment_abandon",
        } and not detail.get("volunteer_name"):
            vol_ref = detail.get("volunteer_ref") or (row.get("actor") if action != "assignment_offer" else None)
            vol_name, _ = resolve_user_forensics(vol_ref, auth_svc=svc)
            if vol_name:
                detail["volunteer_name"] = vol_name
        if (
            action in {"admin_call_user", "contact_unmask"}
            and ticket is not None
            and not detail.get("target_display_name")
        ):
            detail["target_display_name"] = detail.get("reporter_name")
        if action in {
            "managed_user_deleted",
            "managed_user_created",
            "managed_user_updated",
            "admin_account_deleted",
            "admin_account_created",
        }:
            t_name, t_email = resolve_user_forensics(detail.get("target_id"), auth_svc=svc)
            if t_name and not detail.get("target_display_name"):
                detail["target_display_name"] = t_name
            if t_email and not detail.get("target_email"):
                detail["target_email"] = t_email
        row["detail"] = detail
        hydrated.append(row)
    return hydrated
