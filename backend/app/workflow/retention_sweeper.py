"""Unified UU PDP retention sweeper orchestrating media GC, audit archival, and ephemeral table pruning."""

from __future__ import annotations

import logging
import time
from typing import Any

from backend.app import audit as audit_service
from backend.app import media_service

_LOGGER = logging.getLogger("commencys.workflow.retention_sweeper")


def run_pdp_retention_sweep(
    *,
    incidents: list[dict[str, Any]],
    state_store: Any,
    settings: Any,
    audit_log: list[dict[str, Any]] | None = None,
    now_epoch: float | None = None,
) -> dict[str, int]:
    """Run media TTL GC, audit archival, and ephemeral PII table pruning without dropping existing metrics."""
    now = time.time() if now_epoch is None else float(now_epoch)
    media_res = media_service.purge_expired_incident_media(
        incidents,
        media_dir=settings.resolved_media_dir,
        blob_store=state_store,
        retention_hours=settings.media_retention_hours,
        now_epoch=now,
    )
    arch_res = audit_service.archive_expired_audit_logs(
        list(audit_log or ()),
        archive_dir=settings.resolved_audit_archive_dir,
        retention_days=settings.audit_archive_days,
        settings=settings,
    )
    presence_hours = max(1, int(getattr(settings, "presence_retention_hours", 24) or 24))
    presence_cutoff = now - (presence_hours * 3600.0)

    ephemeral_counts = {
        "purged_call_signals": 0,
        "purged_call_locks": 0,
        "purged_stale_presence": 0,
        "purged_sos_idempotency": 0,
    }
    if state_store is not None and hasattr(state_store, "purge_expired_pdp_records"):
        try:
            pruned = state_store.purge_expired_pdp_records(
                now_epoch=now,
                presence_cutoff_epoch=presence_cutoff,
            )
            if isinstance(pruned, dict):
                for key in ephemeral_counts:
                    ephemeral_counts[key] = int(pruned.get(key) or 0)
        except Exception as exc:  # broad-except-boundary: retention sweep must never crash background maintenance loop
            _LOGGER.warning("PDP ephemeral table purge warning: %s", type(exc).__name__)

    return {
        **media_res,
        "archived_audit_logs": int(arch_res["archived_count"]),
        "audit_catalog_batches": int(arch_res["catalog_batches"]),
        **ephemeral_counts,
    }
