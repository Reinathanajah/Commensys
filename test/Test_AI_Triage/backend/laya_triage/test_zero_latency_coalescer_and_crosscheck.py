from __future__ import annotations

import asyncio
from pathlib import Path
from typing import Any

from fastapi.testclient import TestClient
import pytest

from backend.app import config, main
from backend.app.triage import ai_pipeline, laya_client, laya_transport
from backend.app.triage.laya_client import coalesced_laya_classify
from .conftest import auth_hdr, login, start_mock_laya_server


def test_coalescer_runs_single_idle_zero_delay_and_batches_concurrent_burst() -> None:
    async def _run() -> None:
        calls: list[tuple[str, int]] = []
        first_started = asyncio.Event()
        release_first = asyncio.Event()

        async def _single(ticket: dict[str, Any], *, is_sos: bool, settings=None):
            calls.append(("single", 1))
            if ticket["id"] == "INC-1":
                first_started.set()
                await release_first.wait()
            return {"ai_category": "fire", "ai_provider": "laya_private"}, "laya_private"

        async def _batch(tickets, *, settings=None):
            calls.append(("batch", len(tickets)))
            return [({"ai_category": "medical", "ai_provider": "laya_private"}, "laya_private") for _ in tickets]

        # 1. Idle call runs immediately with 0ms delay.
        t1 = asyncio.create_task(coalesced_laya_classify({"id": "INC-1"}, is_sos=False, single_fn=_single, batch_fn=_batch))
        await first_started.wait()
        # 2. Concurrent burst while INC-1 is in flight queues and drains via /batch.
        burst = [
            asyncio.create_task(coalesced_laya_classify({"id": f"INC-{i}"}, is_sos=False, single_fn=_single, batch_fn=_batch))
            for i in range(2, 5)
        ]
        await asyncio.sleep(0)
        release_first.set()
        r1 = await t1
        rb = await asyncio.gather(*burst)
        assert r1[0]["ai_category"] == "fire"
        assert all(item[0]["ai_category"] == "medical" for item in rb)
        assert calls == [("single", 1), ("batch", 3)]

    asyncio.run(_run())


def test_burst_incidents_coalesce_to_systemone_batch_and_sos_guard_blocks_custom_category(
    isolated_env, monkeypatch: pytest.MonkeyPatch
) -> None:
    hit_paths: list[str] = []

    def _mock_laya(path: str, body: dict[str, Any], _hdrs: dict[str, str]):
        hit_paths.append(path)
        if path == "/v1/systemone/batch":
            return 200, {"results": [{"answers": {"category": {"choice": "fire", "confidence": 0.9}}} for _ in body["states"]]}
        return 200, {"answers": {"category": {"choice": "fire", "confidence": 0.9}}}

    srv, laya_url = start_mock_laya_server(_mock_laya)
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        config.get_settings.cache_clear()

        async def _scenario() -> None:
            first_entered = asyncio.Event()
            orig_single = laya_client.try_laya_classify

            async def _slow_first(ticket, *, is_sos: bool, settings=None):
                if ticket.get("id") == "T-1":
                    first_entered.set()
                    await asyncio.sleep(0.05)
                return await orig_single(ticket, is_sos=is_sos, settings=settings)

            monkeypatch.setattr(laya_client, "try_laya_classify", _slow_first)
            t1 = asyncio.create_task(ai_pipeline.classify({"id": "T-1", "title": "Api 1", "description": "Asap", "category": "other", "urgency": "P3"}))
            await first_entered.wait()
            b1 = asyncio.create_task(ai_pipeline.classify({"id": "T-2", "title": "Api 2", "description": "Api besar", "category": "other", "urgency": "P3"}))
            b2 = asyncio.create_task(ai_pipeline.classify({"id": "T-3", "title": "SOS Medis", "description": "Darurat", "category": "medical", "urgency_source": "sos", "urgency": "P1"}))
            res_all = await asyncio.gather(t1, b1, b2)
            assert res_all[0]["ai_category"] == "fire"
            assert res_all[1]["ai_category"] == "fire"
            assert res_all[2]["ai_category"] is None and res_all[2]["urgency"] == "P1"
            await laya_transport.close_pooled_clients()

        asyncio.run(_scenario())
        assert "/v1/systemone" in hit_paths and "/v1/systemone/batch" in hit_paths
    finally:
        srv.shutdown(); srv.server_close()


def test_lifespan_closes_pooled_clients_cleanly_and_pure_shell_rename(isolated_env) -> None:
    root = Path(__file__).resolve().parents[4]
    assert not (root / "lib" / "shell" / "app_shell_studio_view.dart").exists()
    assert not (root / "lib" / "shell" / "app_shell_volunteer_view.dart").exists()
    assert (root / "lib" / "shell" / "app_shell_reporter_view.dart").is_file()
    with TestClient(main.app) as client:
        tok, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        assert client.get("/api/incidents", headers=auth_hdr(tok)).status_code == 200
