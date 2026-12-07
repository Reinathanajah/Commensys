"""Part B cross-surface verification: /laya probe stripping, cold loaded=[], SQLite persistence."""

from __future__ import annotations

import asyncio
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import threading
from typing import Any

from backend.app import admin_control, config
from backend.app.persistence import health_probes
from backend.app.persistence.storage import SQLiteStateStore


class _DummyDb:
    def status(self):
        class _S:
            configured = False
            mode = "sqlite"
            detail = "local"
            ready = True
            last_error = None
        return _S()


def test_health_probes_strips_laya_suffix_and_cold_probe_reports_unloaded(
    tmp_path: Path, monkeypatch,
) -> None:
    seen_paths: list[str] = []

    class _HealthHandler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802
            seen_paths.append(self.path)
            if self.path == "/health":
                body = json.dumps({"status": "ok", "loaded": []}).encode("utf-8")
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

    srv = ThreadingHTTPServer(("127.0.0.1", 0), _HealthHandler)
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    base_with_laya = f"http://127.0.0.1:{srv.server_address[1]}/laya"
    try:
        health_probes.reset_probe_cache()
        monkeypatch.setenv("LAYA_BASE_URL", base_with_laya)
        config.get_settings.cache_clear()
        settings = config.get_settings()

        dep = asyncio.run(
            health_probes.collect_dependency_health(
                settings=settings,
                database=_DummyDb(),
                store_ready_fn=lambda: True,
                database_report_fn=lambda _s: {"status": "up", "detail": "sqlite"},
            )
        )
        assert dep["dependencies"]["laya"]["reachable"] is True
        assert seen_paths == ["/health"]

        probe = admin_control.admin_control.probe_laya(base_with_laya)
        assert probe["url"] == f"http://127.0.0.1:{srv.server_address[1]}"
        assert probe["reachable"] is True
        assert probe["loaded"] == []
        assert probe["model_loaded"] is False
        assert probe["cold"] is True
        assert "cold:" in probe["detail"]
    finally:
        srv.shutdown()
        srv.server_close()
        health_probes.reset_probe_cache()
        config.get_settings.cache_clear()


def test_sqlite_restart_preserves_voice_transcript_and_photo_meta(tmp_path: Path) -> None:
    db_path = tmp_path / "restart_check.db"
    store1 = SQLiteStateStore(db_path)
    ticket = {
        "id": "INC-PARTB-SQLITE-1",
        "title": "Kebocoran pipa",
        "description": "Air mengalir deras di lantai 2.",
        "category": "facility",
        "urgency": "P2",
        "status": "open",
        "triage_status": "completed",
        "voice_transcript": "Air mulai membanjiri tangga darurat",
        "media_context_summary": "Transkripsi Suara: Air mulai membanjiri tangga darurat",
        "photo_meta": {"mime": "image/jpeg", "width": 800, "height": 600, "bytes": 1234},
    }
    audit = {"incident_id": "INC-PARTB-SQLITE-1", "actor": "system", "action": "ai_enriched", "at": "2026-11-15T00:00:00Z"}
    store1.commit_change("INC-PARTB-SQLITE-1", ticket, audit)
    store1.close()

    store2 = SQLiteStateStore(db_path)
    incidents, _, _ = store2.load()
    store2.close()
    reloaded = incidents["INC-PARTB-SQLITE-1"]
    assert reloaded["voice_transcript"] == "Air mulai membanjiri tangga darurat"
    assert "membanjiri" in reloaded["media_context_summary"]
    assert reloaded["photo_meta"]["width"] == 800
