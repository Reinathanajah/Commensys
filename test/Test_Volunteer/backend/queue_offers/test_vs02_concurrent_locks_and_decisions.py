from __future__ import annotations
import os

import asyncio
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from backend.app import main
from .conftest import create_volunteer, login


def test_concurrent_multi_volunteer_accept_and_same_actor_atomic_409(isolated_env: Path, monkeypatch) -> None:
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        vol_token, vol_id = login(client, "ahmad@commensys.local", "ahmadrelawan2026")
        adm_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        vol2_token, vol2_id = create_volunteer(
            client, adm_token, "vol-lock-2", "Volunteer2Pass!", "+6281200030003"
        )

        # Multi-volunteer offer targeting [vol2_id, vol_id] keeps both open
        tid = client.post(
            "/api/sos",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={"category": "accident", "description": "Tabrakan gerbang UI", "latitude": -6.3641, "longitude": 106.8289, "location_source": "gps"},
        ).json()["id"]
        off = client.post(
            f"/api/incidents/{tid}/offer",
            headers={"Authorization": f"Bearer {adm_token}"},
            json={"volunteer_refs": [vol2_id, vol_id]},
        )
        assert off.status_code == 200
        assert set(off.json()["offered_to_list"]) == {vol2_id, vol_id}

    # Delay commit to verify atomic lock across concurrent requests
    orig_commit = main._commit

    async def delayed_commit(*args, **kwargs):
        await asyncio.sleep(0.05)
        return await orig_commit(*args, **kwargs)

    monkeypatch.setattr(main, "_commit", delayed_commit)

    async def _run_multi_accept() -> list[httpx.Response]:
        transport = httpx.ASGITransport(app=main.app)
        async with httpx.AsyncClient(transport=transport, base_url="http://testserver") as async_client:
            return await asyncio.gather(
                async_client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {vol_token}"}),
                async_client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {vol2_token}"}),
            )

    r1, r2 = asyncio.run(_run_multi_accept())
    assert [r1.status_code, r2.status_code] == [200, 200]
    assert set(main._store[tid]["accepted_volunteer_ids"]) == {vol_id, vol2_id}
    offer_statuses = {o["volunteer_ref"]: o["status"] for o in main._store[tid]["offers"]}
    assert offer_statuses[vol_id] == "accepted"
    assert offer_statuses[vol2_id] == "accepted"
    assert "superseded" not in offer_statuses.values()

    # Active volunteer holding `tid` gets 409 on another event; unencumbered vol3 duplicate race atomically returns [200, 409]
    with TestClient(main.app) as client:
        rep2 = client.post(
            "/api/users",
            headers={"Authorization": f"Bearer {adm_token}"},
            json={"username": "rep-lock-2", "password": "Reporter2Pass!", "role": "reporter", "phone": "+6281200030004"},
        )
        assert rep2.status_code == 201
        vol3 = client.post(
            "/api/users",
            headers={"Authorization": f"Bearer {adm_token}"},
            json={"username": "vol-lock-3", "password": "Volunteer3Pass!", "role": "volunteer", "phone": "+6281200030006"},
        )
        assert vol3.status_code == 201
        vol3_token, _ = login(client, "vol-lock-3", "Volunteer3Pass!")
        rep2_token, _ = login(client, "rep-lock-2", "Reporter2Pass!")
        tid2_resp = client.post(
            "/api/sos",
            headers={"Authorization": f"Bearer {rep2_token}"},
            json={"category": "medical", "description": "Pingsan perpustakaan", "latitude": -6.365, "longitude": 106.827, "location_source": "gps"},
        )
        assert tid2_resp.status_code == 201
        tid2 = tid2_resp.json()["id"]
        blocked_second = client.post(f"/api/incidents/{tid2}/accept", headers={"Authorization": f"Bearer {vol_token}"})
        assert blocked_second.status_code == 409

    async def _run_same_actor_race() -> list[httpx.Response]:
        transport = httpx.ASGITransport(app=main.app)
        async with httpx.AsyncClient(transport=transport, base_url="http://testserver") as async_client:
            return await asyncio.gather(
                async_client.post(f"/api/incidents/{tid2}/accept", headers={"Authorization": f"Bearer {vol3_token}"}),
                async_client.post(f"/api/incidents/{tid2}/accept", headers={"Authorization": f"Bearer {vol3_token}"}),
            )

    dup1, dup2 = asyncio.run(_run_same_actor_race())
    assert sorted([dup1.status_code, dup2.status_code]) == [200, 409]

    # Reject after accept returns 409; abandon releases vol2 while keeping vol_id active
    with TestClient(main.app) as client:
        assert client.post(f"/api/incidents/{tid}/reject", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 409
        ab = client.post(f"/api/incidents/{tid}/abandon", headers={"Authorization": f"Bearer {vol2_token}"}, json={"note": "Batal jalan"})
        assert ab.status_code == 200
        assert vol2_id not in main._store[tid]["accepted_volunteer_ids"]
        assert vol_id in main._store[tid]["accepted_volunteer_ids"]

        # Resolve blocks further offers with 409 Conflict & queue orders newest-first
        assert client.post(f"/api/incidents/{tid}/resolve", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 200
        assert client.post(f"/api/incidents/{tid}/offer", headers={"Authorization": f"Bearer {adm_token}"}, json={"volunteer_ref": vol2_id}).status_code == 409
        rep3 = client.post(
            "/api/users",
            headers={"Authorization": f"Bearer {adm_token}"},
            json={"username": "rep-lock-3", "password": "Reporter3Pass!", "role": "reporter", "phone": "+6281200030005"},
        )
        assert rep3.status_code == 201
        rep3_token, _ = login(client, "rep-lock-3", "Reporter3Pass!")
        with client.websocket_connect("/ws/alerts"):
            older = client.post("/api/sos", headers={"Authorization": f"Bearer {rep_token}"}, json={"category": "fire", "description": "Older", "latitude": -6.361, "longitude": 106.821, "location_source": "gps"}).json()["id"]
            newer = client.post("/api/sos", headers={"Authorization": f"Bearer {rep3_token}"}, json={"category": "fire", "description": "Newer", "latitude": -6.362, "longitude": 106.822, "location_source": "gps"}).json()["id"]
            q = [t["id"] for t in client.get("/api/volunteer/tasks?include_broadcast=true", headers={"Authorization": f"Bearer {vol_token}"}).json()]
            assert q.index(newer) < q.index(older)


def test_claim_alias_unlocks_exact_coords_and_resolve_clears_active_queue(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        vol_token, _ = login(client, "ahmad@commensys.local", "ahmadrelawan2026")

        tid = client.post(
            "/api/sos",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={"category": "fire", "description": "Api dapur", "latitude": -6.364912, "longitude": 106.829412, "location_source": "gps"},
        ).json()["id"]

        claim = client.post(f"/api/incidents/{tid}/claim", headers={"Authorization": f"Bearer {vol_token}"})
        assert claim.status_code == 200
        assert claim.json()["location_precision"] == "exact"
        assert claim.json()["latitude"] == -6.364912

        tasks = client.get(
            "/api/volunteer/tasks?from_lat=-6.3635&from_lng=106.8256",
            headers={"Authorization": f"Bearer {vol_token}"},
        ).json()
        assert len(tasks) == 1
        assert tasks[0]["offer_status"] == "accepted"
        assert tasks[0]["location_precision"] == "exact"
        assert isinstance(tasks[0]["distance_m_estimate"], float)

        res = client.post(f"/api/incidents/{tid}/resolve", headers={"Authorization": f"Bearer {vol_token}"}, json={"note": "Padam"})
        assert res.status_code == 200 and res.json()["status"] == "resolved"
        assert client.get("/api/volunteer/tasks", headers={"Authorization": f"Bearer {vol_token}"}).json() == []
