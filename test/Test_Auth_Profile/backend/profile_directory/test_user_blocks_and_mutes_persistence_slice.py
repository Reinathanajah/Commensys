"""Tests for durable user_blocks/user_mutes persistence, Lua atomicity, WS delivery, and See Profile call gating."""

from __future__ import annotations

import asyncio
from dataclasses import replace
from typing import Any

from backend.app import main
from backend.app.cache import canonical_fallback_store, execute_user_footprint_purge, redis_client
from backend.app.realtime.broadcaster import IncidentBroadcaster
from backend.app.realtime.broadcaster import SubscriberMeta
from backend.app.routers.runtime import bind_router_runtime, get_router_runtime
from fastapi.testclient import TestClient

from .conftest import auth_headers, register_and_verify_user


class _DummyWs:
    def __init__(self) -> None:
        self.frames: list[dict[str, Any]] = []

    async def send_json(self, data: dict[str, Any]) -> None:
        self.frames.append(data)


def _post_incident(client: TestClient, headers: dict[str, str], title: str) -> str:
    res = client.post(
        "/api/incidents",
        headers=headers,
        json={
            "title": title, "description": "Butuh koordinasi warga.", "category": "facility",
            "latitude": -6.364, "longitude": 106.828, "location_source": "gps", "severity": "medium",
        },
    )
    assert res.status_code == 201, res.text
    return str(res.json()["id"])


def test_user_mute_and_block_validation_and_durable_sqlite_reload(client: TestClient) -> None:
    alice = register_and_verify_user(client, username="alice_rel1", phone="+628111110001", email="alicer1@commensys.local", password="PassRel1!")
    bob = register_and_verify_user(client, username="bob_rel2", phone="+628111110002", email="bobr2@commensys.local", password="PassRel2!")
    alice_id, bob_id = alice["user"]["id"], bob["user"]["id"]
    alice_h, bob_h = auth_headers(alice["access_token"]), auth_headers(bob["access_token"])

    assert client.get("/api/users/relations").status_code == 401
    assert client.post("/api/users/usr_nobody_999/mute", headers=bob_h).status_code == 404
    assert client.post(f"/api/users/{bob_id}/mute", headers=bob_h).status_code == 422
    assert client.post(f"/api/users/{bob_id}/block", headers=bob_h).status_code == 422

    t_alice = _post_incident(client, alice_h, "Tiang Kabel Miring")

    # 1. Mute triggers monotonic Lua version increment, persists to SQLite, and heals Redis after full wipe
    m1 = client.post(f"/api/users/{alice_id}/mute", headers=bob_h)
    assert m1.status_code == 200 and m1.json()["muted"] is True and m1.json()["version"] >= 1
    assert alice_id in redis_client.smembers(f"mutes:muter:{bob_id}")

    canonical_fallback_store.clear()
    redis_client.delete(f"mutes:muter:{bob_id}", f"mutes:muted:{alice_id}")
    assert main._require_store().load_user_mutes() == [(bob_id, alice_id)]  # noqa: SLF001
    canonical_fallback_store.bind_relations_store(main._require_store())  # noqa: SLF001

    rels_bob = client.get("/api/users/relations", headers=bob_h).json()
    assert alice_id in rels_bob["muted_users"]
    assert alice_id in redis_client.smembers(f"mutes:muter:{bob_id}")
    assert all(i["id"] != t_alice for i in client.get("/api/incidents", headers=bob_h).json())
    assert all(i["id"] != t_alice for i in client.get("/api/incidents/recommended", headers=bob_h).json())
    assert all(i["id"] != t_alice for i in client.get("/api/notifications", headers=bob_h).json()["items"])

    m2 = client.delete(f"/api/users/{alice_id}/mute", headers=bob_h)
    assert m2.status_code == 200 and m2.json()["muted"] is False and m2.json()["version"] > m1.json()["version"]
    assert any(i["id"] == t_alice for i in client.get("/api/incidents", headers=bob_h).json())

    # 2. Block call (All) persists globally, redacts reporter_phone, keeps events visible so users can meet on future events,
    #    and silently shadow-drops direct calls without revealing block status to blocked caller
    t_bob = _post_incident(client, bob_h, "Pipa Bocor Jalan C")
    b1 = client.post(f"/api/users/{bob_id}/block", headers=alice_h)
    assert b1.status_code == 200 and b1.json()["blocked"] is True

    canonical_fallback_store.clear()
    redis_client.delete(f"blocks:blocker:{alice_id}", f"blocks:blocked:{bob_id}", f"relation:version:{alice_id}", f"relation:version:{bob_id}")
    canonical_fallback_store.bind_relations_store(main._require_store())  # noqa: SLF001
    assert bob_id in client.get("/api/users/relations", headers=alice_h).json()["blocked_users"]
    assert any(i["id"] == t_bob for i in client.get("/api/incidents", headers=alice_h).json())
    assert any(i["id"] == t_alice for i in client.get("/api/incidents", headers=bob_h).json())

    prof = client.get(f"/api/incidents/{t_alice}/reporter-profile", headers=bob_h).json()
    assert prof["reporter_phone"] is None
    assert prof["can_call"] is True and prof["is_blocked_by_reporter"] is False

    assert client.delete(f"/api/users/{bob_id}/block", headers=alice_h).status_code == 200
    unblocked_prof = client.get(f"/api/incidents/{t_alice}/reporter-profile", headers=bob_h).json()
    assert unblocked_prof["reporter_phone"] == "+628111110001" and unblocked_prof["can_call"] is True

    # Footprint purge cleans relation SETs and revokes tokens cleanly
    assert client.post(f"/api/users/{bob_id}/block", headers=alice_h).status_code == 200
    execute_user_footprint_purge(canonical_fallback_store, alice_id)
    assert bob_id not in redis_client.smembers(f"blocks:blocker:{alice_id}")
    assert client.get("/api/users/relations", headers=alice_h).status_code == 401


def test_relations_realtime_ws_fanout_and_mute_drop(client: TestClient) -> None:
    alice = register_and_verify_user(client, username="alice_ws1", phone="+628122220001", email="alicew1@commensys.local", password="PassWsRel1!")
    bob = register_and_verify_user(client, username="bob_ws2", phone="+628122220002", email="bobw2@commensys.local", password="PassWsRel2!")
    alice_id, bob_id = alice["user"]["id"], bob["user"]["id"]
    alice_h, bob_h = auth_headers(alice["access_token"]), auth_headers(bob["access_token"])

    rt = get_router_runtime()
    probe = IncidentBroadcaster()
    alice_ws, bob_ws = _DummyWs(), _DummyWs()

    async def _seed_sockets() -> None:
        await probe.register(alice_ws, meta=SubscriberMeta(user_id=alice_id, role="reporter", latitude=-6.364, longitude=106.828))
        await probe.register(bob_ws, meta=SubscriberMeta(user_id=bob_id, role="volunteer", latitude=-6.364, longitude=106.828))

    asyncio.run(_seed_sockets())
    bind_router_runtime(replace(rt, broadcaster=probe))
    try:
        # Block call emits user.relation_updated ('block' -> alice) without leaking blocked_by to bob, while keeping event feed open
        assert client.post(f"/api/users/{bob_id}/block", headers=alice_h).status_code == 200
        assert any(f.get("type") == "user.relation_updated" and f.get("relation") == "block" and f.get("active") is True for f in alice_ws.frames)
        assert not any(f.get("relation") == "blocked_by" for f in bob_ws.frames)

        event_frame = {"type": "incident.created", "incident": {"id": "INC-WS-1", "reporter_ref": alice_id}, "_scope": {"center_lat": -6.364, "center_lng": 106.828, "radius_m": 5000.0, "reporter_ref": alice_id}}
        assert asyncio.run(probe.send(event_frame)) == 2

        # Muting alice drops incident.created WS delivery specifically for bob while alice retains her own frame
        assert client.post(f"/api/users/{alice_id}/mute", headers=bob_h).status_code == 200
        alice_ws.frames.clear()
        bob_ws.frames.clear()
        assert asyncio.run(probe.send(event_frame)) == 1
        assert len(alice_ws.frames) == 1 and bob_ws.frames == []
    finally:
        bind_router_runtime(rt)


def test_relation_lookups_memoize_store_hydration_across_ticket_loops(monkeypatch) -> None:
    calls = {"blocks": 0, "mutes": 0}

    class _CountingStore:
        def __init__(self) -> None:
            self.blocks = {("u_rep_1", "u_vol_1")}
            self.mutes = {("u_vol_1", "u_rep_2")}

        def load_user_blocks(self) -> list[tuple[str, str]]:
            calls["blocks"] += 1
            return sorted(self.blocks)

        def load_user_mutes(self) -> list[tuple[str, str]]:
            calls["mutes"] += 1
            return sorted(self.mutes)

        def upsert_user_block(self, a: str, b: str) -> None: self.blocks.add((a, b))
        def delete_user_block(self, a: str, b: str) -> None: self.blocks.discard((a, b))
        def upsert_user_mute(self, a: str, b: str) -> None: self.mutes.add((a, b))
        def delete_user_mute(self, a: str, b: str) -> None: self.mutes.discard((a, b))

    from backend.app.cache import CanonicalFallbackStore
    from backend.app.cache.redis_client import RedisClientProxy

    proxy = RedisClientProxy()
    proxy.reset_for_tests()
    fallback = CanonicalFallbackStore(proxy)
    sismember_calls = 0
    orig_sismember = proxy.sismember

    def _tracked_sismember(key: str, member: Any) -> int:
        nonlocal sismember_calls
        sismember_calls += 1
        return orig_sismember(key, member)

    monkeypatch.setattr(proxy, "sismember", _tracked_sismember)
    store = _CountingStore()
    fallback.bind_relations_store(store)
    assert calls == {"blocks": 1, "mutes": 1}

    for idx in range(25):
        assert fallback.is_blocked_pair(f"rep_{idx}", "u_vol_1") is False
        assert fallback.is_muted_user("u_vol_1", f"rep_{idx}") is False
    assert fallback.is_blocked_pair("u_rep_1", "u_vol_1") is True
    assert fallback.is_blocked_pair("u_vol_1", "u_rep_1") is True
    assert fallback.is_muted_user("u_vol_1", "u_rep_2") is True
    assert calls == {"blocks": 1, "mutes": 1}
    assert sismember_calls == 0

    fallback.unrecord_block("u_rep_1", "u_vol_1")
    assert fallback.is_blocked_pair("u_rep_1", "u_vol_1") is False

