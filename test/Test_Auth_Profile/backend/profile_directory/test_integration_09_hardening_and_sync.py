"""Hardening tests for INTEGRATION_09: WS presence/user sync, cache invalidation, phone/avatar validation, token rotation & incident cleanup."""

from __future__ import annotations

from typing import Any

from fastapi.testclient import TestClient

from backend.app import auth_service
from .conftest import auth_headers, login_as, register_and_verify_user

VALID_PNG_DATA_URI = (
    "data:image/png;base64,"
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
)


def _collect_ws_until(
    ws: Any,
    expected_types: set[str],
    *,
    max_frames: int = 20,
) -> set[str]:
    seen: set[str] = set()
    for _ in range(max_frames):
        frame = ws.receive_json()
        ftype = frame.get("type")
        if isinstance(ftype, str) and ftype:
            seen.add(ftype)
        if expected_types.issubset(seen):
            break
    return seen


def test_phone_conflict_409_avatar_mime_validation_bio_120_and_cache_invalidation(
    client: TestClient,
) -> None:
    """Enforces 08/+628 phone uniqueness (409), valid avatar data URI (422), 120-char bio ceiling, and directory cache invalidation."""
    u1 = register_and_verify_user(
        client,
        username="u1_dir_09",
        phone="081211112222",
        email="u1_dir_09@commensys.local",
        password="PassUser1_09!",
    )
    u2 = register_and_verify_user(
        client,
        username="u2_dir_09",
        phone="081322223333",
        email="u2_dir_09@commensys.local",
        password="PassUser2_09!",
    )
    h1, h2 = auth_headers(u1["access_token"]), auth_headers(u2["access_token"])

    # Warm directory micro-cache
    first_dir = client.get("/api/users/directory", headers=h1).json()
    assert any(item["username"] == "u1_dir_09" for item in first_dir)

    # Duplicate phone normalized across 08... vs +628... -> 409
    dup = client.patch("/api/auth/me", headers=h2, json={"phone": "+6281211112222"})
    assert dup.status_code == 409

    # Invalid avatar MIME/data -> 422
    bad_av = client.patch("/api/auth/me", headers=h1, json={"avatar_data": "https://evil.example/a.png"})
    assert bad_av.status_code == 422

    # Bio 120 chars succeeds; 121 chars -> 422; valid PNG avatar succeeds & invalidates cache
    ok = client.patch(
        "/api/auth/me",
        headers=h1,
        json={"display_name": "Nama Baru Cache09", "bio": "B" * 120, "avatar_data": VALID_PNG_DATA_URI},
    )
    assert ok.status_code == 200, ok.text
    assert ok.json()["user"]["bio"] == "B" * 120

    too_long = client.patch("/api/auth/me", headers=h1, json={"bio": "B" * 121})
    assert too_long.status_code == 422

    refreshed = client.get("/api/users/directory", headers=h2).json()
    u1_entry = next(item for item in refreshed if item["username"] == "u1_dir_09")
    assert u1_entry["display_name"] == "Nama Baru Cache09"
    assert u1_entry["avatar_data"] == VALID_PNG_DATA_URI


def test_change_password_returns_fresh_usable_token_and_surface_heartbeat_appears_online(
    client: TestClient,
) -> None:
    """Password change revokes old JWT while returning a usable fresh JWT; surface-only heartbeat projects online presence."""
    reg = register_and_verify_user(
        client,
        username="tokrot09",
        phone="+6281799001122",
        email="tokrot09@commensys.local",
        password="OldPassword09!",
    )
    old_tok = reg["access_token"]
    assert (
        client.post(
            "/api/auth/change-password",
            headers=auth_headers(old_tok),
            json={"current_password": "OldPassword09!", "new_password": "short"},
        ).status_code
        == 422
    )
    rot = client.post(
        "/api/auth/change-password",
        headers=auth_headers(old_tok),
        json={"current_password": "OldPassword09!", "new_password": "FreshPassword09!"},
    )
    assert rot.status_code == 200, rot.text
    body = rot.json()
    assert body["status"] == "password_updated"
    new_tok = body["access_token"]
    assert new_tok and new_tok != old_tok
    assert client.get("/api/auth/me", headers=auth_headers(old_tok)).status_code == 401
    assert client.get("/api/auth/me", headers=auth_headers(new_tok)).status_code == 200

    # Surface-only heartbeat (no coordinates) keeps user online in directory & live topology graph
    hb = client.post("/api/presence/heartbeat", headers=auth_headers(new_tok), json={"client_surface": "flutter_app"})
    assert hb.status_code == 200
    entries = client.get("/api/users/directory", headers=auth_headers(new_tok)).json()
    me = next(item for item in entries if item["username"] == "tokrot09")
    assert me["is_online"] is True
    assert me["latitude"] is None


def test_ws_sync_multi_volunteer_delete_cleanup_and_suspend_releases_orphan_incident(
    client: TestClient,
) -> None:
    """Profile/logout/delete emit WS frames; delete keeps peer responder; admin suspend cancels orphan open SOS."""
    admin = login_as(client, "admin")
    vol1 = login_as(client, "volunteer")
    adm_h, v1_h = auth_headers(admin["access_token"]), auth_headers(vol1["access_token"])

    v2 = register_and_verify_user(
        client,
        username="vol_cleanup_09",
        phone="+6281588990011",
        email="vol_cleanup_09@commensys.local",
        password="VolCleanup09!",
    )
    v2_id = v2["user"]["id"]
    auth_service.auth_service.update_managed_user(v2_id, dummy_only=False, role="volunteer")
    v2_login = client.post("/api/auth/login", json={"username_or_email": "vol_cleanup_09", "password": "VolCleanup09!"}).json()
    v2_h = auth_headers(v2_login["access_token"])

    # Open SOS & have both vol1 + vol2 accept it
    rep = login_as(client, "reporter")
    inc_resp = client.post(
        "/api/incidents",
        headers=auth_headers(rep["access_token"]),
        json={"title": "Multi Responder Test", "description": "Butuh 2 relawan", "category": "medis", "severity": "high", "location_source": "gps", "latitude": -6.365, "longitude": 106.827},
    )
    assert inc_resp.status_code == 201
    inc_id = inc_resp.json()["id"]
    assert client.post(f"/api/incidents/{inc_id}/accept", headers=v1_h, json={}).status_code == 200
    assert client.post(f"/api/incidents/{inc_id}/accept", headers=v2_h, json={}).status_code == 200

    # Connect admin WS & update/logout/delete v2 -> peer vol1 remains accepted
    with client.websocket_connect(f"/ws/alerts?token={admin['access_token']}") as ws:
        assert client.patch("/api/auth/me", headers=v2_h, json={"display_name": "Vol2 Live Sync"}).status_code == 200
        assert client.request("DELETE", "/api/auth/me", headers=v2_h, json={"password": "VolCleanup09!"}).status_code == 200
        types = _collect_ws_until(ws, {"admin.users_updated", "presence.offline"})
        assert "admin.users_updated" in types
        assert "presence.offline" in types

    incidents = client.get("/api/incidents", headers=v1_h).json()
    shared_inc = next(i for i in incidents if i["id"] == inc_id)
    assert shared_inc["status"] == "accepted"
    assert vol1["user"]["id"] in shared_inc["accepted_volunteer_ids"]
    assert v2_id not in shared_inc["accepted_volunteer_ids"]

    # Suspended reporter cancels orphan open SOS broadcast
    bad_rep = register_and_verify_user(
        client, username="badrep09", phone="+6281577665544", email="badrep09@commensys.local", password="BadRepPass09!"
    )
    bad_h = auth_headers(bad_rep["access_token"])
    bad_inc = client.post(
        "/api/incidents",
        headers=bad_h,
        json={"title": "Orphan SOS", "description": "Laporan spam", "category": "keamanan", "severity": "low", "location_source": "gps", "latitude": -6.36, "longitude": 106.82},
    ).json()
    rpt_resp = client.post(
        "/api/reported-accounts",
        headers=auth_headers(rep["access_token"]),
        json={"target_identifier": "badrep09", "target_user_id": bad_rep["user"]["id"], "reason": "Spam SOS berulang palsu"},
    )
    assert rpt_resp.status_code in (200, 201), rpt_resp.text
    rpt = rpt_resp.json()
    susp = client.patch(f"/api/reported-accounts/{rpt['reportId']}", headers=adm_h, json={"status": "Suspended"})
    assert susp.status_code == 200
    all_inc = client.get("/api/incidents", headers=adm_h).json()
    cancelled = next(i for i in all_inc if i["id"] == bad_inc["id"])
    assert cancelled["status"] == "cancelled"
