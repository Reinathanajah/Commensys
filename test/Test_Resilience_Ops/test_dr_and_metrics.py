"""Prometheus metrics surface, Cloudflare/Nginx config & CI YAML checks."""

from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient
import yaml

from backend.app import main
from backend.app.runtime.observability import metrics_registry

_ROOT = Path(__file__).resolve().parents[2]


def test_prometheus_metrics_exposition_and_cardinality_normalization() -> None:
    metrics_registry.reset()
    with TestClient(main.app) as client:
        client.get("/api/incidents/inc-deadbeef12345678")
        metrics_registry.observe_laya_triage(0.18)
        metrics_registry.inc_ws_delivery_failed()
        resp = client.get("/metrics")
        assert resp.status_code == 200
        assert "text/plain" in resp.headers.get("content-type", "")
        text = resp.text
        for metric_name in (
            "commencys_http_requests_total",
            "commencys_http_request_duration_seconds_bucket",
            "commencys_ws_active_connections",
            "commencys_ws_deliveries_failed_total",
            "commencys_db_pool_in_use",
            "commencys_db_pool_waiting",
            "commencys_redis_fallback_active",
            "commencys_sweeper_pending_backlog",
            "commencys_r2_write_failures_total",
            "commencys_laya_triage_duration_seconds_bucket",
        ):
            assert metric_name in text
        assert "/api/incidents/{id}" in text
        assert "inc-deadbeef12345678" not in text


def test_nginx_redaction_and_ci_workflows_valid_yaml() -> None:
    nginx_conf = (_ROOT / "config" / "nginx" / "commensys.conf").read_text(encoding="utf-8")
    assert "$redacted_request_uri" in nginx_conf
    assert "location = /metrics" in nginx_conf and "deny all;" in nginx_conf

    for wf in ("security_audit.yml", "uptime_synthetic.yml"):
        parsed = yaml.safe_load((_ROOT / ".github" / "workflows" / wf).read_text(encoding="utf-8"))
        assert isinstance(parsed, dict) and parsed.get("jobs")
