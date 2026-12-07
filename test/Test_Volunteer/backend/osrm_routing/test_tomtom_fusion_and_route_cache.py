"""Unit tests for quantized TTL route cache, singleflight coalescing, and TomTom + OSRM fusion."""

from __future__ import annotations

import asyncio
import json
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from backend.app import config, main
from backend.app.routing import osrm_client
from backend.app.routing.route_cache import clear_route_cache
from .conftest import login


def test_tomtom_fusion_and_quantized_cache_hit(isolated_env: Path, monkeypatch) -> None:
    clear_route_cache()
    monkeypatch.setenv("COMMENSYS_TEST_ROUTE_CACHE", "1")
    monkeypatch.setenv("TOMTOM_API_KEY", "unit-test-tomtom-token")
    config.get_settings.cache_clear()

    osrm_calls, tt_calls = 0, 0

    def _osrm_handler(request: httpx.Request) -> httpx.Response:
        nonlocal osrm_calls
        osrm_calls += 1
        return httpx.Response(200, json={
            "code": "Ok",
            "waypoints": [{"distance": 4.2}, {"distance": 6.8}],
            "routes": [{
                "distance": 5200.0,
                "duration": 480.0,
                "geometry": {"type": "LineString", "coordinates": [[106.827, -6.364], [106.835, -6.352]]},
                "legs": [{"steps": [{"name": "Jl. Margonda Raya", "distance": 5200.0, "duration": 480.0, "maneuver": {"type": "depart", "location": [106.827, -6.364]}}]}],
            }],
        })

    def _tt_handler(request: httpx.Request) -> httpx.Response:
        nonlocal tt_calls
        tt_calls += 1
        assert "unit-test-tomtom-token" in str(request.url)
        return httpx.Response(200, json={
            "routes": [{
                "summary": {
                    "lengthInMeters": 5300,
                    "travelTimeInSeconds": 780,
                    "noTrafficTravelTimeInSeconds": 500,
                    "trafficDelayInSeconds": 280,
                },
                "legs": [{"points": [{"latitude": -6.364, "longitude": 106.827}, {"latitude": -6.352, "longitude": 106.835}]}],
            }],
        })

    async def _run_fusion() -> dict:
        return await osrm_client.query_osrm_routes(
            {"latitude": -6.36411, "longitude": 106.82711},
            {"latitude": -6.35211, "longitude": 106.83511},
            assignment_accepted=True,
            profile="driving",
            osrm_base_url="http://127.0.0.1:5000",
            transport=httpx.MockTransport(_osrm_handler),
            tomtom_transport=httpx.MockTransport(_tt_handler),
        )

    fused = asyncio.run(_run_fusion())
    assert fused["source"] == "osrm"
    assert fused["live_traffic_source"] == "osrm+tomtom"
    assert fused["traffic_delay_s"] == 280.0
    assert fused["eta_s"] > 700.0
    assert osrm_calls == 1 and tt_calls == 1

    # Quantized ~11m grid cache + asyncio singleflight coalescing without custom transports
    clear_route_cache()
    osrm_cached_calls = 0

    async def _fake_fetch(*args, **kwargs):
        nonlocal osrm_cached_calls
        osrm_cached_calls += 1
        await asyncio.sleep(0.01)
        payload = json.dumps({
            "code": "Ok",
            "waypoints": [{"distance": 3.0}, {"distance": 5.0}],
            "routes": [{
                "distance": 4100.0, "duration": 360.0,
                "geometry": {"type": "LineString", "coordinates": [[106.827, -6.364], [106.835, -6.352]]},
                "legs": [{"steps": []}],
            }],
        }).encode("utf-8")
        return httpx.Response(200, content=payload)

    monkeypatch.setenv("TOMTOM_API_KEY", "")
    config.get_settings.cache_clear()
    monkeypatch.setattr(osrm_client, "fetch_osrm_response", _fake_fetch)

    async def _run_singleflight_then_cache() -> tuple[dict, dict, dict]:
        a, b = await asyncio.gather(
            osrm_client.query_osrm_routes({"latitude": -6.36411, "longitude": 106.82711}, {"latitude": -6.35211, "longitude": 106.83511}, assignment_accepted=True, profile="driving", osrm_base_url="http://127.0.0.1:5000"),
            osrm_client.query_osrm_routes({"latitude": -6.36413, "longitude": 106.82713}, {"latitude": -6.35212, "longitude": 106.83512}, assignment_accepted=True, profile="driving", osrm_base_url="http://127.0.0.1:5000"),
        )
        c = await osrm_client.query_osrm_routes({"latitude": -6.36412, "longitude": 106.82712}, {"latitude": -6.35210, "longitude": 106.83510}, assignment_accepted=True, profile="driving", osrm_base_url="http://127.0.0.1:5000")
        return a, b, c

    r1, r2, r3 = asyncio.run(_run_singleflight_then_cache())
    assert r1["source"] == r2["source"] == r3["source"] == "osrm"
    assert osrm_cached_calls == 1
    clear_route_cache()
    config.get_settings.cache_clear()


def test_single_active_event_endpoint_blocks_second_accept(isolated_env: Path) -> None:
    import os
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        adm_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        assert client.post("/api/users", headers={"Authorization": f"Bearer {adm_token}"}, json={"username": "rep-lock-single", "password": "Reporter2Pass!", "role": "reporter", "phone": "+6281200039991"}).status_code == 201
        rep2_token, _ = login(client, "rep-lock-single", "Reporter2Pass!")
        vol_token, _ = login(client, "ahmad@commensys.local", "ahmadrelawan2026")
        t1 = client.post("/api/sos", headers={"Authorization": f"Bearer {rep_token}"}, json={"category": "fire", "description": "Api 1", "latitude": -6.36, "longitude": 106.82, "location_source": "gps"}).json()["id"]
        t2 = client.post("/api/sos", headers={"Authorization": f"Bearer {rep2_token}"}, json={"category": "medical", "description": "Api 2", "latitude": -6.361, "longitude": 106.821, "location_source": "gps"}).json()["id"]
        assert client.post(f"/api/incidents/{t1}/accept", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 200
        blocked = client.post(f"/api/incidents/{t2}/accept", headers={"Authorization": f"Bearer {vol_token}"})
        assert blocked.status_code == 409
        assert t1 in blocked.json()["detail"]
        assert client.post(f"/api/incidents/{t1}/resolve", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 200
        assert client.post(f"/api/incidents/{t2}/accept", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 200
