"""Modular incident, volunteer, resolution, and realtime entry routers."""

from .intake_router import (
    create_incident,
    get_incident,
    get_incident_pipeline,
    list_incidents,
    list_recommended_incidents,
    router as intake_router,
    send_sos,
)
from .lifecycle_ops import mark_broadcast, promote_pending_acknowledged
from ..ops.health_router import alerts, dynamic_cad_entry
from .resolution_router import (
    cancel_incident,
    correct,
    eta,
    resolve_incident,
    review_queue,
    router as resolution_router,
    split_cluster,
)
from .volunteer_router import (
    abandon_assignment,
    accept_assignment,
    claim_assignment,
    offer_assignment,
    reject_assignment,
    router as volunteer_router,
    volunteer_tasks,
)

__all__ = [
    "abandon_assignment",
    "accept_assignment",
    "alerts",
    "cancel_incident",
    "claim_assignment",
    "correct",
    "create_incident",
    "dynamic_cad_entry",
    "eta",
    "get_incident",
    "get_incident_pipeline",
    "intake_router",
    "list_incidents",
    "list_recommended_incidents",
    "mark_broadcast",
    "offer_assignment",
    "promote_pending_acknowledged",
    "reject_assignment",
    "resolve_incident",
    "resolution_router",
    "review_queue",
    "send_sos",
    "split_cluster",
    "volunteer_router",
    "volunteer_tasks",
]
