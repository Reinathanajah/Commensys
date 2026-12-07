"""Non-blocking background AI triage enrichment runner."""

from __future__ import annotations

import logging
from typing import Any
from collections.abc import Awaitable, Callable

from fastapi import HTTPException
import httpx

from backend.app.config import get_settings
from backend.app.incident_workflow import apply_classification, audit_entry, record_pipeline_stage
from backend.app.matching import dispatch_auto_survey_offers_for_ticket
from backend.app.media.media_enrichment import enrich_ticket_media_context
from backend.app.persistence.storage import StateStorageError
from backend.app.routing.geocoder import reverse_geocode_indonesia
from backend.app.runtime.observability import measure_triage
from backend.app.triage.ai_pipeline import HEURISTIC_MODEL_VERSION, classify
from backend.app.triage.cluster_linker import link_related_ticket
from backend.app.triage.laya_normalizer import build_local_advice
from backend.app.workflow import commit_guard, lifecycle_events, ticket_locks

_LOGGER = logging.getLogger("commencys.enrich_runner")
_AI_FRAME_FIELDS = (
    "ai_category",
    "ai_confidence",
    "ai_suggested_urgency",
    "ai_urgency_conf",
    "ai_rationale",
    "ai_model_version",
    "ai_provider",
    "triage_status",
    "laya_advice",
    "needs_review",
    "urgency",
    "urgency_source",
    "voice_transcript",
    "media_context_summary",
    "location_name",
)


async def emit_ai_frame(broadcaster: Any, ticket: dict[str, Any]) -> None:
    await broadcaster.send(
        lifecycle_events.build_lifecycle_frame(
            "incident.ai_updated",
            ticket,
            stage="triaged",
            extra={field: ticket.get(field) for field in _AI_FRAME_FIELDS},
        )
    )


async def _link_ticket_cluster(
    ticket_id: str,
    *,
    store: dict[str, dict[str, Any]],
    commit_fn: Callable[..., Awaitable[None]],
    record_fn: Callable[[dict[str, Any]], dict[str, Any]],
    broadcaster: Any,
    cluster_fn: Callable[..., Awaitable[Any]] | None,
) -> None:
    kwargs: dict[str, Any] = {
        "store": store,
        "commit_fn": commit_fn,
        "record_fn": record_fn,
        "broadcaster": broadcaster,
    }
    if cluster_fn is not None:
        kwargs["cluster_fn"] = cluster_fn
    await link_related_ticket(ticket_id, **kwargs)


async def enrich_ticket(
    ticket_id: str,
    *,
    store: dict[str, dict[str, Any]],
    commit_fn: Callable[..., Awaitable[None]],
    record_fn: Callable[[dict[str, Any]], dict[str, Any]],
    broadcaster: Any,
    classify_fn: Callable[..., Awaitable[Any]] = classify,
    cluster_fn: Callable[..., Awaitable[Any]] | None = None,
) -> None:
    ticket = store.get(ticket_id)
    if ticket is None:
        return
    revision = ticket.get("_revision", 0)
    cfg = get_settings()
    media_ctx = await enrich_ticket_media_context(
        ticket,
        stt_url=cfg.stt_base_url,
        stt_timeout_s=cfg.stt_timeout_s,
        stt_api_key=cfg.stt_api_key.get_secret_value(),
    )
    snapshot = {**ticket, **{k: v for k, v in media_ctx.items() if v is not None}}
    geo_res = None
    if (
        not ticket.get("address_verified")
        and ticket.get("latitude") is not None
        and ticket.get("longitude") is not None
    ):
        try:
            geo_res = await reverse_geocode_indonesia(float(ticket["latitude"]), float(ticket["longitude"]))
            if geo_res.get("formatted"):
                snapshot["location_name"] = geo_res["formatted"]
        except (httpx.HTTPError, OSError, TimeoutError, RuntimeError, ValueError) as exc:
            _LOGGER.warning("Reverse geocode skipped for %s: %s", ticket_id, type(exc).__name__)
            geo_res = None
    try:
        classified = await measure_triage(classify_fn, snapshot)
        for k in ("voice_transcript", "media_context_summary"):
            if snapshot.get(k) is not None and k not in classified:
                classified[k] = snapshot[k]
    except (httpx.HTTPError, OSError, TimeoutError, RuntimeError, ValueError, TypeError) as exc:
        err_reason = f"classify_exception:{type(exc).__name__}"
        _LOGGER.warning("AI classify failed for %s (%s); applying local fallback", ticket_id, type(exc).__name__)
        async with ticket_locks.lock_for(ticket_id):
            if ticket.get("_revision", 0) != revision and (
                ticket.get("triage_status") != "pending" or bool(ticket.get("deduplicated_into"))
            ):
                return
            snapshots = commit_guard.snapshot_tickets([ticket])
            fallback_patch = {
                **{
                    k: snapshot[k] for k in ("voice_transcript", "media_context_summary") if snapshot.get(k) is not None
                },
                "triage_status": "fallback",
                "ai_provider": "local_heuristic_fallback",
                "needs_review": True,
                "laya_advice": build_local_advice(
                    snapshot,
                    model_version=HEURISTIC_MODEL_VERSION,
                    provider="local_heuristic_fallback",
                    rationale="**Fallback Heuristik**: triase dialihkan ke peninjauan manual operator.",
                    fallback_reason=err_reason,
                ),
            }
            applied = apply_classification(ticket, fallback_patch)
            if geo_res and geo_res.get("formatted"):
                ticket["location_name"], ticket["address_verified"] = geo_res["formatted"], True
            entry = audit_entry(
                ticket_id,
                "system:triage",
                "ai_classify",
                detail={
                    "applied": False,
                    "error": type(exc).__name__,
                    "provider": "local_heuristic_fallback",
                    "fallback_reason": err_reason,
                    **applied,
                },
                model_version=HEURISTIC_MODEL_VERSION,
            )
            try:
                await commit_guard.commit_with_rollback(
                    commit_fn=commit_fn, record_fn=record_fn, ticket=ticket, entry=entry, snapshots=snapshots
                )
            except (HTTPException, StateStorageError, RuntimeError, OSError, ValueError) as commit_exc:
                _LOGGER.warning("Fallback triage persist aborted for %s: %s", ticket_id, type(commit_exc).__name__)
                return
        await emit_ai_frame(broadcaster, ticket)
        await _link_ticket_cluster(
            ticket_id,
            store=store,
            commit_fn=commit_fn,
            record_fn=record_fn,
            broadcaster=broadcaster,
            cluster_fn=cluster_fn,
        )
        if not cfg.hitl_block_offer_while_pending:
            await dispatch_auto_survey_offers_for_ticket(
                ticket_id, store=store, commit_fn=commit_fn, record_fn=record_fn, broadcaster=broadcaster
            )
        return

    async with ticket_locks.lock_for(ticket_id):
        if ticket.get("_revision", 0) != revision and (
            ticket.get("triage_status") != "pending" or bool(ticket.get("deduplicated_into"))
        ):
            record_fn(
                audit_entry(
                    ticket_id,
                    "system:triage",
                    "ai_classify",
                    detail={
                        "applied": False,
                        "reason": "superseded_by_concurrent_change",
                        "provider": classified.get("ai_provider"),
                        "fallback_reason": (classified.get("laya_advice") or {}).get("fallback_reason"),
                    },
                    model_version=HEURISTIC_MODEL_VERSION,
                )
            )
            return
        snapshots = commit_guard.snapshot_tickets([ticket])
        applied = apply_classification(ticket, classified)
        if geo_res and geo_res.get("formatted"):
            ticket["location_name"], ticket["address_verified"] = geo_res["formatted"], True
        record_pipeline_stage(ticket, "triaged", actor_ref="system:triage")
        model_version = str(classified.get("ai_model_version") or HEURISTIC_MODEL_VERSION)
        detail = {
            "applied": True,
            "provider": ticket.get("ai_provider"),
            "fallback_reason": (ticket.get("laya_advice") or {}).get("fallback_reason"),
            **applied,
        }
        entry = audit_entry(ticket_id, "system:triage", "ai_classify", detail=detail, model_version=model_version)
        try:
            await commit_guard.commit_with_rollback(
                commit_fn=commit_fn, record_fn=record_fn, ticket=ticket, entry=entry, snapshots=snapshots
            )
        except (HTTPException, StateStorageError, RuntimeError, OSError, ValueError) as exc:
            _LOGGER.warning("AI triage persist aborted for %s: %s", ticket_id, type(exc).__name__)
            return
    await emit_ai_frame(broadcaster, ticket)
    await _link_ticket_cluster(
        ticket_id, store=store, commit_fn=commit_fn, record_fn=record_fn, broadcaster=broadcaster, cluster_fn=cluster_fn
    )
    if not cfg.hitl_block_offer_while_pending:
        await dispatch_auto_survey_offers_for_ticket(
            ticket_id, store=store, commit_fn=commit_fn, record_fn=record_fn, broadcaster=broadcaster
        )
