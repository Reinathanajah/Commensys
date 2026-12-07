"""Non-blocking dependency health probes for storage, PostGIS, Redis, OSRM, Laya, & media."""

from __future__ import annotations

import asyncio
import logging
import threading
import time
from pathlib import Path
from typing import Any, TypeVar
from collections.abc import Callable
from uuid import uuid4

import httpx
from fastapi.concurrency import run_in_threadpool

from .. import admin_control, media_service
from ..auth.email_mailer import evaluate_email_readiness
from ..cache import redis_client
from ..config import Settings
from backend.app.persistence.db import DatabaseStatus
from ..security_guards import validate_service_url
from ..triage.laya_systemone_schema import canonicalize_laya_base_url

_PROBE_TIMEOUT_S = 1.2
_LOGGER = logging.getLogger("commencys.persistence.health")
_T = TypeVar("_T")
_PROBE_DEBOUNCE_S = 1.5
_PROBE_CACHE_LOCK = threading.Lock()
_PROBE_CACHE: dict[tuple[Any, ...], tuple[float, Any]] = {}


def cached_probe_sync(key: tuple[Any, ...], fn: Callable[[], _T], *, ttl_s: float = _PROBE_DEBOUNCE_S) -> _T:
    """Short-TTL debounce micro-cache for health dependency probes (prevents SELECT 1 / PING floods)."""
    now = time.monotonic()
    with _PROBE_CACHE_LOCK:
        hit = _PROBE_CACHE.get(key)
        if hit is not None and now - hit[0] < ttl_s:
            return hit[1]
    val = fn()
    with _PROBE_CACHE_LOCK:
        _PROBE_CACHE[key] = (now, val)
    return val


def reset_probe_cache() -> None:
    with _PROBE_CACHE_LOCK:
        _PROBE_CACHE.clear()


def _probe_redis_sync(settings: Settings) -> dict[str, Any]:
    probe_remote = settings.is_redis_configured and (
        settings.resolved_state_backend == "postgres" or settings.redis_force_live
    )
    return cached_probe_sync(
        ("redis", probe_remote, settings.is_redis_configured), lambda: _probe_redis_uncached(probe_remote, settings)
    )


def _probe_redis_uncached(probe_remote: bool, settings: Settings) -> dict[str, Any]:
    st = redis_client.status(probe_remote=probe_remote)
    return {
        "configured": st.configured or settings.is_redis_configured,
        "reachable": st.reachable,
        "mode": st.mode,
        "using_fallback": st.using_fallback,
        "ping": st.ping,
        "detail": st.detail,
    }


async def _probe_db_non_blocking(database: Any) -> DatabaseStatus:
    try:
        return await asyncio.wait_for(
            run_in_threadpool(
                lambda: cached_probe_sync(
                    ("db", id(database), bool(getattr(database, "is_configured", False))), database.status
                )
            ),
            timeout=_PROBE_TIMEOUT_S,
        )
    except TimeoutError:
        return DatabaseStatus(
            reachable=False,
            configured=bool(getattr(database, "is_configured", False)),
            detail="Database probe timed out (non-blocking).",
        )


async def _probe_http(base_url: str, suffix: str) -> dict[str, Any]:
    cleaned = base_url.strip()
    if not cleaned:
        return {"configured": False, "reachable": False, "url": None, "latency_ms": None, "detail": "unconfigured"}

    ok, reason = await run_in_threadpool(
        validate_service_url,
        cleaned,
        allow_private_hosts=True,
        allowlisted_hosts=("127.0.0.1", "localhost", "::1"),
    )
    if not ok:
        return {
            "configured": True,
            "reachable": False,
            "url": cleaned,
            "latency_ms": None,
            "detail": f"blocked:{reason}",
        }

    target = cleaned.rstrip("/") + "/" + suffix.lstrip("/")
    started = time.perf_counter()
    try:
        async with httpx.AsyncClient(timeout=_PROBE_TIMEOUT_S) as client:
            resp = await client.get(target)
        latency = round((time.perf_counter() - started) * 1000, 2)
        return {
            "configured": True,
            "reachable": 200 <= resp.status_code < 400,
            "status_code": resp.status_code,
            "url": cleaned,
            "latency_ms": latency,
            "detail": f"http_{resp.status_code}",
        }
    except (httpx.HTTPError, OSError, ValueError) as exc:
        _LOGGER.warning("Dependency HTTP probe failed for %s: %s", target, type(exc).__name__)
        return {
            "configured": True,
            "reachable": False,
            "url": cleaned,
            "latency_ms": round((time.perf_counter() - started) * 1000, 2),
            "detail": type(exc).__name__,
        }


def _redact_upstream_urls(payload: dict[str, Any]) -> dict[str, Any]:
    return {k: (_redact_upstream_urls(v) if isinstance(v, dict) else v) for k, v in payload.items() if k != "url"}


def _check_media_dir(media_dir: Path, settings: Settings | None = None) -> dict[str, Any]:
    probe: Path | None = None
    extra = {
        "storage_backend": settings.resolved_media_storage_backend if settings else "local_db",
        "max_files": settings.max_incident_media_files if settings else 5,
        "max_total_bytes": settings.max_incident_media_total_bytes if settings else 10 * 1024 * 1024,
    }
    try:
        media_dir.mkdir(parents=True, exist_ok=True)
        probe = media_dir / f".healthcheck-{uuid4().hex}"
        probe.write_text("ok", encoding="utf-8")
        return {"configured": True, "writable": True, **extra, **media_service.get_media_blob_metrics()}
    except OSError as exc:
        _LOGGER.warning("Media probe failed %s: %s", media_dir, type(exc).__name__)
        return {
            "configured": True,
            "writable": False,
            **extra,
            "detail": type(exc).__name__,
            **media_service.get_media_blob_metrics(),
        }
    finally:
        if probe is not None:
            probe.unlink(missing_ok=True)


async def collect_dependency_health(
    *, settings: Settings, database: Any, store_ready_fn: Any, database_report_fn: Any
) -> dict[str, Any]:
    from backend.app.runtime.lifespan_worker import get_loop_lag_snapshot

    flows_policy = await run_in_threadpool(lambda: admin_control.admin_control.get_flows().get("policy", {}))
    raw_laya = str(flows_policy.get("laya_base_url") or settings.laya_base_url or "")
    laya_url = canonicalize_laya_base_url(raw_laya) or raw_laya
    from backend.app.routing.osrm_endpoints import probe_osrm_cluster

    db_task = asyncio.create_task(_probe_db_non_blocking(database))
    store_task = asyncio.create_task(run_in_threadpool(store_ready_fn))
    redis_task = asyncio.create_task(run_in_threadpool(_probe_redis_sync, settings))
    media_task = asyncio.create_task(run_in_threadpool(_check_media_dir, settings.resolved_media_dir, settings))
    osrm_task = asyncio.create_task(probe_osrm_cluster(settings))
    laya_task = asyncio.create_task(_probe_http(laya_url, "/health"))
    email_task = asyncio.create_task(run_in_threadpool(evaluate_email_readiness, settings))
    await asyncio.gather(db_task, store_task, redis_task, media_task, osrm_task, laya_task, email_task)
    db_status = db_task.result()
    store_ok = bool(store_task.result())
    redis_info = redis_task.result()
    media_info = media_task.result()
    osrm_info = osrm_task.result()
    laya_info = laya_task.result()
    email_info = email_task.result()
    lag = get_loop_lag_snapshot()
    if lag["samples"] == 0:
        loop = asyncio.get_running_loop()
        t0 = loop.time()
        await asyncio.sleep(0)
        lag = {**lag, "current_ms": round(max(0.0, (loop.time() - t0) * 1000.0), 3)}
    deps = {
        "storage": {"backend": settings.resolved_state_backend, "reachable": store_ok},
        "postgis": database_report_fn(db_status),
        "redis": redis_info,
        "osrm": _redact_upstream_urls(osrm_info),
        "laya": _redact_upstream_urls(laya_info),
        "media_service": media_info,
        "email_otp": email_info,
        "event_loop": lag,
    }
    optional_down = any(d["configured"] and not d["reachable"] for d in (osrm_info, laya_info))
    blob_failed = int(media_info.get("write_failures") or 0) > 0
    degraded = (
        (not store_ok) or (not media_info.get("writable")) or (not email_info["ready"]) or optional_down or blob_failed
    )
    return {
        "status": "degraded" if degraded else "ok",
        "degraded": degraded,
        "event_loop_lag_ms": lag["current_ms"],
        "storage_backend": settings.resolved_state_backend,
        "dependencies": deps,
    }
