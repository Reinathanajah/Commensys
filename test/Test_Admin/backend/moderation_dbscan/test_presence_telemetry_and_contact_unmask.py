from __future__ import annotations
import os

from pathlib import Path
import time

import pytest
from fastapi.testclient import TestClient

from backend.app import auth_service, main
from backend.app.presence import service as presence_mod
from backend.app.presence import projection as surface_tracker
from .conftest import auth_hdr, login, recv_until_bounded


def test_multi_surface_telemetry_aggregation_ttl_and_ws_updates(
    isolated_07_env: Path, monkeypatch: pytest.MonkeyPatch
):
    with TestClient(main.app) as client:
        rep_tok, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        vol_tok, _ = login(client, "ahmad@commensys.local", "ahmadrelawan2026")
        admin_tok, admin_user = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        rep_h, vol_h, admin_h = auth_hdr(rep_tok), auth_hdr(vol_tok), auth_hdr(admin_tok)

        # Non-admin denied telemetry endpoint.
        assert client.get("/api/telemetry/presence", headers=rep_h).status_code == 403
        assert client.get("/api/telemetry/presence", headers=vol_h).status_code == 403

        base_epoch = time.time()
        monkeypatch.setattr(presence_mod.time, "time", lambda: base_epoch)
        monkeypatch.setattr(surface_tracker.time, "time", lambda: base_epoch)

        with client.websocket_connect(f"/ws/alerts?token={admin_tok}") as ws:
            # 1) Reporter active on Flutter App + Android Widget (exact payload from VolunteerWidgetTelemetry.kt).
            r1 = client.post(
                "/api/presence/heartbeat",
                json={"client_surface": "flutter_app", "device_id": "flutter-phone-1"},
                headers=rep_h,
            )
            assert r1.status_code == 200
            recv_until_bounded(ws, "telemetry.presence_updated", predicate=lambda f: f.get("online_total") == 1)

            r2 = client.post(
                "/api/presence/heartbeat",
                json={"client_surface": "android_widget", "device_id": "android-home-widget"},
                headers=rep_h,
            )
            assert r2.status_code == 200
            # 2) Volunteer active on Android Widget + Volunteer Web; Admin on Admin Web.
            assert client.post(
                "/api/presence/heartbeat",
                json={"client_surface": "android_widget", "device_id": "android-home-widget"},
                headers=vol_h,
            ).status_code == 200
            assert client.post(
                "/api/presence/heartbeat",
                json={"client_surface": "volunteer_web", "device_id": "web-8081"},
                headers=vol_h,
            ).status_code == 200
            assert client.post(
                "/api/presence/heartbeat",
                json={"client_surface": "admin_web", "device_id": "cad-1880"},
                headers=admin_h,
            ).status_code == 200

        snap = client.get("/api/telemetry/presence", headers=admin_h).json()
        total_users = len(auth_service.auth_service.list_user_ids())
        assert snap["online_total"] == 3
        assert snap["online_reporters"] == 1
        assert snap["online_volunteers"] == 1
        assert snap["online_admins"] == 1
        assert snap["active_sessions"] == 5
        assert isinstance(snap["session_summaries"], list) and len(snap["session_summaries"]) == 5
        assert snap["offline_known"] == max(total_users - 3, 0)
        assert snap["by_surface"] == {
            "flutter_app": 1,
            "android_widget": 2,
            "volunteer_web": 1,
            "admin_web": 1,
        }

        # Advance virtual time by 120s: flutter_app / volunteer_web / admin_web (90s TTL) expire,
        # while android_widget (900s TTL) remains active.
        monkeypatch.setattr(surface_tracker.time, "time", lambda: base_epoch + 120.0)
        mid_snap = client.get("/api/telemetry/presence", headers=admin_h).json()
        assert mid_snap["online_total"] == 2
        assert mid_snap["by_surface"]["flutter_app"] == 0
        assert mid_snap["by_surface"]["volunteer_web"] == 0
        assert mid_snap["by_surface"]["admin_web"] == 0
        assert mid_snap["by_surface"]["android_widget"] == 2

        # Widget removal sends explicit POST /api/presence/offline with client_surface=android_widget.
        assert client.post(
            "/api/presence/offline",
            json={"client_surface": "android_widget", "device_id": "android-home-widget"},
            headers=rep_h,
        ).status_code == 200
        after_off = client.get("/api/telemetry/presence", headers=admin_h).json()
        assert after_off["online_reporters"] == 0
        assert after_off["online_volunteers"] == 1
        assert after_off["by_surface"]["android_widget"] == 1

        # Advance past 900s: volunteer's android_widget expires cleanly -> zero stale online users.
        monkeypatch.setattr(surface_tracker.time, "time", lambda: base_epoch + 905.0)
        expired_snap = client.get("/api/telemetry/presence", headers=admin_h).json()
        assert expired_snap["online_total"] == 0
        assert expired_snap["active_sessions"] == 0


def test_public_view_anti_mock_and_audited_contact_unmask(isolated_07_env: Path):
    with TestClient(main.app) as client:
        rep_tok, rep_user = login(client, "wahibjosh@gmail.com", "joshwahib")
        admin_tok, admin_user = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        rep_h, admin_h = auth_hdr(rep_tok), auth_hdr(admin_tok)

        created = client.post(
            "/api/incidents",
            json={
                "title": "Butuh bantuan evakuasi ringan",
                "description": "Pengunjung terkilir di lantai 2 perpustakaan.",
                "category": "medical",
                "latitude": -6.364,
                "longitude": 106.829,
                "location_source": "manual",
            },
            headers=rep_h,
        )
        assert created.status_code == 201
        inc = created.json()
        # Public view must never leak phone nor invent hardcoded 0812-9844-8790.
        assert inc["reporter_phone"] is None
        assert inc.get("reporter_phone_masked") is None
        assert inc["photo_url"] is None
        assert inc["voice_url"] is None

        # Non-admin denied PII unmask, and incident list keeps full phone omitted.
        rep_list = client.get("/api/incidents", headers=rep_h).json()
        assert next(i for i in rep_list if i["id"] == inc["id"]).get("reporter_phone_masked") is None
        assert client.post(f"/api/incidents/{inc['id']}/contact-access", headers=rep_h).status_code == 403

        # Admin incident read provides redacted +62 prefix preview only while reporter_phone remains None.
        admin_item = next(i for i in client.get("/api/incidents", headers=admin_h).json() if i["id"] == inc["id"])
        assert admin_item["reporter_phone"] is None
        if rep_user.get("phone"):
            assert admin_item["reporter_phone_masked"] and "•" in admin_item["reporter_phone_masked"]
        from backend.app.routers.user_relations_router import mask_indonesian_phone_prefix  # noqa: PLC0415

        assert mask_indonesian_phone_prefix("+628111234567") == "+62 811•••••••"
        assert mask_indonesian_phone_prefix("08111234567") == "+62 811•••••••"

        unmask = client.post(f"/api/incidents/{inc['id']}/contact-access", headers=admin_h)
        assert unmask.status_code == 200
        body = unmask.json()
        assert body["incident_id"] == inc["id"]
        assert body["reporter_phone"] == rep_user.get("phone")
        assert body["reporter_email"] == rep_user.get("email")
        assert body["reporter_phone"] != "0812-9844-8790"

        audits = client.get(f"/api/audit?incident_id={inc['id']}", headers=admin_h).json()
        assert any(e["action"] == "contact_unmask" and e["actor"] == admin_user["id"] for e in audits)

    # Audit log persists across SQLite reload.
    main.configure_state_store(isolated_07_env)
    with TestClient(main.app) as client2:
        admin_tok2, _ = login(client2, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        persisted_audits = client2.get(f"/api/audit?incident_id={inc['id']}", headers=auth_hdr(admin_tok2)).json()
        assert any(e["action"] == "contact_unmask" for e in persisted_audits)
