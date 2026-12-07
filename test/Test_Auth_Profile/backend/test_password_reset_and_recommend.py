"""End-to-end tests for password recommendation, controlled RESEND=False reset, and history."""

from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient
import pytest

from backend.app import main
from backend.app.auth import email_mailer
from backend.app.config import get_settings


@pytest.fixture()
def reset_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    db_path = tmp_path / "pwd_reset.sqlite3"
    email_mailer.clear_email_outbox()
    monkeypatch.setenv("COMMENCYS_DB_PATH", str(db_path))
    monkeypatch.setenv("EMAIL_AUTH_ENABLED", "0")
    monkeypatch.setenv("OTP_DEV_HINT_ENABLED", "1")
    get_settings.cache_clear()
    main.configure_state_store(db_path)
    yield db_path
    email_mailer.clear_email_outbox()
    get_settings.cache_clear()


def test_recommend_strong_password_avoids_kalceria_brand(reset_env: Path) -> None:
    with TestClient(main.app) as client:
        for _ in range(5):
            res = client.get("/api/auth/password/recommend")
            assert res.status_code == 200
            pwd = res.json()["password"]
            assert len(pwd) >= 8 and any(c.isupper() for c in pwd)
            assert any(c.isdigit() for c in pwd)
            assert any(not c.isalnum() for c in pwd)
            assert "kalcer" not in pwd.lower()


def test_email_readiness_without_resend_key_and_misconfigured_guard(
    reset_env: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("RESEND_API_KEY", "")
    get_settings.cache_clear()
    with TestClient(main.app) as client:
        st = client.get("/api/auth/email-status")
        assert st.status_code == 200
        assert st.json()["ready"] is True
        assert st.json()["mode"] == "local_outbox"
        assert st.json()["resend_configured"] is False

        dep = client.get("/api/health/dependencies")
        assert dep.status_code == 200
        assert dep.json()["dependencies"]["email_otp"]["mode"] == "local_outbox"

        monkeypatch.setenv("EMAIL_AUTH_ENABLED", "1")
        monkeypatch.setenv("RESEND_API_KEY", "your_placeholder")
        get_settings.cache_clear()
        mis = client.get("/api/auth/email-status")
        assert mis.json()["ready"] is False
        assert mis.json()["mode"] == "misconfigured"


def test_forgot_password_controlled_resend_false_history_and_jwt_revoke(reset_env: Path) -> None:
    with TestClient(main.app) as client:
        client.post(
            "/api/auth/register",
            json={
                "username": "wargareset",
                "phone": "+6281333444555",
                "email": "warga.reset@commensys.local",
                "password": "OldPassword9!",
            },
        )
        reg_otp = email_mailer.get_email_outbox()[-1]["otp_code"]
        ver = client.post("/api/auth/verify-otp", json={"identifier": "warga.reset@commensys.local", "otp_code": reg_otp})
        assert ver.status_code == 200
        old_token = ver.json()["access_token"]

        xss_req = client.post("/api/auth/password/reset-request", json={"email": "<script>@bad.com"})
        assert xss_req.status_code == 400
        assert client.post("/api/auth/password/reset-request", json={"email": "bukan-email"}).status_code == 422
        assert client.post("/api/auth/password/reset-request", json={"email": "bad..dot@commensys.local"}).status_code == 422
        assert client.post("/api/auth/password/reset-request", json={"email": "a@b.c"}).status_code == 422

        anon_req = client.post("/api/auth/password/reset-request", json={"email": "unknown@commensys.local"})
        assert anon_req.status_code == 200
        assert "dev_otp_hint" not in anon_req.json()
        assert anon_req.json()["email_auth_enabled"] is False

        req = client.post("/api/auth/password/reset-request", json={"email": "warga.reset@commensys.local"})
        assert req.status_code == 200
        resend_reset = client.post("/api/auth/request-otp", json={"identifier": "warga.reset@commensys.local", "purpose": "reset"})
        assert resend_reset.status_code == 200
        body = resend_reset.json()
        assert body["email_auth_enabled"] is False
        assert body["email_provider"] == "local_outbox"
        assert body["reset_mode"] == "magic_link"
        assert "dev_otp_hint" not in body
        reset_tok = body["dev_reset_token"]
        assert reset_tok

        # Password reset no longer accepts 6-digit OTP; magic link only
        rejected_otp = client.post(
            "/api/auth/password/verify-otp",
            json={"identifier": "warga.reset@commensys.local", "otp_code": "123456"},
        )
        assert rejected_otp.status_code == 400

        reuse = client.post("/api/auth/password/reset", json={"token": reset_tok, "new_password": "OldPassword9!"})
        assert reuse.status_code == 400

        done = client.post("/api/auth/password/reset", json={"token": reset_tok, "new_password": "NewPassword9!"})
        assert done.status_code == 200
        assert done.json()["status"] == "password_reset_complete"

        assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {old_token}"}).status_code == 401
        assert client.post("/api/auth/login", json={"username_or_email": "warga.reset@commensys.local", "password": "NewPassword9!"}).status_code == 200
