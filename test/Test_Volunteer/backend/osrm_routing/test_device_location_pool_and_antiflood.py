"""Integration tests for multi-device location pool, anti-flood shields, ETag 304, and event binding."""

from __future__ import annotations

import os
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main, presence_service, security_guards
from .conftest import auth_hdr, login, recv_until_bounded


def test_multi_device_pool_arbitration_auto_event_bind_and_arrival_ws(isolated_env: Path) -> None:
    security_guards.rate_limiter.reset()
    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh", "joshwahib")
        vol_token, vol_id = login(client, "vol-ahmad", "ahmadrelawan2026")
        with client.websocket_connect(f"/ws/alerts?token={rep_token}") as rep_ws:
            tid = client.post(
                "/api/sos",
                headers=auth_hdr(rep_token),
                json={"category": "fire", "description": "Api bengkel", "latitude": -6.3650, "longitude": 106.8270, "location_source": "gps"},
            ).json()["id"]
            assert client.post(f"/api/incidents/{tid}/accept", headers=auth_hdr(vol_token)).status_code == 200

            # 1. Active HP pushes GPS approaching event WITHOUT specifying incident_id -> auto-bound!
            hp_res = client.post(
                "/api/presence/location",
                headers=auth_hdr(vol_token),
                json={
                    "latitude": -6.3642, "longitude": 106.8265, "location_source": "gps",
                    "accuracy_m": 6.5, "speed_mps": 5.0, "client_surface": "flutter_app",
                    "device_id": "dev-hp-android", "device_platform": "android",
                },
            )
            assert hp_res.status_code == 200
            hp_body = hp_res.json()
            assert hp_body["incident_id"] == tid
            assert hp_body["tracking_advice"]["tracking_mode"] == "active_approach"
            assert hp_body["next_poll_after_s"] == 4

            # 2. Stationary indoor Laptop overwrites attempt -> filtered out cleanly in favor of active HP GPS
            presence_service.presence_service._last_broadcast_epoch.clear()
            lap_res = client.post(
                "/api/presence/location",
                headers=auth_hdr(vol_token),
                json={
                    "latitude": -6.2000, "longitude": 106.8000, "location_source": "network",
                    "accuracy_m": 780.0, "speed_mps": 0.0, "client_surface": "volunteer_web",
                    "device_id": "dev-laptop-web", "device_platform": "macos",
                },
            )
            assert lap_res.status_code == 200
            assert lap_res.json()["active_device_id"] == "dev-hp-android"
            assert lap_res.json()["pooled_device_count"] == 2

            track = client.get(f"/api/incidents/{tid}/responder-location", headers=auth_hdr(rep_token))
            assert track.status_code == 200
            track_body = track.json()
            assert track_body["device_id"] == "dev-hp-android"
            assert track_body["pooled_device_count"] == 2
            assert abs(track_body["latitude"] - (-6.3642)) < 0.0001
            etag = track.headers.get("etag")
            assert etag

            # Subsequent identical poll with If-None-Match returns 304 Not Modified without hitting OSRM
            cached_304 = client.get(f"/api/incidents/{tid}/responder-location", headers={**auth_hdr(rep_token), "If-None-Match": etag})
            assert cached_304.status_code == 304

            # 3. Close HP & switch active movement to iPad -> iPad takes over smoothly and triggers arrival WS
            assert client.post(
                "/api/presence/offline",
                headers=auth_hdr(vol_token),
                json={"client_surface": "flutter_app", "device_id": "dev-hp-android"},
            ).status_code == 200
            presence_service.presence_service._last_broadcast_epoch.clear()
            ipad_res = client.post(
                "/api/presence/location",
                headers=auth_hdr(vol_token),
                json={
                    "latitude": -6.3650, "longitude": 106.8270, "location_source": "gps",
                    "accuracy_m": 5.0, "speed_mps": 1.2, "client_surface": "flutter_app",
                    "device_id": "dev-ipad-pro", "device_platform": "ios",
                },
            )
            assert ipad_res.status_code == 200
            assert ipad_res.json()["active_device_id"] == "dev-ipad-pro"
            assert ipad_res.json()["tracking_advice"]["arrived"] is True
            assert ipad_res.json()["tracking_advice"]["tracking_mode"] == "arrived"

            arr_ws = recv_until_bounded(rep_ws, "incident.responder_arrived", predicate=lambda f: f.get("incident_id") == tid)
            assert arr_ws["volunteer_id"] == vol_id
            assert "latitude" not in arr_ws

            # 4. Resolve releases device event lease cleanly -> next poll reverts to idle
            assert client.post(f"/api/incidents/{tid}/resolve", headers=auth_hdr(vol_token)).status_code == 200
            after_resolve = client.post(
                "/api/presence/location",
                headers=auth_hdr(vol_token),
                json={"latitude": -6.3660, "longitude": 106.8280, "location_source": "gps", "device_id": "dev-ipad-pro"},
            ).json()
            assert after_resolve["incident_id"] is None
            assert after_resolve["tracking_advice"]["tracking_mode"] == "idle"
            assert after_resolve["next_poll_after_s"] == 25


def test_location_pool_antiflood_coalescing_and_429_rate_limit(isolated_env: Path) -> None:
    security_guards.rate_limiter.reset()
    with TestClient(main.app) as client:
        vol_token, _ = login(client, "vol-ahmad", "ahmadrelawan2026")
        r1 = client.post(
            "/api/presence/location",
            headers=auth_hdr(vol_token),
            json={"latitude": -6.360000, "longitude": 106.820000, "location_source": "gps", "accuracy_m": 10.0, "device_id": "dev-flood-1"},
        )
        assert r1.status_code == 200 and r1.json()["deduplicated"] is False

        # Rapid stationary jitter < 4m within 2.5s -> coalesced cleanly without failing client
        r2 = client.post(
            "/api/presence/location",
            headers=auth_hdr(vol_token),
            json={"latitude": -6.360005, "longitude": 106.820005, "location_source": "gps", "accuracy_m": 10.0, "device_id": "dev-flood-1"},
        )
        assert r2.status_code == 200
        assert r2.json()["deduplicated"] is True
        assert r2.json()["skipped_reason"] == "stationary_cooldown"

        # Flooding past 30 requests / 10s window trips HTTP 429 Too Many Requests with Retry-After
        hit_429 = None
        for _ in range(32):
            resp = client.post(
                "/api/presence/location",
                headers=auth_hdr(vol_token),
                json={"latitude": -6.360005, "longitude": 106.820005, "location_source": "gps", "accuracy_m": 10.0, "device_id": "dev-flood-1"},
            )
            if resp.status_code == 429:
                hit_429 = resp
                break
        assert hit_429 is not None
        assert int(hit_429.headers.get("retry-after", "0")) >= 1
