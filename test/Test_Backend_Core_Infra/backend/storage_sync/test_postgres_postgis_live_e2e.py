"""Real PostgreSQL 16 + PostGIS ST_DWithin E2E & migration verification suite."""

from __future__ import annotations

import os
from datetime import datetime, timezone
from pathlib import Path
from uuid import uuid4

import pytest

from backend.app.persistence.db import Database
from backend.app.persistence.postgres_store import PostgresStateStore
from backend.scripts.apply_migrations import list_migration_files, prepare_migration_sql


def test_postgres_spatial_queries_execute_inside_transaction_for_savepoints() -> None:
    events: list[str] = []

    class _Tx:
        def __enter__(self):
            events.append("tx_enter")
            return self

        def __exit__(self, *a):
            events.append("tx_exit")
            return False

    class _Cur:
        def __enter__(self): return self
        def __exit__(self, *a): return False
        def execute(self, sql, params=None): events.append(sql.split()[0])
        def fetchall(self): return []

    class _Conn:
        def __enter__(self): return self
        def __exit__(self, *a): return False
        def transaction(self): return _Tx()
        def cursor(self): return _Cur()
        def execute(self, sql, params=None):
            if "SAVEPOINT" in sql and "tx_enter" not in events:
                raise AssertionError("SAVEPOINT executed outside transaction block (SQLSTATE 25P01)")
            events.append(sql.split()[0])

    store = PostgresStateStore("postgresql://unused")
    store._connection = lambda: _Conn()
    assert store.find_nearby_presence(latitude=-6.364, longitude=106.828) == []
    assert events[0] == "tx_enter" and "tx_exit" in events
    events.clear()
    assert store.find_dbscan_candidates(latitude=-6.364, longitude=106.828) == []
    assert events[0] == "tx_enter" and "tx_exit" in events


def test_migration_runner_strips_pg18_directives_and_orders_scripts() -> None:
    files = list_migration_files()
    names = [p.name for p in files]
    assert names == [
        "000_init_roles.sql",
        "001_initial_schema.sql",
        "002_integration_extensions.sql",
        "003_spatial_and_r2.sql",
        "004_user_survey_and_matching.sql",
        "005_schema_parity_and_audit_hardening.sql",
        "006_user_blocks_and_mutes.sql",
        "007_device_timezone_persistence.sql",
        "008_incident_multi_media.sql",
        "009_in_app_calls.sql",
        "010_admin_devices.sql",
        "011_reported_accounts_dispatch_and_archive.sql",
        "012_optimistic_version_and_delta_sync.sql",
        "013_pdp_tombstones_and_consent.sql",
        "014_call_sessions_and_livekit.sql",
        "015_user_encounters_and_event_call_blocks.sql",
        "016_user_social_links.sql",
    ]
    raw_001 = files[1].read_text(encoding="utf-8")
    cleaned = prepare_migration_sql(
        "\\restrict abc\nSET transaction_timeout = 0;\n" + raw_001 + "\n\\unrestrict abc\n"
    )
    assert "\\restrict" not in cleaned
    assert "\\unrestrict" not in cleaned
    assert "SET transaction_timeout" not in cleaned
    assert "CREATE EXTENSION IF NOT EXISTS postgis" in cleaned


_EPHEMERAL_PG_DSN = os.environ.get("COMMENCYS_EPHEMERAL_POSTGRES_URL", "").strip()


@pytest.mark.skipif(
    not _EPHEMERAL_PG_DSN,
    reason="COMMENCYS_EPHEMERAL_POSTGRES_URL is not set; skipping live PostGIS write E2E.",
)
def test_live_postgres_postgis_crud_st_dwithin_r2_and_acl_enforcement() -> None:
    from backend.app.config import Settings

    settings = Settings(database_url=_EPHEMERAL_PG_DSN, state_backend="postgres")
    db = Database(settings)
    db.open()
    try:
        status = db.status()
        assert status.reachable is True
        assert status.postgis_version is not None
        assert status.role == "commencys_app"

        store = PostgresStateStore(_EPHEMERAL_PG_DSN, database=db)
        suffix = uuid4().hex[:8]
        vol_near = f"vol-near-{suffix}"
        vol_far = f"vol-far-{suffix}"
        vol_off = f"vol-off-{suffix}"
        now_epoch = datetime.now(timezone.utc).timestamp()
        now_iso = datetime.now(timezone.utc).isoformat()

        for uid, lat, lng, online in (
            (vol_near, -6.374, 106.828, True),   # ~1.1 km south of -6.364, 106.828
            (vol_far, -6.447, 106.828, True),    # ~9.2 km south (outside 5 km)
            (vol_off, -6.364, 106.828, False),   # offline at center
        ):
            store.upsert_user({
                "id": uid, "username": uid, "display_name": uid, "password_hash": "hash",
                "role": "volunteer", "verified": True, "created_at": now_iso, "updated_at": now_iso,
            })
            store.upsert_presence({
                "user_id": uid, "username": uid, "display_name": uid, "role": "volunteer",
                "latitude": lat, "longitude": lng, "location_source": "gps",
                "updated_at": now_iso, "updated_epoch": now_epoch, "is_online": online,
            })

        # Real PostGIS ST_DWithin within 5000 m must return ONLY vol_near
        nearby = store.find_nearby_presence(
            latitude=-6.364, longitude=106.828, radius_m=5000.0, max_age_s=300.0, role="volunteer"
        )
        nearby_ids = [row["user_id"] for row in nearby]
        assert vol_near in nearby_ids
        assert vol_far not in nearby_ids
        assert vol_off not in nearby_ids
        near_row = next(row for row in nearby if row["user_id"] == vol_near)
        assert 900.0 <= near_row["distance_m"] <= 1400.0

        # Commit active + resolved incidents and verify ST_DWithin DBSCAN candidates
        t_active = f"pg-act-{suffix}"
        t_done = f"pg-done-{suffix}"
        store.commit_batch(
            [
                {
                    "id": t_active, "title": "Fire Active", "description": "", "category": "fire",
                    "severity": "high", "latitude": -6.365, "longitude": 106.828, "location_source": "gps",
                    "urgency": "P1", "urgency_source": "sos", "status": "broadcast",
                    "needs_review": True, "created_at": now_iso, "triage_status": "pending",
                    "stage_timestamps": {"acknowledged": now_iso}, "pipeline_stages": [],
                },
                {
                    "id": t_done, "title": "Fire Resolved", "description": "", "category": "fire",
                    "severity": "low", "latitude": -6.365, "longitude": 106.828, "location_source": "gps",
                    "urgency": "P3", "urgency_source": "reporter", "status": "resolved",
                    "resolved_at": now_iso, "needs_review": False, "created_at": now_iso,
                    "triage_status": "completed", "stage_timestamps": {"acknowledged": now_iso}, "pipeline_stages": [],
                },
            ],
            {"incident_id": t_active, "actor": "system:ci", "action": "create", "at": now_iso, "detail": {}},
        )
        dbscan = store.find_dbscan_candidates(latitude=-6.364, longitude=106.828, radius_m=500.0, window_s=1800.0)
        dbscan_ids = {r["id"] for r in dbscan}
        assert t_active in dbscan_ids and t_done not in dbscan_ids

        # Migration 003 R2 nullable media_blobs pointer roundtrip
        mid = f"media-{suffix}"
        assert store.save_media_blob(
            media_id=mid, kind="photo", mime_type="image/png", data=b"",
            storage_provider="cloudflare_r2", object_key=f"media/photo/{mid}.png", size_bytes=123,
        )
        entry = store.load_media_entry(mid)
        assert entry is not None and entry["storage_provider"] == "cloudflare_r2"
        assert entry["object_key"] == f"media/photo/{mid}.png"
        store.delete_media_blob(mid)
        assert store.load_media_entry(mid) is None

        # Append-only audit_log ACL enforcement for commencys_app
        with db.connection() as conn:
            with pytest.raises(Exception):
                conn.execute("DELETE FROM public.audit_log WHERE incident_id = %s", (t_active,))
    finally:
        db.close()
