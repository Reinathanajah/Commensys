from __future__ import annotations
import os

import base64
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from .conftest import login, recv_json_bounded, recv_until_bounded


def test_ws_offer_lifecycle_media_range_and_sqlite_reload_persistence(isolated_env: Path) -> None:
    png_bytes = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde"
    wav_bytes = b"RIFF\x24\x00\x00\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00\x40\x1f\x00\x00\x80\x3e\x00\x00\x02\x00\x10\x00data\x04\x00\x00\x00\x01\x02\x03\x04"

    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        vol_token, vol_id = login(client, "ahmad@commensys.local", "ahmadrelawan2026")
        adm_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        with client.websocket_connect(f"/ws/alerts?token={vol_token}") as ws:
            assert recv_json_bounded(ws)["type"] == "hello"

            sos = client.post(
                "/api/sos",
                headers={"Authorization": f"Bearer {rep_token}"},
                json={
                    "category": "medical",
                    "description": "Korban pingsan membawa foto & suara",
                    "latitude": -6.3642,
                    "longitude": 106.8287,
                    "location_source": "gps",
                    "photo_data": base64.b64encode(png_bytes).decode(),
                    "photo_mime_type": "image/png",
                    "voice_data": base64.b64encode(wav_bytes).decode(),
                    "voice_mime_type": "audio/wav",
                    "voice_duration": "0:06",
                },
            ).json()
            tid = sos["id"]
            assert sos["photo_url"] and sos["voice_url"] and sos["is_voice_note"] is True
            sos_frame = recv_until_bounded(ws, "incident.sos")
            assert sos_frame["id"] == tid and "latitude" not in sos_frame

            # Targeted offer emits incident.offered with offered_to metadata
            off = client.post(
                f"/api/incidents/{tid}/offer",
                headers={"Authorization": f"Bearer {adm_token}"},
                json={"volunteer_ref": vol_id},
            )
            assert off.status_code == 200
            offer_frame = recv_until_bounded(ws, "incident.offered")
            assert offer_frame["id"] == tid and offer_frame["offered_to"] == vol_id

            # Accept -> emits incident.assignment_accepted; Resolve -> emits incident.resolved
            assert client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 200
            acc_frame = recv_until_bounded(ws, "incident.assignment_accepted")
            assert acc_frame["id"] == tid and "latitude" not in acc_frame

            assert client.post(f"/api/incidents/{tid}/resolve", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 200
            res_frame = recv_until_bounded(ws, "incident.resolved")
            assert res_frame["id"] == tid and res_frame["status"] == "resolved"

        # Media byte verification & HTTP 206 Partial Content Range streaming for audio player
        img_res = client.get(sos["photo_url"], headers={"Authorization": f"Bearer {vol_token}"})
        assert img_res.status_code == 200 and img_res.content == png_bytes

        aud_206 = client.get(sos["voice_url"], headers={"Authorization": f"Bearer {vol_token}", "Range": "bytes=0-11"})
        assert aud_206.status_code == 206
        assert aud_206.headers["accept-ranges"] == "bytes"
        assert aud_206.headers["content-range"] == f"bytes 0-11/{len(wav_bytes)}"
        assert aud_206.content == wav_bytes[:12]

        # SQLite reload retains accepted offer status & media URLs
        main.configure_state_store(isolated_env)
        reloaded = main._store[tid]
        assert reloaded["status"] == "resolved"
        assert reloaded["offers"][-1]["status"] == "accepted"
        assert reloaded["photo_url"] == sos["photo_url"]
        assert reloaded["voice_url"] == sos["voice_url"]
