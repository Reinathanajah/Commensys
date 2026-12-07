"""Targeted verification tests for Integration 01 backend hardening fixes."""

from __future__ import annotations

import base64
import time
from pathlib import Path
from typing import Any

from fastapi.testclient import TestClient

from backend.app import config, main
from backend.app.media.storage import resolve_media_file
from backend.app.persistence import storage
from backend.app.security_guards import rate_limiter

from .conftest import login_token, recv_json_bounded


def _auth_headers(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}

_MINI_PNG_B64 = base64.b64encode(
    b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01"
    b"\x08\x02\x00\x00\x00\x90wS\xde\x00\x00\x00\x0cIDATx\x9cc```\x00\x00"
    b"\x00\x04\x00\x01\xf6\x178U\x00\x00\x00\x00IEND\xaeB`\x82"
).decode("ascii")


def test_registration_password_email_validation_and_rate_limits(isolated_env: Path) -> None:
    rate_limiter.reset()
    with TestClient(main.app) as client:
        bad_pw = client.post(
            "/api/auth/register",
            json={
                "username": "weakuser1",
                "phone": "+6281111111111",
                "email": "weakuser1@commensys.local",
                "password": "NoSymbolPassword9",
            },
        )
        assert bad_pw.status_code == 422

        bad_email = client.post(
            "/api/auth/register",
            json={
                "username": "weakuser2",
                "phone": "+6281111111112",
                "email": "not-an-email",
                "password": "StrongPassword9!",
            },
        )
        assert bad_email.status_code == 422

        rate_limiter.reset()
        for idx in range(20):
            r = client.post(
                "/api/auth/register",
                json={
                    "username": f"rluser{idx}",
                    "phone": f"+62812222222{idx:02d}",
                    "email": f"rluser{idx}@commensys.local",
                    "password": "StrongPassword9!",
                },
            )
            assert r.status_code == 201
        blocked = client.post(
            "/api/auth/register",
            json={
                "username": "rluser20",
                "phone": "+6281222222220",
                "email": "rluser20@commensys.local",
                "password": "StrongPassword9!",
            },
        )
        assert blocked.status_code == 429
    rate_limiter.reset()


def test_rule_c_single_active_broadcast_and_release_after_resolve(isolated_env: Path) -> None:
    rate_limiter.reset()
    with TestClient(main.app) as client:
        rep_token = login_token(client, "wahibjosh", "joshwahib")
        vol_token = login_token(client, "vol-ahmad", "ahmadrelawan2026")
        rep_hdr = _auth_headers(rep_token)
        vol_hdr = _auth_headers(vol_token)

        first = client.post(
            "/api/sos",
            headers=rep_hdr,
            json={"latitude": -6.364, "longitude": 106.828, "location_source": "gps"},
        )
        assert first.status_code == 201
        tid = first.json()["id"]

        second = client.post(
            "/api/incidents",
            headers=rep_hdr,
            json={
                "title": "Laporan Kedua Terkunci",
                "category": "fire",
                "latitude": -6.364,
                "longitude": 106.828,
                "location_source": "manual",
            },
        )
        assert second.status_code == 409

        assert client.post(f"/api/incidents/{tid}/accept", headers=vol_hdr).status_code == 200
        assert client.post(f"/api/incidents/{tid}/resolve", headers=vol_hdr).status_code == 200

        after_resolve = client.post(
            "/api/incidents",
            headers=rep_hdr,
            json={
                "title": "Laporan Baru Setelah Selesai",
                "category": "fire",
                "latitude": -6.364,
                "longitude": 106.828,
                "location_source": "manual",
            },
        )
        assert after_resolve.status_code == 201

        # Simulate orphan active_broadcast lock in Redis for a purged/missing ticket -> self-heals instead of 409 lockout
        from backend.app.cache import get_active_broadcast, redis_client

        rep_id = first.json()["reporter_ref"]
        tid2 = after_resolve.json()["id"]
        assert client.post(f"/api/incidents/{tid2}/accept", headers=vol_hdr).status_code == 200
        assert client.post(f"/api/incidents/{tid2}/resolve", headers=vol_hdr).status_code == 200
        redis_client.set(f"broadcast:active:user:{rep_id}", "INC-ORPHAN-404", ex=3600)
        assert get_active_broadcast(rep_id) == "INC-ORPHAN-404"
        healed = client.post(
            "/api/sos",
            headers=rep_hdr,
            json={"latitude": -6.364, "longitude": 106.828, "location_source": "gps"},
        )
        assert healed.status_code == 201
        assert get_active_broadcast(rep_id) == healed.json()["id"]


def test_media_db_hydration_rollback_ws_commit_order_and_idemp_expiry(
    isolated_env: Path, monkeypatch
) -> None:
    rate_limiter.reset()
    with TestClient(main.app) as client:
        rep_token = login_token(client, "wahibjosh", "joshwahib")
        vol_token = login_token(client, "vol-ahmad", "ahmadrelawan2026")

        with client.websocket_connect(f"/ws/alerts?token={vol_token}") as ws:
            assert recv_json_bounded(ws)["type"] == "hello"
            res = client.post(
                "/api/sos",
                headers={**_auth_headers(rep_token), "Idempotency-Key": "ttl-check-1"},
                json={
                    "latitude": -6.364,
                    "longitude": 106.828,
                    "location_source": "gps",
                    "photo_data": _MINI_PNG_B64,
                    "photo_mime_type": "image/png",
                },
            )
            assert res.status_code == 201
            sos = res.json()
            media_id = sos["photo_url"].rsplit("/", 1)[-1]

            frames: list[dict[str, Any]] = []
            for _ in range(5):
                frame = recv_json_bounded(ws)
                frames.append(frame)
                if frame.get("type") == "incident.broadcast":
                    # DB state must already be committed as broadcast when WS frame fires
                    fetched = client.get(f"/api/incidents/{sos['id']}").json()
                    assert fetched["status"] == "broadcast"
                    break
            assert any(f.get("type") == "incident.broadcast" for f in frames)

        # Unlink disk copy and confirm resolve_media_file hydrates from media_blobs table
        media_dir = config.get_settings().resolved_media_dir
        for item in media_dir.glob(f"{media_id}.*"):
            item.unlink()
        hydrated_path, mime = resolve_media_file(media_id, media_dir=media_dir)
        assert hydrated_path.is_file() and mime == "image/png"

        # Resolve ticket 1, expire idempotency entry, verify reuse creates fresh ticket
        assert client.post(f"/api/incidents/{sos['id']}/accept", headers=_auth_headers(vol_token)).status_code == 200
        assert client.post(f"/api/incidents/{sos['id']}/resolve", headers=_auth_headers(vol_token)).status_code == 200
        old_hash, old_tid, _ = main._sos_idempotency["ttl-check-1"]
        main._sos_idempotency["ttl-check-1"] = (old_hash, old_tid, time.time() - 10)
        reused = client.post(
            "/api/incidents",
            headers={**_auth_headers(rep_token), "Idempotency-Key": "ttl-check-1"},
            json={
                "title": "Baru Setelah TTL",
                "category": "fire",
                "latitude": -6.365,
                "longitude": 106.829,
                "location_source": "manual",
            },
        )
        assert reused.status_code == 201
        assert reused.json()["id"] != old_tid

        # 503 commit rollback deletes uploaded orphan photo file + DB blob
        def _fail_commit(*args, **kwargs):
            raise storage.StateStorageError("disk full")

        anon_before_files = set(media_dir.iterdir())
        monkeypatch.setattr(main._state_store, "commit_change", _fail_commit)
        failed = client.post(
            "/api/incidents",
            json={
                "title": "Rollback Media Test",
                "category": "fire",
                "latitude": -6.366,
                "longitude": 106.830,
                "location_source": "manual",
                "photo_data": _MINI_PNG_B64,
                "photo_mime_type": "image/png",
            },
        )
        assert failed.status_code == 503
        assert set(media_dir.iterdir()) == anon_before_files
