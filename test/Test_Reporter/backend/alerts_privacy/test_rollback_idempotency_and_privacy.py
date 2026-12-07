from __future__ import annotations
import os

from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.persistence.storage import StateStorageError
from .conftest import login


def test_atomic_rollback_on_503_across_all_mutations(isolated_env: Path, monkeypatch) -> None:
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh", "joshwahib")
        vol_token, vol_id = login(client, "vol-ahmad", "ahmadrelawan2026")
        adm_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        created = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={"title": "Pipa Gas Bocor", "category": "fire", "latitude": -6.364, "longitude": 106.831, "location_source": "manual"},
        ).json()
        tid = created["id"]
        main._store[tid]["cluster_id"] = "clu-keep-02"
        audit_before = len(main._audit_log)

        def fail_commit(*args, **kwargs):
            raise StateStorageError("simulated disk error")

        monkeypatch.setattr(main._state_store, "commit_change", fail_commit)

        assert client.post(f"/api/incidents/{tid}/offer", headers={"Authorization": f"Bearer {adm_token}"}, json={"volunteer_ref": vol_id}).status_code == 503
        assert not main._store[tid].get("offered_to")

        assert client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 503
        assert main._store[tid]["accepted_by"] is None and main._store[tid]["status"] == "acknowledged"

        assert client.post(f"/api/incidents/{tid}/correct", headers={"Authorization": f"Bearer {adm_token}"}, json={"urgency": "P4", "reason": "Test"}).status_code == 503
        assert main._store[tid]["urgency"] != "P4"

        assert client.post(f"/api/incidents/{tid}/split", headers={"Authorization": f"Bearer {adm_token}"}).status_code == 503
        assert main._store[tid]["cluster_id"] == "clu-keep-02"

        assert len(main._audit_log) == audit_before

        # Restore normal commit temporarily to accept an incident cleanly, then fail commit on /resolve
        monkeypatch.undo()
        tid2 = client.post(
            "/api/incidents",
            json={"title": "Tiang Listrik Miring", "category": "facility", "latitude": -6.365, "longitude": 106.832, "location_source": "manual"},
        ).json()["id"]
        assert client.post(f"/api/incidents/{tid2}/accept", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 200
        audit_before_resolve = len(main._audit_log)

        monkeypatch.setattr(main._state_store, "commit_change", fail_commit)
        assert client.post(f"/api/incidents/{tid2}/resolve", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 503
        assert main._store[tid2]["status"] == "accepted"
        assert len(main._audit_log) == audit_before_resolve

        assert client.post(
            f"/api/incidents/{tid}/cancel",
            headers={"Authorization": f"Bearer {rep_token}"},
        ).status_code == 503
        assert main._store[tid]["status"] == "acknowledged"

        import asyncio

        main._store[tid]["triage_status"] = "pending"
        main._store[tid].get("stage_timestamps", {}).pop("triaged", None)
        audit_before_enrich = len(main._audit_log)
        asyncio.run(main._enrich(tid))
        assert main._store[tid].get("triage_status") == "pending"
        assert "triaged" not in (main._store[tid].get("stage_timestamps") or {})
        assert len(main._audit_log) == audit_before_enrich


def test_idempotency_replay_conflict_and_coordinate_masking_on_decisions(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh", "joshwahib")
        vol_token, vol_id = login(client, "vol-ahmad", "ahmadrelawan2026")
        adm_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        inc_payload = {"title": "Pohon Besar Tumbang", "category": "facility", "latitude": -6.365432, "longitude": 106.831654, "location_source": "gps"}
        r1 = client.post("/api/incidents", headers={"Authorization": f"Bearer {rep_token}", "Idempotency-Key": "int02-inc-1"}, json=inc_payload)
        r2 = client.post("/api/incidents", headers={"Authorization": f"Bearer {rep_token}", "Idempotency-Key": "int02-inc-1"}, json=inc_payload)
        r_conflict = client.post("/api/incidents", headers={"Authorization": f"Bearer {rep_token}", "Idempotency-Key": "int02-inc-1"}, json={**inc_payload, "title": "Mutated"})
        assert r1.status_code == 201 and r2.status_code == 200
        assert r2.headers.get("Idempotency-Replayed") == "true"
        assert r2.json()["id"] == r1.json()["id"]
        assert r_conflict.status_code == 409

        tid = r1.json()["id"]
        assert r1.json()["location_precision"] == "exact"

        # Anonymous viewer and rejecting non-accepted volunteer only see coarse coords
        anon = client.get(f"/api/incidents/{tid}").json()
        assert anon["location_precision"] == "coarse" and "latitude" not in anon

        offer_res = client.post(f"/api/incidents/{tid}/offer", headers={"Authorization": f"Bearer {adm_token}"}, json={"volunteer_ref": vol_id}).json()
        assert offer_res["location_precision"] == "exact"  # Admin sees exact

        rejected = client.post(f"/api/incidents/{tid}/reject", headers={"Authorization": f"Bearer {vol_token}"}, json={"note": "Jauh"}).json()
        assert rejected["location_precision"] == "coarse" and "latitude" not in rejected

        accepted = client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {vol_token}"}).json()
        assert accepted["location_precision"] == "exact" and accepted["latitude"] == -6.365432
