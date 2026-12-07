"""Tests for idempotent Nov 1-19 broadcast incident persistence & density distribution."""

from __future__ import annotations

from datetime import datetime, timezone
from pathlib import Path
import re

from backend.app.incident_workflow import audit_entry
from dummy.backend.scripts.seeds.nov_broadcast_seed import build_november_broadcast_tickets, ensure_november_broadcast_seed
from backend.app.persistence.storage import SQLiteStateStore
from backend.app.workflow.user_stats import build_user_monthly_stats


def test_nov_broadcast_seed_generates_varied_days_and_persists_idempotently(tmp_path: Path) -> None:
    tickets = build_november_broadcast_tickets(year=2026)
    assert len(tickets) == 121
    assert all(t["status"] == "broadcast" for t in tickets)
    assert all(re.match(r"^[A-Z]{3}\d{4}[A-Z]{2}$", str(t["id"])) for t in tickets)
    assert all("· Lokasi " not in str(t["title"]) for t in tickets)

    store = SQLiteStateStore(tmp_path / "seed_check.sqlite3")
    try:
        legacy = {**tickets[0], "id": "LAI9999ZE", "title": "Dahan Pohon Menjuntai · Lokasi 19.4"}
        store.commit_change("LAI9999ZE", legacy, audit_entry("LAI9999ZE", "sys", "seed"))
        first_count = ensure_november_broadcast_seed(store, year=2026)
        assert first_count == 121
        assert ensure_november_broadcast_seed(store, year=2026) == 0

        loaded, audit, _ = store.load()
        assert len(loaded) == 122
        assert loaded["LAI9999ZE"]["title"] == "Dahan Pohon Menjuntai"
        assert all("· Lokasi " not in str(item.get("title", "")) for item in loaded.values())
        assert len(audit) >= 1

        stats = build_user_monthly_stats(
            [item for tid, item in loaded.items() if tid != "LAI9999ZE"],
            {"id": "usr-check", "username": "viewer", "role": "reporter"},
            now_utc=datetime(2026, 11, 19, 10, 0, tzinfo=timezone.utc),
        )
        assert stats["current_month_incidents"] == 121
        day_counts = {d["day"]: d["count"] for d in stats["current_month_days"]}
        assert day_counts[1] == 1
        assert day_counts[9] == 15
        assert day_counts[15] == 18
        assert day_counts[25] == 0

        clustered = [item for item in tickets if item.get("cluster_id")]
        assert len(clustered) >= 20
        by_cid: dict[str, list[dict]] = {}
        for item in clustered:
            by_cid.setdefault(str(item["cluster_id"]), []).append(item)
        for cid, peers in by_cid.items():
            ordered = sorted(peers, key=lambda x: str(x["created_at"]))
            meta = ordered[0]["cluster_meta"]
            assert meta["priority_by"] == "publish_time"
            assert meta["primary_incident_id"] == ordered[0]["id"]
            assert meta["duplicate_candidate_ids"] == [p["id"] for p in ordered[1:]]
    finally:
        store.close()
