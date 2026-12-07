"""Canonical Indonesian province/regency code tables and offline hierarchy fallback."""

from __future__ import annotations

import asyncio
import re
from typing import Any
from collections.abc import Awaitable, Callable

from .city_index import INDONESIAN_CITY_INDEX, INDONESIAN_PROVINCES

_ADMIN_PREFIX_RE = re.compile(r"^(?:kota|kabupaten|kab\.?|kecamatan|kec\.?|kelurahan|kel\.?|desa)\s+", re.I)


def normalize_admin_name(raw: Any) -> str:
    """Normalize Indonesian administrative labels by collapsing spaces and optional unit prefixes."""
    text = " ".join(str(raw or "").strip().lower().split())
    return _ADMIN_PREFIX_RE.sub("", text).strip()


PROVINCE_CODES: dict[str, str] = {
    "Aceh": "11",
    "Sumatera Utara": "12",
    "Sumatera Barat": "13",
    "Riau": "14",
    "Jambi": "15",
    "Sumatera Selatan": "16",
    "Bengkulu": "17",
    "Lampung": "18",
    "Kepulauan Bangka Belitung": "19",
    "Kepulauan Riau": "21",
    "DKI Jakarta": "31",
    "Jawa Barat": "32",
    "Jawa Tengah": "33",
    "Daerah Istimewa Yogyakarta": "34",
    "Jawa Timur": "35",
    "Banten": "36",
    "Bali": "51",
    "Nusa Tenggara Barat": "52",
    "Nusa Tenggara Timur": "53",
    "Kalimantan Barat": "61",
    "Kalimantan Tengah": "62",
    "Kalimantan Selatan": "63",
    "Kalimantan Timur": "64",
    "Kalimantan Utara": "65",
    "Sulawesi Utara": "71",
    "Sulawesi Tengah": "72",
    "Sulawesi Selatan": "73",
    "Sulawesi Tenggara": "74",
    "Gorontalo": "75",
    "Sulawesi Barat": "76",
    "Maluku": "81",
    "Maluku Utara": "82",
    "Papua": "91",
    "Papua Barat": "92",
    "Papua Selatan": "93",
    "Papua Tengah": "94",
    "Papua Pegunungan": "95",
    "Papua Barat Daya": "96",
}

QUICK_CITY_CODES: dict[tuple[str, str], str] = {
    ("DKI Jakarta", "Jakarta Selatan"): "31.74",
    ("DKI Jakarta", "Jakarta Timur"): "31.75",
    ("DKI Jakarta", "Jakarta Pusat"): "31.71",
    ("DKI Jakarta", "Jakarta Barat"): "31.73",
    ("DKI Jakarta", "Jakarta Utara"): "31.72",
    ("Jawa Barat", "Depok"): "32.76",
    ("Jawa Barat", "Bekasi"): "32.75",
    ("Jawa Barat", "Bogor"): "32.71",
    ("Jawa Barat", "Bandung"): "32.73",
    ("Banten", "Tangerang Selatan"): "36.74",
    ("Banten", "Tangerang"): "36.71",
    ("Jawa Tengah", "Semarang"): "33.74",
    ("Daerah Istimewa Yogyakarta", "Yogyakarta"): "34.71",
    ("Jawa Timur", "Surabaya"): "35.78",
    ("Jawa Timur", "Malang"): "35.73",
    ("Bali", "Denpasar"): "51.71",
    ("Lampung", "Bandar Lampung"): "18.71",
    ("Sumatera Utara", "Medan"): "12.71",
    ("Sumatera Selatan", "Palembang"): "16.71",
    ("Sulawesi Selatan", "Makassar"): "73.71",
    ("Kalimantan Timur", "Balikpapan"): "64.71",
}


def offline_wilayah_fallback(level: str, parent_id: str = "") -> list[dict[str, Any]]:
    """Build deterministic offline hierarchy from seeded INDONESIAN_CITY_INDEX."""
    if level == "provinces":
        items = []
        for prov in INDONESIAN_PROVINCES:
            code = PROVINCE_CODES.get(prov, "99")
            match = next((c for c in INDONESIAN_CITY_INDEX if c["province"] == prov), None)
            item: dict[str, Any] = {"id": code, "name": prov}
            if match:
                item["lat"], item["lng"] = float(match["lat"]), float(match["lng"])
            items.append(item)
        return sorted(items, key=lambda x: x["name"].lower())

    if level == "regencies":
        prov_name = next((k for k, v in PROVINCE_CODES.items() if v == parent_id), "")
        seen: dict[str, dict[str, Any]] = {}
        for entry in INDONESIAN_CITY_INDEX:
            if prov_name and entry["province"] != prov_name:
                continue
            p_code = PROVINCE_CODES.get(entry["province"], "99")
            c_code = QUICK_CITY_CODES.get((entry["province"], entry["name"]), f"{p_code}.71")
            if c_code not in seen:
                label = (
                    entry["name"]
                    if entry["name"].lower().startswith(("kota ", "kabupaten "))
                    else f"Kota {entry['name']}"
                )
                seen[c_code] = {
                    "id": c_code,
                    "parent_id": p_code,
                    "name": label,
                    "lat": float(entry["lat"]),
                    "lng": float(entry["lng"]),
                }
        return sorted(seen.values(), key=lambda x: x["name"].lower())

    if level == "districts":
        seen_d: dict[str, dict[str, Any]] = {}
        for idx, entry in enumerate(INDONESIAN_CITY_INDEX, start=1):
            p_code = PROVINCE_CODES.get(entry["province"], "99")
            c_code = QUICK_CITY_CODES.get((entry["province"], entry["name"]), f"{p_code}.71")
            d_name = str(entry.get("district") or "").strip()
            if c_code == parent_id and d_name and normalize_admin_name(d_name) not in seen_d:
                seen_d[normalize_admin_name(d_name)] = {
                    "id": f"{parent_id}.{idx:02d}",
                    "parent_id": parent_id,
                    "name": d_name,
                    "lat": float(entry["lat"]),
                    "lng": float(entry["lng"]),
                }
        return sorted(seen_d.values(), key=lambda x: x["name"].lower())

    if level == "villages":
        seen_v: dict[str, dict[str, Any]] = {}
        for idx, entry in enumerate(INDONESIAN_CITY_INDEX, start=1):
            p_code = PROVINCE_CODES.get(entry["province"], "99")
            c_code = QUICK_CITY_CODES.get((entry["province"], entry["name"]), f"{p_code}.71")
            sub = str(entry.get("suburb") or "").strip()
            if parent_id.startswith(f"{c_code}.") and sub and normalize_admin_name(sub) not in seen_v:
                seen_v[normalize_admin_name(sub)] = {
                    "id": f"{parent_id}.10{idx:02d}",
                    "parent_id": parent_id,
                    "name": sub,
                    "lat": float(entry["lat"]),
                    "lng": float(entry["lng"]),
                }
        return sorted(seen_v.values(), key=lambda x: x["name"].lower())
    return []


async def run_singleflight(
    inflight: dict[str, asyncio.Future[Any]],
    key: str,
    loader: Callable[[], Awaitable[Any]],
) -> Any:
    """Coalesce concurrent in-flight async upstream requests for the same key on one loop."""
    loop = asyncio.get_running_loop()
    existing = inflight.get(key)
    if existing is not None and existing.get_loop() is loop:
        return await existing
    fut: asyncio.Future[Any] = loop.create_future()
    inflight[key] = fut
    try:
        result = await loader()
        if not fut.done():
            fut.set_result(result)
        return result
    except (
        Exception
    ) as exc:  # broad-except-boundary: propagates loader failure to shared singleflight waiters and re-raises
        if not fut.done():
            fut.set_exception(exc)
        raise
    finally:
        if inflight.get(key) is fut:
            inflight.pop(key, None)
