"""Tests deterministic backend home_epithet emission across auth and profile endpoints."""

from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.security_guard.avatar_security import HOME_EPITHETS, resolve_home_epithet
from test.Test_Auth_Profile.backend.test_env_seed_email_otp_and_user_db_slice import EXPECTED_PUBLIC_USER_KEYS


def test_resolve_home_epithet_is_deterministic_and_free_of_banned_terms() -> None:
    assert "Sniveling Veteran" in HOME_EPITHETS
    for epithet in HOME_EPITHETS:
        lower = epithet.lower()
        assert "sentinel" not in lower
        assert "112" not in lower
        assert "911" not in lower

    first = resolve_home_epithet({"id": "usr_home_1", "username": "warga_a"})
    second = resolve_home_epithet({"id": "usr_home_1", "username": "warga_a"})
    assert first == second
    assert first in HOME_EPITHETS

    seen = {resolve_home_epithet({"id": f"usr_home_{i}"}) for i in range(40)}
    assert len(seen) >= 4


def test_home_epithet_consistent_across_otp_login_me_and_patch(tmp_path: Path) -> None:
    db_path = tmp_path / "home_epithet.sqlite3"
    main.configure_state_store(db_path)

    with TestClient(main.app) as client:
        reg = client.post(
            "/api/auth/register",
            json={
                "username": "epithet_user",
                "phone": "+6281399887766",
                "email": "epithet@commensys.local",
                "password": "StrongPassword99!",
            },
        )
        assert reg.status_code == 201, reg.text
        ver = client.post(
            "/api/auth/verify-otp",
            json={"identifier": reg.json()["challenge_id"], "otp_code": reg.json()["dev_otp_hint"]},
        )
        assert ver.status_code == 200, ver.text
        ver_body = ver.json()
        assert set(ver_body["user"].keys()) == EXPECTED_PUBLIC_USER_KEYS
        expected = resolve_home_epithet(ver_body["user"])
        assert ver_body["home_epithet"] == expected

        login = client.post("/api/auth/login", json={"username_or_email": "epithet_user", "password": "StrongPassword99!"})
        assert login.status_code == 200, login.text
        login_body = login.json()
        assert set(login_body["user"].keys()) == EXPECTED_PUBLIC_USER_KEYS
        assert login_body["home_epithet"] == expected
        headers = {"Authorization": f"Bearer {login_body['access_token']}"}

        me = client.get("/api/auth/me", headers=headers)
        assert me.status_code == 200, me.text
        assert me.json()["home_epithet"] == expected

        patched = client.patch("/api/auth/me", headers=headers, json={"display_name": "Epithet Updated"})
        assert patched.status_code == 200, patched.text
        assert patched.json()["home_epithet"] == expected
