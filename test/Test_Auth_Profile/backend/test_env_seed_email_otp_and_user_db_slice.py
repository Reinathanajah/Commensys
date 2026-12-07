"""Vertical-slice tests for .env seed users, modular Email OTP (register & login), and full User DB schema parity."""

from __future__ import annotations
import os

import sqlite3
from pathlib import Path
from typing import Any

import pytest
from fastapi.testclient import TestClient

from backend.app import auth_service, main
from backend.app.persistence.postgres import aux_users_presence as postgres_ext
from backend.app.auth import email_mailer, seed_users
from backend.app.config import Settings, get_settings
from backend.app.persistence.storage import SQLiteStateStore

EXPECTED_USER_COLUMNS: frozenset[str] = frozenset(
    {
        "id",
        "username",
        "display_name",
        "password_hash",
        "phone",
        "email",
        "role",
        "verified",
        "bio",
        "linkedin",
        "instagram",
        "facebook",
        "avatar_data",
        "is_dummy",
        "protected",
        "initial_lat",
        "initial_lng",
        "created_at",
        "updated_at",
    }
)

EXPECTED_PUBLIC_USER_KEYS: frozenset[str] = frozenset(
    {
        "id",
        "username",
        "display_name",
        "role",
        "phone",
        "email",
        "verified",
        "bio",
        "linkedin",
        "instagram",
        "facebook",
        "avatar_data",
        "is_dummy",
        "protected",
        "initial_lat",
        "initial_lng",
        "created_at",
        "updated_at",
    }
)


@pytest.fixture()
def email_otp_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    db_path = tmp_path / "email_otp_users.sqlite3"
    email_mailer.clear_email_outbox()
    email_mailer.set_custom_email_sender(None)
    monkeypatch.setenv("COMMENCYS_DB_PATH", str(db_path))
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    get_settings.cache_clear()
    main.configure_state_store(db_path)
    yield db_path
    email_mailer.set_custom_email_sender(None)
    email_mailer.clear_email_outbox()
    get_settings.cache_clear()


def test_seed_users_come_strictly_from_settings_with_no_hardcoded_accounts(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    for prefix in ("SEED_REPORTER", "SEED_VOLUNTEER", "SEED_ADMIN"):
        for suffix in ("ID", "USERNAME", "DISPLAY_NAME", "PASSWORD", "PHONE", "EMAIL", "ALIASES"):
            monkeypatch.delenv(f"{prefix}_{suffix}", raising=False)
    empty_settings = Settings(_env_file=None)
    assert seed_users.default_seed_users(empty_settings) == []
    assert seed_users.canonical_protected_ids(empty_settings) == frozenset()

    seeded_settings = Settings(
        _env_file=None,
        seed_reporter_id="usr_custom_rep",
        seed_reporter_username="envreporter",
        seed_reporter_display_name="Env Reporter",
        seed_reporter_password="EnvPassword99!",
        seed_reporter_phone="+628111222333",
        seed_reporter_email="env.reporter@commensys.local",
        seed_reporter_aliases="alias_rep",
    )
    users = seed_users.default_seed_users(seeded_settings)
    assert len(users) == 1
    assert set(users[0].keys()) == EXPECTED_USER_COLUMNS
    assert users[0]["id"] == "usr_custom_rep"
    assert users[0]["username"] == "envreporter"
    assert users[0]["protected"] is True
    assert seed_users.find_user_by_identifier({users[0]["id"]: users[0]}, "alias_rep", seeded_settings) is not None


def test_register_email_otp_is_dynamic_single_use_and_supports_resend(email_otp_env: Path) -> None:
    with TestClient(main.app) as client:
        reg = client.post(
            "/api/auth/register",
            json={
                "username": "wargaemailotp",
                "phone": "+6281555666777",
                "email": "warga.otp@commensys.local",
                "password": "OtpPassword2026!",
            },
        )
        assert reg.status_code == 201, reg.text
        reg_body = reg.json()
        first_code = reg_body["dev_otp_hint"]
        assert len(first_code) == 6 and first_code.isdigit()
        assert reg_body["email"] == "warga.otp@commensys.local"

        outbox = email_mailer.get_email_outbox()
        assert len(outbox) == 1
        assert outbox[-1]["to"] == "warga.otp@commensys.local"
        assert first_code in outbox[-1]["text"]
        assert "commensys" in outbox[-1]["subject"].lower()
        assert "kalceri" not in outbox[-1]["html"].lower()

        # Hardcoded legacy OTP is rejected when it does not match generated code
        if first_code != "202688":
            bad = client.post("/api/auth/verify-otp", json={"identifier": "warga.otp@commensys.local", "otp_code": "202688"})
            assert bad.status_code == 400

        # Resend issues a fresh OTP via email and invalidates or replaces prior flow cleanly
        resend = client.post(
            "/api/auth/request-otp",
            json={"identifier": "warga.otp@commensys.local", "purpose": "register"},
        )
        assert resend.status_code == 200, resend.text
        second_code = resend.json()["dev_otp_hint"]
        assert len(second_code) == 6 and second_code.isdigit()
        assert len(email_mailer.get_email_outbox()) == 2
        assert second_code in email_mailer.get_email_outbox()[-1]["html"]

        verify = client.post(
            "/api/auth/verify-otp",
            json={"identifier": resend.json()["challenge_id"], "otp_code": second_code},
        )
        assert verify.status_code == 200, verify.text
        ver_body = verify.json()
        assert ver_body["access_token"]
        assert set(ver_body["user"].keys()) == EXPECTED_PUBLIC_USER_KEYS

        # Replay of consumed OTP must be rejected
        replay = client.post(
            "/api/auth/verify-otp",
            json={"identifier": resend.json()["challenge_id"], "otp_code": second_code},
        )
        assert replay.status_code in (400, 404)


def test_login_with_email_otp_challenge_resend_and_rollback_on_failure(
    email_otp_env: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    with TestClient(main.app) as client:
        # 1. Per-request Email OTP login challenge
        challenge = client.post(
            "/api/auth/login",
            json={
                "username_or_email": "wahibjosh@gmail.com",
                "password": "joshwahib",
                "require_otp": True,
                "otp_channel": "email",
            },
        )
        assert challenge.status_code == 200, challenge.text
        c_body = challenge.json()
        assert c_body["otp_required"] is True
        assert c_body["purpose"] == "login"
        assert c_body["email"] == "wahibjosh@gmail.com"
        assert "access_token" not in c_body

        outbox = email_mailer.get_email_outbox()
        assert len(outbox) == 1
        otp_code = c_body["dev_otp_hint"]
        assert otp_code in outbox[0]["text"]

        # Wrong code fails cleanly
        wrong = client.post(
            "/api/auth/verify-otp",
            json={"identifier": c_body["challenge_id"], "otp_code": "000000" if otp_code != "000000" else "999999"},
        )
        assert wrong.status_code == 400

        # Resend login OTP issues fresh challenge
        resent = client.post(
            "/api/auth/request-otp",
            json={"identifier": "wahibjosh@gmail.com", "purpose": "login"},
        )
        assert resent.status_code == 200
        resent_code = resent.json()["dev_otp_hint"]

        verified = client.post(
            "/api/auth/verify-otp",
            json={"identifier": resent.json()["challenge_id"], "otp_code": resent_code},
        )
        assert verified.status_code == 200, verified.text
        v_body = verified.json()
        assert v_body["access_token"]
        assert set(v_body["user"].keys()) == EXPECTED_PUBLIC_USER_KEYS

        # 2. Global AUTH_LOGIN_EMAIL_OTP=true enforces Email OTP automatically
        monkeypatch.setenv("AUTH_LOGIN_EMAIL_OTP", "true")
        get_settings.cache_clear()
        enforced = client.post(
            "/api/auth/login",
            json={"username_or_email": "ahmad@commensys.local", "password": "ahmadrelawan2026"},
        )
        assert enforced.status_code == 200
        assert enforced.json()["otp_required"] is True
        monkeypatch.setenv("AUTH_LOGIN_EMAIL_OTP", "false")
        get_settings.cache_clear()

        # 3. Delivery failure rolls back pending registration so user can retry immediately
        def _fail_mail(_: dict[str, Any]) -> str | None:
            raise email_mailer.EmailDeliveryError("SMTP upstream down")

        email_mailer.set_custom_email_sender(_fail_mail)
        failed_reg = client.post(
            "/api/auth/register",
            json={
                "username": "rollbackuser",
                "phone": "+6281666777888",
                "email": "rollback@commensys.local",
                "password": "RollbackPass2026!",
            },
        )
        assert failed_reg.status_code == 503
        email_mailer.set_custom_email_sender(None)

        # After recovery, same username/email registers cleanly because pending keys were rolled back
        recovered_reg = client.post(
            "/api/auth/register",
            json={
                "username": "rollbackuser",
                "phone": "+6281666777888",
                "email": "rollback@commensys.local",
                "password": "RollbackPass2026!",
            },
        )
        assert recovered_reg.status_code == 201


def test_email_mailer_supports_resend_and_smtp_transports(monkeypatch: pytest.MonkeyPatch) -> None:
    email_mailer.clear_email_outbox()
    captured: list[dict[str, Any]] = []

    class _FakeResp:
        status_code = 200
        content = b'{"id": "resend_msg_123"}'

        @staticmethod
        def json() -> dict[str, str]:
            return {"id": "resend_msg_123"}

    def _fake_httpx_post(url: str, *, headers: dict[str, str], json: dict[str, Any], timeout: float) -> _FakeResp:
        captured.append({"url": url, "headers": headers, "json": json, "timeout": timeout})
        return _FakeResp()

    monkeypatch.setattr(email_mailer.httpx, "post", _fake_httpx_post)
    resend_cfg = Settings(
        _env_file=None,
        email_auth_enabled=True,
        resend_api_key="re_test_key_123",
        email_from="Auth <auth@commensys.id>",
    )
    res_resend = email_mailer.send_otp_email(
        recipient="citizen@commensys.id",
        otp_code="654321",
        purpose="login",
        username="citizen1",
        ttl_seconds=300,
        settings=resend_cfg,
    )
    assert res_resend.provider == "resend"
    assert res_resend.message_id == "resend_msg_123"
    assert captured[0]["url"] == "https://api.resend.com/emails"
    assert captured[0]["json"]["to"] == ["citizen@commensys.id"]
    assert captured[0]["json"]["from"] == "Auth <auth@commensys.id>"

    missing_key_cfg = Settings(_env_file=None, email_auth_enabled=True, resend_api_key="")
    with pytest.raises(email_mailer.EmailDeliveryError):
        email_mailer.send_otp_email(
            recipient="citizen@commensys.id",
            otp_code="111222",
            purpose="register",
            username="citizen1",
            ttl_seconds=600,
            settings=missing_key_cfg,
        )


def test_real_user_db_complete_17_attribute_slice_across_sqlite_restart_and_postgres_adapter(
    email_otp_env: Path,
) -> None:
    with TestClient(main.app) as client:
        # 1. Register real citizen via Email OTP
        reg = client.post(
            "/api/auth/register",
            json={
                "username": "realdbuser",
                "phone": "+6281333444555",
                "email": "realdb@commensys.local",
                "password": "RealDbPassword2026!",
            },
        )
        ver = client.post(
            "/api/auth/verify-otp",
            json={"identifier": "realdb@commensys.local", "otp_code": reg.json()["dev_otp_hint"]},
        )
        assert ver.status_code == 200
        tok = ver.json()["access_token"]
        hdr = {"Authorization": f"Bearer {tok}"}

        # 2. Update profile attributes (bio, linkedin, instagram, facebook, display_name, avatar_data)
        patch = client.patch(
            "/api/auth/me",
            headers=hdr,
            json={
                "display_name": "Warga Asli DB",
                "bio": "Siap koordinasi siaga warga",
                "linkedin": "https://www.linkedin.com/in/warga-asli",
                "instagram": "@warga.asli",
                "facebook": "https://www.facebook.com/warga.asli",
                "avatar_data": "data:image/png;base64,iVBORw0KGgoAAAANSUhEUg==",
            },
        )
        assert patch.status_code == 200, patch.text
        updated_user = patch.json()["user"]
        assert set(updated_user.keys()) == EXPECTED_PUBLIC_USER_KEYS
        assert updated_user["display_name"] == "Warga Asli DB"
        assert updated_user["bio"] == "Siap koordinasi siaga warga"
        assert updated_user["linkedin"] == "https://www.linkedin.com/in/warga-asli"
        assert updated_user["instagram"] == "warga.asli"
        assert updated_user["facebook"] == "https://www.facebook.com/warga.asli"
        assert updated_user["created_at"]
        assert updated_user["updated_at"]

        # 3. Admin creates dummy user with initial_lat / initial_lng to cover geolocation columns too
        admin_login = client.post(
            "/api/auth/login",
            json={
                "username_or_email": os.environ.get("SEED_ADMIN_DISPLAY_NAME", "The-Chosen-One"),
                "password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"),
            },
        )
        admin_hdr = {"Authorization": f"Bearer {admin_login.json()['access_token']}"}
        dummy_resp = client.post(
            "/api/admin/dummy-users",
            headers=admin_hdr,
            json={
                "username": "vol-slice-geo",
                "display_name": "Relawan Geo Slice",
                "password": "GeoSlicePassword2026!",
                "role": "volunteer",
                "phone": "+6281999888777",
                "email": "geoslice@commensys.local",
                "initial_lat": -6.3628,
                "initial_lng": 106.8248,
            },
        )
        assert dummy_resp.status_code in (200, 201), dummy_resp.text

    # 4. Inspect real SQLite table columns & rows directly
    with sqlite3.connect(email_otp_env) as conn:
        cols = {row[1] for row in conn.execute("PRAGMA table_info(users)").fetchall()}
        assert cols == EXPECTED_USER_COLUMNS

    # 5. Simulate full process restart from SQLite file and verify every attribute survived
    auth_service.auth_service.bind_store(SQLiteStateStore(email_otp_env))
    persisted_real = auth_service.auth_service.find_user("realdb@commensys.local")
    persisted_geo = auth_service.auth_service.find_user("vol-slice-geo")
    assert persisted_real is not None
    assert set(persisted_real.keys()) == EXPECTED_PUBLIC_USER_KEYS
    assert persisted_real["display_name"] == "Warga Asli DB"
    assert persisted_real["bio"] == "Siap koordinasi siaga warga"
    assert persisted_real["instagram"] == "warga.asli"
    assert persisted_real["avatar_data"] == "data:image/png;base64,iVBORw0KGgoAAAANSUhEUg=="
    assert persisted_real["is_dummy"] is False
    assert persisted_real["protected"] is False
    assert persisted_real["created_at"]
    assert persisted_geo is not None
    assert persisted_geo["is_dummy"] is True
    assert persisted_geo["initial_lat"] == pytest.approx(-6.3628)
    assert persisted_geo["initial_lng"] == pytest.approx(106.8248)

    # 6. Verify PostgresStateStore extension adapter SQL + parameter mapping for all 19 columns
    executed: list[tuple[str, tuple[Any, ...]]] = []

    class _FakePgConn:
        def execute(self, sql: str, params: tuple[Any, ...] = ()) -> None:
            if not sql.strip().upper().startswith(("SAVEPOINT", "RELEASE", "ROLLBACK")):
                executed.append((sql, params))

        def cursor(self) -> "_FakePgCursor":
            return _FakePgCursor()

    class _FakePgCursor:
        def __enter__(self) -> "_FakePgCursor":
            return self

        def __exit__(self, *args: Any) -> None:
            return None

        def execute(self, sql: str) -> None:
            self._sql = sql

        def fetchall(self) -> list[dict[str, Any]]:
            return [
                {
                    **persisted_real,
                    "password_hash": "scrypt$hash",
                    "phone": persisted_real["phone"] or "",
                    "email": persisted_real["email"] or "",
                    "avatar_data": persisted_real["avatar_data"] or "",
                }
            ]

    pg_conn = _FakePgConn()
    postgres_ext.pg_upsert_user(pg_conn, {**persisted_real, "password_hash": "scrypt$hash"})
    assert len(executed) == 1
    assert "created_at" in executed[0][0] and "updated_at" in executed[0][0]
    assert "linkedin" in executed[0][0] and "facebook" in executed[0][0]
    assert len(executed[0][1]) == 19
    loaded_pg = postgres_ext.pg_load_users(pg_conn)
    assert len(loaded_pg) == 1
    assert set(loaded_pg[0].keys()) == EXPECTED_USER_COLUMNS
    assert loaded_pg[0]["bio"] == "Siap koordinasi siaga warga"
    assert loaded_pg[0]["linkedin"] == "https://www.linkedin.com/in/warga-asli"
    assert loaded_pg[0]["facebook"] == "https://www.facebook.com/warga.asli"
    assert loaded_pg[0]["created_at"] == persisted_real["created_at"]


def test_dev_mock_otp_676767_bypasses_email_only_outside_production(
    email_otp_env: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    def _no_resend_post(*_args: Any, **_kwargs: Any) -> Any:
        raise AssertionError("External Resend API must not be called for non-prod mock email domains.")

    monkeypatch.setattr(email_mailer.httpx, "post", _no_resend_post)
    monkeypatch.setenv("APP_ENV", "development")
    monkeypatch.setenv("EMAIL_AUTH_ENABLED", "true")
    monkeypatch.setenv("RESEND_API_KEY", "re_dev_mock_key_12345")
    get_settings.cache_clear()

    with TestClient(main.app) as client:
        # 1. Mock domain registration bypasses Resend HTTP and verifies using 676767
        reg = client.post(
            "/api/auth/register",
            json={
                "username": "mock_otp_warga",
                "phone": "081377788899",
                "email": "mock.warga@example.com",
                "password": "MockPass2026!",
            },
        )
        assert reg.status_code == 201, reg.text
        assert reg.json()["email_provider"] == "local_outbox"
        ver = client.post(
            "/api/auth/verify-otp",
            json={"identifier": reg.json()["challenge_id"], "otp_code": "676767"},
        )
        assert ver.status_code == 200, ver.text
        assert ver.json()["user"]["username"] == "mock_otp_warga"

        # 2. Login Email OTP accepts 676767 in non-production
        login_otp = client.post(
            "/api/auth/login",
            json={"username_or_email": "mock_otp_warga", "password": "MockPass2026!", "require_otp": True},
        )
        assert login_otp.status_code == 200, login_otp.text
        login_ver = client.post(
            "/api/auth/verify-otp",
            json={"identifier": login_otp.json()["challenge_id"], "otp_code": "676767"},
        )
        assert login_ver.status_code == 200, login_ver.text
        assert login_ver.json()["access_token"]

        # 3. Password reset uses magic link only (no 6-digit OTP) and bypasses Resend HTTP for mock domain in dev
        rst = client.post("/api/auth/password/reset-request", json={"email": "mock.warga@example.com"})
        assert rst.status_code == 200, rst.text
        assert rst.json()["reset_mode"] == "magic_link"
        assert rst.json()["email_provider"] == "local_outbox"
        rst_mail = email_mailer.get_email_outbox()[-1]
        magic_tok = rst_mail["magic_link"].split("reset_token=")[1].split("&")[0]
        val_tok = client.get("/api/auth/password/validate-token", params={"token": magic_tok})
        assert val_tok.status_code == 200 and val_tok.json()["valid"] is True
        assert client.post("/api/auth/password/verify-otp", json={"identifier": "mock.warga@example.com", "otp_code": "676767"}).status_code == 400

        # 4. Production environment strictly rejects 676767 bypass
        monkeypatch.setenv("APP_ENV", "production")
        monkeypatch.setenv("EMAIL_AUTH_ENABLED", "false")
        get_settings.cache_clear()
        prod_reg = client.post(
            "/api/auth/register",
            json={
                "username": "prod_otp_warga",
                "phone": "081377788800",
                "email": "prod.warga@example.com",
                "password": "MockPass2026!",
            },
        )
        assert prod_reg.status_code == 201, prod_reg.text
        if prod_reg.json().get("dev_otp_hint") != "676767":
            prod_ver = client.post(
                "/api/auth/verify-otp",
                json={"identifier": prod_reg.json()["challenge_id"], "otp_code": "676767"},
            )
            assert prod_ver.status_code == 400
    get_settings.cache_clear()


def test_local_resend_sandbox_fallback_and_relaxed_plus62_registration(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    class _Sandbox403Resp:
        status_code = 403
        content = b'{"message":"You can only send testing emails to your own email address."}'

    monkeypatch.setattr(email_mailer.httpx, "post", lambda *args, **kwargs: _Sandbox403Resp())
    dev_cfg = Settings(_env_file=None, app_env="development", email_auth_enabled=True, resend_api_key="re_live_mock_key_999")
    fb = email_mailer.send_otp_email(
        recipient="reinathan@gmail.com", otp_code="112233", purpose="register", username="Reinathan", ttl_seconds=300, settings=dev_cfg,
    )
    assert fb.provider == "resend_local_fallback"

    prod_cfg = Settings(_env_file=None, app_env="production", email_auth_enabled=True, resend_api_key="re_live_mock_key_999")
    with pytest.raises(email_mailer.EmailDeliveryError):
        email_mailer.send_otp_email(
            recipient="reinathan@gmail.com", otp_code="112233", purpose="register", username="Reinathan", ttl_seconds=300, settings=prod_cfg,
        )

    db_path = tmp_path / "local_resend_reg.sqlite3"
    main.configure_state_store(db_path)
    monkeypatch.setenv("APP_ENV", "development")
    monkeypatch.setenv("EMAIL_AUTH_ENABLED", "true")
    monkeypatch.setenv("RESEND_API_KEY", "re_live_mock_key_999")
    monkeypatch.setenv("OTP_DEV_HINT_ENABLED", "true")
    get_settings.cache_clear()
    with TestClient(main.app) as client:
        reg = client.post(
            "/api/auth/register",
            json={"username": "Reinathan", "phone": "+62818181", "email": "reinathan@gmail.com", "password": "Password99!"},
        )
        assert reg.status_code == 201, reg.text
        rj = reg.json()
        assert rj["email_provider"] == "resend_local_fallback"
        ver = client.post("/api/auth/verify-otp", json={"identifier": rj["challenge_id"], "otp_code": rj["dev_otp_hint"]})
        assert ver.status_code == 200, ver.text
        assert ver.json()["user"]["username"] == "Reinathan"
    get_settings.cache_clear()
