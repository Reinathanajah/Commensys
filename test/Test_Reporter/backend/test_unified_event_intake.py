from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import re

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.workflow.constants import new_ticket_id


def _login(client: TestClient, username: str, password: str) -> str:
    res = client.post("/api/auth/login", json={"username_or_email": username, "password": password})
    assert res.status_code == 200
    return str(res.json()["access_token"])


def _recv_until(ws, target_types: set[str], max_frames: int = 8) -> dict[str, dict]:
    found: dict[str, dict] = {}
    with ThreadPoolExecutor(max_workers=1) as pool:
        for _ in range(max_frames):
            frame = pool.submit(ws.receive_json).result(timeout=2.0)
            ftype = str(frame.get("type") or "")
            if ftype in target_types:
                found[ftype] = frame
            if target_types <= set(found):
                break
    return found


def test_unified_events_sos_channel_preserves_custom_title_and_enforces_rules() -> None:
    with TestClient(main.app) as client:
        tok = _login(client, "wahibjosh", "joshwahib")
        headers = {"Authorization": f"Bearer {tok}", "Idempotency-Key": "unified-sos-1"}
        payload = {
            "channel": "sos",
            "quick_sos": True,
            "title": "Evakuasi Lantai 3",
            "description": "Korban sesak napas butuh oksigen.",
            "category": "Medis",
            "latitude": -6.3649,
            "longitude": 106.8312,
            "location_source": "gps",
        }
        with client.websocket_connect(f"/ws/alerts?token={tok}") as ws:
            first = client.post("/api/events", headers=headers, json=payload)
            assert first.status_code == 201
            ticket = first.json()
            assert re.fullmatch(r"MED\d{4}WA", ticket["id"]), ticket["id"]
            assert re.fullmatch(r"FAS\d{4}RE", new_ticket_id(category="facility", display_name="Reinathan Ezkhiel"))
            assert ticket["title"] == "Evakuasi Lantai 3"
            assert ticket["urgency"] == "P1"
            assert ticket["urgency_source"] == "sos_default_pending_triage"
            assert "X-SOS-Budget-S" in first.headers
            frames = _recv_until(ws, {"incident.sos", "incident.broadcast"})
            assert set(frames) == {"incident.sos", "incident.broadcast"}

        replay = client.post("/api/events", headers=headers, json=payload)
        assert replay.status_code == 200
        assert replay.json()["id"] == ticket["id"]
        assert replay.headers.get("Idempotency-Replayed") == "true"

        conflict = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {tok}", "Idempotency-Key": "unified-sos-2"},
            json={**payload, "title": "SOS Ganda"},
        )
        assert conflict.status_code == 409

        audit = client.get("/api/audit", headers={"Authorization": f"Bearer {tok}"}).json()
        creates = [e for e in audit if e.get("incident_id") == ticket["id"] and e.get("action") == "create"]
        assert len(creates) == 1
        assert creates[0]["detail"]["channel"] == "sos"
        assert creates[0]["detail"]["quick_sos"] is True


def test_unified_events_default_channel_requires_title_and_uses_p3() -> None:
    with TestClient(main.app) as client:
        tok = _login(client, "wahibjosh", "joshwahib")
        headers = {"Authorization": f"Bearer {tok}"}

        missing_title = client.post(
            "/api/events",
            headers=headers,
            json={
                "description": "Tiang miring",
                "category": "Fasilitas",
                "latitude": -6.365,
                "longitude": 106.831,
                "location_source": "manual",
            },
        )
        assert missing_title.status_code == 422

        created = client.post(
            "/api/events",
            headers=headers,
            json={
                "title": "Tiang Listrik Miring",
                "description": "Dekat gerbang selatan",
                "category": "Fasilitas",
                "severity": "high",
                "latitude": -6.365,
                "longitude": 106.831,
                "location_source": "manual",
            },
        )
        assert created.status_code == 201
        body = created.json()
        assert body["status"] == "acknowledged"
        assert body["urgency"] == "P3"


def test_unified_events_inform_event_channel_alias_normalizes_to_form() -> None:
    with TestClient(main.app) as client:
        tok = _login(client, "wahibjosh", "joshwahib")
        inform_form = client.post(
            "/api/events",
            headers={"Authorization": f"Bearer {tok}"},
            json={
                "channel": "inform_event",
                "title": "Jalan Berlubang",
                "description": "Depan gerbang timur sangat licin.",
                "category": "Fasilitas",
                "latitude": -6.3652,
                "longitude": 106.8315,
                "location_source": "manual",
            },
        )
        assert inform_form.status_code == 201
        tid = inform_form.json()["id"]
        assert inform_form.json()["title"] == "Jalan Berlubang"
        assert inform_form.json()["status"] == "acknowledged"
        audit = client.get("/api/audit", headers={"Authorization": f"Bearer {tok}"}).json()
        creates = [e for e in audit if e.get("incident_id") == tid and e.get("action") == "create"]
        assert creates[0]["detail"]["channel"] == "form"


def test_sos_route_keeps_default_title_and_supports_baseline_title() -> None:
    with TestClient(main.app) as client:
        tok = _login(client, "wahibjosh", "joshwahib")
        res = client.post(
            "/api/sos",
            headers={"Authorization": f"Bearer {tok}"},
            json={
                "latitude": -6.366,
                "longitude": 106.832,
                "location_source": "gps",
                "title": "Darurat Cepat (SOS)",
            },
        )
        assert res.status_code == 201
        assert res.json()["title"] == "Darurat Cepat (SOS)"
        assert res.json()["urgency"] == "P1"


def test_regular_form_submit_immediately_broadcasts_when_ws_subscriber_active() -> None:
    with TestClient(main.app) as client:
        tok = _login(client, "wahibjosh", "joshwahib")
        with client.websocket_connect(f"/ws/alerts?token={tok}") as ws:
            created = client.post(
                "/api/incidents",
                headers={"Authorization": f"Bearer {tok}", "Idempotency-Key": "form-bcast-1"},
                json={
                    "channel": "form",
                    "title": "Monyet Tumbang",
                    "description": "Butuh evakuasi segera di lapangan.",
                    "category": "Lainnya",
                    "severity": "medium",
                    "latitude": -6.3655,
                    "longitude": 106.8318,
                    "location_source": "manual",
                },
            )
            assert created.status_code == 201
            assert created.json()["status"] == "broadcast"
            frames = _recv_until(ws, {"incident.created", "incident.broadcast"})
            assert frames["incident.created"]["status"] == "acknowledged"
            assert frames["incident.broadcast"]["status"] == "broadcast"
