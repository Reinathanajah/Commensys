from __future__ import annotations

from pathlib import Path
import pytest

from backend.app.config import Settings
from backend.app.persistence.postgres.extended_fields import extract_extra_fields, hydrate_extended_incident_defaults
from backend.app.persistence.postgres_store import PostgresStateStore, _COLUMNS

from .conftest import FakeDbWrapper, FakePgConnection

ROOT = Path(__file__).resolve().parents[4]


def _base_001_row(ticket_id: str = "INC-001-COMPAT") -> dict:
    return {
        "id": ticket_id,
        "title": "SOS Flood",
        "description": "Air naik cepat.",
        "category": "disaster",
        "severity": "high",
        "accuracy_m": 6.5,
        "location_source": "gps",
        "reporter_ref": "usr_wahibjosh",
        "urgency": "P1",
        "urgency_source": "sos_default",
        "accepted_by": None,
        "resolved_at": None,
        "ai_category": None,
        "ai_confidence": None,
        "ai_suggested_urgency": "P1",
        "ai_urgency_conf": None,
        "needs_review": True,
        "cluster_id": None,
        "status": "broadcast",
        "created_at": "2026-11-14T10:00:00Z",
        "latitude": -6.362,
        "longitude": 106.824,
    }


def test_settings_env_override_hierarchy_cors_and_backend_validation(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    for var in ("POSTGRES_HOST", "STATE_BACKEND", "OSRM_BASE_URL", "CORS_ORIGINS"):
        monkeypatch.delenv(var, raising=False)

    env_base = tmp_path / ".env"
    env_local = tmp_path / ".env.local"
    local_override = tmp_path / "env.local"
    env_base.write_text(
        "POSTGRES_HOST=remote-tailscale.ts.net\n"
        "POSTGRES_PORT=10000\n"
        "STATE_BACKEND=postgres\n"
        "OSRM_BASE_URL=http://remote:5000\n",
        encoding="utf-8",
    )
    env_local.write_text(
        "POSTGRES_HOST=127.0.0.1\nPOSTGRES_PORT=5432\nSTATE_BACKEND=sqlite\n",
        encoding="utf-8",
    )
    local_override.write_text("OSRM_BASE_URL=http://127.0.0.1:5000\n", encoding="utf-8")

    cfg = Settings(_env_file=(env_base, env_local, local_override))
    assert cfg.postgres_host == "127.0.0.1"
    assert cfg.postgres_port == 5432
    assert cfg.resolved_state_backend == "sqlite"
    assert cfg.osrm_base_url == "http://127.0.0.1:5000"

    origins = cfg.resolved_cors_origins
    assert "*" not in origins
    for required in (
        "http://127.0.0.1:8000",
        "http://127.0.0.1:8080",
        "http://127.0.0.1:1880",
    ):
        assert required in origins
    assert "http://127.0.0.1:8081" not in origins

    bad_cfg = Settings(_env_file=None, state_backend="mongodb")
    with pytest.raises(ValueError, match="STATE_BACKEND"):
        _ = bad_cfg.resolved_state_backend


def test_postgres_store_preserves_001_20_columns_and_002_aux_tables_roundtrip() -> None:
    assert len(_COLUMNS) == 20

    # Row 1: pure 001 row without extra_fields
    row_001 = _base_001_row("INC-PG-001")
    # Row 2: 002 row with rich JSONB extra_fields
    row_002 = {
        **_base_001_row("INC-PG-002"),
        "extra_fields": {
            "photo_url": "/media/p1.jpg",
            "voice_url": "/media/v1.ogg",
            "is_voice_note": True,
            "triage_status": "completed",
            "laya_advice": {"category": "fire", "confidence": 0.92},
            "stage_timestamps": {"acknowledged": "2026-11-14T10:00:00Z"},
            "cluster_split_locked": True,
        },
    }
    offers = [
        {
            "id": "OFF-1",
            "incident_id": "INC-PG-001",
            "volunteer_ref": "usr_vol_ahmad",
            "offered_by": "usr_adm_test01",
            "status": "rejected",
            "offered_at": "2026-11-14T10:01:00Z",
            "responded_at": "2026-11-14T10:01:30Z",
            "response_note": "Jauh",
        },
        {
            "id": "OFF-2",
            "incident_id": "INC-PG-001",
            "volunteer_ref": "volunteer-2",
            "offered_by": "usr_adm_test01",
            "status": "offered",
            "offered_at": "2026-11-14T10:02:00Z",
            "responded_at": None,
            "response_note": None,
        },
    ]
    conn = FakePgConnection(
        incidents_rows=[row_001, row_002],
        offers_rows=offers,
        users_rows=[
            {
                "id": "usr_wahibjosh",
                "username": "wahibjosh",
                "display_name": "Wahib Josh",
                "password_hash": "hash",
                "phone": "0811",
                "email": "wahibjosh@gmail.com",
                "role": "reporter",
                "verified": 1,
                "bio": "",
                "instagram": "",
                "avatar_data": "",
                "is_dummy": 0,
                "protected": 1,
                "initial_lat": None,
                "initial_lng": None,
            }
        ],
        presence_rows=[
            {
                "user_id": "usr_wahibjosh",
                "username": "wahibjosh",
                "display_name": "Wahib Josh",
                "role": "reporter",
                "latitude": -6.36,
                "longitude": 106.82,
                "accuracy_m": 4.0,
                "location_source": "gps",
                "updated_at": "2026-11-14T10:00:00Z",
                "updated_epoch": 1731578400.0,
                "is_online": 1,
            }
        ],
        reported_rows=[
            {
                "id": "REP-01",
                "reporter_user_id": "usr_wahibjosh",
                "target_user_id": "usr_bad",
                "target_identifier": "baduser",
                "incident_id": "INC-PG-001",
                "reason": "Spam",
                "status": "Pending",
                "resolution_note": "",
                "reviewed_by": "",
                "created_at": "2026-11-14T10:00:00Z",
                "resolved_at": None,
            }
        ],
    )
    store = PostgresStateStore("postgresql://fake", database=FakeDbWrapper(conn))
    incidents, _audit, _idem = store.load()

    # 001 backfilled cleanly without crashing; offers reconstructed into rejected_by & offered_to
    assert incidents["INC-PG-001"]["triage_status"] == "pending"
    assert incidents["INC-PG-001"]["rejected_by"] == ["usr_vol_ahmad"]
    assert incidents["INC-PG-001"]["offered_to"] == "volunteer-2"
    # 002 hydrated cleanly from extra_fields JSONB
    assert incidents["INC-PG-002"]["photo_url"] == "/media/p1.jpg"
    assert incidents["INC-PG-002"]["is_voice_note"] is True
    assert incidents["INC-PG-002"]["cluster_split_locked"] is True
    assert "extra_fields" not in incidents["INC-PG-002"]

    users = store.load_users()
    assert users[0]["verified"] is True and users[0]["protected"] is True
    presence = store.load_presence()
    assert presence[0]["is_online"] is True
    reported = store.load_reported_accounts()
    assert reported[0]["id"] == "REP-01" and reported[0]["status"] == "Pending"

    # Commit extended fields -> invokes SAVEPOINT sp_commencys_extra safely
    store.commit_change(
        "INC-PG-002",
        incidents["INC-PG-002"],
        {
            "incident_id": "INC-PG-002",
            "actor": "usr_adm_test01",
            "action": "triage",
            "detail": {"ok": True},
            "at": "2026-11-14T10:03:00Z",
        },
    )
    sqls = "\n".join(sql for sql, _ in conn.executed)
    assert "SAVEPOINT sp_commencys_extra" in sqls
    assert "UPDATE public.incidents SET extra_fields = %s::jsonb" in sqls

    # Even if DB only ran 001 (missing extra_fields column), ROLLBACK TO SAVEPOINT keeps commit succeeding!
    conn_001_only = FakePgConnection(fail_on_fragment="SET extra_fields =")
    store_001 = PostgresStateStore("postgresql://fake", database=FakeDbWrapper(conn_001_only))
    store_001.commit_change(
        "INC-PG-002",
        incidents["INC-PG-002"],
        {
            "incident_id": "INC-PG-002",
            "actor": "usr_adm_test01",
            "action": "triage",
            "detail": {},
            "at": "2026-11-14T10:03:00Z",
        },
    )
    sqls_001 = "\n".join(sql for sql, _ in conn_001_only.executed)
    assert "ROLLBACK TO SAVEPOINT sp_commencys_extra" in sqls_001


def test_migration_002_idempotent_ddl_and_helper_defaults() -> None:
    sql_002 = (ROOT / "backend/migrations/002_integration_extensions.sql").read_text(
        encoding="utf-8"
    )
    for expected_fragment in (
        "CREATE TABLE IF NOT EXISTS public.users",
        "CREATE TABLE IF NOT EXISTS public.user_presence",
        "CREATE TABLE IF NOT EXISTS public.reported_accounts",
        "CREATE TABLE IF NOT EXISTS public.security_audit_log",
        "CREATE TABLE IF NOT EXISTS public.system_config",
        "ADD COLUMN IF NOT EXISTS extra_fields JSONB",
        "commencys_app",
    ):
        assert expected_fragment in sql_002

    # Helper sanity: extract_extra_fields skips unmodified defaults, hydrate restores them safely
    sample = {"id": "X1", "voice_duration": 0}
    hydrate_extended_incident_defaults(sample)
    assert sample["triage_status"] == "pending"
    assert sample["pipeline_stages"] == []
    assert sample["voice_duration"] is None
    assert extract_extra_fields(sample) == {}
