"""Empirical verification for LAYA_MODEL_AND_ENDPOINT_SURFACE_AUDIT fixes."""

from __future__ import annotations

import asyncio
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import threading
from typing import Any

from fastapi.testclient import TestClient

from backend.app import config, main
from backend.app.triage import laya_client, laya_normalizer
from .conftest import auth_hdr, login, make_systemone_response, start_mock_laya_server


def test_runtime_canonicalizes_legacy_predict_and_batch_and_pins_checkpoint(
    isolated_env, monkeypatch,
) -> None:
    seen: list[tuple[str, dict[str, Any]]] = []

    def _handler(path: str, body: dict[str, Any], _hdrs: dict[str, str]):
        seen.append((path, body))
        if path == "/v1/systemone/batch":
            return 200, {
                "results": [make_systemone_response("fire", confidence=0.88, routing_model="laya-multilingual") for _ in body["states"]],
                "total_usage": {"input_tokens": 64, "output_tokens": 0},
            }
        return 200, make_systemone_response("fire", confidence=0.91, routing_model="laya-multilingual")

    srv, laya_url = start_mock_laya_server(_handler)
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        monkeypatch.setenv("LAYA_CLASSIFY_PATH", "/predict")
        monkeypatch.setenv("LAYA_BATCH_PATH", "/batch")
        monkeypatch.setenv("LAYA_CHECKPOINT", "convaiinnovations/laya-multilingual")
        config.get_settings.cache_clear()

        t1 = {"id": "INC-S1", "title": "Kebakaran rumah warga", "description": "Api besar", "category": "other", "urgency": "P3"}
        res1, reason1 = asyncio.run(laya_client.try_laya_classify(t1, is_sos=False))
        assert reason1 == "laya_private" and res1 is not None and res1["ai_category"] == "fire"

        t2 = {"id": "INC-B1", "title": "Api di ruko", "description": "Asap tebal", "category": "other", "urgency": "P3"}
        batch_res = asyncio.run(laya_client.try_laya_batch_classify([t2]))
        assert batch_res[0][1] == "laya_private" and batch_res[0][0] is not None
        assert [p for p, _ in seen] == ["/v1/systemone", "/v1/systemone/batch"]
        assert all(b.get("checkpoint") == "convaiinnovations/laya-multilingual" for _, b in seen)

        # Warmup skips dual-load when another checkpoint ("laya-v0.5") is already loaded in RAM
        warm = asyncio.run(laya_client.probe_and_warmup_laya())
        assert warm["ok"] is True and warm["checkpoint_conflict"] is True and warm["warmed"] is False
    finally:
        srv.shutdown()
        config.get_settings.cache_clear()


def test_502_cold_retry_hybrid_facility_rescue_urgency_p1_and_truncation(
    isolated_env, monkeypatch,
) -> None:
    attempts = {"count": 0}

    def _flaky_then_ok(path: str, body: dict[str, Any], _hdrs: dict[str, str]):
        attempts["count"] += 1
        if attempts["count"] == 1:
            return 502, {"detail": "Upstream worker restarting"}
        return 200, make_systemone_response("fire", confidence=0.82, rationale="Api aktif terlihat.")

    srv, laya_url = start_mock_laya_server(_flaky_then_ok)
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        config.get_settings.cache_clear()
        fire_t = {"id": "INC-F1", "title": "Kebakaran sekolah", "description": "Api menyala hebat", "category": "other", "urgency": "P3"}
        res, reason = asyncio.run(laya_client.try_laya_classify(fire_t, is_sos=False))
        assert attempts["count"] == 2 and reason == "laya_private" and res is not None
        assert res["ai_suggested_urgency"] == "P1" and res["needs_review"] is True
    finally:
        srv.shutdown()

    # Dead-label facility rescue + truncation telemetry propagation
    rescued = laya_normalizer.normalize_laya_response(
        {
            "answers": {"category": {"choice": "medical", "confidence": 0.4171, "probabilities": {"medical": 0.4171, "facility": 0.0586}, "rationale": "Gangguan akses"}},
            "usage": {"truncated": False, "state_tokens_dropped": 14, "truncated_questions": ["category"]},
        },
        {"title": "Pohon tumbang menutup jalan", "description": "Lampu jalan mati semua", "category": "other", "urgency": "P3"},
        is_sos=False,
    )
    assert rescued["ai_category"] == "facility"
    assert rescued["needs_review"] is True
    assert rescued["laya_advice"]["truncated"] is True
    assert rescued["laya_advice"]["state_tokens_dropped"] == 14
    assert rescued["laya_advice"]["truncated_questions"] == ["category"]
    assert "Konteks terpotong" in str(rescued["ai_rationale"])


def test_admin_probe_with_warmup_loads_cold_server(isolated_env, monkeypatch) -> None:
    state = {"loaded": []}

    class _ColdThenWarmHandler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802
            if self.path == "/health":
                body = json.dumps({"status": "ok", "loaded": state["loaded"]}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            self.send_response(404)
            self.end_headers()

        def do_POST(self) -> None:  # noqa: N802
            length = int(self.headers.get("Content-Length") or "0")
            _ = self.rfile.read(length) if length > 0 else b"{}"
            if self.path == "/v1/systemone":
                state["loaded"] = ["multilingual"]
                body = json.dumps(make_systemone_response("other", confidence=0.5)).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            self.send_response(404)
            self.end_headers()

        def log_message(self, format: str, *args: Any) -> None:
            return

    srv = ThreadingHTTPServer(("127.0.0.1", 0), _ColdThenWarmHandler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    laya_url = f"http://127.0.0.1:{srv.server_address[1]}"
    try:
        monkeypatch.setenv("LAYA_BASE_URL", laya_url)
        config.get_settings.cache_clear()
        with TestClient(main.app) as client:
            tok, _ = login(client, "The-Chosen-One", "J0sh_j*l3K_G4nt3ng")
            r = client.post("/api/admin/laya/probe", headers=auth_hdr(tok), json={"url": laya_url, "warmup": True})
            assert r.status_code == 200, r.text
            body = r.json()
            assert body["warmed"] is True and body["model_loaded"] is True and body["loaded"] == ["multilingual"]
    finally:
        srv.shutdown()
        config.get_settings.cache_clear()
