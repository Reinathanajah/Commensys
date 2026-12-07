"""Adversarial auth bypass, fail-closed startup invariant, JIT, cookie, and ephemeral URL token tests."""

from __future__ import annotations

import logging
import os

from fastapi.testclient import TestClient
import pytest

from backend.app import config, main
from backend.app.security_guard.ephemeral_tokens import issue_scoped_url_token, redact_url_tokens, verify_scoped_url_token
from backend.app.security_guard import assert_production_security_invariants
from test.Test_Security_External.conftest import login_seed_user


def test_dev_header_bypass_blocked_in_strict_and_production(monkeypatch: pytest.MonkeyPatch) -> None:
    with TestClient(main.app) as client:
        monkeypatch.setenv("STRICT_ADMIN_AUTH", "1")
        config.get_settings.cache_clear()
        try:
            assert client.get("/api/audit/query", headers={"Authorization": "Dev admin:spoof"}).status_code == 401
            assert client.get("/api/admin/package/manifest", headers={"Authorization": "Dev admin:spoof"}).status_code == 401
            assert client.get("/api/admin/admins", headers={"Authorization": "Dev admin:spoof"}).status_code == 401
            assert client.get("/api/users", headers={"Authorization": "Dev admin:spoof"}).status_code == 401
            assert client.post("/api/incidents", json={"title": "Test"}, headers={"Authorization": "Dev reporter:spoof"}).status_code == 401
            with pytest.raises(Exception):
                with client.websocket_connect("/ws/alerts"):
                    pass
        finally:
            monkeypatch.delenv("STRICT_ADMIN_AUTH", raising=False)
            config.get_settings.cache_clear()


def test_production_startup_invariants_fail_closed_on_weak_defaults(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("APP_ENV", "production")
    monkeypatch.setenv("SERVE_DOCS_ON_PUBLIC", "false")
    monkeypatch.setenv("SERVE_PUBLIC_WEB", "false")
    monkeypatch.setenv("OTP_DEV_HINT_ENABLED", "false")
    config.get_settings.cache_clear()
    try:
        with pytest.raises(RuntimeError, match="AUTH_JWT_SECRET"):
            assert_production_security_invariants(config.get_settings())
        with pytest.raises(RuntimeError, match="AUTH_JWT_SECRET"):
            with TestClient(main.build_fastapi_app()):
                pass

        monkeypatch.setenv("AUTH_JWT_SECRET", "prod-test-strong-random-jwt-secret-key-minimum-32-chars")
        monkeypatch.setenv("ADMIN_CREDENTIAL_SECRET", "prod-test-strong-admin-cred-secret-key")
        monkeypatch.setenv("TRUSTED_PROXIES", "127.0.0.1,::1")
        config.get_settings.cache_clear()
        assert_production_security_invariants(config.get_settings())

        monkeypatch.setenv("TRUSTED_PROXIES", "127.0.0.1,10.0.0.0/8")
        monkeypatch.delenv("CLOUDFLARE_ORIGIN_VERIFY_SECRET", raising=False)
        config.get_settings.cache_clear()
        with pytest.raises(RuntimeError, match="CLOUDFLARE_ORIGIN_VERIFY_SECRET"):
            assert_production_security_invariants(config.get_settings())
    finally:
        for k in ("APP_ENV", "AUTH_JWT_SECRET", "ADMIN_CREDENTIAL_SECRET", "TRUSTED_PROXIES", "SERVE_DOCS_ON_PUBLIC", "SERVE_PUBLIC_WEB", "OTP_DEV_HINT_ENABLED"):
            monkeypatch.delenv(k, raising=False)
        config.get_settings.cache_clear()


def test_admin_create_and_delete_require_jit_in_strict_mode(monkeypatch: pytest.MonkeyPatch) -> None:
    admin_pw = os.environ["SEED_ADMIN_PASSWORD"]
    admin_id = os.environ["SEED_ADMIN_DISPLAY_NAME"]
    with TestClient(main.app) as client:
        adm = login_seed_user(client, admin_id, admin_pw)
        auth_h = {"Authorization": f"Bearer {adm['access_token']}"}
        monkeypatch.setenv("STRICT_ADMIN_AUTH", "1")
        config.get_settings.cache_clear()
        try:
            no_jit = client.post("/api/admin/admins", json={"display_name": "Admin-2", "password": "StrongPassword!123"}, headers=auth_h)
            assert no_jit.status_code == 403
            jit = client.post("/api/auth/jit", json={"password": admin_pw}, headers=auth_h)
            assert jit.status_code == 200
            created = client.post(
                "/api/admin/admins",
                json={"display_name": "Admin-2", "password": "StrongPassword!123"},
                headers={**auth_h, "X-JIT-Token": jit.json()["jit_token"]},
            )
            assert created.status_code == 201
            new_id = created.json()["admin"]["id"]
            assert client.delete(f"/api/admin/admins/{new_id}", headers=auth_h).status_code == 403
            jit2 = client.post("/api/auth/jit", json={"password": admin_pw}, headers=auth_h).json()["jit_token"]
            assert client.delete(f"/api/admin/admins/{new_id}", headers={**auth_h, "X-JIT-Token": jit2}).status_code == 200
        finally:
            monkeypatch.delenv("STRICT_ADMIN_AUTH", raising=False)
            config.get_settings.cache_clear()


def test_cookies_secure_flag_ephemeral_url_tickets_and_log_redaction(caplog, monkeypatch: pytest.MonkeyPatch) -> None:
    with TestClient(main.app) as client:
        csrf_https = client.get("/api/auth/csrf", headers={"X-Forwarded-Proto": "https"})
        assert csrf_https.status_code == 200
        assert "; secure" in csrf_https.headers.get("set-cookie", "").lower()

        rep = login_seed_user(client, os.environ["SEED_REPORTER_USERNAME"], os.environ["SEED_REPORTER_PASSWORD"])
        tok = rep["access_token"]
        up = client.post("/api/media/upload", json={"kind": "photo", "mime_type": "image/png", "data_base64": "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="}, headers={"Authorization": f"Bearer {tok}"})
        assert up.status_code == 201
        mid = up.json()["media_id"]

        tkt = client.post(f"/api/media/ticket?media_id={mid}", headers={"Authorization": f"Bearer {tok}"})
        assert tkt.status_code == 200
        ephem = tkt.json()["token"]
        assert tkt.json()["ttl_s"] == 60
        assert verify_scoped_url_token(ephem, expected_scopes=(f"media:{mid}",)) is not None
        assert verify_scoped_url_token(ephem, expected_scopes=("media:different-id",)) is None
        assert issue_scoped_url_token(user_id=rep["user"]["id"], role="reporter", scope="ws:alerts")["scope"] == "ws:alerts"

        with caplog.at_level(logging.INFO, logger="commencys.http.access"):
            resp = client.get(f"/api/media/{mid}?token={ephem}")
            assert resp.status_code == 200
        joined = "\n".join(r.message for r in caplog.records)
        assert ephem not in joined and "token=[REDACTED]" in joined
        assert redact_url_tokens("/ws/alerts?token=secret-jwt-123&lat=-6.2") == "/ws/alerts?token=[REDACTED]&lat=-6.2"
