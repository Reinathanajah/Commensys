from __future__ import annotations

import asyncio
from dataclasses import dataclass
import os
import time
from typing import Any
from urllib.parse import urljoin

import httpx

from backend.app.security_guard import validate_service_url

LOCAL_PROFILE_URLS: dict[str, str] = {
    "driving": "http://127.0.0.1:5000",
    "motorcycle": "http://127.0.0.1:5001",
    "foot": "http://127.0.0.1:5002",
}

_PROBE_PATHS: dict[str, str] = {
    "driving": "/nearest/v1/driving/106.827,-6.364",
    "motorcycle": "/nearest/v1/driving/106.827,-6.364",
    "foot": "/nearest/v1/foot/106.827,-6.364",
}

_PROBE_OK_TTL_S = 20.0
_PROBE_FAIL_TTL_S = 5.0
_probe_cache: dict[str, tuple[float, bool]] = {}


@dataclass(frozen=True)
class OsrmTarget:
    base_url: str
    query_profile: str
    dedicated_profile: bool
    exclude: str | None = None


def clear_osrm_probe_cache() -> None:
    _probe_cache.clear()


async def probe_osrm_url(base_url: str, probe_path: str = "/nearest/v1/driving/106.827,-6.364") -> dict[str, Any]:
    from fastapi.concurrency import run_in_threadpool

    clean = (base_url or "").strip()
    if not clean:
        return {
            "configured": False,
            "reachable": False,
            "url": None,
            "latency_ms": None,
            "status": "disabled",
            "detail": "unconfigured",
        }
    ok, reason = await run_in_threadpool(
        validate_service_url, clean, allow_private_hosts=True, allowlisted_hosts=("127.0.0.1", "localhost", "::1")
    )
    if not ok:
        return {
            "configured": True,
            "reachable": False,
            "url": clean,
            "latency_ms": None,
            "status": f"blocked:{reason}",
            "detail": f"blocked:{reason}",
        }
    endpoint = urljoin(f"{clean.rstrip('/')}/", probe_path.lstrip("/"))
    started = time.perf_counter()
    try:
        async with httpx.AsyncClient(timeout=0.45) as client:
            resp = await client.get(endpoint)
        lat_ms = round((time.perf_counter() - started) * 1000, 2)
        up = 200 <= resp.status_code < 400
        return {
            "configured": True,
            "reachable": up,
            "status_code": resp.status_code,
            "url": clean,
            "latency_ms": lat_ms,
            "status": "ok" if up else f"http_{resp.status_code}",
            "detail": f"http_{resp.status_code}",
        }
    except (httpx.HTTPError, OSError, TimeoutError, ValueError) as exc:
        lat_ms = round((time.perf_counter() - started) * 1000, 2)
        return {
            "configured": True,
            "reachable": False,
            "url": clean,
            "latency_ms": lat_ms,
            "status": f"down:{type(exc).__name__}",
            "detail": type(exc).__name__,
        }


async def _is_local_healthy(profile_key: str) -> bool:
    url = LOCAL_PROFILE_URLS.get(profile_key, "")
    if not url:
        return False
    now = time.monotonic()
    cached = _probe_cache.get(url)
    if cached is not None and now < cached[0]:
        return cached[1]
    probe = await probe_osrm_url(url, _PROBE_PATHS.get(profile_key, "/nearest/v1/driving/106.827,-6.364"))
    ok = probe.get("status") == "ok"
    _probe_cache[url] = (now + (_PROBE_OK_TTL_S if ok else _PROBE_FAIL_TTL_S), ok)
    return ok


async def resolve_profile_osrm_target(
    *,
    chosen_profile: str,
    default_osrm_profile: str,
    explicit_base_url: str | None,
    settings: Any,
) -> OsrmTarget:
    if explicit_base_url is not None:
        clean = explicit_base_url.strip()
        if not clean:
            return OsrmTarget("", default_osrm_profile, False, None)
        mc_url = getattr(settings, "osrm_motorcycle_url", "").strip().rstrip("/")
        foot_url = getattr(settings, "osrm_foot_url", "").strip().rstrip("/")
        dedicated = (
            chosen_profile == "driving"
            or (chosen_profile == "motorcycle" and bool(mc_url) and mc_url == clean.rstrip("/"))
            or (chosen_profile == "foot" and bool(foot_url) and foot_url == clean.rstrip("/"))
        )
        return OsrmTarget(clean, default_osrm_profile, dedicated, None)

    if chosen_profile == "motorcycle" and getattr(settings, "osrm_motorcycle_url", "").strip():
        return OsrmTarget(getattr(settings, "osrm_motorcycle_url", "").strip(), "driving", True, None)
    if chosen_profile == "foot" and getattr(settings, "osrm_foot_url", "").strip():
        return OsrmTarget(getattr(settings, "osrm_foot_url", "").strip(), "foot", True, None)

    can_probe_local = getattr(settings, "osrm_auto_probe_local", True) and not os.environ.get("PYTEST_CURRENT_TEST")
    configured_base = (settings.osrm_base_url or "").strip()
    if can_probe_local and chosen_profile in LOCAL_PROFILE_URLS:
        if (not configured_base) or ("127.0.0.1" in configured_base or "localhost" in configured_base):
            if await _is_local_healthy(chosen_profile):
                return OsrmTarget(
                    LOCAL_PROFILE_URLS[chosen_profile], "foot" if chosen_profile == "foot" else "driving", True, None
                )
            if chosen_profile in ("motorcycle", "foot") and await _is_local_healthy("driving"):
                return OsrmTarget(LOCAL_PROFILE_URLS["driving"], "driving", False, "motorway")

    if configured_base:
        exclude = (
            "motorway"
            if chosen_profile == "motorcycle" and ("127.0.0.1" in configured_base or "localhost" in configured_base)
            else None
        )
        return OsrmTarget(configured_base, default_osrm_profile, chosen_profile != "motorcycle", exclude)
    return OsrmTarget("", default_osrm_profile, False, None)


async def probe_osrm_cluster(settings: Any) -> dict[str, Any]:
    can_probe_local = getattr(settings, "osrm_auto_probe_local", True) and not os.environ.get("PYTEST_CURRENT_TEST")
    car_url = (settings.osrm_base_url or "").strip() or (LOCAL_PROFILE_URLS["driving"] if can_probe_local else "")
    mc_url = getattr(settings, "osrm_motorcycle_url", "").strip() or (
        LOCAL_PROFILE_URLS["motorcycle"] if can_probe_local else ""
    )
    foot_url = getattr(settings, "osrm_foot_url", "").strip() or (LOCAL_PROFILE_URLS["foot"] if can_probe_local else "")
    car_res, mc_res, foot_res = await asyncio.gather(
        probe_osrm_url(car_url, _PROBE_PATHS["driving"]),
        probe_osrm_url(mc_url, _PROBE_PATHS["motorcycle"]),
        probe_osrm_url(foot_url, _PROBE_PATHS["foot"]),
    )
    configured = bool(car_res["configured"] or mc_res["configured"] or foot_res["configured"])
    reachable = any(bool(r.get("reachable")) for r in (car_res, mc_res, foot_res))
    return {
        "configured": configured,
        "reachable": reachable,
        "url": car_res.get("url") or mc_res.get("url") or foot_res.get("url"),
        "latency_ms": car_res.get("latency_ms"),
        "detail": car_res.get("detail") or "unconfigured",
        "status": car_res["status"] if (settings.osrm_base_url or "").strip() else ("ok" if reachable else "disabled"),
        "profiles": {"driving": car_res, "motorcycle": mc_res, "foot": foot_res},
    }
