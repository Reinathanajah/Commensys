"""Vertical-slice tests for In-App Survey storage, adaptive NLP matching, and ticket auto-offering."""

from __future__ import annotations

from pathlib import Path
import sqlite3

from fastapi.testclient import TestClient

from backend.app import auth_service, main
from backend.app.matching import (
    extract_semantic_profile,
    rank_candidates_for_ticket,
    score_ticket_against_profiles,
)
from backend.app.persistence.storage import SQLiteStateStore
from test.Test_Auth_Profile.backend.test_env_seed_email_otp_and_user_db_slice import EXPECTED_PUBLIC_USER_KEYS


def test_adaptive_string_matching_handles_typos_stopwords_unseen_terms_and_negations() -> None:
    prof = extract_semantic_profile("Dokter", "Saya ingin membantu orang ynag punya penyakit kaki")
    assert prof["normalized_profession"] == "dokter"
    assert "ynag" not in prof["normalized_interest"]
    assert "orthopedic_limb" in prof["subconcepts"]
    assert prof["domain_scores"]["medical"] >= 0.8

    foot_ticket = {
        "title": "Mahasiswa keseleo pergelangan kaki dan pingsan",
        "description": "Korban sakit di tangga dan butuh pertolongan medis segera",
        "category": "medical",
    }
    fire_ticket = {
        "title": "Kebakaran panel listrik gedung",
        "description": "Asap tebal dari korsleting ruangan atas",
        "category": "fire",
    }
    res_foot, res_fire = (
        score_ticket_against_profiles(foot_ticket, [prof])[0],
        score_ticket_against_profiles(fire_ticket, [prof])[0],
    )
    assert res_foot["score"] >= 0.45 and res_foot["band"] == "strong"
    assert "orthopedic_limb" in res_foot["matched_concepts"]
    assert res_fire["score"] < 0.22 and res_fire["band"] == "low"

    # Unseen niche topic without static ontology entries still matches adaptively
    niche_prof = extract_semantic_profile("Pawang Satwa", "evakuasi biawak dan reptil liar di pemukiman")
    niche_hit = score_ticket_against_profiles(
        {"title": "Ada reptil biawak masuk garasi warga", "description": "Butuh evakuasi aman", "category": "other"},
        [niche_prof],
    )[0]
    niche_miss = score_ticket_against_profiles(fire_ticket, [niche_prof])[0]
    assert niche_hit["score"] >= 0.30
    assert niche_hit["score"] > niche_miss["score"] + 0.15

    # Negated clause penalizes excluded domains
    neg_prof = extract_semantic_profile("Perawat", "Bantu medis darurat, tapi bukan kebakaran atau pengamanan tawuran")
    assert "fire" in neg_prof["excluded_domains"]
    neg_fire = score_ticket_against_profiles(fire_ticket, [neg_prof])[0]
    assert neg_fire["penalty"] >= 0.25 and neg_fire["score"] < 0.22


def _register_verified_user(client: TestClient, *, username: str, email: str, phone: str, password: str) -> tuple[str, str, dict]:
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
    assert set(body["user"].keys()) == EXPECTED_PUBLIC_USER_KEYS
    return body["access_token"], body["user"]["id"], body


def test_in_app_survey_persists_matches_and_auto_offers_incoming_tickets(tmp_path: Path) -> None:
    db_path = tmp_path / "survey_e2e.sqlite3"
    main.configure_state_store(db_path)

    with TestClient(main.app) as client:
        doc_tok, doc_id, ver_body = _register_verified_user(
            client, username="dr_sari", email="drsari@commensys.local", phone="+628111122233", password="DocPassword99!",
        )
        assert ver_body["survey"]["survey_completed"] is False

        rep_tok, _, _ = _register_verified_user(
            client, username="pelapor_baru", email="pelaporbaru@commensys.local", phone="+628144455566", password="RepPassword99!",
        )
        rep2_tok, _, _ = _register_verified_user(
            client, username="pelapor_dua", email="pelapordua@commensys.local", phone="+628155566677", password="Rep2Password99!",
        )
        rep3_tok, _, _ = _register_verified_user(
            client, username="pelapor_tiga", email="pelaportiga@commensys.local", phone="+628166677788", password="Rep3Password99!",
        )
        other_tok, _, _ = _register_verified_user(
            client, username="warga_lain", email="wargalain@commensys.local", phone="+628177788899", password="OtherPassword99!",
        )

        # Reporter creates an existing foot injury ticket BEFORE Doctor finishes survey
        early_t = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {rep_tok}"},
            json={
                "title": "Luka cedera kaki terkilir di lobi",
                "description": "Korban kesakitan pada kaki kanan dan butuh medis",
                "category": "medical",
                "severity": "high",
                "latitude": -6.364,
                "longitude": 106.828,
                "location_source": "gps",
            },
        )
        assert early_t.status_code == 201
        early_id = early_t.json()["id"]

        # Unsurveyed status via GET /api/auth/survey
        doc_hdr = {"Authorization": f"Bearer {doc_tok}"}
        assert client.get("/api/auth/survey", headers=doc_hdr).json()["survey_completed"] is False

        # Doctor completes In-App Survey -> persists & auto-offers matching earlier ticket cleanly
        saved = client.put(
            "/api/auth/survey",
            headers=doc_hdr,
            json={
                "profession": "Dokter",
                "interest_text": "Saya ingin membantu orang ynag punya penyakit kaki",
                "offer_opt_in": True,
            },
        )
        assert saved.status_code == 200, saved.text
        s_body = saved.json()
        assert s_body["survey"]["survey_completed"] is True
        assert s_body["survey"]["profession"] == "Dokter"
        assert early_id in s_body["newly_offered_ticket_ids"]

        # New matching incoming ticket auto-offers to Doctor; unrelated fire ticket does NOT
        new_foot = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {rep2_tok}"},
            json={
                "title": "Pasien patah tulang kaki pingsan",
                "description": "Pergelangan kaki bengkak dan sesak napas",
                "category": "medical",
                "severity": "high",
                "latitude": -6.3645,
                "longitude": 106.8285,
                "location_source": "gps",
            },
        )
        assert new_foot.status_code == 201
        new_foot_id = new_foot.json()["id"]

        unrelated_fire = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {rep3_tok}"},
            json={
                "title": "Kebakaran gardu listrik",
                "description": "Api besar dan asap pekat dekat parkir",
                "category": "fire",
                "severity": "high",
                "latitude": -6.365,
                "longitude": 106.829,
                "location_source": "gps",
            },
        )
        assert unrelated_fire.status_code == 201
        fire_id = unrelated_fire.json()["id"]

        tasks = client.get("/api/volunteer/tasks", headers=doc_hdr).json()
        task_map = {t["id"]: t for t in tasks}
        assert {early_id, new_foot_id} <= set(task_map)
        assert task_map[new_foot_id]["offer_status"] == "offered"
        assert task_map[early_id]["offer_status"] == "offered"
        assert task_map[new_foot_id]["survey_match"]["score"] >= 0.45

        # Unrelated fire ticket is NEVER auto-offered to the foot-specialist doctor
        offered_only = client.get("/api/volunteer/tasks?include_broadcast=false", headers=doc_hdr).json()
        offered_only_ids = {t["id"] for t in offered_only}
        assert {early_id, new_foot_id} <= offered_only_ids
        assert fire_id not in offered_only_ids
        if fire_id in task_map:
            assert task_map[fire_id]["offer_status"] != "offered"

        # Ranked responder recommendations & explicit accept/forbidden boundaries
        recs = client.get(f"/api/incidents/{new_foot_id}/recommended-responders", headers=doc_hdr).json()
        assert recs["candidates"] and recs["candidates"][0]["user_id"] == doc_id
        assert client.post(f"/api/incidents/{new_foot_id}/accept", headers={"Authorization": f"Bearer {other_tok}"}).status_code == 403
        acc = client.post(f"/api/incidents/{new_foot_id}/accept", headers=doc_hdr)
        assert acc.status_code == 200 and acc.json()["status"] == "accepted"
        assert client.post(f"/api/incidents/{fire_id}/accept", headers={"Authorization": f"Bearer {rep3_tok}"}).status_code == 403
        public_take = client.post(f"/api/incidents/{fire_id}/accept", headers={"Authorization": f"Bearer {other_tok}"})
        assert public_take.status_code == 200 and public_take.json()["status"] == "accepted"

    # Restart simulation from SQLite verifies normalized user_surveys durability
    auth_service.auth_service.bind_store(SQLiteStateStore(db_path))
    restored_survey = auth_service.auth_service.get_user_survey(doc_id)
    assert restored_survey["survey_completed"] is True
    assert restored_survey["profession"] == "Dokter"

    with TestClient(main.app) as client:
        assert client.post(
            "/api/auth/login",
            json={"username_or_email": "drsari@commensys.local", "password": "DocPassword99!"},
        ).json()["survey"]["survey_completed"] is True
        # Deleting Doctor account cascades cleanup cleanly from user_surveys too
        auth_hdr = {
            "Authorization": f"Bearer {client.post('/api/auth/login', json={'username_or_email': 'drsari@commensys.local', 'password': 'DocPassword99!'}).json()['access_token']}"
        }
        assert client.request("DELETE", "/api/auth/me", headers=auth_hdr, json={"password": "DocPassword99!"}).status_code == 200

    with sqlite3.connect(db_path) as conn:
        assert conn.execute("SELECT COUNT(*) FROM user_surveys WHERE user_id = ?", (doc_id,)).fetchone()[0] == 0
    assert rank_candidates_for_ticket({"id": "t-x", "title": "Medis kaki", "category": "medical"}, []) == []
