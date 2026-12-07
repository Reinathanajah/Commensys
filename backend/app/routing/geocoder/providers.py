"""Async Nominatim, Photon, LocationIQ, and Geoapify geocoding provider clients."""

from __future__ import annotations

import asyncio
import time
from typing import Any
from collections.abc import Mapping

import httpx

from backend.app.config import get_settings
from .address_parser import compose_indonesian_location

_NOMINATIM_LOCK = asyncio.Lock()
_LAST_NOMINATIM_AT = 0.0
_PROVIDER_COOLDOWN: dict[str, float] = {}
_ID_BBOX = "94.9,-11.2,141.1,6.2"


def reset_provider_state() -> None:
    global _LAST_NOMINATIM_AT
    _LAST_NOMINATIM_AT = 0.0
    _PROVIDER_COOLDOWN.clear()


def _cooldown_active(provider: str) -> bool:
    return time.monotonic() < _PROVIDER_COOLDOWN.get(provider, 0.0)


def _trip_cooldown(provider: str, seconds: float = 60.0) -> None:
    _PROVIDER_COOLDOWN[provider] = time.monotonic() + seconds


async def _get_json(
    url: str, *, client: httpx.AsyncClient | None = None, headers: dict[str, str] | None = None, timeout_s: float = 3.5
) -> Any:
    try:
        if client is not None:
            res = await client.get(url, headers=headers, timeout=timeout_s)
        else:
            async with httpx.AsyncClient(timeout=timeout_s) as owned:
                res = await owned.get(url, headers=headers)
        if res.status_code in {401, 402, 429}:
            return {"_rate_limited": res.status_code}
        return res.json() if res.status_code == 200 else None
    except (httpx.HTTPError, ValueError):
        return None


async def _acquire_nominatim_slot(*, bypass_wait: bool = False) -> None:
    global _LAST_NOMINATIM_AT
    if bypass_wait:
        return
    async with _NOMINATIM_LOCK:
        wait_s = 1.05 - (time.monotonic() - _LAST_NOMINATIM_AT)
        if wait_s > 0:
            await asyncio.sleep(wait_s)
        _LAST_NOMINATIM_AT = time.monotonic()


def _compose_osm_item(
    raw: Mapping[str, Any], lat: float, lng: float, *, dec: Mapping[str, Any] | None, sid: str, src: str
) -> dict[str, Any]:
    raw_addr = raw.get("address")
    addr: Mapping[str, Any] = raw_addr if isinstance(raw_addr, Mapping) else raw
    name = str(raw.get("name") or "")
    road = str(addr.get("road") or addr.get("pedestrian") or addr.get("street") or "")
    return compose_indonesian_location(
        name=name,
        road=road,
        house_number=str(addr.get("house_number") or ""),
        residential=str(addr.get("residential") or addr.get("neighbourhood") or addr.get("quarter") or ""),
        kelurahan=str(addr.get("village") or addr.get("suburb") or addr.get("locality") or ""),
        kecamatan=str(
            addr.get("city_district") or addr.get("municipality") or addr.get("town") or addr.get("district") or ""
        ),
        city=str(addr.get("city") or addr.get("county") or addr.get("state_district") or ""),
        province=str(addr.get("state") or addr.get("province") or addr.get("region") or ""),
        lat=lat,
        lon=lng,
        deconstructed=dec,
        source_id=sid,
        source=src,
    )


async def query_photon_search(
    candidate: str, dec: Mapping[str, Any], *, client: httpx.AsyncClient | None = None
) -> list[dict[str, Any]]:
    q = httpx.QueryParams({"q": candidate, "bbox": _ID_BBOX, "limit": 6})
    data = await _get_json(f"https://photon.komoot.io/api/?{q}", client=client, timeout_s=1.8)
    if not isinstance(data, Mapping) or "_rate_limited" in data:
        return []
    out: list[dict[str, Any]] = []
    for feat in data.get("features") or ():
        props = feat.get("properties") or {}
        if str(props.get("countrycode") or "ID").upper() != "ID":
            continue
        coords = (feat.get("geometry") or {}).get("coordinates") or [0.0, 0.0]
        if len(coords) < 2:
            continue
        out.append(
            _compose_osm_item(
                props,
                float(coords[1]),
                float(coords[0]),
                dec=dec,
                sid=f"photon-{props.get('osm_id', '')}",
                src="photon",
            )
        )
    return out


async def query_nominatim_search(
    candidate: str, dec: Mapping[str, Any], *, client: httpx.AsyncClient | None = None
) -> list[dict[str, Any]]:
    if _cooldown_active("nominatim"):
        return []
    cfg = get_settings()
    await _acquire_nominatim_slot(bypass_wait=client is not None)
    q = httpx.QueryParams(
        {
            "format": "jsonv2",
            "addressdetails": 1,
            "countrycodes": "id",
            "limit": 6,
            "accept-language": "id,en",
            "q": candidate,
        }
    )
    data = await _get_json(
        f"{cfg.nominatim_base_url.rstrip('/')}/search?{q}",
        client=client,
        headers={"User-Agent": cfg.nominatim_user_agent},
        timeout_s=2.2,
    )
    if isinstance(data, Mapping) and "_rate_limited" in data:
        _trip_cooldown("nominatim")
        return []
    if not isinstance(data, list):
        return []
    return [
        _compose_osm_item(
            item,
            float(item.get("lat") or 0.0),
            float(item.get("lon") or 0.0),
            dec=dec,
            sid=f"osm-{item.get('place_id', '')}",
            src="nominatim",
        )
        for item in data
    ]


async def reverse_external_cascade(
    lat: float, lng: float, *, client: httpx.AsyncClient | None = None
) -> dict[str, Any] | None:
    cfg = get_settings()
    liq = cfg.locationiq_api_key.get_secret_value().strip()
    if liq and not _cooldown_active("locationiq"):
        q = httpx.QueryParams(
            {"key": liq, "lat": lat, "lon": lng, "format": "json", "normalizecity": 1, "accept-language": "id"}
        )
        d = await _get_json(f"https://us1.locationiq.com/v1/reverse?{q}", client=client, timeout_s=2.0)
        if isinstance(d, Mapping) and "_rate_limited" in d:
            _trip_cooldown("locationiq")
        elif isinstance(d, Mapping) and d.get("address"):
            return _compose_osm_item(d, lat, lng, dec=None, sid=f"liq-{d.get('place_id', '')}", src="locationiq")
    gap = cfg.geoapify_api_key.get_secret_value().strip()
    if gap and not _cooldown_active("geoapify"):
        q = httpx.QueryParams({"lat": lat, "lon": lng, "lang": "id", "format": "json", "apiKey": gap})
        d = await _get_json(f"https://api.geoapify.com/v1/geocode/reverse?{q}", client=client, timeout_s=2.0)
        if isinstance(d, Mapping) and "_rate_limited" in d:
            _trip_cooldown("geoapify")
        elif isinstance(d, Mapping) and d.get("results"):
            r0 = d["results"][0]
            return _compose_osm_item(
                {
                    "road": r0.get("street", ""),
                    "village": r0.get("suburb", ""),
                    "city_district": r0.get("district", ""),
                    "city": r0.get("city", ""),
                    "state": r0.get("state", ""),
                    "house_number": r0.get("housenumber", ""),
                },
                lat,
                lng,
                dec=None,
                sid="geoapify",
                src="geoapify",
            )
    if not _cooldown_active("nominatim"):
        await _acquire_nominatim_slot(bypass_wait=client is not None)
        q = httpx.QueryParams(
            {"format": "jsonv2", "zoom": 18, "addressdetails": 1, "accept-language": "id", "lat": lat, "lon": lng}
        )
        d = await _get_json(
            f"{cfg.nominatim_base_url.rstrip('/')}/reverse?{q}",
            client=client,
            headers={"User-Agent": cfg.nominatim_user_agent},
            timeout_s=2.2,
        )
        if isinstance(d, Mapping) and "_rate_limited" in d:
            _trip_cooldown("nominatim")
        elif isinstance(d, Mapping) and d.get("address"):
            return _compose_osm_item(d, lat, lng, dec=None, sid=f"osm-rev-{d.get('place_id', '')}", src="nominatim")
    dp = await _get_json(f"https://photon.komoot.io/reverse?lat={lat}&lon={lng}", client=client, timeout_s=1.8)
    feats = dp.get("features") if isinstance(dp, Mapping) else None
    if isinstance(feats, list) and feats:
        p = feats[0].get("properties") or {}
        if p.get("name") or p.get("street") or p.get("city"):
            return _compose_osm_item(p, lat, lng, dec=None, sid=f"photon-rev-{p.get('osm_id', '')}", src="photon")
    return None
