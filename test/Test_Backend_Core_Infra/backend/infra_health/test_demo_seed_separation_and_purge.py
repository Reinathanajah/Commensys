"""Verification suite for 1_CLEANING: zero production auto-seeding, no seed branches, and pre-prod demo purge CLI."""

from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import sys

import pytest

from backend.app import auth_service, main
from backend.app.auth import seed_users
from backend.app.config import Settings, get_settings
from backend.app.matching.chatbox.own_ticket_messages import is_actor_ticket_owner
from backend.app.persistence.storage import SQLiteStateStore
from dummy.backend.scripts.purge_demo_data import run_demo_purge
from dummy.backend.scripts.seeds.demo_reported_seed import ensure_demo_reported_accounts
from dummy.backend.scripts.seeds.demo_widget_seed import ensure_demo_widget_showcase_events
from dummy.backend.scripts.seeds.hendra_participants_seed import ensure_hendra_event_participants
from dummy.backend.scripts.seeds.nov_broadcast_seed import ensure_november_broadcast_seed

_ROOT = Path(__file__).resolve().parents[4]


def test_clean_startup_has_zero_demo_data_and_production_seeds_only_bootstrap_admin(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    db_path = tmp_path / "clean_startup.sqlite3"
    monkeypatch.delenv("COMMENCYS_SEED_DEV_FIXTURES", raising=False)
    monkeypatch.delenv("COMMENCYS_RESEED_DEMO", raising=False)
    monkeypatch.setenv("STATE_PATH", str(db_path))
    monkeypatch.setenv("APP_ENV", "production")
    monkeypatch.setenv("SEED_REPORTER_USERNAME", "should_not_seed")
    monkeypatch.setenv("SEED_REPORTER_PASSWORD", "SecretPass123!")
    monkeypatch.setenv("SEED_VOLUNTEER_USERNAME", "vol_should_not_seed")
    monkeypatch.setenv("SEED_VOLUNTEER_PASSWORD", "SecretPass123!")
    monkeypatch.setenv("SEED_ADMIN_DISPLAY_NAME", "Prod-Admin")
    monkeypatch.setenv("SEED_ADMIN_PASSWORD", "StrongProdAdmin!2026")
    get_settings.cache_clear()
    try:
        main.configure_state_store(db_path)
        assert len(main._store) == 0
        assert main._state_store is not None
        assert main._state_store.load_reported_accounts() == []
        users = main._state_store.load_users()
        assert [u["role"] for u in users] == ["admin"]
        assert all(u["username"] != "should_not_seed" for u in users)

        prod_cfg = get_settings()
        assert [u["role"] for u in seed_users.default_seed_users(prod_cfg)] == ["admin"]
        for fn in (
            ensure_november_broadcast_seed,
            ensure_hendra_event_participants,
            ensure_demo_widget_showcase_events,
            ensure_demo_reported_accounts,
        ):
            with pytest.raises(RuntimeError, match="forbidden in production"):
                fn(main._state_store)
    finally:
        for k in ("APP_ENV", "SEED_REPORTER_USERNAME", "SEED_REPORTER_PASSWORD", "SEED_VOLUNTEER_USERNAME", "SEED_VOLUNTEER_PASSWORD", "SEED_ADMIN_DISPLAY_NAME", "SEED_ADMIN_PASSWORD"):
            monkeypatch.delenv(k, raising=False)
        get_settings.cache_clear()


def test_runtime_packages_have_zero_seed_imports_demo_branches_or_fake_fallbacks() -> None:
    forbidden_runtime_tokens = (
        "nov_broadcast_seed",
        "hendra_participants_seed",
        "demo_widget_seed",
        "moderation.demo_seed",
        "is_demo_seed",
        "usr_adm_commenmin",
        "CommensysDemo2026",
        "commensys-hendra-dev",
    )
    for py_file in (_ROOT / "backend" / "app").rglob("*.py"):
        if "__pycache__" in py_file.parts:
            continue
        text = py_file.read_text(encoding="utf-8")
        for tok in forbidden_runtime_tokens:
            assert tok not in text, f"Forbidden demo/seed token {tok!r} found in {py_file.relative_to(_ROOT)}"

    cad_state = (_ROOT / "web" / "src" / "cad" / "shell" / "cad_state.js").read_text(encoding="utf-8")
    assert "INC-2026-001" not in cad_state and "WARI482910" not in cad_state

    assert is_actor_ticket_owner(
        {"reporter_ref": "usr_seed_alice", "reporter_name": "Shared Name"},
        {"id": "usr_real_imposter", "display_name": "Shared Name", "username": "Shared Name"},
    ) is False
    assert is_actor_ticket_owner(
        {"reporter_ref": "usr_owner_1", "reporter_name": "Alice"},
        {"id": "usr_owner_1", "display_name": "Alice"},
    ) is True


def test_purge_demo_data_cli_dry_run_and_apply_cleans_sqlite_and_media(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    db_path = tmp_path / "staging_demo.sqlite3"
    media_dir = tmp_path / "media"
    media_dir.mkdir(parents=True, exist_ok=True)
    monkeypatch.setenv("APP_ENV", "development")
    monkeypatch.setenv("COMMENCYS_DEV_SEED_PASSWORD", "DevSeedPass!2026")
    monkeypatch.setenv("MEDIA_DIR", str(media_dir))
    get_settings.cache_clear()
    store = SQLiteStateStore(db_path)
    try:
        ensure_november_broadcast_seed(store)
        ensure_demo_widget_showcase_events(store)
        ensure_demo_reported_accounts(store)
        ensure_hendra_event_participants(store)
        store.upsert_user({
            "id": "usr_adm_keep", "username": "adm_keep", "display_name": "Real Admin",
            "password_hash": "scrypt$1$aa$bb", "phone": None, "email": None, "role": "admin",
            "verified": True, "bio": "", "instagram": "", "avatar_data": None,
            "is_dummy": False, "protected": True, "created_at": "2026-11-20T00:00:00Z", "updated_at": "2026-11-20T00:00:00Z",
        })
        fake_media = media_dir / "deadbeefdeadbeefdeadbeefdeadbeef.png"
        fake_media.write_bytes(b"\x89PNG\r\n\x1a\n")
        incidents, _, _ = store.load()
        sample = dict(incidents["DM02STATWA"])
        sample["photo_url"] = "/api/media/deadbeefdeadbeefdeadbeefdeadbeef"
        store.commit_change("DM02STATWA", sample, {"incident_id": "DM02STATWA", "actor": "sys", "action": "attach", "at": "2026-11-20T00:00:00Z"})

        dry = run_demo_purge(store, apply=False, sqlite_path=db_path, media_dir=media_dir)
        assert dry["apply"] is False and dry["planned"]["incidents"] >= 100 and dry["planned"]["reported_accounts"] == 2
        assert fake_media.exists()
    finally:
        store.close()

    cli = subprocess.run(
        [sys.executable, "-B", str(_ROOT / "dummy" / "backend" / "scripts" / "purge_demo_data.py"), "--apply", "--sqlite-path", str(db_path)],
        cwd=str(_ROOT),
        env={**os.environ, "MEDIA_DIR": str(media_dir)},
        capture_output=True, text=True, check=True,
    )
    report = json.loads(cli.stdout)
    assert report["apply"] is True and report["purged"]["incidents_deleted"] >= 100
    assert not fake_media.exists()

    verify_store = SQLiteStateStore(db_path)
    try:
        remaining_incidents, _, _ = verify_store.load()
        assert remaining_incidents == {}
        assert verify_store.load_reported_accounts() == []
        remaining_users = verify_store.load_users()
        assert remaining_users and all(u["role"] == "admin" for u in remaining_users)
        assert "usr_adm_keep" in {u["id"] for u in remaining_users}
        sec_rows = verify_store.load_security_audit()
        assert any(r["action"] == "system:demo_purge" for r in sec_rows)
    finally:
        verify_store.close()
        get_settings.cache_clear()
