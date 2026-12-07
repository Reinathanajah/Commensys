"""Tests for /api/auth/me/stats linking 12-month statistics to real user attributes."""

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


def test_user_stats_links_user_attributes_and_tracks_monthly_activity(tmp_path: Path) -> None:
    db_path = tmp_path / "user_stats.sqlite3"
    main.configure_state_store(db_path)

    with TestClient(main.app) as client:
        assert client.get("/api/auth/me/stats").status_code == 401
        assert client.get("/api/incidents/stats").status_code == 401

        rep_tok, rep_id = _register_verify(
            client, username="rep_stat", email="repstat@commensys.local", phone="+628131111222", password="Password111!",
        )
        vol_tok, vol_id = _register_verify(
            client, username="vol_stat", email="volstat@commensys.local", phone="+628133334444", password="Password222!",
        )
        rep_headers = {"Authorization": f"Bearer {rep_tok}"}
        vol_headers = {"Authorization": f"Bearer {vol_tok}"}

        main.auth_service.auth_service._users_by_id[vol_id]["role"] = "volunteer"  # noqa: SLF001
        main._require_store().upsert_user(main.auth_service.auth_service._users_by_id[vol_id])  # noqa: SLF001
        survey_res = client.put(
            "/api/auth/survey",
            headers=vol_headers,
            json={"profession": "Dokter Ortopedi", "interest_text": "cedera kaki dan pertolongan pertama", "offer_opt_in": True},
        )
        assert survey_res.status_code == 200, survey_res.text

        created = client.post(
            "/api/incidents",
            headers=rep_headers,
            json={
                "title": "Kecelakaan Ringan Kampus",
                "description": "Korban butuh bantuan perban segera.",
                "category": "medical",
                "latitude": -6.364,
                "longitude": 106.828,
                "location_source": "gps",
                "severity": "high",
                "reporter_name": "Rep Stat",
            },
        )
        assert created.status_code == 201, created.text
        ticket_id = created.json()["id"]

        client.get("/api/volunteer/tasks", headers=vol_headers)
        assert client.post(f"/api/incidents/{ticket_id}/accept", headers=vol_headers, json={"note": "Otw"}).status_code == 200
        assert client.post(f"/api/incidents/{ticket_id}/resolve", headers=vol_headers, json={"note": "Selesai"}).status_code == 200

        # Expired (>1 year) report must be excluded from 12-month stats.
        old_dt = (datetime.now(timezone.utc) - timedelta(days=400)).isoformat()
        old_ticket = {
            **main._store[ticket_id],
            "id": "INC-STAT-OLD",
            "reporter_ref": rep_id,
            "accepted_by": vol_id,
            "accepted_volunteer_ids": [vol_id],
            "offers": [],
            "created_at": old_dt,
            "resolved_at": old_dt,
            "stage_timestamps": {"acknowledged": old_dt, "accepted": old_dt, "resolved": old_dt},
            "pipeline_stages": [],
        }
        main._store["INC-STAT-OLD"] = old_ticket
        main._require_store().commit_change("INC-STAT-OLD", old_ticket, audit_entry("INC-STAT-OLD", rep_id, "create"))

        rep_stats = client.get("/api/incidents/stats", headers=rep_headers).json()
        assert rep_stats["user_summary"]["id"] == rep_id
        assert rep_stats["user_summary"]["username"] == "rep_stat"
        assert rep_stats["total_requests"] == 1
        assert rep_stats["resolved_requests"] == 1
        assert rep_stats["total_volunteers"] == 0
        assert rep_stats["overall_completion_pct"] == 100
        assert len(rep_stats["months"]) == 12
        assert rep_stats["months"][-1]["requests"] == 1

        vol_stats = client.get("/api/auth/me/stats", headers=vol_headers).json()
        assert vol_stats["user_summary"]["id"] == vol_id
        assert vol_stats["user_summary"]["role"] == "volunteer"
        assert vol_stats["user_summary"]["profession"] == "Dokter Ortopedi"
        assert vol_stats["user_summary"]["phone"] == "+628133334444"
        assert vol_stats["total_activities"] == 1
        assert vol_stats["total_volunteers"] == 1
        assert vol_stats["resolved_volunteers"] == 1
        assert vol_stats["volunteer_completion_pct"] == 100
        assert vol_stats["months"][-1]["volunteers"] == 1

        # Current-month community trend includes incidents across users this month while excluding prior-month items.
        third_tok, _ = _register_verify(
            client, username="other_stat", email="otherstat@commensys.local", phone="+6281355556666", password="Password333!",
        )
        other_created = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {third_tok}"},
            json={
                "title": "Pohon Tumbang Gang Selatan",
                "description": "Menutup setengah jalan akses warga.",
                "category": "facility",
                "latitude": -6.365,
                "longitude": 106.829,
                "location_source": "gps",
                "severity": "medium",
                "reporter_name": "Other Stat",
            },
        )
        assert other_created.status_code == 201, other_created.text
        prev_month_dt = (datetime.now(timezone.utc) - timedelta(days=45)).isoformat()
        main._store["INC-STAT-PREV-MONTH"] = {
            **main._store[ticket_id],
            "id": "INC-STAT-PREV-MONTH",
            "created_at": prev_month_dt,
            "stage_timestamps": {"acknowledged": prev_month_dt},
            "offers": [],
            "accepted_by": None,
            "accepted_volunteer_ids": [],
        }

        fresh_vol = client.get("/api/auth/me/stats", headers=vol_headers).json()
        assert fresh_vol["current_month_incidents"] == 2
        assert sum(d["count"] for d in fresh_vol["current_month_days"]) == 2
        assert len(fresh_vol["current_month_days"]) >= 28
