from __future__ import annotations

import os
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from backend.app import main
from .conftest import create_volunteer, login, recv_json_bounded, recv_until_bounded

_FORBIDDEN_COORDS = {"latitude", "longitude", "approx_latitude", "approx_longitude"}


def test_rest_5km_radius_cutoff_exemptions_and_dedup_hiding(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        vol_token, vol_id = login(client, "ahmad@commensys.local", "ahmadrelawan2026")
        adm_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        vol2_token, vol2_id = create_volunteer(
            client, adm_token, "vol-far-2", "VolunteerFar2Pass!", "+6281200039999"
        )

        # Near Depok (~0 km from -6.364, 106.828) and Far (~9.2 km south in Bogor)
        near_id = client.post(
            "/api/sos",
            json={"category": "medical", "description": "Dekat", "latitude": -6.364, "longitude": 106.828, "location_source": "gps"},
        ).json()["id"]
        far_id = client.post(
            "/api/sos",
            json={"category": "fire", "description": "Jauh 9km", "latitude": -6.447, "longitude": 106.828, "location_source": "gps"},
        ).json()["id"]
        dup_id = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={"title": "Duplikat", "category": "other", "latitude": -6.364, "longitude": 106.828, "location_source": "gps"},
        ).json()["id"]
        main._store[dup_id]["deduplicated_into"] = near_id

        res_near = client.get(
            "/api/volunteer/tasks?include_broadcast=true&from_lat=-6.364&from_lng=106.828",
            headers={"Authorization": f"Bearer {vol_token}"},
        )
        assert res_near.status_code == 200
        assert res_near.headers["X-Broadcast-Radius-M"] == "5000"
        assert res_near.headers["X-Location-Status"] == "active"
        ids = [item["id"] for item in res_near.json()]
        assert near_id in ids
        assert far_id not in ids
        assert dup_id not in ids

        # Targeted offer & accepted volunteer bypass 5km cutoff
        assert (
            client.post(
                f"/api/incidents/{far_id}/offer",
                headers={"Authorization": f"Bearer {adm_token}"},
                json={"volunteer_ref": vol2_id},
            ).status_code
            == 200
        )
        far_offer_q = client.get(
            "/api/volunteer/tasks?include_broadcast=true&from_lat=-6.200&from_lng=106.828",
            headers={"Authorization": f"Bearer {vol2_token}"},
        ).json()
        assert [t["id"] for t in far_offer_q] == [far_id]

        # Strict location hides broadcasts when volunteer coords are missing
        no_loc = client.get(
            "/api/volunteer/tasks?include_broadcast=true&strict_radius=true",
            headers={"Authorization": f"Bearer {vol_token}"},
        )
        assert no_loc.status_code == 200
        assert no_loc.headers["X-Location-Status"] == "missing"
        assert no_loc.json() == []


def test_ws_5km_radius_filtering_exemptions_and_proxy_auth_enforcement(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        _, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        near_tok, _ = login(client, "ahmad@commensys.local", "ahmadrelawan2026")
        adm_tok, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        far_tok, _ = create_volunteer(client, adm_tok, "vol-bogor", "BogorVolPass!", "+6281200038888")

        # Proxied non-loopback anonymous /ws/alerts must fail handshake (1008)
        with pytest.raises(WebSocketDisconnect):
            with client.websocket_connect("/ws/alerts", headers={"x-forwarded-for": "203.0.113.10"}):
                pass

        with client.websocket_connect(f"/ws/alerts?token={near_tok}&lat=-6.364&lng=106.828") as ws_near:
            assert recv_json_bounded(ws_near)["type"] == "hello"
            with client.websocket_connect(f"/ws/alerts?token={far_tok}&lat=-6.480&lng=106.828") as ws_far:
                assert recv_json_bounded(ws_far)["type"] == "hello"

                # Far SOS only reaches ws_far (~0 km), NOT ws_near (~13 km away)
                far_sos = client.post(
                    "/api/sos",
                    json={"category": "fire", "description": "Bogor", "latitude": -6.480, "longitude": 106.828, "location_source": "gps"},
                ).json()["id"]
                near_sos = client.post(
                    "/api/sos",
                    json={"category": "medical", "description": "Depok", "latitude": -6.364, "longitude": 106.828, "location_source": "gps"},
                ).json()["id"]

                near_frame = recv_until_bounded(ws_near, "incident.broadcast")
                assert near_frame["id"] == near_sos
                assert _FORBIDDEN_COORDS.isdisjoint(near_frame.keys())

                far_frame = recv_until_bounded(ws_far, "incident.broadcast")
                assert far_frame["id"] == far_sos
                assert _FORBIDDEN_COORDS.isdisjoint(far_frame.keys())
