"""Dynamic Indonesian administrative division loader (emsifa v2 + wilayah.id + offline fallback)."""

from __future__ import annotations

import asyncio
import logging
import os
import re
import time
from typing import Any

import httpx

from .resolver import _read_cached_json, _write_cached_json
from .wilayah_codes import offline_wilayah_fallback, run_singleflight

_LOGGER = logging.getLogger("commencys.wilayah_indonesia")
_ID_RE = re.compile(r"^[0-9.]{1,20}$")
_CACHE_TTL_S = 86400.0
_NEG_TTL_S = 30.0
_MEM_CACHE: dict[str, list[dict[str, Any]]] = {}
_MEM_NEG_UNTIL: dict[str, float] = {}
_INFLIGHT: dict[str, asyncio.Future[list[dict[str, Any]]]] = {}
_TEST_TRANSPORT: httpx.BaseTransport | None = None


def set_wilayah_transport_for_tests(transport: httpx.BaseTransport | None) -> None:
    """Inject a mock httpx transport for offline unit tests."""
    global _TEST_TRANSPORT
    _TEST_TRANSPORT = transport


def reset_wilayah_cache() -> None:
    _MEM_CACHE.clear()
    _MEM_NEG_UNTIL.clear()
    _INFLIGHT.clear()


def _valid_code(raw: str) -> str:
    code = str(raw or "").strip()
    if not _ID_RE.match(code):
        raise ValueError("Invalid Indonesian region code")
    return code


def _normalize_row(raw: dict[str, Any], parent_id: str = "") -> dict[str, Any] | None:
    rid = str(raw.get("id") or raw.get("code") or "").strip()
    name = str(raw.get("name") or "").strip()
    if not rid or not name:
        return None
    item: dict[str, Any] = {"id": rid, "name": name}
    if parent_id:
        item["parent_id"] = parent_id
    lat, lng = raw.get("lat"), raw.get("lng")
    if isinstance(lat, (int, float)) and isinstance(lng, (int, float)):
        item["lat"], item["lng"] = float(lat), float(lng)
    if raw.get("capital"):
        item["capital"] = str(raw["capital"])
    if raw.get("postal_code"):
        item["postal_code"] = str(raw["postal_code"])
    return item


def _parse_api_items(payload: Any, parent_id: str = "") -> list[dict[str, Any]]:
    rows = payload.get("data") if isinstance(payload, dict) else payload
    if not isinstance(rows, list):
        return []
    out = [row for item in rows if isinstance(item, dict) for row in [_normalize_row(item, parent_id)] if row]
    return sorted(out, key=lambda item: item["name"].lower())


async def _fetch_from_mirrors(rel_path: str, parent_id: str = "") -> list[dict[str, Any]]:
    if os.environ.get("PYTEST_CURRENT_TEST") and _TEST_TRANSPORT is None:
        return []
    undotted = rel_path.replace(".", "")
    urls = [
        f"https://www.emsifa.com/api-wilayah-indonesia/v2/{rel_path}",
        f"https://wilayah.id/api/{rel_path}",
        f"https://www.emsifa.com/api-wilayah-indonesia/api/{undotted}",
    ]
    client_kw: dict[str, Any] = {"timeout": 8.0, "follow_redirects": True}
    if _TEST_TRANSPORT is not None:
        client_kw["transport"] = _TEST_TRANSPORT
    async with httpx.AsyncClient(**client_kw) as client:
        for url in urls:
            try:
                resp = await client.get(url)
                if resp.status_code != 200:
                    continue
                items = _parse_api_items(resp.json(), parent_id)
                if items:
                    return items
            except (httpx.HTTPError, ValueError) as exc:
                _LOGGER.debug("Wilayah fetch miss (%s): %s", url, type(exc).__name__)
    return []


async def _load_cached_level(cache_key: str, rel_path: str, level: str, parent_id: str = "") -> list[dict[str, Any]]:
    if cache_key in _MEM_CACHE:
        return list(_MEM_CACHE[cache_key])
    persisted = _read_cached_json(f"wilayah:v2:{cache_key}")
    if isinstance(persisted, list) and persisted:
        _MEM_CACHE[cache_key] = persisted
        return list(persisted)
    if _MEM_NEG_UNTIL.get(cache_key, 0.0) > time.monotonic():
        return offline_wilayah_fallback(level, parent_id)

    async def _fetch_once() -> list[dict[str, Any]]:
        fetched = await _fetch_from_mirrors(rel_path, parent_id)
        if fetched:
            _MEM_CACHE[cache_key] = fetched
            _MEM_NEG_UNTIL.pop(cache_key, None)
            _write_cached_json(f"wilayah:v2:{cache_key}", fetched, int(_CACHE_TTL_S))
            return fetched
        if not (os.environ.get("PYTEST_CURRENT_TEST") and _TEST_TRANSPORT is None):
            _MEM_NEG_UNTIL[cache_key] = time.monotonic() + _NEG_TTL_S
        return offline_wilayah_fallback(level, parent_id)

    return list(await run_singleflight(_INFLIGHT, cache_key, _fetch_once))


async def fetch_provinces() -> list[dict[str, Any]]:
    return await _load_cached_level("provinces", "provinces.json", "provinces")


async def fetch_regencies(province_id: str = "") -> list[dict[str, Any]]:
    if not str(province_id or "").strip():
        return offline_wilayah_fallback("regencies", "")
    code = _valid_code(province_id)
    return await _load_cached_level(f"regencies:{code}", f"regencies/{code}.json", "regencies", code)


async def fetch_districts(regency_id: str) -> list[dict[str, Any]]:
    code = _valid_code(regency_id)
    return await _load_cached_level(f"districts:{code}", f"districts/{code}.json", "districts", code)


async def fetch_villages(district_id: str) -> list[dict[str, Any]]:
    code = _valid_code(district_id)
    return await _load_cached_level(f"villages:{code}", f"villages/{code}.json", "villages", code)
