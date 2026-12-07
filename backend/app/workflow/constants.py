from __future__ import annotations

import hashlib
import json
import re
import secrets
import time
import uuid
from dataclasses import dataclass, field
from datetime import datetime, UTC
from typing import Any
from collections.abc import Collection, Mapping, MutableMapping

STATUS_ACKNOWLEDGED = "acknowledged"
STATUS_BROADCAST = "broadcast"
STATUS_ACCEPTED = "accepted"
STATUS_RESOLVED = "resolved"
STATUS_CANCELLED = "cancelled"

PIPELINE_STAGE_ORDER: tuple[str, ...] = (
    "acknowledged",
    "triaged",
    "broadcast",
    "offered",
    "accepted",
    "resolved",
)

URGENCY_SOURCE_SOS = "sos_default_pending_triage"
URGENCY_SOURCE_REPORTER = "reporter"
URGENCY_SOURCE_CORRECTED = "coordinator_corrected"
URGENCY_SOURCE_AI = "ai_triage_pending_review"

SOS_TITLE = "SOS"
SOS_CATEGORY = "sos"
SOS_SEVERITY = "critical"
SOS_URGENCY = "P1"
DEFAULT_URGENCY = "P3"
IDEMPOTENCY_TTL_S = 24 * 60 * 60


@dataclass
class WorkflowState:
    store: Any
    incidents: MutableMapping[str, dict[str, Any]] = field(default_factory=dict)
    audit_log: list[dict[str, Any]] = field(default_factory=list)
    sos_idempotency: MutableMapping[str, tuple[str, str, float]] = field(default_factory=dict)


_CATEGORY_CODE_MAP: dict[str, str] = {
    "facility": "FAS",
    "fasilitas": "FAS",
    "infrastructure": "FAS",
    "medical": "MED",
    "medis": "MED",
    "fire": "KEB",
    "kebakaran": "KEB",
    "security": "KEA",
    "keamanan": "KEA",
    "accident": "KEC",
    "traffic": "KEC",
    "kecelakaan": "KEC",
    "sos": "DAR",
    "emergency": "DAR",
    "critical": "DAR",
    "darurat": "DAR",
    "other": "LAI",
    "lainnya": "LAI",
}


def now_iso() -> str:
    return datetime.now(UTC).isoformat()


def _resolve_category_prefix(category: str | None) -> str:
    raw = (category or "").strip()
    mapped = _CATEGORY_CODE_MAP.get(raw.lower())
    if mapped:
        return mapped
    letters = re.sub(r"[^A-Za-z]+", "", raw).upper()
    return (letters[:3].ljust(3, "S")) if letters else "INS"


def _resolve_display_suffix(display_name: str | None) -> str:
    letters = re.sub(r"[^A-Za-z]+", "", (display_name or "").strip()).upper()
    return (letters[:2].ljust(2, "X")) if letters else "WG"


def new_ticket_id(
    *,
    category: str | None = None,
    display_name: str | None = None,
    existing_ids: Collection[str] | Mapping[str, Any] | None = None,
) -> str:
    if category is None and display_name is None:
        return uuid.uuid4().hex
    prefix = _resolve_category_prefix(category)
    suffix = _resolve_display_suffix(display_name)
    taken = set(existing_ids or ())
    for _ in range(48):
        candidate = f"{prefix}{secrets.randbelow(10000):04d}{suffix}"
        if candidate not in taken:
            return candidate
    for num in range(10000):
        candidate = f"{prefix}{num:04d}{suffix}"
        if candidate not in taken:
            return candidate
    return f"{prefix}{secrets.randbelow(10000):04d}{suffix}"


def internal_keys() -> tuple[str, ...]:
    return ("_revision", "_idempotency_key", "_persisted_version")


def audit_entry(
    incident_id: str,
    actor: str,
    action: str,
    *,
    detail: Mapping[str, Any] | None = None,
    model_version: str | None = None,
) -> dict[str, Any]:
    from backend.app.auth.devices import get_verified_device_id

    entry: dict[str, Any] = {
        "incident_id": incident_id,
        "actor": actor,
        "action": action,
        "model_version": model_version,
        "detail": dict(detail or {}),
        "at": now_iso(),
    }
    if dev_id := get_verified_device_id():
        entry["device_id"] = dev_id
    return entry


def summarize_media_for_hash(payload: Mapping[str, Any]) -> dict[str, Any]:
    """Replace large Base64 photo/voice/video blobs with O(1) slice signatures before SHA-256."""
    compact = dict(payload)

    def _digest(raw: Any) -> Any:
        if isinstance(raw, str) and len(raw) > 192:
            mid = max(0, (len(raw) // 2) - 32)
            return f"{len(raw)}:{raw[:64]}:{raw[mid : mid + 64]}:{raw[-64:]}"
        return raw

    for key in ("photo_data", "voice_data"):
        if key in compact:
            compact[key] = _digest(compact[key])
    if isinstance(compact.get("media_items"), list):
        compact["media_items"] = [
            {**it, "data_base64": _digest(it.get("data_base64"))} if isinstance(it, Mapping) else it
            for it in compact["media_items"]
        ]
    return compact


def request_hash(payload: Mapping[str, Any]) -> str:
    canonical = json.dumps(summarize_media_for_hash(payload), sort_keys=True, separators=(",", ":"), default=str)
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def expires_at() -> float:
    return time.time() + IDEMPOTENCY_TTL_S
