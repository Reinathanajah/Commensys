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


def test_admin_status_triage_and_purge_widget_queue_and_ws_parity(tmp_path: Path) -> None:
    _use_tmp_store(tmp_path)
    captured: list[dict] = []

    with TestClient(main.app) as client:
        admin_h, _ = _login(client, "The-Chosen-One", os.environ["SEED_ADMIN_PASSWORD"])
        rep_h, _ = _login(client, "wahibjosh@gmail.com", os.environ["SEED_REPORTER_PASSWORD"])
        vol_h, vol_uid = _login(client, "vol-ahmad", os.environ["SEED_VOLUNTEER_PASSWORD"])

        bc = get_router_runtime().broadcaster
        orig_send = bc.send

        async def _capture(frame: dict, *, _from_remote: bool = False) -> int:
            captured.append(strip_internal_ws_scope(frame))
            return await orig_send(frame, _from_remote=_from_remote)

        bc.send = _capture  # type: ignore[method-assign]
        try:
            created = client.post(
                "/api/incidents",
                json={
                    "title": "Babak1 Egress Pipeline Check",
                    "description": "Tiang miring dekat gerbang",
                    "category": "facility",
                    "severity": "medium",
                    "latitude": -6.362,
                    "longitude": 106.827,
                    "location_source": "gps",
                },
                headers=rep_h,
            )
            assert created.status_code in (200, 201), created.text
            tid = created.json()["id"]

            acc = client.post(f"/api/incidents/{tid}/accept", json={"note": "Menuju lokasi"}, headers=vol_h)
            assert acc.status_code == 200, acc.text

            corr = client.post(
                f"/api/incidents/{tid}/correct",
                json={"urgency": "P1", "reason": "Kabel listrik terbuka, eskalasi darurat"},
                headers=admin_h,
            )
            assert corr.status_code == 200, corr.text
            assert corr.json()["urgency"] == "P1"
            assert corr.json()["triage_status"] == "reviewed"
            assert corr.json()["needs_review"] is False

            corr_frames = [f for f in captured if f.get("type") == "incident.corrected" and f.get("id") == tid]
            assert corr_frames
            cf = corr_frames[-1]
            assert cf["card_stripes"][0] == "darurat"
            assert cf["admin_notification"]["kind"] == "admin_triage_updated"
            assert int(cf["admin_notification"].get("queue_seq") or 0) > 0
            assert cf["admin_notification"].get("published_no_wib")
            assert vol_uid in (cf.get("volunteer_queue_seqs") or {})

            adj = client.post(
                f"/api/incidents/{tid}/status",
                json={"status": "acknowledged", "reason": "Verifikasi ulang lapangan"},
                headers=admin_h,
            )
            assert adj.status_code == 200, adj.text
            assert adj.json()["status"] == "acknowledged"

            adj_frames = [f for f in captured if f.get("type") == "incident.status_adjusted" and f.get("id") == tid]
            assert adj_frames
            assert int(adj_frames[-1]["admin_notification"].get("queue_seq") or 0) > 0

            rep_notifs = client.get("/api/notifications", headers=rep_h).json()
            vol_notifs = client.get("/api/notifications", headers=vol_h).json()
            assert rep_notifs["has_unread"] is True
            rep_kinds = {m.get("admin_meta", {}).get("kind") for m in rep_notifs["messages"] if m.get("admin_meta")}
            vol_kinds = {m.get("admin_meta", {}).get("kind") for m in vol_notifs["messages"] if m.get("admin_meta")}
            assert {"admin_triage_updated", "admin_status_adjusted"} <= rep_kinds
            assert {"admin_triage_updated", "admin_status_adjusted"} <= vol_kinds

            purge = client.post(
                f"/api/incidents/{tid}/purge",
                json={"reason": "Laporan uji selesai diverifikasi"},
                headers=admin_h,
            )
            assert purge.status_code == 200, purge.text
            purge_frames = [f for f in captured if f.get("type") == "incident.purged" and f.get("id") == tid]
            assert purge_frames and int(purge_frames[-1]["admin_notification"].get("queue_seq") or 0) > 0

            visible_ids = {row["id"] for row in client.get("/api/incidents", headers=rep_h).json()}
            assert tid not in visible_ids
            rep_after = client.get("/api/notifications", headers=rep_h).json()
            assert any(
                (m.get("admin_meta") or {}).get("kind") == "admin_event_purged" for m in rep_after["messages"]
            )
        finally:
            bc.send = orig_send  # type: ignore[method-assign]


def test_dbscan_split_and_deduplicate_ws_frames_include_top_level_id_without_coords(tmp_path: Path) -> None:
    _use_tmp_store(tmp_path)
    captured: list[dict] = []

    with TestClient(main.app) as client:
        admin_h, _ = _login(client, "The-Chosen-One", os.environ["SEED_ADMIN_PASSWORD"])
        bc = get_router_runtime().broadcaster
        orig_send = bc.send

        async def _capture(frame: dict, *, _from_remote: bool = False) -> int:
            captured.append(strip_internal_ws_scope(frame))
            return await orig_send(frame, _from_remote=_from_remote)

        bc.send = _capture  # type: ignore[method-assign]
        try:
            a = client.post(
                "/api/incidents",
                json={"title": "Cluster A", "category": "fire", "latitude": -6.361, "longitude": 106.827, "location_source": "gps"},
            ).json()
            b = client.post(
                "/api/incidents",
                json={"title": "Cluster B", "category": "fire", "latitude": -6.3611, "longitude": 106.8271, "location_source": "gps"},
            ).json()
            captured.clear()

            split_res = client.post(f"/api/incidents/{a['id']}/split", json={"reason": "Dua lokasi berbeda"}, headers=admin_h)
            assert split_res.status_code == 200, split_res.text
            sibling_frames = [f for f in captured if f.get("type") == "incident.updated" and f.get("id") == b["id"]]
            assert sibling_frames and sibling_frames[-1]["cluster_id"] is None
            assert "latitude" not in sibling_frames[-1]
            assert "latitude" not in (sibling_frames[-1].get("incident") or {})

            c = client.post(
                "/api/incidents",
                json={"title": "Dedup Primary", "category": "fire", "latitude": -6.371, "longitude": 106.837, "location_source": "gps"},
            ).json()
            d = client.post(
                "/api/incidents",
                json={"title": "Dedup Dup", "category": "fire", "latitude": -6.3711, "longitude": 106.8371, "location_source": "gps"},
            ).json()
            captured.clear()

            dedup_res = client.post(
                f"/api/incidents/{c['id']}/deduplicate",
                json={"duplicate_ids": [d["id"]]},
                headers=admin_h,
            )
            assert dedup_res.status_code == 200, dedup_res.text
            dup_frames = [f for f in captured if f.get("type") == "incident.updated" and f.get("id") == d["id"]]
            assert dup_frames and dup_frames[-1]["deduplicated_into"] == c["id"]
            assert "latitude" not in (dup_frames[-1].get("incident") or {})
        finally:
            bc.send = orig_send  # type: ignore[method-assign]

