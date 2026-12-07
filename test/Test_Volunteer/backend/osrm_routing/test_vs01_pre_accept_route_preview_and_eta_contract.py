from __future__ import annotations
import os

from typing import Any

import httpx
from fastapi.testclient import TestClient

from backend.app import config, presence_service
from backend.app.main import app

from .conftest import auth_hdr, get_jit, login


def test_pre_accept_route_preview_privacy_eta_409_and_arrival_threshold(isolated_env, monkeypatch) -> None:
    with TestClient(app) as client:
        rep_token, _ = login(client, "wahibjosh", "joshwahib")
        vol_token, vol_id = login(client, "vol-ahmad", "ahmadrelawan2026")
        admin_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        exact_lat, exact_lng = -6.364991, 106.827149
        created = client.post(
            "/api/sos",
            headers=auth_hdr(rep_token),
            json={
                "latitude": exact_lat,
                "longitude": exact_lng,
                "accuracy_m": 6.5,
                "description": "Kebakaran panel lab",
                "location_source": "gps",
            },
        )
        assert created.status_code == 201
        ticket_id = created.json()["id"]

        # Unauthenticated & reporter blocked from volunteer route-preview
        assert client.get(f"/api/volunteer/tasks/{ticket_id}/route-preview?from_lat=-6.36&from_lng=106.82").status_code == 401
        assert (
            client.get(
                f"/api/volunteer/tasks/{ticket_id}/route-preview?from_lat=-6.36&from_lng=106.82",
                headers=auth_hdr(rep_token),
            ).status_code
            == 403
        )

        # Pre-accept /api/eta must strictly reject with 409, invalid coords with 422
        assert (
            client.get(f"/api/eta?incident_id={ticket_id}&from_lat=95.0&from_lng=106.82").status_code == 422
        )
        pre_eta = client.get(
            f"/api/eta?incident_id={ticket_id}&from_lat=-6.360&from_lng=106.820",
            headers=auth_hdr(vol_token),
        )
        assert pre_eta.status_code == 409

        # Pre-accept /route-preview works AND masks destination to coarse grid
        pre_preview = client.get(
            f"/api/volunteer/tasks/{ticket_id}/route-preview",
            headers=auth_hdr(vol_token),
            params={"from_lat": -6.360, "from_lng": 106.820},
        )
        assert pre_preview.status_code == 200
        pre_body = pre_preview.json()
        assert pre_body["coordinate_precision"] == "coarse"
        assert pre_body["source"] == "straight_line_stub"
        assert pre_body["points"][-1] != [exact_lat, exact_lng]

        # Public /api/routes requires either incident_id or destination lat/lng
        assert client.get("/api/routes?from_lat=-6.36&from_lng=106.82").status_code == 400
        direct_route = client.get("/api/routes?from_lat=-6.36&from_lng=106.82&to_lat=-6.365&to_lng=106.827")
        assert direct_route.status_code == 200
        assert direct_route.json()["distance_m"] > 0

        # Offer + accept unlocks exact destination & live ETA polling
        jit = get_jit(client, admin_token, os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        assert (
            client.post(
                f"/api/incidents/{ticket_id}/offer",
                headers=auth_hdr(admin_token, jit=jit),
                json={"volunteer_ref": vol_id},
            ).status_code
            == 200
        )
        assert client.post(f"/api/incidents/{ticket_id}/accept", headers=auth_hdr(vol_token)).status_code == 200

        # Mock OSRM server response over live endpoint
        class _OsrmHttpMock:
            def __init__(self, *args: Any, **kwargs: Any) -> None:
                pass

            async def __aenter__(self) -> _OsrmHttpMock:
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
                                "distance": 620.0,
                                "duration": 78.0,
                                "geometry": {"type": "LineString", "coordinates": [[106.82, -6.36], [106.824, -6.363], [exact_lng, exact_lat]]},
                                "legs": [{"steps": [{"name": "Jl. Akses UI", "distance": 620, "duration": 78, "maneuver": {"type": "depart", "modifier": ""}}]}],
                            }
                        ],
                    },
                )

        monkeypatch.setenv("OSRM_BASE_URL", "http://osrm.local:5000")
        config.get_settings.cache_clear()
        monkeypatch.setattr("backend.app.routing.osrm_client.httpx.AsyncClient", _OsrmHttpMock)

        post_preview = client.get(
            f"/api/volunteer/tasks/{ticket_id}/route-preview",
            headers=auth_hdr(vol_token),
            params={"from_lat": -6.360, "from_lng": 106.820},
        )
        assert post_preview.status_code == 200
        assert post_preview.json()["coordinate_precision"] == "exact"
        assert post_preview.json()["source"] == "osrm"

        # Authenticated /api/eta updates responder presence & detects arrived=False far away
        with client.websocket_connect(f"/ws/alerts?token={rep_token}") as rep_ws:
            presence_service.presence_service._last_broadcast_epoch.clear()
            far_eta = client.get(
                f"/api/eta?incident_id={ticket_id}&from_lat=-6.360&from_lng=106.820",
                headers=auth_hdr(vol_token),
            )
            assert far_eta.status_code == 200
            assert far_eta.json()["arrived"] is False
            assert far_eta.json()["incident_id"] == ticket_id
            assert "geometry" in far_eta.json()
            entry = presence_service.presence_service.get_raw_entry(vol_id)
            assert entry is not None and entry["latitude"] == -6.360
            ws_frame = rep_ws.receive_json()
            while ws_frame.get("type") != "presence.updated":
                ws_frame = rep_ws.receive_json()
            assert ws_frame["user_id"] == vol_id
            assert ws_frame["incident_id"] == ticket_id

        # Route preview is blocked 403 for unaccepted other volunteer once accepted
        assert client.post("/api/users", headers=auth_hdr(admin_token), json={"username": "vol_other_04", "password": "otherPass2026!", "role": "volunteer", "verified": True}).status_code == 201
        other_vol_token, _ = login(client, "vol_other_04", "otherPass2026!")
        assert client.get(f"/api/volunteer/tasks/{ticket_id}/route-preview?from_lat=-6.36&from_lng=106.82", headers=auth_hdr(other_vol_token)).status_code == 403

        # Disable mocked OSRM distance override by falling back to straight-line close distance (<= 25m)
        monkeypatch.setenv("OSRM_BASE_URL", "")
        config.get_settings.cache_clear()
        close_eta = client.get(
            f"/api/eta?incident_id={ticket_id}&from_latitude=-6.36498&from_longitude=106.82714",
            headers=auth_hdr(vol_token),
        )
        assert close_eta.status_code == 200
        assert close_eta.json()["distance_m"] <= 25.0
        assert close_eta.json()["arrived"] is True
