from __future__ import annotations

import asyncio
from typing import Any

import httpx
import pytest

from backend.app import config
from backend.app.routing import osrm_client, osrm_endpoints
from backend.app.routing_service import estimate_route


def test_resolve_profile_targets_and_auto_probe(monkeypatch: pytest.MonkeyPatch) -> None:
    osrm_endpoints.clear_osrm_probe_cache()
    monkeypatch.setenv("OSRM_BASE_URL", "http://127.0.0.1:5000")
    monkeypatch.setenv("OSRM_MOTORCYCLE_URL", "http://127.0.0.1:5001")
    monkeypatch.setenv("OSRM_FOOT_URL", "http://127.0.0.1:5002")
    config.get_settings.cache_clear()
    settings = config.get_settings()

    car = asyncio.run(osrm_endpoints.resolve_profile_osrm_target(
        chosen_profile="driving", default_osrm_profile="driving", explicit_base_url=None, settings=settings,
    ))
    mc = asyncio.run(osrm_endpoints.resolve_profile_osrm_target(
        chosen_profile="motorcycle", default_osrm_profile="driving", explicit_base_url=None, settings=settings,
    ))
    foot = asyncio.run(osrm_endpoints.resolve_profile_osrm_target(
        chosen_profile="foot", default_osrm_profile="foot", explicit_base_url=None, settings=settings,
    ))

    assert (car.base_url, car.query_profile, car.dedicated_profile) == ("http://127.0.0.1:5000", "driving", True)
    assert (mc.base_url, mc.query_profile, mc.dedicated_profile) == ("http://127.0.0.1:5001", "driving", True)
    assert (foot.base_url, foot.query_profile, foot.dedicated_profile) == ("http://127.0.0.1:5002", "foot", True)

    monkeypatch.delenv("PYTEST_CURRENT_TEST", raising=False)
    monkeypatch.setenv("OSRM_BASE_URL", "")
    monkeypatch.setenv("OSRM_MOTORCYCLE_URL", "")
    monkeypatch.setenv("OSRM_FOOT_URL", "")
    config.get_settings.cache_clear()
    settings_auto = config.get_settings()

    async def _fake_probe(url: str, _path: str = "") -> dict[str, Any]:
        return {"configured": True, "status": "ok" if ":5000" in url or ":5001" in url else "down"}

    monkeypatch.setattr(osrm_endpoints, "probe_osrm_url", _fake_probe)
    osrm_endpoints.clear_osrm_probe_cache()
    auto_mc = asyncio.run(osrm_endpoints.resolve_profile_osrm_target(
        chosen_profile="motorcycle", default_osrm_profile="driving", explicit_base_url=None, settings=settings_auto,
    ))
    assert (auto_mc.base_url, auto_mc.dedicated_profile) == ("http://127.0.0.1:5001", True)

    osrm_endpoints.clear_osrm_probe_cache()

    async def _car_only(url: str, _path: str = "") -> dict[str, Any]:
        return {"configured": True, "status": "ok" if ":5000" in url else "down"}

    monkeypatch.setattr(osrm_endpoints, "probe_osrm_url", _car_only)
    proxy_mc = asyncio.run(osrm_endpoints.resolve_profile_osrm_target(
        chosen_profile="motorcycle", default_osrm_profile="driving", explicit_base_url=None, settings=settings_auto,
    ))
    assert (proxy_mc.base_url, proxy_mc.dedicated_profile, proxy_mc.exclude) == (
        "http://127.0.0.1:5000", False, "motorway",
    )


def test_dedicated_motorcycle_does_not_rescale_duration_or_return_zigzag(monkeypatch: pytest.MonkeyPatch) -> None:
    calls: list[dict[str, Any]] = []

    class _MockClient:
        def __init__(self, *args: Any, **kwargs: Any) -> None:
            pass

        async def __aenter__(self) -> _MockClient:
            return self

        async def __aexit__(self, *args: Any) -> None:
            return None

        async def get(self, url: str, params: dict[str, Any] | None = None) -> httpx.Response:
            calls.append({"url": url, "params": dict(params or {})})
            return httpx.Response(200, json={
                "code": "Ok",
                "waypoints": [{"distance": 4.2}, {"distance": 7.5}],
                "routes": [{
                    "distance": 1500.0,
                    "duration": 180.0,
                    "geometry": {"type": "LineString", "coordinates": [[106.82, -6.36], [106.83, -6.35]]},
                    "legs": [{"steps": []}],
                }],
            })

    monkeypatch.setenv("OSRM_BASE_URL", "http://127.0.0.1:5000")
    monkeypatch.setenv("OSRM_MOTORCYCLE_URL", "http://127.0.0.1:5001")
    config.get_settings.cache_clear()
    monkeypatch.setattr(osrm_client.httpx, "AsyncClient", _MockClient)

    res = asyncio.run(estimate_route(
        {"latitude": -6.36, "longitude": 106.82},
        {"latitude": -6.35, "longitude": 106.83},
        assignment_accepted=True,
        profile="motorcycle",
    ))
    assert calls[0]["url"].startswith("http://127.0.0.1:5001/route/v1/driving/")
    assert res["source"] == "osrm"
    assert res["eta_s"] == 180.0
    assert (res["snap_origin_m"], res["snap_dest_m"]) == (4.2, 7.5)


def test_live_public_fallback_never_returns_zigzag_corridor(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("OSRM_BASE_URL", "")
    monkeypatch.setenv("OSRM_MOTORCYCLE_URL", "")
    monkeypatch.setenv("OSRM_FOOT_URL", "")
    config.get_settings.cache_clear()

    async def _down(*_args: Any, **_kwargs: Any) -> dict[str, Any]:
        return {"source": "dynamic_multimodal_corridor"}

    monkeypatch.setattr(osrm_client, "query_public_multimodal_osrm", _down)
    res = asyncio.run(osrm_client.query_osrm_routes(
        {"latitude": -6.36, "longitude": 106.82},
        {"latitude": -6.35, "longitude": 106.83},
        assignment_accepted=True,
        profile="driving",
        allow_public_stack=True,
    ))
    assert res["source"] == "straight_line_fallback"
    assert res["fallback_reason"] == "public_osrm_unavailable"

    # Without OSRM_ALLOW_PUBLIC_FALLBACK, live non-pytest calls never leak to public FOSSGIS OSRM.
    called_public = {"n": 0}

    async def _fail_if_called(*_args: Any, **_kwargs: Any) -> dict[str, Any]:
        called_public["n"] += 1
        return {"source": "osrm", "estimate_only": False}

    monkeypatch.setattr(osrm_client, "query_public_multimodal_osrm", _fail_if_called)
    monkeypatch.delenv("PYTEST_CURRENT_TEST", raising=False)
    monkeypatch.setenv("TOMTOM_API_KEY", "")
    monkeypatch.setenv("OSRM_AUTO_PROBE_LOCAL", "false")
    monkeypatch.setenv("OSRM_ALLOW_PUBLIC_FALLBACK", "false")
    osrm_endpoints.clear_osrm_probe_cache()
    config.get_settings.cache_clear()
    gated = asyncio.run(osrm_client.query_osrm_routes(
        {"latitude": -6.36, "longitude": 106.82},
        {"latitude": -6.35, "longitude": 106.83},
        assignment_accepted=True,
        profile="driving",
    ))
    assert called_public["n"] == 0
    assert gated["source"] == "straight_line_stub"
    assert gated["estimate_only"] is True
    assert len(gated["points"]) == 2
    assert gated["steps"] == []
