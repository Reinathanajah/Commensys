from __future__ import annotations

import os
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from backend.app import main
from backend.app.persistence.postgres.spatial_queries import pg_find_incidents_within_radius
from backend.app.routing.geocoder import reset_wilayah_cache, set_autolocate_transport_for_tests, set_wilayah_transport_for_tests
from .conftest import login


def test_wilayah_dynamic_cascade_and_resolve_with_mock_cdn(isolated_07_env: Path) -> None:
    def _handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        if url.endswith("/v2/provinces.json"):
            return httpx.Response(200, json={"data": [{"id": "32", "name": "Jawa Barat", "lat": -6.9, "lng": 107.6}, {"id": "51", "name": "Bali", "lat": -8.4, "lng": 115.1}]})
        if url.endswith("/v2/regencies/32.json"):
            return httpx.Response(200, json={"data": [{"id": "32.76", "name": "Kota Depok", "lat": -6.39, "lng": 106.82}]})
        if url.endswith("/v2/districts/32.76.json"):
            return httpx.Response(200, json={"data": [{"id": "32.76.06", "name": "Beji", "lat": -6.37, "lng": 106.81}]})
        if url.endswith("/v2/villages/32.76.06.json"):
            return httpx.Response(200, json={"data": [{"id": "32.76.06.1003", "name": "Pondok Cina", "lat": -6.364, "lng": 106.828}]})
        return httpx.Response(404)

    reset_wilayah_cache()
    set_wilayah_transport_for_tests(httpx.MockTransport(_handler))
    try:
        with TestClient(main.app) as client:
            assert [p["name"] for p in client.get("/api/geo/wilayah/provinces").json()["items"]] == ["Bali", "Jawa Barat"]
            assert client.get("/api/geo/wilayah/regencies/32").json()["items"][0]["id"] == "32.76"
            assert client.get("/api/geo/wilayah/districts/32.76").json()["items"][0]["name"] == "Beji"
            assert client.get("/api/geo/wilayah/villages/32.76.06").json()["items"][0]["name"] == "Pondok Cina"
            assert client.get("/api/geo/wilayah/districts/bad-..id").status_code == 400
            resolved = client.get("/api/geo/wilayah/resolve", params={"province_id": "32", "regency_id": "32.76", "district_id": "32.76.06", "village_id": "32.76.06.1003", "radius_m": 5000}).json()
            assert resolved["resolved"] is True and resolved["level"] == "village" and abs(resolved["lat"] - (-6.364)) < 1e-6
    finally:
        set_wilayah_transport_for_tests(None)
        reset_wilayah_cache()


def test_incidents_global_active_and_archive_spatial_filter_and_postgis(isolated_07_env: Path) -> None:
    with TestClient(main.app) as client:
        depok_active = client.post("/api/sos", json={"category": "medical", "description": "Aktif Depok", "latitude": -6.364, "longitude": 106.828, "location_source": "gps"}).json()["id"]
        depok_arch = client.post("/api/sos", json={"category": "other", "description": "Arsip Depok", "latitude": -6.366, "longitude": 106.830, "location_source": "gps"}).json()["id"]
        bali_arch = client.post("/api/sos", json={"category": "fire", "description": "Arsip Denpasar", "latitude": -8.6705, "longitude": 115.2317, "location_source": "gps"}).json()["id"]
        adm_tok, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        assert client.post(f"/api/incidents/{depok_arch}/status", headers={"Authorization": f"Bearer {adm_tok}"}, json={"status": "resolved", "reason": "Selesai"}).status_code == 200
        assert client.post(f"/api/incidents/{bali_arch}/status", headers={"Authorization": f"Bearer {adm_tok}"}, json={"status": "cancelled", "reason": "Dibatalkan"}).status_code == 200

        near_depok = {t["id"]: t["status"] for t in client.get("/api/incidents", params={"center_lat": -6.364, "center_lng": 106.828, "radius_m": 5000, "admin_level": "radius"}).json()}
        assert depok_active in near_depok and depok_arch in near_depok and near_depok[depok_arch] == "resolved"
        assert bali_arch not in near_depok

    queries: list[str] = []

    class _Cur:
        def __enter__(self): return self
        def __exit__(self, *a): return False
        def execute(self, sql, params=None): queries.append(" ".join(sql.split()))
        def fetchall(self): return [{"id": "INC-PG-1", "distance_m": 420.5}]

    class _Conn:
        def cursor(self): return _Cur()
        def execute(self, sql, params=None): queries.append(" ".join(sql.split()))

    assert pg_find_incidents_within_radius(_Conn(), latitude=-6.364, longitude=106.828, radius_m=5000.0) == [{"id": "INC-PG-1", "distance_m": 420.5}]
    assert any("ST_DWithin(geom" in q and "status <> 'purged'" in q for q in queries)


def test_auto_locate_cloud_ip_and_w3c_sensor_fusion(isolated_07_env: Path) -> None:
    def _cloud(req: httpx.Request) -> httpx.Response:
        if "ipwho.is" in str(req.url):
            return httpx.Response(200, json={"success": True, "latitude": -6.2088, "longitude": 106.8456})
        if "geojs.io" in str(req.url):
            return httpx.Response(200, json={"latitude": "-6.2090", "longitude": "106.8450", "accuracy": 5})
        return httpx.Response(404)

    set_autolocate_transport_for_tests(httpx.MockTransport(_cloud))
    try:
        with TestClient(main.app) as client:
            cloud_res = client.post("/api/geo/auto-locate", json={}).json()
            assert cloud_res["resolved"] is True and abs(cloud_res["lat"] - (-6.2089)) < 0.01
            assert cloud_res["source"] in {"cloud_ip_geojs", "cloud_ip_ipwho"}

            w3c_res = client.post("/api/geo/auto-locate", json={"browser_lat": -6.3642, "browser_lng": 106.8286, "browser_accuracy_m": 18.0}).json()
            assert w3c_res["resolved"] is True and w3c_res["source"] == "w3c_browser_geolocation"
            assert abs(w3c_res["lat"] - (-6.3642)) < 1e-4
    finally:
        set_autolocate_transport_for_tests(None)


def test_wilayah_resolve_handles_lon_keyed_geocoder_fallback(isolated_07_env: Path) -> None:
    """Regression test for Schemathesis ST101: geocoder fallback returns 'lon', never crash with KeyError('lng')."""
    reset_wilayah_cache()
    set_wilayah_transport_for_tests(httpx.MockTransport(lambda _req: httpx.Response(200, json={"data": []})))
    try:
        with TestClient(main.app) as client:
            resp = client.get("/api/geo/wilayah/resolve", params={"province_name": "Jawa Barat", "regency_name": "Depok"})
            assert resp.status_code == 200, resp.text
            body = resp.json()
            assert body["resolved"] is True and isinstance(body["lat"], float) and isinstance(body["lng"], float)
            bad = client.get("/api/geo/wilayah/resolve", params={"regency_id": "bad..code", "district_id": "x"})
            assert bad.status_code == 400
    finally:
        set_wilayah_transport_for_tests(None)
        reset_wilayah_cache()
