from __future__ import annotations

import base64
import logging
from datetime import datetime, timedelta, timezone
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main, media_service
from backend.app.persistence.media_blob_store import pg_save_media_blob

_TINY_PNG_B64 = base64.b64encode(b"\x89PNG\r\n\x1a\n" + b"\x00" * 24).decode("ascii")


class _RaisingBlobStore:
    def save_media_blob(self, **_kw):
        raise RuntimeError("pg transient write failure")


class _ReturningFalseBlobStore:
    def save_media_blob(self, **_kw) -> bool:
        return False


def test_media_blob_write_failure_logs_and_records_telemetry(tmp_path: Path, caplog, monkeypatch) -> None:
    media_service.reset_media_blob_metrics()
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    from backend.app.config import get_settings

    get_settings.cache_clear()
    try:
        with caplog.at_level(logging.WARNING, logger="commencys.media.storage"):
            media_service.bind_media_blob_store(_RaisingBlobStore())
            saved_1 = media_service.save_base64_media(
                data_b64=_TINY_PNG_B64, mime_type="image/png", kind="photo", media_dir=tmp_path / "media"
            )
            assert saved_1.path.is_file()

            media_service.bind_media_blob_store(_ReturningFalseBlobStore())
            media_service.save_base64_media(
                data_b64=_TINY_PNG_B64, mime_type="image/png", kind="photo", media_dir=tmp_path / "media"
            )

        metrics = media_service.get_media_blob_metrics()
        assert metrics["write_failures"] == 2
        assert metrics["last_error"] == "save_media_blob_returned_false"
        assert any("DB mirror save failed" in rec.message for rec in caplog.records)
        assert any("DB mirror save returned False" in rec.message for rec in caplog.records)

        with TestClient(main.app) as client:
            health = client.get("/health/dependencies").json()
            assert health["dependencies"]["media_service"]["write_failures"] >= 2
    finally:
        media_service.bind_media_blob_store(main._state_store)
        media_service.reset_media_blob_metrics()


def test_pg_save_media_blob_logs_warning_and_returns_false_on_error(caplog) -> None:
    class _BrokenConn:
        def execute(self, sql: str, *_args):
            if sql.startswith("INSERT"):
                raise RuntimeError("disk full")

    with caplog.at_level(logging.WARNING, logger="commencys.persistence.media_blobs"):
        ok = pg_save_media_blob(
            _BrokenConn(), media_id="a" * 32, kind="photo", mime_type="image/png", data=b"\x89PNG"
        )
    assert ok is False
    assert any("PostgreSQL media_blobs write failed" in rec.message for rec in caplog.records)


def test_retention_gc_prunes_only_expired_terminal_media(tmp_path: Path) -> None:
    media_dir = tmp_path / "retention_media"
    media_service.bind_media_blob_store(main._state_store)
    expired = media_service.save_base64_media(data_b64=_TINY_PNG_B64, mime_type="image/png", kind="photo", media_dir=media_dir)
    fresh = media_service.save_base64_media(data_b64=_TINY_PNG_B64, mime_type="image/png", kind="photo", media_dir=media_dir)
    active = media_service.save_base64_media(data_b64=_TINY_PNG_B64, mime_type="image/png", kind="photo", media_dir=media_dir)
    shared = media_service.save_base64_media(data_b64=_TINY_PNG_B64, mime_type="image/png", kind="photo", media_dir=media_dir)

    now = datetime(2026, 11, 15, 12, 0, 0, tzinfo=timezone.utc)
    old_ts = (now - timedelta(hours=200)).isoformat()
    recent_ts = (now - timedelta(hours=2)).isoformat()

    incidents = [
        {"id": "inc-old", "status": "resolved", "resolved_at": old_ts, "photo_url": expired.url, "voice_url": shared.url},
        {"id": "inc-fresh", "status": "cancelled", "cancelled_at": recent_ts, "photo_url": fresh.url},
        {"id": "inc-active", "status": "broadcast", "created_at": old_ts, "photo_url": active.url, "voice_url": shared.url},
    ]

    summary = media_service.purge_expired_incident_media(
        incidents,
        media_dir=media_dir,
        blob_store=main._state_store,
        retention_hours=168.0,
        now_epoch=now.timestamp(),
    )
    assert summary["pruned_media"] == 1
    assert summary["deleted_files"] == 1
    assert summary["deleted_blobs"] == 1
    assert not expired.path.exists()
    assert fresh.path.is_file()
    assert active.path.is_file()
    assert shared.path.is_file()
    assert main._state_store.load_media_blob(expired.media_id) is None
    assert main._state_store.load_media_blob(shared.media_id) is not None
