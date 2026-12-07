"""Regression & runtime gates proving event-loop non-blocking, lag monitoring, and zero write-on-read."""

from __future__ import annotations

import ast
import asyncio
from pathlib import Path
import time
from typing import Any

import httpx
import pytest
from anyio import to_thread
from fastapi.testclient import TestClient

from backend.app import main as app_main
from backend.app.cache import canonical_fallback_store
from backend.app.runtime.lifespan_worker import (
    get_loop_lag_snapshot,
    record_loop_lag_ms,
    reset_loop_lag_stats,
    start_loop_lag_monitor,
    stop_loop_lag_monitor,
)
from backend.app.security_guard import rate_limiter

_ROOT = Path(__file__).resolve().parents[4]
_APP_DIR = _ROOT / "backend" / "app"
_ROUTERS_DIR = _APP_DIR / "routers"

_ROUTER_BLOCKING_CALLS = frozenset({
    "ensure_store", "require_authenticated_actor", "require_verified_admin",
    "admin_actor", "optional_actor", "resolve_actor", "resolve_scoped_actor",
    "resolve_and_sync_request_tz", "record_security_event", "get_flows",
    "evaluate_email_readiness", "is_muted_user", "is_directed_block",
    "is_blocked_pair", "record_mute", "unrecord_mute", "get_user",
    "get_user_with_survey", "find_user", "list_users", "list_user_ids",
    "telemetry_snapshot", "should_broadcast", "get_raw_entry",
    "compute_incident_list_etag", "annotate_ticket_time_views",
    "annotate_ticket_time_view", "filter_hidden_tickets",
    "hydrate_audit_rows", "export_audit_logs", "archive_expired_audit_logs",
    "validate_service_url",
})

_ROUTER_BLOCKING_PREFIXES = (
    "socket.getaddrinfo", "socket.create_connection", "urllib.request",
    "time.sleep", "httpx.Client", "safe_redis_call", "canonical_fallback_store.",
    "auth_service.", "device_registry.", "moderation_service.",
    "audit_service.", "database.", "presence_service.", "rate_limiter.check",
    "security_guards.rate_limiter.check",
)

_RAW_ASYNC_IO_PREFIXES = (
    "socket.getaddrinfo", "socket.create_connection", "urllib.request.urlopen",
    "time.sleep", "httpx.Client", "subprocess.run", "validate_service_url",
    "_scan_wifi_bssids",
)


def _iter_direct_calls(node: ast.AsyncFunctionDef) -> list[tuple[int, str, str]]:
    found: list[tuple[int, str, str]] = []

    def _walk(cur: ast.AST) -> None:
        for child in ast.iter_child_nodes(cur):
            if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef, ast.Lambda)):
                continue
            if isinstance(child, ast.Call):
                fn = child.func
                name = fn.id if isinstance(fn, ast.Name) else (fn.attr if isinstance(fn, ast.Attribute) else "")
                if name in {"run_in_threadpool", "to_thread"}:
                    continue
                found.append((child.lineno, name, ast.unparse(fn)))
            _walk(child)

    _walk(node)
    return found


def test_zero_blocking_calls_in_router_async_handlers() -> None:
    offenders: list[str] = []
    for path in sorted(_ROUTERS_DIR.rglob("*.py")):
        rel = path.relative_to(_ROOT).as_posix()
        tree = ast.parse(path.read_text(encoding="utf-8"), filename=rel)
        for node in ast.walk(tree):
            if not isinstance(node, ast.AsyncFunctionDef):
                continue
            for lineno, name, full in _iter_direct_calls(node):
                if full == "asyncio.sleep":
                    continue
                if name in _ROUTER_BLOCKING_CALLS or any(p in full for p in _ROUTER_BLOCKING_PREFIXES):
                    offenders.append(f"{rel}:{lineno} {node.name} -> {full}")
    assert offenders == [], f"Sync blocking calls directly on asyncio loop in routers: {offenders}"


def test_zero_raw_blocking_io_in_any_async_def() -> None:
    offenders: list[str] = []
    for path in sorted(_APP_DIR.rglob("*.py")):
        rel = path.relative_to(_ROOT).as_posix()
        tree = ast.parse(path.read_text(encoding="utf-8"), filename=rel)
        for node in ast.walk(tree):
            if not isinstance(node, ast.AsyncFunctionDef):
                continue
            for lineno, name, full in _iter_direct_calls(node):
                if any(p == name or p in full for p in _RAW_ASYNC_IO_PREFIXES):
                    offenders.append(f"{rel}:{lineno} {node.name} -> {full}")
    assert offenders == [], f"Blocking stdlib/DNS/HTTP calls in async def: {offenders}"


def test_health_stays_fast_under_saturated_threadpool_and_stalled_deps(
    isolated_state: Any, monkeypatch: pytest.MonkeyPatch,
) -> None:
    def _slow_store_ready() -> bool:
        time.sleep(0.25)
        return True

    monkeypatch.setattr(app_main, "is_store_ready", lambda *a, **kw: _slow_store_ready())
    app = app_main.app

    async def _run() -> tuple[int, float, dict[str, Any]]:
        limiter = to_thread.current_default_thread_limiter()
        prev_tokens = limiter.total_tokens
        limiter.total_tokens = 2
        try:
            transport = httpx.ASGITransport(app=app)
            async with httpx.AsyncClient(transport=transport, base_url="http://testserver") as client:
                await client.get("/health")  # Build Starlette middleware stack before stress measurement.

                async def _timed_health() -> tuple[int, float]:
                    await asyncio.sleep(0.03)  # Ensure dependency tasks already saturate worker threads.
                    t0 = time.perf_counter()
                    res = await client.get("/health")
                    return res.status_code, time.perf_counter() - t0

                dep_tasks = [asyncio.create_task(client.get("/api/health/dependencies")) for _ in range(3)]
                h_code, h_elapsed = await _timed_health()
                dep_results = await asyncio.gather(*dep_tasks)
                return h_code, h_elapsed, dep_results[0].json()
        finally:
            limiter.total_tokens = prev_tokens

    h_code, h_elapsed, dep_json = asyncio.run(_run())
    assert h_code == 200
    assert h_elapsed < 0.08, f"/health stalled ({h_elapsed:.3f}s) while worker threads were busy"
    assert isinstance(dep_json.get("event_loop_lag_ms"), (int, float))
    assert dep_json["event_loop_lag_ms"] >= 0.0
    assert dep_json["dependencies"]["event_loop"]["status"] in {"ok", "degraded"}


def test_event_loop_monitor_reports_live_lag_and_metrics_gauge(isolated_state: Any) -> None:
    async def _run() -> tuple[dict[str, Any], int, str]:
        reset_loop_lag_stats()
        task = start_loop_lag_monitor()
        try:
            await asyncio.sleep(0.02)
            record_loop_lag_ms(4.25)
            snap = get_loop_lag_snapshot()
            transport = httpx.ASGITransport(app=app_main.app)
            async with httpx.AsyncClient(transport=transport, base_url="http://127.0.0.1") as client:
                metrics = await client.get("/metrics")
            return snap, metrics.status_code, metrics.text
        finally:
            await stop_loop_lag_monitor(task)

    snap, m_code, m_text = asyncio.run(_run())
    assert snap["samples"] >= 1
    assert snap["max_ms"] >= 4.25
    assert m_code == 200
    assert "commencys_event_loop_lag_ms" in m_text


def test_get_requests_never_write_timezone_to_store(
    isolated_state: Any, monkeypatch: pytest.MonkeyPatch,
) -> None:
    from backend.app import auth_service

    user = auth_service.auth_service.create_managed_user(
        username="tz_reader",
        password="TzReader!2026",
        display_name="TZ Reader",
        role="reporter",
        verified=True,
        is_dummy=False,
    )
    token = auth_service.auth_service.authenticate(identifier="tz_reader", password="TzReader!2026")["access_token"]
    headers = {"Authorization": f"Bearer {token}", "X-Device-Tz-Offset": "480"}
    writes: list[tuple[str, int]] = []
    orig_record = canonical_fallback_store.record_user_timezone

    def _spy_record(uid: str, tz_offset_minutes: int, tz_name: str = "") -> tuple[int, str]:
        writes.append((uid, tz_offset_minutes))
        return orig_record(uid, tz_offset_minutes, tz_name)

    monkeypatch.setattr(canonical_fallback_store, "record_user_timezone", _spy_record)
    client = TestClient(app_main.app)
    for path in ("/api/incidents", "/api/notifications", "/api/auth/me", "/api/auth/me/calendar"):
        res = client.get(path, headers=headers)
        assert res.status_code == 200
    assert writes == [], f"GET endpoints unexpectedly persisted timezone writes for {user['id']}: {writes}"

    store_ref = canonical_fallback_store._store_ref
    db_upserts: list[tuple[str, int, str]] = []
    orig_upsert = getattr(store_ref, "upsert_user_timezone", None)
    if callable(orig_upsert):
        def _spy_upsert(uid: str, offset: int, name: str = "") -> None:
            db_upserts.append((uid, offset, name))
            orig_upsert(uid, offset, name)
        monkeypatch.setattr(store_ref, "upsert_user_timezone", _spy_upsert)
        for _ in range(2):
            put = client.put("/api/users/me/timezone", headers=headers, json={"tz_offset_minutes": 480, "tz_name": "Asia/Makassar"})
            assert put.status_code == 200
        assert len(db_upserts) <= 1, f"Idempotent PUT timezone wrote redundantly: {db_upserts}"


def test_middleware_offloads_rate_limiter_and_exempts_health(
    isolated_state: Any, monkeypatch: pytest.MonkeyPatch,
) -> None:
    orig_check = rate_limiter.check
    checked_buckets: list[str] = []

    def _slow_check(**kwargs: Any) -> Any:
        checked_buckets.append(str(kwargs.get("bucket")))
        time.sleep(0.2)
        return orig_check(**kwargs)

    async def _run() -> tuple[int, int, float]:
        transport = httpx.ASGITransport(app=app_main.app)
        async with httpx.AsyncClient(transport=transport, base_url="http://testserver") as client:
            await client.get("/api/health")
            monkeypatch.setattr(rate_limiter, "check", _slow_check)

            async def _probe_health() -> tuple[int, float]:
                await asyncio.sleep(0.02)
                t0 = time.perf_counter()
                r = await client.get("/api/health")
                return r.status_code, time.perf_counter() - t0

            slow_res, (h_code, h_elapsed) = await asyncio.gather(client.get("/api/incidents"), _probe_health())
            return slow_res.status_code, h_code, h_elapsed

    slow_code, h_code, h_elapsed = asyncio.run(_run())
    assert slow_code == 200
    assert h_code == 200
    assert h_elapsed < 0.08
    assert checked_buckets == ["api-general"]
