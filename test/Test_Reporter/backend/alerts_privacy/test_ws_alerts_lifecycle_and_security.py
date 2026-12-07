from __future__ import annotations
import os

from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from backend.app import main
from .conftest import login, recv_json_bounded, recv_until_bounded

_SENSITIVE_COORD_KEYS = {"latitude", "longitude", "approx_latitude", "approx_longitude"}


def test_ws_alerts_auth_keepalive_and_command_isolation(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh", "joshwahib")
        created = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={
                "title": "Uji Isolasi WS",
                "category": "security",
                "severity": "medium",
                "latitude": -6.364,
                "longitude": 106.828,
                "location_source": "gps",
            },
        ).json()
        tid = created["id"]

        # Bad bearer token fails handshake cleanly
        with pytest.raises(WebSocketDisconnect):
            with client.websocket_connect("/ws/alerts?token=forged.jwt.token"):
                pass

        with client.websocket_connect(f"/ws/alerts?token={rep_token}") as ws:
            assert recv_json_bounded(ws)["type"] == "hello"
            # Malformed text, mutating commands, and invalid objects are ignored
            ws.send_text("{not-json")
            ws.send_json({"type": "accept", "id": tid})
            ws.send_json({"type": "resolve", "id": tid})
            ws.send_json({"type": "ping"})
            pong = recv_until_bounded(ws, "pong")
            assert isinstance(pong.get("ts"), str) and pong["ts"]

        # Confirm ticket state was untouched by spoofed WS mutation commands
        assert main._store[tid]["status"] == "acknowledged"
        assert main._store[tid].get("accepted_by") is None


def test_ws_alerts_emits_all_lifecycle_frames_without_coordinates(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh", "joshwahib")
        vol_token, vol_id = login(client, "vol-ahmad", "ahmadrelawan2026")
        adm_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        with client.websocket_connect(f"/ws/alerts?token={rep_token}") as ws:
            assert recv_json_bounded(ws)["type"] == "hello"

            inc = client.post(
                "/api/incidents",
                headers={"Authorization": f"Bearer {rep_token}"},
                json={
                    "title": "Trafo Meledak",
                    "description": "Listrik padam 1 blok",
                    "category": "fire",
                    "severity": "critical",
                    "latitude": -6.364211,
                    "longitude": 106.828711,
                    "location_source": "gps",
                },
            ).json()
            tid = inc["id"]
            f_created = recv_until_bounded(ws, "incident.created")
            assert f_created["id"] == tid and f_created["status"] == "acknowledged"

            client.post(f"/api/incidents/{tid}/offer", headers={"Authorization": f"Bearer {adm_token}"}, json={"volunteer_ref": vol_id, "note": "Cepat"})
            f_offered = recv_until_bounded(ws, "incident.offered")
            assert f_offered["offered_to"] == vol_id

            client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {vol_token}"}, json={"note": "OTW"})
            f_accepted = recv_until_bounded(ws, "incident.assignment_accepted")
            assert f_accepted["status"] == "accepted"

            client.post(f"/api/incidents/{tid}/resolve", headers={"Authorization": f"Bearer {vol_token}"}, json={"note": "Aman"})
            f_resolved = recv_until_bounded(ws, "incident.resolved")
            assert f_resolved["status"] == "resolved"

            client.post(f"/api/incidents/{tid}/correct", headers={"Authorization": f"Bearer {adm_token}"}, json={"urgency": "P1", "reason": "Prioritas gardu"})
            f_corrected = recv_until_bounded(ws, "incident.corrected")
            assert f_corrected["urgency"] == "P1"

            main._store[tid]["cluster_id"] = "clu-int02-1"
            client.post(f"/api/incidents/{tid}/split", headers={"Authorization": f"Bearer {adm_token}"})
            f_split = recv_until_bounded(ws, "incident.cluster_split")
            assert f_split["released_cluster_id"] == "clu-int02-1"

            for frame in (f_created, f_offered, f_accepted, f_resolved, f_corrected, f_split):
                assert _SENSITIVE_COORD_KEYS.isdisjoint(frame.keys())


def test_cancel_incident_lifecycle_permissions_and_ws_broadcast(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh", "joshwahib")
        vol_token, _ = login(client, "vol-ahmad", "ahmadrelawan2026")
        with client.websocket_connect(f"/ws/alerts?token={rep_token}") as ws:
            assert recv_json_bounded(ws)["type"] == "hello"

            inc = client.post(
                "/api/incidents",
                headers={"Authorization": f"Bearer {rep_token}"},
                json={"title": "Salah Pencet", "category": "other", "latitude": -6.364, "longitude": 106.828, "location_source": "manual"},
            ).json()
            tid = inc["id"]
            assert recv_until_bounded(ws, "incident.created")["id"] == tid

            # Volunteer / unauthenticated actor cannot cancel another user's incident
            assert client.post(f"/api/incidents/{tid}/cancel").status_code == 401
            assert client.post(f"/api/incidents/{tid}/cancel", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 403

            cancelled = client.post(
                f"/api/incidents/{tid}/cancel",
                headers={"Authorization": f"Bearer {rep_token}"},
                json={"note": "Dibatalkan pelapor"},
            )
            assert cancelled.status_code == 200
            assert cancelled.json()["status"] == "cancelled"
            assert cancelled.json()["purged"] is True
            frame = recv_until_bounded(ws, "incident.cancelled")
            assert frame["id"] == tid and frame["status"] == "cancelled" and frame["purged"] is True
            assert _SENSITIVE_COORD_KEYS.isdisjoint(frame.keys())

            # Purged incident disappears immediately from backend store/list & returns 404 on follow-ups.
            assert client.get(f"/api/incidents/{tid}", headers={"Authorization": f"Bearer {rep_token}"}).status_code == 404
            assert all(item["id"] != tid for item in client.get("/api/incidents", headers={"Authorization": f"Bearer {rep_token}"}).json())
            assert client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {vol_token}"}).status_code == 404
            assert client.post(f"/api/incidents/{tid}/cancel", headers={"Authorization": f"Bearer {rep_token}"}).status_code == 404

            # Reporter lock was released immediately on purge, so creating a fresh report succeeds.
            recreated = client.post(
                "/api/incidents",
                headers={"Authorization": f"Bearer {rep_token}"},
                json={"title": "Laporan Pengganti", "category": "other", "latitude": -6.364, "longitude": 106.828, "location_source": "manual"},
            )
            assert recreated.status_code == 201
