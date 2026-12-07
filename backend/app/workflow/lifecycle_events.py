from __future__ import annotations

from typing import Any
from collections.abc import Mapping

from ..config import get_settings
from ..incident_workflow import build_pipeline_summary
from ..matching.chatbox import build_ws_frame_public_meta
from ..matching.notification_planner import build_match_context
from ..realtime.broadcaster import build_ws_scope
from .tickets import resolve_card_stripe_keys

_FORBIDDEN_WS_COORD_KEYS = frozenset({"latitude", "longitude", "approx_latitude", "approx_longitude"})


def build_lifecycle_frame(
    event_type: str,
    ticket: Mapping[str, Any],
    *,
    stage: str | None = None,
    extra: Mapping[str, Any] | None = None,
) -> dict[str, Any]:
    """Build a public, coordinate-free WebSocket lifecycle frame."""
    summary = build_pipeline_summary(ticket)
    compact_pipeline = {k: v for k, v in summary.items() if k not in ("stage_timestamps", "stages")}
    frame: dict[str, Any] = {
        "type": event_type,
        "id": str(ticket.get("id", "")),
        "status": ticket.get("status"),
        "urgency": ticket.get("urgency"),
        "card_stripes": resolve_card_stripe_keys(ticket),
        "stage": stage if stage is not None else ticket.get("status"),
        "stage_timestamps": summary["stage_timestamps"],
        "stages": summary["stages"],
        "is_accepted": summary["is_accepted"],
        "is_terminal": summary["is_terminal"],
        "offered_to": ticket.get("offered_to"),
        "offered_to_list": list(summary["offered_volunteers"]),
        "offered_volunteers": summary["offered_volunteers"],
        "accepted_by": ticket.get("accepted_by"),
        "accepted_volunteer_ids": list(summary["accepted_volunteers"]),
        "accepted_volunteers": summary["accepted_volunteers"],
        "accepted_count": summary["accepted_count"],
        "cluster_id": ticket.get("cluster_id"),
        "deduplicated_into": ticket.get("deduplicated_into"),
        "needs_review": bool(ticket.get("needs_review")),
        "pipeline": compact_pipeline,
        **build_ws_frame_public_meta(ticket),
        "_scope": build_ws_scope(ticket, radius_m=get_settings().broadcast_radius_m),
        "_match_context": build_match_context(ticket),
    }
    if extra:
        for key, value in extra.items():
            if key not in _FORBIDDEN_WS_COORD_KEYS:
                frame[key] = value
    return frame
