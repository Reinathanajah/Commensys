from __future__ import annotations
import os

from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from .conftest import create_volunteer, login, recv_json_bounded, recv_until_bounded


def test_queue_auth_isolation_targeted_reoffer_and_reject_flow(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        assert client.get("/api/volunteer/tasks").status_code == 401

        rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        vol_token, vol_id = login(client, "ahmad@commensys.local", "ahmadrelawan2026")
        adm_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        vol2_token, _ = create_volunteer(
            client, adm_token, "vol-int03-2", "Volunteer2Pass!", "+6281200030002"
        )

        t1 = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={
                "title": "Trafo Kampus Berasap",
                "category": "fire",
                "severity": "high",
                "latitude": -6.364123,
                "longitude": 106.828654,
                "location_source": "gps",
            },
        ).json()["id"]

        # Targeted offer to Ahmad (acknowledged ticket) stays invisible to vol2 even with include_broadcast=true
        off = client.post(
            f"/api/incidents/{t1}/offer",
            headers={"Authorization": f"Bearer {adm_token}"},
            json={"volunteer_ref": vol_id},
        )
        assert off.status_code == 200

        q_ahmad = client.get("/api/volunteer/tasks?include_broadcast=true", headers={"Authorization": f"Bearer {vol_token}"}).json()
        q_vol2 = client.get("/api/volunteer/tasks?include_broadcast=true", headers={"Authorization": f"Bearer {vol2_token}"}).json()
        assert [t["id"] for t in q_ahmad] == [t1]
        assert q_ahmad[0]["offer_status"] == "offered"
        assert q_vol2 == []

        # Ahmad rejects -> offer status=rejected, offered_to cleared, removed from Ahmad's queue, status stays acknowledged
        rej = client.post(
            f"/api/incidents/{t1}/reject",
            headers={"Authorization": f"Bearer {vol_token}"},
            json={"note": "Kendaraan sedang penuh"},
        )
        assert rej.status_code == 200
        assert rej.json()["status"] == "acknowledged"
        stored = main._store[t1]
        assert stored["offered_to"] is None
        assert stored["offers"][-1]["status"] == "rejected"
        assert stored["offers"][-1]["response_note"] == "Kendaraan sedang penuh"
        assert stored["offers"][-1]["responded_at"] is not None
        assert vol_id in stored["rejected_by"]
        assert client.get("/api/volunteer/tasks", headers={"Authorization": f"Bearer {vol_token}"}).json() == []

        # Admin explicitly re-offers to Ahmad -> clears Ahmad from rejected_by & restores offer
        reoff = client.post(
            f"/api/incidents/{t1}/offer",
            headers={"Authorization": f"Bearer {adm_token}"},
            json={"volunteer_ref": vol_id},
        )
        assert reoff.status_code == 200
        assert vol_id not in main._store[t1]["rejected_by"]
        assert [t["id"] for t in client.get("/api/volunteer/tasks", headers={"Authorization": f"Bearer {vol_token}"}).json()] == [t1]


def test_broadcast_stacking_urgency_order_and_50m_distance_masking(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        vol_token, _ = login(client, "ahmad@commensys.local", "ahmadrelawan2026")
        adm_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        low_id = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={"title": "Lampu Padam", "category": "facility", "latitude": -6.3651, "longitude": 106.8301, "location_source": "manual"},
        ).json()["id"]
        assert client.post(f"/api/incidents/{low_id}/correct", headers={"Authorization": f"Bearer {adm_token}"}, json={"urgency": "P3", "reason": "Urgency test"}).status_code == 200
        main._store[low_id]["status"] = "broadcast"

        with client.websocket_connect(f"/ws/alerts?token={vol_token}") as ws:
            assert recv_json_bounded(ws)["type"] == "hello"
            sos_id = client.post(
                "/api/sos",
                json={"category": "medical", "description": "Pingsan", "latitude": -6.368888, "longitude": 106.835555, "location_source": "gps"},
            ).json()["id"]
            recv_until_bounded(ws, "incident.broadcast")

        tasks = client.get(
            "/api/volunteer/tasks?include_broadcast=true&from_lat=-6.3635&from_lng=106.8256",
            headers={"Authorization": f"Bearer {vol_token}"},
        ).json()
        assert len(tasks) == 2
        # P1 SOS stacks ahead of P3 facility
        assert tasks[0]["id"] == sos_id and tasks[0]["urgency"] == "P1"
        assert tasks[1]["id"] == low_id
        for item in tasks:
            assert item["offer_status"] == "broadcast"
            assert item["location_precision"] == "coarse"
            assert "latitude" not in item and "longitude" not in item
            assert "approx_latitude" in item and "approx_longitude" in item
            assert item["distance_m_estimate"] % 50 == 0
