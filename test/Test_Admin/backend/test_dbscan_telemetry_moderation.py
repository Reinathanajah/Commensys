import os
import base64
from pathlib import Path
from fastapi.testclient import TestClient

from backend.app import main, media_service
from backend.app.persistence.storage import SQLiteStateStore


def _use_tmp_store(tmp_path: Path) -> None:
    main._state_store = SQLiteStateStore(tmp_path / "state.db")
    main._reload_from_store()


def _headers(client: TestClient, email: str, password: str) -> dict[str, str]:
    res = client.post("/api/auth/login", json={"username_or_email": email, "password": password})
    assert res.status_code == 200
    return {"Authorization": f"Bearer {res.json()['access_token']}"}


def test_dbscan_recompute_split_lock_and_deduplicate(tmp_path: Path):
    _use_tmp_store(tmp_path)
    with TestClient(main.app) as client:
        admin_h = _headers(client, "The-Chosen-One", os.environ["SEED_ADMIN_PASSWORD"])
        a = client.post("/api/incidents", json={"title": "Kebakaran A", "category": "fire", "latitude": -6.361, "longitude": 106.827, "location_source": "gps"}).json()
        b = client.post("/api/incidents", json={"title": "Kebakaran B", "category": "fire", "latitude": -6.3613, "longitude": 106.8273, "location_source": "gps"}).json()
        far = client.post("/api/incidents", json={"title": "Lokasi jauh", "category": "fire", "latitude": -6.41, "longitude": 106.90, "location_source": "gps"}).json()

        assert a["id"] and b["id"]
        assert client.get(f"/api/incidents/{a['id']}").json()["cluster_id"] is not None
        assert client.get(f"/api/incidents/{a['id']}").json()["cluster_id"] == client.get(f"/api/incidents/{b['id']}").json()["cluster_id"]
        assert client.get(f"/api/incidents/{far['id']}").json()["cluster_id"] is None

        dedup = client.post(f"/api/incidents/{a['id']}/deduplicate", json={"duplicate_ids": [b["id"]]}, headers=admin_h)
        assert dedup.status_code == 200
        assert b["id"] in dedup.json()["deduplicated_ids"]

        split = client.post(f"/api/incidents/{a['id']}/split", headers=admin_h)
        assert split.status_code == 200 and split.json()["cluster_split_locked"] is True

        recomp = client.post("/api/clusters/recompute", json={"eps_m": 200, "window_minutes": 30}, headers=admin_h)
        assert recomp.status_code == 200
        assert client.get(f"/api/incidents/{a['id']}").json()["cluster_id"] is None


def test_multi_surface_telemetry_contact_unmask_and_mp3_magic(tmp_path: Path):
    _use_tmp_store(tmp_path)
    with TestClient(main.app) as client:
        rep_h = _headers(client, "wahibjosh@gmail.com", os.environ["SEED_REPORTER_PASSWORD"])
        admin_h = _headers(client, "The-Chosen-One", os.environ["SEED_ADMIN_PASSWORD"])
        assert client.get("/api/telemetry/presence", headers=rep_h).status_code == 403

        assert client.post("/api/presence/heartbeat", json={"client_surface": "flutter_app", "device_id": "phone-1"}, headers=rep_h).status_code == 200
        assert client.post("/api/presence/heartbeat", json={"client_surface": "android_widget", "device_id": "widget-1"}, headers=rep_h).status_code == 200
        snap = client.get("/api/telemetry/presence", headers=admin_h).json()
        assert snap["online_reporters"] == 1
        assert snap["by_surface"]["flutter_app"] == 1
        assert snap["by_surface"]["android_widget"] == 1
        assert snap["active_sessions"] >= 2

        inc = client.post("/api/incidents", json={"title": "Tes kontak", "category": "medical", "latitude": -6.36, "longitude": 106.82, "location_source": "manual"}, headers=rep_h).json()
        assert inc["reporter_phone"] is None
        assert client.post(f"/api/incidents/{inc['id']}/contact-access", headers=rep_h).status_code == 403
        unmask = client.post(f"/api/incidents/{inc['id']}/contact-access", headers=admin_h)
        assert unmask.status_code == 200
        assert unmask.json()["reporter_phone"] != "0812-9844-8790"
        audits = client.get(f"/api/audit?incident_id={inc['id']}", headers=admin_h).json()
        assert any(e["action"] == "contact_unmask" for e in audits)

    saved = media_service.save_base64_media(data_b64=base64.b64encode(b"ID3\x03\x00\x00\x00\x00\x00\x10" + b"\x00" * 16).decode(), mime_type="audio/mpeg", kind="audio")
    assert saved.mime_type == "audio/mpeg"


def test_account_moderation_vertical_slice_and_persistence(tmp_path: Path):
    _use_tmp_store(tmp_path)
    with TestClient(main.app) as client:
        rep_h = _headers(client, "wahibjosh@gmail.com", os.environ["SEED_REPORTER_PASSWORD"])
        vol_h = _headers(client, "ahmad@commensys.local", os.environ["SEED_VOLUNTEER_PASSWORD"])
        admin_h = _headers(client, "The-Chosen-One", os.environ["SEED_ADMIN_PASSWORD"])

        bad = client.post("/api/reported-accounts", json={"target_identifier": "test\x00user", "reason": "Spam"}, headers=rep_h)
        assert bad.status_code == 422

        created = client.post("/api/accounts/report", json={"target_identifier": "ahmad@commensys.local", "reason": "Laporan ganda berulang"}, headers=rep_h)
        assert created.status_code == 201
        rid = created.json()["id"]
        assert any(r["id"] == rid for r in client.get("/api/reported-accounts/mine", headers=rep_h).json())
        assert not any(r["id"] == rid for r in client.get("/api/reported-accounts/mine", headers=vol_h).json())
        assert client.patch(f"/api/reported-accounts/{rid}", json={"status": "Dismissed"}, headers=rep_h).status_code == 403

        resolved = client.patch(f"/api/reported-accounts/{rid}", json={"status": "Dismissed", "admin_response": "Sudah diverifikasi aman"}, headers=admin_h)
        assert resolved.status_code == 200
        assert resolved.json()["status"] == "Dismissed"

        admin_list = client.get("/api/admin/reported-accounts", headers=admin_h).json()
        assert any(r["id"] == rid and r["adminResponse"] == "Sudah diverifikasi aman" for r in admin_list)
