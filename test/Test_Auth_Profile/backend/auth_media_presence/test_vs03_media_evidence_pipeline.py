from __future__ import annotations

import base64
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from .conftest import (
    b64,
    login_token,
    sample_jpeg_bytes,
    sample_m4a_bytes,
    sample_png_bytes,
    sample_wav_bytes,
    sample_webm_bytes,
    sample_webp_bytes,
)


def test_supported_photo_and_audio_formats_upload_and_serve_exact_bytes(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        token = login_token(client, "wahibjosh", "joshwahib")
        cases = [
            ("photo", "image/jpeg", sample_jpeg_bytes(), f"data:image/jpeg;base64,{b64(sample_jpeg_bytes())}"),
            ("photo", "image/png", sample_png_bytes(), b64(sample_png_bytes())),
            ("photo", "image/webp", sample_webp_bytes(), b64(sample_webp_bytes())),
            ("audio", "audio/wav", sample_wav_bytes(), b64(sample_wav_bytes())),
            ("audio", "audio/mp4", sample_m4a_bytes(), f"data:audio/m4a;base64,{b64(sample_m4a_bytes())}"),
            ("audio", "audio/webm", sample_webm_bytes(), b64(sample_webm_bytes())),
        ]
        for kind, expected_mime, raw, encoded in cases:
            up = client.post(
                "/api/media/upload",
                headers={"Authorization": f"Bearer {token}"},
                json={"kind": kind, "mime_type": expected_mime, "data_base64": encoded},
            )
            assert up.status_code == 201, up.text
            body = up.json()
            assert body["mime_type"] == expected_mime
            assert body["size_bytes"] == len(raw)

            assert client.get(body["url"]).status_code == 401
            fetched = client.get(body["url"], headers={"Authorization": f"Bearer {token}"})
            assert fetched.status_code == 200
            assert fetched.headers["content-type"].startswith(expected_mime)
            assert fetched.headers["x-content-type-options"] == "nosniff"
            assert fetched.content == raw
            assert client.get(f"{body['url']}?token={token}").status_code == 200


def test_audio_byte_range_streaming_supports_206_partial_content(isolated_env: Path) -> None:
    raw_wav = sample_wav_bytes()
    with TestClient(main.app) as client:
        token = login_token(client, "wahibjosh", "joshwahib")
        up = client.post(
            "/api/media/upload",
            headers={"Authorization": f"Bearer {token}"},
            json={"kind": "audio", "mime_type": "audio/wav", "data_base64": b64(raw_wav)},
        ).json()

        partial = client.get(up["url"], headers={"Authorization": f"Bearer {token}", "Range": "bytes=0-11"})
        assert partial.status_code == 206
        assert partial.headers["content-range"] == f"bytes 0-11/{len(raw_wav)}"
        assert partial.content == raw_wav[:12]


def test_media_security_rejects_polyglot_invalid_base64_oversized_and_traversal(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        token = login_token(client, "wahibjosh", "joshwahib")
        headers = {"Authorization": f"Bearer {token}"}

        assert client.post("/api/media/upload", json={"kind": "photo", "mime_type": "image/png", "data_base64": b64(sample_png_bytes())}).status_code == 401
        assert client.post("/api/media/upload", headers=headers, json={"kind": "photo", "mime_type": "image/png", "data_base64": b64(b"<html>bad</html>")}).status_code == 422
        assert client.post("/api/media/upload", headers=headers, json={"kind": "photo", "mime_type": "image/png", "data_base64": "not*valid*b64"}).status_code == 422
        assert client.post("/api/media/upload", headers=headers, json={"kind": "photo", "mime_type": "text/html", "data_base64": b64(b"hello")}).status_code == 422
        assert client.post("/api/media/upload", headers=headers, json={"kind": "photo", "mime_type": "image/png", "data_base64": "   "}).status_code == 422

        oversized_photo = base64.b64encode(b"\x89PNG\r\n\x1a\n" + b"0" * (5 * 1024 * 1024 + 8)).decode("ascii")
        assert client.post("/api/media/upload", headers=headers, json={"kind": "photo", "mime_type": "image/png", "data_base64": oversized_photo}).status_code == 413

        oversized_audio = base64.b64encode(b"RIFF\x24\x00\x00\x00WAVE" + b"0" * (10 * 1024 * 1024 + 8)).decode("ascii")
        assert client.post("/api/media/upload", headers=headers, json={"kind": "audio", "mime_type": "audio/wav", "data_base64": oversized_audio}).status_code == 413

        assert client.get("/api/media/../../etc/passwd").status_code == 404
        assert client.get("/api/media/00000000000000000000000000000000").status_code == 401
        assert client.get("/api/media/00000000000000000000000000000000", headers=headers).status_code == 404


def test_media_hot_cache_serves_redis_l2_and_etag_304(isolated_env: Path) -> None:
    from backend.app.cache.redis_client import redis_client
    from backend.app.config import get_settings
    from backend.app.media.hot_cache import clear_l1_media_cache_for_tests

    raw_wav = sample_wav_bytes()
    with TestClient(main.app) as client:
        token = login_token(client, "wahibjosh", "joshwahib")
        headers = {"Authorization": f"Bearer {token}"}
        up = client.post(
            "/api/media/upload",
            headers=headers,
            json={"kind": "audio", "mime_type": "audio/wav", "data_base64": b64(raw_wav)},
        )
        assert up.status_code == 201
        body = up.json()
        media_id = body["media_id"]

        # Verify hot key in Redis store, clear L1 RAM & remove disk file: L2 Redis serves exact bytes
        assert redis_client.get(f"media:hot:v1:{media_id}") is not None
        for disk_file in get_settings().resolved_media_dir.glob(f"{media_id}.*"):
            disk_file.unlink(missing_ok=True)
        clear_l1_media_cache_for_tests()

        l2_hit = client.get(body["url"], headers=headers)
        assert l2_hit.status_code == 200
        assert l2_hit.content == raw_wav
        etag = l2_hit.headers["etag"]
        assert l2_hit.headers["cache-control"] == "private, max-age=86400, immutable"

        not_modified = client.get(body["url"], headers={**headers, "If-None-Match": etag})
        assert not_modified.status_code == 304
        assert not_modified.headers["etag"] == etag

        # 304 never bypasses non-existent resource checks
        assert client.get("/api/media/00000000000000000000000000000000", headers={**headers, "If-None-Match": "*"}).status_code == 404


def test_parallel_inline_and_preuploaded_media_create_incident_fast(isolated_env: Path) -> None:
    jpg_b64 = b64(sample_jpeg_bytes())
    wav_b64 = b64(sample_wav_bytes())
    with TestClient(main.app) as client:
        token = login_token(client, "wahibjosh", "joshwahib")
        headers = {"Authorization": f"Bearer {token}"}
        up_p = client.post("/api/media/upload", headers=headers, json={"kind": "photo", "mime_type": "image/jpeg", "data_base64": jpg_b64})
        up_v = client.post("/api/media/upload", headers=headers, json={"kind": "audio", "mime_type": "audio/wav", "data_base64": wav_b64})
        assert up_p.status_code == 201 and up_v.status_code == 201

        fast = client.post(
            "/api/incidents",
            headers={**headers, "Idempotency-Key": "fast-preupload-1"},
            json={
                "title": "Preupload Cepat", "description": "Media siap pakai", "category": "fire",
                "latitude": -6.36, "longitude": 106.82, "location_source": "gps",
                "photo_url": up_p.json()["url"], "voice_url": up_v.json()["url"], "voice_duration": "00:05",
            },
        )
        assert fast.status_code == 201, fast.text
        assert fast.json()["photo_url"] == up_p.json()["url"]
        assert fast.json()["voice_url"] == up_v.json()["url"]
