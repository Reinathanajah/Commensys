from __future__ import annotations
import os

import time

from fastapi.testclient import TestClient

from backend.app import presence_service
from backend.app.main import app

from .conftest import auth_hdr, get_jit, login, recv_until_bounded


def test_two_account_live_telemetry_ws_privacy_ttl_and_rbac(isolated_env, monkeypatch) -> None:
    with TestClient(app) as client:
        rep_token, _ = login(client, "wahibjosh", "joshwahib")
        vol_token, vol_id = login(client, "vol-ahmad", "ahmadrelawan2026")
        admin_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        assert (
            client.post(
                "/api/users",
                headers=auth_hdr(admin_token),
                json={"username": "rep_rina_04", "password": "rinaPass2026!", "role": "reporter", "verified": True},
            ).status_code
            == 201
        )
        assert (
            client.post(
                "/api/users",
                headers=auth_hdr(admin_token),
                json={"username": "vol_sari_04", "password": "sariPass2026!", "role": "volunteer", "verified": True},
            ).status_code
            == 201
        )
        other_rep_token, _ = login(client, "rep_rina_04", "rinaPass2026!")
        other_vol_token, _ = login(client, "vol_sari_04", "sariPass2026!")

        with client.websocket_connect(f"/ws/alerts?token={rep_token}") as rep_ws:
            created = client.post(
                "/api/sos",
                headers=auth_hdr(rep_token),
                json={
                    "latitude": -6.364991,
                    "longitude": 106.827149,
                    "accuracy_m": 5.0,
                    "description": "Butuh evakuasi medis",
                    "location_source": "gps",
                },
            )
            assert created.status_code == 201
            ticket_id = created.json()["id"]

            # Pre-assign telemetry returns assigned=False, online=False
            pre_track = client.get(f"/api/incidents/{ticket_id}/responder-location", headers=auth_hdr(rep_token))
            assert pre_track.status_code == 200
            assert pre_track.json()["assigned"] is False
            assert pre_track.json()["online"] is False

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

            # Push 3 incremental GPS steps approaching target
            waypoints = [
                (-6.360000, 106.820000, 90.0, 5.5),
                (-6.363500, 106.825000, 110.0, 6.2),
                (-6.364980, 106.827140, 0.0, 0.4),
            ]
            distances: list[float] = []
            for idx, (lat, lng, heading, speed) in enumerate(waypoints):
                presence_service.presence_service._last_broadcast_epoch.clear()
                upd = client.post(
                    "/api/presence/location",
                    headers=auth_hdr(vol_token),
                    json={
                        "latitude": lat,
                        "longitude": lng,
                        "accuracy_m": 6.0,
                        "heading": heading,
                        "speed_mps": speed,
                        "location_source": "gps",
                        "incident_id": ticket_id,
                    },
                )
                assert upd.status_code == 200

                if idx == 0:
                    ws_frame = recv_until_bounded(
                        rep_ws,
                        "presence.updated",
                        predicate=lambda f: f.get("user_id") == vol_id,
                    )
                    # Coordinates must NOT leak in WS broadcast frame
                    assert "latitude" not in ws_frame
                    assert "longitude" not in ws_frame
                    assert ws_frame["incident_id"] == ticket_id

                track = client.get(f"/api/incidents/{ticket_id}/responder-location", headers=auth_hdr(rep_token))
                assert track.status_code == 200
                body = track.json()
                assert body["assigned"] is True
                assert body["online"] is True
                assert body["heading"] == heading
                assert body["speed_mps"] == speed
                distances.append(float(body["distance_m"]))

            assert distances[0] > distances[1] > distances[2]
            assert distances[2] <= 25.0
            assert body["arrived"] is True

            # Unrelated reporter & unaccepted volunteer denied 403
            assert client.get(f"/api/incidents/{ticket_id}/responder-location", headers=auth_hdr(other_rep_token)).status_code == 403
            assert client.get(f"/api/incidents/{ticket_id}/responder-location", headers=auth_hdr(other_vol_token)).status_code == 403
            assert client.get(f"/api/incidents/{ticket_id}/responder-location", headers=auth_hdr(admin_token)).status_code == 200

            # Expired presence TTL (> 60s) transitions responder telemetry to online=False and clears route computation
            future_epoch = time.time() + 120.0
            monkeypatch.setattr("backend.app.routing.responder_telemetry.time.time", lambda: future_epoch)
            stale = client.get(f"/api/incidents/{ticket_id}/responder-location", headers=auth_hdr(rep_token))
            assert stale.status_code == 200
            stale_body = stale.json()
            assert stale_body["online"] is False
            assert stale_body["distance_m"] is None
            assert stale_body["responder_count"] == 1
            assert len(stale_body["responders"]) == 1
