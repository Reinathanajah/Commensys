import os
import asyncio
import base64
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from backend.app import config, main


def _setup_env(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    config.get_settings.cache_clear()
    main.configure_state_store(tmp_path / "state.sqlite3")


def _login(client: TestClient, username_or_email: str, password: str) -> tuple[str, str]:
    resp = client.post(
        "/api/auth/login",
        json={"username_or_email": username_or_email, "password": password},
    )
    assert resp.status_code == 200
    body = resp.json()
    return body["access_token"], body["user"]["id"]


def test_volunteer_queue_reject_broadcast_privacy_and_media_ranges(
    tmp_path: Path, monkeypatch
) -> None:
    _setup_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        rep_token, _ = _login(client, "wahibjosh@gmail.com", "joshwahib")
        vol_token, vol_id = _login(client, "ahmad@commensys.local", "ahmadrelawan2026")
        adm_token, _ = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        sample_bytes = b"RIFF0123WAVEfmt fakeaudio"
        up_voice = client.post(
            "/api/media/upload",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={
                "data_base64": base64.b64encode(sample_bytes).decode(),
                "mime_type": "audio/wav",
                "kind": "audio",
            },
        )
        assert up_voice.status_code == 201
        voice_url = up_voice.json()["url"]

        # Unauthenticated media download returns 401; authenticated + ?token= stream 200/206/416
        assert client.get(voice_url).status_code == 401
        full = client.get(voice_url, headers={"Authorization": f"Bearer {vol_token}"})
        assert full.status_code == 200
        assert full.headers["accept-ranges"] == "bytes"
        assert full.headers["x-content-type-options"] == "nosniff"
        assert full.content == sample_bytes

        partial = client.get(f"{voice_url}?token={vol_token}", headers={"Range": "bytes=0-3"})
        assert partial.status_code == 206
        assert partial.headers["content-range"] == f"bytes 0-3/{len(sample_bytes)}"
        assert partial.headers["content-length"] == "4"
        assert partial.content == b"RIFF"

        bad_range = client.get(
            voice_url,
            headers={"Authorization": f"Bearer {vol_token}", "Range": "bytes=999-1005"},
        )
        assert bad_range.status_code == 416

        # Open a live WS listener so SOS broadcasts naturally to connected volunteers
        with client.websocket_connect(f"/ws/alerts?token={vol_token}") as ws:
            assert ws.receive_json()["type"] == "hello"
            created = client.post(
                "/api/sos",
                headers={"Authorization": f"Bearer {rep_token}"},
                json={
                    "category": "fire",
                    "description": "Kebakaran Lab",
                    "latitude": -6.364912,
                    "longitude": 106.829412,
                    "location_source": "gps",
                    "voice_data": base64.b64encode(sample_bytes).decode(),
                    "voice_mime_type": "audio/wav",
                    "voice_duration": "0:04",
                },
            ).json()
        tid = created["id"]
        assert created["voice_url"]
        assert created["is_voice_note"] is True

        # Targeted offer for another volunteer does not leak even with include_broadcast=true
        other_inc = client.post(
            "/api/incidents",
            json={
                "title": "Privasi Targeted",
                "category": "medical",
                "severity": "high",
                "latitude": -6.3621,
                "longitude": 106.8271,
                "location_source": "gps",
            },
        ).json()
        client.post(
            f"/api/incidents/{other_inc['id']}/offer",
            headers={"Authorization": f"Bearer {adm_token}"},
            json={"volunteer_ref": "vol-other"},
        )

        # Broadcast task appears with rounded coords and rounded 50m distance_m_estimate
        tasks = client.get(
            "/api/volunteer/tasks?from_lat=-6.3635&from_lng=106.8256&include_broadcast=true",
            headers={"Authorization": f"Bearer {vol_token}"},
        ).json()
        assert len(tasks) == 1
        assert tasks[0]["id"] == tid
        assert tasks[0]["offer_status"] == "broadcast"
        assert tasks[0]["location_precision"] == "coarse"
        assert tasks[0]["distance_m_estimate"] % 50 == 0
        assert tasks[0]["voice_url"] == created["voice_url"]

        # Reject broadcast hides it for rejecting volunteer while keeping status=broadcast
        rej = client.post(
            f"/api/incidents/{tid}/reject",
            headers={"Authorization": f"Bearer {vol_token}"},
            json={"note": "Sedang di sektor lain"},
        )
        assert rej.status_code == 200
        assert rej.json()["status"] == "broadcast"
        assert vol_id in rej.json()["rejected_by"]
        after_rej = client.get(
            "/api/volunteer/tasks",
            headers={"Authorization": f"Bearer {vol_token}"},
        ).json()
        assert after_rej == []

        # Re-offer directly + /claim -> accepted, exact coords revealed, later reject -> 409
        offered = client.post(
            f"/api/incidents/{tid}/offer",
            headers={"Authorization": f"Bearer {adm_token}"},
            json={"volunteer_ref": vol_id},
        )
        assert offered.status_code == 200
        claim = client.post(
            f"/api/incidents/{tid}/claim",
            headers={"Authorization": f"Bearer {vol_token}"},
            json={"note": "Meluncur"},
        )
        assert claim.status_code == 200
        assert claim.json()["status"] == "accepted"
        assert claim.json()["offers"][-1]["status"] == "accepted"
        assert claim.json()["latitude"] == -6.364912

        rej_after_accept = client.post(
            f"/api/incidents/{tid}/reject",
            headers={"Authorization": f"Bearer {vol_token}"},
            json={"note": "Terlambat"},
        )
        assert rej_after_accept.status_code == 409


def test_concurrent_accept_race_single_winner_returns_409(tmp_path: Path, monkeypatch) -> None:
    _setup_env(tmp_path, monkeypatch)

    async def _run() -> None:
        async with main.app.router.lifespan_context(main.app):
            transport = httpx.ASGITransport(app=main.app)
            async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
                rep_tok = (
                    await client.post(
                        "/api/auth/login",
                        json={"username_or_email": "wahibjosh@gmail.com", "password": "joshwahib"},
                    )
                ).json()["access_token"]
                vol_tok = (
                    await client.post(
                        "/api/auth/login",
                        json={"username_or_email": "ahmad@commensys.local", "password": "ahmadrelawan2026"},
                    )
                ).json()["access_token"]
                created = (
                    await client.post(
                        "/api/incidents",
                        headers={"Authorization": f"Bearer {rep_tok}"},
                        json={
                            "title": "Race Test",
                            "category": "medical",
                            "severity": "critical",
                            "latitude": -6.364,
                            "longitude": 106.828,
                            "location_source": "gps",
                        },
                    )
                ).json()
                tid = created["id"]
                r1, r2 = await asyncio.gather(
                    client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {vol_tok}"}, json={}),
                    client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {vol_tok}"}, json={}),
                )
                assert sorted([r1.status_code, r2.status_code]) == [200, 409]

    asyncio.run(_run())
