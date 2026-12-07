"""Admin config hydration, validation, cross-worker cluster sync, and audit/WS event dispatch."""

from __future__ import annotations

import json
import logging
from typing import Any
from collections.abc import Mapping

from fastapi import HTTPException

from ..cache import redis_client, safe_redis_call
from ..incident_workflow import now_iso
from ..realtime.redis_fanout import WORKER_ID, _publish_sync, is_remote_pubsub_enabled
from ..security_guards import security_telemetry, validate_service_url

_LOGGER = logging.getLogger("commencys.admin.flows")
_BOOL_POLICY_KEYS: tuple[str, ...] = ("dbscan_auto_link", "remote_freeze", "strict_admin_auth")
_LAYA_ALLOWED_HOSTS: tuple[str, ...] = ("127.0.0.1", "localhost", "::1")
ADMIN_FLOWS_REDIS_KEY = "cfg:system_flows"
_FLOWS_CACHE_TTL_S = 300


def _is_remote_redis_active() -> bool:
    if getattr(redis_client, "_force_memory", False) or redis_client.using_fallback:
        return False
    return bool(redis_client.transport and redis_client.transport.is_configured)


def read_shared_flows_snapshot(store: Any | None) -> dict[str, Any] | None:
    """Read highest-precedence persisted flows from Redis cache or backing store."""
    if _is_remote_redis_active():
        raw = safe_redis_call(lambda: redis_client.get(ADMIN_FLOWS_REDIS_KEY), lambda: None)
        if isinstance(raw, str) and raw:
            try:
                parsed = json.loads(raw)
                if isinstance(parsed, Mapping):
                    return dict(parsed)
            except ValueError as exc:
                _LOGGER.debug("Ignored corrupt Redis admin flows payload: %s", type(exc).__name__)
    if store is not None and hasattr(store, "load_admin_config"):
        saved = store.load_admin_config()
        if isinstance(saved, Mapping):
            return dict(saved)
    return None


def publish_shared_flows_update(flows: Mapping[str, Any]) -> None:
    """Mirror updated flows to Redis shared cache and notify peer workers via Pub/Sub."""
    if _is_remote_redis_active():
        safe_redis_call(
            lambda: redis_client.set(
                ADMIN_FLOWS_REDIS_KEY, json.dumps(dict(flows), separators=(",", ":")), ex=_FLOWS_CACHE_TTL_S
            ),
            lambda: None,
        )
    if is_remote_pubsub_enabled():
        try:
            _publish_sync(
                "commencys:state:sync",
                {"origin": WORKER_ID, "kind": "admin_flows", "version": int(flows.get("version") or 1)},
            )
        except (OSError, TimeoutError, RuntimeError, ValueError) as exc:
            _LOGGER.debug("Admin flows sync publish skipped: %s", type(exc).__name__)


def validate_laya_service_url(raw_url: str, *, extra_hosts: tuple[str, ...] = ()) -> tuple[bool, str | None]:
    """Kebijakan SSRF seragam untuk simpan konfigurasi dan probe Laya (blokir metadata/link-local)."""
    hosts = tuple(dict.fromkeys(h for h in (*_LAYA_ALLOWED_HOSTS, *extra_hosts) if h))
    return validate_service_url(raw_url, allow_private_hosts=True, allowlisted_hosts=hosts)


def hydrate_persisted_flows(base: dict[str, Any], saved: Mapping[str, Any] | None) -> dict[str, Any]:
    """Gabungkan policy tersimpan ke struktur flow baku sambil menjaga skema tetap utuh."""
    if not isinstance(saved, Mapping):
        return base
    saved_policy = saved.get("policy")
    if isinstance(saved_policy, Mapping):
        policy = base["policy"]
        if saved_policy.get("laya_enabled") is not None:
            policy["laya_enabled"] = bool(saved_policy["laya_enabled"])
        if saved_policy.get("laya_timeout_s") is not None:
            try:
                val = float(saved_policy["laya_timeout_s"])
                if 0.5 <= val <= 30.0:
                    policy["laya_timeout_s"] = val
            except (TypeError, ValueError) as exc:
                _LOGGER.debug("Ignored invalid persisted laya_timeout_s=%r: %s", saved_policy["laya_timeout_s"], exc)
        if isinstance(saved_policy.get("laya_base_url"), str):
            ok, _ = validate_laya_service_url(saved_policy["laya_base_url"])
            if ok:
                policy["laya_base_url"] = saved_policy["laya_base_url"].strip()
        for key in _BOOL_POLICY_KEYS:
            if saved_policy.get(key) is not None:
                policy[key] = bool(saved_policy[key])
    try:
        base["version"] = max(1, int(saved.get("version") or 1))
    except (TypeError, ValueError):
        base["version"] = 1
    if saved.get("updated_at"):
        base["updated_at"] = str(saved["updated_at"])
    base["updated_by"] = saved.get("updated_by")
    return base


def apply_flow_updates(
    flows: dict[str, Any],
    laya_probe_state: dict[str, Any],
    updates: Mapping[str, Any],
    *,
    actor_id: str | None = None,
) -> None:
    """Validasi optimistic concurrency (`expected_version`) dan perbarui konfigurasi flow."""
    expected = updates.get("expected_version")
    current_version = int(flows.get("version", 1))
    if expected is not None and int(expected) != current_version:
        raise HTTPException(
            status_code=409,
            detail=f"Konfigurasi admin sudah berubah (versi saat ini {current_version}). Muat ulang sebelum menyimpan.",
        )
    policy = flows["policy"]
    if updates.get("laya_enabled") is not None:
        policy["laya_enabled"] = bool(updates["laya_enabled"])
    if updates.get("laya_base_url") is not None:
        candidate = str(updates["laya_base_url"]).strip()
        ok, reason = validate_laya_service_url(candidate)
        if not ok:
            security_telemetry.inc("ssrf_rejected")
            raise HTTPException(status_code=422, detail=f"Invalid Laya URL: {reason}")
        policy["laya_base_url"] = laya_probe_state["url"] = candidate
    if updates.get("laya_timeout_s") is not None:
        val = float(updates["laya_timeout_s"])
        if not (0.5 <= val <= 30.0):
            raise HTTPException(status_code=422, detail="laya_timeout_s must be within 0.5..30s.")
        policy["laya_timeout_s"] = val
    for key in _BOOL_POLICY_KEYS:
        if updates.get(key) is not None:
            policy[key] = bool(updates[key])
    flows["version"] = current_version + 1
    flows["updated_at"] = now_iso()
    flows["updated_by"] = actor_id


async def emit_admin_control_event(
    rt: Any,
    request: Any,
    admin_actor: Mapping[str, Any],
    *,
    action: str,
    detail: dict[str, Any],
    surface: str,
    ws_frame: dict[str, Any],
) -> None:
    """Catat event audit keamanan admin dan siarkan pembaruan realtime ke semua konsol."""
    from fastapi.concurrency import run_in_threadpool

    from .. import audit as audit_service
    from .. import security, security_guards
    from ..config import get_settings

    def _audit() -> None:
        fp = security_guards.resolve_client_fingerprint(
            request, trusted_proxies=get_settings().resolved_trusted_proxies
        )
        audit_service.record_security_event(
            actor=security.actor_audit_ref(admin_actor),
            action=action,
            detail=detail,
            ip=fp["ip"],
            fingerprint=fp["fingerprint"],
            surface=surface,
        )

    await run_in_threadpool(_audit)
    await rt.broadcaster.send(ws_frame)
