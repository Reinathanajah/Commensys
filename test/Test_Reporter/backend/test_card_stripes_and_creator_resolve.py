from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import config, main
from backend.app.matching.ws_personalizer import build_match_context, personalize_ws_frame_for_subscriber
from backend.app.persistence.postgres.extended_fields import extract_extra_fields, hydrate_extended_incident_defaults
from backend.app.realtime.volunteer_queue import resolve_card_stripe_keys
from backend.app.workflow.lifecycle_events import build_lifecycle_frame


def _login(client: TestClient, username: str, password: str) -> tuple[str, str]:
    res = client.post("/api/auth/login", json={"username_or_email": username, "password": password})
    assert res.status_code == 200
    body = res.json()
    return str(body["access_token"]), str(body["user"]["id"])


def test_resolve_card_stripe_keys_combinations() -> None:
    assert resolve_card_stripe_keys({"urgency": "P1", "status": "broadcast"}) == ["darurat"]
    assert resolve_card_stripe_keys({"urgency": "P2", "status": "broadcast"}) == ["moderate"]
    assert resolve_card_stripe_keys({"urgency": "P3", "status": "broadcast"}) == ["normal"]
    assert resolve_card_stripe_keys({"urgency": "P4", "status": "broadcast"}) == ["lainnya"]

    rec_match = {"score": 0.65, "recommended": True, "excluded_by_preference": False}
    low_match = {"score": 0.40, "recommended": True, "excluded_by_preference": False}
    excluded_match = {"score": 0.90, "recommended": False, "excluded_by_preference": True}

    assert resolve_card_stripe_keys({"urgency": "P1", "status": "broadcast"}, survey_match=rec_match) == [
        "darurat", "recommended",
    ]
    assert resolve_card_stripe_keys({"urgency": "P3", "status": "accepted"}, survey_match=low_match) == [
        "normal", "accepted",
    ]
    assert resolve_card_stripe_keys({"urgency": "P2", "status": "accepted"}, survey_match=excluded_match) == [
        "moderate", "accepted",
    ]
    assert resolve_card_stripe_keys({"urgency": "P1", "status": "accepted"}, survey_match=rec_match) == [
        "darurat", "recommended", "accepted",
    ]
    assert resolve_card_stripe_keys({"urgency": "P1", "status": "resolved"}, survey_match=rec_match) == [
        "resolved",
    ]


def test_creator_resolve_accepted_ticket_and_card_stripes_persist(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    config.get_settings.cache_clear()
    db_path = tmp_path / "stripes_state.sqlite3"
    main.configure_state_store(db_path)

    with TestClient(main.app) as client:
        rep_token, _ = _login(client, "wahibjosh@gmail.com", "joshwahib")
        vol_token, _ = _login(client, "ahmad@commensys.local", "ahmadrelawan2026")

        with client.websocket_connect(f"/ws/alerts?token={rep_token}"):
            created = client.post(
                "/api/events",
                headers={"Authorization": f"Bearer {vol_token}"},
                json={
                    "channel": "sos",
                    "quick_sos": True,
                    "title": "Kabel Tegangan Putus",
                    "description": "Tiang listrik miring di tepi jalan utama.",
                    "category": "Fasilitas",
                    "latitude": -6.3649,
                    "longitude": 106.8312,
                    "location_source": "gps",
                },
            )
            assert created.status_code == 201
            tid = created.json()["id"]
            assert created.json()["card_stripes"] == ["darurat"]

        # Unrelated reporter cannot resolve (403); admin resolving before accept returns 409;
        # while the owning creator CAN mark their own open broadcast ticket resolved ("Tandai Selesai").
        early_resolve_other = client.post(f"/api/incidents/{tid}/resolve", headers={"Authorization": f"Bearer {rep_token}"})
        assert early_resolve_other.status_code == 403
        open_own = client.post(
            "/api/events",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={
                "channel": "incident", "title": "Pagar Sekolah Rusak",
                "description": "Sudah ditangani warga sekitar secara swadaya.",
                "category": "Fasilitas", "latitude": -6.3641, "longitude": 106.8315, "location_source": "manual",
            },
        )
        assert open_own.status_code == 201
        open_tid = open_own.json()["id"]
        owner_open_resolve = client.post(f"/api/incidents/{open_tid}/resolve", headers={"Authorization": f"Bearer {rep_token}"})
        assert owner_open_resolve.status_code == 200
        assert owner_open_resolve.json()["status"] == "resolved"
        assert owner_open_resolve.json()["card_stripes"] == ["resolved"]

        # Verified community user (reporter role) accepts open broadcast ticket.
        accepted = client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {rep_token}"})
        assert accepted.status_code == 200
        assert accepted.json()["status"] == "accepted"
        assert accepted.json()["card_stripes"] == ["darurat", "accepted"]

        # Once accepted, creator cannot cancel (409), and creator (even with volunteer role) CAN resolve!
        cancel_after = client.post(f"/api/incidents/{tid}/cancel", headers={"Authorization": f"Bearer {vol_token}"})
        assert cancel_after.status_code == 409

        resolved = client.post(f"/api/incidents/{tid}/resolve", headers={"Authorization": f"Bearer {vol_token}"})
        assert resolved.status_code == 200
        assert resolved.json()["status"] == "resolved"
        assert resolved.json()["card_stripes"] == ["resolved"]

    # Persistence reload retains card_stripes across SQLite reload & extended field helpers.
    main.configure_state_store(db_path)
    with TestClient(main.app) as client2:
        rep_token2, _ = _login(client2, "wahibjosh@gmail.com", "joshwahib")
        loaded = client2.get(f"/api/incidents/{tid}", headers={"Authorization": f"Bearer {rep_token2}"})
        assert loaded.status_code == 200
        assert loaded.json()["card_stripes"] == ["resolved"]

    extra = extract_extra_fields({"card_stripes": ["darurat", "accepted"]})
    assert extra["card_stripes"] == ["darurat", "accepted"]
    hydrated: dict = {"extra_fields": extra}
    hydrate_extended_incident_defaults(hydrated)
    assert hydrated["card_stripes"] == ["darurat", "accepted"]


def test_ws_lifecycle_frame_preserves_personalized_card_stripes() -> None:
    ticket = {
        "id": "MED1001AH",
        "status": "accepted",
        "urgency": "P1",
        "title": "Evakuasi Banjir Komplek",
        "description": "Butuh evakuasi banjir dan pompa air segera.",
        "category": "evacuation",
        "accepted_volunteer_ids": ["rep-wahib"],
        "offered_to_list": [],
        "survey_matches": {},
    }
    raw_frame = build_lifecycle_frame("incident.assignment_accepted", ticket)
    assert raw_frame["card_stripes"] == ["darurat", "accepted"]
    assert raw_frame["_match_context"]["status"] == "accepted"
    assert build_match_context(ticket)["status"] == "accepted"

    subscriber = {
        "id": "vol-ahmad",
        "survey_completed": True,
        "profession": "Relawan Evakuasi",
        "interests_text": "evakuasi banjir pompa air",
        "interest_categories": ["evacuation"],
    }
    personalized = personalize_ws_frame_for_subscriber(raw_frame, raw_frame, subscriber)
    assert "darurat" in personalized["card_stripes"]
    assert "accepted" in personalized["card_stripes"]
    if personalized.get("survey_match", {}).get("score", 0) > 0.40:
        assert personalized["card_stripes"] == ["darurat", "recommended", "accepted"]
