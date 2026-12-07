"""Integration tests for Bagian 05 (7A): Parallel Laya Triage, HITL Blocking Gate & WS Frames."""

from __future__ import annotations
import os

import asyncio
import json
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

import httpx
import pytest
from fastapi.testclient import TestClient

from backend.app import admin_control, config, main


def _setup_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, **env_overrides: str) -> None:
    monkeypatch.setenv("STATE_BACKEND", "sqlite")
    monkeypatch.setenv("STATE_PATH", str(tmp_path / "state.sqlite3"))
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    monkeypatch.setenv("STRICT_ADMIN_AUTH", "false")
    for key, val in env_overrides.items():
        monkeypatch.setenv(key, val)
    config.get_settings.cache_clear()
    admin_control.admin_control.reset()


def _login(client: TestClient, username: str, password: str) -> str:
    resp = client.post(
        "/api/auth/login",
        json={"username_or_email": username, "password": password},
    )
    assert resp.status_code == 200, resp.text
    return resp.json()["access_token"]


def _start_mock_laya(
    handler_fn: Any,
) -> tuple[ThreadingHTTPServer, str]:
    class _Handler(BaseHTTPRequestHandler):
        def do_POST(self) -> None:  # noqa: N802
            length = int(self.headers.get("Content-Length") or "0")
            raw = self.rfile.read(length) if length > 0 else b"{}"
            req_body = json.loads(raw.decode("utf-8"))
            status_code, payload = handler_fn(self.path, req_body)
            encoded = json.dumps(payload).encode("utf-8")
            self.send_response(status_code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)

        def log_message(self, format: str, *args: Any) -> None:
            return

    server = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, f"http://127.0.0.1:{port}"


def test_laya_classification_validation_and_fallback(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    def _classify_handler(path: str, req_body: dict[str, Any]) -> tuple[int, dict[str, Any]]:
        assert path == "/v1/systemone"
        assert "questions" in req_body and "state" in req_body
        if "downgrade-check" in str(req_body.get("state") or "").lower():
            return 200, {
                "answers": {"category": {"choice": "alien_unrecognized", "confidence": 2.4, "rationale": "<b>Bahaya</b> terdeteksi"}},
                "routing": {"model": "laya-0.4-private"},
            }
        return 200, {
            "answers": {"category": {"choice": "fire", "confidence": 0.94, "rationale": "Ada asap tebal terdeteksi di area kantin."}},
            "routing": {"model": "laya-0.4-private"},
        }

    server, laya_url = _start_mock_laya(_classify_handler)
    try:
        _setup_env(tmp_path, monkeypatch, LAYA_BASE_URL=laya_url, LAYA_TIMEOUT_S="3.0")
        with TestClient(main.app) as client:
            rep_token = _login(client, "wahibjosh@gmail.com", "joshwahib")
            created = client.post(
                "/api/incidents",
                headers={"Authorization": f"Bearer {rep_token}"},
                json={
                    "title": "Kebakaran di Kantin FT",
                    "description": "Asap keluar dari dapur.",
                    "category": "facility",
                    "severity": "low",
                    "latitude": -6.362,
                    "longitude": 106.824,
                    "location_source": "gps",
                },
            )
            assert created.status_code == 201
            tid = created.json()["id"]
            stored = client.get(f"/api/incidents/{tid}").json()

            # Reporter raw fields are never mutated
            assert stored["title"] == "Kebakaran di Kantin FT"
            assert stored["category"] == "facility"
            assert stored["severity"] == "low"
            # Laya normalized fields populated
            assert stored["ai_category"] == "fire"
            assert stored["ai_confidence"] == 0.94
            assert stored["ai_provider"] == "laya_private"
            assert stored["ai_model_version"] == "laya-systemone-v0.1"
            assert stored["laya_advice"]["routing_model"] == "laya-0.4-private"
            assert stored["triage_status"] == "completed"
            assert stored["laya_advice"]["rationale"] == "Ada asap tebal terdeteksi di area kantin."

            # Unknown category -> "other" + needs_review=True; confidence clamped <= 1.0; P1 never downgraded
            sos_or_p1 = client.post(
                "/api/incidents",
                json={
                    "title": "downgrade-check p1",
                    "category": "security",
                    "severity": "critical",
                    "latitude": -6.36,
                    "longitude": 106.82,
                    "location_source": "gps",
                },
            )
            tid2 = sos_or_p1.json()["id"]
            stored2 = client.get(f"/api/incidents/{tid2}").json()
            assert stored2["ai_category"] == "other"
            assert stored2["ai_confidence"] == 1.0
            assert stored2["needs_review"] is True
            assert stored2["ai_rationale"] == "Bahaya terdeteksi"
    finally:
        server.shutdown()

    # Fallback on Laya HTTP 503
    err_server, err_url = _start_mock_laya(lambda _p, _b: (503, {"detail": "Model overloaded"}))
    try:
        (tmp_path / "err").mkdir(parents=True, exist_ok=True)
        _setup_env(tmp_path / "err", monkeypatch, LAYA_BASE_URL=err_url)
        main.configure_state_store(tmp_path / "err" / "state.sqlite3")
        with TestClient(main.app) as client:
            rep_token = _login(client, "wahibjosh@gmail.com", "joshwahib")
            res = client.post(
                "/api/incidents",
                headers={"Authorization": f"Bearer {rep_token}"},
                json={
                    "title": "Pipa air bocor di koridor",
                    "category": "facility",
                    "latitude": -6.361,
                    "longitude": 106.821,
                    "location_source": "gps",
                },
            )
            assert res.status_code == 201
            stored = client.get(f"/api/incidents/{res.json()['id']}").json()
            from backend.app.triage.laya_normalizer import format_display_rationale

            assert stored["triage_status"] == "fallback"
            assert stored["ai_provider"] == "local_heuristic_fallback"
            assert stored["ai_model_version"] == "heuristic-v2"
            assert "laya_error:http_503" in stored["laya_advice"]["fallback_reason"]
            assert stored["ai_rationale"].startswith("**Fallback Heuristik**:")
            assert "503" not in stored["ai_rationale"]
            assert "laya_error" not in stored["ai_rationale"]
            assert "(" not in stored["ai_rationale"]
            assert "503" not in stored["laya_advice"]["rationale"]
            assert (
                format_display_rationale(
                    "Fallback heuristik (laya_error:http_404): kecocokan kata kunci lokal mengarah ke kategori medical.",
                    is_fallback=True,
                )
                == "**Fallback Heuristik**: kecocokan kata kunci lokal mengarah ke kategori *medical*."
            )
    finally:
        err_server.shutdown()


def test_parallel_sos_hitl_blocking_gate_revision_guard_and_ws_frames(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    frames_seen: list[dict[str, Any]] = []
    orig_send = main._broadcaster.send

    async def _capture_send(frame: dict[str, Any]) -> int:
        frames_seen.append(dict(frame))
        return await orig_send(frame)

    monkeypatch.setattr(main._broadcaster, "send", _capture_send)

    def _slow_laya(path: str, req: dict[str, Any]) -> tuple[int, dict[str, Any]]:
        assert path == "/v1/systemone" and "questions" in req
        time.sleep(0.35)
        return 200, {
            "answers": {"category": {"choice": "fire", "confidence": 0.9, "rationale": "Slow Laya completed."}},
            "routing": {"model": "laya-0.4-private"},
        }

    server, laya_url = _start_mock_laya(_slow_laya)
    try:
        _setup_env(
            tmp_path,
            monkeypatch,
            LAYA_BASE_URL=laya_url,
            HITL_BLOCK_OFFER_WHILE_PENDING="true",
        )
        # Initialize store for asyncio runner
        with TestClient(main.app) as sync_client:
            rep_token = _login(sync_client, "wahibjosh@gmail.com", "joshwahib")
            admin_token = _login(sync_client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        async def _scenario() -> None:
            async with main.app.router.lifespan_context(main.app):
                t0 = time.perf_counter()
                async with httpx.AsyncClient(
                    transport=httpx.ASGITransport(app=main.app), base_url="http://testserver"
                ) as ac:
                    sos_resp = await ac.post(
                        "/api/sos",
                        headers={"Authorization": f"Bearer {rep_token}"},
                        json={"latitude": -6.363, "longitude": 106.827, "location_source": "gps"},
                    )
                elapsed = time.perf_counter() - t0
                assert sos_resp.status_code == 201
                sos_ticket = sos_resp.json()
                assert elapsed < 0.8
                assert sos_ticket["triage_status"] in {"completed", "pending"}

                # Reset ticket to pending to deterministically verify HITL gate + revision guard race
                tid = sos_ticket["id"]
                main._store[tid]["triage_status"] = "pending"
                main._store[tid]["_revision"] = 0

                async with httpx.AsyncClient(
                    transport=httpx.ASGITransport(app=main.app), base_url="http://testserver"
                ) as ac:
                    blocked = await ac.post(
                        f"/api/incidents/{tid}/offer",
                        headers={"Authorization": f"Bearer {admin_token}"},
                        json={"volunteer_ref": "ahmad-relawan"},
                    )
                    assert blocked.status_code == 409
                    assert "HITL" in blocked.json()["detail"]

                    # Kick off slow _enrich concurrently, then let admin override first
                    enrich_task = asyncio.create_task(main._enrich(tid))
                    await asyncio.sleep(0.05)

                    correct_resp = await ac.post(
                        f"/api/incidents/{tid}/correct",
                        headers={"Authorization": f"Bearer {admin_token}"},
                        json={"ai_category": "security", "urgency": "P2", "reason": "Verified by admin"},
                    )
                    assert correct_resp.status_code == 200
                    assert correct_resp.json()["triage_status"] == "reviewed"

                    await enrich_task
                    # Slow Laya must NOT overwrite admin human override!
                    after = main._store[tid]
                    assert after["ai_category"] == "security"
                    assert after["urgency"] == "P2"
                    assert after["urgency_source"] == "coordinator_corrected"
                    assert after["triage_status"] == "reviewed"

                    # Now that triage_status is reviewed (not pending), offer succeeds!
                    offered = await ac.post(
                        f"/api/incidents/{tid}/offer",
                        headers={"Authorization": f"Bearer {admin_token}"},
                        json={"volunteer_ref": "ahmad-relawan", "note": "Meluncur ke lokasi"},
                    )
                    assert offered.status_code == 200

                    # Urgency-only correct clears needs_review=False (F045-81) & retry-triage works
                    main._store[tid]["needs_review"] = True
                    urg_only = await ac.post(
                        f"/api/incidents/{tid}/correct",
                        headers={"Authorization": f"Bearer {admin_token}"},
                        json={"urgency": "P1", "reason": "Manual urgency confirmation"},
                    )
                    assert urg_only.status_code == 200
                    assert urg_only.json()["needs_review"] is False

                    retry_resp = await ac.post(
                        f"/api/incidents/{tid}/triage/retry",
                        headers={"Authorization": f"Bearer {admin_token}"},
                    )
                    assert retry_resp.status_code == 200
                    assert retry_resp.json()["triage_status"] in {"pending", "completed"}

                    # Simulate cluster & split WS broadcast
                    main._store[tid]["cluster_id"] = "CLS-TEST-01"
                    split_resp = await ac.post(
                        f"/api/incidents/{tid}/split",
                        headers={"Authorization": f"Bearer {admin_token}"},
                    )
                    assert split_resp.status_code == 200
                    assert split_resp.json()["cluster_id"] is None

        asyncio.run(_scenario())

        event_types = [f.get("type") for f in frames_seen]
        assert "incident.sos" in event_types
        assert "incident.ai_updated" in event_types
        assert "incident.corrected" in event_types
        assert "incident.offered" in event_types
        assert "incident.cluster_split" in event_types
        # Coordinate-free invariant on WS frames
        for frame in frames_seen:
            assert "latitude" not in frame
            assert "longitude" not in frame
    finally:
        server.shutdown()
