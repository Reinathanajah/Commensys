"""Backend tests for Admin CAD Broadcast Message spatial targeting, 3s grace window & Widget Envelope delivery."""

from __future__ import annotations

import time
from typing import Any

from fastapi.testclient import TestClient

from backend.app import auth_service, main, presence_service


def _create_logged_in_user(
    client: TestClient, *, username: str, display_name: str, email: str, phone: str, role: str = "reporter"
) -> dict[str, Any]:
    user = auth_service.auth_service.create_managed_user(
        username=username,
        password="Password123!",
        display_name=display_name,
        email=email,
        phone=phone,
        role=role,
        is_dummy=False,
    )
    login = client.post("/api/auth/login", json={"username_or_email": username, "password": "Password123!"})
    assert login.status_code == 200, login.text
    return {"user": user, "headers": {"Authorization": f"Bearer {login.json()['access_token']}"}}


def test_broadcast_spatial_3s_grace_sanitization_and_widget_envelope_delivery(tmp_path) -> None:
    main.configure_state_store(tmp_path / "broadcast.sqlite3")
    client = TestClient(main.app)

    admin = _create_logged_in_user(
        client,
        username="admin_bcast",
        display_name="Admin Broadcast",
        email="admin.bcast@commensys.test",
        phone="+6281234569900",
        role="admin",
    )
    near_u = _create_logged_in_user(
        client,
        username="near_user",
        display_name="Rani Dekat",
        email="near@commensys.test",
        phone="+6281234569901",
    )
    grace_u = _create_logged_in_user(
        client,
        username="grace_user",
        display_name="Budi Widget",
        email="grace@commensys.test",
        phone="+6281234569902",
    )
    far_u = _create_logged_in_user(
        client,
        username="far_user",
        display_name="Siti Jauh",
        email="far@commensys.test",
        phone="+6281234569903",
    )
    offline_u = _create_logged_in_user(
        client,
        username="off_user",
        display_name="Dedi Offline",
        email="off@commensys.test",
        phone="+6281234569904",
    )

    # Depok UI coordinates (-6.364, 106.828) vs Bandung (-6.917, 107.619)
    for rec, lat, lng in (
        (near_u, -6.3640, 106.8280),
        (grace_u, -6.3680, 106.8300),
        (far_u, -6.9175, 107.6191),
        (offline_u, -6.3650, 106.8290),
    ):
        res = client.post(
            "/api/presence/location",
            headers=rec["headers"],
            json={"latitude": lat, "longitude": lng, "location_source": "gps", "client_surface": "flutter_app"},
        )
        assert res.status_code == 200, res.text

    # grace_user closes app to check Widget (within 3s grace -> STILL ONLINE)
    assert client.post("/api/presence/offline", headers=grace_u["headers"], json={"client_surface": "flutter_app"}).status_code == 200
    # off_user went offline > 3s ago -> NOT ONLINE (privacy boundary)
    assert client.post("/api/presence/offline", headers=offline_u["headers"], json={"client_surface": "flutter_app"}).status_code == 200
    with presence_service.presence_service._lock:
        presence_service.presence_service._users[offline_u["user"]["id"]]["offline_at_epoch"] = time.time() - 10.0

    # Non-admin blocked
    assert (
        client.post(
            "/api/admin/broadcast-messages",
            headers=near_u["headers"],
            json={"message": "Unauthorized test"},
        ).status_code
        == 403
    )

    # Empty & overflow (> 500 chars) rejected
    assert (
        client.post("/api/admin/broadcast-messages", headers=admin["headers"], json={"message": "   "}).status_code
        == 422
    )
    assert (
        client.post("/api/admin/broadcast-messages", headers=admin["headers"], json={"message": "A" * 501}).status_code
        == 422
    )

    # Sub-city filter without outer_distance_m rejected
    assert (
        client.post(
            "/api/admin/broadcast-messages",
            headers=admin["headers"],
            json={
                "message": "Peringatan hujan deras",
                "district_id": "32.76.06",
                "district_name": "Beji",
                "regency_id": "32.76",
                "regency_name": "Kota Depok",
            },
        ).status_code
        == 422
    )

    # Auto-Locate + 5 km radius around Depok UI -> hits near_u + grace_u (3s grace), excludes far_u, offline_u, admin
    preview = client.post(
        "/api/admin/broadcast-messages/preview",
        headers=admin["headers"],
        json={
            "auto_locate_enabled": True,
            "center_lat": -6.3640,
            "center_lng": 106.8280,
            "radius_m": 5000,
            "location_label": "Lokasi Perangkat Aktif",
        },
    )
    assert preview.status_code == 200, preview.text
    p_data = preview.json()
    assert p_data["recipient_count"] == 2
    assert p_data["distance_km"] == "5"
    assert p_data["location_label"].lower() != "lokasi perangkat aktif"

    sent = client.post(
        "/api/admin/broadcast-messages",
        headers=admin["headers"],
        json={
            "message": "Waspada genangan di sekitar Margonda, hindari jalur bawah.",
            "auto_locate_enabled": True,
            "center_lat": -6.3640,
            "center_lng": 106.8280,
            "radius_m": 5000,
        },
    )
    assert sent.status_code == 200, sent.text
    s_data = sent.json()
    assert set(s_data["recipient_user_ids"]) == {near_u["user"]["id"], grace_u["user"]["id"]}

    # Verify Widget Envelope (/api/notifications) received message + unread flag for grace_u, and NOT for far_u or offline_u
    grace_feed = client.get("/api/notifications", headers=grace_u["headers"]).json()
    assert grace_feed["has_unread"] is True
    assert any(
        "Waspada genangan di sekitar Margonda" in str(m.get("text") or "")
        and m.get("sender_name") == "Admin Commensys"
        for m in grace_feed["messages"]
    )

    far_feed = client.get("/api/notifications", headers=far_u["headers"]).json()
    assert not any("Waspada genangan di sekitar Margonda" in str(m.get("text") or "") for m in far_feed["messages"])

    off_feed = client.get("/api/notifications", headers=offline_u["headers"]).json()
    assert not any("Waspada genangan di sekitar Margonda" in str(m.get("text") or "") for m in off_feed["messages"])

    # No filter -> broadcasts to ALL online users (near_u, grace_u, far_u), still excluding offline_u & admin
    all_sent = client.post(
        "/api/admin/broadcast-messages",
        headers=admin["headers"],
        json={"message": "Pemeliharaan sistem pukul 23:00 WIB."},
    )
    assert all_sent.status_code == 200, all_sent.text
    assert set(all_sent.json()["recipient_user_ids"]) == {
        near_u["user"]["id"],
        grace_u["user"]["id"],
        far_u["user"]["id"],
    }


def test_admin_direct_message_sanitization_delivery_and_isolation(tmp_path) -> None:
    main.configure_state_store(tmp_path / "direct_msg.sqlite3")
    client = TestClient(main.app)

    admin = _create_logged_in_user(
        client,
        username="admin_dm",
        display_name="Admin DM",
        email="admin.dm@commensys.test",
        phone="+6281234568800",
        role="admin",
    )
    target_u = _create_logged_in_user(
        client,
        username="dm_target_user",
        display_name="Ahmad Relawan",
        email="target.dm@commensys.test",
        phone="+6281234568801",
    )
    other_u = _create_logged_in_user(
        client,
        username="dm_other_user",
        display_name="Bima Lain",
        email="other.dm@commensys.test",
        phone="+6281234568802",
    )

    # Non-admin rejected
    assert (
        client.post(
            "/api/admin/direct-messages",
            headers=other_u["headers"],
            json={"target_user_id": target_u["user"]["id"], "message": "Halo"},
        ).status_code
        == 403
    )
    # Whitespace-only & >500 chars & missing target rejected
    assert (
        client.post(
            "/api/admin/direct-messages",
            headers=admin["headers"],
            json={"target_user_id": target_u["user"]["id"], "message": "   \n\t  "},
        ).status_code
        == 422
    )
    assert (
        client.post(
            "/api/admin/direct-messages",
            headers=admin["headers"],
            json={"target_user_id": target_u["user"]["id"], "message": "Z" * 501},
        ).status_code
        == 422
    )
    assert (
        client.post(
            "/api/admin/direct-messages",
            headers=admin["headers"],
            json={"target_user_id": "usr_nonexistent_dm", "message": "Halo"},
        ).status_code
        == 404
    )

    # Valid Direct Message arrives strictly on target user's Widget Envelope feed
    res = client.post(
        "/api/admin/direct-messages",
        headers=admin["headers"],
        json={"target_user_id": target_u["user"]["id"], "message": "Mohon segera merapat ke posko utara."},
    )
    assert res.status_code == 200, res.text
    body = res.json()
    assert body["ok"] is True
    assert body["target_user_id"] == target_u["user"]["id"]
    assert body["target_display_name"] == "Ahmad Relawan"

    target_feed = client.get("/api/notifications", headers=target_u["headers"]).json()
    assert target_feed["has_unread"] is True
    assert any(
        "Mohon segera merapat ke posko utara." in str(m.get("text") or "")
        and m.get("sender_name") == "Admin Commensys"
        and (m.get("direct_message_meta") or {}).get("direct_message_id") == body["direct_message_id"]
        for m in target_feed["messages"]
    )

    other_feed = client.get("/api/notifications", headers=other_u["headers"]).json()
    assert not any("Mohon segera merapat ke posko utara." in str(m.get("text") or "") for m in other_feed["messages"])


