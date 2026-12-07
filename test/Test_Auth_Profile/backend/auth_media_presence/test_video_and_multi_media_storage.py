from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from .conftest import b64, login_token, sample_jpeg_bytes, sample_png_bytes


def _sample_mp4_bytes() -> bytes:
    return b"\x00\x00\x00\x18ftypisom\x00\x00\x02\x00isomiso2mp41\x00\x00\x00\x18moov\x00\x00\x00\x10trak\x00\x00\x00\x08videavc1"


def _sample_webm_video_bytes() -> bytes:
    return b"\x1a\x45\xdf\xa3\x9f\x42\x86\x81\x01B\x82\x84webmV_VP9\x00\x00\x00\x00"


def test_media_config_exposes_five_files_and_ten_mb_budget(isolated_env: Path) -> None:
    with TestClient(main.app) as client:
        res = client.get("/api/media/config")
        assert res.status_code == 200, res.text
        cfg = res.json()
        assert cfg["max_files"] == 5
        assert cfg["max_total_bytes"] == 10 * 1024 * 1024
        assert cfg["max_video_bytes"] == 10 * 1024 * 1024
        assert cfg["retention_hours"] == 168
        assert cfg["storage_backend"] in {"auto", "local", "r2", "db", "local_db"}


def test_video_upload_json_and_raw_binary_range_streaming(isolated_env: Path) -> None:
    mp4 = _sample_mp4_bytes()
    webm = _sample_webm_video_bytes()
    with TestClient(main.app) as client:
        token = login_token(client, "wahibjosh", "joshwahib")
        headers = {"Authorization": f"Bearer {token}"}

        up_mp4 = client.post(
            "/api/media/upload",
            headers=headers,
            json={
                "kind": "video",
                "mime_type": "video/mp4",
                "file_name": "kejadian.mp4",
                "data_base64": b64(mp4),
                "duration_s": 12.5,
                "trim_start_s": 1.0,
                "trim_end_s": 8.0,
                "rotation_deg": 90,
            },
        )
        assert up_mp4.status_code == 201, up_mp4.text
        mp4_body = up_mp4.json()
        assert mp4_body["kind"] == "video"
        assert mp4_body["mime_type"] == "video/mp4"

        part = client.get(mp4_body["url"], headers={**headers, "Range": "bytes=0-15"})
        assert part.status_code == 206
        assert part.content == mp4[:16]

        up_raw = client.post(
            "/api/media/upload-raw?kind=video&mime_type=video/webm&file_name=cam.webm",
            headers={**headers, "Content-Type": "application/octet-stream"},
            content=webm,
        )
        assert up_raw.status_code == 201, up_raw.text
        raw_body = up_raw.json()
        assert raw_body["kind"] == "video"
        assert raw_body["mime_type"] == "video/webm"
        assert client.get(raw_body["url"], headers=headers).content == webm

        spoof = client.post(
            "/api/media/upload",
            headers=headers,
            json={"kind": "video", "mime_type": "video/mp4", "data_base64": b64(b"<html>fake video</html>")},
        )
        assert spoof.status_code == 422

        oversized = client.post(
            "/api/media/upload-raw?kind=video&mime_type=video/mp4",
            headers={**headers, "Content-Type": "application/octet-stream"},
            content=mp4 + (b"\x00" * (10 * 1024 * 1024)),
        )
        assert oversized.status_code == 413


def test_incident_enforces_five_files_and_ten_mb_and_purges_all_media_on_cancel(isolated_env: Path) -> None:
    png_b64 = b64(sample_png_bytes())
    jpg_b64 = b64(sample_jpeg_bytes())
    mp4_b64 = b64(_sample_mp4_bytes())
    with TestClient(main.app) as client:
        token = login_token(client, "wahibjosh", "joshwahib")
        headers = {"Authorization": f"Bearer {token}"}

        too_many = client.post(
            "/api/incidents",
            headers={**headers, "Idempotency-Key": "too-many-files-1"},
            json={
                "title": "Lebih 5 File", "description": "Test batas", "category": "other",
                "latitude": -6.36, "longitude": 106.82, "location_source": "gps",
                "media_items": [{"kind": "photo", "mime_type": "image/png", "data_base64": png_b64} for _ in range(6)],
            },
        )
        assert too_many.status_code == 422

        big_png_b64 = b64(sample_png_bytes() + (b"\x00" * (4 * 1024 * 1024)))
        big_photo = {"kind": "photo", "mime_type": "image/png", "data_base64": big_png_b64}
        over_budget = client.post(
            "/api/incidents",
            headers={**headers, "Idempotency-Key": "over-10mb-1"},
            json={
                "title": "Lebih 10 MB", "description": "Test kuota", "category": "other",
                "latitude": -6.36, "longitude": 106.82, "location_source": "gps",
                "media_items": [big_photo, big_photo, big_photo],
            },
        )
        assert over_budget.status_code == 413

        created = client.post(
            "/api/incidents",
            headers={**headers, "Idempotency-Key": "multi-media-ok-1"},
            json={
                "title": "Multi Media Sah", "description": "2 foto 1 video", "category": "facility",
                "latitude": -6.36, "longitude": 106.82, "location_source": "gps",
                "media_items": [
                    {"kind": "photo", "mime_type": "image/png", "file_name": "a.png", "data_base64": png_b64},
                    {"kind": "photo", "mime_type": "image/jpeg", "file_name": "b.jpg", "data_base64": jpg_b64},
                    {"kind": "video", "mime_type": "video/mp4", "file_name": "clip.mp4", "data_base64": mp4_b64, "duration_s": 5.0},
                ],
            },
        )
        assert created.status_code == 201, created.text
        inc = created.json()
        assert len(inc["media_items"]) == 3
        assert inc["video_url"]
        assert inc["photo_url"]

        media_urls = [m["url"] for m in inc["media_items"]]
        for u in media_urls:
            assert client.get(u, headers=headers).status_code == 200

        cancelled = client.post(f"/api/incidents/{inc['id']}/cancel", headers=headers, json={"note": "Batal test"})
        assert cancelled.status_code == 200
        for u in media_urls:
            assert client.get(u, headers=headers).status_code == 404
