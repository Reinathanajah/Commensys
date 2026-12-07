from __future__ import annotations

from datetime import datetime, UTC
from typing import Any
from collections.abc import Mapping, MutableMapping

from .constants import (
    PIPELINE_STAGE_ORDER,
    STATUS_ACCEPTED,
    STATUS_ACKNOWLEDGED,
    STATUS_CANCELLED,
    STATUS_RESOLVED,
    now_iso,
)

PIPELINE_STAGE_ALIASES: dict[str, str] = {
    "reported": "acknowledged",
    "triaged": "triaged",
    "acknowledged": "acknowledged",
    "dispatched": "offered",
    "on_scene": "accepted",
    "resolved": "resolved",
}


def resolve_pipeline_alias(stage: str) -> str:
    return PIPELINE_STAGE_ALIASES.get(stage, stage)


def record_pipeline_stage(
    ticket: MutableMapping[str, Any],
    stage: str,
    *,
    actor_ref: str | None = None,
    recorded_at: str | None = None,
) -> dict[str, str]:
    """Record a monotonic pipeline stage timestamp on the incident ticket."""
    timestamps = dict(ticket.get("stage_timestamps") or {})
    if "acknowledged" not in timestamps and ticket.get("created_at"):
        timestamps["acknowledged"] = str(ticket["created_at"])

    stamp = recorded_at or now_iso()
    if stage not in timestamps:
        timestamps[stage] = stamp
    ticket["stage_timestamps"] = timestamps

    existing_stages: list[dict[str, Any]] = [
        dict(item) for item in (ticket.get("pipeline_stages") or []) if isinstance(item, Mapping)
    ]
    matched = False
    for item in existing_stages:
        if item.get("stage") == stage:
            item["completed"] = True
            item.setdefault("timestamp", timestamps[stage])
            if actor_ref and not item.get("actor"):
                item["actor"] = actor_ref
            matched = True
            break
    if not matched:
        existing_stages.append(
            {
                "stage": stage,
                "timestamp": timestamps[stage],
                "completed": True,
                "actor": actor_ref or "system:pipeline",
            }
        )
    ticket["pipeline_stages"] = existing_stages
    return dict(timestamps)


def _parse_iso_utc(value: Any) -> datetime | None:
    if not value:
        return None
    try:
        dt = datetime.fromisoformat(str(value))
    except (TypeError, ValueError):
        return None
    return dt.replace(tzinfo=UTC) if dt.tzinfo is None else dt


def _dedupe_refs(*sources: Any) -> list[str]:
    refs: list[str] = []
    for src in sources:
        for raw in src if isinstance(src, (list, tuple, set)) else (src,):
            ref = str(raw).strip() if raw is not None else ""
            if ref and ref not in refs:
                refs.append(ref)
    return refs


def _compute_elapsed_ms(raw_timestamps: Mapping[str, str]) -> int:
    ack_dt = _parse_iso_utc(raw_timestamps.get("acknowledged"))
    if ack_dt is None:
        return 0
    end_dt = _parse_iso_utc(raw_timestamps.get("resolved")) or datetime.now(UTC)
    return max(0, int((end_dt - ack_dt).total_seconds() * 1000))


def build_pipeline_summary(ticket: Mapping[str, Any]) -> dict[str, Any]:
    """Build deterministic real-time pipeline status for reporter & responder UIs."""
    raw_timestamps = dict(ticket.get("stage_timestamps") or {})
    if "acknowledged" not in raw_timestamps and ticket.get("created_at"):
        raw_timestamps["acknowledged"] = str(ticket["created_at"])
    if ticket.get("resolved_at") and "resolved" not in raw_timestamps:
        raw_timestamps["resolved"] = str(ticket["resolved_at"])

    recorded = {
        str(item.get("stage")): dict(item)
        for item in (ticket.get("pipeline_stages") or [])
        if isinstance(item, Mapping) and item.get("stage")
    }
    stages: list[dict[str, Any]] = []
    active_stage = "acknowledged"
    for stage_name in PIPELINE_STAGE_ORDER:
        ts = raw_timestamps.get(stage_name)
        completed = ts is not None
        if completed:
            active_stage = stage_name
        stages.append(
            {
                "stage": stage_name,
                "completed": completed,
                "timestamp": ts,
                "actor": recorded.get(stage_name, {}).get("actor"),
            }
        )

    status = str(ticket.get("status") or STATUS_ACKNOWLEDGED)
    mapped_stage = resolve_pipeline_alias(status)
    if mapped_stage in PIPELINE_STAGE_ORDER and PIPELINE_STAGE_ORDER.index(mapped_stage) > PIPELINE_STAGE_ORDER.index(
        active_stage
    ):
        active_stage = mapped_stage

    offered_volunteers = _dedupe_refs(ticket.get("offered_to_list"), ticket.get("offered_to"))
    accepted_volunteers = _dedupe_refs(ticket.get("accepted_volunteer_ids"), ticket.get("accepted_by"))
    return {
        "incident_id": ticket.get("id"),
        "current_status": status,
        "active_stage": active_stage,
        "is_accepted": status in (STATUS_ACCEPTED, STATUS_RESOLVED),
        "is_terminal": status in (STATUS_RESOLVED, STATUS_CANCELLED),
        "accepted_by": ticket.get("accepted_by"),
        "offered_to": ticket.get("offered_to"),
        "offered_volunteers": offered_volunteers,
        "accepted_volunteers": accepted_volunteers,
        "accepted_count": len(accepted_volunteers),
        "stage_timestamps": raw_timestamps,
        "stages": stages,
        "server_elapsed_ms": _compute_elapsed_ms(raw_timestamps),
        "generated_at": now_iso(),
    }
