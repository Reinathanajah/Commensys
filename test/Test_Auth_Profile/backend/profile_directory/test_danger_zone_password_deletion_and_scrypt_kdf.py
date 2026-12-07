"""Functional tests for Danger Zone password rotation, account deletion guards, scrypt modes & Postgres schema parity."""

from __future__ import annotations
import os

from pathlib import Path

from fastapi.testclient import TestClient
import pytest

from backend.app import auth_service, main
from .conftest import auth_headers, login_as, register_and_verify_user


def test_change_password_revokes_previous_token_and_enforces_validation(client: TestClient) -> None:
    """POST /api/auth/change-password validates current password & length, revokes old JWT, & accepts new password."""
    user_session = register_and_verify_user(
        client,
        username="pwrotate09",
        phone="+6281770011223",
        email="pwrotate09@commensys.local",
        password="InitialPass9!",
    )
    old_token = user_session["access_token"]
    old_hdrs = auth_headers(old_token)

    # Wrong current password -> 401
    bad_cur = client.post(
        "/api/auth/change-password",
        headers=old_hdrs,
        json={"current_password": "wrong-password", "new_password": "newstrongpass9"},
    )
    assert bad_cur.status_code == 401

    # Too short new password -> 422
    short_pw = client.post(
        "/api/auth/change-password",
        headers=old_hdrs,
        json={"current_password": "InitialPass9!", "new_password": "123"},
    )
    assert short_pw.status_code == 422

    # Valid password change via alias /api/users/me/password
    ok = client.post(
        "/api/users/me/password",
        headers=old_hdrs,
        json={"current_password": "InitialPass9!", "new_password": "rotatedpass09"},
    )
    assert ok.status_code == 200, ok.text
    assert ok.json()["status"] == "password_updated"

    # Old JWT must now be rejected
    assert client.get("/api/auth/me", headers=old_hdrs).status_code == 401

    # Old password fails login, new password succeeds
    assert (
        client.post(
            "/api/auth/login",
            json={"username_or_email": "pwrotate09", "password": "InitialPass9!"},
        ).status_code
        == 401
    )
    relogin = client.post(
        "/api/auth/login",
        json={"username_or_email": "pwrotate09", "password": "rotatedpass09"},
    )
    assert relogin.status_code == 200


def test_delete_account_guards_last_admin_protected_canonical_and_clears_presence_ghost_pin(
    client: TestClient, isolated_09_env: Path
) -> None:
    """DELETE /api/auth/me protects last admin (400) & canonical users (403), validates password (401), & wipes presence."""
    # 1. Last admin protection -> 400
    admin = login_as(client, "admin")
    del_admin = client.request(
        "DELETE",
        "/api/auth/me",
        headers=auth_headers(admin["access_token"]),
        json={"password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")},
    )
    assert del_admin.status_code == 400

    # 2. Protected canonical reporter & volunteer -> 403
    reporter = login_as(client, "reporter")
    assert (
        client.request(
            "DELETE",
            "/api/auth/me",
            headers=auth_headers(reporter["access_token"]),
            json={"password": "joshwahib"},
        ).status_code
        == 403
    )

    # 3. Non-protected user with active online presence pin
    disposable = register_and_verify_user(
        client,
        username="deluser09",
        phone="+6281660011223",
        email="deluser09@commensys.local",
        password="DeletePass09!",
    )
    disp_hdrs = auth_headers(disposable["access_token"])
    assert (
        client.post(
            "/api/presence/location",
            headers=disp_hdrs,
            json={"latitude": -6.364, "longitude": 106.829, "location_source": "gps", "accuracy_m": 6.0},
        ).status_code
        == 200
    )

    # Wrong confirmation password -> 401
    assert (
        client.request(
            "DELETE",
            "/api/auth/me",
            headers=disp_hdrs,
            json={"password": "wrong-confirm-pw"},
        ).status_code
        == 401
    )

    # Valid delete succeeds & cleans both SQLite record and online presence pin
    del_ok = client.request(
        "DELETE",
        "/api/auth/me",
        headers=disp_hdrs,
        json={"password": "DeletePass09!"},
    )
    assert del_ok.status_code == 200, del_ok.text
    assert del_ok.json()["status"] == "account_deleted"

    # Token revoked & login disabled
    assert client.get("/api/auth/me", headers=disp_hdrs).status_code == 401
    assert (
        client.post(
            "/api/auth/login",
            json={"username_or_email": "deluser09", "password": "DeletePass09!"},
        ).status_code
        == 401
    )

    # No ghost presence pin remains
    pins = client.get("/api/presence/users", headers=auth_headers(reporter["access_token"])).json()
    assert not any(p.get("username") == "deluser09" for p in pins)

    # Reload SQLite to verify deletion persisted on disk
    main.configure_state_store(isolated_09_env)
    directory = client.get("/api/users/directory", headers=auth_headers(reporter["access_token"])).json()
    assert not any(entry["username"] == "deluser09" for entry in directory)


def test_scrypt_3part_production_and_4part_fast_kdf_compatibility(monkeypatch: pytest.MonkeyPatch) -> None:
    """verify_password handles both production `scrypt$...` (N=16384) and test `scryptn$1024$...` hashes cleanly."""
    monkeypatch.delenv("COMMENCYS_FAST_TEST_KDF", raising=False)
    prod_hash = auth_service.hash_password("KomunitasSiaga#2026")
    assert prod_hash.startswith("scrypt$")
    assert len(prod_hash.split("$")) == 3

    monkeypatch.setenv("COMMENCYS_FAST_TEST_KDF", "1")
    fast_hash = auth_service.hash_password("KomunitasSiaga#2026")
    assert fast_hash.startswith("scryptn$1024$")
    assert len(fast_hash.split("$")) == 4

    assert auth_service.verify_password("KomunitasSiaga#2026", prod_hash) is True
    assert auth_service.verify_password("KomunitasSiaga#2026", fast_hash) is True
    assert auth_service.verify_password("SalahPassword", prod_hash) is False
    assert auth_service.verify_password("SalahPassword", fast_hash) is False
    assert auth_service.verify_password("x", "malformed$hash") is False
    assert auth_service.verify_password("x", "scryptn$notanint$00$00") is False


def test_postgres_002_migration_declares_bagian_09_user_and_presence_columns() -> None:
    """PostgreSQL migration 002 preserves 1:1 parity with SQLite Bagian 09 user & presence columns."""
    root = Path(__file__).resolve().parents[4]
    sql_text = (root / "backend/migrations/002_integration_extensions.sql").read_text(encoding="utf-8")
    for expected_col in (
        "bio TEXT",
        "instagram TEXT",
        "avatar_data TEXT",
        "verified BOOLEAN",
        "CREATE TABLE IF NOT EXISTS public.user_presence",
    ):
        assert expected_col in sql_text, f"Missing expected Postgres parity definition: {expected_col}"
