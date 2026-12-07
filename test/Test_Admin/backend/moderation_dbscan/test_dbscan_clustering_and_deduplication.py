from __future__ import annotations
import math
import os
from types import SimpleNamespace

from datetime import datetime, timedelta, timezone
from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.triage import ai_pipeline
from backend.app.triage import cluster_linker
from backend.app.triage import clustering
from backend.app.triage.clustering import compute_dbscan_clusters
from .conftest import auth_hdr, login, recv_until_bounded


def _iso_offset(minutes_ago: int) -> str:
    return (datetime.now(timezone.utc) - timedelta(minutes=minutes_ago)).isoformat()


def test_dbscan_unit_parity_temporal_spatial_and_seam_guard():
    import asyncio
    iso_now = _iso_offset(2)
    linked = asyncio.run(
        ai_pipeline.cluster(
            {"id": "T-BASE", "category": "fire", "status": "open", "latitude": -6.3610, "longitude": 106.8270, "created_at": iso_now},
            [
                {"id": "T-PEER", "category": "fire", "status": "acknowledged", "latitude": -6.3612, "longitude": 106.8272, "created_at": iso_now},
                {"id": "T-OTHER", "category": "security", "status": "acknowledged", "latitude": -6.3612, "longitude": 106.8272, "created_at": iso_now},
            ],
        )
    )
    assert linked == ["T-PEER"]

    # F046-101: single named reporter duplicates at identical spot do NOT auto-cluster
    spam_only = clustering.compute_dbscan_clusters(
        [
            {"id": "SP-1", "reporter_id": "u-spam", "category": "fire", "status": "acknowledged", "latitude": -6.3610, "longitude": 106.8270, "created_at": _iso_offset(2)},
            {"id": "SP-2", "reporter_id": "u-spam", "category": "fire", "status": "acknowledged", "latitude": -6.3611, "longitude": 106.8271, "created_at": _iso_offset(3)},
        ],
        eps_m=150.0,
        window_minutes=30,
        min_samples=2,
    )
    assert spam_only == {}

    tickets_fire_and_noise = [
        {"id": "T-1", "category": "fire", "status": "acknowledged", "latitude": -6.3610, "longitude": 106.8270, "created_at": _iso_offset(2)},
        {"id": "T-2", "category": "fire", "status": "acknowledged", "latitude": -6.3613, "longitude": 106.8273, "created_at": _iso_offset(5)},
        {"id": "T-FAR", "category": "fire", "status": "acknowledged", "latitude": -6.3750, "longitude": 106.8270, "created_at": _iso_offset(3)},
        {"id": "T-OLD", "category": "fire", "status": "acknowledged", "latitude": -6.3611, "longitude": 106.8271, "created_at": _iso_offset(65)},
        {"id": "T-CAT", "category": "medical", "status": "acknowledged", "latitude": -6.3611, "longitude": 106.8271, "created_at": _iso_offset(3)},
        {"id": "T-LOCK", "category": "fire", "status": "acknowledged", "latitude": -6.3611, "longitude": 106.8271, "created_at": _iso_offset(3), "cluster_split_locked": True},
        {"id": "T-RES", "category": "fire", "status": "resolved", "latitude": -6.3611, "longitude": 106.8271, "created_at": _iso_offset(3)},
    ]
    grouped = clustering.compute_dbscan_clusters(tickets_fire_and_noise, eps_m=150.0, window_minutes=30, min_samples=2)
    assert set(grouped.keys()) == {"T-1", "T-2"}
    cid = grouped["T-1"]["cluster_id"]
    assert cid.startswith("CLS-")
    assert grouped["T-2"]["cluster_id"] == cid
    meta = grouped["T-1"]["cluster_meta"]
    assert meta["algorithm"] == "dbscan-spatiotemporal-v1"
    assert meta["peer_ids"] == ["T-1", "T-2"]
    assert 0 < meta["max_distance_m"] < 150.0
    assert 2.0 <= meta["time_span_minutes"] <= 4.0

    # SOS category is compatible with active incidents in spatial/temporal proximity.
    with_sos = clustering.compute_dbscan_clusters(
        [
            tickets_fire_and_noise[0],
            {"id": "T-SOS", "category": "sos", "status": "acknowledged", "latitude": -6.3612, "longitude": 106.8272, "created_at": _iso_offset(4)},
        ],
        eps_m=150.0,
        window_minutes=30,
        min_samples=2,
    )
    assert set(with_sos.keys()) == {"T-1", "T-SOS"}

    # Verify pure-Python DBSCAN matches sklearn output identically on the same pool.
    pure = clustering._pure_dbscan_labels(
        [
            [0.0, 0.3, 4.0],
            [0.3, 0.0, 4.0],
            [4.0, 4.0, 0.0],
        ],
        min_samples=2,
    )
    assert pure == [0, 0, -1]


def test_dbscan_vertical_slice_recompute_deduplicate_split_ws_and_reload(isolated_07_env: Path):
    with TestClient(main.app) as client:
        rep_tok, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        admin_tok, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        rep_h = auth_hdr(rep_tok)
        admin_h = auth_hdr(admin_tok)

        assert client.post("/api/clusters/recompute", json={}, headers=rep_h).status_code == 403

        a = client.post(
            "/api/incidents",
            json={
                "title": "Kebakaran Panel Listrik A",
                "description": "Api dan asap tebal dari gardu dekat FTUI sisi timur.",
                "category": "fire",
                "latitude": -6.3610,
                "longitude": 106.8270,
                "location_source": "gps",
            },
            headers=rep_h,
        ).json()
        b = client.post(
            "/api/incidents",
            json={
                "title": "Kebakaran Panel Listrik B",
                "description": "Percikan kabel di koridor gedung sebelah.",
                "category": "fire",
                "latitude": -6.36125,
                "longitude": 106.82725,
                "location_source": "gps",
            },
        ).json()
        far = client.post(
            "/api/incidents",
            json={
                "title": "Kebakaran Gudang Jauh",
                "description": "Lokasi berbeda jauh dari pusat FTUI.",
                "category": "fire",
                "latitude": -6.4100,
                "longitude": 106.9000,
                "location_source": "gps",
            },
        ).json()

        a_view = client.get(f"/api/incidents/{a['id']}").json()
        b_view = client.get(f"/api/incidents/{b['id']}").json()
        far_view = client.get(f"/api/incidents/{far['id']}").json()
        assert a_view["cluster_id"] is not None
        assert a_view["cluster_id"] == b_view["cluster_id"]
        assert far_view["cluster_id"] is None
        assert a_view["cluster_meta"]["peer_ids"] == sorted([a["id"], b["id"]])

        with client.websocket_connect(f"/ws/alerts?token={admin_tok}") as ws:
            dedup = client.post(f"/api/incidents/{a['id']}/deduplicate", json={}, headers=admin_h)
            assert dedup.status_code == 200
            assert b["id"] in dedup.json()["deduplicated_ids"]
            ws_updated = recv_until_bounded(
                ws, "incident.updated", predicate=lambda f: f.get("incident", {}).get("id") == b["id"]
            )
            assert ws_updated["incident"]["deduplicated_into"] == a["id"]
            # Reporter description is preserved intact (non-destructive deduplicate).
            assert ws_updated["incident"]["description"] == "Percikan kabel di koridor gedung sebelah."
            assert b["id"] in (client.get(f"/api/incidents/{a['id']}").json().get("cluster_meta") or {}).get("deduplicated_ids", [])

            split = client.post(f"/api/incidents/{a['id']}/split", json={"reason": "Lokasi gedung terpisah"}, headers=admin_h)
            assert split.status_code == 200
            assert split.json()["cluster_split_locked"] is True
            assert split.json()["cluster_id"] is None
            recv_until_bounded(
                ws,
                "incident.cluster_split",
                predicate=lambda f: f.get("id") == a["id"] or f.get("incident_id") == a["id"],
            )

        recomp = client.post("/api/clusters/recompute", json={"eps_m": 250, "window_minutes": 30}, headers=admin_h)
        assert recomp.status_code == 200
        assert client.get(f"/api/incidents/{a['id']}").json()["cluster_id"] is None

    # Reload from SQLite and verify split lock + deduplicated_into survive restart.
    main.configure_state_store(isolated_07_env)
    with TestClient(main.app) as client2:
        a_persisted = client2.get(f"/api/incidents/{a['id']}").json()
        b_persisted = client2.get(f"/api/incidents/{b['id']}").json()
        assert a_persisted["cluster_split_locked"] is True
        assert a_persisted["cluster_id"] is None
        assert b_persisted["deduplicated_into"] == a["id"]


def test_dbscan_ai_category_disambiguation_and_deduplicated_reporter_guard(isolated_07_env: Path):
    base_ts = _iso_offset(2)
    res_diff = compute_dbscan_clusters(
        [
            {"id": "O-1", "reporter_id": "r1", "category": "other", "ai_category": "fire", "status": "acknowledged", "latitude": -6.3610, "longitude": 106.8270, "created_at": base_ts},
            {"id": "O-2", "reporter_id": "r2", "category": "other", "ai_category": "medical", "status": "acknowledged", "latitude": -6.3611, "longitude": 106.8271, "created_at": base_ts},
        ]
    )
    assert res_diff == {}
    res_same = compute_dbscan_clusters(
        [
            {"id": "S-1", "reporter_id": "r1", "category": "other", "ai_category": "fire", "status": "acknowledged", "latitude": -6.3610, "longitude": 106.8270, "created_at": base_ts},
            {"id": "S-2", "reporter_id": "r2", "category": "other", "ai_category": "fire", "status": "acknowledged", "latitude": -6.3611, "longitude": 106.8271, "created_at": base_ts},
        ]
    )
    assert "S-1" in res_same and res_same["S-1"]["cluster_id"] == res_same["S-2"]["cluster_id"]

    with TestClient(main.app) as client:
        rep_a_tok, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        admin_tok, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        client.post(
            "/api/users",
            json={"username": "rep_b_dedup", "password": "repBPass2026!", "role": "reporter", "verified": True},
            headers=auth_hdr(admin_tok),
        )
        rep_b_tok, _ = login(client, "rep_b_dedup", "repBPass2026!")

        prim_res = client.post("/api/incidents", json={"title": "Insiden Utama", "description": "Insiden utama aktif.", "category": "fire", "latitude": -6.361, "longitude": 106.827, "location_source": "gps"}, headers=auth_hdr(rep_a_tok))
        assert prim_res.status_code == 201
        prim = prim_res.json()
        dup_res = client.post("/api/incidents", json={"title": "Insiden Duplikat", "description": "Insiden duplikat dekat utama.", "category": "fire", "latitude": -6.3611, "longitude": 106.8271, "location_source": "gps"}, headers=auth_hdr(rep_b_tok))
        assert dup_res.status_code == 201
        dup = dup_res.json()
        assert client.post(f"/api/incidents/{prim['id']}/deduplicate", json={"duplicate_ids": [dup["id"]]}, headers=auth_hdr(admin_tok)).status_code == 200
        blocked_new = client.post("/api/incidents", json={"title": "Broadcast Baru", "description": "Harus ditolak karena primary masih aktif.", "category": "fire", "latitude": -6.362, "longitude": 106.828, "location_source": "gps"}, headers=auth_hdr(rep_b_tok))
        assert blocked_new.status_code == 409

    # Primary cluster_meta.deduplicated_ids also survives SQLite reload when not split.
    main.configure_state_store(isolated_07_env)
    with TestClient(main.app) as client_reloaded:
        prim_reloaded = client_reloaded.get(f"/api/incidents/{prim['id']}").json()
        assert dup["id"] in (prim_reloaded.get("cluster_meta") or {}).get("deduplicated_ids", [])

        # Calling deduplicate on a LATER-published cluster ticket still promotes earliest-published as primary.
        rep_c_tok, _ = login(client_reloaded, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        client_reloaded.post("/api/users", json={"username": "rep_d_prio", "password": "repDPass2026!", "role": "reporter", "verified": True}, headers=auth_hdr(rep_c_tok))
        client_reloaded.post("/api/users", json={"username": "rep_e_prio", "password": "repEPass2026!", "role": "reporter", "verified": True}, headers=auth_hdr(rep_c_tok))
        early_res = client_reloaded.post("/api/incidents", json={"title": "Banjir Blok Utara 1", "description": "Genangan banjir awal.", "category": "fire", "latitude": -6.365, "longitude": 106.825, "location_source": "gps"}, headers=auth_hdr(login(client_reloaded, "rep_d_prio", "repDPass2026!")[0]))
        late_res = client_reloaded.post("/api/incidents", json={"title": "Banjir Blok Utara 2", "description": "Genangan banjir susulan.", "category": "fire", "latitude": -6.3652, "longitude": 106.8252, "location_source": "gps"}, headers=auth_hdr(login(client_reloaded, "rep_e_prio", "repEPass2026!")[0]))
        assert early_res.status_code == 201 and late_res.status_code == 201
        early_inc, late_inc = early_res.json(), late_res.json()
        assert early_inc["id"] != late_inc["id"]
        late_view = client_reloaded.get(f"/api/incidents/{late_inc['id']}").json()
        assert late_view["cluster_meta"]["priority_by"] == "publish_time"
        assert late_view["cluster_meta"]["primary_incident_id"] == early_inc["id"]
        prio_dedup = client_reloaded.post(f"/api/incidents/{late_inc['id']}/deduplicate", json={}, headers=auth_hdr(rep_c_tok))
        assert prio_dedup.status_code == 200
        assert prio_dedup.json()["primary_incident_id"] == early_inc["id"]
        assert late_inc["id"] in prio_dedup.json()["deduplicated_ids"]

        # Calling deduplicate on an already-merged duplicate child must reject cleanly (409 Conflict).
        dup_child_retry = client_reloaded.post(f"/api/incidents/{late_inc['id']}/deduplicate", json={}, headers=auth_hdr(rep_c_tok))
        assert dup_child_retry.status_code == 409


def test_dbscan_nan_guard_publish_fallback_and_orphan_cluster_cleanup():
    iso_now = _iso_offset(4)
    res = compute_dbscan_clusters(
        [
            {"id": "BAD-NAN", "reporter_id": "r1", "category": "fire", "status": "broadcast", "latitude": math.nan, "longitude": 106.8270, "created_at": iso_now},
            {"id": "BAD-INF", "reporter_id": "r2", "category": "fire", "status": "broadcast", "latitude": -6.3610, "longitude": math.inf, "created_at": iso_now},
            {"id": "OK-1", "reporter_id": "r3", "category": "fire", "status": "broadcast", "latitude": -6.3610, "longitude": 106.8270, "stage_timestamps": {"broadcast": iso_now}},
            {"id": "OK-2", "reporter_id": "r4", "category": "fire", "status": "broadcast", "latitude": -6.3611, "longitude": 106.8271, "created_at": iso_now},
        ]
    )
    assert "BAD-NAN" not in res and "BAD-INF" not in res
    assert "OK-1" in res and "OK-2" in res and res["OK-1"]["cluster_id"] == res["OK-2"]["cluster_id"]

    store = {
        "ORPH-1": {"id": "ORPH-1", "reporter_id": "r1", "category": "fire", "status": "broadcast", "latitude": -6.361, "longitude": 106.827, "created_at": iso_now, "cluster_id": "CLS-OLD", "cluster_meta": {"primary_incident_id": "ORPH-1"}},
        "ORPH-2": {"id": "ORPH-2", "reporter_id": "r2", "category": "fire", "status": "resolved", "latitude": -6.3611, "longitude": 106.8271, "created_at": iso_now, "cluster_id": "CLS-OLD", "cluster_meta": {"primary_incident_id": "ORPH-1"}},
        "PRIM-KEEP": {"id": "PRIM-KEEP", "reporter_id": "r3", "category": "accident", "status": "broadcast", "latitude": -6.370, "longitude": 106.830, "created_at": iso_now, "cluster_id": "CLS-MERGED", "cluster_meta": {"deduplicated_ids": ["DUP-DONE"]}},
    }
    changed = cluster_linker.sync_store_dbscan_clusters(store, SimpleNamespace(dbscan_auto_link=True))
    assert changed == 3
    assert store["ORPH-1"]["cluster_id"] is None and store["ORPH-1"]["cluster_meta"] is None
    assert store["PRIM-KEEP"]["cluster_id"] is None
    assert store["PRIM-KEEP"]["cluster_meta"] == {"deduplicated_ids": ["DUP-DONE"]}
