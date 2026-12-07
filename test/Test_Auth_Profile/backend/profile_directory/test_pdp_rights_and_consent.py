"""UU PDP rights endpoints, versioned consent ledger, triage appeal, and tombstone persistence tests."""

from __future__ import annotations

import hashlib
from typing import Any

from fastapi.testclient import TestClient

from backend.app import auth_service, config, main, security_guards
from backend.app.auth.email_mailer import clear_email_outbox, get_email_outbox
from backend.app.persistence.storage import SQLiteStateStore


def _register_and_verify(
    client: TestClient,
    *,
    username: str,
    email: str,
    password: str = "StrongP@ss123!",
    extra_fields: dict[str, Any] | None = None,
) -> dict[str, Any]:
    clear_email_outbox()
    payload: dict[str, Any] = {"username": username, "email": email, "password": password}
    if extra_fields:
        payload.update(extra_fields)
    reg = client.post("/api/auth/register", json=payload)
    assert reg.status_code == 201, reg.text
    outbox = get_email_outbox()
    assert outbox, "Expected registration OTP email in outbox"
    otp_code = outbox[-1]["otp_code"]
    ver = client.post("/api/auth/verify-otp", json={"identifier": email, "otp_code": otp_code})
    assert ver.status_code == 200, ver.text
    return ver.json()


def test_legal_current_endpoint_returns_public_pdp_metadata() -> None:
    with TestClient(main.app) as client:
        resp = client.get("/api/legal/current")
        assert resp.status_code == 200
        assert "public" in resp.headers.get("cache-control", "")
        data = resp.json()
        assert data["privacy_policy_version"]
        assert data["terms_version"]
        assert data["deletion_cooldown_days"] == 7
        assert data["admin_delete_permanent_ban"] is True
        assert data["media_retention_hours"] == 168
        assert "object_automated_triage" in data["rights"]


def test_registration_consent_validation_and_persistence(monkeypatch: Any) -> None:
    with TestClient(main.app) as client:
        rejected = client.post(
            "/api/auth/register",
            json={
                "username": "consent_no_user",
                "email": "consent_no@example.com",
                "password": "StrongP@ss123!",
                "accepted_privacy_terms": False,
            },
        )
        assert rejected.status_code == 422

        auth_data = _register_and_verify(
            client,
            username="consent_yes_user",
            email="consent_yes@example.com",
            extra_fields={
                "accepted_privacy_terms": True,
                "privacy_policy_version": "2026-04-v1",
                "terms_version": "2026-04-v1",
            },
        )
        uid = auth_data["user"]["id"]
        consents = auth_service.auth_service.list_user_consents(uid)
        policy_types = {c["policy_type"]: c["policy_version"] for c in consents}
        assert policy_types == {"privacy": "2026-04-v1", "terms": "2026-04-v1"}
        assert all(c["ip_hash"] for c in consents)

        # Verify strict enforcement mode blocks missing consent
        base_cfg = config.get_settings()
        strict_cfg = base_cfg.model_copy(update={"require_registration_consent": True})
        monkeypatch.setattr("backend.app.auth.accounts.registration.get_settings", lambda: strict_cfg)
        blocked = client.post(
            "/api/auth/register",
            json={
                "username": "consent_missing_user",
                "email": "consent_missing@example.com",
                "password": "StrongP@ss123!",
            },
        )
        assert blocked.status_code == 422


def test_personal_data_export_and_rate_limit() -> None:
    with TestClient(main.app) as client:
        unauth = client.get("/api/auth/me/export")
        assert unauth.status_code == 401

        auth_data = _register_and_verify(
            client,
            username="export_owner",
            email="export_owner@example.com",
            extra_fields={"accepted_privacy_terms": True},
        )
        headers = {"Authorization": f"Bearer {auth_data['access_token']}"}
        create_resp = client.post(
            "/api/incidents",
            headers=headers,
            json={
                "title": "Banjir di gang kecil",
                "description": "Air naik setinggi lutut dan membutuhkan evakuasi warga lansia.",
                "category": "facility",
                "severity": "high",
                "latitude": -6.364,
                "longitude": 106.828,
                "location_source": "gps",
            },
        )
        assert create_resp.status_code == 201, create_resp.text
        ticket_id = create_resp.json()["id"]

        security_guards.rate_limiter.reset()
        exp_resp = client.get("/api/auth/me/export", headers=headers)
        assert exp_resp.status_code == 200, exp_resp.text
        assert exp_resp.headers.get("cache-control") == "no-store"
        body = exp_resp.json()
        assert body["schema_version"] == "commensys-pdp-export-v1"
        assert "password_hash" not in body["profile"]
        assert body["profile"]["email"] == "export_owner@example.com"
        assert len(body["consents"]) == 2
        assert any(item["id"] == ticket_id for item in body["incidents_reported"])
        assert isinstance(body["audit_activity_summary"], list)

        # Exhaust 5 req / 24h limit
        for _ in range(4):
            assert client.get("/api/auth/me/export", headers=headers).status_code == 200
        limited = client.get("/api/auth/me/export", headers=headers)
        assert limited.status_code == 429


def test_triage_appeal_authorization_validation_and_persistence() -> None:
    with TestClient(main.app) as client:
        owner = _register_and_verify(client, username="appeal_owner", email="appeal_owner@example.com")
        other = _register_and_verify(client, username="appeal_other", email="appeal_other@example.com")
        owner_headers = {"Authorization": f"Bearer {owner['access_token']}"}
        other_headers = {"Authorization": f"Bearer {other['access_token']}"}

        created = client.post(
            "/api/incidents",
            headers=owner_headers,
            json={
                "title": "Kebakaran dapur rumah warga",
                "description": "Asap tebal dari kompor gas, butuh bantuan pemadam warga segera.",
                "category": "fire",
                "severity": "high",
                "latitude": -6.365,
                "longitude": 106.829,
                "location_source": "gps",
            },
        )
        assert created.status_code == 201, created.text
        ticket_id = created.json()["id"]

        # Non-owner forbidden
        forbid = client.post(
            f"/api/incidents/{ticket_id}/triage-appeal",
            headers=other_headers,
            json={"reason": "Saya bukan pemilik tapi ingin banding."},
        )
        assert forbid.status_code == 403

        # Reason too short -> 422
        short = client.post(
            f"/api/incidents/{ticket_id}/triage-appeal",
            headers=owner_headers,
            json={"reason": "no"},
        )
        assert short.status_code == 422

        # Owner appeal succeeds
        ok = client.post(
            f"/api/incidents/{ticket_id}/triage-appeal",
            headers=owner_headers,
            json={"reason": "Urgensi seharusnya P1 karena api mulai merambat ke atap."},
        )
        assert ok.status_code == 200, ok.text
        res = ok.json()
        assert res["status"] == "appeal_requested"
        assert res["triage_appeal_status"] == "requested"
        assert res["needs_review"] is True
        assert res["triage_appeal_requested_at"]

        # Duplicate appeal -> 409
        dup = client.post(
            f"/api/incidents/{ticket_id}/triage-appeal",
            headers=owner_headers,
            json={"reason": "Mengajukan ulang banding yang sama."},
        )
        assert dup.status_code == 409

        # Unknown ticket -> 404
        missing = client.post(
            "/api/incidents/inc-does-not-exist/triage-appeal",
            headers=owner_headers,
            json={"reason": "Tiket tidak ada di sistem."},
        )
        assert missing.status_code == 404


def test_self_delete_writes_pii_free_account_tombstone() -> None:
    with TestClient(main.app) as client:
        email = "tombstone_user@example.com"
        auth_data = _register_and_verify(client, username="tombstone_user", email=email)
        uid = auth_data["user"]["id"]
        headers = {"Authorization": f"Bearer {auth_data['access_token']}"}

        del_resp = client.request(
            "DELETE",
            "/api/auth/me",
            headers=headers,
            json={"password": "StrongP@ss123!"},
        )
        assert del_resp.status_code == 200, del_resp.text

        store = main._state_store
        assert isinstance(store, SQLiteStateStore)
        tombstones = store.load_account_tombstones()
        hit = next((t for t in tombstones if t["user_id"] == uid), None)
        assert hit is not None
        expected_sha = hashlib.sha256(email.encode("utf-8")).hexdigest()
        assert hit["email_sha256"] == expected_sha
        assert hit["reason"] == "self_delete"
        assert email not in str(hit)
