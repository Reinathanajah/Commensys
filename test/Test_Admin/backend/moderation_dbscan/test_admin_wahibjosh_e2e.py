"""Full-scenario isolated E2E verification for Find User + Broadcast Message targeting wahibjosh@gmail.com."""

from __future__ import annotations

import time
from typing import Any

from fastapi.testclient import TestClient

from backend.app import auth_service, main, presence_service
from backend.app.auth import email_mailer


def test_wahibjosh_full_admin_find_user_broadcast_resend_delete_and_restore(tmp_path) -> None:
    main.configure_state_store(tmp_path / "wahibjosh-e2e.sqlite3")
    client = TestClient(main.app)

    sent_emails: list[dict[str, Any]] = []
    prev_sender = email_mailer._CUSTOM_SENDER
    email_mailer._CUSTOM_SENDER = lambda payload: (sent_emails.append(dict(payload)), "resend_test_id_01")[1]
    try:
        admin = auth_service.auth_service.create_managed_user(
            username="admin_e2e_wahib",
            password="AdminPassword123!",
            display_name="Admin Commensys",
            role="admin",
            is_dummy=False,
        )
        adm_login = client.post(
            "/api/auth/login",
            json={"username_or_email": admin["username"], "password": "AdminPassword123!"},
        )
        assert adm_login.status_code == 200, adm_login.text
        adm_headers = {"Authorization": f"Bearer {adm_login.json()['access_token']}"}

        existing_wahib = auth_service.auth_service.find_user("wahibjosh")
        if existing_wahib is not None:
            wahib = auth_service.auth_service.update_managed_user(
                existing_wahib["id"],
                display_name="Wahib Josh",
                email="wahibjosh@gmail.com",
                password="WahibPassword123!",
                dummy_only=False,
            )
        else:
            wahib = auth_service.auth_service.create_managed_user(
                username="wahibjosh",
                password="WahibPassword123!",
                display_name="Wahib Josh",
                email="wahibjosh@gmail.com",
                phone="+6281234567799",
                role="reporter",
                is_dummy=False,
            )
        wahib_login = client.post(
            "/api/auth/login",
            json={"username_or_email": "wahibjosh@gmail.com", "password": "WahibPassword123!"},
        )
        assert wahib_login.status_code == 200, wahib_login.text
        wahib_headers = {"Authorization": f"Bearer {wahib_login.json()['access_token']}"}

        # 1. Wahib submits live presence in Depok & creates an active event
        pres = client.post(
            "/api/presence/location",
            headers=wahib_headers,
            json={"latitude": -6.3642, "longitude": 106.8286, "location_source": "gps", "client_surface": "flutter_app"},
        )
        assert pres.status_code == 200, pres.text

        ev = client.post(
            "/api/incidents",
            headers=wahib_headers,
            json={
                "title": "Lampu Jalan Padam Margonda",
                "description": "Penerangan jalan padam sepanjang 200 meter.",
                "category": "facility",
                "latitude": -6.3642,
                "longitude": 106.8286,
                "location_name": "Beji, Kota Depok, Jawa Barat",
                "location_source": "gps",
                "severity": "P3",
                "reporter_name": "Wahib Josh",
            },
        )
        assert ev.status_code == 201, ev.text
        inc_id = ev.json()["id"]

        # 2. Find User lookup & profile parity
        found = client.get("/api/admin/users", params={"q": "wahibjosh@gmail.com"}, headers=adm_headers)
        assert found.status_code == 200, found.text
        rows = found.json()
        assert len(rows) == 1
        profile = rows[0]
        assert profile["userId"] == wahib["id"]
        assert profile["displayName"] == "Wahib Josh"
        assert profile["email"] == "wahibjosh@gmail.com"
        assert profile["isOnline"] is True
        assert profile["requestTicketCount"] >= 1
        assert profile["canDeleteUser"] is True

        # 3. Direct Admin Call (Voice & Video) via SYSTEM-DIRECTORY without needing ticket/report
        for idx, mode in enumerate(("voice", "video"), start=1):
            call_res = client.post(
                f"/api/incidents/SYSTEM-DIRECTORY/calls/{wahib['id']}/signal?surface=admin_web",
                headers=adm_headers,
                json={
                    "signalType": "offer",
                    "callId": f"call_wahib_{idx}",
                    "nonce": f"nonce_wahib_{idx}",
                    "mediaType": mode,
                    "payload": {"sdp": {"type": "offer", "sdp": "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n"}},
                },
            )
            assert call_res.status_code == 200, call_res.text
            assert call_res.json()["delivered"] is True
            # Hangup so next call lock clears cleanly
            hang = client.post(
                f"/api/incidents/SYSTEM-DIRECTORY/calls/{wahib['id']}/signal?surface=admin_web",
                headers=adm_headers,
                json={
                    "signalType": "hangup",
                    "callId": f"call_wahib_{idx}",
                    "nonce": f"nonce_wahib_end_{idx}",
                    "mediaType": mode,
                    "payload": {},
                },
            )
            assert hang.status_code == 200, hang.text

        # 4. Broadcast Message: Auto-Locate radius 5 km -> arrives in Wahib's Widget Envelope
        bcast_online = client.post(
            "/api/admin/broadcast-messages",
            headers=adm_headers,
            json={
                "message": "Info Commensys: Hujan deras di Depok, harap berhati-hati.",
                "auto_locate_enabled": True,
                "center_lat": -6.3640,
                "center_lng": 106.8280,
                "radius_m": 5000,
            },
        )
        assert bcast_online.status_code == 200, bcast_online.text
        assert wahib["id"] in bcast_online.json()["recipient_user_ids"]

        # 5. Wahib closes app to check Widget -> within 3s grace window STILL receives Broadcast!
        off = client.post("/api/presence/offline", headers=wahib_headers, json={"client_surface": "flutter_app"})
        assert off.status_code == 200
        bcast_grace = client.post(
            "/api/admin/broadcast-messages",
            headers=adm_headers,
            json={"message": "Pesan jeda 3 detik menuju Widget Envelope."},
        )
        assert bcast_grace.status_code == 200, bcast_grace.text
        assert wahib["id"] in bcast_grace.json()["recipient_user_ids"]

        # Verify BOTH broadcast messages appear in Wahib's Widget Envelope with has_unread=True
        widget_feed = client.get("/api/notifications", headers=wahib_headers).json()
        assert widget_feed["has_unread"] is True
        texts = [str(m.get("text") or "") for m in widget_feed["messages"]]
        assert any("Hujan deras di Depok" in t for t in texts)
        assert any("Pesan jeda 3 detik menuju Widget Envelope." in t for t in texts)

        # 6. > 3s offline -> privacy boundary excludes Wahib
        with presence_service.presence_service._lock:
            presence_service.presence_service._users[wahib["id"]]["offline_at_epoch"] = time.time() - 8.0
        bcast_after = client.post(
            "/api/admin/broadcast-messages",
            headers=adm_headers,
            json={"message": "Tidak boleh terkirim ke user offline >3 detik."},
        )
        assert bcast_after.status_code == 200
        assert wahib["id"] not in bcast_after.json()["recipient_user_ids"]

        # 7. Delete Account from Find User -> purges incident, removes user, & dispatches Resend email
        del_res = client.delete(f"/api/users/{wahib['id']}?force=true", headers=adm_headers)
        assert del_res.status_code == 200, del_res.text
        assert inc_id in del_res.json()["purged_incident_ids"]

        after_del = client.get("/api/admin/users", params={"q": "wahibjosh@gmail.com"}, headers=adm_headers)
        assert after_del.status_code == 200
        assert after_del.json() == []
        assert any(
            "wahibjosh@gmail.com" in (mail.get("to") if isinstance(mail.get("to"), list) else [mail.get("to")])
            for mail in sent_emails
        ), f"Expected Resend deletion email to wahibjosh@gmail.com, got: {sent_emails}"

        # 8. Restore wahibjosh@gmail.com cleanly in isolated test store
        with auth_service.auth_service._lock:
            auth_service.auth_service._deleted_email_cooldowns.pop("wahibjosh@gmail.com", None)
        restored = auth_service.auth_service.create_managed_user(
            username="wahibjosh",
            password="WahibPassword123!",
            display_name="Wahib Josh",
            email="wahibjosh@gmail.com",
            phone="+6281234567799",
            role="reporter",
            is_dummy=False,
        )
        assert restored["email"] == "wahibjosh@gmail.com"
        relisted = client.get("/api/admin/users", params={"q": "wahibjosh@gmail.com"}, headers=adm_headers)
        assert len(relisted.json()) == 1
    finally:
        email_mailer._CUSTOM_SENDER = prev_sender

