"""Public surface closure, /metrics auth boundary, and /health/dependencies non-disclosure tests."""

from __future__ import annotations

import os
from pathlib import Path

from fastapi.testclient import TestClient
import pytest

from backend.app import config, main
from test.Test_Security_External.conftest import login_seed_user


def test_public_host_blocks_docs_cad_html_and_root_in_production(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("APP_ENV", "production")
    monkeypatch.setenv("SERVE_DOCS_ON_PUBLIC", "false")
    monkeypatch.setenv("SERVE_PUBLIC_WEB", "false")
    monkeypatch.setenv("OTP_DEV_HINT_ENABLED", "false")
    monkeypatch.setenv("AUTH_JWT_SECRET", "prod-surface-test-jwt-secret-key-at-least-32-chars")
    monkeypatch.setenv("ADMIN_CREDENTIAL_SECRET", "prod-surface-test-admin-cred-secret-24ch")
    monkeypatch.setenv("TRUSTED_PROXIES", "127.0.0.1,::1")
    config.get_settings.cache_clear()
    try:
        prod_app = main.build_fastapi_app()
        with TestClient(prod_app) as client:
            pub = {"Host": "api.commensys.my.id"}
            for path in ("/", "/docs", "/redoc", "/openapi.json", "/admin", "/app.js", "/src/cad/cad_shell.js", "/index.html", "/styles.css"):
                assert client.get(path, headers=pub).status_code in {403, 404}, f"Public surface exposed: {path}"
            assert client.get("/metrics", headers=pub).status_code in {401, 403}
            assert client.get("/api/admin/metrics", headers=pub).status_code in {401, 403}
    finally:
        for k in ("APP_ENV", "SERVE_DOCS_ON_PUBLIC", "SERVE_PUBLIC_WEB", "OTP_DEV_HINT_ENABLED", "AUTH_JWT_SECRET", "ADMIN_CREDENTIAL_SECRET", "TRUSTED_PROXIES"):
            monkeypatch.delenv(k, raising=False)
        config.get_settings.cache_clear()


def test_health_dependencies_redacts_host_paths_and_internal_urls(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("LAYA_BASE_URL", "http://127.0.0.1:59997")
    monkeypatch.setenv("OSRM_BASE_URL", "http://127.0.0.1:59996")
    config.get_settings.cache_clear()
    try:
        with TestClient(main.app) as client:
            resp = client.get("/health/dependencies")
            assert resp.status_code == 200
            raw_text = resp.text
            payload = resp.json()
            media_info = payload["dependencies"]["media_service"]
            assert "path" not in media_info
            assert str(Path.home()) not in raw_text and "Commensys" not in raw_text
            assert "url" not in payload["dependencies"]["laya"]
            assert "url" not in payload["dependencies"]["osrm"]
            assert "59997" not in raw_text and "59996" not in raw_text
    finally:
        monkeypatch.delenv("LAYA_BASE_URL", raising=False)
        monkeypatch.delenv("OSRM_BASE_URL", raising=False)
        config.get_settings.cache_clear()


def test_metrics_requires_loopback_or_verified_admin() -> None:
    admin_id = os.environ["SEED_ADMIN_DISPLAY_NAME"]
    admin_pw = os.environ["SEED_ADMIN_PASSWORD"]
    rep_id = os.environ["SEED_REPORTER_USERNAME"]
    rep_pw = os.environ["SEED_REPORTER_PASSWORD"]
    with TestClient(main.app) as client:
        assert client.get("/metrics", headers={"X-Forwarded-For": "203.0.113.55"}).status_code == 401
        assert client.get("/metrics", headers={"Host": "api.commensys.my.id"}).status_code == 401
        rep = login_seed_user(client, rep_id, rep_pw)
        assert client.get("/metrics", headers={"Authorization": f"Bearer {rep['access_token']}"}).status_code == 403
        adm = login_seed_user(client, admin_id, admin_pw)
        ok = client.get("/metrics", headers={"Authorization": f"Bearer {adm['access_token']}", "Host": "api.commensys.my.id"})
        assert ok.status_code == 200
        assert "commencys_http_requests_total" in ok.text
