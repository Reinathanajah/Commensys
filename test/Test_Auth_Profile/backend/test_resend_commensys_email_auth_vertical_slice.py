"""End-to-end vertical-slice tests for commensys.my.id Resend email auth & blind provisioning."""

from __future__ import annotations

import json
from pathlib import Path
import re
from typing import Any

from fastapi.testclient import TestClient
import pytest

from backend.app import main
from backend.app.auth import email_mailer
from backend.app.config import Settings, get_settings
from backend.app.security_guard import assert_production_security_invariants

_OTP_RE = re.compile(r"\b(\d{6})\b")


@pytest.fixture()
def prod_resend_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> dict[str, Any]:
    """Configure an isolated SQLite + MemoryRedis production-like Resend email auth environment."""
    db_path = tmp_path / "resend_vertical_slice.sqlite3"
    email_mailer.clear_email_outbox()
    email_mailer.set_custom_email_sender(None)
    monkeypatch.setenv("COMMENCYS_DB_PATH", str(db_path))
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    monkeypatch.setenv("APP_ENV", "production")
    monkeypatch.setenv("SERVE_PUBLIC_WEB", "false")
    monkeypatch.setenv("SERVE_DOCS_ON_PUBLIC", "false")
    monkeypatch.setenv("OTP_DEV_HINT_ENABLED", "false")
    monkeypatch.setenv("EMAIL_AUTH_ENABLED", "true")
    monkeypatch.setenv("RESEND_API_KEY", "re_commensys_live_slice_key_987654")
    monkeypatch.setenv("EMAIL_FROM", "Commensys Security <no-reply@commensys.my.id>")
    monkeypatch.setenv("AUTH_JWT_SECRET", "prod-vertical-slice-jwt-secret-minimum-32-chars")
    monkeypatch.setenv("ADMIN_CREDENTIAL_SECRET", "prod-vertical-slice-admin-cred-24chars")
    monkeypatch.setenv("TRUSTED_PROXIES", "127.0.0.1,::1,localhost,testclient")
    get_settings.cache_clear()
    main.configure_state_store(db_path)

    sent: list[dict[str, Any]] = []
    queued_responses: list[tuple[int, bytes]] = []

    class _FakeResp:
        def __init__(self, status_code: int, content: bytes) -> None:
            self.status_code = status_code
            self.content = content

        def json(self) -> dict[str, Any]:
            return json.loads(self.content.decode("utf-8")) if self.content else {}

    def _fake_post(url: str, *, headers: dict[str, str], json: dict[str, Any], timeout: float) -> _FakeResp:
        sent.append({"url": url, "headers": dict(headers), "json": dict(json), "timeout": timeout})
        if queued_responses:
            st, body = queued_responses.pop(0)
            return _FakeResp(st, body)
        return _FakeResp(200, f'{{"id":"re_msg_{len(sent)}"}}'.encode())

    monkeypatch.setattr(email_mailer.httpx, "post", _fake_post)
    yield {"db_path": db_path, "sent": sent, "queued_responses": queued_responses}
    email_mailer.set_custom_email_sender(None)
    email_mailer.clear_email_outbox()
    get_settings.cache_clear()


def _extract_otp(resend_call: dict[str, Any]) -> str:
    match = _OTP_RE.search(str(resend_call["json"]["text"]))
    assert match is not None, f"No 6-digit OTP found in Resend payload: {resend_call['json']['text']}"
    return match.group(1)


def test_commensys_domain_readiness_health_and_production_invariants() -> None:
    good = Settings(
        _env_file=None,
        app_env="production",
        serve_public_web=False,
        serve_docs_on_public=False,
        otp_dev_hint_enabled=False,
        email_auth_enabled=True,
        resend_api_key="re_commensys_verified_key_12345",
        email_from="Commensys Security <no-reply@commensys.my.id>",
        auth_jwt_secret="prod-invariants-jwt-secret-key-at-least-32-chars",
        admin_credential_secret="prod-invariants-admin-cred-24ch",
        trusted_proxies="127.0.0.1,::1",
    )
    readiness = email_mailer.evaluate_email_readiness(good)
    assert readiness["ready"] is True
    assert readiness["mode"] == "resend"
    assert readiness["sender_domain"] == "commensys.my.id"
    assert readiness["sender_domain_routable"] is True
    assert_production_security_invariants(good)

    bad_sender = Settings(
        _env_file=None,
        app_env="production",
        serve_public_web=False,
        serve_docs_on_public=False,
        otp_dev_hint_enabled=False,
        email_auth_enabled=True,
        resend_api_key="re_commensys_verified_key_12345",
        email_from="Commensys Security <no-reply@commensys.local>",
        auth_jwt_secret="prod-invariants-jwt-secret-key-at-least-32-chars",
        admin_credential_secret="prod-invariants-admin-cred-24ch",
        trusted_proxies="127.0.0.1,::1",
    )
    bad_readiness = email_mailer.evaluate_email_readiness(bad_sender)
    assert bad_readiness["ready"] is False
    assert bad_readiness["mode"] == "misconfigured"
    assert bad_readiness["sender_domain_routable"] is False
    with pytest.raises(RuntimeError, match="EMAIL_FROM"):
        assert_production_security_invariants(bad_sender)

    placeholder_key = Settings(
        _env_file=None,
        app_env="production",
        serve_public_web=False,
        serve_docs_on_public=False,
        otp_dev_hint_enabled=False,
        email_auth_enabled=True,
        resend_api_key="re_placeholder_not_real",
        email_from="Commensys Security <no-reply@commensys.my.id>",
        auth_jwt_secret="prod-invariants-jwt-secret-key-at-least-32-chars",
        admin_credential_secret="prod-invariants-admin-cred-24ch",
        trusted_proxies="127.0.0.1,::1",
    )
    with pytest.raises(RuntimeError, match="RESEND_API_KEY"):
        assert_production_security_invariants(placeholder_key)


def test_vertical_slice_production_register_login_and_password_reset_via_resend(
    prod_resend_env: dict[str, Any],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    sent: list[dict[str, Any]] = prod_resend_env["sent"]
    queued: list[tuple[int, bytes]] = prod_resend_env["queued_responses"]

    with TestClient(main.build_fastapi_app()) as client:
        # 1. Readiness endpoints confirm Resend active on commensys.my.id
        status_resp = client.get("/api/auth/email-status")
        assert status_resp.status_code == 200
        status_json = status_resp.json()
        assert status_json["ready"] is True
        assert status_json["mode"] == "resend"
        assert status_json["sender_domain"] == "commensys.my.id"
        assert status_json["otp_dev_hint_enabled"] is False

        # 2. Register user -> Resend delivers OTP, no dev_otp_hint, no 676767 bypass
        reg = client.post(
            "/api/auth/register",
            json={
                "username": "warga_resend_vs",
                "phone": "+6281234500111",
                "email": "warga.slice@gmail.com",
                "password": "SlicePassword2026!",
            },
        )
        assert reg.status_code == 201, reg.text
        reg_json = reg.json()
        assert reg_json["email_provider"] == "resend"
        assert "dev_otp_hint" not in reg_json
        assert len(sent) == 1
        assert sent[0]["url"] == "https://api.resend.com/emails"
        assert sent[0]["headers"]["Idempotency-Key"].startswith("commensys-otp-")
        assert sent[0]["json"]["from"] == "Commensys Security <no-reply@commensys.my.id>"
        assert sent[0]["json"]["to"] == ["warga.slice@gmail.com"]
        assert "commensys.my.id" in sent[0]["json"]["html"]
        assert "\u2014" not in sent[0]["json"]["html"]
        assert "<div" not in sent[0]["json"]["html"].lower()
        assert "background:" not in sent[0]["json"]["html"].lower()
        assert "border:" not in sent[0]["json"]["html"].lower()
        assert 'src="cid:commensys-logo"' in sent[0]["json"]["html"]
        assert "<strong>Commensys</strong>" not in sent[0]["json"]["html"]
        assert sent[0]["json"].get("attachments") and sent[0]["json"]["attachments"][0]["content_id"] == "commensys-logo"
        assert sent[0]["json"]["attachments"][0]["content_type"] == "image/png"
        assert "<strong>" in sent[0]["json"]["html"] and "<em>" in sent[0]["json"]["html"]
        assert "1 menit" in sent[0]["json"]["text"]
        assert reg_json["expires_in_s"] == 60
        assert {"name": "purpose", "value": "register"} in sent[0]["json"]["tags"]

        reg_otp = _extract_otp(sent[0])
        if reg_otp != "676767":
            bypass = client.post(
                "/api/auth/verify-otp",
                json={"identifier": reg_json["challenge_id"], "otp_code": "676767"},
            )
            assert bypass.status_code == 400

        # 3. Resend registration OTP -> verify -> authenticated /api/auth/me -> replay rejected
        resent = client.post(
            "/api/auth/request-otp",
            json={"identifier": "warga.slice@gmail.com", "purpose": "register"},
        )
        assert resent.status_code == 200, resent.text
        assert "dev_otp_hint" not in resent.json()
        assert len(sent) == 2
        fresh_otp = _extract_otp(sent[1])

        ver = client.post(
            "/api/auth/verify-otp",
            json={"identifier": resent.json()["challenge_id"], "otp_code": fresh_otp},
        )
        assert ver.status_code == 200, ver.text
        first_token = ver.json()["access_token"]
        me = client.get("/api/auth/me", headers={"Authorization": f"Bearer {first_token}"})
        assert me.status_code == 200
        me_body = me.json()
        me_user = me_body["user"] if isinstance(me_body.get("user"), dict) else me_body
        assert me_user["email"] == "warga.slice@gmail.com"

        replay = client.post(
            "/api/auth/verify-otp",
            json={"identifier": resent.json()["challenge_id"], "otp_code": fresh_otp},
        )
        assert replay.status_code in (400, 404)

        # 4. Login Email OTP survives transient Resend 503 via single idempotent retry
        monkeypatch.setenv("AUTH_LOGIN_EMAIL_OTP", "true")
        get_settings.cache_clear()
        queued.append((503, b'{"name":"application_error","message":"temporary upstream"}'))
        queued.append((200, b'{"id":"re_retry_ok"}'))
        login_otp = client.post(
            "/api/auth/login",
            json={"username_or_email": "warga.slice@gmail.com", "password": "SlicePassword2026!"},
        )
        assert login_otp.status_code == 200, login_otp.text
        assert login_otp.json()["otp_required"] is True
        assert "dev_otp_hint" not in login_otp.json()
        assert len(sent) == 4
        assert sent[2]["headers"]["Idempotency-Key"] == sent[3]["headers"]["Idempotency-Key"]

        login_code = _extract_otp(sent[3])
        login_ver = client.post(
            "/api/auth/verify-otp",
            json={"identifier": login_otp.json()["challenge_id"], "otp_code": login_code},
        )
        assert login_ver.status_code == 200, login_ver.text
        second_token = login_ver.json()["access_token"]
        assert second_token

        # 5. Production fails closed (503) on Resend 403 unverified domain without leaking API key
        queued.append((403, b'{"name":"validation_error","message":"The commensys.my.id domain is not verified."}'))
        fail_login = client.post(
            "/api/auth/login",
            json={"username_or_email": "warga.slice@gmail.com", "password": "SlicePassword2026!"},
        )
        assert fail_login.status_code == 503
        assert "re_commensys_live_slice_key_987654" not in fail_login.text
        assert "not verified" in fail_login.text.lower()

        # 6. Magic-link + OTP password reset vertical slice revokes old JWT and enforces full password retention
        monkeypatch.setenv("AUTH_LOGIN_EMAIL_OTP", "false")
        get_settings.cache_clear()
        rst = client.post(
            "/api/auth/password/reset-request",
            headers={"Origin": "http://127.0.0.1:8080"},
            json={"email": "warga.slice@gmail.com"},
        )
        assert rst.status_code == 200, rst.text
        rst_json = rst.json()
        assert rst_json["magic_link_sent"] is True
        assert rst_json["expires_in_s"] == 60
        assert "dev_otp_hint" not in rst_json
        assert "dev_reset_token" not in rst_json
        reset_mail = sent[-1]["json"]
        assert "<div" not in reset_mail["html"].lower()
        assert 'src="cid:commensys-logo"' in reset_mail["html"]
        assert "<strong>Commensys</strong>" not in reset_mail["html"]
        assert "6 digit" not in reset_mail["text"].lower()
        assert "6 digit" not in reset_mail["html"].lower()
        assert "http://127.0.0.1:8080/auth?mode=reset-password&reset_token=" in reset_mail["text"]
        assert {"name": "purpose", "value": "reset"} in reset_mail["tags"]

        tok_match = re.search(r"reset_token=([a-f0-9]{64})", reset_mail["text"])
        assert tok_match is not None
        magic_token = tok_match.group(1)

        val_tok = client.get("/api/auth/password/validate-token", params={"token": magic_token})
        assert val_tok.status_code == 200 and val_tok.json()["valid"] is True
        st_wait = client.get("/api/auth/password/reset-status", params={"email": "warga.slice@gmail.com"})
        assert st_wait.status_code == 200 and st_wait.json()["status"] == "waiting"

        # Reusing initial password is rejected while preserving the magic token for retry
        reuse_old = client.post(
            "/api/auth/password/reset",
            json={"token": magic_token, "new_password": "SlicePassword2026!"},
        )
        assert reuse_old.status_code == 400

        rst_done = client.post(
            "/api/auth/password/reset",
            json={"token": magic_token, "new_password": "NewSlicePassword2026!"},
        )
        assert rst_done.status_code == 200, rst_done.text

        st_done = client.get("/api/auth/password/reset-status", params={"email": "warga.slice@gmail.com"})
        assert st_done.status_code == 200 and st_done.json()["status"] == "completed"

        # Old JWT is revoked immediately after password reset
        revoked = client.get("/api/auth/me", headers={"Authorization": f"Bearer {second_token}"})
        assert revoked.status_code == 401

        relogin = client.post(
            "/api/auth/login",
            json={"username_or_email": "warga.slice@gmail.com", "password": "NewSlicePassword2026!"},
        )
        assert relogin.status_code == 200, relogin.text
        active_tok = relogin.json()["access_token"]

        # Full password retention across >5 rotations AND across SQLite restart
        passwords = [
            "RotatePassA1!",
            "RotatePassB2!",
            "RotatePassC3!",
            "RotatePassD4!",
            "RotatePassE5!",
            "RotatePassF6!",
        ]
        prev_pwd = "NewSlicePassword2026!"
        for next_pwd in passwords:
            chg = client.post(
                "/api/auth/change-password",
                headers={"Authorization": f"Bearer {active_tok}"},
                json={"current_password": prev_pwd, "new_password": next_pwd},
            )
            assert chg.status_code == 200, chg.text
            active_tok = chg.json()["access_token"]
            prev_pwd = next_pwd

        # Simulate cold process restart from SQLite store and verify very first password is still blocked
        from backend.app import auth_service
        from backend.app.persistence.storage import SQLiteStateStore

        auth_service.auth_service.bind_store(SQLiteStateStore(prod_resend_env["db_path"]))
        relogin2 = client.post(
            "/api/auth/login",
            json={"username_or_email": "warga.slice@gmail.com", "password": prev_pwd},
        )
        assert relogin2.status_code == 200
        tok_after_restart = relogin2.json()["access_token"]
        for historical in ("SlicePassword2026!", "NewSlicePassword2026!", "RotatePassA1!"):
            blocked = client.post(
                "/api/auth/change-password",
                headers={"Authorization": f"Bearer {tok_after_restart}"},
                json={"current_password": prev_pwd, "new_password": historical},
            )
            assert blocked.status_code == 400, f"Historical password {historical} was wrongly accepted"

        # 7. CORS OPTIONS preflight from local Flutter Web succeeds cleanly
        opt = client.options(
            "/api/auth/login",
            headers={
                "Origin": "http://127.0.0.1:8080",
                "Access-Control-Request-Method": "POST",
                "Access-Control-Request-Headers": "content-type,authorization",
            },
        )
        assert opt.status_code == 200
        assert opt.headers.get("access-control-allow-origin") == "http://127.0.0.1:8080"
