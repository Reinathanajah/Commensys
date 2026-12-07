"""Runtime production surface gating and single-ticket store refresh regression tests."""

from __future__ import annotations

import asyncio
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.config import get_settings
from backend.app.persistence.postgres.state_ops import pg_load_ticket
from backend.app.persistence.storage import SQLiteStateStore
from backend.app.triage.cluster_linker import link_related_ticket
from backend.app.triage.enrich_runner import enrich_ticket
from backend.app.workflow import commit_guard


def test_production_env_disables_openapi_and_docs_and_static_gate(monkeypatch) -> None:
    try:
        monkeypatch.setenv("APP_ENV", "production")
        monkeypatch.setenv("SERVE_DOCS_ON_PUBLIC", "false")
        monkeypatch.setenv("SERVE_PUBLIC_WEB", "false")
        get_settings.cache_clear()
        prod_app = main.build_fastapi_app()
        client = TestClient(prod_app)
        assert client.get("/docs").status_code == 404
        assert client.get("/redoc").status_code == 404
        assert client.get("/openapi.json").status_code == 404
        assert client.get("/styles.css").status_code == 404

        monkeypatch.setenv("SERVE_DOCS_ON_PUBLIC", "true")
        get_settings.cache_clear()
        docs_app = main.build_fastapi_app()
        assert TestClient(docs_app).get("/openapi.json").status_code == 200
    finally:
        monkeypatch.delenv("APP_ENV", raising=False)
        monkeypatch.delenv("SERVE_DOCS_ON_PUBLIC", raising=False)
        monkeypatch.delenv("SERVE_PUBLIC_WEB", raising=False)
        get_settings.cache_clear()


def test_sqlite_load_ticket_and_refresh_avoids_full_table_load(tmp_path: Path, monkeypatch) -> None:
    store = SQLiteStateStore(tmp_path / "single_ticket.sqlite3")
    now = datetime.now(timezone.utc).isoformat()
    ticket = {
        "id": "inc-single-1", "title": "Single load", "description": "desc",
        "category": "fire", "severity": 4, "accuracy_m": 10.0, "location_source": "gps",
        "latitude": -6.2, "longitude": 106.8, "reporter_ref": "rep-1",
        "urgency": "high", "urgency_source": "user", "status": "open", "created_at": now,
    }
    store.commit_change("inc-single-1", ticket, {"incident_id": "inc-single-1", "actor": "sys", "action": "create", "at": now})
    loaded = store.load_ticket("inc-single-1")
    assert loaded is not None and loaded["title"] == "Single load"
    assert store.load_ticket("inc-missing") is None

    old_store = main._state_store
    try:
        main._state_store = store
        updated = dict(ticket, title="Updated remotely")
        store.commit_change("inc-single-1", updated, {"incident_id": "inc-single-1", "actor": "sys", "action": "update", "at": now})

        def _fail_full_load() -> Any:
            raise AssertionError("full load() should not be called when load_ticket() exists")

        monkeypatch.setattr(store, "load", _fail_full_load)
        asyncio.run(main._refresh_ticket_from_store("inc-single-1"))
        assert main._store["inc-single-1"]["title"] == "Updated remotely"
    finally:
        store.close()
        main._state_store = old_store
        main._store.pop("inc-single-1", None)


def test_pg_load_ticket_hydrates_single_incident_and_offers() -> None:
    class _FakeCursor:
        def __init__(self) -> None:
            self.calls: list[tuple[str, Any]] = []

        def __enter__(self) -> "_FakeCursor": return self
        def __exit__(self, *_a: Any) -> None: return None

        def execute(self, sql: str, params: Any = ()) -> None:
            self.calls.append((sql, params))

        def fetchone(self) -> dict[str, Any] | None:
            return {
                "id": "pg-t-1", "title": "PG Ticket", "description": "d", "category": "flood",
                "severity": 3, "accuracy_m": 8.0, "location_source": "gps", "reporter_ref": "rep",
                "urgency": "medium", "urgency_source": "ai", "status": "open", "accepted_by": None,
                "resolved_at": None, "ai_category": "flood", "ai_confidence": 0.9,
                "ai_suggested_urgency": "medium", "ai_urgency_conf": 0.8, "needs_review": False,
                "cluster_id": None, "created_at": "2026-11-15T10:00:00+00:00",
                "latitude": -6.21, "longitude": 106.82,
            }

        def fetchall(self) -> list[dict[str, Any]]:
            sql = self.calls[-1][0]
            if "assignment_offers" in sql:
                return [{"id": "off-1", "incident_id": "pg-t-1", "volunteer_ref": "vol-1", "offered_by": "admin", "status": "offered", "offered_at": "2026-11-15T10:01:00+00:00", "responded_at": None, "response_note": None}]
            if "extra_fields" in sql:
                return [{"id": "pg-t-1", "extra_fields": {"triage_status": "classified"}}]
            return []

    class _Tx:
        def __enter__(self) -> None: return None
        def __exit__(self, *_a: Any) -> None: return None

    class _FakeConn:
        def transaction(self) -> _Tx: return _Tx()
        def execute(self, *_a: Any, **_k: Any) -> None: return None
        def cursor(self) -> _FakeCursor: return _FakeCursor()

    result = pg_load_ticket(_FakeConn(), "pg-t-1")
    assert result is not None
    assert result["id"] == "pg-t-1"
    assert result["offered_to_list"] == ["vol-1"]
    assert result["triage_status"] == "classified"


def test_commit_guard_and_background_triage_rollback_on_non_http_errors() -> None:
    ticket = {"id": "inc-rb-1", "status": "open", "triage_status": "pending", "_revision": 0, "cluster_id": None}
    snapshots = commit_guard.snapshot_tickets([ticket])
    ticket["status"] = "accepted"
    ticket["_revision"] = 1
    recorded: list[dict[str, Any]] = []

    async def _boom(*_a: Any, **_k: Any) -> None:
        raise RuntimeError("psycopg connection reset")

    import pytest
    with pytest.raises(RuntimeError):
        asyncio.run(commit_guard.commit_with_rollback(
            commit_fn=_boom, record_fn=recorded.append, ticket=ticket, entry={"id": "e1"}, snapshots=snapshots
        ))
    assert ticket["status"] == "open"
    assert ticket["_revision"] == 0
    assert recorded == []

    store_map = {
        "t1": {
            "id": "t1", "title": "Fire", "description": "Smoke", "category": "fire", "severity": 4,
            "latitude": -6.2, "longitude": 106.8, "urgency": "P2", "urgency_source": "user",
            "status": "open", "triage_status": "pending", "_revision": 0, "created_at": "2026-11-15T10:00:00Z",
        },
        "t2": {
            "id": "t2", "title": "Fire peer", "description": "Smoke", "category": "fire", "severity": 4,
            "latitude": -6.2001, "longitude": 106.8001, "urgency": "P2", "urgency_source": "user",
            "status": "open", "triage_status": "completed", "_revision": 1, "cluster_id": None,
            "created_at": "2026-11-15T10:01:00Z",
        },
    }

    async def _ok_classify(_snap: Any) -> dict[str, Any]:
        return {"ai_category": "fire", "ai_confidence": 0.9, "ai_suggested_urgency": "P2", "ai_urgency_conf": 0.9, "ai_provider": "laya", "triage_status": "completed"}

    class _NoopBroadcaster:
        async def send(self, _f: Any) -> None: return None

    asyncio.run(enrich_ticket(
        "t1", store=store_map, commit_fn=_boom, record_fn=recorded.append,
        broadcaster=_NoopBroadcaster(), classify_fn=_ok_classify, cluster_fn=None,
    ))
    assert store_map["t1"]["triage_status"] == "pending"
    assert store_map["t1"]["_revision"] == 0

    async def _cluster_match(*_a: Any, **_k: Any) -> tuple[str, list[dict[str, Any]], dict[str, Any]]:
        return "CLS-99", [store_map["t2"]], {"count": 2}

    asyncio.run(link_related_ticket(
        "t1", store=store_map, commit_fn=_boom, record_fn=recorded.append,
        broadcaster=_NoopBroadcaster(), cluster_fn=_cluster_match,
    ))
    assert store_map["t1"].get("cluster_id") is None
    assert store_map["t2"]["cluster_id"] is None
