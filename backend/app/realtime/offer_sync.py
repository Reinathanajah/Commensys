"""Multi-volunteer offer synchronization & in-app assignment delivery recording."""

from __future__ import annotations

from collections.abc import Iterable, Mapping, MutableMapping, Sequence
from datetime import datetime, UTC
from typing import Any
import uuid

from ..incident_workflow import STATUS_ACCEPTED, STATUS_BROADCAST, STATUS_RESOLVED

CHANNEL_IN_APP = "in_app"
DELIVERY_DELIVERED = "delivered"
DELIVERY_NO_RECIPIENT = "no_recipient"


def _now_iso() -> str:
    return datetime.now(UTC).isoformat()


def _latest_offer(incident: Mapping[str, Any]) -> Mapping[str, Any] | None:
    offers = incident.get("offers") or []
    return offers[-1] if offers else None


async def select_recipients(
    incident: Mapping[str, Any],
    *,
    target_refs: Sequence[str] | None = None,
) -> Sequence[Mapping[str, Any]]:
    refs: list[str] = []
    for ref in target_refs or incident.get("offered_to_list") or []:
        val = str(ref or "").strip()
        if val and val not in refs:
            refs.append(val)
    if not refs and incident.get("offered_to"):
        refs.append(str(incident["offered_to"]))
    if not refs:
        return []
    return [{"volunteer_ref": ref, "channel": CHANNEL_IN_APP} for ref in refs]


async def publish_assignment(
    incident: Mapping[str, Any],
    recipients: Sequence[Mapping[str, Any]],
    *,
    offer_ids_by_ref: Mapping[str, str] | None = None,
) -> dict[str, Any]:
    incident_id = incident.get("id")
    offer = _latest_offer(incident)
    fallback_offer_id = offer.get("id") if offer else None
    attempted_at = _now_iso()
    if not recipients or (not fallback_offer_id and not offer_ids_by_ref):
        return {
            "channel": CHANNEL_IN_APP,
            "status": DELIVERY_NO_RECIPIENT,
            "attempted": 0,
            "delivered": 0,
            "deliveries": [],
        }
    deliveries = []
    for recipient in recipients:
        ref = str(recipient.get("volunteer_ref") or "")
        matched_offer_id = (offer_ids_by_ref or {}).get(ref) or fallback_offer_id
        if not matched_offer_id:
            continue
        deliveries.append(
            {
                "id": uuid.uuid4().hex,
                "offer_id": matched_offer_id,
                "channel": CHANNEL_IN_APP,
                "status": DELIVERY_DELIVERED,
                "attempted_at": attempted_at,
                "delivered_at": attempted_at,
            }
        )
    return {
        "channel": CHANNEL_IN_APP,
        "status": DELIVERY_DELIVERED,
        "incident_id": incident_id,
        "attempted": len(recipients),
        "delivered": len(deliveries),
        "deliveries": deliveries,
    }


def _dedupe(items: Iterable[Any]) -> list[str]:
    out: list[str] = []
    for item in items:
        val = str(item or "").strip()
        if val and val not in out:
            out.append(val)
    return out


def accepted_volunteer_ids(ticket: Mapping[str, Any]) -> list[str]:
    raw = list(ticket.get("accepted_volunteer_ids") or ())
    if ticket.get("accepted_by"):
        raw.insert(0, ticket["accepted_by"])
    return _dedupe(raw)


def offered_volunteer_ids(ticket: Mapping[str, Any]) -> list[str]:
    raw = list(ticket.get("offered_to_list") or ())
    for offer in ticket.get("offers") or ():
        if offer.get("status") == "offered" and offer.get("volunteer_ref"):
            raw.append(offer["volunteer_ref"])
    if ticket.get("offered_to"):
        raw.append(ticket["offered_to"])
    return _dedupe(raw)


def sync_offer_on_accept(
    ticket: MutableMapping[str, Any],
    actor_ref: str,
    responded_at: str,
    note: str | None = None,
) -> None:
    """Mark matching offer accepted for actor_ref without superseding other open offers."""
    for offer in ticket.get("offers") or []:
        if offer.get("status") != "offered":
            continue
        if offer.get("volunteer_ref") in {actor_ref, None, ""}:
            offer["status"] = "accepted"
            offer["responded_at"] = responded_at
            if note is not None:
                offer["response_note"] = note
    accepted_ids = accepted_volunteer_ids(ticket)
    if actor_ref not in accepted_ids:
        accepted_ids.append(actor_ref)
    ticket["accepted_volunteer_ids"] = accepted_ids
    if not ticket.get("accepted_by"):
        ticket["accepted_by"] = actor_ref
    rejected_by = ticket.get("rejected_by")
    if isinstance(rejected_by, list) and actor_ref in rejected_by:
        ticket["rejected_by"] = [r for r in rejected_by if r != actor_ref]


def sync_offer_on_reject(
    ticket: MutableMapping[str, Any],
    actor_ref: str,
    responded_at: str,
    note: str | None = None,
) -> None:
    """Record rejection, close matching offer, and recompute remaining targeted offers."""
    for offer in ticket.get("offers") or []:
        if offer.get("status") != "offered":
            continue
        if offer.get("volunteer_ref") in {actor_ref, None, ""}:
            offer["status"] = "rejected"
            offer["responded_at"] = responded_at
            if note is not None:
                offer["response_note"] = note
    rejected_by = ticket.setdefault("rejected_by", [])
    if actor_ref not in rejected_by:
        rejected_by.append(actor_ref)
    remaining = [v for v in offered_volunteer_ids(ticket) if v != actor_ref]
    ticket["offered_to_list"] = remaining
    ticket["offered_to"] = remaining[-1] if remaining else None


def sync_offer_on_abandon(
    ticket: MutableMapping[str, Any],
    actor_ref: str,
    responded_at: str,
    note: str | None = None,
) -> None:
    """Release actor_ref from accepted responders while keeping the task open to others."""
    for offer in ticket.get("offers") or []:
        if offer.get("volunteer_ref") == actor_ref and offer.get("status") == "accepted":
            offer["status"] = "rejected"
            offer["responded_at"] = responded_at
            if note is not None:
                offer["response_note"] = note
    remaining = [v for v in accepted_volunteer_ids(ticket) if v != actor_ref]
    ticket["accepted_volunteer_ids"] = remaining
    ticket["accepted_by"] = remaining[0] if remaining else None
    if not remaining and ticket.get("status") == STATUS_ACCEPTED:
        ticket["status"] = STATUS_BROADCAST


def revoke_volunteers_on_terminal_event(
    ticket: MutableMapping[str, Any],
    acted_at: str,
    *,
    outcome: str,
    note: str | None = None,
) -> tuple[list[str], list[str]]:
    """Detach all accepted & offered volunteers when an event is cancelled or resolved."""
    accepted_ids = accepted_volunteer_ids(ticket)
    offered_ids = offered_volunteer_ids(ticket)
    all_revoked = _dedupe([*accepted_ids, *offered_ids])
    if outcome == STATUS_RESOLVED:
        ticket["completed_volunteer_ids"] = _dedupe([*(ticket.get("completed_volunteer_ids") or ()), *accepted_ids])
    else:
        ticket["completed_volunteer_ids"] = []
    statuses_to_revoke = {"offered"} if outcome == STATUS_RESOLVED else {"offered", "accepted"}
    for offer in ticket.get("offers") or []:
        if offer.get("status") in statuses_to_revoke:
            offer["status"] = "revoked"
            offer["responded_at"] = acted_at
            if note:
                offer["response_note"] = note
    ticket["accepted_by"] = None
    ticket["accepted_volunteer_ids"] = []
    ticket["offered_to"] = None
    ticket["offered_to_list"] = []
    ticket["responder_name"] = None
    return accepted_ids, all_revoked
