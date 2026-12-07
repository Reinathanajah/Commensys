"""Multi-worker decentralization, OCC, delta sync, & distributed coordination tests."""

from __future__ import annotations

import asyncio
from pathlib import Path
from types import SimpleNamespace
from typing import Any
from unittest.mock import patch

from fastapi import BackgroundTasks, HTTPException
import pytest

from backend.app.admin.flows_state import AdminControlState
from backend.app.auth.service import AuthService
from backend.app.cache import redis_client
from backend.app.config import Settings
from backend.app.incident_workflow import audit_entry, base_ticket, bump
from backend.app.moderation.moderation_service import ModerationService
from backend.app.persistence.pg_delta_sync import pg_commit_incident_row
from backend.app.persistence.postgres.sql_contracts import _COLUMNS
from backend.app.persistence.storage import SQLiteStateStore, StateConflictError
from backend.app.persistence.db import resolve_db_pool_min_size
from backend.app.presence import event_binding
from backend.app.realtime.redis_fanout import dispatch_state_sync_event
from backend.app.routing import route_cache
from backend.app.routers.incidents.intake_ops import create_or_replay_ticket
from backend.app.runtime import cluster_sync
from backend.app.runtime.distributed_locks import acquire_maintenance_leader_lease
from backend.app.runtime.store_sync import commit_incident_change
from backend.app.security_guard.rate_limiter import BoundedRateLimiter


def test_sqlite_and_postgres_optimistic_concurrency_raise_conflict(tmp_path: Path) -> None:
    async def _run() -> None:
        store = SQLiteStateStore(tmp_path / "occ.sqlite3")
        t1 = base_ticket(
            ticket_id="sos_occ_1", title="OCC Test", description="Race check",
            category="security", severity="high", latitude=-6.2, longitude=106.8, location_source="gps",
            urgency=3, urgency_source="reporter",
        )
        store.commit_change("sos_occ_1", t1, audit_entry("sos_occ_1", "rep", "create"))

        w1_copy = store.load_ticket("sos_occ_1")
        w2_copy = store.load_ticket("sos_occ_1")
        assert w1_copy is not None and w2_copy is not None
        assert w1_copy["version"] == 1 and w2_copy["version"] == 1

        bump(w1_copy)
        w1_copy["status"] = "accepted"
        store.commit_change("sos_occ_1", w1_copy, audit_entry("sos_occ_1", "vol1", "accept"))
        assert w1_copy["version"] == 2

        bump(w2_copy)
        w2_copy["status"] = "cancelled"
        with pytest.raises(StateConflictError):
            store.commit_change("sos_occ_1", w2_copy, audit_entry("sos_occ_1", "vol2", "cancel"))

        with pytest.raises(HTTPException) as exc_info:
            await commit_incident_change(store, Settings(state_backend="sqlite"), w2_copy, audit_entry("sos_occ_1", "vol2", "cancel"))
        assert exc_info.value.status_code == 409

        # Postgres pg_commit_incident_row detects stale UPDATE rowcount==0 cleanly
        class _PgConn:
            def execute(self, sql: str, params: Any = ()) -> Any:
                s = sql.lower()
                if s.startswith("update public.incidents"):
                    return SimpleNamespace(rowcount=0)
                if "select version from public.incidents" in s:
                    return SimpleNamespace(fetchone=lambda: {"version": 5})
                return SimpleNamespace(rowcount=1, fetchone=lambda: None)

        stale_pg = dict(w2_copy)
        stale_pg["_persisted_version"] = 1
        params = [stale_pg.get(col) for col in _COLUMNS] + [stale_pg["longitude"], stale_pg["latitude"]]
        with pytest.raises(StateConflictError):
            pg_commit_incident_row(_PgConn(), stale_pg, insert_sql="INSERT", insert_params=params)

    asyncio.run(_run())


def test_cluster_sync_prefers_delta_sync_without_full_table_load(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("PYTEST_CURRENT_TEST", raising=False)
    cluster_sync.invalidate_cluster_sync_cache()
    calls = {"full": 0, "delta": 0, "wm": 0}

    class _DeltaStore:
        def read_watermark(self) -> tuple[int, ...]:
            calls["wm"] += 1
            return (calls["wm"], 1, 0, 1, 0, 1)

        def load(self) -> tuple[dict[str, Any], list[dict[str, Any]], dict[str, Any]]:
            calls["full"] += 1
            raise AssertionError("Full store.load() must never run when load_incidents_delta is available")

        def load_incidents_delta(self, since_updated_at: str | None = None, *, since_audit_seq: int = 0) -> tuple[list[dict[str, Any]], str | None, list[dict[str, Any]], int]:
            calls["delta"] += 1
            return (
                [{"id": "inc_delta_1", "title": "Updated", "version": 3, "offered_to_list": [], "accepted_volunteer_ids": []}],
                "2026-11-22T12:00:00+00:00",
                [{"seq": 42, "incident_id": "inc_delta_1", "actor": "admin", "action": "triage"}],
                42,
            )

    async def _run() -> None:
        runtime_store: dict[str, dict[str, Any]] = {}
        audit_log: list[dict[str, Any]] = []
        settings = Settings(state_backend="postgres", redis_pubsub_enabled=False)
        with patch.object(cluster_sync, "_rebind_aux_services", lambda *_a: None):
            changed = await cluster_sync.sync_cluster_if_stale(
                _DeltaStore(), settings, runtime_store, audit_log=audit_log, min_interval_s=0.0
            )
        assert changed is True
        assert calls["delta"] == 1 and calls["full"] == 0
        assert runtime_store["inc_delta_1"]["version"] == 3
        assert [e["seq"] for e in audit_log] == [42]

    asyncio.run(_run())


def test_auth_cross_worker_instant_point_lookup_without_2s_lag(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("PYTEST_CURRENT_TEST", raising=False)
    store = SQLiteStateStore(tmp_path / "auth_workers.sqlite3")
    worker1 = AuthService()
    worker2 = AuthService()
    worker1.bind_store(store)
    worker2.bind_store(store)

    worker1.start_registration(
        username="worker-race-user", phone="+6281234567890", email="w1race@commensys.local", password="StrongPassword#123"
    )
    verified = worker1.verify_otp(identifier="w1race@commensys.local", otp_code="676767")
    uid = verified["user"]["id"]
    token = verified["access_token"]

    # Prove Worker 2 discovers user created on Worker 1 immediately using point SQL (not full load_users)
    with patch.object(store, "load_users", side_effect=AssertionError("Must not call full load_users")):
        assert worker2.verify_jwt(token) is not None
        assert worker2.get_user(uid) is not None
        assert worker2.find_user("w1race@commensys.local") is not None
        auth_res = worker2.authenticate(identifier="worker-race-user", password="StrongPassword#123")
        assert auth_res["user"]["id"] == uid


def test_parallel_sos_across_two_workers_idempotency_fence(tmp_path: Path) -> None:
    redis_client.reset_for_tests()
    store = SQLiteStateStore(tmp_path / "sos_fence.sqlite3")
    shared_payload = {
        "title": "Parallel SOS", "description": "Multi-worker fence", "category": "security",
        "severity": "critical", "latitude": -6.36, "longitude": 106.82, "location_source": "gps",
    }

    def _make_runtime(worker_store_map: dict[str, dict[str, Any]]) -> Any:
        rt = SimpleNamespace(
            store_map=worker_store_map, sos_idempotency={}, sos_pending={}, sos_budget_s=2.0,
            persist_media=lambda **_kw: {"photo_url": None, "photo_mime_type": None, "photo_meta": None, "voice_url": None, "voice_mime_type": None, "media_items": [], "media_total_bytes": 0, "created_urls": []},
            enrich_ticket=None, ensure_store=lambda: None, validate=lambda model, data: model.model_validate(data),
            broadcaster=SimpleNamespace(send=lambda *_a, **_k: asyncio.sleep(0), has_any_subscribers=lambda: asyncio.sleep(0, result=False)),
            record_audit=lambda entry: None,
        )
        async def _refresh(tid: str) -> None:
            loaded = store.load_ticket(tid)
            if loaded is not None: worker_store_map[tid] = loaded
        async def _commit(ticket: dict[str, Any], entry: dict[str, Any], **kw: Any) -> None:
            await commit_incident_change(store, Settings(state_backend="sqlite"), ticket, entry, **kw)
        rt.refresh_ticket, rt.commit_incident = _refresh, _commit
        return rt

    async def _run() -> None:
        rt_w1, rt_w2 = _make_runtime({}), _make_runtime({})
        res1, res2 = await asyncio.gather(
            create_or_replay_ticket(rt_w1, is_sos=True, background_tasks=BackgroundTasks(), body=dict(shared_payload), idempotency_key="fence-key-99", authorization=None),
            create_or_replay_ticket(rt_w2, is_sos=True, background_tasks=BackgroundTasks(), body=dict(shared_payload), idempotency_key="fence-key-99", authorization=None),
        )
        assert sorted([res1.status_code, res2.status_code]) == [200, 201]

    asyncio.run(_run())
    incidents, audits, _ = store.load()
    assert len(incidents) == 1
    assert sum(1 for a in audits if a["action"] == "create") == 1


def test_sweeper_leader_lease_arrival_guard_rate_limiter_and_admin_sync(tmp_path: Path) -> None:
    redis_client.reset_for_tests()
    assert acquire_maintenance_leader_lease(worker_id="worker-a", ttl_s=20) is True
    assert acquire_maintenance_leader_lease(worker_id="worker-b", ttl_s=20) is False
    assert acquire_maintenance_leader_lease(worker_id="worker-a", ttl_s=20) is True

    event_binding.clear_arrival_milestones("inc_arr_1")
    ticket = {"id": "inc_arr_1", "status": "accepted", "latitude": -6.2, "longitude": 106.8, "accepted_by": "vol_1", "accepted_volunteer_ids": ["vol_1"]}
    first = event_binding.enrich_location_event_state(
        projected={"latitude": -6.2, "longitude": 106.8, "device_id": "d1"}, ticket=ticket,
        effective_incident_id="inc_arr_1", actor_id="vol_1", speed_mps=0.0, arrival_radius_m=25.0, deduplicated=False,
    )
    assert first is not None and first["type"] == "incident.responder_arrived"
    event_binding._ARRIVED_NOTIFIED.clear()
    second = event_binding.enrich_location_event_state(
        projected={"latitude": -6.2, "longitude": 106.8, "device_id": "d2"}, ticket=ticket,
        effective_incident_id="inc_arr_1", actor_id="vol_1", speed_mps=0.0, arrival_radius_m=25.0, deduplicated=False,
    )
    assert second is None

    limiter = BoundedRateLimiter(max_keys=16)
    with patch.object(redis_client, "using_fallback", False), patch.object(redis_client, "eval", side_effect=[[1, 60]]) as eval_mock:
        limiter.check(bucket="api-general", identity="10.0.0.1", max_requests=100, window_seconds=60)
        assert eval_mock.call_count == 0
        limiter.check(bucket="login-ip", identity="10.0.0.1", max_requests=60, window_seconds=900)
        assert eval_mock.call_count == 1

    store = SQLiteStateStore(tmp_path / "admin_mod.sqlite3")
    from backend.app import admin_control
    admin_control.admin_control.reset()
    admin_control.admin_control.bind_store(store)
    updated = admin_control.admin_control.update_flows({"remote_freeze": True}, actor_id="adm_1")
    admin_w2 = AdminControlState()
    admin_w2.bind_store(store)
    assert admin_w2.is_remote_freeze_active() is True
    assert admin_w2.get_flows()["version"] == updated["version"]

    mod_w1, mod_w2 = ModerationService(), ModerationService()
    mod_w1.bind_store(store)
    mod_w2.bind_store(store)
    created = mod_w1.create_report(reporter={"id": "rep_1", "role": "reporter"}, target_identifier="target_x", reason="Spam")
    assert mod_w2.get_report(created["reportId"]) is None
    mod_w2.refresh_from_store(report_id=created["reportId"])
    assert mod_w2.get_report(created["reportId"]) is not None
    asyncio.run(dispatch_state_sync_event({"kind": "telemetry_invalidate", "ticket_id": "inc_arr_1"}))
    assert resolve_db_pool_min_size({}, "postgresql://u:p@127.0.0.1:5432/db") == 1
    assert resolve_db_pool_min_size({}, "postgresql://u:p@ep-cool-host.neon.tech/db") == 0

    # Cross-worker Redis L2 route cache hit without invoking producer on Worker 2
    route_cache.clear_route_cache()
    redis_client.reset_for_tests()
    calls = {"prod": 0}
    async def _prod() -> dict[str, Any]:
        calls["prod"] += 1
        return {"source": "osrm", "distance_m": 420.0, "duration_s": 55.0, "geometry": [[-6.2, 106.8]]}
    r_key = route_cache.make_route_cache_key(-6.2, 106.8, -6.21, 106.81, "driving", 0, "")
    with patch.object(redis_client, "_force_memory", False), patch.object(redis_client, "using_fallback", False), patch.object(redis_client, "transport", SimpleNamespace(is_configured=True)), patch.object(redis_client, "get", side_effect=redis_client.memory_store.get), patch.object(redis_client, "set", side_effect=redis_client.memory_store.set):
        first_route = asyncio.run(route_cache.get_or_compute_route(r_key, _prod, ttl_s=60))
        route_cache.clear_route_cache()  # Flush L1 RAM (simulate Worker 2)
        second_route = asyncio.run(route_cache.get_or_compute_route(r_key, _prod, ttl_s=60))
    assert calls["prod"] == 1 and first_route == second_route
