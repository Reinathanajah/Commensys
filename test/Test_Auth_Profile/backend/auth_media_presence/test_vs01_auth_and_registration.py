from __future__ import annotations
import os

from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import auth_service, main


def test_canonical_accounts_login_me_and_logout_lifecycle(isolated_env: Path) -> None:
    from backend.app.auth.seed_users import _bootstrap_admin_id

    admin_name = os.environ.get("SEED_ADMIN_DISPLAY_NAME", "The-Chosen-One")
    admin_pw = os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")
    expected_admin_id = _bootstrap_admin_id(admin_name)
    accounts = [
        ("wahibjosh", "joshwahib", "+628117998790", "reporter", "usr_wahibjosh"),
        ("wahibjosh@gmail.com", "joshwahib", None, "reporter", "usr_wahibjosh"),
        ("josh_reporter", "joshwahib", None, "reporter", "usr_wahibjosh"),
        ("vol-ahmad", "ahmadrelawan2026", "+6281298443211", "volunteer", "usr_vol_ahmad"),
        ("ahmad@commensys.local", "ahmadrelawan2026", None, "volunteer", "usr_vol_ahmad"),
        ("ahmad_volunteer", "ahmadrelawan2026", None, "volunteer", "usr_vol_ahmad"),
        (admin_name, admin_pw, None, "admin", expected_admin_id),
        (expected_admin_id, admin_pw, None, "admin", expected_admin_id),
    ]
    with TestClient(main.app) as client:
        for identifier, password, phone, expected_role, expected_id in accounts:
            payload = {"username_or_email": identifier, "password": password}
            if phone:
                payload["phone"] = phone
            resp = client.post("/api/auth/login", json=payload)
            assert resp.status_code == 200, resp.text
            data = resp.json()
            assert data["token_type"] == "bearer"
            assert data["user"]["id"] == expected_id
            assert data["user"]["role"] == expected_role

            me = client.get("/api/auth/me", headers={"Authorization": f"Bearer {data['access_token']}"})
            assert me.status_code == 200
            assert me.json()["id"] == expected_id


def test_invalid_credentials_phone_mismatch_and_revoked_or_fake_jwt(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        assert client.post("/api/auth/login", json={"username_or_email": "wahibjosh", "password": "wrong"}).status_code == 401
        assert client.post("/api/auth/login", json={"username_or_email": "wahibjosh", "password": "joshwahib", "phone": "+628000000000"}).status_code == 401
        assert client.get("/api/auth/me", headers={"Authorization": "Bearer some.jwt.token"}).status_code == 401
        assert client.get("/api/auth/me", headers={"Authorization": "Dev reporter:rep-legacy"}).status_code == 200

        token = client.post("/api/auth/login", json={"username_or_email": "wahibjosh", "password": "joshwahib"}).json()["access_token"]
        assert client.post("/api/auth/logout", headers={"Authorization": f"Bearer {token}"}).status_code == 200
        assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"}).status_code == 401


def test_anti_torn_registration_commits_only_after_otp_and_persists_reload(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        reg = client.post(
            "/api/auth/register",
            json={
                "username": "citizensafe",
                "phone": "+6281777666555",
                "email": "citizen@commensys.local",
                "password": "SafePassword2026!",
            },
        )
        assert reg.status_code == 201
        # Anti-torn invariant: user must NOT exist in committed auth store before OTP verification
        assert auth_service.auth_service.find_user("citizensafe") is None
        assert client.post("/api/auth/login", json={"username_or_email": "citizensafe", "password": "SafePassword2026!"}).status_code == 401

        # Wrong OTP rejected without committing
        bad_otp = client.post("/api/auth/verify-otp", json={"identifier": "+6281777666555", "otp_code": "000000"})
        assert bad_otp.status_code == 400
        assert auth_service.auth_service.find_user("citizensafe") is None

        # Valid OTP commits user cleanly
        ok_otp = client.post("/api/auth/verify-otp", json={"identifier": "+6281777666555", "otp_code": reg.json()["dev_otp_hint"]})
        assert ok_otp.status_code == 200
        assert ok_otp.json()["user"]["username"] == "citizensafe"
        assert ok_otp.json()["user"]["verified"] is True

        # Duplicate registration rejected with 409
        dup = client.post(
            "/api/auth/register",
            json={"username": "citizensafe", "phone": "+6281999111222", "email": "other@commensys.local", "password": "SafePassword2026!"},
        )
        assert dup.status_code == 409

    # Reload SQLite state store and confirm persisted registered user can sign in
    main.configure_state_store(isolated_env)
    with TestClient(main.app) as reloaded_client:
        login = reloaded_client.post("/api/auth/login", json={"username_or_email": "citizensafe", "password": "SafePassword2026!"})
        assert login.status_code == 200
        assert login.json()["user"]["email"] == "citizen@commensys.local"
