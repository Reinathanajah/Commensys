"""Backend tests for Search Users encounter gating, Hide Event auto-abandon, 3-tier blocking, and middleman group calls."""

from __future__ import annotations

from fastapi.testclient import TestClient

from backend.app import auth_service, main
from backend.app.cache import canonical_fallback_store, redis_client

from .conftest import auth_headers, register_and_verify_user


def _register_volunteer(
    client: TestClient, *, username: str, phone: str, email: str, password: str
) -> dict[str, object]:
    data = register_and_verify_user(client, username=username, phone=phone, email=email, password=password)
    uid = str(data["user"]["id"])
    with auth_service.auth_service._lock:  # noqa: SLF001
        user_rec = auth_service.auth_service._users_by_id[uid]  # noqa: SLF001
        user_rec["role"] = "volunteer"
    main._require_store().upsert_user(user_rec)  # noqa: SLF001
    login = client.post("/api/auth/login", json={"username_or_email": username, "password": password})
    assert login.status_code == 200, login.text
    return login.json()


def _create_event(client: TestClient, headers: dict[str, str], title: str) -> str:
    res = client.post(
        "/api/incidents",
        headers=headers,
        json={
            "title": title,
            "description": "Koordinasi warga lapangan.",
            "category": "facility",
            "severity": "moderate",
            "latitude": -6.364,
            "longitude": 106.828,
            "accuracy_m": 10.0,
            "location_source": "gps",
        },
    )
    assert res.status_code == 201, res.text
    return str(res.json()["id"])


def test_encounter_gating_rich_profile_hide_event_auto_abandon_and_unhide_requires_rejoin(client: TestClient) -> None:
    rep = register_and_verify_user(
        client, username="rep_enc_1", phone="+628151110001", email="repenc1@commensys.local", password="PassEnc1!"
    )
    vol = _register_volunteer(
        client,
        username="vol_enc_2",
        phone="+628151110002",
        email="volenc2@commensys.local",
        password="PassEnc2!",
    )
    rep_id, vol_id = rep["user"]["id"], vol["user"]["id"]
    rep_h, vol_h = auth_headers(rep["access_token"]), auth_headers(vol["access_token"])

    # Update reporter bio & survey interest so profile enrichment is verifiable end-to-end
    assert (
        client.patch(
            "/api/auth/me",
            headers=rep_h,
            json={"bio": "Relawan logistik RW 04", "profession": "Perawat", "interest_text": "P3K dan evakuasi"},
        ).status_code
        == 200
    )

    ev_id = _create_event(client, rep_h, "Banjir Ringan Gang Melati")
    assert client.post(f"/api/incidents/{ev_id}/accept", headers=vol_h, json={}).status_code == 200

    # Merely sharing an event is NOT enough for Search Users
    assert client.get("/api/users/encounters", headers=vol_h).json()["items"] == []

    # Unanswered call timeout (hangup without answer/reject) must NOT add encounter
    assert (
        client.post(
            f"/api/events/{ev_id}/calls/{vol_id}/signal",
            headers=rep_h,
            json={"signalType": "offer", "callId": "c_to_1", "nonce": "n_to_1", "mediaType": "voice", "payload": {}},
        ).status_code
        == 200
    )
    assert (
        client.post(
            f"/api/events/{ev_id}/calls/{vol_id}/signal",
            headers=rep_h,
            json={"signalType": "hangup", "callId": "c_to_1", "nonce": "n_to_2", "mediaType": "voice", "payload": {}},
        ).status_code
        == 200
    )
    assert client.get("/api/users/encounters", headers=vol_h).json()["items"] == []

    # Explicit profile view records encounter and persists across cache wipe/reload
    rec_res = client.post(
        "/api/users/encounters/record",
        headers=vol_h,
        json={"target_user_id": rep_id, "event_id": ev_id, "source": "profile_view"},
    )
    assert rec_res.status_code == 200 and rec_res.json()["ok"] is True

    canonical_fallback_store.clear()
    redis_client.delete(f"encounters:viewer:{vol_id}")
    canonical_fallback_store.bind_relations_store(main._require_store())  # noqa: SLF001

    enc_list = client.get("/api/users/encounters", headers=vol_h).json()["items"]
    assert len(enc_list) == 1
    item = enc_list[0]
    assert item["user_id"] == rep_id
    assert item["bio"] == "Relawan logistik RW 04"
    assert item["interest_text"] == "P3K dan evakuasi"
    assert item["last_event"]["title"] == "Banjir Ringan Gang Melati"
    assert "reporter_phone" not in item and "can_call" not in item

    # Hide event auto-abandons volunteer from active event & removes it from volunteer feed
    mute_res = client.post(f"/api/users/{rep_id}/mute", headers=vol_h)
    assert mute_res.status_code == 200
    assert ev_id in mute_res.json()["abandoned_incident_ids"]
    assert all(i["id"] != ev_id for i in client.get("/api/incidents", headers=vol_h).json())
    parts_after_hide = client.get(f"/api/incidents/{ev_id}/participants", headers=rep_h).json()
    assert vol_id not in parts_after_hide["accepted_volunteer_ids"]

    # Un-hide via Search Users restores event card WITHOUT auto-rejoining volunteer
    assert client.delete(f"/api/users/{rep_id}/mute", headers=vol_h).status_code == 200
    restored = [i for i in client.get("/api/incidents", headers=vol_h).json() if i["id"] == ev_id]
    assert len(restored) == 1
    assert vol_id not in (restored[0].get("accepted_volunteer_ids") or [])
    # Volunteer can explicitly join again
    assert client.post(f"/api/incidents/{ev_id}/accept", headers=vol_h, json={}).status_code == 200


def test_event_scoped_block_all_block_and_middleman_group_call_passthrough(client: TestClient) -> None:
    user_a = _register_volunteer(
        client,
        username="blk_a1",
        phone="+628152220001",
        email="blka1@commensys.local",
        password="PassBlk1!",
    )
    user_b = _register_volunteer(
        client,
        username="blk_b2",
        phone="+628152220002",
        email="blkb2@commensys.local",
        password="PassBlk2!",
    )
    user_c = _register_volunteer(
        client,
        username="blk_c3",
        phone="+628152220003",
        email="blkc3@commensys.local",
        password="PassBlk3!",
    )
    user_d = register_and_verify_user(
        client,
        username="blk_d4",
        phone="+628152220004",
        email="blkd4@commensys.local",
        password="PassBlk4!",
    )
    a_id, b_id, c_id = user_a["user"]["id"], user_b["user"]["id"], user_c["user"]["id"]
    a_h, b_h, c_h, d_h = (
        auth_headers(user_a["access_token"]),
        auth_headers(user_b["access_token"]),
        auth_headers(user_c["access_token"]),
        auth_headers(user_d["access_token"]),
    )

    ev1 = _create_event(client, c_h, "Posko Siaga Satu")
    ev2 = _create_event(client, d_h, "Posko Siaga Dua")
    assert client.post(f"/api/incidents/{ev2}/accept", headers=c_h, json={}).status_code == 200
    assert client.post(f"/api/incidents/{ev1}/accept", headers=a_h, json={}).status_code == 200
    assert client.post(f"/api/incidents/{ev1}/accept", headers=b_h, json={}).status_code == 200

    # 1. Block call (This Event) on ev1 -> B->A shadow-dropped on ev1, yet rings normally on ev2!
    ev_blk = client.post(f"/api/events/{ev1}/calls/block/{b_id}", headers=a_h)
    assert ev_blk.status_code == 200 and ev_blk.json()["blocked"] is True
    assert {"event_id": ev1, "blocked_user_id": b_id} in client.get("/api/users/relations", headers=a_h).json()[
        "event_call_blocks"
    ]

    sig_ev1 = client.post(
        f"/api/events/{ev1}/calls/{a_id}/signal",
        headers=b_h,
        json={"signalType": "offer", "callId": "c_ev1_blk", "nonce": "n_ev1_1", "mediaType": "voice", "payload": {}},
    )
    assert sig_ev1.status_code == 200 and sig_ev1.json()["delivered"] is True
    assert client.get("/api/calls/signals", headers=a_h).json()["signals"] == []

    # Switch to ev2 -> B calling A succeeds and delivers signal!
    assert client.post(f"/api/incidents/{ev1}/abandon", headers=a_h, json={}).status_code == 200
    assert client.post(f"/api/incidents/{ev1}/abandon", headers=b_h, json={}).status_code == 200
    assert client.post(f"/api/incidents/{ev2}/accept", headers=a_h, json={}).status_code == 200
    assert client.post(f"/api/incidents/{ev2}/accept", headers=b_h, json={}).status_code == 200

    sig_ev2 = client.post(
        f"/api/events/{ev2}/calls/{a_id}/signal",
        headers=b_h,
        json={"signalType": "offer", "callId": "c_ev2_ok", "nonce": "n_ev2_1", "mediaType": "voice", "payload": {}},
    )
    assert sig_ev2.status_code == 200
    a_sigs = client.get("/api/calls/signals", headers=a_h).json()["signals"]
    assert any(s["call_id"] == "c_ev2_ok" for s in a_sigs)

    # A explicitly declines c_ev2_ok -> records encounter (A -> B, call_declined)!
    assert (
        client.post(
            f"/api/events/{ev2}/calls/{b_id}/signal",
            headers=a_h,
            json={"signalType": "reject", "callId": "c_ev2_ok", "nonce": "n_ev2_rej", "mediaType": "voice", "payload": {}},
        ).status_code
        == 200
    )
    assert any(e["user_id"] == b_id for e in client.get("/api/users/encounters", headers=a_h).json()["items"])

    # 2. Block call (All) -> B->A shadow-dropped on ev2 as well
    assert client.post(f"/api/users/{b_id}/block", headers=a_h).status_code == 200
    assert (
        client.post(
            f"/api/events/{ev2}/calls/{a_id}/signal",
            headers=b_h,
            json={"signalType": "offer", "callId": "c_ev2_allblk", "nonce": "n_ev2_all", "mediaType": "voice", "payload": {}},
        ).status_code
        == 200
    )
    assert client.get("/api/calls/signals", headers=a_h).json()["signals"] == []

    # 3. Middleman C calls A and adds B -> BOTH A and B connect smoothly despite A blocking B!
    assert (
        client.post(
            f"/api/events/{ev2}/calls/{a_id}/signal",
            headers=c_h,
            json={"signalType": "offer", "callId": "c_mid_1", "nonce": "n_mid_1", "mediaType": "video", "payload": {}},
        ).status_code
        == 200
    )
    assert (
        client.post(
            f"/api/events/{ev2}/calls/{c_id}/signal",
            headers=a_h,
            json={"signalType": "answer", "callId": "c_mid_1", "nonce": "n_mid_ans", "mediaType": "video", "payload": {}},
        ).status_code
        == 200
    )
    add_b = client.post(
        f"/api/events/{ev2}/calls/group/add",
        headers=c_h,
        json={"callId": "c_mid_1", "targetUserId": b_id, "mediaType": "video"},
    )
    assert add_b.status_code == 200, add_b.text
    gid = add_b.json()["groupSessionId"]
    b_join = client.post(
        f"/api/events/{ev2}/calls/group/join",
        headers=b_h,
        json={"groupSessionId": gid},
    )
    assert b_join.status_code == 200, b_join.text
    roster_ids = {m["userId"] for m in b_join.json()["roster"]}
    assert {a_id, b_id, c_id}.issubset(roster_ids)
