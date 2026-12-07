"""Singleflight 3-tier cached Indonesian reverse geocoding & search resolver."""

from __future__ import annotations

import asyncio
import hashlib
import json
import os
from typing import Any

import httpx

from backend.app.cache import canonical_fallback_store, safe_redis_call
from backend.app.config import get_settings
from .address_parser import (
    deconstruct_indonesian_address,
    is_raw_or_seed_location_name,
    is_valid_indonesian_location,
    strip_trailing_coords,
)
from .city_index import nearest_indonesian_location, search_city_fallback
from .providers import query_nominatim_search, query_photon_search, reverse_external_cascade
from .wilayah_codes import run_singleflight

_MEM_REV: dict[str, dict[str, Any]] = {}
_REV_FLIGHT: dict[str, asyncio.Future[dict[str, Any]]] = {}
_FWD_FLIGHT: dict[str, asyncio.Future[list[dict[str, Any]]]] = {}


def reset_geocoder_cache() -> None:
    _MEM_REV.clear()
    _REV_FLIGHT.clear()
    _FWD_FLIGHT.clear()


def _rev_grid_key(lat: float, lng: float) -> str:
    return f"geo:rev:v2:{float(lat):.4f},{float(lng):.4f}"


def _read_cached_json(key: str) -> Any:
    raw = safe_redis_call(lambda: canonical_fallback_store._client.get(key), lambda: None)
    if isinstance(raw, str) and raw.strip():
        try:
            return json.loads(raw)
        except ValueError:
            return None
    return None


def _write_cached_json(key: str, value: Any, ttl_s: int) -> None:
    try:
        payload = json.dumps(value, ensure_ascii=False)
    except TypeError:
        return
    safe_redis_call(lambda: canonical_fallback_store._client.set(key, payload, ex=int(max(60, ttl_s))), lambda: False)


def normalize_ticket_location_sync(raw_name: Any, lat: float, lng: float) -> str:
    """Resolve raw/seeded ticket location synchronously into a real Indonesian address without coordinates."""
    cleaned = strip_trailing_coords(raw_name)
    if cleaned and not is_raw_or_seed_location_name(cleaned):
        return cleaned
    gkey = _rev_grid_key(lat, lng)
    cached = _MEM_REV.get(gkey) or _read_cached_json(gkey)
    if isinstance(cached, dict) and cached.get("formatted") and not is_raw_or_seed_location_name(cached["formatted"]):
        _MEM_REV[gkey] = cached
        return str(cached["formatted"])
    return str(nearest_indonesian_location(lat, lng)["formatted"])


async def reverse_geocode_indonesia(
    lat: float,
    lng: float,
    *,
    client: httpx.AsyncClient | None = None,
    allow_network: bool | None = None,
) -> dict[str, Any]:
    use_net = (
        (client is not None or not os.environ.get("PYTEST_CURRENT_TEST")) if allow_network is None else allow_network
    )
    gkey = _rev_grid_key(lat, lng)
    cached = _MEM_REV.get(gkey) or _read_cached_json(gkey)
    if isinstance(cached, dict) and cached.get("formatted") and not is_raw_or_seed_location_name(cached["formatted"]):
        _MEM_REV[gkey] = cached
        return dict(cached)

    async def _compute() -> dict[str, Any]:
        resolved = await reverse_external_cascade(lat, lng, client=client) if use_net else None
        if not resolved or not resolved.get("formatted") or is_raw_or_seed_location_name(resolved.get("formatted")):
            resolved = nearest_indonesian_location(lat, lng)
        ttl_s = int(get_settings().geo_reverse_cache_ttl_s)
        _MEM_REV[gkey] = dict(resolved)
        _write_cached_json(gkey, resolved, ttl_s)
        _write_cached_json(f"geo:verified:{str(resolved['formatted']).lower()}", resolved, ttl_s)
        return resolved

    return dict(await run_singleflight(_REV_FLIGHT, gkey, _compute))


async def search_indonesian_locations(
    raw_query: str,
    *,
    limit: int = 6,
    client: httpx.AsyncClient | None = None,
    allow_network: bool | None = None,
) -> list[dict[str, Any]]:
    use_net = (
        (client is not None or not os.environ.get("PYTEST_CURRENT_TEST")) if allow_network is None else allow_network
    )
    query = str(raw_query or "").strip()
    if len(query) < 2:
        return []
    fkey = f"geo:fwd:v2:{hashlib.sha1(query.lower().encode('utf-8'), usedforsecurity=False).hexdigest()}"
    cached = _read_cached_json(fkey)
    if isinstance(cached, list) and cached:
        return list(cached)[:limit]

    async def _compute() -> list[dict[str, Any]]:
        dec = deconstruct_indonesian_address(query)
        combined: list[dict[str, Any]] = []
        seen: set[str] = set()
        if use_net:
            for cand in dec["search_candidates"][:2]:
                phot_res, nom_res = await asyncio.gather(
                    query_photon_search(cand, dec, client=client), query_nominatim_search(cand, dec, client=client)
                )
                for item in [*nom_res, *phot_res]:
                    fmt = str(item.get("formatted") or "")
                    if item.get("province") and is_valid_indonesian_location(fmt) and fmt.lower() not in seen:
                        seen.add(fmt.lower())
                        combined.append(item)
                if len(combined) >= limit:
                    break
        if len(combined) < limit:
            for item in search_city_fallback(query, limit=limit):
                key = str(item["formatted"]).lower()
                if key not in seen:
                    seen.add(key)
                    combined.append(item)
        results = combined[:limit]
        if results:
            _write_cached_json(fkey, results, 86400)
            for item in results:
                _write_cached_json(f"geo:verified:{str(item['formatted']).lower()}", item, 86400)
        return results

    return list(await run_singleflight(_FWD_FLIGHT, fkey, _compute))[:limit]
