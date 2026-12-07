"""One-way widget notification feed: Admin Purge/Status/Triase templates, Volunteer accept/abandon & Demo Seed."""

from __future__ import annotations

import os
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.matching.chatbox import (
    SYSTEM_AVATAR_ASSET,
    get_seen_notification_watermark,
    purge_user_notification_watermark,
)
from dummy.backend.scripts.seeds.demo_widget_seed import (
    DEMO_PURGE_ID,
    DEMO_STATUS_ID,
    DEMO_TRIASE_ID,
    ensure_demo_widget_showcase_events,
)


def _login(client: TestClient, username: str, password: str) -> tuple[dict[str, str], str]:
    resp = client.post("/api/auth/login", json={"username_or_email": username, "password": password})
    assert resp.status_code == 200, resp.text
    body = resp.json()
    return {"Authorization": f"Bearer {body['access_token']}"}, body["user"]["id"]


def _register_verified(client: TestClient) -> tuple[dict[str, str], str]:
    reg = client.post(
        "/api/auth/register",
        json={"username": "warga_notif", "phone": "+628121112221", "email": "wargan@commensys.local", "password": "WargaPassword1!"},
    )
    assert reg.status_code == 201, reg.text
    ver = client.post(
        "/api/auth/verify-otp",
        json={"identifier": reg.json()["challenge_id"], "otp_code": reg.json()["dev_otp_hint"]},
    )
    assert ver.status_code == 200, ver.text
    return {"Authorization": f"Bearer {ver.json()['access_token']}"}, ver.json()["user"]["id"]


def test_widget_one_way_feed_watermark_seen_ack_and_realtime_ws_meta(tmp_path: Path) -> None:
    main.configure_state_store(tmp_path / "widget_one_way_notif.sqlite3")
    with TestClient(main.app) as client:
        rep_h, rep_id = _login(client, "wahibjosh", "joshwahib")
        vol_h, vol_id = _login(client, "vol-ahmad", "ahmadrelawan2026")
        adm_h, _ = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        citizen_h, citizen_id = _register_verified(client)

        rep_tok = rep_h["Authorization"].split(" ", 1)[1]
        with client.websocket_connect(f"/ws/alerts?token={rep_tok}") as ws:
            assert ws.receive_json()["type"] == "hello"
            created = client.post(
                "/api/incidents",
                headers=rep_h,
                json={"title": "Banjir Jl Margonda", "description": "Air naik cepat", "category": "other", "severity": "high", "latitude": -6.3642, "longitude": 106.8287, "location_source": "gps"},
            )
            assert created.status_code == 201, created.text
            tid = created.json()["id"]
            for frame in (ws.receive_json(), ws.receive_json(), ws.receive_json()):
                assert frame["title"] == "Banjir Jl Margonda" and frame["reporter_ref"] == rep_id
                assert "latitude" not in frame and "longitude" not in frame

            assert client.post(f"/api/incidents/{tid}/offer", headers=adm_h, json={"volunteer_ref": vol_id, "note": "Merapat"}).status_code == 200
            _ = ws.receive_json()
            assert client.post(f"/api/incidents/{tid}/accept", headers=vol_h, json={"note": "Menuju TKP"}).status_code == 200
            ws_accept = ws.receive_json()
            assert ws_accept["type"] == "incident.assignment_accepted" and ws_accept["accepted_by"] == vol_id and ws_accept["reporter_ref"] == rep_id
            assert ws_accept["volunteer_notification"]["kind"] == "volunteer_accepted"
            assert ws_accept["volunteer_notification"]["volunteer_avatar_color"]
            assert int(ws_accept.get("queue_seq") or 0) >= 1

        rep_feed = client.get("/api/notifications", headers=rep_h).json()
        assert rep_feed["ver"].startswith("v1_") and rep_feed["unchanged"] is False and rep_feed["has_unread"] is True
        assert next(m for m in rep_feed["messages"] if m["sender_type"] == "system" and m["incident_id"] == tid)["sender_avatar_asset"] == SYSTEM_AVATAR_ASSET
        peer = next(m for m in rep_feed["messages"] if m["sender_type"] == "user" and m["incident_id"] == tid)
        assert peer["id"] == f"usr:accept:{tid}:{vol_id}:1"
        assert "telah menerima penawaran Event Banjir Jl Margonda" in peer["text"]
        assert peer["user_meta"]["kind"] == "volunteer_accepted" and peer["sender_avatar_color"]

        seen_ack = client.post("/api/notifications/seen", headers=rep_h, json={"ver": rep_feed["ver"]})
        assert seen_ack.status_code == 200 and seen_ack.json()["has_unread"] is False
        assert client.get(f"/api/notifications?since_ver={rep_feed['ver']}", headers=rep_h).json()["has_unread"] is False

        citizen_ticket = client.post(
            "/api/incidents",
            headers=citizen_h,
            json={"title": "Pohon Tumbang", "description": "Menutup jalur", "category": "other", "severity": "medium", "latitude": -6.3700, "longitude": 106.8300, "location_source": "gps"},
        )
        assert citizen_ticket.status_code == 201
        assert client.get("/api/notifications", headers=rep_h).json()["has_unread"] is True

        assert client.post(f"/api/users/{citizen_id}/mute", headers=rep_h).status_code == 200
        muted_feed = client.get("/api/notifications", headers=rep_h).json()
        assert all(m["sender_id"] != citizen_id for m in muted_feed["messages"])
        assert get_seen_notification_watermark(rep_id) == rep_feed["ver"]
        purge_user_notification_watermark(rep_id)
        assert get_seen_notification_watermark(rep_id) == ""


def test_admin_triage_status_purge_volunteer_abandon_and_persisted_demo_showcase(tmp_path: Path) -> None:
    db_path = tmp_path / "admin_widget_showcase.sqlite3"
    main.configure_state_store(db_path)
    with TestClient(main.app) as client:
        rep_h, rep_id = _login(client, "wahibjosh", "joshwahib")
        vol_h, vol_id = _login(client, "vol-ahmad", "ahmadrelawan2026")
        adm_h, _ = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        # 1. Seed 3 persisted showcase events under isolated dummy accounts -> idempotent & preserves Rule C cleanly
        inserted = ensure_demo_widget_showcase_events(main._state_store, seed_password="ShowcasePass!123")
        assert inserted == 3
        assert ensure_demo_widget_showcase_events(main._state_store, seed_password="ShowcasePass!123") == 0
        main.configure_state_store(db_path)  # reload from SQLite persistence

        demo_feed: list[dict] = []
        for uname in ("demo.showcase.purge", "demo.showcase.stat", "demo.showcase.tria"):
            demo_h, _ = _login(client, uname, "ShowcasePass!123")
            demo_feed.extend(client.get("/api/notifications", headers=demo_h).json()["messages"])
        by_inc = {m["incident_id"]: m for m in demo_feed if m.get("admin_meta")}
        assert {DEMO_PURGE_ID, DEMO_STATUS_ID, DEMO_TRIASE_ID}.issubset(by_inc.keys())
        assert by_inc[DEMO_PURGE_ID]["admin_meta"]["kind"] == "admin_event_purged"
        assert "WIB" not in by_inc[DEMO_PURGE_ID]["admin_meta"]["published_no_wib"]
        assert by_inc[DEMO_STATUS_ID]["admin_meta"]["kind"] == "admin_status_adjusted"
        assert by_inc[DEMO_STATUS_ID]["admin_meta"]["new_value"] == "broadcast"
        assert by_inc[DEMO_TRIASE_ID]["admin_meta"]["kind"] == "admin_triage_updated"
        assert by_inc[DEMO_TRIASE_ID]["admin_meta"]["new_value"] == "P1"

        # Purged demo ticket stays out of active list while active demo tickets are visible on CAD/API
        inc_ids = {t["id"] for t in client.get("/api/incidents", headers=adm_h).json()}
        assert DEMO_PURGE_ID not in inc_ids and DEMO_STATUS_ID in inc_ids and DEMO_TRIASE_ID in inc_ids

        # 2. Live SOS from reporter still succeeds (not blocked by demo showcase), then test live Admin & Volunteer mutations
        sos = client.post("/api/sos", headers=rep_h, json={"latitude": -6.365, "longitude": 106.831, "location_source": "gps"})
        assert sos.status_code == 201, sos.text
        live_tid = sos.json()["id"]

        # Non-admin denied status adjust & purge
        assert client.post(f"/api/incidents/{live_tid}/status", headers=rep_h, json={"status": "broadcast", "reason": "No auth"}).status_code in (401, 403)
        assert client.post(f"/api/incidents/{live_tid}/purge", headers=rep_h, json={"reason": "No auth"}).status_code in (401, 403)

        rep_tok = rep_h["Authorization"].split(" ", 1)[1]
        with client.websocket_connect(f"/ws/alerts?token={rep_tok}") as ws:
            assert ws.receive_json()["type"] == "hello"

            # Admin Adjust Status -> broadcast
            st_res = client.post(f"/api/incidents/{live_tid}/status", headers=adm_h, json={"status": "broadcast", "reason": "Siaran cepat ke sekitar"})
            assert st_res.status_code == 200 and st_res.json()["status"] == "broadcast"
            ws_st = ws.receive_json()
            assert ws_st["type"] == "incident.status_adjusted" and ws_st["admin_notification"]["kind"] == "admin_status_adjusted"

            # Admin Raise/Lower Triase -> P2
            tri_res = client.post(f"/api/incidents/{live_tid}/correct", headers=adm_h, json={"urgency": "P2", "reason": "Disesuaikan ke Urgent"})
            assert tri_res.status_code == 200 and tri_res.json()["urgency"] == "P2"
            ws_tri = ws.receive_json()
            assert ws_tri["type"] == "incident.corrected" and ws_tri["admin_notification"]["new_value"] == "P2"

            # Volunteer Accept & Abandon (PEMBATALAN volunteer)
            assert client.post(f"/api/incidents/{live_tid}/accept", headers=vol_h, json={"note": "Merapat"}).status_code == 200
            ws_vol_acc = ws.receive_json()
            assert ws_vol_acc["volunteer_notification"]["kind"] == "volunteer_accepted"
            assert client.post(f"/api/incidents/{live_tid}/abandon", headers=vol_h, json={"note": "Ban pecah"}).status_code == 200
            ws_ab = ws.receive_json()
            assert ws_ab["type"] == "incident.assignment_abandoned" and ws_ab["abandoned_by"] == vol_id and ws_ab["abandoned_note"] == "Ban pecah"
            assert ws_ab["volunteer_notification"]["kind"] == "volunteer_abandoned"

            # Admin Purge Event
            purge_res = client.post(f"/api/incidents/{live_tid}/purge", headers=adm_h, json={"reason": "Laporan uji coba selesai"})
            assert purge_res.status_code == 200 and purge_res.json()["purged"] is True
            ws_purge = ws.receive_json()
            assert ws_purge["type"] == "incident.purged" and ws_purge["admin_notification"]["kind"] == "admin_event_purged"

        assert client.get(f"/api/incidents/{live_tid}", headers=adm_h).status_code == 404
        live_msgs = [m for m in client.get("/api/notifications", headers=rep_h).json()["messages"] if m["incident_id"] == live_tid]
        assert any((m.get("admin_meta") or {}).get("kind") == "admin_event_purged" for m in live_msgs)
        assert any((m.get("admin_meta") or {}).get("kind") == "admin_status_adjusted" for m in live_msgs)
        assert any((m.get("admin_meta") or {}).get("kind") == "admin_triage_updated" for m in live_msgs)
        assert any("telah menerima penawaran Event " in m["text"] and m.get("sender_avatar_color") for m in live_msgs)
        assert any("telah membatalkan Event " in m["text"] and "Alasan : Ban pecah" in m["text"] for m in live_msgs)


def test_peer_user_queue_atomicity_multi_volunteer_race_avatar_and_non_blocking(tmp_path: Path) -> None:
    from concurrent.futures import ThreadPoolExecutor
    from backend.app.matching.chatbox import push_user_notification_atomic, read_user_notification_queue

    main.configure_state_store(tmp_path / "peer_queue_atomic.sqlite3")
    with TestClient(main.app) as client:
        rep_h, rep_id = _login(client, "wahibjosh", "joshwahib")
        vol_h, vol_id = _login(client, "vol-ahmad", "ahmadrelawan2026")
        adm_h, _ = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        peer_h, peer_id = _register_verified(client)
        avatar_b64 = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2S8AAAAASUVORK5CYII="
        assert client.patch("/api/auth/me", headers=peer_h, json={"display_name": "Rina Relawan", "avatar_data": avatar_b64}).status_code == 200

        created = client.post(
            "/api/incidents", headers=rep_h,
            json={"title": "Pohon Roboh Kukusan", "description": "Menutup akses warga", "category": "other", "severity": "high", "latitude": -6.364, "longitude": 106.828, "location_source": "gps"},
        )
        assert created.status_code == 201
        tid = created.json()["id"]
        assert client.post(f"/api/incidents/{tid}/status", headers=adm_h, json={"status": "broadcast", "reason": "Siarkan ke sekitar"}).status_code == 200

        # Concurrent accepts on the same Event must serialize cleanly via ticket lock & atomic Lua queue
        with ThreadPoolExecutor(max_workers=2) as pool:
            r1 = pool.submit(client.post, f"/api/incidents/{tid}/accept", headers=vol_h, json={"note": "Dari selatan"})
            r2 = pool.submit(client.post, f"/api/incidents/{tid}/accept", headers=peer_h, json={"note": "Bawa alat"})
            res1, res2 = r1.result(), r2.result()
            assert res1.status_code == 200, res1.text
            assert res2.status_code == 200, res2.text

        # Ahmad cancels (abandons), then re-accepts -> all history stays distinct & ordered; failing WS never blocks commit
        async def _broken_ws_send(*_args, **_kwargs) -> int:
            raise RuntimeError("simulated broken ws socket")

        orig_send = main._broadcaster.send
        main._broadcaster.send = _broken_ws_send  # type: ignore[method-assign]
        try:
            assert client.post(f"/api/incidents/{tid}/abandon", headers=vol_h, json={"note": "Ban kempes"}).status_code == 200
            assert client.post(f"/api/incidents/{tid}/accept", headers=vol_h, json={"note": "Pinjam motor"}).status_code == 200
        finally:
            main._broadcaster.send = orig_send  # type: ignore[method-assign]

        queued = read_user_notification_queue(rep_id)
        all_seqs = [int(item.get("queue_seq") or 0) for item in queued if item.get("incident_id") == tid]
        user_seqs = [
            int(item.get("queue_seq") or 0)
            for item in queued
            if item.get("incident_id") == tid and item.get("sender_type") == "user"
        ]
        assert len(user_seqs) == 4 and len(set(user_seqs)) == 4
        assert len(all_seqs) == 5 and len(set(all_seqs)) == 5
        # Idempotent duplicate guard via Lua SADD returns 0
        assert push_user_notification_atomic(rep_id, queued[0]) == 0

        msgs = [m for m in client.get("/api/notifications", headers=rep_h).json()["messages"] if m["incident_id"] == tid and m["sender_type"] == "user"]
        accept_msgs = [m for m in msgs if (m.get("user_meta") or {}).get("kind") == "volunteer_accepted"]
        abandon_msgs = [m for m in msgs if (m.get("user_meta") or {}).get("kind") == "volunteer_abandoned"]
        assert len(accept_msgs) == 3 and len(abandon_msgs) == 1
        rina_msg = next(m for m in accept_msgs if m["sender_id"] == peer_id)
        assert rina_msg["sender_name"] == "Rina Relawan" and rina_msg["sender_avatar_data"] == avatar_b64 and rina_msg["sender_avatar_color"]
        ahmad_ab = abandon_msgs[0]
        assert ahmad_ab["sender_id"] == vol_id and "telah membatalkan Event Pohon Roboh Kukusan" in ahmad_ab["text"] and "Ban kempes" in ahmad_ab["text"]


def test_terminal_cancel_and_resolve_revoke_volunteers_and_notify_via_widget(tmp_path: Path) -> None:
    main.configure_state_store(tmp_path / "terminal_revoke_widget.sqlite3")
    with TestClient(main.app) as client:
        rep_h, rep_id = _login(client, "wahibjosh", "joshwahib")
        vol_h, vol_id = _login(client, "vol-ahmad", "ahmadrelawan2026")
        adm_h, _ = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        vol_tok = vol_h["Authorization"].split(" ", 1)[1]
        rep_tok = rep_h["Authorization"].split(" ", 1)[1]

        # 1. Resolve ("Tandai Selesai") notifies accepted volunteer via widget & auto-revokes volunteer from event
        t1 = client.post(
            "/api/incidents", headers=rep_h,
            json={"title": "Tiang Listrik Jl Kober", "description": "Kabel menjuntai", "category": "Fasilitas", "latitude": -6.364, "longitude": 106.828, "location_source": "manual"},
        ).json()["id"]
        assert client.post(f"/api/incidents/{t1}/status", headers=adm_h, json={"status": "broadcast", "reason": "Terverifikasi"}).status_code == 200
        assert client.post(f"/api/incidents/{t1}/accept", headers=vol_h, json={"note": "Siap meluncur"}).status_code == 200

        with client.websocket_connect(f"/ws/alerts?token={vol_tok}") as ws_vol:
            assert ws_vol.receive_json()["type"] == "hello"
            res = client.post(f"/api/incidents/{t1}/resolve", headers=rep_h, json={"note": "Sudah beres"})
            assert res.status_code == 200
            body = res.json()
            assert body["status"] == "resolved"
            assert body["accepted_by"] is None and body.get("accepted_volunteer_ids", []) == []
            assert main._store[t1]["accepted_by"] is None and main._store[t1]["accepted_volunteer_ids"] == []
            ws_res = ws_vol.receive_json()
            assert ws_res["type"] == "incident.resolved" and vol_id in ws_res["revoked_volunteer_ids"]

        vol_feed = client.get("/api/notifications", headers=vol_h).json()
        assert vol_feed["has_unread"] is True
        assert any(m["incident_id"] == t1 and "Event Tiang Listrik Jl Kober yang Anda ambil dianggap telah selesai." == m["text"] for m in vol_feed["messages"])
        assert all(t["id"] != t1 for t in client.get("/api/volunteer/tasks", headers=vol_h).json())
        assert client.post("/api/notifications/seen", headers=vol_h, json={"ver": vol_feed["ver"]}).status_code == 200

        # 2. Admin Purge / Cancel on volunteer-accepted event revokes volunteer & pushes cancellation notification to volunteer widget
        t2 = client.post(
            "/api/incidents", headers=rep_h,
            json={"title": "Gardu Asap Beji", "description": "Percikan api", "category": "Kebakaran", "latitude": -6.365, "longitude": 106.829, "location_source": "manual"},
        ).json()["id"]
        assert client.post(f"/api/incidents/{t2}/status", headers=adm_h, json={"status": "broadcast", "reason": "Siaran"}).status_code == 200
        assert client.post(f"/api/incidents/{t2}/accept", headers=vol_h, json={"note": "OTW"}).status_code == 200

        with client.websocket_connect(f"/ws/alerts?token={vol_tok}") as ws_vol:
            assert ws_vol.receive_json()["type"] == "hello"
            purge = client.post(f"/api/incidents/{t2}/purge", headers=adm_h, json={"reason": "Sudah ditangani tim teknis"})
            assert purge.status_code == 200
            assert main._store[t2]["accepted_by"] is None and main._store[t2]["accepted_volunteer_ids"] == []
            ws_purge = ws_vol.receive_json()
            assert ws_purge["type"] == "incident.purged" and vol_id in ws_purge["revoked_volunteer_ids"]

        vol_feed_2 = client.get("/api/notifications", headers=vol_h).json()
        assert vol_feed_2["has_unread"] is True
        assert any(m["incident_id"] == t2 and "Event Gardu Asap Beji yang Anda ambil telah dibatalkan." == m["text"] for m in vol_feed_2["messages"])

        # 3. Reporter Cancel ("Batalkan") purges incident from store yet retains widget notification for event owner
        t3 = client.post(
            "/api/incidents", headers=rep_h,
            json={"title": "Salah Pencet Pagi", "description": "Batal kirim", "category": "Lainnya", "latitude": -6.366, "longitude": 106.830, "location_source": "manual"},
        ).json()["id"]
        with client.websocket_connect(f"/ws/alerts?token={rep_tok}") as ws_rep:
            assert ws_rep.receive_json()["type"] == "hello"
            c3 = client.post(f"/api/incidents/{t3}/cancel", headers=rep_h, json={"note": "Keliru"})
            assert c3.status_code == 200 and c3.json()["purged"] is True
            ws_c3 = ws_rep.receive_json()
            assert ws_c3["type"] == "incident.cancelled" and ws_c3["purged"] is True

        assert t3 not in main._store
        rep_feed = client.get("/api/notifications", headers=rep_h).json()
        assert rep_feed["has_unread"] is True
        assert any(m["incident_id"] == t3 and "Laporan Anda (Salah Pencet Pagi) telah dibatalkan." == m["text"] for m in rep_feed["messages"])


def test_recommended_chatbox_template_and_device_timezone_without_wib(tmp_path: Path) -> None:
    main.configure_state_store(tmp_path / "rec_tz_widget.sqlite3")
    with TestClient(main.app) as client:
        rep_h, _ = _login(client, "wahibjosh", "joshwahib")
        vol_h, _ = _login(client, "vol-ahmad", "ahmadrelawan2026")
        adm_h, _ = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))

        assert client.put(
            "/api/auth/survey",
            headers=vol_h,
            json={"profession": "Teknisi Listrik", "interest_text": "kabel listrik tiang fasilitas gardu", "offer_opt_in": True},
        ).status_code == 200

        created_res = client.post(
            "/api/incidents",
            headers=rep_h,
            json={
                "title": "Kabel Tiang Miring Margonda",
                "description": "Kabel fasilitas listrik hampir putus di tiang sudut",
                "category": "facility",
                "severity": "high",
                "latitude": -6.3642,
                "longitude": 106.8286,
                "location_source": "gps",
            },
        )
        assert created_res.status_code == 201, created_res.text
        tid = created_res.json()["id"]
        assert client.post(f"/api/incidents/{tid}/status", headers=adm_h, json={"status": "broadcast", "reason": "Verifikasi"}).status_code == 200
        assert client.post(f"/api/incidents/{tid}/correct", headers=adm_h, json={"urgency": "P2", "reason": "Prioritas gardu"}).status_code == 200

        wib_feed = client.get("/api/notifications", headers={**vol_h, "X-Device-Tz-Offset": "420"}).json()
        wit_feed = client.get("/api/notifications", headers={**vol_h, "X-Device-Tz-Offset": "540"}).json()
        assert wib_feed["tz_offset_minutes"] == 420
        assert wit_feed["tz_offset_minutes"] == 540

        rec_wib = next(m for m in wib_feed["messages"] if m["id"] == f"sys:rec:{tid}")
        rec_wit = next(m for m in wit_feed["messages"] if m["id"] == f"sys:rec:{tid}")
        for msg in (rec_wib, rec_wit):
            assert "WIB" not in msg["timestamp_wib"]
            assert "WIB" not in msg["timestamp_local"]
            assert "WIB" not in msg["rec_meta"]["published_no_wib"]
            assert "WIB" not in msg["text"]
            assert msg["rec_meta"]["category_label"] == "Fasilitas"
            assert msg["rec_meta"]["triage"] == "P2"
            assert msg["rec_meta"]["match_percent"] > 0
            assert msg["rec_meta"]["last_process"] in {"broadcast", "offered"}
        assert rec_wib["timestamp_local"] != rec_wit["timestamp_local"]
        assert rec_wib["rec_meta"]["published_no_wib"] != rec_wit["rec_meta"]["published_no_wib"]

        assert client.post(f"/api/incidents/{tid}/correct", headers=adm_h, json={"urgency": "P1", "reason": "Eskalasi gardu"}).status_code == 200
        after_corr = client.get("/api/notifications", headers={**vol_h, "X-Device-Tz-Offset": "540"}).json()
        rec_p1 = next(m for m in after_corr["messages"] if m["id"] == f"sys:rec:{tid}")
        assert rec_p1["rec_meta"]["triage"] == "P1"

        # Resolve the recommended ticket and query from a distant GPS coordinate (Jakarta) -> chatbox stream stays unbroken
        assert client.post(f"/api/incidents/{tid}/resolve", headers=rep_h, json={"note": "Selesai diperbaiki"}).status_code == 200
        distant_vol_feed = client.get(
            "/api/notifications?from_lat=-6.2284&from_lng=106.7626",
            headers={**vol_h, "X-Device-Tz-Offset": "420"},
        ).json()
        assert any(m["id"] == f"sys:rec:{tid}" for m in distant_vol_feed["messages"])

        rep_after_resolve = client.get("/api/notifications", headers=rep_h).json()["messages"]
        rep_tid_ids = {m["id"] for m in rep_after_resolve if m["incident_id"] == tid}
        assert f"sys:own:{tid}:broadcast" in rep_tid_ids
        assert f"sys:own:{tid}:resolved" in rep_tid_ids
