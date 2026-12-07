"""Babak 3 backend contracts: Lego DB closure on hangup, LiveKit leave handoff, and delete-user call eviction."""

from __future__ import annotations

from types import SimpleNamespace

from fastapi.testclient import TestClient
from pydantic import SecretStr

from backend.app import auth_service, main
from backend.app.calls import group_sessions as gs_mod


def _create_logged_in_user(
    client: TestClient, *, username: str, display_name: str, phone: str, role: str = "reporter"
) -> tuple[str, dict[str, str]]:
    user = auth_service.auth_service.create_managed_user(
        username=username,
        password="Password123!",
        display_name=display_name,
        email=f"{username}@commensys.test",
        phone=phone,
        role=role,
        is_dummy=False,
    )
    login = client.post("/api/auth/login", json={"username_or_email": username, "password": "Password123!"})
    assert login.status_code == 200, login.text
    return str(user["id"]), {"Authorization": f"Bearer {login.json()['access_token']}"}


def _configure_fake_livekit(monkeypatch) -> None:
    fake_settings = SimpleNamespace(
        livekit_url="wss://commensys-babak3.livekit.cloud",
        livekit_api_key=SecretStr("API_BABAK3_KEY"),
        livekit_api_secret=SecretStr("babak3-test-livekit-signing-secret-32bytes"),
    )
    monkeypatch.setattr(gs_mod, "get_settings", lambda: fake_settings)


def test_merged_lego_group_closes_in_db_and_emits_livekit_leave_on_member_hangup(tmp_path, monkeypatch) -> None:
    main.configure_state_store(tmp_path / "babak3-lego-hangup.sqlite3")
    client = TestClient(main.app)
    _configure_fake_livekit(monkeypatch)

    admin_id, adm_h = _create_logged_in_user(
        client, username="adm_b3_h", display_name="Admin B3", phone="+628117770101", role="admin"
    )
    u1_id, u1_h = _create_logged_in_user(client, username="u1_b3_h", display_name="Warga 1", phone="+628117770102")
    u2_id, u2_h = _create_logged_in_user(client, username="u2_b3_h", display_name="Warga 2", phone="+628117770103")
    u3_id, u3_h = _create_logged_in_user(client, username="u3_b3_h", display_name="Warga 3", phone="+628117770104")

    for cid, uid, uh in (("cb3_1", u1_id, u1_h), ("cb3_2", u2_id, u2_h), ("cb3_3", u3_id, u3_h)):
        r_off = client.post(
            f"/api/incidents/SYSTEM-DIRECTORY/calls/{uid}/signal?surface=admin_web",
            headers=adm_h,
            json={"signalType": "offer", "callId": cid, "nonce": f"no_{cid}", "mediaType": "video", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
        )
        assert r_off.status_code == 200, r_off.text
        r_ans = client.post(
            f"/api/incidents/SYSTEM-DIRECTORY/calls/{admin_id}/signal",
            headers=uh,
            json={"signalType": "answer", "callId": cid, "nonce": f"na_{cid}", "mediaType": "video", "payload": {"sdp": {"type": "answer", "sdp": "v=0"}}},
        )
        assert r_ans.status_code == 200, r_ans.text

    merge = client.post(
        "/api/calls/sessions/merge?surface=admin_web",
        headers=adm_h,
        json={"groupId": "grp_b3", "sessionIds": ["cb3_1", "cb3_2", "cb3_3"]},
    )
    assert merge.status_code == 200, merge.text
    merged = merge.json()["session"]
    assert merged["id"] == "lego_grp_b3"
    assert merged["transport_mode"] == "livekit"
    assert merged["media_type"] == "video"

    client.get("/api/calls/signals", headers=u1_h)
    client.get("/api/calls/signals", headers=u2_h)
    client.get("/api/calls/signals", headers=u3_h)

    # First peer hangs up -> group shrinks from 3 remote to 2 remote, remains active
    h3 = client.post(
        f"/api/incidents/SYSTEM-DIRECTORY/calls/{admin_id}/signal",
        headers=u3_h,
        json={"signalType": "hangup", "callId": "cb3_3", "nonce": "nh_b3_3", "mediaType": "video", "payload": {}},
    )
    assert h3.status_code == 200, h3.text
    grp_after_h3 = client.get("/api/calls/sessions/lego_grp_b3?surface=admin_web", headers=adm_h).json()["session"]
    assert grp_after_h3["status"] == "active"
    assert set(grp_after_h3["source_session_ids"]) == {"cb3_1", "cb3_2"}

    # Second peer hangs up -> group dissolves to ended (preserving video), cb3_1 restored standalone + livekit_leave
    h2 = client.post(
        f"/api/incidents/SYSTEM-DIRECTORY/calls/{admin_id}/signal",
        headers=u2_h,
        json={"signalType": "hangup", "callId": "cb3_2", "nonce": "nh_b3_2", "mediaType": "video", "payload": {}},
    )
    assert h2.status_code == 200, h2.text
    grp_ended = client.get("/api/calls/sessions/lego_grp_b3?surface=admin_web", headers=adm_h).json()["session"]
    assert grp_ended["status"] == "ended"
    assert grp_ended["ended_at"] is not None
    assert grp_ended["media_type"] == "video"

    s1 = client.get("/api/calls/sessions/cb3_1?surface=admin_web", headers=adm_h).json()["session"]
    assert s1["status"] == "active"
    assert s1["transport_mode"] == "p2p"
    assert s1["merged_into_session_id"] is None
    assert s1["media_type"] == "video"

    u1_sigs = client.get("/api/calls/signals", headers=u1_h).json()["signals"]
    assert any(p["signal_type"] == "livekit_leave" and p["call_id"] == "cb3_1" for p in u1_sigs)


def test_permanent_user_delete_ends_active_call_sessions_purges_incidents_and_revokes_jwt(tmp_path, monkeypatch) -> None:
    main.configure_state_store(tmp_path / "babak3-delete-evict.sqlite3")
    client = TestClient(main.app)
    _configure_fake_livekit(monkeypatch)

    admin_id, adm_h = _create_logged_in_user(
        client, username="adm_b3_del", display_name="Admin Del", phone="+628117770201", role="admin"
    )
    u1_id, u1_h = _create_logged_in_user(client, username="u1_b3_del", display_name="Evict One", phone="+628117770202")
    u2_id, u2_h = _create_logged_in_user(client, username="u2_b3_del", display_name="Peer Two", phone="+628117770203")

    # Create an incident owned by u1 so delete cascade must purge it
    sos = client.post(
        "/api/sos",
        headers=u1_h,
        json={
            "title": "B3 Evict Event",
            "description": "Uji hapus akun aktif",
            "latitude": -6.2,
            "longitude": 106.8,
            "location_source": "gps",
        },
    )
    assert sos.status_code in {200, 201}, sos.text
    inc_id = sos.json()["id"]

    # Place both users in a merged Lego LiveKit call
    for cid, uid, uh in (("cdel_1", u1_id, u1_h), ("cdel_2", u2_id, u2_h)):
        assert (
            client.post(
                f"/api/incidents/SYSTEM-DIRECTORY/calls/{uid}/signal?surface=admin_web",
                headers=adm_h,
                json={"signalType": "offer", "callId": cid, "nonce": f"nd_{cid}", "mediaType": "voice", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
            ).status_code
            == 200
        )
        assert (
            client.post(
                f"/api/incidents/SYSTEM-DIRECTORY/calls/{admin_id}/signal",
                headers=uh,
                json={"signalType": "answer", "callId": cid, "nonce": f"nda_{cid}", "mediaType": "voice", "payload": {"sdp": {"type": "answer", "sdp": "v=0"}}},
            ).status_code
            == 200
        )
    assert (
        client.post(
            "/api/calls/sessions/merge?surface=admin_web",
            headers=adm_h,
            json={"groupId": "grp_del", "sessionIds": ["cdel_1", "cdel_2"]},
        ).status_code
        == 200
    )
    client.get("/api/calls/signals", headers=u2_h)

    # Admin permanently deletes u1
    del_res = client.delete(f"/api/users/{u1_id}?force=true", headers=adm_h)
    assert del_res.status_code == 200, del_res.text
    assert inc_id in del_res.json().get("purged_incident_ids", [])

    # u1 JWT is immediately revoked -> 401
    me_after = client.get("/api/auth/me", headers=u1_h)
    assert me_after.status_code == 401

    # DB call sessions for u1 and the dissolved Lego group are cleanly ended; u2 is restored + gets livekit_leave
    s1 = client.get("/api/calls/sessions/cdel_1?surface=admin_web", headers=adm_h).json()["session"]
    grp = client.get("/api/calls/sessions/lego_grp_del?surface=admin_web", headers=adm_h).json()["session"]
    s2 = client.get("/api/calls/sessions/cdel_2?surface=admin_web", headers=adm_h).json()["session"]
    assert s1["status"] == "ended" and s1["ended_at"] is not None
    assert grp["status"] == "ended" and grp["ended_at"] is not None
    assert s2["status"] == "active" and s2["transport_mode"] == "p2p"

    u2_sigs = client.get("/api/calls/signals", headers=u2_h).json()["signals"]
    assert any(p["signal_type"] == "livekit_leave" and p["call_id"] == "cdel_2" for p in u2_sigs)

    # Last-admin guard: remove any extra seeded admins first or assert deleting sole admin is rejected with 409
    all_admins = [u["id"] for u in auth_service.auth_service.list_users(role="admin")]
    for extra in all_admins:
        if extra != admin_id:
            auth_service.auth_service.delete_managed_user(extra, force=True)
    last_admin_del = client.delete(f"/api/users/{admin_id}?force=true", headers=adm_h)
    assert last_admin_del.status_code == 409
