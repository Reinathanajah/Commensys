"""PostGIS ST_DWithin spatial query helpers for nearby volunteers and DBSCAN incident candidates."""

from __future__ import annotations

import logging
from typing import Any

from .sql_contracts import iso_or_none, run_in_savepoint

_LOGGER = logging.getLogger("commencys.postgres_spatial")


def pg_find_nearby_presence(
    conn: Any,
    *,
    latitude: float,
    longitude: float,
    radius_m: float = 5000.0,
    max_age_s: float = 300.0,
    role: str = "volunteer",
) -> list[dict[str, Any]]:
    """Query active presence records within radius_m using PostGIS ST_DWithin + updated_at."""

    def _query() -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT user_id, username, display_name, role, latitude, longitude, accuracy_m, "
                "location_source, updated_at, updated_epoch, is_online, "
                "ST_Distance(COALESCE(geom, ST_SetSRID(ST_MakePoint(longitude, latitude), 4326)::geography), "
                "ST_SetSRID(ST_MakePoint(%s, %s), 4326)::geography) AS distance_m "
                "FROM public.user_presence WHERE is_online = TRUE AND role = %s "
                "AND updated_at >= (now() - (%s * interval '1 second')) "
                "AND ST_DWithin(COALESCE(geom, ST_SetSRID(ST_MakePoint(longitude, latitude), 4326)::geography), "
                "ST_SetSRID(ST_MakePoint(%s, %s), 4326)::geography, %s) ORDER BY distance_m ASC",
                (longitude, latitude, role, float(max_age_s), longitude, latitude, float(radius_m)),
            )
            return [
                {
                    **dict(r),
                    "latitude": float(r["latitude"]),
                    "longitude": float(r["longitude"]),
                    "distance_m": float(r.get("distance_m") or 0.0),
                    "updated_at": iso_or_none(r.get("updated_at")),
                }
                for r in cur.fetchall()
            ]

    return list(
        run_in_savepoint(
            conn,
            "sp_commencys_spatial_presence",
            _query,
            logger=_LOGGER,
            ignore_missing_column=True,
            log_msg="Spatial presence query failed",
            default=[],
        )
        or []
    )


def pg_find_dbscan_candidates(
    conn: Any,
    *,
    latitude: float,
    longitude: float,
    radius_m: float = 500.0,
    window_s: float = 1800.0,
) -> list[dict[str, Any]]:
    """Query active non-terminal incidents within radius_m and time window via ST_DWithin."""

    def _query() -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id, category, severity, urgency, status, cluster_id, created_at, "
                "ST_Y(geom::geometry) AS latitude, ST_X(geom::geometry) AS longitude, "
                "ST_Distance(geom, ST_SetSRID(ST_MakePoint(%s, %s), 4326)::geography) AS distance_m "
                "FROM public.incidents WHERE status NOT IN ('resolved', 'cancelled') "
                "AND created_at >= (now() - (%s * interval '1 second')) "
                "AND ST_DWithin(geom, ST_SetSRID(ST_MakePoint(%s, %s), 4326)::geography, %s) ORDER BY created_at DESC",
                (longitude, latitude, float(window_s), longitude, latitude, float(radius_m)),
            )
            return [
                {
                    **dict(r),
                    "latitude": float(r["latitude"]),
                    "longitude": float(r["longitude"]),
                    "distance_m": float(r.get("distance_m") or 0.0),
                    "created_at": iso_or_none(r.get("created_at")),
                }
                for r in cur.fetchall()
            ]

    return list(
        run_in_savepoint(
            conn,
            "sp_commencys_spatial_dbscan",
            _query,
            logger=_LOGGER,
            log_msg="Spatial DBSCAN query failed",
            default=[],
        )
        or []
    )


def pg_find_incidents_within_radius(
    conn: Any,
    *,
    latitude: float,
    longitude: float,
    radius_m: float = 25000.0,
    limit: int = 1000,
) -> list[dict[str, Any]] | None:
    """Query incident IDs within radius_m of WGS84 point using PostGIS ST_DWithin + GIST geom."""

    def _query() -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id, ST_Distance(geom, ST_SetSRID(ST_MakePoint(%s, %s), 4326)::geography) AS distance_m "
                "FROM public.incidents WHERE status <> 'purged' "
                "AND ST_DWithin(geom, ST_SetSRID(ST_MakePoint(%s, %s), 4326)::geography, %s) "
                "ORDER BY created_at DESC LIMIT %s",
                (longitude, latitude, longitude, latitude, float(radius_m), max(1, min(int(limit), 2000))),
            )
            return [{"id": str(r["id"]), "distance_m": float(r.get("distance_m") or 0.0)} for r in cur.fetchall()]

    return run_in_savepoint(
        conn,
        "sp_commencys_spatial_incidents",
        _query,
        logger=_LOGGER,
        log_msg="Spatial incident filter failed",
        default=None,
    )


def pg_find_incidents_within_polygon(
    conn: Any,
    *,
    geojson_str: str,
    outer_tolerance_m: float = 5000.0,
    limit: int = 1000,
) -> list[dict[str, Any]] | None:
    """Query all active+archived incidents inside or within outer_tolerance_m of polygon perimeter."""

    def _query() -> list[dict[str, Any]]:
        with conn.cursor() as cur:
            cur.execute(
                "WITH ref AS ("
                "  SELECT ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON(%s), 4326)), 3)::geography AS poly_geog"
                ") "
                "SELECT i.id, ST_Distance(i.geom, ref.poly_geog) AS distance_m "
                "FROM public.incidents i, ref "
                "WHERE i.status <> 'purged' "
                "AND NOT ST_IsEmpty(ref.poly_geog::geometry) "
                "AND ST_DWithin(i.geom, ref.poly_geog, %s) "
                "ORDER BY i.created_at DESC LIMIT %s",
                (geojson_str, float(outer_tolerance_m), max(1, min(int(limit), 2000))),
            )
            return [{"id": str(r["id"]), "distance_m": float(r.get("distance_m") or 0.0)} for r in cur.fetchall()]

    return run_in_savepoint(
        conn,
        "sp_commencys_spatial_polygon",
        _query,
        logger=_LOGGER,
        log_msg="Spatial polygon filter failed",
        default=None,
    )
