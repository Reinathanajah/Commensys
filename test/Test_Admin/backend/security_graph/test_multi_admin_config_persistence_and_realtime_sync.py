"""Tests for multi-admin dynamic growth, durable config invariants, and realtime console fan-out."""

from __future__ import annotations

from pathlib import Path
import sqlite3

from fastapi.testclient import TestClient

from backend.app import admin_control, main
from backend.app.auth.seed_users import _bootstrap_admin_id, default_seed_users
from backend.app.config import Settings

from .conftest import auth_headers, issue_admin_jit, login_as, recv_ws_until_type


def test_no_legacy_seed_admin_fields_and_bootstrap_from_display_name_only(
    monkeypatch,
) -> None:
    for prefix in ("SEED_REPORTER", "SEED_VOLUNTEER"):
        for suffix in ("ID", "USERNAME", "DISPLAY_NAME", "PASSWORD", "PHONE", "EMAIL", "ALIASES"):
            monkeypatch.delenv(f"{prefix}_{suffix}", raising=False)
    for removed_attr in (
        "seed_admin_id",
        "seed_admin_username",
        "seed_admin_phone",
        "seed_admin_email",
        "seed_admin_aliases",
    ):
        assert not hasattr(Settings, removed_attr), f"Obsolete setting {removed_attr} still exists!"

    cfg = Settings(
        _env_file=None,
        seed_admin_display_name="The-Chosen-One",
        seed_admin_password="J0sh_j*l3K_G4nt3ng",
    )
    seeded = default_seed_users(cfg)
    assert len(seeded) == 1
    admin = seeded[0]
    assert admin["role"] == "admin"
    assert admin["id"] == _bootstrap_admin_id("The-Chosen-One")
    assert admin["display_name"] == "The-Chosen-One"
    assert admin["phone"] is None
    assert admin["email"] is None


def test_dynamic_multi_admin_growth_shared_display_name_and_last_admin_invariant(
    isolated_08_env: Path,
) -> None:
    db_path = isolated_08_env
    with TestClient(main.app) as client:
        adm1 = login_as(client, "admin")
        adm1_id = adm1["user"]["id"]
        assert adm1["user"]["display_name"] == "The-Chosen-One"

        # Create Admin #2 without username and sharing the exact same display_name
        created = client.post(
            "/api/admin/admins",
            headers=auth_headers(adm1["access_token"]),
            json={"display_name": "The-Chosen-One", "password": "SecondAdmin2026!"},
        )
        assert created.status_code == 201, created.text
        adm2 = created.json()["admin"]
        assert created.json()["admin_count"] == 2
        assert adm2["id"].startswith("usr_adm_")
        assert adm2["id"] != adm1_id
        assert adm2["display_name"] == "The-Chosen-One"
        assert adm2["is_dummy"] is False

    # Simulate full server restart from SQLite file
    main.configure_state_store(db_path)
    admin_control.admin_control.reset()
    main._reload_from_store()

    with TestClient(main.app) as restarted:
        # Both admins sharing display_name log in independently using own password or unique id
        login1 = restarted.post(
            "/api/auth/login",
            json={"username_or_email": "The-Chosen-One", "password": "J0sh_j*l3K_G4nt3ng"},
        )
        login2_shared = restarted.post(
            "/api/auth/login",
            json={"username_or_email": "The-Chosen-One", "password": "SecondAdmin2026!"},
        )
        login2_by_id = restarted.post(
            "/api/auth/login",
            json={"username_or_email": adm2["id"], "password": "SecondAdmin2026!"},
        )
        assert login1.status_code == 200 and login1.json()["user"]["id"] == adm1_id
        assert login2_shared.status_code == 200 and login2_shared.json()["user"]["id"] == adm2["id"]
        assert login2_by_id.status_code == 200 and login2_by_id.json()["user"]["id"] == adm2["id"]

        roster = restarted.get("/api/admin/admins", headers=auth_headers(login1.json()["access_token"]))
        assert roster.status_code == 200 and roster.json()["admin_count"] == 2

        # Deleting Admin #2 succeeds; deleting or demoting the last admin is blocked (409)
        del2 = restarted.delete(f"/api/admin/admins/{adm2['id']}", headers=auth_headers(login1.json()["access_token"]))
        assert del2.status_code == 200 and del2.json()["admin_count"] == 1

        del_last = restarted.delete(f"/api/admin/admins/{adm1_id}", headers=auth_headers(login1.json()["access_token"]))
        assert del_last.status_code == 409
        demote_last = restarted.patch(
            f"/api/users/{adm1_id}",
            headers=auth_headers(login1.json()["access_token"]),
            json={"role": "volunteer"},
        )
        assert demote_last.status_code in (403, 409)


def test_config_persists_with_optimistic_lock_and_syncs_all_open_admin_consoles(
    isolated_08_env: Path,
) -> None:
    db_path = isolated_08_env
    with TestClient(main.app) as client:
        adm1 = login_as(client, "admin")
        created2 = client.post(
            "/api/admin/admins",
            headers={**auth_headers(adm1["access_token"]), "cf-connecting-ip": "203.0.113.55"},
            json={"display_name": "The-Chosen-One", "password": "ConsoleTwoPass2026!"},
        )
        assert created2.status_code == 201
        adm_audits = client.get("/api/audit/query?q=admin_account_created", headers=auth_headers(adm1["access_token"])).json()["items"]
        assert any(item.get("ip") == "203.0.113.55" for item in adm_audits)
        adm2_login = client.post(
            "/api/auth/login",
            json={"username_or_email": created2.json()["admin"]["id"], "password": "ConsoleTwoPass2026!"},
        )
        adm2 = adm2_login.json()
        jit1 = issue_admin_jit(client, adm1["access_token"])

        with (
            client.websocket_connect(f"/ws/alerts?token={adm1['access_token']}") as ws1,
            client.websocket_connect(f"/ws/alerts?token={adm2['access_token']}") as ws2,
        ):
            # Admin #1 updates flow policy with expected_version=1 -> version becomes 2 & fans out
            up = client.post(
                "/api/admin/graph/flows",
                headers={**auth_headers(adm1["access_token"]), "X-JIT-Token": jit1},
                json={"dbscan_auto_link": False, "laya_timeout_s": 9.5, "expected_version": 1},
            )
            assert up.status_code == 200, up.text
            assert up.json()["version"] == 2
            assert up.json()["updated_by"] == adm1["user"]["id"]

            ev1 = recv_ws_until_type(ws1, "admin.graph_updated")
            ev2 = recv_ws_until_type(ws2, "admin.graph_updated")
            assert ev1["version"] == 2 and ev2["version"] == 2
            assert ev1["flows"]["policy"]["dbscan_auto_link"] is False
            assert ev2["flows"]["policy"]["laya_timeout_s"] == 9.5

            # Stale expected_version=1 rejected with 409 Conflict
            jit2 = issue_admin_jit(client, adm1["access_token"])
            stale = client.post(
                "/api/admin/graph/flows",
                headers={**auth_headers(adm1["access_token"]), "X-JIT-Token": jit2},
                json={"dbscan_auto_link": True, "expected_version": 1},
            )
            assert stale.status_code == 409

            # Remote freeze broadcasts to both open consoles
            jit3 = issue_admin_jit(client, adm1["access_token"])
            rc = client.post(
                "/api/admin/remote/control",
                headers={**auth_headers(adm1["access_token"]), "X-JIT-Token": jit3},
                json={"command": "freeze", "note": "sync check"},
            )
            assert rc.status_code == 200
            rc1 = recv_ws_until_type(ws1, "admin.remote_control")
            rc2 = recv_ws_until_type(ws2, "admin.remote_control")
            assert rc1["version"] == 3 and rc2["version"] == 3
            assert rc2["flows"]["policy"]["remote_freeze"] is True

    # Verify config persisted directly in SQLite system_config & survives restart
    with sqlite3.connect(db_path) as conn:
        row = conn.execute("SELECT value FROM system_config WHERE key = 'admin_flows'").fetchone()
        assert row is not None

    main.configure_state_store(db_path)
    admin_control.admin_control.reset()
    main._reload_from_store()

    with TestClient(main.app) as restarted:
        adm1_again = login_as(restarted, "admin")
        graph_after = restarted.get("/api/admin/graph", headers=auth_headers(adm1_again["access_token"])).json()
        status_after = restarted.get("/api/admin/security/status", headers=auth_headers(adm1_again["access_token"])).json()
        assert graph_after["flows"]["version"] == 3
        assert graph_after["flows"]["policy"]["dbscan_auto_link"] is False
        assert graph_after["flows"]["policy"]["laya_timeout_s"] == 9.5
        assert graph_after["flows"]["policy"]["remote_freeze"] is True
        assert status_after["version"] == 3
