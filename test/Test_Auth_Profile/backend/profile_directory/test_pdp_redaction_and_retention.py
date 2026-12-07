"""Tests for Laya PII egress redactor, TomTom 4-decimal rounding, email log masking, and PDP retention sweeper."""

from __future__ import annotations

import asyncio
import logging
import time
from typing import Any

import httpx
import pytest

from backend.app import config, main
from backend.app.auth.email_mailer import EmailDeliveryError, notify_account_deleted_safe
from backend.app.persistence.storage import SQLiteStateStore
from backend.app.routing.tomtom_client import fetch_tomtom_route
from backend.app.security_guard.ephemeral_tokens import mask_email_for_log
from backend.app.triage.laya_systemone_schema import build_systemone_state
from backend.app.triage.pii_redactor import redact_pii_for_ai
from backend.app.workflow.retention_sweeper import run_pdp_retention_sweep


def test_pii_redactor_strips_nik_phone_email_account_and_preserves_emergency_context() -> None:
    raw = (
        "Kebakaran dekat Jl. Margonda, hubungi 0812-3456-7890 atau +62 811 2233 4455, "
        "email korban budi.santoso@gmail.com, NIK 3276012345678901, rek 1234-5678-9012-3456. "
        "Sudah hubungi 112 dan lantai 3 aman."
    )
    redacted = redact_pii_for_ai(raw)
    assert "0812-3456-7890" not in redacted
    assert "+62 811 2233 4455" not in redacted
    assert "budi.santoso@gmail.com" not in redacted
    assert "3276012345678901" not in redacted
    assert "1234-5678-9012-3456" not in redacted
    assert "[REDACTED_PHONE]" in redacted
    assert "[REDACTED_EMAIL]" in redacted
    assert "[REDACTED_NIK]" in redacted
    assert "[REDACTED_ACCOUNT]" in redacted
    assert "Kebakaran" in redacted
    assert "112" in redacted
    assert "lantai 3" in redacted


def test_build_systemone_state_redacts_pii_without_mutating_ticket() -> None:
    ticket = {
        "title": "Korban pingsan hubungi 081399887766",
        "description": "Email pelapor warga@example.org NIK 3171012345670001 butuh medis segera.",
        "voice_transcript": "Tolong telepon +6281299990000 sekarang",
        "category": "medical",
        "urgency": "P1",
        "location_name": "Depan gedung A",
    }
    state = build_systemone_state(ticket, is_sos=True)
    assert "081399887766" not in state
    assert "warga@example.org" not in state
    assert "3171012345670001" not in state
    assert "+6281299990000" not in state
    assert "[REDACTED_PHONE]" in state
    assert "[REDACTED_EMAIL]" in state
    assert "[REDACTED_NIK]" in state
    # Stored ticket dict remains untouched
    assert "081399887766" in ticket["title"]


def test_mask_email_for_log_and_mailer_warning_never_logs_raw_email(
    caplog: pytest.LogCaptureFixture, monkeypatch: pytest.MonkeyPatch
) -> None:
    assert mask_email_for_log("wahibjosh@gmail.com") == "w***@gmail.com"
    assert mask_email_for_log("invalid-email") == "[REDACTED_EMAIL]"

    def _boom(**_kwargs: Any) -> Any:
        raise EmailDeliveryError("simulated transport failure")

    monkeypatch.setattr("backend.app.auth.email_mailer.send_account_deleted_email", _boom)
    with caplog.at_level(logging.WARNING, logger="backend.app.auth.email_mailer"):
        res = notify_account_deleted_safe(
            recipient="rahasia.user@gmail.com",
            username="rahasia",
            deleted_by_admin=False,
        )
    assert res is None
    joined = " ".join(r.getMessage() for r in caplog.records)
    assert "rahasia.user@gmail.com" not in joined
    assert "r***@gmail.com" in joined


def test_tomtom_client_rounds_coordinates_to_four_decimals() -> None:
    captured_urls: list[str] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        captured_urls.append(str(request.url))
        return httpx.Response(
            200,
            json={
                "routes": [
                    {
                        "summary": {
                            "lengthInMeters": 1200,
                            "travelTimeInSeconds": 180,
                            "noTrafficTravelTimeInSeconds": 150,
                            "trafficDelayInSeconds": 30,
                        },
                        "legs": [{"points": [{"latitude": -6.364, "longitude": 106.828}]}],
                    }
                ]
            },
        )

    result = asyncio.run(
        fetch_tomtom_route(
            -6.3641234,
            106.8287654,
            -6.3709876,
            106.8354321,
            profile="driving",
            api_key="test-key-123456",
            transport=httpx.MockTransport(_handler),
        )
    )
    assert result is not None
    assert captured_urls
    assert "/-6.3641,106.8288:-6.3710,106.8354/json" in captured_urls[0]
    assert "-6.364123" not in captured_urls[0]


def test_pdp_retention_sweeper_prunes_ephemeral_records_and_preserves_active() -> None:
    store = main._state_store
    assert isinstance(store, SQLiteStateStore)
    now = time.time()
    conn = store._connect()
    with conn:
        # Expired + active call_signals
        conn.execute(
            "INSERT INTO call_signals (call_id, event_id, from_user_id, to_user_id, signal_type, media_type, payload_json, created_at_ms, expires_at) "
            "VALUES ('c-old', 'ev1', 'u1', 'u2', 'offer', 'voice', '{}', 1000, ?), "
            "('c-new', 'ev1', 'u1', 'u2', 'offer', 'voice', '{}', 2000, ?)",
            (int(now - 120), int(now + 300)),
        )
        # Expired + active call_locks
        conn.execute(
            "INSERT INTO call_locks (user_id, call_id, peer_user_id, event_id, media_type, expires_at) "
            "VALUES ('u-old', 'c-old', 'u2', 'ev1', 'voice', ?), ('u-new', 'c-new', 'u2', 'ev1', 'voice', ?)",
            (int(now - 60), int(now + 300)),
        )
        # Stale offline presence vs recent offline vs online presence
        conn.execute(
            "INSERT INTO user_presence (user_id, username, display_name, role, latitude, longitude, location_source, updated_at, updated_epoch, is_online) "
            "VALUES ('p-stale', 'p1', 'P1', 'volunteer', -6.36, 106.82, 'gps', '2026-01-01T00:00:00Z', ?, 0), "
            "('p-fresh-off', 'p2', 'P2', 'volunteer', -6.36, 106.82, 'gps', '2026-04-01T00:00:00Z', ?, 0), "
            "('p-online', 'p3', 'P3', 'volunteer', -6.36, 106.82, 'gps', '2026-01-01T00:00:00Z', ?, 1)",
            (now - 48 * 3600, now - 3600, now - 48 * 3600),
        )
        # Expired + active sos_idempotency
        conn.execute(
            "INSERT INTO sos_idempotency (key, request_hash, ticket_id, expires_at) VALUES ('k-old', 'h1', 't1', ?), ('k-new', 'h2', 't2', ?)",
            (now - 10, now + 600),
        )

    summary = run_pdp_retention_sweep(
        incidents=[],
        state_store=store,
        settings=config.get_settings(),
        audit_log=[],
        now_epoch=now,
    )
    assert summary["purged_call_signals"] == 1
    assert summary["purged_call_locks"] == 1
    assert summary["purged_stale_presence"] == 1
    assert summary["purged_sos_idempotency"] == 1
    # Existing media/audit GC keys preserved
    assert "scanned_tickets" in summary
    assert "archived_audit_logs" in summary

    # Active rows remain intact
    rem_presence = {r["user_id"] for r in store.load_presence()}
    assert rem_presence == {"p-fresh-off", "p-online"}
    assert store.get_call_lock("u-new") is not None
