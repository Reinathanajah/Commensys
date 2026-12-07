from __future__ import annotations

import asyncio
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.cache import redis_client
from backend.app.incident_workflow import audit_entry, base_ticket
from backend.app.realtime.broadcaster import IncidentBroadcaster
from backend.app.realtime.redis_fanout import (
    STATE_SYNC_CHANNEL, WS_FANOUT_CHANNEL, WORKER_ID, dispatch_pubsub_payload, is_remote_pubsub_enabled,
)
from backend.app.realtime.ws_alerts import (
    WS_WORKERS_KEY, has_active_cluster_responders, has_remote_ws_workers, sync_worker_ws_presence,
)
from backend.app.workflow.pending_sweeper import drain_pending_triage_cycle, recover_pending_triage_tickets


def test_pending_sweeper_filters_age_terminal_and_inflight() -> None:
    now = datetime(2026, 11, 15, 12, 0, 0, tzinfo=timezone.utc)
    old_ts = (now - timedelta(seconds=60)).isoformat()
    fresh_ts = (now - timedelta(seconds=2)).isoformat()

    store = {
        "old-pending": {"id": "old-pending", "status": "acknowledged", "triage_status": "pending", "created_at": old_ts},
        "fresh-pending": {"id": "fresh-pending", "status": "acknowledged", "triage_status": "pending", "created_at": fresh_ts},
        "terminal-pending": {"id": "terminal-pending", "status": "resolved", "triage_status": "pending", "created_at": old_ts},
        "dup-pending": {"id": "dup-pending", "status": "broadcast", "triage_status": "pending", "created_at": old_ts, "deduplicated_into": "old-pending"},
        "busy-pending": {"id": "busy-pending", "status": "broadcast", "triage_status": "pending", "created_at": old_ts},
    }
    enriched: list[str] = []

    async def _fake_enrich(tid: str) -> None:
        enriched.append(tid)

    recovered = asyncio.run(
        recover_pending_triage_tickets(
            store, _fake_enrich, min_age_s=15.0, now_epoch=now.timestamp(), active_ids={"busy-pending"}
        )
    )
    assert recovered == 1
    assert enriched == ["old-pending"]


def test_lifespan_startup_recovers_orphaned_pending_ticket_after_restart() -> None:
    ticket = base_ticket(
        ticket_id="orphan-boot-1",
        title="Kebakaran Gudang",
        description="Api membesar di gudang kampus",
        category="fire",
        severity="high",
        latitude=-6.364,
        longitude=106.828,
        location_source="gps",
        urgency="P2",
        urgency_source="sos_default_pending_triage",
    )
    entry = audit_entry("orphan-boot-1", "system:test", "create")
    main._state_store.commit_change("orphan-boot-1", ticket, entry)
    main._reload_from_store()
    assert main._store["orphan-boot-1"]["triage_status"] == "pending"

    with TestClient(main.app) as client:
        for _ in range(30):
            resp = client.get("/api/incidents/orphan-boot-1")
            assert resp.status_code == 200
            if resp.json()["triage_status"] != "pending":
                break
            time.sleep(0.05)
        assert main._store["orphan-boot-1"]["triage_status"] != "pending"


def test_redis_pubsub_dispatch_and_broadcaster_echo_isolation() -> None:
    published: list[dict] = []
    delivered: list[tuple[dict, bool]] = []

    class _FakeBroadcaster:
        async def send(self, frame: dict, *, _from_remote: bool = False) -> int:
            delivered.append((frame, _from_remote))
            return 1

    async def _on_publish(frame: dict) -> None:
        published.append(frame)

    broadcaster = IncidentBroadcaster(on_publish=_on_publish)
    asyncio.run(broadcaster.send({"type": "incident.created"}))
    assert len(published) == 1
    asyncio.run(broadcaster.send({"type": "incident.remote"}, _from_remote=True))
    assert len(published) == 1
    assert redis_client.publish(WS_FANOUT_CHANNEL, "{}") == 0

    refreshed: list[str] = []

    async def _fake_refresh(tid: str) -> None:
        refreshed.append(tid)

    fake_b = _FakeBroadcaster()
    assert asyncio.run(
        dispatch_pubsub_payload(
            WS_FANOUT_CHANNEL,
            f'{{"origin":"{WORKER_ID}","frame":{{"type":"echo"}}}}',
            broadcaster=fake_b,
            refresh_fn=_fake_refresh,
        )
    ) is False
    assert asyncio.run(
        dispatch_pubsub_payload(
            WS_FANOUT_CHANNEL,
            '{"origin":"other-worker","frame":{"type":"incident.resolved","id":"t1"}}',
            broadcaster=fake_b,
            refresh_fn=_fake_refresh,
        )
    ) is True
    assert delivered == [({"type": "incident.resolved", "id": "t1"}, True)]

    assert asyncio.run(
        dispatch_pubsub_payload(
            STATE_SYNC_CHANNEL,
            '{"origin":"other-worker","ticket_id":"t99"}',
            broadcaster=fake_b,
            refresh_fn=_fake_refresh,
        )
    ) is True
    assert refreshed == ["t99"]


def test_pending_sweeper_does_not_starve_fresh_tickets_behind_poison_tickets() -> None:
    now = datetime(2026, 11, 15, 12, 0, 0, tzinfo=timezone.utc)
    old_ts = (now - timedelta(seconds=90)).isoformat()
    store: dict[str, dict] = {}
    for idx in range(20):
        tid = f"poison-{idx:02d}"
        store[tid] = {"id": tid, "status": "acknowledged", "triage_status": "pending", "created_at": old_ts}
    store["healthy-fresh"] = {"id": "healthy-fresh", "status": "acknowledged", "triage_status": "pending", "created_at": old_ts}

    attempts: list[str] = []

    async def _enrich(tid: str) -> None:
        attempts.append(tid)
        if tid.startswith("poison-"):
            raise RuntimeError("upstream_429")
        store[tid]["triage_status"] = "completed"

    asyncio.run(recover_pending_triage_tickets(store, _enrich, min_age_s=15.0, max_batch=5, now_epoch=now.timestamp()))
    asyncio.run(recover_pending_triage_tickets(store, _enrich, min_age_s=15.0, max_batch=5, now_epoch=now.timestamp() + 20))
    asyncio.run(recover_pending_triage_tickets(store, _enrich, min_age_s=15.0, max_batch=5, now_epoch=now.timestamp() + 40))
    asyncio.run(recover_pending_triage_tickets(store, _enrich, min_age_s=15.0, max_batch=5, now_epoch=now.timestamp() + 60))
    asyncio.run(recover_pending_triage_tickets(store, _enrich, min_age_s=15.0, max_batch=5, now_epoch=now.timestamp() + 80))
    assert store["healthy-fresh"]["triage_status"] == "completed"


def test_jit_registry_redis_recovery_single_use_and_replay_rejection(isolated_state: Path, monkeypatch) -> None:
    import pytest
    from fastapi import HTTPException
    from backend.app.auth.crypto import hash_password
    from backend.app.auth.tokens import consume_admin_jit_token, issue_admin_jit_token

    users = {"adm-1": {"id": "adm-1", "username": "adm", "role": "admin", "password_hash": hash_password("Secret!123")}}
    active_jit: dict[str, str] = {}

    class _FlakyRedis:
        using_fallback = True
        down = True

        def set(self, key: str, value: str, ex: int | None = None):
            if self.down:
                raise ConnectionError("redis temporarily down")
            return "OK"

        def eval(self, script: str, numkeys: int, key: str, expected: str):
            if self.down:
                raise ConnectionError("redis still down")
            return 0  # Token issued during downtime isn't stored in Redis

    flaky = _FlakyRedis()
    monkeypatch.setattr("backend.app.auth.tokens.redis_client", flaky)
    issued = issue_admin_jit_token(users, active_jit, "adm-1", "Secret!123")
    jit_token = issued["jit_token"]
    assert active_jit and next(iter(active_jit.values())).endswith("|mem")

    # Redis recovers before consumption: token issued during outage still works ONCE, then replay fails
    flaky.down = False
    flaky.using_fallback = False
    assert consume_admin_jit_token(active_jit, jit_token, "adm-1")
    with pytest.raises(HTTPException) as exc:
        consume_admin_jit_token(active_jit, jit_token, "adm-1")
    assert exc.value.status_code == 403


def test_pending_sweeper_detects_silent_poison_backoff_and_drains_healthy_tickets() -> None:
    now = datetime(2026, 11, 16, 6, 0, 0, tzinfo=timezone.utc)
    older_ts = (now - timedelta(seconds=120)).isoformat()
    newer_ts = (now - timedelta(seconds=30)).isoformat()
    store: dict[str, dict] = {
        "healthy-older": {"id": "healthy-older", "status": "acknowledged", "triage_status": "pending", "created_at": older_ts},
    }
    for idx in range(20):
        tid = f"silent-poison-{idx:02d}"
        store[tid] = {"id": tid, "status": "acknowledged", "triage_status": "pending", "created_at": newer_ts}

    tried: list[str] = []

    async def _silent_fail_or_complete(tid: str) -> None:
        tried.append(tid)
        if tid == "healthy-older":
            store[tid]["triage_status"] = "completed"
        # Silent poison returns without raising while leaving triage_status == 'pending'

    recovered = asyncio.run(
        drain_pending_triage_cycle(store, _silent_fail_or_complete, min_age_s=15.0, max_batch=20, now_epoch=now.timestamp())
    )
    assert recovered >= 1
    assert store["healthy-older"]["triage_status"] == "completed"
    # During 30s cooldown, silent-poison tickets are skipped rather than hammering Laya/Postgres
    tried.clear()
    asyncio.run(
        recover_pending_triage_tickets(store, _silent_fail_or_complete, min_age_s=15.0, max_batch=20, now_epoch=now.timestamp() + 10.0)
    )
    assert tried == []


def test_multiworker_sos_broadcast_survives_disabled_redis_pubsub(isolated_state: Path, monkeypatch) -> None:
    from backend.app import presence_service
    from backend.app.config import get_settings

    class _FakeRemoteTransport:
        is_configured = True

        def execute_command(self, *cmd, **_kwargs):
            verb = str(cmd[0]).lower()
            if verb == "del":
                verb = "delete"
            fn = getattr(redis_client.memory_store, verb, None)
            return fn(*cmd[1:]) if callable(fn) else "OK"

        def execute_batch(self, cmds):
            return [self.execute_command(*c) for c in cmds]

    # 1. REST-only Redis without REDIS_URL must not falsely claim Pub/Sub subscription is active
    monkeypatch.setenv("UPSTASH_REDIS_REST_URL", "https://example.upstash.io")
    monkeypatch.setenv("UPSTASH_REDIS_REST_TOKEN", "tok")
    monkeypatch.setenv("REDIS_URL", "")
    monkeypatch.setenv("REDIS_PUBSUB_ENABLED", "true")
    get_settings.cache_clear()
    with TestClient(main.app) as client:
        monkeypatch.setattr(redis_client, "_force_memory", False)
        monkeypatch.setattr(redis_client, "using_fallback", False)
        monkeypatch.setattr(redis_client, "transport", _FakeRemoteTransport())
        assert is_remote_pubsub_enabled(get_settings()) is False

        # 2. Even with REDIS_PUBSUB_ENABLED=false, worker-2 WS listener lease triggers SOS immediate broadcast
        monkeypatch.setenv("REDIS_PUBSUB_ENABLED", "false")
        get_settings.cache_clear()
        sync_worker_ws_presence(True, worker_id="worker-remote-2")
        assert has_remote_ws_workers() is True

        sos_remote_ws = client.post(
            "/api/sos",
            json={"latitude": -6.364, "longitude": 106.828, "location_source": "gps"},
        )
        assert sos_remote_ws.status_code == 201
        assert sos_remote_ws.json()["status"] == "broadcast"

        # 3. Even if remote Redis is completely unavailable, online responder presence promotes SOS
        sync_worker_ws_presence(False, worker_id="worker-remote-2")
        assert redis_client.zrange(WS_WORKERS_KEY, 0, -1) == []
        monkeypatch.setattr(redis_client, "_force_memory", True)
        presence_service.presence_service.update_location(
            {"id": "usr_vol_ahmad", "username": "vol-ahmad", "role": "volunteer"},
            latitude=-6.364, longitude=106.828, location_source="gps",
        )
        assert has_active_cluster_responders() is True
        sos_presence = client.post(
            "/api/sos",
            json={"latitude": -6.3641, "longitude": 106.8281, "location_source": "gps"},
        )
        assert sos_presence.status_code == 201
        assert sos_presence.json()["status"] == "broadcast"
