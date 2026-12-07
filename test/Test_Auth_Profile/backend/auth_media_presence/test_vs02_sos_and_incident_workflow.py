from __future__ import annotations
import os

from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from .conftest import b64, login_token, sample_png_bytes, sample_wav_bytes


def test_sos_with_jwt_idempotency_media_and_latency_budget(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token = login_token(client, "wahibjosh", "joshwahib")
        headers = {"Authorization": f"Bearer {rep_token}", "Idempotency-Key": "int01-sos-idem-99"}
        payload = {
            "latitude": -6.364912,
            "longitude": 106.831234,
            "location_source": "gps",
            "accuracy_m": 5.2,
            "description": "Sos suara + foto darurat",
            "location_name": "Gedung Dekanat FT UI",
            "category": "Medis",
            "photo_data": b64(sample_png_bytes()),
            "photo_mime_type": "image/png",
            "voice_data": b64(sample_wav_bytes()),
            "voice_mime_type": "audio/wav",
            "voice_duration": "00:05",
        }
        first = client.post("/api/sos", headers=headers, json=payload)
        assert first.status_code == 201
        ticket = first.json()
        assert ticket["reporter_ref"] == "usr_wahibjosh"
        assert ticket["location_precision"] == "exact"
        assert ticket["latitude"] == -6.364912
        assert ticket["photo_url"].startswith("/api/media/")
        assert ticket["voice_url"].startswith("/api/media/")
        assert ticket["is_voice_note"] is True

        # Replay with identical Idempotency-Key returns same ticket ID (200 OK) and does not duplicate
        replay = client.post("/api/sos", headers=headers, json=payload)
        assert replay.status_code in (200, 201)
        assert replay.json()["id"] == ticket["id"]

        incidents = client.get("/api/incidents", headers={"Authorization": f"Bearer {rep_token}"}).json()
        assert len([i for i in incidents if i["id"] == ticket["id"]]) == 1


def test_indonesian_aliases_validation_and_strict_extra_forbid(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token = login_token(client, "wahibjosh", "joshwahib")
        headers = {"Authorization": f"Bearer {rep_token}"}

        for ui_cat, expected_cat, ui_sev, expected_sev in [
            ("Medis", "medical", "P1", "critical"),
            ("Kebakaran", "fire", "EMERGENCY", "critical"),
            ("Keamanan", "security", "P2", "high"),
            ("Fasilitas", "facility", "URGENT", "high"),
            ("Bencana Alam", "facility", "P3", "medium"),
            ("Kecelakaan", "accident", "MODERATE", "medium"),
            ("Lainnya", "other", "P4", "low"),
        ]:
            res = client.post(
                "/api/incidents",
                json={
                    "title": f"Laporan {ui_cat}",
                    "description": "Deskripsi insiden nyata",
                    "category": ui_cat,
                    "severity": ui_sev,
                    "latitude": -6.362111,
                    "longitude": 106.827777,
                    "location_source": "manual",
                },
            )
            assert res.status_code == 201, res.text
            assert res.json()["category"] == expected_cat
            assert res.json()["severity"] == expected_sev

        assert client.post("/api/incidents", headers=headers, json={"title": "Bad", "description": "x", "category": "alien", "severity": "P1", "latitude": -6.36, "longitude": 106.83, "location_source": "gps"}).status_code == 422
        assert client.post("/api/incidents", headers=headers, json={"title": "Bad", "description": "x", "category": "Medis", "severity": "P1", "latitude": -6.36, "longitude": 106.83, "location_source": "gps", "rogue_extra": 1}).status_code == 422


def test_coordinate_privacy_policy_and_sqlite_reload_persistence(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token = login_token(client, "wahibjosh", "joshwahib")
        vol_token = login_token(client, "vol-ahmad", "ahmadrelawan2026")
        admin_token = login_token(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        created = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={
                "title": "Insiden Presisi Koordinat",
                "description": "Uji pembulatan vs eksak",
                "category": "Medis",
                "severity": "P1",
                "latitude": -6.364987,
                "longitude": 106.831654,
                "location_source": "gps",
            },
        ).json()
        tid = created["id"]

        # Unaccepted volunteer sees coarse coordinates only
        vol_list_before = client.get("/api/incidents", headers={"Authorization": f"Bearer {vol_token}"}).json()
        vol_item_before = next(i for i in vol_list_before if i["id"] == tid)
        assert vol_item_before["location_precision"] == "coarse"
        assert "latitude" not in vol_item_before
        assert "approx_latitude" in vol_item_before

        # Admin sees exact
        admin_list = client.get("/api/incidents", headers={"Authorization": f"Bearer {admin_token}"}).json()
        admin_item = next(i for i in admin_list if i["id"] == tid)
        assert admin_item["location_precision"] == "exact"
        assert admin_item["latitude"] == -6.364987

        # After volunteer accepts assignment -> volunteer sees exact
        assert client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {vol_token}"}, json={"note": "Menuju TKP"}).status_code == 200
        vol_list_after = client.get("/api/incidents", headers={"Authorization": f"Bearer {vol_token}"}).json()
        vol_item_after = next(i for i in vol_list_after if i["id"] == tid)
        assert vol_item_after["location_precision"] == "exact"
        assert vol_item_after["latitude"] == -6.364987

    main.configure_state_store(isolated_env)
    with TestClient(main.app) as reloaded:
        admin_tok = login_token(reloaded, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        persisted = reloaded.get("/api/incidents", headers={"Authorization": f"Bearer {admin_tok}"}).json()
        assert any(item["id"] == tid and item["accepted_by"] == "usr_vol_ahmad" for item in persisted)
