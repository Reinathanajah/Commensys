"""Bagian 04 tests: OSRM routing/fallback, bidirectional telemetry, and dummy users CRUD."""

from __future__ import annotations
import os

import asyncio
from typing import Any

import httpx
import pytest
from fastapi.testclient import TestClient

from backend.app import config, presence_service, routing_service
from backend.app.main import app


def _login(client: TestClient, username: str, password: str) -> str:
    resp = client.post("/api/auth/login", json={"username_or_email": username, "password": password})
    assert resp.status_code == 200, resp.text
    return resp.json()["access_token"]


def _auth_header(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def test_routing_service_stub_osrm_and_fallback(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("OSRM_BASE_URL", "")
    config.get_settings.cache_clear()
    with pytest.raises(routing_service.RouteUnavailable):
        asyncio.run(
            routing_service.estimate_route(
                {"latitude": -6.36, "longitude": 106.82},
                {"latitude": -6.37, "longitude": 106.83},
                assignment_accepted=False,
            )
        )

    stub = asyncio.run(
        routing_service.estimate_route(
            {"latitude": -6.36, "longitude": 106.82},
            {"latitude": -6.37, "longitude": 106.83},
            assignment_accepted=True,
        )
    )
    assert stub["source"] == "straight_line_stub"
    assert stub["estimate_only"] is True
    assert len(stub["points"]) == 2

    class _FakeAsyncClient:
        def __init__(self, *args: Any, **kwargs: Any) -> None:
            pass

        async def __aenter__(self) -> _FakeAsyncClient:
            return self

        async def __aexit__(self, *args: Any) -> None:
            return None

        async def get(self, url: str, params: dict[str, Any] | None = None) -> httpx.Response:
            return httpx.Response(
                200,
                json={
                    "code": "Ok",
                    "routes": [
                        {
                            "distance": 1820.5,
                            "duration": 240.0,
                            "geometry": {"type": "LineString", "coordinates": [[106.82, -6.36], [106.825, -6.365], [106.83, -6.37]]},
                            "legs": [{"steps": [{"name": "Jl. Margonda Raya", "distance": 1200, "duration": 160, "maneuver": {"type": "turn", "modifier": "right", "location": [106.825, -6.365]}}]}],
                        },
                        {
                            "distance": 2100.0,
                            "duration": 295.0,
                            "geometry": {"type": "LineString", "coordinates": [[106.82, -6.36], [106.83, -6.37]]},
                            "legs": [{"steps": []}],
                        },
                    ],
                },
            )

    monkeypatch.setenv("OSRM_BASE_URL", "http://osrm.local:5000")
    config.get_settings.cache_clear()
    monkeypatch.setattr("backend.app.routing.osrm_client.httpx.AsyncClient", _FakeAsyncClient)
    osrm_res = asyncio.run(
        routing_service.estimate_route(
            {"latitude": -6.36, "longitude": 106.82},
            {"latitude": -6.37, "longitude": 106.83},
            assignment_accepted=True,
        )
    )
    assert osrm_res["source"] == "osrm"
    assert osrm_res["estimate_only"] is False
    assert len(osrm_res["routes"]) == 2
    assert osrm_res["points"][1] == [-6.365, 106.825]
    assert osrm_res["steps"][0]["name"] == "Jl. Margonda Raya"

    class _NoRouteClient(_FakeAsyncClient):
        async def get(self, url: str, params: dict[str, Any] | None = None) -> httpx.Response:
            return httpx.Response(200, json={"code": "NoRoute", "routes": []})

    monkeypatch.setattr("backend.app.routing.osrm_client.httpx.AsyncClient", _NoRouteClient)
    fb = asyncio.run(
        routing_service.estimate_route(
            {"latitude": -6.36, "longitude": 106.82},
            {"latitude": -6.37, "longitude": 106.83},
            assignment_accepted=True,
        )
    )
    assert fb["source"] == "straight_line_fallback"
    assert fb["fallback_reason"] == "osrm_noroute"
    config.get_settings.cache_clear()


def test_routes_preview_and_two_account_responder_location() -> None:
    with TestClient(app) as client:
        rep_token = _login(client, "wahibjosh", "joshwahib")
        vol_token = _login(client, "vol-ahmad", "ahmadrelawan2026")
        admin_token = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        created = client.post(
            "/api/sos",
            headers=_auth_header(rep_token),
            json={"latitude": -6.364991, "longitude": 106.827149, "accuracy_m": 8, "description": "Need help", "location_source": "gps"},
        )
        assert created.status_code == 201
        ticket_id = created.json()["id"]

        preview_pre = client.get(
            f"/api/volunteer/tasks/{ticket_id}/route-preview",
            headers=_auth_header(vol_token),
            params={"from_lat": -6.360, "from_lng": 106.820},
        )
        assert preview_pre.status_code == 200
        assert preview_pre.json()["coordinate_precision"] == "coarse"

        resp_pre = client.get(f"/api/incidents/{ticket_id}/responder-location", headers=_auth_header(rep_token))
        assert resp_pre.status_code == 200
        assert resp_pre.json()["assigned"] is False

        jit = client.post("/api/auth/jit", headers=_auth_header(admin_token), json={"password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")}).json()["jit_token"]
        assert client.post(
            f"/api/incidents/{ticket_id}/offer",
            headers={**_auth_header(admin_token), "X-Jit-Token": jit},
            json={"volunteer_ref": "usr_vol_ahmad"},
        ).status_code == 200
        assert client.post(f"/api/incidents/{ticket_id}/accept", headers=_auth_header(vol_token)).status_code == 200

        preview_post = client.get(
            f"/api/volunteer/tasks/{ticket_id}/route-preview",
            headers=_auth_header(vol_token),
            params={"from_lat": -6.360, "from_lng": 106.820},
        )
        assert preview_post.status_code == 200
        assert preview_post.json()["coordinate_precision"] == "exact"

        # Volunteer pushes live position near ticket (within 25m) -> reporter sees exact arrived telemetry
        p_upd = client.post(
            "/api/presence/location",
            headers=_auth_header(vol_token),
            json={
                "latitude": -6.36498,
                "longitude": 106.82714,
                "location_source": "gps",
                "heading": 45.0,
                "speed_mps": 4.2,
                "incident_id": ticket_id,
            },
        )
        assert p_upd.status_code == 200
        assert p_upd.json()["heading"] == 45.0

        rep_track = client.get(f"/api/incidents/{ticket_id}/responder-location", headers=_auth_header(rep_token))
        assert rep_track.status_code == 200
        body = rep_track.json()
        assert body["assigned"] is True
        assert body["online"] is True
        assert body["arrived"] is True
        assert body["distance_m"] <= 25.0
        assert body["estimate_only"] is True
        assert body["route_source"] == "straight_line_stub"
        assert body["is_simulated"] is False

        routes_ep = client.get("/api/routes", params={"from_lat": -6.36, "from_lng": 106.82, "incident_id": ticket_id})
        assert routes_ep.status_code == 200
        assert len(routes_ep.json()["routes"]) >= 1


def test_dummy_users_crud_protection_and_cascading_delete() -> None:
    with TestClient(app) as client:
        admin_token = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        vol_token = _login(client, "vol-ahmad", "ahmadrelawan2026")

        assert client.get("/api/admin/dummy-users", headers=_auth_header(vol_token)).status_code == 403
        assert client.get("/api/admin/dummy-users", headers=_auth_header(admin_token)).json() == []

        created = client.post(
            "/api/admin/dummy-users",
            headers=_auth_header(admin_token),
            json={"username": "dummy_vol_1", "password": "secret123", "role": "volunteer", "initial_lat": -6.36, "initial_lng": 106.82},
        )
        assert created.status_code == 201
        dummy_id = created.json()["id"]
        assert created.json()["is_dummy"] is True

        dummy_jwt = _login(client, "dummy_vol_1", "secret123")
        assert client.post(
            "/api/presence/location",
            headers=_auth_header(dummy_jwt),
            json={"latitude": -6.36, "longitude": 106.82, "location_source": "simulated"},
        ).status_code == 200
        assert presence_service.presence_service.get_raw_entry(dummy_id) is not None

        assert client.patch(
            f"/api/users/{dummy_id}",
            headers=_auth_header(admin_token),
            json={"display_name": "Dummy Satu"},
        ).json()["display_name"] == "Dummy Satu"

        # Canonical accounts protected
        assert client.delete("/api/admin/dummy-users/usr_wahibjosh", headers=_auth_header(admin_token)).status_code == 403
        assert client.delete("/api/users/usr_wahibjosh", headers=_auth_header(admin_token)).status_code == 400

        # Unrelated reporter denied responder tracking on Wahib ticket
        rep_token = _login(client, "wahibjosh", "joshwahib")
        t_resp = client.post(
            "/api/sos",
            headers=_auth_header(rep_token),
            json={"latitude": -6.36, "longitude": 106.82, "accuracy_m": 10, "description": "check auth", "location_source": "gps"},
        ).json()
        assert client.get(f"/api/incidents/{t_resp['id']}/responder-location", headers=_auth_header(dummy_jwt)).status_code == 403

        # Cascading delete invalidates dummy JWT & clears presence
        deleted = client.delete(f"/api/admin/dummy-users/{dummy_id}", headers=_auth_header(admin_token))
        assert deleted.status_code == 200
        assert presence_service.presence_service.get_raw_entry(dummy_id) is None
        assert client.get("/api/auth/me", headers=_auth_header(dummy_jwt)).status_code == 401


def test_production_blocks_simulated_presence_and_get_stays_read_only(monkeypatch: pytest.MonkeyPatch) -> None:
    from backend.app.presence.device_pool import _source_rank
    from backend.app.presence.telemetry_progression import reset_telemetry_progression

    assert _source_rank("gps", 0.0) > _source_rank("network", 0.0) > _source_rank("simulated", 0.0)
    with TestClient(app) as client:
        rep_token = _login(client, "wahibjosh", "joshwahib")
        vol_token = _login(client, "vol-ahmad", "ahmadrelawan2026")
        admin_token = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        monkeypatch.setenv("APP_ENV", "production")
        config.get_settings.cache_clear()
        try:
            r_loc = client.post(
                "/api/presence/location",
                headers=_auth_header(vol_token),
                json={"latitude": -6.36, "longitude": 106.82, "location_source": "simulated"},
            )
            assert r_loc.status_code == 403
            r_hb = client.post(
                "/api/presence/heartbeat",
                headers=_auth_header(vol_token),
                json={"latitude": -6.36, "longitude": 106.82, "location_source": "simulated"},
            )
            assert r_hb.status_code == 403
        finally:
            monkeypatch.delenv("APP_ENV", raising=False)
            config.get_settings.cache_clear()

        created = client.post(
            "/api/sos",
            headers=_auth_header(rep_token),
            json={"latitude": -6.3688, "longitude": 106.8209, "accuracy_m": 8, "description": "Read-only check", "location_source": "gps"},
        ).json()
        tid = created["id"]
        jit = client.post("/api/auth/jit", headers=_auth_header(admin_token), json={"password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")}).json()["jit_token"]
        assert client.post(f"/api/incidents/{tid}/offer", headers={**_auth_header(admin_token), "X-Jit-Token": jit}, json={"volunteer_ref": "usr_vol_ahmad"}).status_code == 200
        assert client.post(f"/api/incidents/{tid}/accept", headers=_auth_header(vol_token)).status_code == 200
        assert client.post(
            "/api/presence/location",
            headers=_auth_header(vol_token),
            json={"latitude": -6.3578, "longitude": 106.8295, "location_source": "gps", "speed_mps": 13.5, "device_id": "telemetry_vol_ahmad", "incident_id": tid},
        ).status_code == 200

        reset_telemetry_progression()
        before = dict(presence_service.presence_service.get_raw_entry("usr_vol_ahmad") or {})
        assert client.get(f"/api/incidents/{tid}/responder-location", headers=_auth_header(rep_token)).status_code == 200
        assert client.get(f"/api/incidents/{tid}/participants", headers=_auth_header(rep_token)).status_code == 200
        after = dict(presence_service.presence_service.get_raw_entry("usr_vol_ahmad") or {})
        assert after.get("latitude") == before.get("latitude")
        assert after.get("longitude") == before.get("longitude")
        assert after.get("location_source") == "gps"
