from __future__ import annotations

import time

from fastapi.testclient import TestClient
import pytest

from backend.app import config, main

from .conftest import start_ephemeral_probe_server


def test_health_and_dependencies_unconfigured_reachable_degraded_and_ssrf_blocked(
    isolated_env, monkeypatch: pytest.MonkeyPatch
) -> None:
    with TestClient(main.app) as client:
        assert client.get("/health").json() == {"status": "ok", "service": "commencys-mvp"}
        db_health = client.get("/health/database")
        assert db_health.status_code == 200
        assert db_health.json()["storage_backend"] == "sqlite"

        deps = client.get("/health/dependencies")
        assert deps.status_code == 200
        body = deps.json()
        assert body["status"] == "ok" and body["degraded"] is False
        assert body["dependencies"]["storage"]["reachable"] is True
        assert body["dependencies"]["media_service"]["writable"] is True
        assert body["dependencies"]["osrm"]["configured"] is False

    srv, url = start_ephemeral_probe_server(lambda _p: (200, {"code": "Ok"}))
    try:
        monkeypatch.setenv("OSRM_BASE_URL", url)
        monkeypatch.setenv("LAYA_BASE_URL", "http://169.254.169.254")
        config.get_settings.cache_clear()

        with TestClient(main.app) as client:
            t0 = time.perf_counter()
            resp = client.get("/api/health/dependencies")
            elapsed = time.perf_counter() - t0
            assert resp.status_code == 200
            assert elapsed < 3.0, f"/api/health/dependencies took too long: {elapsed:.2f}s"

            data = resp.json()
            assert data["degraded"] is True
            assert data["status"] == "degraded"
            d = data["dependencies"]
            assert d["osrm"]["reachable"] is True and d["osrm"]["latency_ms"] is not None
            assert d["laya"]["reachable"] is False
            assert str(d["laya"]["detail"]).startswith("blocked:")
            assert "keycloak" not in d and "mailpit" not in d
    finally:
        srv.shutdown()
        config.get_settings.cache_clear()
