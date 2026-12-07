"""Comprehensive tests for recommendation spectrum, WS notification captions, and pipeline re-selection."""

from __future__ import annotations

import asyncio
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.matching import (
    analyze_text_clauses,
    extract_semantic_profile,
    score_ticket_against_profiles,
)
from backend.app.matching.ws_personalizer import build_match_context, personalize_ws_frame_for_subscriber
from backend.app.realtime.broadcaster import strip_internal_ws_scope


def _register_verified(client: TestClient, *, username: str, email: str, phone: str, password: str) -> tuple[str, str]:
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
    return ver.json()["access_token"], ver.json()["user"]["id"]


def test_wide_spectrum_negation_phrases_and_specialty_isolation() -> None:
    # Lookahead negation keeps "kecuali" / "selain" / "melainkan" clauses accurate
    clause = analyze_text_clauses("Bantu medis darurat kecuali kebakaran, melainkan kesehatan")
    assert "bakar" in clause["negated_stems"]
    assert "sehat" in clause["positive_stems"] and "bakar" not in clause["positive_stems"]

    # Compound phrase "luka bakar" disambiguates toward medical trauma rather than fire
    burn_nurse = extract_semantic_profile("Perawat", "Penanganan luka bakar, P3K, dan pendarahan")
    fire_fighter = extract_semantic_profile("Pemadam", "Pemadaman api, asap gedung, dan korsleting panel")
    burn_card = {"title": "Warga mengalami luka bakar di tangan", "description": "Butuh perban dan pertolongan pertama", "category": "other"}
    s_nurse, s_fire = score_ticket_against_profiles(burn_card, [burn_nurse, fire_fighter])
    assert s_nurse["recommended"] is True
    assert s_nurse["score"] > s_fire["score"] + 0.15

    # Subconcept isolation: cardiologist does NOT match orthopedic_limb falsely
    cardio_doc = extract_semantic_profile("Dokter", "Spesialis jantung, nyeri dada, dan sesak napas")
    assert "orthopedic_limb" not in cardio_doc["subconcepts"]
    ortho_doc = extract_semantic_profile("Dokter", "Saya ingin membantu orang ynag punya penyakit kaki")
    foot_card = {"title": "Pasien keseleo pergelangan kaki", "description": "Kaki bengkak tidak bisa berjalan", "category": "medical"}
    s_cardio, s_ortho = score_ticket_against_profiles(foot_card, [cardio_doc, ortho_doc])
    assert s_ortho["score"] > s_cardio["score"]
    assert s_ortho["recommendation_tier"] == "recommended"
    assert "Direkomendasikan untuk Dokter" in s_ortho["notification_caption"]

    # Unrelated fireman on medical foot card is NOT recommended (prevents misleading "Cocok 8%" badges)
    s_unrelated = score_ticket_against_profiles(foot_card, [fire_fighter])[0]
    assert s_unrelated["recommended"] is False
    assert s_unrelated["recommendation_tier"] in {"unrelated", "adjacent"}


def test_ws_personalization_strips_internal_context_and_annotates_subscriber() -> None:
    ortho_prof = extract_semantic_profile("Dokter", "Membantu cedera kaki, keseleo, dan patah tulang")
    fire_prof = extract_semantic_profile("Pemadam", "Kebakaran gedung dan gas bocor")
    ticket = {
        "id": "inc-ws-1",
        "title": "Keseleo engkel di tangga",
        "description": "Korban kesakitan pada kaki dan butuh medis",
        "category": "medical",
        "urgency": "P2",
        "latitude": -6.364,
        "longitude": 106.828,
        "offered_to": "usr_doc",
        "offered_to_list": ["usr_doc"],
        "reporter_ref": "usr_reporter",
    }
    raw_frame = {
        "type": "incident.broadcast",
        "id": "inc-ws-1",
        "title": ticket["title"],
        "latitude": -6.364,
        "longitude": 106.828,
        "_scope": {"center_lat": -6.364, "center_lng": 106.828, "radius_m": 5000.0},
        "_match_context": build_match_context(ticket),
    }
    clean = strip_internal_ws_scope(raw_frame)
    assert "_scope" not in clean and "_match_context" not in clean
    assert "latitude" not in clean and "longitude" not in clean

    doc_frame = personalize_ws_frame_for_subscriber(
        clean, raw_frame, {"id": "usr_doc", "profession": "Dokter", "survey_completed": True, "survey_profile": ortho_prof}
    )
    assert doc_frame["recommended"] is True
    assert "Penugasan Sesuai Minat" in doc_frame["notification_title"]
    assert doc_frame["survey_match"]["score"] >= 0.45

    fire_frame = personalize_ws_frame_for_subscriber(
        clean, raw_frame, {"id": "usr_fire", "profession": "Pemadam", "survey_completed": True, "survey_profile": fire_prof}
    )
    assert fire_frame["recommended"] is False
    assert "survey_match" not in fire_frame

    # Reporter owns the ticket -> NEVER gets self-recommendation / self-assignment notification on WS
    self_frame = personalize_ws_frame_for_subscriber(
        clean, raw_frame, {"id": "usr_reporter", "profession": "Dokter", "survey_completed": True, "survey_profile": ortho_prof}
    )
    assert self_frame["recommended"] is False
    assert "survey_match" not in self_frame
    assert "notification_title" not in self_frame
    assert "notification_caption" not in self_frame


def test_notifications_feed_recommended_endpoints_correction_and_reject_cascade(tmp_path: Path) -> None:
    main.configure_state_store(tmp_path / "spectrum_pipeline.sqlite3")
    with TestClient(main.app) as client:
        doc1_tok, doc1_id = _register_verified(
            client, username="doc_satu", email="doc1@commensys.local", phone="+628111000111", password="DocPassword11!",
        )
        doc2_tok, doc2_id = _register_verified(
            client, username="doc_dua", email="doc2@commensys.local", phone="+628111000222", password="DocPassword22!",
        )
        fire_tok, _ = _register_verified(
            client, username="damkar_satu", email="damkar1@commensys.local", phone="+628111000333", password="FirePassword33!",
        )
        rep_tok, _ = _register_verified(
            client, username="pelapor_spec", email="pelaporspec@commensys.local", phone="+628111000444", password="RepPassword44!",
        )

        # Two medical foot doctors (same expertise) + one firefighter + presence ordering
        assert client.put(
            "/api/auth/survey",
            headers={"Authorization": f"Bearer {doc1_tok}"},
            json={"profession": "Dokter", "interest_text": "Saya ingin membantu orang ynag punya penyakit kaki", "offer_opt_in": True},
        ).status_code == 200
        assert client.put(
            "/api/auth/survey",
            headers={"Authorization": f"Bearer {doc2_tok}"},
            json={"profession": "Dokter", "interest_text": "Penanganan keseleo, patah tulang kaki, dan cedera sendi", "offer_opt_in": True},
        ).status_code == 200
        assert client.put(
            "/api/auth/survey",
            headers={"Authorization": f"Bearer {fire_tok}"},
            json={"profession": "Pemadam", "interest_text": "Kebakaran bangunan dan korsleting listrik kecuali medis", "offer_opt_in": True},
        ).status_code == 200

        # Create ambiguous card first, then test Admin manual correction -> triggers selective auto-offer
        amb_res = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {rep_tok}"},
            json={
                "title": "Butuh pertolongan cedera kaki terkilir",
                "description": "Korban jatuh dan engkel kaki kanan bengkak",
                "category": "other",
                "severity": "high",
                "latitude": -6.364,
                "longitude": 106.828,
                "location_source": "gps",
            },
        )
        assert amb_res.status_code == 201
        tid = amb_res.json()["id"]

        corr = client.post(
            f"/api/incidents/{tid}/correct",
            json={"ai_category": "medical", "urgency": "P2", "reason": "Terkonfirmasi medis ortopedi"},
        )
        assert corr.status_code == 200

        # Detail single card + GET /api/incidents?sort=recommended&recommended_only=true + GET /api/incidents/recommended
        detail_doc = client.get(f"/api/incidents/{tid}", headers={"Authorization": f"Bearer {doc1_tok}"}).json()
        assert detail_doc["recommended"] is True
        assert "Direkomendasikan untuk Dokter" in detail_doc["notification_caption"]

        detail_fire = client.get(f"/api/incidents/{tid}", headers={"Authorization": f"Bearer {fire_tok}"}).json()
        assert detail_fire["recommended"] is False
        assert "survey_match" not in detail_fire

        rec_list = client.get("/api/incidents/recommended", headers={"Authorization": f"Bearer {doc1_tok}"}).json()
        assert any(item["id"] == tid and item["recommended"] is True for item in rec_list)
        assert client.get("/api/incidents/recommended", headers={"Authorization": f"Bearer {fire_tok}"}).json() == []

        # Notification feed shows card caption tailored to Doctor vs filtered out in Firefighter's recommended feed
        notif_doc = client.get("/api/notifications", headers={"Authorization": f"Bearer {doc1_tok}"}).json()
        assert notif_doc["unread_recommended_count"] >= 1
        matched_notif = next(it for it in notif_doc["items"] if it["incident_id"] == tid)
        assert matched_notif["recommended"] is True
        assert matched_notif["delivery_type"] == "survey_offer"
        assert "Direkomendasikan" in matched_notif["notification_caption"]

        notif_fire_rec = client.get("/api/notifications?recommended_only=true", headers={"Authorization": f"Bearer {fire_tok}"}).json()
        assert notif_fire_rec["items"] == []

        # Verify Doc1 rejects -> cascade keeps Doc2 offered safely without exposing to Firefighter
        rej = client.post(f"/api/incidents/{tid}/reject", headers={"Authorization": f"Bearer {doc1_tok}"})
        assert rej.status_code == 200
        doc2_tasks = client.get("/api/volunteer/tasks?recommended_only=true", headers={"Authorization": f"Bearer {doc2_tok}"}).json()
        assert any(t["id"] == tid and t["offer_status"] == "offered" for t in doc2_tasks)
        assert doc1_id != doc2_id

        # Reporter who fills out a matching survey still NEVER sees self-recommendation / self-offer on own report
        assert client.put(
            "/api/auth/survey",
            headers={"Authorization": f"Bearer {rep_tok}"},
            json={"profession": "Dokter", "interest_text": "Penanganan cedera kaki dan engkel", "offer_opt_in": True},
        ).status_code == 200
        self_detail = client.get(f"/api/incidents/{tid}", headers={"Authorization": f"Bearer {rep_tok}"}).json()
        assert self_detail["recommended"] is False
        assert "survey_match" not in self_detail
        assert "notification_caption" not in self_detail
        assert all(i["id"] != tid for i in client.get("/api/incidents/recommended", headers={"Authorization": f"Bearer {rep_tok}"}).json())
        rep_notifs = client.get("/api/notifications", headers={"Authorization": f"Bearer {rep_tok}"}).json()
        assert all(it["incident_id"] != tid for it in rep_notifs["items"])
        assert client.post(f"/api/incidents/{tid}/accept", headers={"Authorization": f"Bearer {rep_tok}"}).status_code in {403, 409}
