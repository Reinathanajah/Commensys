"""State kebijakan flows, probe Laya anti-SSRF, dan telemetri Admin Control (Bagian 8)."""

from __future__ import annotations

import json
import threading
import time
from typing import Any
from collections.abc import Mapping
from urllib.parse import urlsplit

from fastapi import HTTPException

from ..config import get_settings
from ..incident_workflow import now_iso
from ..security_guards import security_telemetry
from ..triage.laya_systemone_schema import canonicalize_laya_base_url
from ..triage.laya_transport import http_probe_health, http_warmup_laya
from .flows_persistence import (
    apply_flow_updates,
    hydrate_persisted_flows,
    publish_shared_flows_update,
    read_shared_flows_snapshot,
    validate_laya_service_url,
)


def default_flows() -> dict[str, Any]:
    """Membangun definisi graf flow default ala Node-RED untuk Commencys."""
    settings = get_settings()
    return {
        "schema": "commensys-nodered-flows-v1",
        "version": 1,
        "updated_by": None,
        "updated_at": now_iso(),
        "policy": {
            "laya_enabled": True,
            "laya_base_url": canonicalize_laya_base_url(settings.laya_base_url),
            "laya_timeout_s": settings.laya_timeout_s,
            "dbscan_auto_link": True,
            "strict_admin_auth": settings.strict_admin_auth,
            "remote_freeze": False,
            "loopback_host": settings.admin_loopback_host,
            "loopback_port": settings.admin_loopback_port,
        },
        "nodes": [
            {
                "id": "node-admin-gateway",
                "type": "security-gateway",
                "label": "Admin Loopback & Commensys Security Gateway",
                "status": "active",
                "wires": ["node-laya-triage", "node-audit-ledger", "node-volunteer-dispatch"],
            },
            {
                "id": "node-mobile-ingress",
                "type": "ingress-api",
                "label": "Mobile SOS, Form & Media Ingress",
                "status": "active",
                "wires": ["node-laya-triage", "node-dbscan-cluster", "node-audit-ledger"],
            },
            {
                "id": "node-laya-triage",
                "type": "laya-ai",
                "label": "Model Laya Private Triage (HITL)",
                "status": "configured",
                "wires": ["node-admin-gateway", "node-audit-ledger"],
            },
            {
                "id": "node-dbscan-cluster",
                "type": "dbscan-cluster",
                "label": "Spatio-Temporal DBSCAN Cluster Engine",
                "status": "active",
                "wires": ["node-admin-gateway"],
            },
            {
                "id": "node-volunteer-dispatch",
                "type": "volunteer-dispatch",
                "label": "Volunteer Offer, Presence & OSRM Routing",
                "status": "active",
                "wires": ["node-audit-ledger"],
            },
            {
                "id": "node-audit-ledger",
                "type": "audit-ledger",
                "label": "Tamper-Evident Audit & Security Ledger",
                "status": "active",
                "wires": [],
            },
        ],
    }


def _initial_laya_probe() -> dict[str, Any]:
    return {
        "url": canonicalize_laya_base_url(get_settings().laya_base_url),
        "reachable": False,
        "status_code": None,
        "latency_ms": None,
        "loaded": [],
        "checked_at": None,
        "detail": "Belum diperiksa (jalankan probe eksplisit untuk verifikasi koneksi Laya).",
    }


class AdminControlState:
    """Penyimpanan thread-safe untuk flows, status Laya, dan jejak bundel admin."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._store_ref: Any = None
        self._last_package_download: dict[str, str] | None = None
        self.reset()

    def reset(self) -> None:
        with self._lock:
            self._flows, self._laya_probe_state, self._last_package_download = (
                default_flows(),
                _initial_laya_probe(),
                None,
            )
            self._remote_freeze = bool(self._flows["policy"].get("remote_freeze"))

    def is_remote_freeze_active(self) -> bool:
        return self._remote_freeze

    def get_broadcast_radius_m(self) -> float | None:
        with self._lock:
            pol = self._flows.get("policy", {}).get("broadcast_radius_m")
            return float(pol) if pol is not None else None

    def refresh_from_store(self) -> dict[str, Any]:
        with self._lock:
            store = self._store_ref
        saved = read_shared_flows_snapshot(store)
        with self._lock:
            if saved is not None and int(saved.get("version") or 1) >= int(self._flows.get("version") or 1):
                self._flows = hydrate_persisted_flows(default_flows(), saved)
                self._laya_probe_state["url"] = self._flows["policy"]["laya_base_url"]
                self._remote_freeze = bool(self._flows["policy"].get("remote_freeze"))
            return json.loads(json.dumps(self._flows))

    def bind_store(self, store: Any | None) -> None:
        saved, snap = (read_shared_flows_snapshot(store) if store is not None else None), None
        with self._lock:
            self._store_ref = store
            if saved is not None:
                self._flows = hydrate_persisted_flows(default_flows(), saved)
                self._laya_probe_state["url"] = self._flows["policy"]["laya_base_url"]
            elif store is not None and hasattr(store, "save_admin_config"):
                snap = json.loads(json.dumps(self._flows))
            self._remote_freeze = bool(self._flows["policy"].get("remote_freeze"))
        if snap is not None and store is not None:
            store.save_admin_config(snap)

    def get_flows(self) -> dict[str, Any]:
        with self._lock:
            return json.loads(json.dumps(self._flows))

    def get_policy_value(self, key: str, default: Any = None) -> Any:
        """Read a single scalar policy field without deep-copying the full flow graph."""
        with self._lock:
            policy = self._flows.get("policy")
            return policy.get(key, default) if isinstance(policy, dict) else default

    def update_flows(self, updates: Mapping[str, Any], *, actor_id: str | None = None) -> dict[str, Any]:
        with self._lock:
            apply_flow_updates(self._flows, self._laya_probe_state, updates, actor_id=actor_id)
            self._remote_freeze = bool(self._flows["policy"].get("remote_freeze"))
            snapshot, store = json.loads(json.dumps(self._flows)), self._store_ref
        if store is not None and hasattr(store, "save_admin_config"):
            store.save_admin_config(snapshot)
        publish_shared_flows_update(snapshot)
        return snapshot

    def record_package_download(self, *, username: str, bundle_sha256: str) -> None:
        with self._lock:
            self._last_package_download = {
                "username": username,
                "bundle_sha256": bundle_sha256,
                "downloaded_at": now_iso(),
            }

    def get_laya_status(self) -> dict[str, Any]:
        with self._lock:
            return dict(self._laya_probe_state)

    def probe_laya(self, target_url: str | None = None, *, warmup: bool = False) -> dict[str, Any]:
        with self._lock:
            raw = (
                target_url.strip()
                if target_url
                else str(self._flows["policy"]["laya_base_url"] or "http://127.0.0.1:11434").strip()
            )
            env_laya_host = urlsplit(canonicalize_laya_base_url(get_settings().laya_base_url) or "").hostname
            active_laya_host = urlsplit(str(self._flows["policy"].get("laya_base_url") or "")).hostname
        configured = canonicalize_laya_base_url(raw) or raw
        extra_hosts = tuple(h for h in (env_laya_host, active_laya_host) if h)
        ok, reason = validate_laya_service_url(configured, extra_hosts=extra_hosts)
        if not ok:
            security_telemetry.inc("ssrf_rejected")
            raise HTTPException(status_code=400, detail=f"Unsafe Laya probe URL blocked: {reason}")
        started = time.perf_counter()
        reachable, status_code, detail, loaded = http_probe_health(configured.rstrip("/") + "/health")
        warmed = False
        if warmup and reachable and not loaded:
            warmed = http_warmup_laya(configured, checkpoint=str(get_settings().laya_checkpoint or "").strip())
            if warmed:
                reachable, status_code, detail, loaded = http_probe_health(configured.rstrip("/") + "/health")
        result = {
            "url": configured,
            "reachable": reachable,
            "status_code": status_code,
            "latency_ms": round((time.perf_counter() - started) * 1000, 2),
            "loaded": loaded,
            "model_loaded": bool(loaded),
            "cold": ("cold:" in detail),
            "warmed": warmed,
            "checked_at": now_iso(),
            "detail": detail,
        }
        with self._lock:
            self._laya_probe_state, snapshot, store = result, None, self._store_ref
            for node in self._flows["nodes"]:
                if node["id"] == "node-laya-triage":
                    next_status = "connected" if reachable else "offline"
                    if node.get("status") != next_status:
                        node["status"] = next_status
                        snapshot = json.loads(json.dumps(self._flows))
        if snapshot is not None and store is not None and hasattr(store, "save_admin_config"):
            store.save_admin_config(snapshot)
        return result

    def security_status(self) -> dict[str, Any]:
        settings = get_settings()
        with self._lock:
            flows_copy, last_pkg, laya = (
                json.loads(json.dumps(self._flows)),
                (dict(self._last_package_download) if self._last_package_download else None),
                dict(self._laya_probe_state),
            )
        return {
            "mode": "nodered-loopback-guarded",
            "loopback_host": settings.admin_loopback_host,
            "loopback_port": settings.admin_loopback_port,
            "version": flows_copy.get("version", 1),
            "updated_by": flows_copy.get("updated_by"),
            "updated_at": flows_copy.get("updated_at"),
            "strict_admin_auth": flows_copy["policy"]["strict_admin_auth"],
            "remote_freeze": flows_copy["policy"]["remote_freeze"],
            "laya_enabled": flows_copy["policy"]["laya_enabled"],
            "laya": laya,
            "telemetry": security_telemetry.snapshot(),
            "last_package_download": last_pkg,
        }


admin_control = AdminControlState()
