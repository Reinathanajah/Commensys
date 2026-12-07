import os
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import config, main
from backend.app.persistence.storage import StateStorageError


def _setup_env(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    config.get_settings.cache_clear()
    main.configure_state_store(tmp_path / "state.sqlite3")


def _login(client: TestClient, username: str, password: str) -> tuple[str, str]:
    resp = client.post("/api/auth/login", json={"username_or_email": username, "password": password})
    assert resp.status_code == 200
    body = resp.json()
    return body["access_token"], body["user"]["id"]


def test_coordinate_privacy_verified_reporter_volunteer_reject_and_admin(tmp_path: Path, monkeypatch) -> None:
    _setup_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        rep_token, _ = _login(client, "wahibjosh", "joshwahib")
        vol_token, vol_id = _login(client, "vol-ahmad", "ahmadrelawan2026")
        adm_token, _ = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        created = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={
                "title": "Longsor",
                "category": "other",
                "severity": "high",
                "latitude": -6.364789,
                "longitude": 106.828912,
                "location_source": "gps",
            },
        ).json()
        tid = created["id"]
        assert created["location_precision"] == "exact"
        assert created["latitude"] == -6.364789

        anon_get = client.get(f"/api/incidents/{tid}").json()
        assert anon_get["location_precision"] == "coarse"
        assert "latitude" not in anon_get

        rep_get = client.get(f"/api/incidents/{tid}", headers={"Authorization": f"Bearer {rep_token}"}).json()
        assert rep_get["location_precision"] == "exact"

        client.post(
            f"/api/incidents/{tid}/offer",
            headers={"Authorization": f"Bearer {adm_token}"},
            json={"volunteer_ref": vol_id},
        )
        rejected = client.post(
            f"/api/incidents/{tid}/reject",
            headers={"Authorization": f"Bearer {vol_token}"},
            json={"note": "Sedang di lokasi lain"},
        ).json()
        assert rejected["location_precision"] == "coarse"
        assert "latitude" not in rejected

        accepted = client.post(
            f"/api/incidents/{tid}/accept",
            headers={"Authorization": f"Bearer {vol_token}"},
        ).json()
        assert accepted["location_precision"] == "exact"
        assert accepted["longitude"] == 106.828912


def test_mutation_503_rollback_restores_ticket_and_skips_audit(tmp_path: Path, monkeypatch) -> None:
    _setup_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        adm_token, _ = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        vol_token, vol_id = _login(client, "vol-ahmad", "ahmadrelawan2026")
        created = client.post(
            "/api/incidents",
            json={"title": "Tiang Listrik", "category": "fire", "latitude": -6.2, "longitude": 106.8, "location_source": "manual"},
        ).json()
        tid = created["id"]
        main._store[tid]["cluster_id"] = "clu-keep"
        audit_before = len(main._audit_log)

        def fail_commit(*args, **kwargs):
            raise StateStorageError("simulated disk failure")

        monkeypatch.setattr(main._state_store, "commit_change", fail_commit)

        resp_accept = client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {vol_token}"})
        assert resp_accept.status_code == 503
        assert main._store[tid]["status"] == "acknowledged"
        assert main._store[tid]["accepted_by"] is None
        assert len(main._audit_log) == audit_before

        resp_split = client.post(f"/api/incidents/{tid}/split", headers={"Authorization": f"Bearer {adm_token}"})
        assert resp_split.status_code == 503
        assert main._store[tid]["cluster_id"] == "clu-keep"
        assert len(main._audit_log) == audit_before


def test_idempotent_retry_on_incidents_and_sos(tmp_path: Path, monkeypatch) -> None:
    _setup_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        inc_body = {"title": "Pohon Tumbang", "category": "other", "latitude": -6.21, "longitude": 106.81, "location_source": "manual"}
        r1 = client.post("/api/incidents", headers={"Idempotency-Key": "inc-offline-001"}, json=inc_body)
        r2 = client.post("/api/incidents", headers={"Idempotency-Key": "inc-offline-001"}, json=inc_body)
        r_conflict = client.post(
            "/api/incidents",
            headers={"Idempotency-Key": "inc-offline-001"},
            json={**inc_body, "title": "Berbeda"},
        )
        assert r1.status_code == 201
        assert r2.status_code == 200
        assert r2.headers.get("Idempotency-Replayed") == "true"
        assert r2.json()["id"] == r1.json()["id"]
        assert r_conflict.status_code == 409

        sos_body = {"latitude": -6.21, "longitude": 106.81, "location_source": "gps"}
        s1 = client.post("/api/sos", headers={"Idempotency-Key": "sos-offline-001"}, json=sos_body)
        s2 = client.post("/api/sos", headers={"Idempotency-Key": "sos-offline-001"}, json=sos_body)
        assert s1.status_code == 201
        assert s2.status_code == 200
        assert s2.json()["id"] == s1.json()["id"]
