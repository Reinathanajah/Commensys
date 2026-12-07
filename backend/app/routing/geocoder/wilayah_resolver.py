"""Indonesian region centroid, boundary polygon, & zoom resolution."""

from __future__ import annotations

from typing import Any

from .city_index import INDONESIAN_CITY_INDEX
from .resolver import search_indonesian_locations
from .wilayah_geometry import fetch_region_boundary
from .wilayah_codes import normalize_admin_name
from .wilayah_indonesia import fetch_districts, fetch_provinces, fetch_regencies, fetch_villages
from .wilayah_spatial import LEVEL_DEFAULTS


def _find_by_id_or_name(items: list[dict[str, Any]], code: str, name: str) -> dict[str, Any] | None:
    target_id, target_name = str(code or "").strip(), normalize_admin_name(name)
    for item in items:
        if target_id and str(item.get("id") or "") == target_id:
            return item
    for item in items:
        if target_name and normalize_admin_name(str(item.get("name") or "")) == target_name:
            return item
    return None


def _radius_to_zoom(radius_m: float, fallback_zoom: int) -> int:
    for limit, z in ((1500, 15), (3000, 14), (6000, 13), (12000, 12), (30000, 11), (60000, 10), (120000, 9)):
        if radius_m <= limit:
            return z
    return min(fallback_zoom, 8)


def _infer_parent(child_id: str, segments: int) -> str:
    parts = [p for p in str(child_id or "").split(".") if p]
    return ".".join(parts[:segments]) if len(parts) > segments else ""


async def resolve_wilayah_location(
    *,
    province_id: str = "",
    province_name: str = "",
    regency_id: str = "",
    regency_name: str = "",
    district_id: str = "",
    district_name: str = "",
    village_id: str = "",
    village_name: str = "",
    radius_m: float | None = None,
) -> dict[str, Any]:
    """Resolve centroid lat/lng, zoom, and optional sub-city outer boundary rings."""
    dist_id = district_id or _infer_parent(village_id, 3)
    reg_id = regency_id or _infer_parent(dist_id or district_id, 2)
    prov_id = province_id or _infer_parent(reg_id or regency_id, 1)

    chosen_item, level, target_code = None, "", ""
    if (village_id or village_name) and dist_id:
        chosen_item, level = _find_by_id_or_name(await fetch_villages(dist_id), village_id, village_name), "village"
        target_code = str((chosen_item or {}).get("id") or village_id or "").strip()
    elif district_id or district_name:
        chosen_item = _find_by_id_or_name(await fetch_districts(reg_id), district_id, district_name) if reg_id else None
        level, target_code = "district", str((chosen_item or {}).get("id") or district_id or "").strip()
    elif regency_id or regency_name:
        chosen_item, level = _find_by_id_or_name(await fetch_regencies(prov_id), regency_id, regency_name), "regency"
        target_code = str((chosen_item or {}).get("id") or regency_id or "").strip()
    elif province_id or province_name:
        chosen_item, level = _find_by_id_or_name(await fetch_provinces(), province_id, province_name), "province"
        target_code = str((chosen_item or {}).get("id") or province_id or "").strip()

    if not level:
        return {"resolved": False}

    parts = [p for p in (village_name, district_name, regency_name, province_name, "Indonesia") if str(p or "").strip()]
    label = ", ".join(parts[:-1]) or (chosen_item or {}).get("name") or "Indonesia"
    base_zoom, default_radius_m = LEVEL_DEFAULTS[level]
    rad_val: float | None = (
        float(radius_m)
        if isinstance(radius_m, (int, float)) and not isinstance(radius_m, bool) and radius_m > 0
        else None
    )
    eff_radius = rad_val if rad_val is not None else default_radius_m
    zoom = _radius_to_zoom(rad_val, base_zoom) if rad_val is not None else base_zoom

    sub_meta: dict[str, Any] = {"region_code": target_code, "requires_outer_distance": level in {"district", "village"}}
    if level in {"district", "village"} and target_code:
        boundary = await fetch_region_boundary(target_code, query_label=", ".join(parts[:-1]))
        sub_meta.update(
            {
                "has_polygon": boundary["has_polygon"],
                "boundary_rings": boundary["rings"],
                "bbox": boundary["bbox"],
                "boundary_source": boundary["source"],
            }
        )

    if (
        chosen_item
        and isinstance(chosen_item.get("lat"), (int, float))
        and isinstance(chosen_item.get("lng"), (int, float))
    ):
        return {
            "resolved": True,
            "level": level,
            "label": label,
            "lat": float(chosen_item["lat"]),
            "lng": float(chosen_item["lng"]),
            "zoom": zoom,
            "effective_radius_m": eff_radius,
            "source": "wilayah_v2",
            **sub_meta,
        }

    geo = await search_indonesian_locations(", ".join(parts), limit=1)
    if geo:
        raw_lat = geo[0].get("lat")
        raw_lng = geo[0].get("lng") if geo[0].get("lng") is not None else geo[0].get("lon")
        if raw_lat is not None and raw_lng is not None:
            return {
                "resolved": True,
                "level": level,
                "label": label,
                "lat": float(raw_lat),
                "lng": float(raw_lng),
                "zoom": zoom,
                "effective_radius_m": eff_radius,
                "source": str(geo[0].get("source") or "geocoder"),
                **sub_meta,
            }

    norm = normalize_admin_name(regency_name or province_name or "")
    fallback = next(
        (
            c
            for c in INDONESIAN_CITY_INDEX
            if normalize_admin_name(c["province"]) == norm or normalize_admin_name(c["name"]) in norm
        ),
        None,
    )
    if fallback:
        return {
            "resolved": True,
            "level": level,
            "label": label,
            "lat": float(fallback["lat"]),
            "lng": float(fallback["lng"]),
            "zoom": zoom,
            "effective_radius_m": eff_radius,
            "source": "city_index",
            **sub_meta,
        }
    return {"resolved": False, "level": level, "label": label, **sub_meta}
