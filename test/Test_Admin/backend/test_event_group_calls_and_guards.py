"""Backend contract tests for Main App Event Group Calls, zero-admin guard, >=2 persistence, and double-call guards."""

from fastapi.testclient import TestClient

from backend.app import auth_service, main
from backend.app.calls import signal_locks
from backend.app.routers.runtime import get_router_runtime

client = TestClient(main.app)


def _login(identifier: str, password: str) -> tuple[str, dict[str, str]]:
    res = client.post("/api/auth/login", json={"username_or_email": identifier, "password": password})
    assert res.status_code == 200, res.text
    data = res.json()
    return str(data["user"]["id"]), {"Authorization": f"Bearer {data['access_token']}"}


def _ensure_user(uid: str, username: str, display_name: str, role: str = "volunteer") -> tuple[str, dict[str, str]]:
    if auth_service.auth_service.get_user(uid) is None:
        from backend.app.auth.crypto import hash_password

        user = {
            "id": uid,
            "username": username,
            "display_name": display_name,
            "password_hash": hash_password("pass123456"),
            "role": role,
            "verified": True,
            "email": f"{username}@commensys.local",
        }
        auth_service.auth_service._users_by_id[uid] = user
        if hasattr(main, "_store_persist_user_safe"):
            main._store_persist_user_safe(user)
    return _login(username, "pass123456")


def test_event_group_call_free_for_all_persistence_zero_admin_and_guards():
    rep_id, rep_h = _login("wahibjosh", "joshwahib")
    v1_id, v1_h = _ensure_user("usr_grp_v1", "grp-vol-1", "Andi Relawan")
    v2_id, v2_h = _ensure_user("usr_grp_v2", "grp-vol-2", "Budi Relawan")
    v3_id, v3_h = _ensure_user("usr_grp_v3", "grp-vol-3", "Citra Relawan")
    outsider_id, _ = _ensure_user("usr_grp_out", "grp-outsider", "Tamu Luar")
    adm_id, adm_h = _ensure_user("usr_adm_grp_test", "adm-grp-test", "Admin Guard", role="admin")

    # Create active event & register 3 volunteers
    created = client.post(
        "/api/incidents",
        headers=rep_h,
        json={
            "title": "Evakuasi Banjir Grup Call",
            "description": "Koordinasi tim relawan lapangan",
            "category": "facility",
            "severity": "high",
            "latitude": -6.365,
            "longitude": 106.824,
            "accuracy_m": 10.0,
            "location_source": "gps",
        },
    )
    assert created.status_code == 201
    tid = created.json()["id"]
    for hdr in (v1_h, v2_h, v3_h):
        assert client.post(f"/api/incidents/{tid}/accept", headers=hdr, json={}).status_code == 200

    # Guard 1: Non-admin citizen CANNOT initiate call to Admin (403) or self (400)
    assert (
        client.post(
            f"/api/events/{tid}/calls/{adm_id}/signal",
            headers=v1_h,
            json={"signalType": "offer", "callId": "c_no_adm", "nonce": "n_no_adm_1", "mediaType": "voice", "payload": {}},
        ).status_code
        == 403
    )
    assert (
        client.post(
            f"/api/events/{tid}/calls/{v1_id}/signal",
            headers=v1_h,
            json={"signalType": "offer", "callId": "c_no_self", "nonce": "n_no_self_1", "mediaType": "voice", "payload": {}},
        ).status_code
        == 400
    )

    # Step 1: V1 initiates VIDEO call with V2 & V2 answers
    offer = client.post(
        f"/api/events/{tid}/calls/{v2_id}/signal",
        headers=v1_h,
        json={"signalType": "offer", "callId": "c_ev_vid_1", "nonce": "n_ev_1", "mediaType": "video", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
    )
    assert offer.status_code == 200

    # Guard 2: V1 cannot double-call V2 with a second callId while already calling V2 (409)
    dup_offer = client.post(
        f"/api/events/{tid}/calls/{v2_id}/signal",
        headers=v1_h,
        json={"signalType": "offer", "callId": "c_ev_vid_dup", "nonce": "n_ev_dup", "mediaType": "voice", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
    )
    assert dup_offer.status_code == 409

    ans = client.post(
        f"/api/events/{tid}/calls/{v1_id}/signal",
        headers=v2_h,
        json={"signalType": "answer", "callId": "c_ev_vid_1", "nonce": "n_ev_ans_1", "mediaType": "video", "payload": {"sdp": {"type": "answer", "sdp": "v=0"}}},
    )
    assert ans.status_code == 200
    client.get("/api/calls/signals", headers=v1_h)
    client.get("/api/calls/signals", headers=v2_h)

    # Guard 3: Zero-Admin, Self, & Outsider blocked on group/add
    assert client.post(f"/api/events/{tid}/calls/group/add", headers=v2_h, json={"callId": "c_ev_vid_1", "targetUserId": adm_id}).status_code == 403
    assert client.post(f"/api/events/{tid}/calls/group/add", headers=v2_h, json={"callId": "c_ev_vid_1", "targetUserId": v2_id}).status_code == 400
    assert client.post(f"/api/events/{tid}/calls/group/add", headers=v2_h, json={"callId": "c_ev_vid_1", "targetUserId": outsider_id}).status_code == 403

    # Step 2: Free-for-all! V2 (not original initiator V1!) adds V3 -> inherits VIDEO mode
    add_v3 = client.post(
        f"/api/events/{tid}/calls/group/add",
        headers=v2_h,
        json={"callId": "c_ev_vid_1", "targetUserId": v3_id},
    )
    assert add_v3.status_code == 200, add_v3.text
    add_data = add_v3.json()
    gid = add_data["groupSessionId"]
    assert add_data["mediaType"] == "video"
    assert len(add_data["roster"]) == 3

    # Guard 4: Double-adding V3 while already ringing returns 409
    assert client.post(f"/api/events/{tid}/calls/group/add", headers=v1_h, json={"callId": gid, "targetUserId": v3_id}).status_code == 409

    # V3 receives group VIDEO invite offer
    v3_sigs = client.get("/api/calls/signals", headers=v3_h).json()["signals"]
    assert any(s["signal_type"] == "offer" and s["media_type"] == "video" and s["payload"].get("isEventGroup") is True for s in v3_sigs)

    # V3 joins group
    joined_v3 = client.post(f"/api/events/{tid}/calls/group/join", headers=v3_h, json={"groupSessionId": gid})
    assert joined_v3.status_code == 200
    assert len([m for m in joined_v3.json()["roster"] if m["state"] == "active"]) == 3

    # Guard 5: Admin CAD calling V2 (active in Main App group call) gets inAnotherCall=True & CANNOT join group
    adm_call = client.post(
        f"/api/events/{tid}/calls/{v2_id}/signal?surface=admin_web",
        headers=adm_h,
        json={"signalType": "offer", "callId": "c_adm_wait_1", "nonce": "n_adm_w1", "mediaType": "voice", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
    )
    assert adm_call.status_code == 200
    assert adm_call.json()["inAnotherCall"] is True
    assert adm_call.json()["callWaiting"] is True
    assert signal_locks.get_call_lock(get_router_runtime(), v2_id)["call_id"] == gid

    # Step 3: Original initiator V1 leaves while V2 & V3 remain (=2) -> CALL STAYS ALIVE!
    leave_v1 = client.post(f"/api/events/{tid}/calls/group/leave", headers=v1_h, json={"groupSessionId": gid})
    assert leave_v1.status_code == 200
    assert leave_v1.json()["groupEnded"] is False
    assert leave_v1.json()["remainingCount"] == 2
    assert signal_locks.get_call_lock(get_router_runtime(), v1_id) is None
    assert signal_locks.get_call_lock(get_router_runtime(), v2_id)["call_id"] == gid

    # Step 4: V2 leaves leaving only V3 (<2) -> group ends cleanly & releases V3's lock
    leave_v2 = client.post(f"/api/events/{tid}/calls/group/leave", headers=v2_h, json={"groupSessionId": gid})
    assert leave_v2.status_code == 200
    assert leave_v2.json()["groupEnded"] is True
    assert leave_v2.json()["remainingCount"] == 1
    assert signal_locks.get_call_lock(get_router_runtime(), v3_id) is None

    # Guard 6: Admin-initiated call CANNOT be converted to Main App group call (403)
    adm_direct = client.post(
        f"/api/events/{tid}/calls/{rep_id}/signal?surface=admin_web",
        headers=adm_h,
        json={"signalType": "offer", "callId": "c_adm_direct_9", "nonce": "n_adm_d9", "mediaType": "voice", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
    )
    assert adm_direct.status_code == 200
    add_on_adm = client.post(
        f"/api/events/{tid}/calls/group/add",
        headers=rep_h,
        json={"callId": "c_adm_direct_9", "targetUserId": v1_id},
    )
    assert add_on_adm.status_code == 403
    client.post(
        f"/api/events/{tid}/calls/{rep_id}/signal?surface=admin_web",
        headers=adm_h,
        json={"signalType": "hangup", "callId": "c_adm_direct_9", "nonce": "n_adm_d9_end", "mediaType": "voice", "payload": {}},
    )
