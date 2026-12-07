import os
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import config, main


def _configure_temp_env(tmp_path: Path, monkeypatch) -> None:
    db_path = tmp_path / "state_09.sqlite3"
    media_dir = tmp_path / "media_09"
    monkeypatch.setenv("MEDIA_DIR", str(media_dir))
    config.get_settings.cache_clear()
    main.configure_state_store(db_path)


def test_edit_profile_persists_updates_and_syncs_presence_pin(
    tmp_path: Path, monkeypatch
) -> None:
    _configure_temp_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        login = client.post(
            "/api/auth/login",
            json={"username_or_email": "wahibjosh", "password": "joshwahib"},
        )
        assert login.status_code == 200
        token = login.json()["access_token"]
        headers = {"Authorization": f"Bearer {token}"}

        # First publish a live pin so presence exists
        loc_resp = client.post(
            "/api/presence/location",
            headers=headers,
            json={"latitude": -6.3654, "longitude": 106.8315, "location_source": "gps", "accuracy_m": 9.0},
        )
        assert loc_resp.status_code == 200

        # Invalid WhatsApp / Instagram should fail cleanly with 422
        bad_wa = client.patch(
            "/api/auth/me",
            headers=headers,
            json={"phone": "abc-invalid"},
        )
        assert bad_wa.status_code == 422

        bad_ig = client.patch(
            "/api/auth/me",
            headers=headers,
            json={"instagram": "https://instagram.com/reel/not-a-profile"},
        )
        assert bad_ig.status_code == 422

        # Valid profile update (Instagram URL extracted cleanly to handle)
        patch_resp = client.patch(
            "/api/auth/me",
            headers=headers,
            json={
                "display_name": "Wahib Siaga FT UI",
                "bio": "Relawan tanggap cepat Depok.",
                "phone": "+628117998790",
                "instagram": "https://www.instagram.com/wahib.commensys/",
            },
        )
        assert patch_resp.status_code == 200
        updated_user = patch_resp.json()["user"]
        assert updated_user["display_name"] == "Wahib Siaga FT UI"
        assert updated_user["bio"] == "Relawan tanggap cepat Depok."
        assert updated_user["instagram"] == "wahib.commensys"

        # Active presence pin reflects new display_name
        pins = client.get("/api/presence/users", headers=headers).json()
        self_pin = next(p for p in pins if p["is_self"])
        assert self_pin["display_name"] == "Wahib Siaga FT UI"

        # Directory returns real registered members + online coordinates
        directory = client.get("/api/users/directory", headers=headers).json()
        assert len(directory) >= 3
        me_entry = next(item for item in directory if item["username"] == "wahibjosh")
        assert me_entry["is_online"] is True
        assert me_entry["latitude"] == -6.3654
        assert me_entry["instagram"] == "wahib.commensys"

        # Reload store to verify SQLite persistence
        main.configure_state_store(tmp_path / "state_09.sqlite3")
        me_after_reload = client.get("/api/auth/me", headers=headers)
        assert me_after_reload.status_code == 200
        assert me_after_reload.json()["display_name"] == "Wahib Siaga FT UI"
        assert me_after_reload.json()["instagram"] == "wahib.commensys"


def test_change_password_and_delete_account_danger_zone(
    tmp_path: Path, monkeypatch
) -> None:
    _configure_temp_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        # 1. Admin guard: last admin cannot delete account (400)
        admin_tok = client.post(
            "/api/auth/login",
            json={"username_or_email": "The-Chosen-One", "password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")},
        ).json()["access_token"]
        last_admin_del = client.request(
            "DELETE",
            "/api/auth/me",
            headers={"Authorization": f"Bearer {admin_tok}"},
            json={"password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")},
        )
        assert last_admin_del.status_code == 400

        # 2. Register a reporter, change password, then delete account
        reg9 = client.post(
            "/api/auth/register",
            json={
                "username": "wargauji9",
                "phone": "+6281888777666",
                "email": "wargauji9@commensys.local",
                "password": "PasswordLama9!",
            },
        )
        tok = client.post(
            "/api/auth/verify-otp",
            json={"identifier": "+6281888777666", "otp_code": reg9.json()["dev_otp_hint"]},
        ).json()["access_token"]
        headers = {"Authorization": f"Bearer {tok}"}

        wrong_cp = client.post(
            "/api/auth/change-password",
            headers=headers,
            json={"current_password": "salah", "new_password": "passwordbaru9"},
        )
        assert wrong_cp.status_code == 401

        ok_cp = client.post(
            "/api/auth/change-password",
            headers=headers,
            json={"current_password": "PasswordLama9!", "new_password": "passwordbaru9"},
        )
        assert ok_cp.status_code == 200

        # New password works on login
        relogin = client.post(
            "/api/auth/login",
            json={"username_or_email": "wargauji9", "password": "passwordbaru9"},
        )
        assert relogin.status_code == 200
        fresh_tok = relogin.json()["access_token"]

        # Delete account with valid password revokes token & removes user
        del_resp = client.request(
            "DELETE",
            "/api/auth/me",
            headers={"Authorization": f"Bearer {fresh_tok}"},
            json={"password": "passwordbaru9"},
        )
        assert del_resp.status_code == 200
        assert del_resp.json()["status"] == "account_deleted"
        assert (
            client.get("/api/auth/me", headers={"Authorization": f"Bearer {fresh_tok}"}).status_code
            == 401
        )


def test_profile_and_directory_alias_routes_and_canonical_protection(
    tmp_path: Path, monkeypatch
) -> None:
    _configure_temp_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        # 1. Canonical reporter & volunteer are protected from self-deletion (403)
        canon = client.post(
            "/api/auth/login",
            json={"username_or_email": "wahibjosh", "password": "joshwahib"},
        )
        assert canon.status_code == 200
        canon_hdr = {"Authorization": f"Bearer {canon.json()['access_token']}"}
        assert client.get("/api/users/me", headers=canon_hdr).status_code == 200

        put_me = client.put(
            "/api/users/me",
            headers=canon_hdr,
            json={"display_name": "Josh Updated", "bio": "Siaga Surabaya"},
        )
        assert put_me.status_code == 200
        assert put_me.json()["user"]["display_name"] == "Josh Updated"

        # Publish self & volunteer locations, verify /api/directory/community distance_m
        loc_canon = client.post(
            "/api/presence/location",
            headers=canon_hdr,
            json={
                "latitude": -7.2575,
                "longitude": 112.7521,
                "location_source": "gps",
                "accuracy_m": 10.0,
            },
        )
        assert loc_canon.status_code == 200
        vol = client.post(
            "/api/auth/login",
            json={"username_or_email": "vol-ahmad", "password": "ahmadrelawan2026"},
        )
        assert vol.status_code == 200
        vol_hdr = {"Authorization": f"Bearer {vol.json()['access_token']}"}
        loc_vol = client.post(
            "/api/presence/location",
            headers=vol_hdr,
            json={
                "latitude": -7.2585,
                "longitude": 112.7521,
                "location_source": "gps",
                "accuracy_m": 10.0,
            },
        )
        assert loc_vol.status_code == 200
        dir_alias = client.get("/api/directory/community", headers=canon_hdr)
        assert dir_alias.status_code == 200
        rows = dir_alias.json()
        assert any(m["is_self"] and m["distance_m"] is None for m in rows)
        assert any(m["username"] == "vol-ahmad" and (m["distance_m"] or 0) > 50 for m in rows)

        del_canon = client.request(
            "DELETE", "/api/users/me", headers=canon_hdr, json={"password": "joshwahib"}
        )
        assert del_canon.status_code == 403

        assert (
            client.request(
                "DELETE",
                "/api/users/me",
                headers=vol_hdr,
                json={"password": "ahmadrelawan2026"},
            ).status_code
            == 403
        )

        # 2. Password rotation via /api/users/me/password revokes caller's old token
        reg = client.post(
            "/api/auth/register",
            json={
                "username": "wargaalias9",
                "phone": "+628125550011",
                "email": "wargaalias9@test.local",
                "password": "PasswordLama9!",
            },
        )
        assert reg.status_code in (200, 201)
        ver = client.post(
            "/api/auth/verify-otp",
            json={"identifier": "+628125550011", "otp_code": reg.json()["dev_otp_hint"]},
        )
        assert ver.status_code == 200
        old_tok = ver.json()["access_token"]
        old_hdr = {"Authorization": f"Bearer {old_tok}"}
        pwd_rot = client.post(
            "/api/users/me/password",
            headers=old_hdr,
            json={"current_password": "PasswordLama9!", "new_password": "passwordbaru9"},
        )
        assert pwd_rot.status_code == 200
        assert client.get("/api/users/me", headers=old_hdr).status_code == 401


def test_bagian_09_backend_modules_under_cohesion_ceiling() -> None:
    root = Path(__file__).resolve().parents[3]
    targets = [
        root / "backend/app/auth/profile_ops.py",
        root / "backend/app/auth/service.py",
        root / "backend/app/auth/service_admin_mixin.py",
        root / "backend/app/routers/auth_profile_router.py",
        root / "backend/app/routers/directory_router.py",
    ]
    for path in targets:
        loc = len(path.read_text(encoding="utf-8").splitlines())
        assert loc <= 350, f"{path} exceeded 350 LOC ({loc})"
