import os
from pathlib import Path
from fastapi.testclient import TestClient

from backend.app import main
from backend.app.persistence.storage import SQLiteStateStore
from backend.app.realtime.broadcaster import strip_internal_ws_scope
from backend.app.routers.runtime import get_router_runtime


def _use_tmp_store(tmp_path: Path) -> None:
    main._state_store = SQLiteStateStore(tmp_path / "state.db")
    main._reload_from_store()


def _login(client: TestClient, username: str, password: str) -> tuple[dict[str, str], str]:
    res = client.post("/api/auth/login", json={"username_or_email": username, "password": password})
    assert res.status_code == 200, res.text
    body = res.json()
    return {"Authorization": f"Bearer {body['access_token']}"}, str(body["user"]["id"])


def test_spatial_broadcast_direct_message_and_moderation_bust_notif_cache_immediately(tmp_path: Path) -> None:
    _use_tmp_store(tmp_path)
    captured: list[dict] = []

    with TestClient(main.app) as client:
        admin_h, _ = _login(client, "The-Chosen-One", os.environ["SEED_ADMIN_PASSWORD"])
        rep_h, rep_uid = _login(client, "wahibjosh@gmail.com", os.environ["SEED_REPORTER_PASSWORD"])
        vol_h, vol_uid = _login(client, "vol-ahmad", os.environ["SEED_VOLUNTEER_PASSWORD"])

        bc = get_router_runtime().broadcaster
        orig_send = bc.send

        async def _capture(frame: dict, *, _from_remote: bool = False) -> int:
            captured.append(strip_internal_ws_scope(frame))
            return await orig_send(frame, _from_remote=_from_remote)

        bc.send = _capture  # type: ignore[method-assign]
        try:
            # Place reporter inside Depok radius and volunteer 25 km away in Jakarta
            assert client.post(
                "/api/presence/heartbeat",
                headers=rep_h,
                json={"client_surface": "flutter_app", "device_id": "b2-rep", "latitude": -6.362, "longitude": 106.827},
            ).status_code == 200
            assert client.post(
                "/api/presence/heartbeat",
                headers=vol_h,
                json={"client_surface": "flutter_app", "device_id": "b2-vol", "latitude": -6.175, "longitude": 106.827},
            ).status_code == 200

            # Prime 3s notification micro-cache for both users
            prime_rep = client.get("/api/notifications", headers=rep_h).json()
            prime_vol = client.get("/api/notifications", headers=vol_h).json()
            assert "ver" in prime_rep and "ver" in prime_vol

            # 1. Spatial Auto-Locate Broadcast (2 km radius around Depok) must reach ONLY reporter immediately
            bcast_res = client.post(
                "/api/admin/broadcast-messages",
                headers=admin_h,
                json={
                    "message": "Waspada genangan Jl. Margonda 2km",
                    "auto_locate_enabled": True,
                    "center_lat": -6.362,
                    "center_lng": 106.827,
                    "radius_m": 2000,
                    "location_label": "Depok",
                },
            )
            assert bcast_res.status_code == 200, bcast_res.text
            assert bcast_res.json()["recipient_user_ids"] == [rep_uid]

            rep_after_bcast = client.get("/api/notifications", headers=rep_h).json()
            vol_after_bcast = client.get("/api/notifications", headers=vol_h).json()
            assert rep_after_bcast["has_unread"] is True
            assert any("Waspada genangan Jl. Margonda 2km" in m["text"] for m in rep_after_bcast["messages"])
            assert not any("Waspada genangan Jl. Margonda 2km" in m["text"] for m in vol_after_bcast["messages"])

            # 2. Direct Message strictly targets vol_uid & busts cache immediately
            assert (
                client.post(
                    "/api/admin/direct-messages",
                    headers=admin_h,
                    json={"target_user_id": vol_uid, "message": "   "},
                ).status_code
                == 422
            )
            dm_res = client.post(
                "/api/admin/direct-messages",
                headers=admin_h,
                json={"target_user_id": vol_uid, "message": "Mohon standby posko utara"},
            )
            assert dm_res.status_code == 200, dm_res.text
            vol_after_dm = client.get("/api/notifications", headers=vol_h).json()
            rep_after_dm = client.get("/api/notifications", headers=rep_h).json()
            assert vol_after_dm["has_unread"] is True
            assert any("Mohon standby posko utara" in m["text"] for m in vol_after_dm["messages"])
            assert not any("Mohon standby posko utara" in m["text"] for m in rep_after_dm["messages"])

            # 3. Reported Account Moderation response notifies BOTH reporter and reported immediately + seen ACK works
            created_rep = client.post(
                "/api/reported-accounts",
                headers=rep_h,
                json={"target_identifier": "vol-ahmad", "target_user_id": vol_uid, "reason": "Uji moderasi Babak 2"},
            )
            assert created_rep.status_code == 201, created_rep.text
            report_id = created_rep.json()["reportId"]

            mod_to_rep = client.patch(
                f"/api/reported-accounts/{report_id}",
                headers=admin_h,
                json={
                    "admin_response": "Laporan Anda sedang kami tindak lanjuti.",
                    "recipient_role": "reporter",
                    "send_notification": True,
                },
            )
            assert mod_to_rep.status_code == 200, mod_to_rep.text
            mod_to_tgt = client.patch(
                f"/api/reported-accounts/{report_id}",
                headers=admin_h,
                json={
                    "admin_response": "Mohon klarifikasi atas laporan komunitas.",
                    "recipient_role": "reported",
                    "send_notification": True,
                },
            )
            assert mod_to_tgt.status_code == 200, mod_to_tgt.text

            rep_feed = client.get("/api/notifications", headers=rep_h).json()
            vol_feed = client.get("/api/notifications", headers=vol_h).json()
            assert any(
                (m.get("report_meta") or {}).get("report_id") == report_id
                and "sedang kami tindak lanjuti" in (m.get("report_meta") or {}).get("admin_response", "")
                for m in rep_feed["messages"]
            )
            assert any(
                (m.get("report_meta") or {}).get("report_id") == report_id
                and "Mohon klarifikasi" in (m.get("report_meta") or {}).get("admin_response", "")
                for m in vol_feed["messages"]
            )
            assert any(f.get("type") == "moderation.notification" and f.get("target_user_id") == rep_uid for f in captured)
            assert any(f.get("type") == "moderation.notification" and f.get("target_user_id") == vol_uid for f in captured)

            # 4. Seen ACK clears unread & since_ver returns unchanged=True
            seen_ack = client.post("/api/notifications/seen", headers=rep_h, json={"ver": rep_feed["ver"]})
            assert seen_ack.status_code == 200 and seen_ack.json()["has_unread"] is False
            re_poll = client.get(f"/api/notifications?since_ver={rep_feed['ver']}", headers=rep_h).json()
            assert re_poll["unchanged"] is True and re_poll["has_unread"] is False and re_poll["messages"] == []
        finally:
            bc.send = orig_send  # type: ignore[method-assign]

