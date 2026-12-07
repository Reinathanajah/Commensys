"""Verification of Part B Redis invariants: union conflict healing, O(1) purge, blocks, georadius, debounce & ARC-01..04."""

from __future__ import annotations

import json
import time

from fastapi.testclient import TestClient

from backend.app import auth_service, main
from backend.app.auth.otp_service import OtpChallenge, store_challenge
from backend.app.cache import (
    CanonicalFallbackStore,
    HOT_CACHE_KEYS,
    canonical_fallback_store,
    execute_user_footprint_purge,
    get_active_broadcast,
    redis_client,
)
from backend.app.persistence.health_probes import cached_probe_sync, reset_probe_cache


def test_union_conflict_heals_newest_epoch_and_prunes_geo_and_zset_ghosts() -> None:
    store = CanonicalFallbackStore(client=redis_client)
    now = time.time()

    redis_client.zadd("active_users", int((now - 600) * 1000), "usr_stale_ghost")
    redis_client.geoadd("active_users:geo", 106.827, -6.364, "usr_stale_ghost")

    stale_canon = [{
        "user_id": "usr_conflict", "username": "c", "display_name": "C", "role": "volunteer",
        "latitude": -6.364, "longitude": 106.827, "updated_epoch": now - 200.0, "is_online": True,
    }]
    store.record_live_presence({
        "user_id": "usr_conflict", "username": "c", "display_name": "C", "role": "volunteer",
        "latitude": -6.365, "longitude": 106.828, "updated_epoch": now - 5.0, "is_online": True,
    })
    # Simulate cold Redis after restart before union read
    redis_client.delete("active_users", "active_users:geo", "live:user:usr_conflict")

    resolved = store.resolve_active_presences(stale_canon, cutoff_epoch=now - 300.0)
    assert [r["user_id"] for r in resolved] == ["usr_conflict"]
    healed = json.loads(redis_client.get("live:user:usr_conflict") or "{}")
    assert abs(float(healed["updated_epoch"]) - (now - 5.0)) < 1.0
    assert "usr_stale_ghost" not in redis_client.zrange("active_users", 0, -1)
    assert redis_client.geopos("active_users:geo", "usr_stale_ghost") == [None]


def test_footprint_purge_single_pipeline_and_cleans_challenge_id_keys(monkeypatch) -> None:
    store = CanonicalFallbackStore(client=redis_client)
    reg: dict[str, OtpChallenge] = {}
    ch = OtpChallenge(
        challenge_id="ch_purge_1", purpose="login", user_id="usr_purge", email="purge@example.com",
        username="purgeuser", otp_code="112233", expires_at=time.time() + 120,
        lookup_keys=("ch_purge_1", "purge@example.com"),
    )
    store_challenge(reg, ch)
    store.record_live_presence({
        "user_id": "usr_purge", "username": "purgeuser", "display_name": "Purge", "role": "reporter",
        "latitude": -6.364, "longitude": 106.827, "updated_epoch": time.time(), "is_online": True,
    })
    assert redis_client.get("otp:login:ch_purge_1") == "112233"

    exec_calls = 0
    orig_pipeline = redis_client.pipeline

    def _counting_pipeline():
        pipe = orig_pipeline()
        orig_exec = pipe.execute

        def _wrapped():
            nonlocal exec_calls
            exec_calls += 1
            return orig_exec()

        pipe.execute = _wrapped  # type: ignore[method-assign]
        return pipe

    monkeypatch.setattr(redis_client, "pipeline", _counting_pipeline)
    execute_user_footprint_purge(store, "usr_purge")
    # 1 read pipeline (smembers tracked keys + user-sessions) + 1 revoke + 1 purge pipeline; zero remove_live_presence duplicate
    assert exec_calls <= 3
    assert redis_client.get("otp:login:ch_purge_1") is None
    assert redis_client.get("otp:payload:ch_purge_1") is None
    assert redis_client.get("otp:login:usr_purge") is None
    assert HOT_CACHE_KEYS == ("cache:directory:members",)


def test_probe_debounce_cache_prevents_hammering() -> None:
    reset_probe_cache()
    calls = 0

    def _expensive() -> str:
        nonlocal calls
        calls += 1
        return f"res-{calls}"

    assert cached_probe_sync(("k",), _expensive, ttl_s=1.0) == "res-1"
    assert cached_probe_sync(("k",), _expensive, ttl_s=1.0) == "res-1"
    assert calls == 1


def test_directory_block_nearby_georadius_and_arc_01_04_invariants() -> None:
    with TestClient(main.app) as client:
        rep_tok = auth_service.auth_service.authenticate(identifier="wahibjosh", password="joshwahib")["access_token"]
        adm_tok = auth_service.auth_service.authenticate(identifier="The-Chosen-One", password="J0sh_j*l3K_G4nt3ng")["access_token"]
        vol1_tok = auth_service.auth_service.authenticate(identifier="vol-ahmad", password="ahmadrelawan2026")["access_token"]
        vol2 = auth_service.auth_service.create_managed_user(
            username="vol_budi", email="budi@commensys.local", phone="+628139990001", password="budipassword1", role="volunteer"
        )
        vol2_tok = auth_service.auth_service.authenticate(identifier="vol_budi", password="budipassword1")["access_token"]
        rep_h = {"Authorization": f"Bearer {rep_tok}"}
        adm_h = {"Authorization": f"Bearer {adm_tok}"}
        v1_h = {"Authorization": f"Bearer {vol1_tok}"}
        v2_h = {"Authorization": f"Bearer {vol2_tok}"}

        # Wire check: georadius active_users:geo -> GET /api/presence/nearby sorted nearest first
        assert client.post("/api/presence/location", headers=v1_h, json={"latitude": -6.3640, "longitude": 106.8270, "location_source": "gps"}).status_code == 200
        assert client.post("/api/presence/location", headers=v2_h, json={"latitude": -6.3700, "longitude": 106.8270, "location_source": "gps"}).status_code == 200
        nearby = client.get("/api/presence/nearby", headers=adm_h, params={"latitude": -6.3640, "longitude": 106.8270, "radius_m": 2000, "role": "volunteer"})
        assert nearby.status_code == 200
        assert [u["user_id"] for u in nearby.json()] == ["usr_vol_ahmad", vol2["id"]]

        # Rule C (I11-ARC-01): active broadcast lock + Rule B multi-volunteer SETS (I11-ARC-02 & 04)
        sos1 = client.post("/api/sos", headers={**rep_h, "Idempotency-Key": "k1"}, json={"latitude": -6.364, "longitude": 106.827, "location_source": "gps"})
        assert sos1.status_code == 201
        tid = sos1.json()["id"]
        assert get_active_broadcast("usr_wahibjosh") == tid
        assert client.post("/api/sos", headers={**rep_h, "Idempotency-Key": "k2"}, json={"latitude": -6.364, "longitude": 106.827, "location_source": "gps"}).status_code == 409

        off = client.post(f"/api/incidents/{tid}/offer", headers=adm_h, json={"volunteer_refs": ["usr_vol_ahmad", vol2["id"]]})
        assert off.status_code == 200
        assert set(redis_client.smembers(f"incident:offered:{tid}")) == {"usr_vol_ahmad", vol2["id"]}
        assert client.post(f"/api/incidents/{tid}/accept", headers=v1_h, json={}).status_code == 200
        assert "usr_vol_ahmad" in redis_client.smembers(f"incident:accepted:{tid}")
        assert tid in redis_client.smembers("volunteer:tasks:active")
        assert client.post(f"/api/incidents/{tid}/accept", headers=v2_h, json={}).status_code == 200
        assert set(redis_client.smembers(f"incident:accepted:{tid}")) == {"usr_vol_ahmad", vol2["id"]}

        # I11-ARC-03: Purge vol1 removes ONLY vol1 from incident SETs
        execute_user_footprint_purge(canonical_fallback_store, "usr_vol_ahmad")
        assert redis_client.smembers(f"incident:accepted:{tid}") == [vol2["id"]]

        # Resolve releases Rule C lock & cleans incident SETs
        assert client.post(f"/api/incidents/{tid}/resolve", headers=v2_h, json={}).status_code == 200
        assert get_active_broadcast("usr_wahibjosh") is None
        assert tid not in redis_client.smembers("volunteer:tasks:active")

        # I11-HOLE-02: Block hides target in /api/users/directory & unblock restores it
        assert client.post(f"/api/users/{vol2['id']}/block", headers=rep_h).status_code == 200
        assert vol2["id"] not in {u["id"] for u in client.get("/api/users/directory", headers=rep_h).json()}
        assert client.delete(f"/api/users/{vol2['id']}/block", headers=rep_h).status_code == 200
        assert vol2["id"] in {u["id"] for u in client.get("/api/users/directory", headers=rep_h).json()}
