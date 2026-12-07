"""Tests for GET /api/incidents/{ticket_id}/reporter-profile stats, join date, and block-safe call contact."""

from __future__ import annotations

from backend.app import main
from fastapi.testclient import TestClient

from .conftest import auth_headers, login_as, register_and_verify_user


def test_reporter_profile_endpoint_returns_stats_joined_at_and_respects_block(client: TestClient) -> None:
    rep = register_and_verify_user(
        client, username="rep_prof_1", phone="+628127770011", email="repprof1@commensys.local", password="PassProfile1!",
    )
    vol = register_and_verify_user(
        client, username="vol_prof_2", phone="+628128880022", email="volprof2@commensys.local", password="PassProfile2!",
    )
    rep_h, vol_h = auth_headers(rep["access_token"]), auth_headers(vol["access_token"])

    archived_rep = client.post(
        "/api/incidents",
        headers=rep_h,
        json={"title": "Gorong Mampet", "description": "Air tergenang.", "category": "facility", "latitude": -6.364, "longitude": 106.828, "location_source": "gps", "severity": "low", "reporter_name": "rep_prof_1"},
    )
    assert archived_rep.status_code == 201, archived_rep.text
    arch_id = archived_rep.json()["id"]
    assert client.post(f"/api/incidents/{arch_id}/resolve", headers=rep_h, json={"note": "Selesai"}).status_code == 200

    created_rep = client.post(
        "/api/incidents",
        headers=rep_h,
        json={
            "title": "Lampu Gang Padam", "description": "Butuh bantuan perbaikan kabel.", "category": "facility",
            "latitude": -6.364, "longitude": 106.828, "location_source": "gps", "severity": "medium", "reporter_name": "rep_prof_1",
        },
    )
    assert created_rep.status_code == 201, created_rep.text
    rep_ticket_id = created_rep.json()["id"]

    # Vol posts a ticket and rep (with volunteer role) resolves it so rep earns Volunteering Done = 1
    rep_uid = rep["user"]["id"]
    main.auth_service.auth_service._users_by_id[rep_uid]["role"] = "volunteer"  # noqa: SLF001
    main._require_store().upsert_user(main.auth_service.auth_service._users_by_id[rep_uid])  # noqa: SLF001
    created_vol = client.post(
        "/api/incidents",
        headers=vol_h,
        json={
            "title": "Pohon Miring Dekat Pos", "description": "Ranting menghalangi jalan.", "category": "facility",
            "latitude": -6.365, "longitude": 106.829, "location_source": "gps", "severity": "low", "reporter_name": "vol_prof_2",
        },
    )
    assert created_vol.status_code == 201, created_vol.text
    vol_ticket_id = created_vol.json()["id"]
    assert client.post(f"/api/incidents/{vol_ticket_id}/accept", headers=rep_h, json={"note": "Menuju lokasi"}).status_code == 200
    assert client.post(f"/api/incidents/{vol_ticket_id}/resolve", headers=rep_h, json={"note": "Selesai dibantu"}).status_code == 200

    assert client.get(f"/api/incidents/{rep_ticket_id}/reporter-profile").status_code == 401
    assert client.get("/api/incidents/INC-MISSING/reporter-profile", headers=vol_h).status_code == 404

    prof_res = client.get(f"/api/incidents/{rep_ticket_id}/reporter-profile", headers=vol_h)
    assert prof_res.status_code == 200, prof_res.text
    prof = prof_res.json()
    assert prof["display_name"] == "rep_prof_1"
    assert prof["joined_at"]
    assert prof["reporter_phone"] == "+628127770011"
    assert prof["request_ticket_count"] == 2
    assert prof["volunteering_done_count"] == 1
    assert "email" not in prof

    # List endpoint still masks reporter_phone globally
    listed = next(i for i in client.get("/api/incidents", headers=vol_h).json() if i["id"] == rep_ticket_id)
    assert listed["reporter_phone"] is None

    # Blocking hides reporter_phone on reporter-profile while preserving summary stats
    assert client.post(f"/api/users/{rep['user']['id']}/block", headers=vol_h).status_code == 200
    blocked_prof = client.get(f"/api/incidents/{rep_ticket_id}/reporter-profile", headers=vol_h).json()
    assert blocked_prof["reporter_phone"] is None
    assert blocked_prof["request_ticket_count"] == 2

    # Admin receives email, live online status & deletion eligibility; DELETE purges active & archived events + notifies volunteer
    vol_uid = vol["user"]["id"]
    main.auth_service.auth_service._users_by_id[vol_uid]["role"] = "volunteer"  # noqa: SLF001
    main._require_store().upsert_user(main.auth_service.auth_service._users_by_id[vol_uid])  # noqa: SLF001
    vol_h = auth_headers(
        client.post("/api/auth/login", json={"username_or_email": "vol_prof_2", "password": "PassProfile2!"}).json()["access_token"]
    )
    adm_h = auth_headers(login_as(client, "admin")["access_token"])
    assert client.post("/api/presence/heartbeat", headers=rep_h, json={"client_surface": "flutter_app"}).status_code == 200
    assert client.post(f"/api/incidents/{rep_ticket_id}/accept", headers=vol_h, json={"note": "Meluncur"}).status_code == 200

    adm_prof = client.get(f"/api/incidents/{rep_ticket_id}/reporter-profile", headers=adm_h).json()
    assert adm_prof["email"] == "repprof1@commensys.local"
    assert adm_prof["is_online"] is True
    assert adm_prof["user_exists"] is True
    assert adm_prof["can_delete_user"] is True

    del_res = client.delete(f"/api/users/{rep_uid}?force=true", headers=adm_h)
    assert del_res.status_code == 200, del_res.text
    purged_ids = set(del_res.json().get("purged_incident_ids") or [])
    assert {rep_ticket_id, arch_id}.issubset(purged_ids)
    assert client.get("/api/auth/me", headers=rep_h).status_code == 401
    assert client.get(f"/api/incidents/{rep_ticket_id}", headers=adm_h).status_code == 404
    assert client.get(f"/api/incidents/{arch_id}", headers=adm_h).status_code == 404
    adm_listed_ids = {i["id"] for i in client.get("/api/incidents", headers=adm_h).json()}
    assert rep_ticket_id not in adm_listed_ids and arch_id not in adm_listed_ids

    vol_feed = client.get("/api/notifications", headers=vol_h).json()
    chat_texts = [m.get("text", "") for m in (vol_feed.get("messages") or [])]
    assert any("Lampu Gang Padam" in txt and "dibatalkan" in txt for txt in chat_texts)
