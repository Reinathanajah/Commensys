"""End-to-end tests for <=1 year user reporting & volunteering calendar history pipeline."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.incident_workflow import audit_entry


def _register_verify(client: TestClient, *, username: str, email: str, phone: str, password: str) -> tuple[str, str]:
    reg = client.post(
        "/api/auth/register",
        json={"username": username, "phone": phone, "email": email, "password": password},
    )
    assert reg.status_code == 201, reg.text
    ver = client.post(
        "/api/auth/verify-otp",
        json={"identifier": reg.json()["challenge_id"], "otp_code": reg.json()["dev_otp_hint"]},
    )
    assert ver.status_code == 200, ver.text
    body = ver.json()
    return body["access_token"], body["user"]["id"]


def test_calendar_history_requires_auth_and_clamps_to_one_year_max(tmp_path: Path) -> None:
    db_path = tmp_path / "calendar_history.sqlite3"
    main.configure_state_store(db_path)

    with TestClient(main.app) as client:
        assert client.get("/api/auth/me/calendar").status_code == 401
        assert client.get("/api/incidents/history").status_code == 401

        rep_tok, rep_id = _register_verify(
            client, username="rep_cal", email="repcal@commensys.local", phone="+628111111111", password="Password111!",
        )
        vol_tok, vol_id = _register_verify(
            client, username="vol_cal", email="volcal@commensys.local", phone="+628222222222", password="Password222!",
        )
        rep_headers = {"Authorization": f"Bearer {rep_tok}"}
        vol_headers = {"Authorization": f"Bearer {vol_tok}"}
        # Promote second user to volunteer in store for task acceptance and trigger broadcast promotion.
        main.auth_service.auth_service._users_by_id[vol_id]["role"] = "volunteer"  # noqa: SLF001
        main._require_store().upsert_user(main.auth_service.auth_service._users_by_id[vol_id])  # noqa: SLF001

        assert client.get("/api/auth/me/calendar?days=367", headers=rep_headers).status_code == 422

        created = client.post(
            "/api/incidents",
            headers=rep_headers,
            json={
                "title": "Keseleo Dekat Halte",
                "description": "Korban butuh bantuan perban segera di dekat halte selatan.",
                "category": "medical",
                "latitude": -6.364123,
                "longitude": 106.828456,
                "location_source": "gps",
                "severity": "high",
                "reporter_name": "Reporter Cal",
                "location_name": "Halte Selatan",
            },
        )
        assert created.status_code == 201, created.text
        ticket_id = created.json()["id"]
        # Trigger pending -> broadcast promotion cleanly via volunteer tasks queue endpoint.
        client.get("/api/volunteer/tasks", headers=vol_headers)

        accepted = client.post(f"/api/incidents/{ticket_id}/accept", headers=vol_headers, json={"note": "Menuju lokasi"})
        assert accepted.status_code == 200, accepted.text

        # Insert an expired (>1 year) report directly into persisted store to test 366-day clamp.
        old_dt = (datetime.now(timezone.utc) - timedelta(days=400)).isoformat()
        old_ticket = {
            **main._store[ticket_id],
            "id": "INC-OLD-400D",
            "title": "Laporan Lama > 1 Tahun",
            "description": "Harus tidak muncul di jendela 1 tahun.",
            "reporter_ref": rep_id,
            "accepted_by": None,
            "accepted_volunteer_ids": [],
            "offers": [],
            "created_at": old_dt,
            "stage_timestamps": {"acknowledged": old_dt},
            "pipeline_stages": [],
        }
        main._store["INC-OLD-400D"] = old_ticket
        main._require_store().commit_change("INC-OLD-400D", old_ticket, audit_entry("INC-OLD-400D", rep_id, "create"))

        rep_res = client.get("/api/incidents/history", headers=rep_headers)
        assert rep_res.status_code == 200, rep_res.text
        rep_body = rep_res.json()
        assert rep_body["max_days"] == 366
        assert rep_body["total_requests"] == 1
        assert rep_body["total_volunteers"] == 0
        assert [i["id"] for i in rep_body["items"]] == [ticket_id]
        assert rep_body["items"][0]["activity_label"] == "Request Ticket"
        assert "Korban butuh bantuan" in rep_body["items"][0]["brief_explanation"]
        assert "latitude" not in rep_body["items"][0] and "longitude" not in rep_body["items"][0]

        date_key = rep_body["items"][0]["date_key"]
        vol_res = client.get(f"/api/auth/me/calendar?date={date_key}", headers=vol_headers)
        assert vol_res.status_code == 200, vol_res.text
        vol_body = vol_res.json()
        assert vol_body["total_requests"] == 0
        assert vol_body["total_volunteers"] == 1
        assert vol_body["selected_items"][0]["activity_label"] == "Volunteer Ticket"
        assert vol_body["dates"][date_key]["has_volunteer"] is True

        # Ensure minor clock skew (+30s) still persists immediately on /api/auth/me/calendar.
        skew_dt = (datetime.now(timezone.utc) + timedelta(seconds=30)).isoformat()
        skew_ticket = {
            **main._store[ticket_id],
            "id": "FAS9988RE",
            "title": "Fasilitas Lampu Mati",
            "reporter_ref": rep_id,
            "created_at": skew_dt,
            "stage_timestamps": {"acknowledged": skew_dt},
            "offers": [],
            "accepted_by": None,
            "accepted_volunteer_ids": [],
        }
        main._store["FAS9988RE"] = skew_ticket
        skew_res = client.get("/api/auth/me/calendar", headers=rep_headers)
        assert skew_res.status_code == 200, skew_res.text
        assert skew_res.json()["total_requests"] == 2
        assert all("WIB" not in str(item.get("time_wib", "")) for item in skew_res.json()["items"])

        tz_tok, tz_id = _register_verify(
            client, username="rep_tz", email="reptz@commensys.local", phone="+628333333333", password="Password333!",
        )
        tz_headers = {"Authorization": f"Bearer {tz_tok}"}
        tz_put = client.put(
            "/api/auth/me/timezone",
            headers=tz_headers,
            json={"tz_offset_minutes": 540, "tz_name": "Asia/Tokyo"},
        )
        assert tz_put.status_code == 200, tz_put.text
        assert tz_put.json()["tz_offset_minutes"] == 540

        inc_tokyo = client.post(
            "/api/incidents",
            headers={**tz_headers, "X-Device-Tz-Offset": "540"},
            json={
                "title": "Dahan Pohon Menjuntai",
                "description": "Menyentuh kabel trotoar.",
                "category": "other",
                "latitude": -6.368,
                "longitude": 106.822,
                "location_source": "gps",
                "severity": "low",
                "reporter_name": "Reporter Tz",
            },
        )
        assert inc_tokyo.status_code == 201, inc_tokyo.text
        tokyo_body = inc_tokyo.json()
        assert tokyo_body["tz_offset_minutes"] == 540
        assert "WIB" not in str(tokyo_body.get("display_time", ""))
        assert "," in str(tokyo_body.get("submission_display", ""))

        from backend.app.routers.user_relations_router import annotate_ticket_time_view  # noqa: PLC0415

        wib_view = annotate_ticket_time_view({"created_at": "2026-11-19T03:30:00+00:00"}, 420)
        assert wib_view["display_time"] == "10:30"
        assert wib_view["submission_display"] == "19 November 2026, 10:30"

        # Wipe in-memory & Redis timezone cache & prove timezone survives via SQLite read-through.
        from backend.app.cache import canonical_fallback_store  # noqa: PLC0415

        canonical_fallback_store._tz_by_user.clear()  # noqa: SLF001
        canonical_fallback_store._client.delete(f"tz:user:{tz_id}")  # noqa: SLF001
        tz_rows = main._require_store().load_user_timezones()  # noqa: SLF001
        assert tz_rows[tz_id] == (540, "Asia/Tokyo")
        tz_get = client.get("/api/auth/me/timezone", headers=tz_headers)
        assert tz_get.status_code == 200, tz_get.text
        assert tz_get.json()["tz_offset_minutes"] == 540
