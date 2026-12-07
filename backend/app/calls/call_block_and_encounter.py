"""Shadow call-block evaluation and answered/declined call encounter recording helpers."""

from __future__ import annotations

import time
from typing import Any

from backend.app.cache import canonical_fallback_store

from .participants import _is_admin_uid
from .signal_locks import release_call_locks


def is_call_blocked_by_actor(caller_id: str, target_id: str, event_id: str) -> bool:
    """Return True when caller themselves blocked target globally or on this event."""
    return canonical_fallback_store.is_call_blocked_for_event(caller_id, target_id, event_id)


def is_shadow_blocked_by_target(caller_id: str, target_id: str, event_id: str) -> bool:
    """Return True when target blocked caller globally or on this event (silent 20s drop)."""
    return canonical_fallback_store.is_call_blocked_for_event(target_id, caller_id, event_id)


def build_shadow_drop_response(
    rt: Any, *, caller_id: str, target_id: str, call_id: str, signal_type: str
) -> dict[str, Any]:
    """Silently accept blocked caller's signaling without delivering anything to blocker."""
    if signal_type in {"hangup", "reject"}:
        release_call_locks(rt, caller_id, call_id=call_id)
    return {
        "ok": True,
        "delivered": True,
        "callId": call_id,
        "createdAtMs": int(time.time() * 1000),
    }


def record_call_interaction_encounter(
    *,
    sender_id: str,
    recipient_id: str,
    event_id: str,
    signal_type: str,
    is_admin_involved: bool = False,
) -> None:
    """Record encounter ONLY on explicit answer or decline; unanswered 20s timeouts record nothing."""
    if is_admin_involved or _is_admin_uid(sender_id) or _is_admin_uid(recipient_id):
        return
    if signal_type == "answer":
        canonical_fallback_store.record_encounter(sender_id, recipient_id, event_id=event_id, source="call_answered")
        canonical_fallback_store.record_encounter(recipient_id, sender_id, event_id=event_id, source="call_answered")
    elif signal_type == "reject":
        canonical_fallback_store.record_encounter(sender_id, recipient_id, event_id=event_id, source="call_declined")


def record_group_call_encounters(
    *,
    actor_id: str,
    peer_ids: list[str],
    event_id: str,
    source: str,
) -> None:
    """Record encounters for non-admin event group join/decline interactions."""
    if _is_admin_uid(actor_id) or source not in {"call_answered", "call_declined"}:
        return
    for peer in peer_ids:
        pid = str(peer or "").strip()
        if not pid or pid == actor_id or _is_admin_uid(pid):
            continue
        canonical_fallback_store.record_encounter(actor_id, pid, event_id=event_id, source=source)
        if source == "call_answered":
            canonical_fallback_store.record_encounter(pid, actor_id, event_id=event_id, source=source)
