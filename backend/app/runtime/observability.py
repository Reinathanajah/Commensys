"""Metrics registry, Prometheus text exposition, X-Request-ID propagation, & redacted access logs."""

from __future__ import annotations

import json
import logging
import re
import threading
import time
from typing import Any
from collections.abc import Awaitable, Callable, Mapping
from uuid import uuid4

from fastapi import Request, Response

from ..cache import redis_client
from ..incident_workflow import STATUS_CANCELLED, STATUS_RESOLVED
from ..security_guard.ephemeral_tokens import redact_url_tokens
from .lifespan_worker import get_loop_lag_snapshot

HTTP_BUCKETS = (0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0, 10.0)
TRIAGE_BUCKETS = (0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0, 10.0, 20.0)
_HTTP_LOGGER = logging.getLogger("commencys.http.access")
_VALID_REQ_ID_RE = re.compile(r"^[A-Za-z0-9._-]{1,64}$")
_DYNAMIC_SEG_RE = re.compile(r"(?:/)(?:inc-[A-Za-z0-9_-]+|usr_[A-Za-z0-9_-]+|[0-9a-f]{12,64}|[0-9]{4,})(?=/|$)")


def _normalize_path_group(path: str) -> str:
    return _DYNAMIC_SEG_RE.sub("/{id}", path.split("?", 1)[0] or "/")[:96]


def _esc_label(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "")


def _sample_pool_stats(database: Any, state_store: Any) -> tuple[int, int]:
    for obj in (database, state_store):
        pool = getattr(obj, "_pool", None)
        if pool is not None and hasattr(pool, "get_stats"):
            try:
                stats = pool.get_stats() or {}
                in_use = int(stats.get("pool_size", 0)) - int(stats.get("pool_available", 0))
                waiting = int(stats.get("requests_waiting", 0))
                return max(0, in_use), max(0, waiting)
            except (TypeError, ValueError, RuntimeError):
                return 0, 0
    return 0, 0


def format_prometheus_text(
    snap: Mapping[str, Any],
    *,
    broadcaster: Any,
    state_store: Any,
    database: Any,
    store_map: Mapping[str, Any] | None,
) -> str:
    """Render Prometheus metrics without performing blocking DB or Redis I/O."""
    from .. import media_service

    ws_active = (
        broadcaster.active_connection_count()
        if broadcaster is not None and hasattr(broadcaster, "active_connection_count")
        else 0
    )
    pool_in_use, pool_waiting = _sample_pool_stats(database, state_store)
    fallback_active = 1 if getattr(redis_client, "using_fallback", False) else 0
    backlog = sum(
        1
        for t in list((store_map or {}).values())
        if isinstance(t, Mapping)
        and t.get("triage_status") == "pending"
        and not t.get("deduplicated_into")
        and t.get("status") not in {STATUS_RESOLVED, STATUS_CANCELLED}
    )
    r2_failures = int(media_service.get_media_blob_metrics().get("write_failures") or 0)
    lag_ms = float(get_loop_lag_snapshot()["current_ms"])

    lines = [
        "# TYPE commencys_http_requests_total counter",
        *(
            f'commencys_http_requests_total{{method="{_esc_label(m)}",path="{_esc_label(p)}",status="{s}"}} {c}'
            for (m, p, s), c in sorted(snap["http_count"].items())
        ),
        "# TYPE commencys_http_request_duration_seconds histogram",
    ]
    for (m, p), b in sorted(snap["http_hist"].items()):
        lm, lp = _esc_label(m), _esc_label(p)
        lines.extend(
            f'commencys_http_request_duration_seconds_bucket{{method="{lm}",path="{lp}",le="{bnd}"}} {b[i]}'
            for i, bnd in enumerate(HTTP_BUCKETS)
        )
        lines.extend(
            [
                f'commencys_http_request_duration_seconds_bucket{{method="{lm}",path="{lp}",le="+Inf"}} {b[-1]}',
                f'commencys_http_request_duration_seconds_sum{{method="{lm}",path="{lp}"}} {snap["http_sum"].get((m, p), 0.0):.6f}',
                f'commencys_http_request_duration_seconds_count{{method="{lm}",path="{lp}"}} {b[-1]}',
            ]
        )
    lines.extend(
        [
            "# TYPE commencys_ws_active_connections gauge",
            f"commencys_ws_active_connections {ws_active}",
            "# TYPE commencys_ws_deliveries_failed_total counter",
            f"commencys_ws_deliveries_failed_total {snap['ws_failures']}",
            "# TYPE commencys_db_pool_in_use gauge",
            f"commencys_db_pool_in_use {pool_in_use}",
            "# TYPE commencys_db_pool_waiting gauge",
            f"commencys_db_pool_waiting {pool_waiting}",
            "# TYPE commencys_redis_fallback_active gauge",
            f"commencys_redis_fallback_active {fallback_active}",
            "# TYPE commencys_sweeper_pending_backlog gauge",
            f"commencys_sweeper_pending_backlog {backlog}",
            "# TYPE commencys_r2_write_failures_total counter",
            f"commencys_r2_write_failures_total {r2_failures}",
            "# TYPE commencys_event_loop_lag_ms gauge",
            f"commencys_event_loop_lag_ms {lag_ms:.3f}",
            "# TYPE commencys_laya_triage_duration_seconds histogram",
            *(
                f'commencys_laya_triage_duration_seconds_bucket{{le="{bnd}"}} {snap["triage_hist"][i]}'
                for i, bnd in enumerate(TRIAGE_BUCKETS)
            ),
            f'commencys_laya_triage_duration_seconds_bucket{{le="+Inf"}} {snap["triage_hist"][-1]}',
            f"commencys_laya_triage_duration_seconds_sum {snap['triage_sum']:.6f}",
            f"commencys_laya_triage_duration_seconds_count {snap['triage_count']}",
        ]
    )
    return "\n".join(lines) + "\n"


class ObservabilityMetrics:
    """Thread-safe in-process metrics collector with bounded label cardinality."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self.reset()

    def reset(self) -> None:
        with self._lock:
            self._http_count: dict[tuple[str, str, str], int] = {}
            self._http_sum: dict[tuple[str, str], float] = {}
            self._http_hist: dict[tuple[str, str], list[int]] = {}
            self._ws_failures = 0
            self._triage_hist = [0] * (len(TRIAGE_BUCKETS) + 1)
            self._triage_sum = 0.0
            self._triage_count = 0

    def observe_http(self, method: str, path: str, status_code: int, duration_s: float) -> None:
        m, pg, st = method.upper(), _normalize_path_group(path), str(int(status_code))
        lat = max(0.0, float(duration_s))
        with self._lock:
            self._http_count[(m, pg, st)] = self._http_count.get((m, pg, st), 0) + 1
            hk = (m, pg)
            buckets = self._http_hist.setdefault(hk, [0] * (len(HTTP_BUCKETS) + 1))
            for idx, bound in enumerate(HTTP_BUCKETS):
                if lat <= bound:
                    buckets[idx] += 1
            buckets[-1] += 1
            self._http_sum[hk] = self._http_sum.get(hk, 0.0) + lat

    def inc_ws_delivery_failed(self) -> None:
        with self._lock:
            self._ws_failures += 1

    def observe_laya_triage(self, duration_s: float) -> None:
        lat = max(0.0, float(duration_s))
        with self._lock:
            for idx, bound in enumerate(TRIAGE_BUCKETS):
                if lat <= bound:
                    self._triage_hist[idx] += 1
            self._triage_hist[-1] += 1
            self._triage_sum += lat
            self._triage_count += 1

    def snapshot_raw(self) -> dict[str, Any]:
        with self._lock:
            return {
                "http_count": dict(self._http_count),
                "http_sum": dict(self._http_sum),
                "http_hist": {k: list(v) for k, v in self._http_hist.items()},
                "ws_failures": self._ws_failures,
                "triage_hist": list(self._triage_hist),
                "triage_sum": self._triage_sum,
                "triage_count": self._triage_count,
            }


metrics_registry = ObservabilityMetrics()


def render_prometheus_metrics(
    *, broadcaster: Any, state_store: Any, database: Any, store_map: Mapping[str, Any] | None
) -> str:
    return format_prometheus_text(
        metrics_registry.snapshot_raw(),
        broadcaster=broadcaster,
        state_store=state_store,
        database=database,
        store_map=store_map,
    )


async def measure_triage(fn: Callable[..., Awaitable[Any]], *args: Any, **kwargs: Any) -> Any:
    """Measure async AI triage call duration and record histogram metric."""
    started = time.perf_counter()
    try:
        return await fn(*args, **kwargs)
    finally:
        metrics_registry.observe_laya_triage(time.perf_counter() - started)


def resolve_request_id(request: Request) -> str:
    inbound = (request.headers.get("x-request-id") or "").strip()
    return inbound if _VALID_REQ_ID_RE.fullmatch(inbound) else uuid4().hex


async def run_http_observability(request: Request, call_next: Callable[[Request], Awaitable[Response]]) -> Response:
    req_id = resolve_request_id(request)
    request.state.request_id = req_id
    started, status_code = time.perf_counter(), 500
    try:
        response = await call_next(request)
        status_code = response.status_code
        response.headers["X-Request-ID"] = req_id
        return response
    finally:
        elapsed = time.perf_counter() - started
        metrics_registry.observe_http(request.method, request.url.path, status_code, elapsed)
        if _HTTP_LOGGER.isEnabledFor(logging.INFO):
            target = request.url.path + (f"?{request.url.query}" if request.url.query else "")
            payload = {
                "request_id": req_id,
                "method": request.method,
                "target": redact_url_tokens(target),
                "status": status_code,
                "duration_ms": round(elapsed * 1000.0, 2),
            }
            _HTTP_LOGGER.info(json.dumps(payload, separators=(",", ":")))
