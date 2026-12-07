"""Backend API contract tests for CAD Find User directory & direct SYSTEM-DIRECTORY calls."""

from __future__ import annotations

from typing import Any

from fastapi.testclient import TestClient

from backend.app import auth_service, main


def _register_user(
    client: TestClient, *, username: str, display_name: str, email: str, phone: str
) -> dict[str, Any]:
    created = auth_service.auth_service.create_managed_user(
        username=username,
        password="Password123!",
        display_name=display_name,
        email=email,
        phone=phone,
        role="reporter",
        is_dummy=False,
    )
    login = client.post(
        "/api/auth/login",
        json={"username_or_email": username, "password": "Password123!"},
    )
    assert login.status_code == 200, login.text
    return {"user": created, "access_token": login.json()["access_token"]}


def test_admin_find_user_directory_search_call_and_delete(tmp_path) -> None:
    main.configure_state_store(tmp_path / "find-user.sqlite3")
    client = TestClient(main.app)

    admin = auth_service.auth_service.create_managed_user(
        username="admin_finder",
        password="AdminPassword123!",
        display_name="Admin Finder",
        role="admin",
        is_dummy=False,
    )
    admin_login = client.post(
        "/api/auth/login",
        json={"username_or_email": admin["username"], "password": "AdminPassword123!"},
    )
    assert admin_login.status_code == 200, admin_login.text
    admin_headers = {"Authorization": f"Bearer {admin_login.json()['access_token']}"}

    u1 = _register_user(
        client, username="rina_siaga", display_name="Rina Kusuma", email="rina@commensys.test", phone="+6281234567801"
    )
    u2 = _register_user(
        client, username="budi_relawan", display_name="Budi Santoso", email="budi@commensys.test", phone="+6281234567802"
    )
    user_headers = {"Authorization": f"Bearer {u1['access_token']}"}

    forbidden = client.get("/api/admin/users", headers=user_headers)
    assert forbidden.status_code == 403

    listing = client.get("/api/admin/users", headers=admin_headers)
    assert listing.status_code == 200, listing.text
    rows = listing.json()
    ids = {row["userId"] for row in rows}
    assert u1["user"]["id"] in ids
    assert u2["user"]["id"] in ids
    assert admin["id"] not in ids

    rina_row = next(row for row in rows if row["userId"] == u1["user"]["id"])
    assert rina_row["displayName"] == "Rina Kusuma"
    assert rina_row["email"] == "rina@commensys.test"
    assert rina_row["canDeleteUser"] is True
    assert "requestTicketCount" in rina_row
    assert "volunteeringDoneCount" in rina_row
    assert "reportedAccu" in rina_row
    assert "joinedIn" in rina_row

    filtered = client.get("/api/admin/users", params={"q": "budi"}, headers=admin_headers)
    assert filtered.status_code == 200
    assert [row["userId"] for row in filtered.json()] == [u2["user"]["id"]]

    call_res = client.post(
        f"/api/incidents/SYSTEM-DIRECTORY/calls/{u2['user']['id']}/signal?surface=admin_web",
        headers=admin_headers,
        json={
            "signalType": "offer",
            "callId": "call_find_user_1",
            "nonce": "nonce_find_user_1",
            "mediaType": "video",
            "payload": {"sdp": {"type": "offer", "sdp": "v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n"}},
        },
    )
    assert call_res.status_code == 200, call_res.text
    assert call_res.json()["delivered"] is True

    polled = client.get("/api/calls/signals", headers={"Authorization": f"Bearer {u2['access_token']}"})
    assert polled.status_code == 200
    packets = polled.json()["signals"]
    assert len(packets) == 1
    assert packets[0]["caller_name"] == "Commenmin"
    assert packets[0]["event_id"] == "SYSTEM-DIRECTORY"
    assert packets[0]["media_type"] == "video"

    del_res = client.delete(f"/api/users/{u2['user']['id']}?force=true", headers=admin_headers)
    assert del_res.status_code == 200, del_res.text

    after = client.get("/api/admin/users", headers=admin_headers)
    assert after.status_code == 200
    assert u2["user"]["id"] not in {row["userId"] for row in after.json()}

