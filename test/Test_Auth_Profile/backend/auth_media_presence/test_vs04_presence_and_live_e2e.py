from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main, presence_service
from .conftest import b64, login_token, recv_json_bounded, sample_png_bytes, sample_wav_bytes


def test_presence_cooldown_multiuser_projection_and_sqlite_persistence(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token = login_token(client, "wahibjosh", "joshwahib")
        vol_token = login_token(client, "vol-ahmad", "ahmadrelawan2026")

        upd = client.post(
            "/api/presence/location",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={"latitude": -6.365111, "longitude": 106.831555, "location_source": "gps", "accuracy_m": 4.0},
        )
        assert upd.status_code == 200
        assert upd.json()["is_self"] is True
        assert upd.json()["location_precision"] == "exact"

        # Immediate duplicate call is rate-limited for WS broadcast but still persists latest point
        assert presence_service.presence_service.should_broadcast("usr_wahibjosh", cooldown_s=3.0) is False

        vol_view = client.get("/api/presence/users", headers={"Authorization": f"Bearer {vol_token}"}).json()
        assert len(vol_view) == 1
        assert vol_view[0]["username"] == "wahibjosh"

        # Reload store from SQLite and verify online presence survives restart
        main.configure_state_store(isolated_env)
        vol_token_after = login_token(client, "vol-ahmad", "ahmadrelawan2026")
        assert len(client.get("/api/presence/users", headers={"Authorization": f"Bearer {vol_token_after}"}).json()) == 1

        # Explicit offline removes pin immediately
        rep_token_after = login_token(client, "wahibjosh", "joshwahib")
        assert client.post("/api/presence/offline", headers={"Authorization": f"Bearer {rep_token_after}"}).status_code == 200
        assert client.get("/api/presence/users", headers={"Authorization": f"Bearer {vol_token_after}"}).json() == []


def test_full_vertical_slice_e2e_auth_presence_sos_media_and_websocket_alerts(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token = login_token(client, "wahibjosh", "joshwahib")
        vol_token = login_token(client, "vol-ahmad", "ahmadrelawan2026")

        with client.websocket_connect("/ws/alerts") as ws:
            hello = recv_json_bounded(ws)
            assert hello["type"] == "hello"

            # 1. Update live GPS pin -> emits presence.updated frame on /ws/alerts
            loc = client.post(
                "/api/presence/location",
                headers={"Authorization": f"Bearer {rep_token}"},
                json={"latitude": -6.3694, "longitude": 106.8297, "location_source": "manual"},
            )
            assert loc.status_code == 200
            first_frame = recv_json_bounded(ws)
            assert first_frame["type"] == "presence.updated"
            assert first_frame["user_id"] == "usr_wahibjosh"

            # Drain telemetry update if emitted
            second_frame = recv_json_bounded(ws)
            assert second_frame["type"] in {"telemetry.presence_updated", "presence.updated"}

            # 2. Dispatch coherent SOS at same coords with photo + voice note
            sos = client.post(
                "/api/sos",
                headers={"Authorization": f"Bearer {rep_token}", "Idempotency-Key": "e2e-vs-001"},
                json={
                    "latitude": -6.3694,
                    "longitude": 106.8297,
                    "location_source": "manual",
                    "description": "E2E Darurat Penuh",
                    "category": "Kebakaran",
                    "photo_data": b64(sample_png_bytes()),
                    "photo_mime_type": "image/png",
                    "voice_data": b64(sample_wav_bytes()),
                    "voice_mime_type": "audio/wav",
                    "voice_duration": "00:07",
                },
            )
            assert sos.status_code == 201
            sos_body = sos.json()
            assert sos_body["category"] == "fire"
            assert sos_body["latitude"] == -6.3694

            # Verify anonymous media fetch is blocked and authenticated endpoints respond cleanly
            assert client.get(sos_body["voice_url"]).status_code == 401
            assert client.get(sos_body["voice_url"], headers={"Authorization": f"Bearer {rep_token}"}).content == sample_wav_bytes()
            assert client.get(sos_body["photo_url"], headers={"Authorization": f"Bearer {rep_token}"}).content == sample_png_bytes()

        # 3. Clean sign-out & offline wipe leaves zero active zombie pins
        assert client.post("/api/presence/offline", headers={"Authorization": f"Bearer {rep_token}"}).status_code == 200
        assert client.post("/api/auth/logout", headers={"Authorization": f"Bearer {rep_token}"}).status_code == 200
        assert client.get("/api/presence/users", headers={"Authorization": f"Bearer {vol_token}"}).json() == []
        assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {rep_token}"}).status_code == 401
