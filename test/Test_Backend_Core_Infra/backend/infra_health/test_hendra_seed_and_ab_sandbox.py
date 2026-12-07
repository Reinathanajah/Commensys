from __future__ import annotations

import importlib.util
from pathlib import Path
import subprocess
import sys

from fastapi.testclient import TestClient

from backend.app import main as app_main
from backend.app.auth.crypto import hash_password
from dummy.backend.scripts.seeds.hendra_participants_seed import (
    HENDRA_EVENT_PARTICIPANTS,
    TARGET_EVENT_ID,
    ensure_hendra_event_participants,
)
from backend.app.presence.telemetry_progression import (
    reset_telemetry_progression,
    sync_responder_route_progression,
)
from backend.app.persistence.storage import SQLiteStateStore

ROOT = Path(__file__).resolve().parents[4]


def _load_mod(rel_path: str, name: str):
    spec = importlib.util.spec_from_file_location(name, ROOT / rel_path)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_hendra_event_has_five_real_participants_and_sandbox_login(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.setenv("AUTH_LOGIN_EMAIL_OTP", "false")
    monkeypatch.setenv("COMMENCYS_DEV_SEED_PASSWORD", "test-sandbox-pass-2026")
    db_path = tmp_path / "hendra_seed.sqlite3"
    store = SQLiteStateStore(db_path)
    try:
        res1 = ensure_hendra_event_participants(store)
        res2 = ensure_hendra_event_participants(store)
        store.upsert_user({
            "id": "usr_viewer_outsider", "username": "viewer_outsider", "display_name": "Viewer Outsider",
            "password_hash": hash_password("outsider-pass-123"), "phone": "+6281299099999",
            "email": "outsider@commensys.local", "role": "volunteer", "verified": True,
            "bio": "", "instagram": "", "avatar_data": None, "is_dummy": False, "protected": False,
            "created_at": "2026-11-19T03:30:00+00:00", "updated_at": "2026-11-19T03:30:00+00:00",
        })
    finally:
        store.close()

    assert res1["ticket_id"] == TARGET_EVENT_ID
    assert res1["participant_count"] == 5
    assert res2["participant_ids"] == res1["participant_ids"]
    assert len(HENDRA_EVENT_PARTICIPANTS) == 5

    app_main.configure_state_store(db_path)
    with TestClient(app_main.app) as client:
        login = client.post(
            "/api/auth/login",
            json={"username_or_email": "vol.a@commensys.local", "password": "test-sandbox-pass-2026"},
        )
        assert login.status_code == 200
        body = login.json()
        assert body["user"]["display_name"] == "Relawan A Sandbox"
        assert body["user"]["email"] == "vol.a@commensys.local"
        assert body["user"]["is_dummy"] is True
        assert body["user"]["role"] == "volunteer"
        headers = {"Authorization": f"Bearer {body['access_token']}"}

        parts = client.get(f"/api/incidents/{TARGET_EVENT_ID}/participants", headers=headers)
        assert parts.status_code == 200
        pdata = parts.json()
        vols = pdata["volunteers"]
        assert len(vols) == 5
        assert len(pdata["accepted_volunteer_ids"]) == 5
        vol_a = next(v for v in vols if v["display_name"] == "Relawan A Sandbox")
        assert vol_a["bio"] and vol_a["instagram"] and vol_a["avatar_color"]
        coords = [(v["latitude"], v["longitude"]) for v in vols]
        assert all(lat is not None and lng is not None for lat, lng in coords)
        assert len(set(coords)) == 5
        assert all(v["location_precision"] == "exact" for v in vols)

        rep = client.get(f"/api/incidents/{TARGET_EVENT_ID}/reporter-profile", headers=headers)
        assert rep.status_code == 200
        assert rep.json()["display_name"] == "Hendra Wijaya"

        # Outsider viewer receives privacy-coarse (3-decimal) yet still distinct coordinates for all 5 participants
        outsider = client.post(
            "/api/auth/login",
            json={"username_or_email": "viewer_outsider", "password": "outsider-pass-123"},
        )
        assert outsider.status_code == 200
        out_h = {"Authorization": f"Bearer {outsider.json()['access_token']}"}
        out_parts = client.get(f"/api/incidents/{TARGET_EVENT_ID}/participants", headers=out_h)
        assert out_parts.status_code == 200
        ovols = out_parts.json()["volunteers"]
        assert all(v["location_precision"] == "coarse" for v in ovols)
        assert len({(v["latitude"], v["longitude"]) for v in ovols}) == 5

        reset_telemetry_progression()
        ticket = app_main._store[TARGET_EVENT_ID]
        raf_spec = next(p for p in HENDRA_EVENT_PARTICIPANTS if p["id"] == "usr_vol_rafiandra_putra")
        start_pos = sync_responder_route_progression(ticket, "usr_vol_rafiandra_putra", user=raf_spec, elapsed_override=0.0)
        mid_pos = sync_responder_route_progression(ticket, "usr_vol_rafiandra_putra", user=raf_spec, elapsed_override=55.0)
        end_pos = sync_responder_route_progression(ticket, "usr_vol_rafiandra_putra", user=raf_spec, elapsed_override=150.0)
        assert start_pos is not None and mid_pos is not None and end_pos is not None
        assert start_pos[:2] == (raf_spec["initial_lat"], raf_spec["initial_lng"]) and start_pos[2] is False
        assert mid_pos[:2] != start_pos[:2] and mid_pos[:2] != end_pos[:2] and mid_pos[2] is False
        assert end_pos[:2] == (ticket["latitude"], ticket["longitude"]) and end_pos[2] is True
        monkeypatch.setenv("APP_ENV", "production")
        from backend.app import config as app_config
        app_config.get_settings.cache_clear()
        try:
            assert sync_responder_route_progression(ticket, "usr_vol_rafiandra_putra", user=raf_spec, elapsed_override=55.0) is None
        finally:
            monkeypatch.delenv("APP_ENV", raising=False)
            app_config.get_settings.cache_clear()
        reset_telemetry_progression()

        # Volunteers 6..10 can accept Hendra's event, while 11th is blocked by max 10 cap
        for idx in range(6, 12):
            uid = f"usr_extra_vol_{idx}"
            app_main._state_store.upsert_user({
                "id": uid, "username": f"extra_vol_{idx}", "display_name": f"Extra Vol {idx}",
                "password_hash": hash_password("pass123"), "phone": f"+62812990900{idx:02d}",
                "email": f"extra{idx}@commensys.local", "role": "volunteer", "verified": True,
                "bio": "", "instagram": "", "avatar_data": None, "is_dummy": False, "protected": False,
                "created_at": "2026-11-19T03:30:00+00:00", "updated_at": "2026-11-19T03:30:00+00:00",
            })
            lg = client.post("/api/auth/login", json={"username_or_email": f"extra_vol_{idx}", "password": "pass123"})
            assert lg.status_code == 200
            vh = {"Authorization": f"Bearer {lg.json()['access_token']}"}
            acc = client.post(f"/api/incidents/{TARGET_EVENT_ID}/accept", headers=vh, json={})
            if idx <= 10:
                assert acc.status_code == 200
            else:
                assert acc.status_code == 409
                assert "Maks Partisipan suatu kejadian tercapai (10)" in acc.json()["detail"]


def test_ab_testing_sandbox_config_isolation_and_pure_surfaces() -> None:
    ab_dir = ROOT / "A_B_Testing"
    assert ab_dir.is_dir()
    for fname in ("README.md", "sandbox_config.json", "run_ab_sandbox.py", "web_builder.py", "start_ab_sandbox.bat", "start_ab_sandbox.sh"):
        assert (ab_dir / fname).is_file()
    assert not list(ab_dir.glob("*.html"))
    sh_bytes = (ab_dir / "start_ab_sandbox.sh").read_bytes()
    assert b"\r\n" not in sh_bytes

    runner = _load_mod("A_B_Testing/run_ab_sandbox.py", "ab_sandbox_runner")
    cfg = runner.load_sandbox_config(ab_dir / "sandbox_config.json")
    urls = runner.build_instance_urls(cfg)
    assert set(urls.keys()) == {"user_a", "user_b"}
    assert urls["user_a"]["app_url"] != urls["user_b"]["app_url"]
    assert ":8080/" in urls["user_a"]["app_url"] and "instance=user_a" in urls["user_a"]["app_url"]
    assert ":8082/" in urls["user_b"]["app_url"] and "instance=user_b" in urls["user_b"]["app_url"]
    assert "/widget-home" in urls["user_a"]["widget_url"] and "/widget-home" in urls["user_b"]["widget_url"]
    assert "1880" not in urls["user_a"]["app_url"] and "1880" not in urls["user_b"]["app_url"]

    mod_8080 = _load_mod("backend/scripts/serve_flutter_8080.py", "serve_flutter_8080_ab")
    shell_txt = mod_8080.build_dynamic_shell(ROOT / "build" / "web", "/").decode("utf-8")
    assert "q.get('instance')" in shell_txt

    chk = subprocess.run(
        [sys.executable, "-B", str(ab_dir / "run_ab_sandbox.py"), "--check"],
        cwd=str(ROOT), capture_output=True, text=True, check=True,
    )
    assert "user_a" in chk.stdout and "user_b" in chk.stdout
    seed_chk = subprocess.run(
        [sys.executable, "-B", str(ROOT / "dummy/backend/scripts/seeds/inject_hendra_participants.py"), "--dry-run"],
        cwd=str(ROOT), capture_output=True, text=True, check=True,
    )
    assert "vol.a@commensys.local" in seed_chk.stdout
