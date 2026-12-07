"""Dependency failover SLO tests: Redis fallback, Laya/OSRM outage tolerance, R2 degradation, X-Request-ID."""

from __future__ import annotations

import logging
import os
import time

from fastapi.testclient import TestClient
import pytest

from backend.app import config, main, media_service
from backend.app.cache import redis_client
from test.Test_Security_External.conftest import login_seed_user


def test_redis_fallback_keeps_health_200_and_reports_degraded_metrics(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("REDIS_URL", "redis://127.0.0.1:59999/0")
    monkeypatch.setenv("COMMENCYS_FORCE_MEMORY_REDIS", "0")
    config.get_settings.cache_clear()
    redis_client.reset_for_tests()
    try:
        redis_client.get("nonexistent:key:probe")
        assert redis_client.using_fallback is True
        with TestClient(main.app) as client:
            t0 = time.perf_counter()
            h = client.get("/health", headers={"X-Request-ID": "trace-slo-001"})
            assert h.status_code == 200 and h.json()["status"] == "ok"
            assert h.headers.get("X-Request-ID") == "trace-slo-001"
            assert (time.perf_counter() - t0) < 0.5

            deps = client.get("/health/dependencies").json()
            assert deps["dependencies"]["redis"]["using_fallback"] is True

            adm = login_seed_user(client, os.environ["SEED_ADMIN_DISPLAY_NAME"], os.environ["SEED_ADMIN_PASSWORD"])
            metrics = client.get("/metrics", headers={"Authorization": f"Bearer {adm['access_token']}"})
            assert metrics.status_code == 200
            assert "commencys_redis_fallback_active 1" in metrics.text
    finally:
        monkeypatch.delenv("REDIS_URL", raising=False)
        monkeypatch.setenv("COMMENCYS_FORCE_MEMORY_REDIS", "1")
        config.get_settings.cache_clear()
        redis_client.reset_for_tests()


def test_laya_and_osrm_outage_allows_sos_creation_and_flags_r2_write_failures(
    caplog, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("LAYA_BASE_URL", "http://127.0.0.1:59998")
    monkeypatch.setenv("OSRM_BASE_URL", "http://127.0.0.1:59997")
    config.get_settings.cache_clear()
    media_service.reset_media_blob_metrics()
    try:
        with TestClient(main.app) as client:
            with caplog.at_level(logging.INFO, logger="commencys.http.access"):
                sos = client.post(
                    "/api/incidents?token=secret-jwt-should-redact",
                    json={"title": "Outage Resilience Probe", "latitude": -6.364, "longitude": 106.828, "location_source": "gps"},
                )
            assert sos.status_code == 201
            assert sos.headers.get("X-Request-ID")
            assert "secret-jwt-should-redact" not in caplog.text
            assert "token=[REDACTED]" in caplog.text

            from backend.app.media import storage as media_storage

            media_storage._record_blob_failure("r2_put_TimeoutException")
            deps = client.get("/health/dependencies").json()
            assert deps["degraded"] is True
            assert deps["status"] == "degraded"
            metrics = client.get("/metrics").text
            assert "commencys_r2_write_failures_total 1" in metrics
    finally:
        media_service.reset_media_blob_metrics()
        monkeypatch.delenv("LAYA_BASE_URL", raising=False)
        monkeypatch.delenv("OSRM_BASE_URL", raising=False)
        config.get_settings.cache_clear()
