from __future__ import annotations
import os

import asyncio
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


def test_vs01_sos_immediate_ws_broadcast_over_slow_laya(
    isolated_env, monkeypatch: pytest.MonkeyPatch
) -> None:
    timestamps: dict[str, float] = {}
    frames_seen: list[dict[str, Any]] = []
    orig_send = main._broadcaster.send

    async def _recording_send(frame: dict[str, Any]) -> int:
        ftype = str(frame.get("type", ""))
        timestamps.setdefault(ftype, time.perf_counter())
        frames_seen.append(dict(frame))
        return await orig_send(frame)

    monkeypatch.setattr(main._broadcaster, "send", _recording_send)

    def _slow_laya(path: str, body: dict[str, Any], _hdrs: dict[str, str]):
        assert_systemone_request(path, body)
        timestamps["laya_started"] = time.perf_counter()
        time.sleep(0.25)
        timestamps["laya_finished"] = time.perf_counter()
        return 200, make_systemone_response(
            "fire",
            confidence=0.95,
            rationale="Laya mendeteksi indikasi kebakaran aktif.",
            routing_model="laya-0.5-private",
        )

    srv, laya_url = start_mock_laya_server(_slow_laya)
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        monkeypatch.setenv("LAYA_TIMEOUT_S", "4.0")
        monkeypatch.setenv("HITL_BLOCK_OFFER_WHILE_PENDING", "true")
        config.get_settings.cache_clear()

        with TestClient(main.app) as client:
            rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
            vol_token, _ = login(client, "ahmad@commensys.local", "ahmadrelawan2026")

            with client.websocket_connect(f"/ws/alerts?token={vol_token}") as vol_ws:
                hello = recv_until_bounded(vol_ws, "hello")
                assert hello["type"] == "hello"

                sos_resp = client.post(
                    "/api/sos",
                    headers={**auth_hdr(rep_token), "Idempotency-Key": "sos-e2e-laya-1"},
                    json={
                        "latitude": -6.362,
                        "longitude": 106.824,
                        "location_source": "gps",
                        "description": "Api besar di laboratorium!",
                    },
                )
                assert sos_resp.status_code == 201
                tid = sos_resp.json()["id"]

                # Real WS wire delivery verified with bounded timeout
                sos_frame = recv_until_bounded(
                    vol_ws, "incident.sos", predicate=lambda f: f.get("id") == tid
                )
                assert sos_frame["status"] == "acknowledged"
                assert "latitude" not in sos_frame and "longitude" not in sos_frame

                bcast_frame = recv_until_bounded(
                    vol_ws, "incident.broadcast", predicate=lambda f: f.get("id") == tid
                )
                assert bcast_frame["status"] == "broadcast"

                ai_frame = recv_until_bounded(
                    vol_ws, "incident.ai_updated", predicate=lambda f: f.get("id") == tid
                )
                assert ai_frame["triage_status"] == "completed"
                assert ai_frame["ai_provider"] == "laya_private"
                assert ai_frame["ai_model_version"] == "laya-systemone-v0.1"
                assert ai_frame["laya_advice"]["routing_model"] == "laya-0.5-private"
                assert "latitude" not in ai_frame and "longitude" not in ai_frame

                # Causal ordering: immediate broadcast fired BEFORE slow Laya completed
                assert timestamps["incident.sos"] < timestamps["incident.broadcast"]
                assert timestamps["incident.broadcast"] < timestamps["laya_finished"]
                assert timestamps["incident.ai_updated"] >= timestamps["laya_finished"]
    finally:
        srv.shutdown()


def test_vs01_hitl_blocking_gate_and_revision_guard_human_wins(
    isolated_env, monkeypatch: pytest.MonkeyPatch
) -> None:
    gate = threading.Event()
    laya_called = threading.Event()

    def _delayed_laya(path: str, body: dict[str, Any], _hdrs: dict[str, str]):
        assert_systemone_request(path, body)
        laya_called.set()
        gate.wait(timeout=3.0)
        return 200, make_systemone_response(
            "fire",
            confidence=0.91,
            rationale="Laya late result",
            routing_model="laya-0.5-private",
        )

    srv, laya_url = start_mock_laya_server(_delayed_laya)
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        monkeypatch.setenv("HITL_BLOCK_OFFER_WHILE_PENDING", "true")
        config.get_settings.cache_clear()

        with TestClient(main.app) as sync_client:
            rep_token, _ = login(sync_client, "wahibjosh@gmail.com", "joshwahib")
            admin_token, _ = login(sync_client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        async def _race_scenario() -> str:
            async with main.app.router.lifespan_context(main.app):
                async with httpx.AsyncClient(
                    transport=httpx.ASGITransport(app=main.app),
                    base_url="http://testserver",
                ) as ac:
                    # Allow initial creation fast by pre-setting gate
                    gate.set()
                    create_resp = await ac.post(
                        "/api/incidents",
                        headers=auth_hdr(rep_token),
                        json={
                            "title": "Gangguan listrik koridor B",
                            "description": "Kabel panas dan berbau.",
                            "category": "facility",
                            "severity": "medium",
                            "latitude": -6.361,
                            "longitude": 106.822,
                            "location_source": "gps",
                        },
                    )
                    assert create_resp.status_code == 201
                    tid = create_resp.json()["id"]

                    # Reset ticket to pending revision 0 to test HITL 409 lock + race cleanly
                    main._store[tid]["triage_status"] = "pending"
                    main._store[tid]["_revision"] = 0
                    gate.clear()
                    laya_called.clear()

                    blocked = await ac.post(
                        f"/api/incidents/{tid}/offer",
                        headers=auth_hdr(admin_token),
                        json={"volunteer_ref": "ahmad-relawan"},
                    )
                    assert blocked.status_code == 409
                    assert "HITL" in blocked.json()["detail"]
                    assert not main._store[tid].get("offers")

                    enrich_task = asyncio.create_task(main._enrich(tid))
                    for _ in range(50):
                        if laya_called.is_set():
                            break
                        await asyncio.sleep(0.02)
                    assert laya_called.is_set()

                    # Admin executes manual override before Laya responds
                    override = await ac.post(
                        f"/api/incidents/{tid}/correct",
                        headers=auth_hdr(admin_token),
                        json={
                            "ai_category": "security",
                            "urgency": "P2",
                            "reason": "Keputusan langsung posko",
                        },
                    )
                    assert override.status_code == 200
                    assert override.json()["triage_status"] == "reviewed"

                    # Release slow Laya response; revision guard must reject late overwrite
                    gate.set()
                    await enrich_task

                    ticket = main._store[tid]
                    assert ticket["ai_category"] == "security"
                    assert ticket["urgency"] == "P2"
                    assert ticket["urgency_source"] == "coordinator_corrected"
                    assert ticket["triage_status"] == "reviewed"

                    # Offer now passes HITL gate -> 200 OK (alias resolves to canonical user ID)
                    ahmad_user = main.auth_service.auth_service.find_user("ahmad-relawan")
                    assert ahmad_user is not None
                    offered = await ac.post(
                        f"/api/incidents/{tid}/offer",
                        headers=auth_hdr(admin_token),
                        json={"volunteer_ref": "ahmad-relawan", "note": "Cek panel"},
                    )
                    assert offered.status_code == 200
                    assert offered.json()["offered_to"] == ahmad_user["id"]
                    assert ahmad_user["id"] in offered.json()["offered_to_list"]
                    return tid

        tid = asyncio.run(_race_scenario())
        with TestClient(main.app) as sync_client:
            admin_token, _ = login(sync_client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
            audit_rows = sync_client.get(
                f"/api/audit?incident_id={tid}",
                headers=auth_hdr(admin_token),
            ).json()
            superseded = [
                row
                for row in audit_rows
                if row.get("action") == "ai_classify"
                and row.get("detail", {}).get("reason") == "superseded_by_concurrent_change"
            ]
            assert len(superseded) >= 1
    finally:
        gate.set()
        srv.shutdown()


def test_vs01_offer_allowed_when_hitl_block_disabled(
    isolated_env, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("HITL_BLOCK_OFFER_WHILE_PENDING", "false")
    config.get_settings.cache_clear()

    with TestClient(main.app) as client:
        rep_token, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        admin_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        created = client.post(
            "/api/incidents",
            headers=auth_hdr(rep_token),
            json={
                "title": "Lampu padam gedung C",
                "category": "facility",
                "latitude": -6.361,
                "longitude": 106.822,
                "location_source": "gps",
            },
        )
        tid = created.json()["id"]
        main._store[tid]["triage_status"] = "pending"

        ahmad_user = main.auth_service.auth_service.find_user("ahmad-relawan")
        assert ahmad_user is not None
        offered = client.post(
            f"/api/incidents/{tid}/offer",
            headers=auth_hdr(admin_token),
            json={"volunteer_ref": "ahmad-relawan"},
        )
        assert offered.status_code == 200
        assert offered.json()["offered_to"] == ahmad_user["id"]
        assert ahmad_user["id"] in offered.json()["offered_to_list"]
