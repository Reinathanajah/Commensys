from __future__ import annotations

import base64
from contextlib import nullcontext
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import struct
import threading
from typing import Any

from fastapi.testclient import TestClient
import pytest

from backend.app import config, main
from backend.app.media.incident_media import extract_photo_metadata
from backend.app.persistence.postgres.sql_contracts import _COLUMNS
from backend.app.persistence.postgres.state_ops import pg_commit_change, pg_load_state
from .conftest import auth_hdr, login, recv_until_bounded, start_mock_laya_server


def _minimal_jpeg(width: int = 1920, height: int = 1080) -> bytes:
    sof0 = b"\xff\xc0" + struct.pack(">HBHH", 11, 8, height, width) + (b"\x01\x11\x00" * 3)
    return b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00" + sof0 + b"\xff\xd9"


def _minimal_webp_vp8(width: int = 640, height: int = 360) -> bytes:
    frame = b"\x00\x00\x00\x9d\x01\x2a" + struct.pack("<HH", width, height) + (b"\x00" * 6)
    return b"RIFF" + struct.pack("<I", 12 + len(frame)) + b"WEBP" + b"VP8 " + struct.pack("<I", len(frame)) + frame


def test_extract_photo_metadata_jpeg_and_webp_headers() -> None:
    jpg, webp = _minimal_jpeg(1920, 1080), _minimal_webp_vp8(640, 360)
    assert extract_photo_metadata(jpg, "image/jpeg") == {"mime_type": "image/jpeg", "size_bytes": len(jpg), "width": 1920, "height": 1080}
    assert extract_photo_metadata(webp, "image/webp") == {"mime_type": "image/webp", "size_bytes": len(webp), "width": 640, "height": 360}


def test_preuploaded_media_url_pipeline_validation_and_range_streaming(isolated_env) -> None:
    jpg_b64 = base64.b64encode(_minimal_jpeg(1024, 768)).decode()
    ogg_b64 = base64.b64encode(b"OggS" + (b"\x00" * 40)).decode()
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        up_p = client.post("/api/media/upload", headers=auth_hdr(rep_token), json={"kind": "photo", "mime_type": "image/jpeg", "data_base64": jpg_b64})
        up_v = client.post("/api/media/upload", headers=auth_hdr(rep_token), json={"kind": "audio", "mime_type": "audio/ogg", "data_base64": ogg_b64})
        assert up_p.status_code == 201 and up_v.status_code == 201
        p_url, v_url = up_p.json()["url"], up_v.json()["url"]

        base_loc = {"latitude": -6.36, "longitude": 106.82, "location_source": "gps"}
        assert client.post("/api/sos", headers=auth_hdr(rep_token), json={**base_loc, "photo_url": "https://evil.example/a.jpg"}).status_code == 422
        assert client.post("/api/sos", headers=auth_hdr(rep_token), json={**base_loc, "photo_url": v_url}).status_code == 422
        assert client.post("/api/sos", headers=auth_hdr(rep_token), json={**base_loc, "voice_url": "/api/media/" + ("0" * 32)}).status_code == 422

        sos = client.post(
            "/api/sos",
            headers={**auth_hdr(rep_token), "Idempotency-Key": "preup-sos-1"},
            json={**base_loc, "photo_url": p_url, "voice_url": v_url, "voice_duration": "0:06"},
        )
        assert sos.status_code == 201
        body = sos.json()
        assert body["photo_url"] == p_url and body["voice_url"] == v_url
        assert body["photo_meta"]["width"] == 1024 and body["photo_meta"]["height"] == 768
        partial = client.get(v_url, headers={**auth_hdr(rep_token), "Range": "bytes=0-3"})
        assert partial.status_code == 206 and partial.content == b"OggS"
        assert partial.headers.get("cache-control") == "private, max-age=86400, immutable"
        assert partial.headers.get("x-content-type-options") == "nosniff"


def test_whisper_transcriptions_path_and_blob_recovery_feed_systemone(isolated_env, monkeypatch: pytest.MonkeyPatch) -> None:
    seen_stt_paths, seen_laya = [], []

    class _WhisperHandler(BaseHTTPRequestHandler):
        def do_POST(self) -> None:  # noqa: N802
            seen_stt_paths.append(self.path)
            n = int(self.headers.get("Content-Length") or "0")
            if n > 0:
                self.rfile.read(n)
            body = json.dumps({"text": "Kecelakaan motor di gerbang utara"}).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        def log_message(self, format: str, *args: Any) -> None: return

    srv_laya, laya_url = start_mock_laya_server(
        lambda _p, payload, _h: (seen_laya.append(payload) or 200, {"answers": {"category": {"choice": "accident", "confidence": 0.9, "rationale": "Audio menyebut kecelakaan motor."}}})
    )
    srv_stt = ThreadingHTTPServer(("127.0.0.1", 0), _WhisperHandler)
    threading.Thread(target=srv_stt.serve_forever, daemon=True).start()
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        monkeypatch.setenv("STT_BASE_URL", f"http://127.0.0.1:{srv_stt.server_address[1]}/v1/audio/transcriptions")
        config.get_settings.cache_clear()
        with TestClient(main.app) as client:
            rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
            admin_token, _ = login(client, "The-Chosen-One", "J0sh_j*l3K_G4nt3ng")
            up_v = client.post("/api/media/upload", headers=auth_hdr(rep_token), json={"kind": "audio", "mime_type": "audio/wav", "data_base64": base64.b64encode(b"RIFF\x24\x00\x00\x00WAVE").decode()})
            assert up_v.status_code == 201
            (config.get_settings().resolved_media_dir / f"{up_v.json()['media_id']}.wav").unlink(missing_ok=True)
            with client.websocket_connect(f"/ws/alerts?token={admin_token}") as admin_ws:
                _ = recv_until_bounded(admin_ws, "hello")
                res = client.post("/api/sos", headers=auth_hdr(rep_token), json={"latitude": -6.36, "longitude": 106.82, "location_source": "gps", "voice_url": up_v.json()["url"]})
                assert res.status_code == 201
                frame = recv_until_bounded(admin_ws, "incident.ai_updated", predicate=lambda f: f.get("id") == res.json()["id"])
                assert seen_stt_paths == ["/v1/audio/transcriptions"]
                assert "Kecelakaan motor" in str(frame.get("voice_transcript") or "")
                assert "TRANSKRIP_SUARA: Kecelakaan motor di gerbang utara" in seen_laya[0]["state"]
    finally:
        srv_stt.shutdown(); srv_stt.server_close()
        srv_laya.shutdown(); srv_laya.server_close()


def test_postgres_state_ops_roundtrips_media_and_transcript_extra_fields() -> None:
    incidents_db, extra_db = {}, {}

    class _FakeCursor:
        def __init__(self) -> None: self._rows: list[dict[str, Any]] = []
        def __enter__(self): return self
        def __exit__(self, *_a): return False
        def execute(self, sql: str, _p=None) -> None:
            if "FROM public.incidents" in sql and "extra_fields" in sql:
                self._rows = [{"id": k, "extra_fields": v} for k, v in extra_db.items()]
            elif "FROM public.incidents" in sql:
                self._rows = list(incidents_db.values())
            else:
                self._rows = []
        def fetchall(self): return list(self._rows)

    class _FakeConn:
        def transaction(self): return nullcontext()
        def cursor(self): return _FakeCursor()
        def execute(self, sql: str, params=None) -> None:
            if "INSERT INTO public.incidents" in sql and params is not None:
                row = dict(zip(_COLUMNS, params[: len(_COLUMNS)], strict=False))
                row["longitude"], row["latitude"] = params[-2], params[-1]
                incidents_db[str(row["id"])] = row
            elif "SET extra_fields =" in sql and params is not None:
                extra_db[str(params[1])] = str(params[0])

    conn = _FakeConn()
    ticket = {
        "id": "INC-PG-MEDIA-1", "title": "SOS", "description": "", "category": "sos", "severity": "critical",
        "accuracy_m": 5.0, "location_source": "gps", "reporter_ref": None, "urgency": "P1", "urgency_source": "sos",
        "status": "open", "accepted_by": None, "resolved_at": None, "ai_category": "fire", "ai_confidence": 0.9,
        "ai_suggested_urgency": "P1", "ai_urgency_conf": 0.85, "needs_review": False, "cluster_id": None,
        "created_at": "2026-11-15T00:00:00Z", "latitude": -6.36, "longitude": 106.82,
        "photo_url": "/api/media/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "photo_mime_type": "image/jpeg",
        "photo_meta": {"mime_type": "image/jpeg", "width": 1280, "height": 720, "size_bytes": 42000},
        "voice_url": "/api/media/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", "voice_mime_type": "audio/mp4",
        "voice_transcript": "Kebakaran dekat parkiran barat",
        "media_context_summary": "Transkripsi Suara: Kebakaran dekat parkiran barat",
    }
    pg_commit_change(conn, ticket["id"], ticket, {"incident_id": ticket["id"], "actor": "sys", "action": "create", "at": "2026-11-15T00:00:00Z"})
    restored = pg_load_state(conn)[0]["INC-PG-MEDIA-1"]
    assert restored["voice_transcript"] == "Kebakaran dekat parkiran barat"
    assert restored["photo_meta"]["width"] == 1280 and restored["voice_url"].endswith("b" * 32)


def test_private_stt_url_logs_missing_media_and_fallback_runs_cluster(monkeypatch, tmp_path, caplog) -> None:
    import asyncio
    import logging
    from backend.app.media import media_enrichment
    from backend.app.triage.enrich_runner import enrich_ticket

    caplog.set_level(logging.WARNING, logger="commencys.media_enrichment")
    missing = asyncio.run(
        media_enrichment._transcribe_via_stt(
            "/api/media/" + ("c" * 32),
            stt_url="http://10.88.0.2:9001",
            timeout_s=1.0,
            stt_api_key="stt-secret",
        )
    )
    assert missing is None
    assert "Blocked unsafe STT_BASE_URL" not in caplog.text
    assert any("Audio enrichment media read skipped" in r.message for r in caplog.records)

    store = {"INC-FALLBACK-CL": {"id": "INC-FALLBACK-CL", "title": "Api", "category": "fire", "status": "open", "triage_status": "pending", "_revision": 1}}
    clustered: list[str] = []

    async def _boom(_snapshot):
        raise RuntimeError("laya down")

    async def _commit(ticket, entry, **_kw):
        return None

    async def _cluster(probe, _neighbours, **_kw):
        clustered.append(probe["id"])
        return []

    class _Broadcaster:
        async def send(self, _frame):
            return None

    asyncio.run(
        enrich_ticket(
            "INC-FALLBACK-CL",
            store=store,
            commit_fn=_commit,
            record_fn=lambda e: e,
            broadcaster=_Broadcaster(),
            classify_fn=_boom,
            cluster_fn=_cluster,
        )
    )
    assert clustered == ["INC-FALLBACK-CL"]
    assert store["INC-FALLBACK-CL"]["triage_status"] == "fallback"
