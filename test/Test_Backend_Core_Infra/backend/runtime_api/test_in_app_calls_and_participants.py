"""Backend tests for event participants lookup & event-scoped WebRTC call signaling."""

from fastapi.testclient import TestClient

from backend.app import auth_service, main
from backend.app.cache import canonical_fallback_store, redis_client
from backend.app.calls import signal_locks

client = TestClient(main.app)


def _login(identifier: str, password: str) -> tuple[str, dict[str, str]]:
    res = client.post("/api/auth/login", json={"username_or_email": identifier, "password": password})
    assert res.status_code == 200, res.text
    data = res.json()
    return str(data["user"]["id"]), {"Authorization": f"Bearer {data['access_token']}"}


def _ensure_extra_user(uid: str, username: str, display_name: str, role: str = "volunteer") -> tuple[str, dict[str, str]]:
    existing = auth_service.auth_service.get_user(uid)
    if existing is None:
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
        main._store_persist_user_safe(user) if hasattr(main, "_store_persist_user_safe") else None
    return _login(username, "pass123456")


def test_event_participants_and_scoped_call_signaling_lifecycle():
    rep_id, rep_h = _login("wahibjosh", "joshwahib")
    vol_id, vol_h = _login("vol-ahmad", "ahmadrelawan2026")
    out_id, out_h = _ensure_extra_user("usr_outsider_call", "outsider-call", "Outsider User")
    vol2_id, vol2_h = _ensure_extra_user("usr_vol_two_call", "vol-two-call", "Sari Relawan")

    ice_res = client.get("/api/calls/ice-config", headers=rep_h)
    assert ice_res.status_code == 200
    assert ice_res.json()["iceServers"]

    # Create incident as reporter and broadcast
    created = client.post(
        "/api/incidents",
        headers=rep_h,
        json={"title": "Banjir RT 03", "description": "Butuh bantuan pompa", "category": "facility", "severity": "moderate", "latitude": -6.22, "longitude": 106.76, "accuracy_m": 10.0, "location_source": "gps"},
    )
    assert created.status_code == 201
    tid = created.json()["id"]

    # Volunteer accepts -> appears in /participants
    acc1 = client.post(f"/api/incidents/{tid}/accept", headers=vol_h, json={})
    assert acc1.status_code == 200
    acc2 = client.post(f"/api/incidents/{tid}/accept", headers=vol2_h, json={})
    assert acc2.status_code == 200

    parts = client.get(f"/api/incidents/{tid}/participants", headers=rep_h)
    assert parts.status_code == 200
    pdata = parts.json()
    vol_ids = [v["user_id"] for v in pdata["volunteers"]]
    assert vol_id in vol_ids and vol2_id in vol_ids
    assert pdata["can_viewer_call"] is True

    # Event-driven call: during an ACTIVE event, any authenticated user can call
    # both the event Reporter AND active event Volunteers, yet cannot target a non-participant outsider (403)
    out_to_vol = client.post(
        f"/api/events/{tid}/calls/{vol_id}/signal",
        headers=out_h,
        json={"signalType": "offer", "callId": "c_out_vol_1", "nonce": "n_out_vol_1", "mediaType": "voice", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
    )
    assert out_to_vol.status_code == 200 and out_to_vol.json()["delivered"] is True
    assert client.post(
        f"/api/events/{tid}/calls/{vol_id}/signal",
        headers=out_h,
        json={"signalType": "hangup", "callId": "c_out_vol_1", "nonce": "n_out_vol_hang", "mediaType": "voice", "payload": {}},
    ).status_code == 200
    assert len(client.get("/api/calls/signals", headers=vol_h).json()["signals"]) == 2
    vol_to_outsider = client.post(
        f"/api/events/{tid}/calls/{out_id}/signal",
        headers=vol_h,
        json={"signalType": "offer", "callId": "c_vol_out_403", "nonce": "n_vol_out_403", "mediaType": "voice", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
    )
    assert vol_to_outsider.status_code == 403
    out_to_rep = client.post(
        f"/api/events/{tid}/calls/{rep_id}/signal",
        headers=out_h,
        json={"signalType": "offer", "callId": "c_out_rep_1", "nonce": "n_out_rep_1", "mediaType": "video", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
    )
    assert out_to_rep.status_code == 200 and out_to_rep.json()["delivered"] is True
    assert client.post(
        f"/api/events/{tid}/calls/{rep_id}/signal",
        headers=out_h,
        json={"signalType": "hangup", "callId": "c_out_rep_1", "nonce": "n_out_rep_hang", "mediaType": "video", "payload": {}},
    ).status_code == 200
    assert len(client.get("/api/calls/signals", headers=rep_h).json()["signals"]) == 2

    # Same-millisecond multiple ICE candidates are preserved cleanly (never collapsed by ts)
    c1 = client.post(f"/api/events/{tid}/calls/{vol2_id}/signal", headers=vol_h, json={"signalType": "candidate", "callId": "call_ice_batch", "nonce": "n_ice_1", "mediaType": "video", "payload": {"candidate": {"candidate": "cand:1", "sdpMLineIndex": 0}}})
    c2 = client.post(f"/api/events/{tid}/calls/{vol2_id}/signal", headers=vol_h, json={"signalType": "candidate", "callId": "call_ice_batch", "nonce": "n_ice_2", "mediaType": "video", "payload": {"candidate": {"candidate": "cand:2", "sdpMLineIndex": 0}}})
    assert c1.status_code == 200 and c2.status_code == 200
    assert len(client.get("/api/calls/signals", headers=vol2_h).json()["signals"]) == 2

    # Participant Volunteer 1 calls Participant Volunteer 2 directly over video
    offer = client.post(
        f"/api/events/{tid}/calls/{vol2_id}/signal",
        headers=vol_h,
        json={"signalType": "offer", "callId": "call_v1_v2", "nonce": "n_offer_1", "mediaType": "video", "payload": {"sdp": {"type": "offer", "sdp": "v=0\r\nm=video"}}},
    )
    assert offer.status_code == 200
    assert offer.json()["delivered"] is True

    # Replay same nonce -> 409
    replay = client.post(
        f"/api/events/{tid}/calls/{vol2_id}/signal",
        headers=vol_h,
        json={"signalType": "offer", "callId": "call_v1_v2", "nonce": "n_offer_1", "mediaType": "video", "payload": {"sdp": {}}},
    )
    assert replay.status_code == 409

    # Simultaneous second call from Reporter -> Vol 2 (who is already in a call with Vol 1):
    # delivers WhatsApp-style call-waiting offer with inAnotherCall=True without overwriting Vol 2's active lock!
    busy = client.post(
        f"/api/events/{tid}/calls/{vol2_id}/signal",
        headers=rep_h,
        json={"signalType": "offer", "callId": "call_rep_v2", "nonce": "n_busy_1", "mediaType": "voice", "payload": {"sdp": {}}},
    )
    assert busy.status_code == 200
    assert busy.json()["inAnotherCall"] is True
    assert busy.json()["callWaiting"] is True
    assert busy.json()["busyReason"] == "in_another_call"

    # Caller already locked in Call 1 (Vol 1) attempting a second simultaneous outgoing call to Reporter -> 409
    caller_busy = client.post(
        f"/api/events/{tid}/calls/{rep_id}/signal",
        headers=vol_h,
        json={"signalType": "offer", "callId": "call_v1_rep_busy", "nonce": "n_v1_busy", "mediaType": "voice", "payload": {"sdp": {}}},
    )
    assert caller_busy.status_code == 409

    # Vol 2 pops signal queue and sees primary offer + call-waiting offer while activeLock remains call_v1_v2
    pulled = client.get("/api/calls/signals", headers=vol2_h)
    assert pulled.status_code == 200
    sigs = pulled.json()["signals"]
    assert len(sigs) == 2
    assert sigs[0]["signal_type"] == "offer"
    assert sigs[0]["media_type"] == "video"
    assert sigs[0]["from_user_id"] == vol_id
    assert sigs[0]["call_waiting"] is False
    assert sigs[1]["call_id"] == "call_rep_v2"
    assert sigs[1]["call_waiting"] is True
    assert pulled.json()["activeLock"]["call_id"] == "call_v1_v2"

    # Second pop is empty (consumed at-most-once)
    assert client.get("/api/calls/signals", headers=vol2_h).json()["signals"] == []

    # Hangup immediately releases lock
    hangup = client.post(
        f"/api/events/{tid}/calls/{vol2_id}/signal",
        headers=vol_h,
        json={"signalType": "hangup", "callId": "call_v1_v2", "nonce": "n_hangup_1", "mediaType": "video", "payload": {}},
    )
    assert hangup.status_code == 200
    from backend.app.routers.runtime import get_router_runtime

    assert signal_locks.get_call_lock(get_router_runtime(), vol_id) is None

    # Shadow block silent drop: if Vol 2 blocks Reporter, Reporter's offer returns 200 delivered=True without queueing anything for Vol 2
    assert client.post(f"/api/users/{rep_id}/block", headers=vol2_h).status_code == 200
    dropped = client.post(
        f"/api/events/{tid}/calls/{vol2_id}/signal",
        headers=rep_h,
        json={"signalType": "offer", "callId": "call_blk_drop", "nonce": "n_blk_drop", "mediaType": "voice", "payload": {"sdp": {}}},
    )
    assert dropped.status_code == 200
    assert dropped.json()["ok"] is True and dropped.json()["delivered"] is True
    assert "isBlockedDrop" not in dropped.json()
    assert [s for s in client.get("/api/calls/signals", headers=vol2_h).json()["signals"] if s["call_id"] == "call_blk_drop"] == []
    assert client.delete(f"/api/users/{rep_id}/block", headers=vol2_h).status_code == 200

    # Caller who blocked target gets explicit 403
    assert client.post(f"/api/users/{vol2_id}/block", headers=rep_h).status_code == 200
    blk_403 = client.post(
        f"/api/events/{tid}/calls/{vol2_id}/signal",
        headers=rep_h,
        json={"signalType": "offer", "callId": "call_blk_403", "nonce": "n_blk_403", "mediaType": "voice", "payload": {}},
    )
    assert blk_403.status_code == 403
    assert client.delete(f"/api/users/{vol2_id}/block", headers=rep_h).status_code == 200

    # Admin in-app call to Reporter supports both video and voice with caller_name "Commenmin" and Commensys logo avatar
    adm_vid = client.post(
        f"/api/events/{tid}/calls/{rep_id}/signal?surface=admin_web",
        json={"signalType": "offer", "callId": "call_adm_rep_v", "nonce": "n_adm_v1", "mediaType": "video", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
    )
    assert adm_vid.status_code == 200
    adm_aud = client.post(
        f"/api/events/{tid}/calls/{rep_id}/signal?surface=admin_web",
        json={"signalType": "offer", "callId": "call_adm_rep_a", "nonce": "n_adm_a1", "mediaType": "voice", "payload": {"sdp": {"type": "offer", "sdp": "v=0"}}},
    )
    assert adm_aud.status_code == 200
    rep_pulled = client.get("/api/calls/signals", headers=rep_h).json()["signals"]
    vid_pkt = next(s for s in rep_pulled if s["call_id"] == "call_adm_rep_v")
    aud_pkt = next(s for s in rep_pulled if s["call_id"] == "call_adm_rep_a")
    assert vid_pkt["caller_name"] == "Commenmin" and vid_pkt["caller_avatar_data"] == "asset:logo_gambar" and vid_pkt["media_type"] == "video"
    assert aud_pkt["caller_name"] == "Commenmin" and aud_pkt["caller_avatar_data"] == "asset:logo_gambar" and aud_pkt["media_type"] == "voice"
    assert client.post(
        f"/api/events/{tid}/calls/{rep_id}/signal?surface=admin_web",
        json={"signalType": "hangup", "callId": "call_adm_rep_a", "nonce": "n_adm_2", "mediaType": "voice", "payload": {}},
    ).status_code == 200

    from backend.app.calls import build_webrtc_ice_config
    from types import SimpleNamespace
    ice_cfg = build_webrtc_ice_config(SimpleNamespace(webrtc_stun_urls="stun:a.local:3478 stun:b.local:3478", webrtc_turn_urls="", webrtc_turn_username="", webrtc_turn_credential=""))
    assert ice_cfg["iceServers"][0]["urls"] == ["stun:a.local:3478", "stun:b.local:3478"]

    # Resolve event -> non-admin calls blocked with 409
    assert client.post(f"/api/incidents/{tid}/resolve", headers=rep_h, json={"note": "Selesai"}).status_code == 200
    ended = client.post(
        f"/api/events/{tid}/calls/{vol_id}/signal",
        headers=rep_h,
        json={"signalType": "offer", "callId": "call_done_1", "nonce": "n_done_1", "mediaType": "voice", "payload": {}},
    )
    assert ended.status_code == 409


def test_sqlite_call_fallback_and_footprint_purge(tmp_path):
    from backend.app.persistence.storage import SQLiteStateStore
    from backend.app.cache import canonical_fallback_store, purge_user_redis_footprint

    store = SQLiteStateStore(tmp_path / "call_fb.sqlite3")
    ok, _ = store.acquire_call_pair_lock("u1", "u2", call_id="c_sql_1", event_id="ev1", media_type="voice", ttl_s=60)
    assert ok is True
    store.enqueue_call_signal({"call_id": "c_sql_1", "event_id": "ev1", "from_user_id": "u1", "to_user_id": "u2", "signal_type": "offer", "media_type": "video", "payload": {"sdp": {"type": "offer"}}})
    rows = store.pop_call_signals("u2")
    assert len(rows) == 1 and rows[0]["media_type"] == "video"
    assert store.pop_call_signals("u2") == []
    store.release_call_locks("u1", "u2", call_id="c_sql_1")
    assert store.get_call_lock("u1") is None

    redis_client.set("call:lock:u1", '{"call_id":"x"}', ex=60)
    redis_client.rpush("call:signals:u1", '{"call_id":"x"}')
    purge_user_redis_footprint("u1")
    assert redis_client.get("call:lock:u1") is None
    assert redis_client.lrange("call:signals:u1", 0, -1) == []
    canonical_fallback_store.clear()


def test_cross_event_persistent_block_cleanup_and_participant_flags():
    host_id, host_h = _ensure_extra_user("usr_host_blk_1", "host-blk-1", "Host Acara")
    a_id, a_h = _ensure_extra_user("usr_part_a1", "part-a1", "Peserta A")
    b_id, b_h = _ensure_extra_user("usr_part_b1", "part-b1", "Peserta B")

    # Event C created by A; B participates, then A blocks calls globally from B -> B stays in event while direct calls are silently shadow-dropped
    ev_c = client.post(
        "/api/incidents",
        headers=a_h,
        json={"title": "Lampu Padam Blok C", "description": "Event C", "category": "facility", "severity": "moderate", "latitude": -6.221, "longitude": 106.761, "accuracy_m": 10.0, "location_source": "gps"},
    ).json()["id"]
    assert client.post(f"/api/incidents/{ev_c}/accept", headers=b_h, json={}).status_code == 200
    assert client.post(f"/api/users/{b_id}/block", headers=a_h).status_code == 200

    # Wipe caches and reload SQLite -> block stays global & persistent on another Event D
    canonical_fallback_store.clear()
    redis_client.delete(f"blocks:blocker:{a_id}", f"blocks:blocked:{b_id}")
    canonical_fallback_store.bind_relations_store(main._require_store())  # noqa: SLF001

    ev_d = client.post(
        "/api/incidents",
        headers=host_h,
        json={"title": "Event Bersama D", "description": "Shared event", "category": "medical", "severity": "high", "latitude": -6.222, "longitude": 106.762, "accuracy_m": 10.0, "location_source": "gps"},
    ).json()["id"]
    assert client.post(f"/api/incidents/{ev_d}/accept", headers=a_h, json={}).status_code == 200
    assert client.post(f"/api/incidents/{ev_c}/abandon", headers=b_h, json={}).status_code == 200
    assert client.post(f"/api/incidents/{ev_d}/accept", headers=b_h, json={}).status_code == 200

    # In Event D viewed by blocked user B, A appears callable (no leak), yet B's call offer is silently dropped with zero signal delivered to A
    b_view = client.get(f"/api/incidents/{ev_d}/participants", headers=b_h).json()
    a_entry = next(v for v in b_view["volunteers"] if v["user_id"] == a_id)
    assert a_entry["is_blocked_by_user"] is False and a_entry["can_call"] is True
    drop = client.post(
        f"/api/events/{ev_d}/calls/{a_id}/signal",
        headers=b_h,
        json={"signalType": "offer", "callId": "call_d_blk", "nonce": "n_d_blk_1", "mediaType": "video", "payload": {}},
    )
    assert drop.status_code == 200 and drop.json()["ok"] is True
    assert [s for s in client.get("/api/calls/signals", headers=a_h).json()["signals"] if s["call_id"] == "call_d_blk"] == []
    assert client.delete(f"/api/users/{b_id}/block", headers=a_h).status_code == 200


def test_admin_participants_endpoint_enriches_account_box_fields_only_for_admin():
    _, rep_h = _login("wahibjosh", "joshwahib")
    vol_id, vol_h = _login("vol-ahmad", "ahmadrelawan2026")
    _, adm_h = _ensure_extra_user("usr_adm_part_check", "adm-part-check", "Admin Check", role="admin")

    created = client.post(
        "/api/incidents",
        headers=rep_h,
        json={
            "title": "Lampu Jalan Mati",
            "description": "Butuh relawan sekitar",
            "category": "facility",
            "severity": "moderate",
            "latitude": -6.364,
            "longitude": 106.828,
            "accuracy_m": 10.0,
            "location_source": "gps",
        },
    )
    assert created.status_code == 201
    tid = created.json()["id"]
    assert client.post(f"/api/incidents/{tid}/accept", headers=vol_h, json={}).status_code == 200

    citizen_res = client.get(f"/api/incidents/{tid}/participants", headers=rep_h)
    assert citizen_res.status_code == 200
    cit_vol = next(v for v in citizen_res.json()["volunteers"] if v["user_id"] == vol_id)
    assert "email" not in cit_vol
    assert "reported_accu" not in cit_vol

    admin_res = client.get(f"/api/incidents/{tid}/participants?surface=admin_web", headers=adm_h)
    assert admin_res.status_code == 200
    adm_vol = next(v for v in admin_res.json()["volunteers"] if v["user_id"] == vol_id)
    assert "email" in adm_vol
    assert "joined_at" in adm_vol
    assert isinstance(adm_vol["reported_accu"], int)
    assert adm_vol["can_delete_user"] is True

