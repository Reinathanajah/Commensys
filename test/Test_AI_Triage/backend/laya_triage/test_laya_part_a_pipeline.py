from __future__ import annotations

import base64
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import struct
import threading
import time
from typing import Any

from fastapi.testclient import TestClient
import pytest

from backend.app import config, main
from backend.app.media.incident_media import extract_photo_metadata
from backend.app.persistence.postgres.extended_fields import extract_extra_fields, hydrate_extended_incident_defaults
from backend.app.triage import laya_normalizer
from backend.app.workflow.constants import request_hash
from .conftest import auth_hdr, login, recv_until_bounded, start_mock_laya_server


def _minimal_png(width: int = 1280, height: int = 720) -> bytes:
    ihdr = b"IHDR" + struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + struct.pack(">I", 13) + ihdr + b"\x00\x00\x00\x00" + b"\x00" * 32


def test_o1_media_request_hash_detects_middle_diff_and_stays_fast() -> None:
    head = "A" * 200
    tail = "B" * 200
    blob_a = head + ("X" * 1_000_000) + tail
    blob_b = head + ("X" * 499_990) + "DIFFERENT!" + ("X" * 500_000) + tail
    t0 = time.perf_counter()
    h_a = request_hash({"title": "SOS", "photo_data": blob_a, "voice_data": blob_a})
    h_b = request_hash({"title": "SOS", "photo_data": blob_b, "voice_data": blob_a})
    elapsed = time.perf_counter() - t0
    assert h_a != h_b
    assert elapsed < 0.05


def test_photo_metadata_cache_headers_and_postgres_ext_roundtrip(isolated_env) -> None:
    png_bytes = _minimal_png(640, 480)
    meta = extract_photo_metadata(png_bytes, "image/png")
    assert meta == {"mime_type": "image/png", "size_bytes": len(png_bytes), "width": 640, "height": 480}

    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        up = client.post(
            "/api/media/upload",
            headers=auth_hdr(rep_token),
            json={"kind": "photo", "mime_type": "image/png", "data_base64": base64.b64encode(png_bytes).decode()},
        )
        assert up.status_code == 201
        stream = client.get(up.json()["url"], headers=auth_hdr(rep_token))
        assert stream.status_code == 200
        assert stream.headers.get("cache-control") == "private, max-age=86400, immutable"
        assert stream.headers.get("x-content-type-options") == "nosniff"

    sample = {
        "voice_transcript": "Ada asap tebal",
        "photo_meta": meta,
        "media_context_summary": "Transkripsi Suara: Ada asap tebal",
    }
    extra = extract_extra_fields(sample)
    restored: dict[str, Any] = {"extra_fields": dict(extra)}
    hydrate_extended_incident_defaults(restored)
    assert restored["voice_transcript"] == "Ada asap tebal"
    assert restored["photo_meta"] == meta
    assert restored["media_context_summary"] == "Transkripsi Suara: Ada asap tebal"


def test_laya_normalizer_calibration_facility_guard_and_token_telemetry() -> None:
    norm = laya_normalizer.normalize_laya_response(
        {
            "answers": {
                "category": {
                    "choice": "medical",
                    "answer_confidence": 0.92,
                    "probabilities": {"medical": 0.45, "facility": 0.40, "other": 0.15},
                }
            },
            "usage": {"truncated": False, "state_tokens_dropped": 12},
            "routing": {"model": "english", "repo": "convaiinnovations/laya"},
        },
        {"title": "Gangguan gedung", "description": "Pipa bocor dan lift macet di lantai 2", "category": "other", "urgency": "P3"},
        is_sos=False,
    )
    assert norm["ai_category"] == "facility"
    assert norm["needs_review"] is True
    assert norm["ai_confidence"] < 0.92
    assert norm["laya_advice"]["truncated"] is True
    assert norm["laya_advice"]["state_tokens_dropped"] == 12
    assert norm["laya_advice"]["routing_model"] == "english"


def test_stt_and_voice_transcript_feed_systemone_and_batch_retry_emits_ws(
    isolated_env, monkeypatch: pytest.MonkeyPatch
) -> None:
    seen_systemone: list[dict[str, Any]] = []
    batch_calls: list[dict[str, Any]] = []

    def _mock_laya(path: str, body: dict[str, Any], _hdrs: dict[str, str]):
        if path == "/v1/systemone/batch":
            batch_calls.append(body)
            return 200, {
                "results": [
                    {
                        "answers": {
                            "category": {
                                "choice": "fire",
                                "confidence": 0.91,
                                "rationale": "Batch SystemOne mendeteksi kebakaran.",
                            }
                        }
                    }
                    for _ in body.get("states", [])
                ]
            }
        seen_systemone.append(body)
        return 200, {
            "answers": {
                "category": {
                    "choice": "fire",
                    "confidence": 0.94,
                    "rationale": "Laya membaca transkripsi suara kebakaran.",
                }
            }
        }

    stt_received_bytes: list[int] = []

    class _SttHandler(BaseHTTPRequestHandler):
        def do_POST(self) -> None:  # noqa: N802
            length = int(self.headers.get("Content-Length") or "0")
            raw = self.rfile.read(length) if length > 0 else b""
            stt_received_bytes.append(len(raw))
            body = b'{"transcript":"Ada api besar membakar gudang belakang"}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, format: str, *args: Any) -> None:
            return

    srv_laya, laya_url = start_mock_laya_server(_mock_laya)
    srv_stt = ThreadingHTTPServer(("127.0.0.1", 0), _SttHandler)
    threading.Thread(target=srv_stt.serve_forever, daemon=True).start()
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        monkeypatch.setenv("STT_BASE_URL", f"http://127.0.0.1:{srv_stt.server_address[1]}")
        config.get_settings.cache_clear()

        mp3_b64 = base64.b64encode(b"ID3" + (b"\x00" * 32)).decode()
        with TestClient(main.app) as client:
            rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
            admin_token, _ = login(client, "The-Chosen-One", "J0sh_j*l3K_G4nt3ng")
            with client.websocket_connect(f"/ws/alerts?token={admin_token}") as admin_ws:
                _ = recv_until_bounded(admin_ws, "hello")
                inc = client.post(
                    "/api/incidents",
                    headers=auth_hdr(rep_token),
                    json={
                        "title": "Darurat lokasi",
                        "description": "",
                        "category": "other",
                        "severity": "medium",
                        "latitude": -6.362,
                        "longitude": 106.824,
                        "location_source": "gps",
                        "voice_data": mp3_b64,
                        "voice_mime_type": "audio/mpeg",
                        "voice_duration": "0:09",
                    },
                )
                assert inc.status_code == 201
                tid = inc.json()["id"]
                ai_frame = recv_until_bounded(admin_ws, "incident.ai_updated", predicate=lambda f: f.get("id") == tid)
                assert stt_received_bytes and stt_received_bytes[0] > 30
                assert ai_frame["ai_category"] == "fire"
                assert "membakar gudang" in str(ai_frame.get("voice_transcript") or "")
                assert len(seen_systemone) == 1
                assert "TRANSKRIP_SUARA: Ada api besar membakar gudang belakang" in seen_systemone[0]["state"]

                main._store[tid]["triage_status"] = "fallback"
                retry = client.post(
                    "/api/triage/retry-batch",
                    headers=auth_hdr(admin_token),
                    json={"incident_ids": [tid]},
                )
                assert retry.status_code == 200
                assert tid in retry.json()["updated_ids"]
                assert len(batch_calls) == 1
                batch_frame = recv_until_bounded(admin_ws, "incident.ai_updated", predicate=lambda f: f.get("id") == tid)
                assert batch_frame["triage_status"] == "completed"
    finally:
        srv_laya.shutdown()
        srv_stt.shutdown()
