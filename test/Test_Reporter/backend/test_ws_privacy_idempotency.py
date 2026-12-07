import os
from pathlib import Path

from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect
import pytest

from backend.app import config, main

_COORD_KEYS = {"latitude", "longitude", "approx_latitude", "approx_longitude"}


def _setup_env(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    config.get_settings.cache_clear()
    main.configure_state_store(tmp_path / "state.sqlite3")


def _login(client: TestClient, username: str, password: str) -> tuple[str, str]:
    resp = client.post("/api/auth/login", json={"username_or_email": username, "password": password})
    assert resp.status_code == 200
    body = resp.json()
    return body["access_token"], body["user"]["id"]


def _recv_until(ws, expected_type: str) -> dict:
    for _ in range(8):
        frame = ws.receive_json()
        if frame.get("type") == expected_type:
            return frame
    raise AssertionError(f"Expected WS frame {expected_type} not received")


def test_ws_ping_pong_ignores_commands_and_rejects_bad_token(tmp_path: Path, monkeypatch) -> None:
    _setup_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        reporter_token, _ = _login(client, "wahibjosh", "joshwahib")
        with pytest.raises(WebSocketDisconnect):
            with client.websocket_connect("/ws/alerts?token=bad.jwt.value"):
                pass

        with client.websocket_connect(f"/ws/alerts?token={reporter_token}") as ws:
            assert ws.receive_json()["type"] == "hello"
            ws.send_json({"type": "exec", "command": "drop_all"})
            ws.send_json({"type": "ping"})
            pong = ws.receive_json()
            assert pong["type"] == "pong"
            assert isinstance(pong["ts"], str) and pong["ts"]


def test_ws_broadcasts_full_incident_lifecycle_without_coords(tmp_path: Path, monkeypatch) -> None:
    _setup_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        rep_token, _ = _login(client, "wahibjosh", "joshwahib")
        vol_token, vol_id = _login(client, "vol-ahmad", "ahmadrelawan2026")
        adm_token, _ = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        with client.websocket_connect("/ws/alerts") as ws:
            assert ws.receive_json()["type"] == "hello"
            created = client.post(
                "/api/incidents",
                headers={"Authorization": f"Bearer {rep_token}"},
                json={
                    "title": "Banjir Jl Margonda",
                    "description": "Air naik cepat",
                    "category": "other",
                    "severity": "high",
                    "latitude": -6.3642,
                    "longitude": 106.8287,
                    "location_source": "gps",
                },
            ).json()
            ticket_id = created["id"]
            f_created = _recv_until(ws, "incident.created")
            assert f_created["id"] == ticket_id
            assert f_created["status"] == "acknowledged"

            client.post(
                f"/api/incidents/{ticket_id}/offer",
                headers={"Authorization": f"Bearer {adm_token}"},
                json={"volunteer_ref": vol_id, "note": "Merapat"},
            )
            f_offered = _recv_until(ws, "incident.offered")
            assert f_offered["offered_to"] == vol_id

            client.post(
                f"/api/incidents/{ticket_id}/accept",
                headers={"Authorization": f"Bearer {vol_token}"},
                json={"note": "Menuju TKP"},
            )
            f_accepted = _recv_until(ws, "incident.assignment_accepted")
            assert f_accepted["status"] == "accepted"

            client.post(
                f"/api/incidents/{ticket_id}/resolve",
                headers={"Authorization": f"Bearer {vol_token}"},
                json={"note": "Tertangani"},
            )
            f_resolved = _recv_until(ws, "incident.resolved")
            assert f_resolved["status"] == "resolved"

            client.post(
                f"/api/incidents/{ticket_id}/correct",
                headers={"Authorization": f"Bearer {adm_token}"},
                json={"urgency": "P1", "reason": "Evakuasi lansia"},
            )
            f_corrected = _recv_until(ws, "incident.corrected")
            assert f_corrected["urgency"] == "P1"

            main._store[ticket_id]["cluster_id"] = "clu-demo-1"
            client.post(
                f"/api/incidents/{ticket_id}/split",
                headers={"Authorization": f"Bearer {adm_token}"},
            )
            f_split = _recv_until(ws, "incident.cluster_split")
            assert f_split["released_cluster_id"] == "clu-demo-1"

            for frame in (f_created, f_offered, f_accepted, f_resolved, f_corrected, f_split):
                assert _COORD_KEYS.isdisjoint(frame.keys())
