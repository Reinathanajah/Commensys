from __future__ import annotations
import os

from fastapi.testclient import TestClient

from backend.app import main

from .conftest import auth_hdr, login, recv_until_bounded


def test_vs02_review_queue_rbac_correct_split_and_audit_lifecycle(isolated_env) -> None:
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        admin_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        vol_token, vol_id = login(client, "ahmad@commensys.local", "ahmadrelawan2026")

        # 1. Create two nearby incidents of same category so DBSCAN clusters them
        inc1 = client.post(
            "/api/incidents",
            headers=auth_hdr(rep_token),
            json={
                "title": "Insiden kurang jelas titik satu",
                "description": "Ada gangguan di dekat pos satpam.",
                "category": "security",
                "severity": "low",
                "latitude": -6.3620,
                "longitude": 106.8240,
                "location_source": "gps",
            },
        )
        assert inc1.status_code == 201
        tid1 = inc1.json()["id"]

        inc2 = client.post(
            "/api/incidents",
            json={
                "title": "Laporan lanjutan titik sama",
                "description": "Situasi serupa masih berlangsung.",
                "category": "security",
                "severity": "medium",
                "latitude": -6.3621,
                "longitude": 106.8241,
                "location_source": "gps",
            },
        )
        assert inc2.status_code == 201
        tid2 = inc2.json()["id"]

        # Reporter receives 403 on Admin CAD endpoints
        assert client.get("/api/review-queue", headers=auth_hdr(rep_token)).status_code == 403
        assert (
            client.post(
                f"/api/incidents/{tid1}/correct",
                headers=auth_hdr(rep_token),
                json={"urgency": "P1"},
            ).status_code
            == 403
        )
        assert (
            client.post(f"/api/incidents/{tid1}/split", headers=auth_hdr(rep_token)).status_code
            == 403
        )

        # Admin recomputes DBSCAN clusters cleanly & verifies clustering on tid1/tid2
        recompute = client.post("/api/clusters/recompute", headers=auth_hdr(admin_token), json={})
        assert recompute.status_code == 200
        stored1 = client.get(f"/api/incidents/{tid1}", headers=auth_hdr(admin_token)).json()
        stored2 = client.get(f"/api/incidents/{tid2}", headers=auth_hdr(admin_token)).json()
        assert stored1["cluster_id"] is not None
        assert stored1["cluster_id"] == stored2["cluster_id"]

        # Review queue contains low-confidence ticket needing human review
        queue = client.get("/api/review-queue", headers=auth_hdr(admin_token)).json()
        queue_ids = {item["id"] for item in queue}
        assert tid1 in queue_ids

        # Connect Admin WS to assert live CAD mutation frames
        with client.websocket_connect(f"/ws/alerts?token={admin_token}") as admin_ws:
            recv_until_bounded(admin_ws, "hello")

            # Admin corrects triage -> triage_status="reviewed", needs_review=False, removed from queue
            corrected = client.post(
                f"/api/incidents/{tid1}/correct",
                headers=auth_hdr(admin_token),
                json={
                    "ai_category": "medical",
                    "urgency": "P1",
                    "reason": "Butuh tim P3K",
                },
            )
            assert corrected.status_code == 200
            corr_body = corrected.json()
            assert corr_body["triage_status"] == "reviewed"
            assert corr_body["needs_review"] is False
            assert corr_body["urgency"] == "P1"
            assert corr_body["ai_category"] == "medical"

            corr_frame = recv_until_bounded(
                admin_ws, "incident.corrected", predicate=lambda f: f.get("id") == tid1
            )
            assert corr_frame["triage_status"] == "reviewed"
            assert corr_frame["ai_category"] == "medical"
            assert "latitude" not in corr_frame and "longitude" not in corr_frame

            queue_after = client.get("/api/review-queue", headers=auth_hdr(admin_token)).json()
            assert tid1 not in {item["id"] for item in queue_after}

            # Admin splits cluster -> clears cluster_id & locks split against recompute
            split = client.post(f"/api/incidents/{tid1}/split", headers=auth_hdr(admin_token))
            assert split.status_code == 200
            assert split.json()["cluster_id"] is None
            assert main._store[tid1]["cluster_split_locked"] is True

            split_frame = recv_until_bounded(
                admin_ws, "incident.cluster_split", predicate=lambda f: f.get("id") == tid1
            )
            assert "released_cluster_id" in split_frame

            # Recompute clusters respects cluster_split_locked=True
            client.post("/api/clusters/recompute", headers=auth_hdr(admin_token), json={})
            assert main._store[tid1]["cluster_id"] is None

            # Offer -> Accept -> Resolve lifecycle produces WS frames & audit log
            offer = client.post(
                f"/api/incidents/{tid1}/offer",
                headers=auth_hdr(admin_token),
                json={"volunteer_ref": vol_id, "note": "Penugasan posko"},
            )
            assert offer.status_code == 200
            recv_until_bounded(
                admin_ws, "incident.offered", predicate=lambda f: f.get("id") == tid1
            )

            accept = client.post(
                f"/api/incidents/{tid1}/accept",
                headers=auth_hdr(vol_token),
                json={"note": "Sedang menuju lokasi"},
            )
            assert accept.status_code == 200
            recv_until_bounded(
                admin_ws, "incident.assignment_accepted", predicate=lambda f: f.get("id") == tid1
            )

            resolve = client.post(
                f"/api/incidents/{tid1}/resolve",
                headers=auth_hdr(admin_token),
                json={"note": "Kasus tuntas"},
            )
            assert resolve.status_code == 200
            assert resolve.json()["status"] == "resolved"
            recv_until_bounded(
                admin_ws, "incident.resolved", predicate=lambda f: f.get("id") == tid1
            )

        # Verify full audit trail + reporter pipeline summary coherence
        audit_rows = client.get(f"/api/audit?incident_id={tid1}", headers=auth_hdr(admin_token)).json()
        actions = [row["action"] for row in audit_rows]
        for expected in ("create", "ai_classify", "correct", "split", "assignment_offer", "assignment_accept", "resolve"):
            assert expected in actions, f"Missing audit action {expected} in {actions}"

        pipeline = client.get(
            f"/api/incidents/{tid1}/pipeline", headers=auth_hdr(rep_token)
        ).json()
        assert pipeline["current_status"] == "resolved"
        assert "resolved" in pipeline["stage_timestamps"]
