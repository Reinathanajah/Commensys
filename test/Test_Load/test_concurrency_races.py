"""Async L2–L3 concurrency & load invariants: idempotency, accept race, auth scrypt, ETag & singleflight."""

from __future__ import annotations

import asyncio
import base64
from pathlib import Path
import sys
import time

import httpx

from backend.app import main
from backend.app.routers.ops.routing_router import compute_telemetry_etag  # noqa: F401
from backend.app.routing.geocoder import fetch_region_boundary, reset_boundary_cache, set_boundary_transport_for_tests
from backend.app.workflow.tickets import MAX_EVENT_PARTICIPANTS
from test.Test_Load.conftest import login_bearer_headers, make_async_client, seed_verified_volunteer_accounts


def _sample_tiny_png_b64() -> str:
    # Valid PNG magic bytes padded cleanly > 75 KB to cross the middleware threadpool JSON threshold.
    raw = b"\x89PNG\r\n\x1a\n" + (b"\x00" * 58_000)
    return "data:image/png;base64," + base64.b64encode(raw).decode("ascii")


def test_50x_sos_idempotency_and_20x_accept_races() -> None:
    volunteers = seed_verified_volunteer_accounts(20, prefix="racevol")

    async def _run() -> None:
        async with make_async_client() as client:
            rep_h = await login_bearer_headers(client, "wahibjosh", "joshwahib")
            sos_body = {"category": "medical", "latitude": -6.3682, "longitude": 106.8224, "location_source": "gps", "severity": "critical"}
            sos_reqs = [client.post("/api/sos", headers={**rep_h, "Idempotency-Key": "load-sos-50x-key"}, json=sos_body) for _ in range(50)]
            sos_resps = await asyncio.gather(*sos_reqs)
            codes = [r.status_code for r in sos_resps]
            assert codes.count(201) == 1, codes
            assert codes.count(200) == 49, codes
            ids = {r.json()["id"] for r in sos_resps}
            assert len(ids) == 1 and len(main._store) == 1
            tid = next(iter(ids))
            assert sum(1 for r in sos_resps if r.headers.get("Idempotency-Replayed") == "true") == 49

            # Move ticket to broadcast so any verified volunteer can accept concurrently.
            adm_h = await login_bearer_headers(client, "The-Chosen-One", "J0sh_j*l3K_G4nt3ng")
            assert (await client.post(f"/api/incidents/{tid}/status", headers=adm_h, json={"status": "broadcast", "reason": "Race setup"})).status_code == 200

            # 1) Same volunteer fires 15x concurrent /accept -> exactly 1 wins (200) and 14 return 409.
            v0_h = await login_bearer_headers(client, volunteers[0][1], volunteers[0][2])
            same_actor = await asyncio.gather(*(client.post(f"/api/incidents/{tid}/accept", headers=v0_h, json={}) for _ in range(15)))
            assert [r.status_code for r in same_actor].count(200) == 1
            assert [r.status_code for r in same_actor].count(409) == 14

            # 2) Remaining 19 distinct volunteers race for the remaining 9 slots up to MAX_EVENT_PARTICIPANTS (10).
            vol_headers = await asyncio.gather(*(login_bearer_headers(client, u, p) for _, u, p in volunteers[1:]))
            distinct_race = await asyncio.gather(*(client.post(f"/api/incidents/{tid}/accept", headers=h, json={}) for h in vol_headers))
            race_codes = [r.status_code for r in distinct_race]
            assert race_codes.count(200) == MAX_EVENT_PARTICIPANTS - 1, race_codes
            assert race_codes.count(409) == len(volunteers) - MAX_EVENT_PARTICIPANTS, race_codes
            acc_ids = main._store[tid]["accepted_volunteer_ids"]
            assert len(acc_ids) == MAX_EVENT_PARTICIPANTS and len(set(acc_ids)) == MAX_EVENT_PARTICIPANTS

    asyncio.run(_run())


def test_auth_scrypt_large_json_health_responsiveness_and_incidents_etag() -> None:
    volunteers = seed_verified_volunteer_accounts(16, prefix="authburst")
    large_photo = _sample_tiny_png_b64()

    async def _run() -> None:
        async with make_async_client() as client:
            rep_h = await login_bearer_headers(client, "wahibjosh", "joshwahib")
            create_r = await client.post("/api/sos", headers={**rep_h, "Idempotency-Key": "etag-seed-1"}, json={"category": "fire", "latitude": -6.365, "longitude": 106.821, "location_source": "gps"})
            assert create_r.status_code == 201

            r1 = await client.get("/api/incidents?limit=10&offset=0", headers=rep_h)
            assert r1.status_code == 200 and r1.headers.get("ETag", "").startswith('W/"')
            assert len(r1.json()) <= 10 and int(r1.headers["X-Total-Count"]) >= 1
            r304 = await client.get("/api/incidents?limit=10&offset=0", headers={**rep_h, "If-None-Match": r1.headers["ETag"]})
            assert r304.status_code == 304 and r304.content == b""

            # Oversized streaming /api/media/upload-raw returns 413 cleanly.
            huge_raw = await client.post("/api/media/upload-raw?kind=photo&mime_type=image/png", headers={**rep_h, "Content-Type": "application/octet-stream"}, content=b"\x89PNG\r\n\x1a\n" + (b"\x00" * (5 * 1024 * 1024 + 64)))
            assert huge_raw.status_code == 413

            async def _timed_health() -> float:
                t0 = time.perf_counter()
                res = await client.get("/health")
                assert res.status_code == 200
                return time.perf_counter() - t0

            logins = [client.post("/api/auth/login", json={"username_or_email": u, "password": p}) for _, u, p in volunteers]
            big_posts = [client.post("/api/incidents", headers={**rep_h, "Idempotency-Key": f"big-json-{idx}"}, json={"title": f"Foto Besar {idx}", "description": "Validasi payload offload.", "category": "other", "latitude": -6.36, "longitude": 106.82, "location_source": "gps", "photo_data": large_photo, "photo_mime_type": "image/png"}) for idx in range(4)]
            health_checks = [_timed_health() for _ in range(10)]
            results = await asyncio.gather(*logins, *big_posts, *health_checks)
            login_resps = results[: len(volunteers)]
            assert all(r.status_code == 200 for r in login_resps)
            health_latencies = results[len(volunteers) + len(big_posts) :]
            budget_s = 0.65 if sys.gettrace() is not None else 0.25
            assert max(health_latencies) < budget_s, f"Event loop blocked under burst: {health_latencies}"

    asyncio.run(_run())


def test_geo_boundary_singleflight_and_negative_ttl_coalesces_storm() -> None:
    calls = 0

    def _handler(_request: httpx.Request) -> httpx.Response:
        nonlocal calls
        calls += 1
        return httpx.Response(404, json={"message": "not found"})

    reset_boundary_cache()
    set_boundary_transport_for_tests(httpx.MockTransport(_handler))
    try:
        async def _run() -> None:
            res1 = await asyncio.gather(*(fetch_region_boundary("32.76.01") for _ in range(25)))
            assert all(not item["has_polygon"] for item in res1)
            assert calls == 1
            res2 = await fetch_region_boundary("32.76.01")
            assert not res2["has_polygon"] and calls == 1
            await fetch_region_boundary("32.76.02")
            assert calls == 2

        asyncio.run(_run())
    finally:
        set_boundary_transport_for_tests(None)
        reset_boundary_cache()


def test_build_web_wasm_preview_cleans_temp_html_even_on_failure(tmp_path: Path, monkeypatch) -> None:
    from backend.scripts.preview import build_web_wasm_preview as mod

    fake_web, fake_build = tmp_path / "web", tmp_path / "build_web"
    fake_web.mkdir(); (fake_build / "canvaskit").mkdir(parents=True)
    (fake_build / "index.html").write_text("<html>stale</html>", encoding="utf-8")
    monkeypatch.setattr(mod, "WEB_DIR", fake_web)
    monkeypatch.setattr(mod, "BUILD_WEB_DIR", fake_build)
    monkeypatch.setattr(mod.shutil, "which", lambda name: "/fake/flutter" if name == "flutter" else None)

    def _boom(*_a, **_kw):
        assert (fake_web / "index.html").is_file()
        raise RuntimeError("simulated compile abort")

    monkeypatch.setattr(mod.subprocess, "run", _boom)
    try:
        mod.build_wasm_preview()
        raise AssertionError("Expected RuntimeError")
    except RuntimeError:
        pass
    assert not list(fake_web.rglob("*.html")) and not list(fake_build.rglob("*.html"))
