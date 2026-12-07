from __future__ import annotations

import asyncio
from typing import Any

import pytest

from backend.app import admin_control, config
from backend.app.triage import ai_pipeline
from backend.app.triage import laya_client
from backend.app.triage import laya_normalizer
from backend.app.workflow.tickets import base_ticket

from .conftest import start_mock_laya_server


def _sample_ticket(
    *,
    ticket_id: str = "INC-UNIT-1",
    title: str = "Kebakaran dapur kantin",
    description: str = "Asap tebal keluar dari kompor.",
    category: str = "facility",
    severity: str = "low",
    urgency: str = "P3",
    urgency_source: str = "reporter",
) -> dict[str, Any]:
    return base_ticket(
        ticket_id=ticket_id,
        title=title,
        description=description,
        category=category,
        severity=severity,
        latitude=-6.362,
        longitude=106.824,
        location_source="gps",
        urgency=urgency,
        urgency_source=urgency_source,
    )


def test_laya_normalizer_rules_clamp_html_strip_and_non_downgrade() -> None:
    raw_ticket = _sample_ticket(urgency="P1", severity="critical")
    normalized = laya_normalizer.normalize_laya_response(
        {
            "ai_category": "unknown_category_xyz",
            "ai_confidence": 3.5,
            "ai_suggested_urgency": "P4",
            "ai_urgency_conf": -0.2,
            "ai_rationale": "<div><script>alert(1)</script>Bahaya   terdeteksi</div> " + ("x" * 700),
            "model_version": "laya-0.5-private",
        },
        raw_ticket,
        is_sos=False,
    )
    assert normalized["ai_category"] == "other"
    assert normalized["ai_confidence"] == 1.0
    assert normalized["ai_suggested_urgency"] == "P1"  # Never downgrades P1 -> P4
    assert normalized["ai_urgency_conf"] == 0.0
    assert normalized["needs_review"] is True
    assert "<" not in normalized["ai_rationale"] and ">" not in normalized["ai_rationale"]
    assert len(normalized["ai_rationale"]) <= 600
    assert normalized["ai_provider"] == "laya_private"
    assert normalized["triage_status"] == "completed"
    assert normalized["laya_advice"]["model_version"] == "laya-0.5-private"
    # Reporter raw fields stay untouched
    assert raw_ticket["title"] == "Kebakaran dapur kantin"
    assert raw_ticket["category"] == "facility"
    assert raw_ticket["severity"] == "critical"

    # Low confidence triggers needs_review=True even with valid category
    low_conf = laya_normalizer.normalize_laya_response(
        {
            "ai_category": "medical",
            "ai_confidence": 0.42,
            "ai_suggested_urgency": "P3",
            "ai_rationale": "Gejala ringan.",
        },
        _sample_ticket(urgency="P4", severity="low"),
        is_sos=False,
    )
    assert low_conf["ai_category"] == "medical"
    assert low_conf["ai_confidence"] == 0.42
    assert low_conf["ai_suggested_urgency"] == "P3"
    assert low_conf["needs_review"] is True


def test_laya_client_sends_auth_headers_and_handles_policy_toggle(
    isolated_env, monkeypatch: pytest.MonkeyPatch
) -> None:
    captured: list[dict[str, Any]] = []

    def _handler(path: str, body: dict[str, Any], hdrs: dict[str, str]):
        captured.append({"path": path, "body": body, "headers": hdrs})
        return 200, {
            "ai_category": "fire",
            "ai_confidence": 0.93,
            "ai_suggested_urgency": "P1",
            "ai_urgency_conf": 0.9,
            "ai_rationale": "Api terkonfirmasi oleh model Laya.",
            "model_version": "laya-0.4-private",
        }

    srv, laya_url = start_mock_laya_server(_handler)
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        monkeypatch.setenv("LAYA_API_KEY", "secret-laya-key-99")
        monkeypatch.setenv("LAYA_CLASSIFY_PATH", "/v1/systemone")
        config.get_settings.cache_clear()

        ticket = _sample_ticket()
        res, reason = asyncio.run(laya_client.try_laya_classify(ticket, is_sos=False))
        assert reason == "laya_private"
        assert res is not None and res["ai_category"] == "fire"
        assert len(captured) == 1
        assert captured[0]["path"] == "/v1/systemone"
        req_body = captured[0]["body"]
        assert isinstance(req_body.get("state"), str) and len(req_body["state"]) > 0
        cat_q = req_body["questions"]["category"]
        assert cat_q["type"] == "choice"
        assert set(cat_q["criteria"].keys()) == {"medical", "accident", "fire", "security", "facility", "other"}
        assert config.Settings.model_fields["laya_classify_path"].default == "/v1/systemone"
        assert config.Settings.model_fields["laya_batch_path"].default == "/v1/systemone/batch"
        assert captured[0]["headers"].get("authorization") == "Bearer secret-laya-key-99"
        assert captured[0]["headers"].get("x-api-key") == "secret-laya-key-99"

        # Verify SystemOne native answer shape, usage.truncated & margin < 0.15 escalation
        from backend.app.triage.laya_normalizer import normalize_laya_response
        from backend.app.triage.laya_systemone_schema import canonicalize_laya_base_url

        assert canonicalize_laya_base_url("https://vector-server.tail53166f.ts.net/laya/") == "https://vector-server.tail53166f.ts.net"
        sysone_parsed = normalize_laya_response(
            {
                "answers": {
                    "category": {
                        "choice": "medical",
                        "confidence": 0.62,
                        "probabilities": {"medical": 0.42, "accident": 0.35},
                    }
                },
                "usage": {"truncated": True},
            },
            _sample_ticket(),
            is_sos=False,
        )
        assert sysone_parsed["ai_category"] == "medical"
        assert sysone_parsed["ai_confidence"] == 0.62
        assert sysone_parsed["needs_review"] is True

        # Runtime AdminControl toggle laya_enabled=False skips network cleanly
        admin_control.admin_control.update_flows({"laya_enabled": False})

        res2, reason2 = asyncio.run(laya_client.try_laya_classify(ticket, is_sos=False))
        assert res2 is None
        assert reason2 == "laya_disabled"
        assert len(captured) == 1

        fallback_local = asyncio.run(ai_pipeline.classify(ticket))
        assert fallback_local["ai_provider"] == "local_heuristic"
        assert fallback_local["triage_status"] == "completed"
    finally:
        srv.shutdown()


def test_laya_client_ssrf_block_invalid_json_and_sos_guard(
    isolated_env, monkeypatch: pytest.MonkeyPatch
) -> None:
    # 1. SSRF private metadata / RFC1918 blocking triggers heuristic fallback
    monkeypatch.setenv("LAYA_BASE_URL", "http://169.254.169.254:80")
    config.get_settings.cache_clear()

    ticket = _sample_ticket(title="Pohon tumbang dekat jalan", description="Menutup akses.")
    classified = asyncio.run(ai_pipeline.classify(ticket))
    assert classified["ai_provider"] == "local_heuristic_fallback"
    assert classified["triage_status"] == "fallback"
    assert str(classified["laya_advice"]["fallback_reason"]).startswith("ssrf_blocked:")

    # 2. Invalid JSON from Laya triggers fallback cleanly without crash
    def _bad_json_handler(_path: str, _body: dict[str, Any], _hdrs: dict[str, str]):
        return 200, "not-valid-json{"

    srv, bad_url = start_mock_laya_server(_bad_json_handler)
    try:
        monkeypatch.setenv("LAYA_BASE_URL", bad_url)
        config.get_settings.cache_clear()
        res = asyncio.run(ai_pipeline.classify(ticket))
        assert res["ai_provider"] == "local_heuristic_fallback"
        assert res["triage_status"] == "fallback"
        assert str(res["laya_advice"]["fallback_reason"]).startswith("laya_error:")

        # 3. SOS ticket preserves ai_category=None, ai_suggested_urgency=P1, needs_review=True
        sos_ticket = _sample_ticket(
            ticket_id="INC-SOS-U1",
            title="Sinyal Darurat SOS",
            description="Butuh pertolongan segera.",
            category="sos",
            severity="critical",
            urgency="P1",
            urgency_source="sos_default",
        )
        sos_res = asyncio.run(ai_pipeline.classify(sos_ticket, is_sos=True))
        assert sos_res["ai_category"] is None
        assert sos_res["ai_suggested_urgency"] == "P1"
        assert sos_res["needs_review"] is True
    finally:
        srv.shutdown()
