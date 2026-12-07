import os
import base64
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import config, main


def _configure_temp_env(tmp_path: Path, monkeypatch) -> None:
    db_path = tmp_path / "state.sqlite3"
    media_dir = tmp_path / "media"
    monkeypatch.setenv("MEDIA_DIR", str(media_dir))
    config.get_settings.cache_clear()
    main.configure_state_store(db_path)


def _sample_png_b64() -> str:
    raw = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x90wS\xde"
    return base64.b64encode(raw).decode("ascii")


def _sample_wav_b64() -> str:
    raw = b"RIFF\x24\x00\x00\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00\x40\x1f\x00\x00\x80\x3e\x00\x00\x02\x00\x10\x00data\x00\x00\x00\x00"
    return base64.b64encode(raw).decode("ascii")


def test_login_with_hardcoded_reporter_credential_returns_bearer_jwt(tmp_path: Path, monkeypatch) -> None:
    _configure_temp_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        resp = client.post(
            "/api/auth/login",
            json={
                "username_or_email": "wahibjosh",
                "password": "joshwahib",
                "phone": "+628117998790",
            },
        )
        assert resp.status_code == 200
        body = resp.json()
        assert body["token_type"] == "bearer"
        assert body["user"]["username"] == "wahibjosh"
        assert body["user"]["role"] == "reporter"
        token = body["access_token"]

        me_resp = client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"})
        assert me_resp.status_code == 200
        assert me_resp.json()["id"] == body["user"]["id"]

        logout_resp = client.post("/api/auth/logout", headers={"Authorization": f"Bearer {token}"})
        assert logout_resp.status_code == 200
        revoked_resp = client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"})
        assert revoked_resp.status_code == 401


def test_login_with_wrong_password_returns_401(tmp_path: Path, monkeypatch) -> None:
    _configure_temp_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        resp = client.post(
            "/api/auth/login",
            json={"username_or_email": "wahibjosh", "password": "wrong-password"},
        )
        assert resp.status_code == 401


def test_register_and_verify_otp_persists_new_user(tmp_path: Path, monkeypatch) -> None:
    _configure_temp_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        reg = client.post(
            "/api/auth/register",
            json={
                "username": "pelaporbaru",
                "phone": "+6281999888777",
                "email": "baru@commensys.local",
                "password": "PasswordKuat2026!",
            },
        )
        assert reg.status_code == 201
        otp_code = reg.json()["dev_otp_hint"]

        verify = client.post(
            "/api/auth/verify-otp",
            json={"identifier": "+6281999888777", "otp_code": otp_code},
        )
        assert verify.status_code == 200
        assert verify.json()["user"]["username"] == "pelaporbaru"
        assert verify.json()["user"]["verified"] is True


def test_sos_with_bearer_token_and_voice_note_succeeds_and_exposes_playable_audio(
    tmp_path: Path, monkeypatch
) -> None:
    _configure_temp_env(tmp_path, monkeypatch)
    wav_b64 = _sample_wav_b64()
    with TestClient(main.app) as client:
        token = client.post(
            "/api/auth/login",
            json={"username_or_email": "wahibjosh", "password": "joshwahib"},
        ).json()["access_token"]

        sos_resp = client.post(
            "/api/sos",
            headers={
                "Authorization": f"Bearer {token}",
                "Idempotency-Key": "sos-voice-001",
            },
            json={
                "latitude": -6.364912,
                "longitude": 106.831234,
                "location_source": "gps",
                "accuracy_m": 6.5,
                "description": "Butuh bantuan segera via VN",
                "location_name": "Gedung Dekanat FT UI",
                "category": "Medis",
                "voice_data": wav_b64,
                "voice_mime_type": "audio/wav",
                "voice_duration": "00:04",
            },
        )
        assert sos_resp.status_code == 201
        sos_body = sos_resp.json()
        assert sos_body["reporter_ref"] == "usr_wahibjosh"
        assert sos_body["is_voice_note"] is True
        assert sos_body["voice_duration"] == "00:04"
        assert sos_body["location_precision"] == "exact"
        assert sos_body["latitude"] == -6.364912
        assert sos_body["voice_url"].startswith("/api/media/")

        assert client.get(sos_body["voice_url"]).status_code == 401
        media_resp = client.get(
            sos_body["voice_url"],
            headers={"Authorization": f"Bearer {token}"},
        )
        assert media_resp.status_code == 200
        assert media_resp.headers["content-type"].startswith("audio/wav")
        assert media_resp.headers["x-content-type-options"] == "nosniff"
        assert base64.b64encode(media_resp.content).decode("ascii") == wav_b64


def test_create_incident_with_photo_and_indonesian_aliases_succeeds(
    tmp_path: Path, monkeypatch
) -> None:
    _configure_temp_env(tmp_path, monkeypatch)
    png_b64 = _sample_png_b64()
    with TestClient(main.app) as client:
        token = client.post(
            "/api/auth/login",
            json={"username_or_email": "wahibjosh", "password": "joshwahib"},
        ).json()["access_token"]

        inc_resp = client.post(
            "/api/incidents",
            headers={"Authorization": f"Bearer {token}"},
            json={
                "title": "Kebakaran gardu listrik",
                "description": "Asap tebal di ruang panel",
                "category": "Kebakaran",
                "severity": "P2",
                "latitude": -6.362111,
                "longitude": 106.827777,
                "location_source": "manual",
                "location_name": "Lapangan Teknik UI",
                "photo_data": f"data:image/png;base64,{png_b64}",
                "photo_mime_type": "image/png",
            },
        )
        assert inc_resp.status_code == 201
        inc = inc_resp.json()
        assert inc["category"] == "fire"
        assert inc["severity"] == "high"
        assert inc["location_precision"] == "exact"
        assert inc["photo_url"].startswith("/api/media/")

        assert client.get(inc["photo_url"]).status_code == 401
        photo_resp = client.get(
            inc["photo_url"],
            headers={"Authorization": f"Bearer {token}"},
        )
        assert photo_resp.status_code == 200
        assert photo_resp.headers["content-type"].startswith("image/png")
        assert base64.b64encode(photo_resp.content).decode("ascii") == png_b64


def test_media_upload_rejects_invalid_mime_or_oversized_payload(
    tmp_path: Path, monkeypatch
) -> None:
    _configure_temp_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        token = client.post(
            "/api/auth/login",
            json={"username_or_email": "wahibjosh", "password": "joshwahib"},
        ).json()["access_token"]

        bad_mime = client.post(
            "/api/media/upload",
            headers={"Authorization": f"Bearer {token}"},
            json={
                "kind": "photo",
                "mime_type": "text/html",
                "data_base64": base64.b64encode(b"<script>alert(1)</script>").decode("ascii"),
            },
        )
        assert bad_mime.status_code == 422

        polyglot = client.post(
            "/api/media/upload",
            headers={"Authorization": f"Bearer {token}"},
            json={
                "kind": "photo",
                "mime_type": "image/png",
                "data_base64": base64.b64encode(b"<script>alert(1)</script>").decode("ascii"),
            },
        )
        assert polyglot.status_code == 422

        oversized = client.post(
            "/api/media/upload",
            headers={"Authorization": f"Bearer {token}"},
            json={
                "kind": "photo",
                "mime_type": "image/png",
                "data_base64": base64.b64encode(
                    b"\x89PNG\r\n\x1a\n" + (b"0" * (5 * 1024 * 1024 + 16))
                ).decode("ascii"),
            },
        )
        assert oversized.status_code == 413


def test_presence_location_pin_appears_when_logged_in_and_disappears_on_offline(
    tmp_path: Path, monkeypatch
) -> None:
    _configure_temp_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        rep_token = client.post(
            "/api/auth/login",
            json={"username_or_email": "wahibjosh", "password": "joshwahib"},
        ).json()["access_token"]
        vol_token = client.post(
            "/api/auth/login",
            json={"username_or_email": "vol-ahmad", "password": "ahmadrelawan2026"},
        ).json()["access_token"]

        upd = client.post(
            "/api/presence/location",
            headers={"Authorization": f"Bearer {rep_token}"},
            json={
                "latitude": -6.365111,
                "longitude": 106.831555,
                "location_source": "gps",
                "accuracy_m": 4.2,
            },
        )
        assert upd.status_code == 200
        assert upd.json()["is_self"] is True
        assert upd.json()["location_precision"] == "exact"

        pins_for_vol = client.get(
            "/api/presence/users",
            headers={"Authorization": f"Bearer {vol_token}"},
        ).json()
        assert len(pins_for_vol) == 1
        assert pins_for_vol[0]["username"] == "wahibjosh"
        assert pins_for_vol[0]["is_online"] is True

        off = client.post(
            "/api/presence/offline",
            headers={"Authorization": f"Bearer {rep_token}"},
        )
        assert off.status_code == 200

        pins_after_off = client.get(
            "/api/presence/users",
            headers={"Authorization": f"Bearer {vol_token}"},
        ).json()
        assert pins_after_off == []


def test_canonical_aliases_and_emails_login(tmp_path: Path) -> None:
    from backend.app.auth.seed_users import _bootstrap_admin_id

    admin_name = os.environ.get("SEED_ADMIN_DISPLAY_NAME", "The-Chosen-One")
    admin_pw = os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")
    admin_id = _bootstrap_admin_id(admin_name)
    main.configure_state_store(tmp_path / "state.db")
    with TestClient(main.app) as client:
        for identifier, password, expected_role in [
            ("josh_reporter", "joshwahib", "reporter"),
            ("ahmad_volunteer", "ahmadrelawan2026", "volunteer"),
            (admin_name, admin_pw, "admin"),
            ("wahibjosh@gmail.com", "joshwahib", "reporter"),
            ("ahmad@commensys.local", "ahmadrelawan2026", "volunteer"),
            (admin_id, admin_pw, "admin"),
        ]:
            resp = client.post(
                "/api/auth/login",
                json={"username_or_email": identifier, "password": password},
            )
            assert resp.status_code == 200, f"Login failed for {identifier}: {resp.text}"
            assert resp.json()["user"]["role"] == expected_role


def test_migration_002_integration_extensions_contract() -> None:
    sql_path = Path(__file__).resolve().parents[3] / "backend" / "migrations" / "002_integration_extensions.sql"
    assert sql_path.is_file()
    sql = sql_path.read_text(encoding="utf-8")
    for required_token in (
        "CREATE TABLE IF NOT EXISTS public.users",
        "CREATE TABLE IF NOT EXISTS public.user_presence",
        "CREATE TABLE IF NOT EXISTS public.reported_accounts",
        "CREATE TABLE IF NOT EXISTS public.security_audit_log",
        "ALTER TABLE public.incidents",
        "ADD COLUMN IF NOT EXISTS photo_url",
        "ADD COLUMN IF NOT EXISTS voice_url",
        "ADD COLUMN IF NOT EXISTS location_name",
    ):
        assert required_token in sql


