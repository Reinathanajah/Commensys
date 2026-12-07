from __future__ import annotations

import json
import os
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from backend.app import main
from backend.app.persistence.postgres.spatial_queries import pg_find_incidents_within_polygon
from backend.app.routing.geocoder import (
    distance_to_multipolygon_m,
    reset_boundary_cache,
    reset_wilayah_cache,
    set_boundary_transport_for_tests,
    set_wilayah_transport_for_tests,
)
from .conftest import login


def test_polygon_outer_boundary_jarak_terluar_and_postgis_sql(isolated_07_env: Path) -> None:
    # Elongated East-West Kelurahan polygon (~4.4 km wide) to prove edge distance != centroid circle.
    elongated_ring = [[-6.365, 106.810], [-6.365, 106.850], [-6.375, 106.850], [-6.375, 106.810], [-6.365, 106.810]]

    def _wilayah(req: httpx.Request) -> httpx.Response:
        if str(req.url).endswith("/v2/districts/32.76.json"):
            return httpx.Response(200, json={"data": [{"id": "32.76.06", "name": "Beji", "lat": -6.370, "lng": 106.830}]})
        if str(req.url).endswith("/v2/villages/32.76.06.json"):
            return httpx.Response(200, json={"data": [{"id": "32.76.06.1003", "name": "Pondok Cina", "lat": -6.370, "lng": 106.830}]})
        return httpx.Response(404)

    def _boundary(req: httpx.Request) -> httpx.Response:
        if str(req.url).endswith("/v2/paths/32.76.06.1003.json"):
            return httpx.Response(200, json={"data": {"id": "32.76.06.1003", "path": [elongated_ring]}})
        return httpx.Response(404)

    reset_wilayah_cache()
    reset_boundary_cache()
    set_wilayah_transport_for_tests(httpx.MockTransport(_wilayah))
    set_boundary_transport_for_tests(httpx.MockTransport(_boundary))
    try:
        # 1. Inside near eastern edge (~2.1km from centroid) -> 0.0m from boundary!
        assert distance_to_multipolygon_m(-6.370, 106.849, [elongated_ring]) == 0.0
        # 2. ~1.44 km outside eastern edge (106.850 -> 106.863) -> included in 2km outer tolerance, excluded by 5km only if further
        assert 1200.0 < distance_to_multipolygon_m(-6.370, 106.863, [elongated_ring]) < 2000.0

        with TestClient(main.app) as client:
            resolved = client.get(
                "/api/geo/wilayah/resolve",
                params={"province_id": "32", "regency_id": "32.76", "district_id": "32.76.06", "village_id": "32.76.06.1003", "radius_m": 2000},
            ).json()
            assert resolved["requires_outer_distance"] is True and resolved["has_polygon"] is True
            assert len(resolved["boundary_rings"]) == 1

            inside_edge = client.post("/api/sos", json={"category": "medical", "description": "Ujung Timur Dalam", "latitude": -6.370, "longitude": 106.849, "location_source": "gps"}).json()["id"]
            near_edge_1_4km = client.post("/api/sos", json={"category": "other", "description": "1.4km Luar Tepi", "latitude": -6.370, "longitude": 106.863, "location_source": "gps"}).json()["id"]
            outside_3_5km = client.post("/api/sos", json={"category": "fire", "description": "3.5km Luar Tepi", "latitude": -6.370, "longitude": 106.882, "location_source": "gps"}).json()["id"]
            far_15km = client.post("/api/sos", json={"category": "other", "description": "Jauh 15km", "latitude": -6.520, "longitude": 106.950, "location_source": "gps"}).json()["id"]
            adm_tok, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
            assert client.post(f"/api/incidents/{near_edge_1_4km}/status", headers={"Authorization": f"Bearer {adm_tok}"}, json={"status": "resolved", "reason": "Arsip"}).status_code == 200

            ids_2km = {t["id"] for t in client.get("/api/incidents", params={"region_code": "32.76.06.1003", "admin_level": "village", "radius_m": 2000}).json()}
            assert inside_edge in ids_2km and near_edge_1_4km in ids_2km
            assert outside_3_5km not in ids_2km and far_15km not in ids_2km

            ids_5km = {t["id"] for t in client.get("/api/incidents", params={"region_code": "32.76.06.1003", "admin_level": "village", "radius_m": 5000}).json()}
            assert inside_edge in ids_5km and near_edge_1_4km in ids_5km and outside_3_5km in ids_5km
            assert far_15km not in ids_5km
    finally:
        set_boundary_transport_for_tests(None)
        set_wilayah_transport_for_tests(None)
        reset_boundary_cache()
        reset_wilayah_cache()

    queries: list[str] = []

    class _Cur:
        def __enter__(self): return self
        def __exit__(self, *a): return False
        def execute(self, sql, params=None): queries.append(" ".join(sql.split()))
        def fetchall(self): return [{"id": "POLY-1", "distance_m": 0.0}]

    class _Conn:
        def cursor(self): return _Cur()
        def execute(self, sql, params=None): queries.append(" ".join(sql.split()))

    geojson = json.dumps({"type": "MultiPolygon", "coordinates": [[[[pt[1], pt[0]] for pt in elongated_ring]]]})
    assert pg_find_incidents_within_polygon(_Conn(), geojson_str=geojson, outer_tolerance_m=5000.0) == [{"id": "POLY-1", "distance_m": 0.0}]
    assert any("ST_GeomFromGeoJSON" in q and "ST_CollectionExtract" in q and "ST_DWithin(i.geom, ref.poly_geog" in q for q in queries)
