from __future__ import annotations
import os

from fastapi.testclient import TestClient

from backend.app import presence_service
from backend.app.main import app

from .conftest import auth_hdr, get_jit, login, recv_until_bounded


def test_dummy_user_crud_other_end_dispatch_and_cascading_cleanup(isolated_env) -> None:
    with TestClient(app) as client:
        admin_token, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        rep_token, _ = login(client, "wahibjosh", "joshwahib")

        # Non-admin blocked from user management endpoints
        assert client.get("/api/users", headers=auth_hdr(rep_token)).status_code == 403
        assert (
            client.post(
                "/api/users",
                headers=auth_hdr(rep_token),
                json={"username": "rogue_dummy", "password": "secret123", "role": "volunteer"},
            ).status_code
            == 403
        )

        # Create real dummy volunteer with initial map coordinates
        created = client.post(
            "/api/users",
            headers=auth_hdr(admin_token),
            json={
                "username": "dummy_vol_live",
                "password": "dummyPass2026!",
                "display_name": "Relawan Dummy 04",
                "role": "volunteer",
                "phone": "081234567890",
                "initial_lat": -6.361,
                "initial_lng": 106.822,
                "verified": True,
            },
        )
        assert created.status_code == 201, created.text
        dummy_id = created.json()["id"]
        assert created.json()["is_dummy"] is True
        assert "password_hash" not in created.json()
        # Initial lat/lng seeds live presence right after dummy user creation
        seeded_presence = presence_service.presence_service.get_raw_entry(dummy_id)
        assert seeded_presence is not None
        assert seeded_presence["latitude"] == -6.361
        assert seeded_presence["longitude"] == 106.822

        # Duplicate username or phone returns 409 Conflict
        dup = client.post(
            "/api/users",
            headers=auth_hdr(admin_token),
            json={"username": "dummy_vol_live", "password": "otherPass2026!", "role": "volunteer"},
        )
        assert dup.status_code == 409
        dup_phone = client.post(
            "/api/users",
            headers=auth_hdr(admin_token),
            json={"username": "dummy_vol_phone_dup", "password": "otherPass2026!", "role": "volunteer", "phone": "081234567890"},
        )
        assert dup_phone.status_code == 409

        # Dummy user logs in via real auth endpoint & serves other-end dispatch
        dummy_token, logged_id = login(client, "dummy_vol_live", "dummyPass2026!")
        assert logged_id == dummy_id

        sos = client.post(
            "/api/sos",
            headers=auth_hdr(rep_token),
            json={"latitude": -6.365, "longitude": 106.827, "accuracy_m": 8.0, "description": "SOS untuk dummy", "location_source": "gps"},
        ).json()
        ticket_id = sos["id"]
        jit = get_jit(client, admin_token, os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        assert (
            client.post(
                f"/api/incidents/{ticket_id}/offer",
                headers=auth_hdr(admin_token, jit=jit),
                json={"volunteer_ref": dummy_id},
            ).status_code
            == 200
        )
        assert client.post(f"/api/incidents/{ticket_id}/accept", headers=auth_hdr(dummy_token)).status_code == 200

        # Dummy polls /api/eta with JWT -> auto-updates presence visible to Reporter!
        eta = client.get(
            f"/api/eta?incident_id={ticket_id}&from_lat=-6.362&from_lng=106.824",
            headers=auth_hdr(dummy_token),
        )
        assert eta.status_code == 200
        tracked = client.get(f"/api/incidents/{ticket_id}/responder-location", headers=auth_hdr(rep_token)).json()
        assert tracked["assigned"] is True
        assert tracked["responder_name"] == "Relawan Dummy 04"
        assert tracked["latitude"] == -6.362

        # Admin edits dummy profile + password
        patched = client.patch(
            f"/api/users/{dummy_id}",
            headers=auth_hdr(admin_token),
            json={"display_name": "Relawan Dummy Edited", "password": "newDummyPass2026!", "initial_lat": -6.363},
        )
        assert patched.status_code == 200
        assert patched.json()["display_name"] == "Relawan Dummy Edited"

        # Old password rejected, new password works
        assert client.post("/api/auth/login", json={"username_or_email": "dummy_vol_live", "password": "dummyPass2026!"}).status_code == 401
        dummy_token_v2, _ = login(client, "dummy_vol_live", "newDummyPass2026!")

        # Canonical seed accounts protected against casual deletion
        assert client.delete("/api/admin/dummy-users/usr_vol_ahmad", headers=auth_hdr(admin_token)).status_code == 403
        assert client.delete("/api/users/usr_vol_ahmad", headers=auth_hdr(admin_token)).status_code == 400

        # Delete dummy while Reporter WS listens -> presence.offline broadcast, presence cleared, tokens revoked
        with client.websocket_connect(f"/ws/alerts?token={rep_token}") as rep_ws:
            deleted = client.delete(f"/api/users/{dummy_id}", headers=auth_hdr(admin_token))
            assert deleted.status_code == 200
            offline_frame = recv_until_bounded(
                rep_ws,
                "presence.offline",
                predicate=lambda f: f.get("user_id") == dummy_id,
            )
            assert offline_frame["user_id"] == dummy_id

        assert presence_service.presence_service.get_raw_entry(dummy_id) is None
        assert client.get("/api/auth/me", headers=auth_hdr(dummy_token)).status_code == 401
        assert client.get("/api/auth/me", headers=auth_hdr(dummy_token_v2)).status_code == 401
        assert client.post("/api/auth/login", json={"username_or_email": "dummy_vol_live", "password": "newDummyPass2026!"}).status_code == 401
