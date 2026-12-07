"""Backend tests for call_sessions DB persistence, Voice->Video upgrade, Lego merge/split, & LiveKit tokens."""

from __future__ import annotations

from types import SimpleNamespace
from typing import Any

from fastapi.testclient import TestClient
import jwt
from pydantic import SecretStr

from backend.app import auth_service, main
from backend.app.calls import group_sessions as gs_mod


def _make_user(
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


def test_call_sessions_voice_to_video_merge_split_and_livekit_tokens(tmp_path, monkeypatch) -> None:
    main.configure_state_store(tmp_path / "call-sessions-lk.sqlite3")
    client = TestClient(main.app)

    fake_settings = SimpleNamespace(
        livekit_url="wss://commensys-test.livekit.cloud",
        livekit_api_key=SecretStr("API_TEST_KEY_001"),
        livekit_api_secret=SecretStr("super-secret-livekit-test-signing-key-32bytes"),
    )
    monkeypatch.setattr(gs_mod, "get_settings", lambda: fake_settings)

    admin_id, adm_h = _make_user(client, username="adm_lk", display_name="Admin LiveKit", phone="+628119991001", role="admin")
    u1_id, u1_h = _make_user(client, username="cit_lk_1", display_name="Warga Satu", phone="+628119991002")
    u2_id, u2_h = _make_user(client, username="cit_lk_2", display_name="Warga Dua", phone="+628119991003")
    u3_id, u3_h = _make_user(client, username="cit_lk_3", display_name="Warga Tiga", phone="+628119991004")

    # 1. Start two separate VOICE calls from Admin -> u1 and u2
    for cid, uid in (("call_v_1", u1_id), ("call_v_2", u2_id)):
        r = client.post(
            f"/api/incidents/SYSTEM-DIRECTORY/calls/{uid}/signal?surface=admin_web",
            headers=adm_h,
            json={"signalType": "offer", "callId": cid, "nonce": f"n_off_{cid}", "mediaType": "voice", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
        )
        assert r.status_code == 200, r.text
        ans = client.post(
            f"/api/incidents/SYSTEM-DIRECTORY/calls/{admin_id}/signal",
            headers=u1_h if uid == u1_id else u2_h,
            json={"signalType": "answer", "callId": cid, "nonce": f"n_ans_{cid}", "mediaType": "voice", "payload": {"sdp": {"type": "answer", "sdp": "v=0"}}},
        )
        assert ans.status_code == 200, ans.text

    s1 = client.get("/api/calls/sessions/call_v_1?surface=admin_web", headers=adm_h).json()["session"]
    assert s1["status"] == "active" and s1["media_type"] == "voice" and s1["transport_mode"] == "p2p"

    # 2. Voice -> Video renegotiation upgrades persisted media_type to 'video'
    reneg = client.post(
        f"/api/incidents/SYSTEM-DIRECTORY/calls/{u1_id}/signal?surface=admin_web",
        headers=adm_h,
        json={"signalType": "renegotiate_offer", "callId": "call_v_1", "nonce": "n_reneg_1", "mediaType": "video", "payload": {"sdp": {"type": "offer", "sdp": "v=0\r\nm=video"}}},
    )
    assert reneg.status_code == 200, reneg.text
    s1_up = client.get("/api/calls/sessions/call_v_1?surface=admin_web", headers=adm_h).json()["session"]
    assert s1_up["media_type"] == "video"

    # 3. 1-vs-1 CONFLICT: Merge call_v_1 (video) + call_v_2 (voice) -> MUST default to 'voice' in DB & LiveKit signals!
    client.get("/api/calls/signals", headers=u1_h)
    client.get("/api/calls/signals", headers=u2_h)
    merged_res = client.post(
        "/api/calls/sessions/merge?surface=admin_web",
        headers=adm_h,
        json={"groupId": "grp_alpha", "sessionIds": ["call_v_1", "call_v_2"]},
    )
    assert merged_res.status_code == 200, merged_res.text
    mdata: dict[str, Any] = merged_res.json()
    msess = mdata["session"]
    assert msess["id"] == "lego_grp_alpha"
    assert msess["status"] == "active"
    assert msess["media_type"] == "voice"
    assert mdata["mediaResolution"]["reason"] == "conflict_default_voice"
    assert msess["transport_mode"] == "livekit"
    assert set(msess["participant_ids"]) == {admin_id, u1_id, u2_id}
    assert mdata["livekit"]["configured"] is True

    # Decode Admin LiveKit JWT to prove spec-compliant claims
    decoded = jwt.decode(mdata["livekit"]["token"], "super-secret-livekit-test-signing-key-32bytes", algorithms=["HS256"])
    assert decoded["iss"] == "API_TEST_KEY_001"
    assert decoded["sub"] == admin_id
    assert decoded["video"]["roomJoin"] is True
    assert decoded["video"]["room"] == msess["room_name"]

    # Source sessions marked merged with downgraded 'voice' mode
    src1 = client.get("/api/calls/sessions/call_v_1?surface=admin_web", headers=adm_h).json()["session"]
    src2 = client.get("/api/calls/sessions/call_v_2?surface=admin_web", headers=adm_h).json()["session"]
    assert src1["status"] == "merged" and src1["merged_into_session_id"] == "lego_grp_alpha"
    assert src1["media_type"] == "voice" and src2["media_type"] == "voice"
    assert src2["status"] == "merged" and src2["merged_into_session_id"] == "lego_grp_alpha"

    # Remote peers received livekit_join packets with mediaType='voice' & autoEnableCamera=False
    u1_sigs = client.get("/api/calls/signals", headers=u1_h).json()["signals"]
    u2_sigs = client.get("/api/calls/signals", headers=u2_h).json()["signals"]
    assert any(
        p["signal_type"] == "livekit_join"
        and p["payload"]["roomName"] == msess["room_name"]
        and p["payload"]["mediaType"] == "voice"
        and p["payload"]["autoEnableCamera"] is False
        for p in u1_sigs
    )
    assert any(
        p["signal_type"] == "livekit_join"
        and p["payload"]["roomName"] == msess["room_name"]
        and p["payload"]["mediaType"] == "voice"
        for p in u2_sigs
    )

    # 4. VOICE-MAJORITY MAJOR BLOCK + incoming VIDEO call -> resolves to 'voice' (downgrades incoming video)
    u4_id, u4_h = _make_user(client, username="cit_lk_4", display_name="Warga Empat", phone="+628119991005")
    r4 = client.post(
        f"/api/incidents/SYSTEM-DIRECTORY/calls/{u4_id}/signal?surface=admin_web",
        headers=adm_h,
        json={"signalType": "offer", "callId": "call_v_4", "nonce": "n_off_4", "mediaType": "video", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
    )
    assert r4.status_code == 200
    client.get("/api/calls/signals", headers=u4_h)
    m_voice_maj = client.post(
        "/api/calls/sessions/merge?surface=admin_web",
        headers=adm_h,
        json={"groupId": "grp_alpha", "sessionIds": ["call_v_1", "call_v_2", "call_v_4"], "majorBlockSessionIds": ["call_v_1", "call_v_2"]},
    ).json()
    assert m_voice_maj["session"]["media_type"] == "voice"
    assert m_voice_maj["mediaResolution"]["reason"] == "major_voice_majority"
    u4_sigs = client.get("/api/calls/signals", headers=u4_h).json()["signals"]
    assert any(p["signal_type"] == "livekit_join" and p["payload"]["mediaType"] == "voice" for p in u4_sigs)

    # Detach u4 before upgrading major block to video
    client.post(
        "/api/calls/sessions/split?surface=admin_web",
        headers=adm_h,
        json={"mergedSessionId": "lego_grp_alpha", "detachedCallId": "call_v_4", "detachedUserId": u4_id, "remainingCallIds": ["call_v_1", "call_v_2"]},
    )

    # 5. Upgrade major 2-tile Lego block to VIDEO -> then merge 3rd VOICE call (u3) -> VIDEO MAJORITY WINS!
    up_grp = client.patch(
        "/api/calls/sessions/lego_grp_alpha/media?surface=admin_web",
        headers=adm_h,
        json={"mediaType": "video"},
    )
    assert up_grp.status_code == 200 and up_grp.json()["session"]["media_type"] == "video"

    r3 = client.post(
        f"/api/incidents/SYSTEM-DIRECTORY/calls/{u3_id}/signal?surface=admin_web",
        headers=adm_h,
        json={"signalType": "offer", "callId": "call_v_3", "nonce": "n_off_3", "mediaType": "voice", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
    )
    assert r3.status_code == 200
    client.get("/api/calls/signals", headers=u3_h)
    m4_res = client.post(
        "/api/calls/sessions/merge?surface=admin_web",
        headers=adm_h,
        json={"groupId": "grp_alpha", "sessionIds": ["call_v_1", "call_v_2", "call_v_3"], "majorBlockSessionIds": ["call_v_1", "call_v_2"]},
    ).json()
    m4 = m4_res["session"]
    assert set(m4["participant_ids"]) == {admin_id, u1_id, u2_id, u3_id}
    assert m4["transport_mode"] == "livekit" and m4["media_type"] == "video"
    assert m4_res["mediaResolution"]["reason"] == "major_video_majority"
    u3_join = client.get("/api/calls/signals", headers=u3_h).json()["signals"]
    assert any(
        p["signal_type"] == "livekit_join" and p["payload"]["mediaType"] == "video" and p["payload"]["autoEnableCamera"] is True
        for p in u3_join
    )
    src3 = client.get("/api/calls/sessions/call_v_3?surface=admin_web", headers=adm_h).json()["session"]
    assert src3["media_type"] == "video"

    # 6. Split u3 back out via long-hold -> group stays active LiveKit (3 participants) while u3 returns to standalone p2p
    split_res = client.post(
        "/api/calls/sessions/split?surface=admin_web",
        headers=adm_h,
        json={
            "mergedSessionId": "lego_grp_alpha",
            "detachedCallId": "call_v_3",
            "detachedUserId": u3_id,
            "remainingCallIds": ["call_v_1", "call_v_2"],
        },
    )
    assert split_res.status_code == 200, split_res.text
    sdata = split_res.json()
    assert sdata["detachedSession"]["status"] == "active"
    assert sdata["detachedSession"]["transport_mode"] == "p2p"
    assert sdata["detachedSession"]["media_type"] == "video"
    assert sdata["groupSession"]["status"] == "active"
    assert set(sdata["groupSession"]["participant_ids"]) == {admin_id, u1_id, u2_id}
    u3_leave = client.get("/api/calls/signals", headers=u3_h).json()["signals"]
    assert any(p["signal_type"] == "livekit_leave" for p in u3_leave)

    # 7. Split u2 out -> remaining drops below 3 -> dissolves group & restores call_v_1 as standalone active p2p
    split2 = client.post(
        "/api/calls/sessions/split?surface=admin_web",
        headers=adm_h,
        json={
            "mergedSessionId": "lego_grp_alpha",
            "detachedCallId": "call_v_2",
            "detachedUserId": u2_id,
            "remainingCallIds": ["call_v_1"],
        },
    ).json()
    assert split2["groupSession"]["status"] == "ended"
    assert split2["restoredStandaloneSession"]["id"] == "call_v_1"
    assert split2["restoredStandaloneSession"]["status"] == "active"
    assert split2["restoredStandaloneSession"]["media_type"] == "video"

