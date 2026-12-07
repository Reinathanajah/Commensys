"""Konstruktor graf topologi nyata User <-> Incident <-> Volunteer <-> Laya <-> Security Gateway."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping, Sequence

from backend.app import auth_service, presence_service
from backend.app.presence import coordinates
from ..incident_workflow import now_iso
from ..security_guards import security_telemetry
from .flows_state import admin_control


def _append_infra_nodes(
    nodes: list[dict[str, Any]], edges: list[dict[str, str]], flows: Mapping[str, Any], laya: Mapping[str, Any]
) -> None:
    policy = flows["policy"]
    nodes.append(
        {
            "id": "gateway:admin",
            "kind": "gateway",
            "label": f"Admin Gateway ({policy['loopback_host']}:{policy['loopback_port']})",
            "status": "frozen" if policy["remote_freeze"] else "active",
            "meta": {"strict_admin_auth": policy["strict_admin_auth"], "security": security_telemetry.snapshot()},
        }
    )
    nodes.append(
        {
            "id": "model:laya",
            "kind": "laya_model",
            "label": "Laya AI Triage Model",
            "status": "connected" if laya["reachable"] else "offline",
            "meta": dict(laya),
        }
    )
    edges.append({"from": "gateway:admin", "to": "model:laya", "relation": "CONTROLS_LAYA"})


def _append_user_nodes(
    nodes: list[dict[str, Any]],
    edges: list[dict[str, str]],
    registered_users: Sequence[Mapping[str, Any]],
    active_users: Sequence[Mapping[str, Any]],
) -> set[str]:
    known_user_ids: set[str] = set()
    active_by_id = {u["user_id"]: u for u in active_users}
    for u in registered_users:
        uid = str(u["id"])
        known_user_ids.add(uid)
        presence = active_by_id.get(uid)
        role = u["role"]
        node_id = f"user:{uid}"
        nodes.append(
            {
                "id": node_id,
                "kind": f"user_{role}",
                "label": f"{u['username']} ({role})",
                "status": "online" if presence else "offline",
                "meta": {
                    "username": u["username"],
                    "role": role,
                    "latitude": presence.get("latitude") if presence else None,
                    "longitude": presence.get("longitude") if presence else None,
                    "location_precision": presence.get("location_precision") if presence else None,
                },
            }
        )
        edges.append({"from": node_id, "to": "gateway:admin", "relation": "AUTHENTICATED_TO"})
    return known_user_ids


def _append_incident_nodes(
    nodes: list[dict[str, Any]],
    edges: list[dict[str, str]],
    store: Mapping[str, Mapping[str, Any]],
    known_user_ids: set[str],
    actor: Mapping[str, Any],
) -> None:
    cluster_ids_seen: set[str] = set()
    for ticket_id, raw_ticket in store.items():
        presented = coordinates.present(raw_ticket, actor)
        inc_node_id = f"incident:{ticket_id}"
        nodes.append(
            {
                "id": inc_node_id,
                "kind": "incident",
                "label": f"{raw_ticket.get('title') or ticket_id} ({raw_ticket.get('urgency', 'P3')})",
                "status": str(raw_ticket.get("status") or "acknowledged"),
                "meta": {
                    "id": ticket_id,
                    "category": raw_ticket.get("category"),
                    "ai_category": raw_ticket.get("ai_category"),
                    "cluster_id": raw_ticket.get("cluster_id"),
                    "latitude": presented.get("latitude") or presented.get("approx_latitude"),
                    "longitude": presented.get("longitude") or presented.get("approx_longitude"),
                },
            }
        )
        reporter_ref = str(raw_ticket.get("reporter_ref") or "")
        if reporter_ref in known_user_ids:
            edges.append({"from": f"user:{reporter_ref}", "to": inc_node_id, "relation": "SUBMITTED"})
        edges.append({"from": inc_node_id, "to": "model:laya", "relation": "TRIAGED_BY_LAYA"})
        offered_refs = list(raw_ticket.get("offered_to_list") or ())
        if raw_ticket.get("offered_to"):
            offered_refs.append(str(raw_ticket["offered_to"]))
        for offered_ref in dict.fromkeys(str(v) for v in offered_refs if v):
            if offered_ref in known_user_ids:
                edges.append({"from": inc_node_id, "to": f"user:{offered_ref}", "relation": "OFFERED_TO"})
        accepted_refs = list(raw_ticket.get("accepted_volunteer_ids") or ())
        if raw_ticket.get("accepted_by"):
            accepted_refs.append(str(raw_ticket["accepted_by"]))
        for accepted_ref in dict.fromkeys(str(v) for v in accepted_refs if v):
            if accepted_ref in known_user_ids:
                edges.append({"from": inc_node_id, "to": f"user:{accepted_ref}", "relation": "ACCEPTED_BY"})
        cluster_id = raw_ticket.get("cluster_id")
        if cluster_id:
            cls_node_id = f"cluster:{cluster_id}"
            if cluster_id not in cluster_ids_seen:
                cluster_ids_seen.add(cluster_id)
                nodes.append(
                    {
                        "id": cls_node_id,
                        "kind": "cluster",
                        "label": f"Cluster {cluster_id}",
                        "status": "active",
                        "meta": {"cluster_id": cluster_id},
                    }
                )
            edges.append({"from": inc_node_id, "to": cls_node_id, "relation": "CLUSTERED_IN"})


def build_live_topology_graph(
    *, store: Mapping[str, Mapping[str, Any]], audit_count: int, actor: Mapping[str, Any]
) -> dict[str, Any]:
    """Menghasilkan snapshot graf topologi keamanan & insiden live."""
    flows = admin_control.get_flows()
    laya = admin_control.get_laya_status()
    active_users = presence_service.presence_service.list_active_users(viewer=actor)
    registered_users = auth_service.auth_service.list_public_users()
    nodes: list[dict[str, Any]] = []
    edges: list[dict[str, str]] = []
    _append_infra_nodes(nodes, edges, flows, laya)
    known_user_ids = _append_user_nodes(nodes, edges, registered_users, active_users)
    _append_incident_nodes(nodes, edges, store, known_user_ids, actor)
    return {
        "generated_at": now_iso(),
        "summary": {
            "total_nodes": len(nodes),
            "total_edges": len(edges),
            "online_users": len(active_users),
            "registered_users": len(registered_users),
            "incidents": len(store),
            "audit_events": audit_count,
        },
        "nodes": nodes,
        "edges": edges,
        "flows": flows,
    }
