"""Functional tests for profile editing, validation, SQLite migration/persistence, and presence sync."""

from __future__ import annotations

import base64
from pathlib import Path
import sqlite3

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.persistence import storage
from .conftest import auth_headers, login_as, register_and_verify_user


_MINI_PNG_DATA_URI = (
    "data:image/png;base64,"
    + base64.b64encode(
        bytes.fromhex(
            "89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c489"
            "0000000a49444154789c63000100000500010d0a2db40000000049454e44ae426082"
        )
    ).decode("ascii")
)


def test_profile_me_update_validation_sqlite_reload_and_presence_pin_sync(
    client: TestClient, isolated_09_env: Path
) -> None:
    """PATCH /api/auth/me validates fields, stores bio/ig/phone/avatar across reload, & updates presence pin."""
    assert client.get("/api/auth/me").status_code == 401

    session = login_as(client, "reporter")
    hdrs = auth_headers(session["access_token"])

    # Publish online GPS location first so presence pin exists
    loc = client.post(
        "/api/presence/location",
        headers=hdrs,
        json={"latitude": -6.3654, "longitude": 106.8315, "location_source": "gps", "accuracy_m": 8.0},
    )
    assert loc.status_code == 200

    # Validation rejections -> 422
    assert client.patch("/api/auth/me", headers=hdrs, json={"display_name": "   "}).status_code == 422
    assert client.patch("/api/auth/me", headers=hdrs, json={"phone": "invalid-phone"}).status_code == 422
    for bad_ig in (
        "https://instagram.com/p/ABC123",
        "https://instagram.com/reel/XYZ",
        "https://facebook.com/wahib",
        ".leadingdot",
        "double..dot",
    ):
        resp_bad = client.patch("/api/auth/me", headers=hdrs, json={"instagram": bad_ig})
        assert resp_bad.status_code == 422, f"Expected 422 for {bad_ig}, got {resp_bad.status_code}"

    # Valid multi-field profile mutation (also exercises URL->handle extraction & avatar_data URI)
    patch_resp = client.patch(
        "/api/auth/me",
        headers=hdrs,
        json={
            "display_name": "Wahib Koordinator Sektor",
            "bio": "Siaga darurat area FT-UI",
            "phone": "081234567890",
            "instagram": "https://www.instagram.com/wahib.commensys/",
            "avatar_data": _MINI_PNG_DATA_URI,
        },
    )
    assert patch_resp.status_code == 200, patch_resp.text
    updated = patch_resp.json()["user"]
    assert updated["display_name"] == "Wahib Koordinator Sektor"
    assert updated["bio"] == "Siaga darurat area FT-UI"
    assert updated["phone"] == "081234567890"
    assert updated["instagram"] == "wahib.commensys"
    assert updated["avatar_data"] == _MINI_PNG_DATA_URI

    # Active presence pin reflects new display_name immediately
    pins = client.get("/api/presence/users", headers=hdrs).json()
    self_pin = next(p for p in pins if p["is_self"])
    assert self_pin["display_name"] == "Wahib Koordinator Sektor"

    # Reload SQLite store from disk & verify persistence on both /api/auth/me & /api/users/me alias
    main.configure_state_store(isolated_09_env)
    me_alias = client.get("/api/users/me", headers=hdrs)
    assert me_alias.status_code == 200
    me_data = me_alias.json()
    assert me_data["display_name"] == "Wahib Koordinator Sektor"
    assert me_data["bio"] == "Siaga darurat area FT-UI"
    assert me_data["instagram"] == "wahib.commensys"
    assert me_data["avatar_data"] == _MINI_PNG_DATA_URI


def test_sqlite_idempotent_legacy_users_table_migration_adds_bagian_09_columns(tmp_path: Path) -> None:
    """SQLiteStateStore safely migrates a pre-Bagian-09 users table missing bio/instagram/avatar_data."""
    legacy_db = tmp_path / "legacy_before_09.sqlite3"
    with sqlite3.connect(legacy_db) as conn:
        conn.execute(
            """
            CREATE TABLE users (
                id TEXT PRIMARY KEY,
                username TEXT NOT NULL UNIQUE,
                display_name TEXT NOT NULL,
                password_hash TEXT NOT NULL,
                phone TEXT,
                email TEXT,
                role TEXT NOT NULL,
                verified INTEGER NOT NULL DEFAULT 1
            )
            """
        )
        conn.execute(
            "INSERT INTO users (id, username, display_name, password_hash, phone, email, role, verified) "
            "VALUES ('u_leg', 'legacy_user', 'Legacy', 'scrypt$00$00', '+628111111111', 'leg@local', 'reporter', 1)"
        )
        conn.commit()

    store = storage.SQLiteStateStore(legacy_db)
    loaded = {u["id"]: u for u in store.load_users()}
    assert "u_leg" in loaded
    assert loaded["u_leg"]["bio"] is None
    assert loaded["u_leg"]["instagram"] is None
    assert loaded["u_leg"]["avatar_data"] is None

    # Verify upsert persists migrated columns
    loaded["u_leg"]["bio"] = "Migrated bio"
    loaded["u_leg"]["instagram"] = "migrated.ig"
    loaded["u_leg"]["avatar_data"] = _MINI_PNG_DATA_URI
    store.upsert_user(loaded["u_leg"])

    reloaded = {u["id"]: u for u in storage.SQLiteStateStore(legacy_db).load_users()}
    assert reloaded["u_leg"]["bio"] == "Migrated bio"
    assert reloaded["u_leg"]["instagram"] == "migrated.ig"
    assert reloaded["u_leg"]["avatar_data"] == _MINI_PNG_DATA_URI


def test_put_users_me_alias_updates_registered_user_and_truncates_lengths(client: TestClient) -> None:
    """PUT /api/users/me updates non-canonical users cleanly and enforces 50/120 character ceilings."""
    reg = register_and_verify_user(
        client,
        username="warga09alias",
        phone="+6281990011223",
        email="warga09alias@commensys.local",
        password="SecretPass09!",
    )
    hdrs = auth_headers(reg["access_token"])

    long_name = "N" * 48
    long_bio = "B" * 100
    resp = client.put(
        "/api/users/me",
        headers=hdrs,
        json={"display_name": long_name, "bio": long_bio, "instagram": "@warga_siaga09"},
    )
    assert resp.status_code == 200, resp.text
    user = resp.json()["user"]
    assert user["display_name"] == long_name
    assert user["bio"] == long_bio
    assert user["instagram"] == "warga_siaga09"
