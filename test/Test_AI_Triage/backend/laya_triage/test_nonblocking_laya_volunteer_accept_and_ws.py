from __future__ import annotations

import asyncio
import os
import threading
import time
from typing import Any

import httpx
import pytest
from fastapi.testclient import TestClient

from backend.app import config, main

from .conftest import (
    assert_systemone_request, auth_hdr, login, make_systemone_response, recv_until_bounded, start_mock_laya_server,
)


def test_nonblocking_sos_and_report_deliver_laya_response_to_admin_and_widget_ws(
    isolated_env, monkeypatch: pytest.MonkeyPatch
) -> None:
    timestamps: dict[str, float] = {}

    def _slow_laya(path: str, body: dict[str, Any], _hdrs: dict[str, str]):
        assert_systemone_request(path, body)
        timestamps["laya_started"] = time.perf_counter()
        time.sleep(0.2)
        timestamps["laya_finished"] = time.perf_counter()
        return 200, make_systemone_response(
            "medical",
            confidence=0.94,
            rationale="Laya mendeteksi kegawatdaruratan medis prioritas tinggi.",
            routing_model="laya-0.5-remote",
        )

    srv, laya_url = start_mock_laya_server(_slow_laya)
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        monkeypatch.setenv("LAYA_TIMEOUT_S", "4.0")
        config.get_settings.cache_clear()

        with TestClient(main.app) as client:
            rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
            vol_token, _ = login(client, "ahmad@commensys.local", "ahmadrelawan2026")
            admin_token, _ = login(
                client,
                "The-Chosen-One",
                os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"),
            )

            with (
                client.websocket_connect(f"/ws/alerts?token={admin_token}") as admin_ws,
                client.websocket_connect(f"/ws/alerts?token={vol_token}") as vol_ws,
            ):
                sos_resp = client.post(
                    "/api/sos",
                    headers=auth_hdr(rep_token),
                    json={
                        "latitude": -6.362,
                        "longitude": 106.824,
                        "location_source": "gps",
                        "description": "Pingsan di aula",
                    },
                )
                rep_resp = client.post(
                    "/api/incidents",
                    json={
                        "title": "Cedera jatuh di tangga",
                        "description": "Butuh tandu segera.",
                        "category": "medical",
                        "severity": "high",
                        "latitude": -6.363,
                        "longitude": 106.825,
                        "location_source": "gps",
                    },
                )
                assert sos_resp.status_code == 201
                assert rep_resp.status_code == 201
                sos_id = sos_resp.json()["id"]
                rep_id = rep_resp.json()["id"]
                assert sos_resp.json()["triage_status"] == "pending"
                assert rep_resp.json()["triage_status"] == "pending"

                for frame in (
                    recv_until_bounded(admin_ws, "incident.ai_updated", predicate=lambda f: f.get("id") == sos_id),
                    recv_until_bounded(admin_ws, "incident.ai_updated", predicate=lambda f: f.get("id") == rep_id),
                    recv_until_bounded(vol_ws, "incident.ai_updated", predicate=lambda f: f.get("id") == sos_id),
                    recv_until_bounded(vol_ws, "incident.ai_updated", predicate=lambda f: f.get("id") == rep_id),
                ):
                    assert frame["triage_status"] == "completed"
                    assert frame["ai_provider"] == "laya_private"
                    assert frame["ai_confidence"] == pytest.approx(0.94)
                    assert "kegawatdaruratan medis" in frame["ai_rationale"]
    finally:
        srv.shutdown()


def test_volunteer_can_accept_while_laya_pending_and_laya_still_lands_for_admin_and_widget(
    isolated_env, monkeypatch: pytest.MonkeyPatch
) -> None:
    gate = threading.Event()
    laya_called = threading.Event()
    frames: list[dict[str, Any]] = []
    orig_send = main._broadcaster.send

    async def _cap_send(frame: dict[str, Any]) -> int:
        frames.append(dict(frame))
        return await orig_send(frame)

    monkeypatch.setattr(main._broadcaster, "send", _cap_send)

    def _gated_laya(path: str, body: dict[str, Any], _hdrs: dict[str, str]):
        assert_systemone_request(path, body)
        laya_called.set()
        gate.wait(timeout=3.0)
        return 200, make_systemone_response(
            "fire",
            confidence=0.91,
            rationale="Potensi kebakaran panel listrik, bawa APAR CO2.",
            routing_model="laya-0.5-remote",
        )

    srv, laya_url = start_mock_laya_server(_gated_laya)
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        monkeypatch.setenv("LAYA_TIMEOUT_S", "4.0")
        config.get_settings.cache_clear()

        with TestClient(main.app) as client:
            rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
            vol_token, _ = login(client, "ahmad@commensys.local", "ahmadrelawan2026")

        async def _scenario() -> None:
            transport = httpx.ASGITransport(app=main.app)
            async with httpx.AsyncClient(transport=transport, base_url="http://test") as ac:
                gate.set()
                create_resp = await ac.post(
                    "/api/incidents",
                    headers=auth_hdr(rep_token),
                    json={
                        "title": "Percikan api ruang server",
                        "description": "Asap tipis dekat rak UPS.",
                        "category": "fire",
                        "severity": "high",
                        "latitude": -6.361,
                        "longitude": 106.822,
                        "location_source": "gps",
                    },
                )
                assert create_resp.status_code == 201
                tid = create_resp.json()["id"]

                # Simulate slow Laya still in flight while ticket triage_status == "pending".
                main._store[tid]["triage_status"] = "pending"
                main._store[tid]["ai_rationale"] = None
                main._store[tid]["laya_advice"] = None
                gate.clear()
                laya_called.clear()

                enrich_task = asyncio.create_task(main._enrich(tid))
                for _ in range(40):
                    if laya_called.is_set():
                        break
                    await asyncio.sleep(0.02)
                assert laya_called.is_set()

                # Volunteer accepts ticket BEFORE Laya finishes -> must succeed 200 OK!
                accept_resp = await ac.post(
                    f"/api/incidents/{tid}/accept",
                    headers=auth_hdr(vol_token),
                    json={"note": "Langsung meluncur sementara Laya menganalisis"},
                )
                assert accept_resp.status_code == 200
                assert accept_resp.json()["status"] == "accepted"
                assert accept_resp.json()["triage_status"] == "pending"

                # Laya finally returns -> MUST land on stored ticket AND emit incident.ai_updated!
                gate.set()
                await enrich_task

                stored = main._store[tid]
                assert stored["status"] == "accepted"
                assert stored["triage_status"] == "completed"
                assert "APAR CO2" in stored["ai_rationale"]

                ai_frames = [
                    f for f in frames if f.get("type") == "incident.ai_updated" and f.get("id") == tid
                ]
                assert len(ai_frames) >= 1
                latest = ai_frames[-1]
                assert latest["triage_status"] == "completed"
                assert latest["status"] == "accepted"
                assert "APAR CO2" in latest["ai_rationale"]

        asyncio.run(_scenario())
    finally:
        gate.set()
        srv.shutdown()
