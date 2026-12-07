from __future__ import annotations

import asyncio
from typing import Any

import httpx
import pytest

from backend.app import config, routing_service
from backend.app.routing import geo as polyline


def test_polyline_decode_and_coordinate_validation_guards() -> None:
    assert polyline.decode_polyline("") == []
    # Google standard polyline example: "_p~iF~ps|U_ulLnnqC_mqNvxq`@"
    decoded = polyline.decode_polyline("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
    assert len(decoded) == 3
    assert decoded[0] == [38.5, -120.2]
    assert decoded[1] == [40.7, -120.95]

    converted = polyline.geojson_to_latlng([[106.8271499, -6.3649911], [106.83], [106.828, -6.365]])
    assert converted == [[-6.364991, 106.82715], [-6.365, 106.828]]

    with pytest.raises(ValueError, match="Non-finite"):
        polyline.validate_coord_pair(float("nan"), 106.8, "origin", ValueError)
    with pytest.raises(ValueError, match="Out-of-range"):
        polyline.validate_coord_pair(-95.0, 106.8, "origin", ValueError)
    with pytest.raises(ValueError, match="Invalid"):
        polyline.validate_coord_pair("not-a-number", 106.8, "destination", ValueError)


def test_routing_service_rejects_before_network_and_honors_lng_lat_and_alternatives(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    network_calls: list[dict[str, Any]] = []

    class _RecordingClient:
        def __init__(self, *args: Any, **kwargs: Any) -> None:
            pass

        async def __aenter__(self) -> _RecordingClient:
            return self

        async def __aexit__(self, *args: Any) -> None:
            return None

        async def get(self, url: str, params: dict[str, Any] | None = None) -> httpx.Response:
            network_calls.append({"url": url, "params": dict(params or {})})
            return httpx.Response(
                200,
                json={
                    "code": "Ok",
                    "routes": [
                        {
                            "distance": 740.2,
                            "duration": 95.4,
                            "geometry": {
                                "type": "LineString",
                                "coordinates": [[106.820, -6.360], [106.824, -6.363], [106.827, -6.365]],
                            },
                            "legs": [
                                {
                                    "steps": [
                                        {
                                            "name": "Jl. Kukusan Raya",
                                            "distance": 420.0,
                                            "duration": 52.0,
                                            "maneuver": {"type": "turn", "modifier": "left", "location": [106.824, -6.363]},
                                        }
                                    ]
                                }
                            ],
                        },
                        {
                            "distance": 910.0,
                            "duration": 135.0,
                            "geometry": "_p~iF~ps|U_ulLnnqC",
                            "legs": [{"steps": []}],
                        },
                    ],
                },
            )

    monkeypatch.setenv("OSRM_BASE_URL", "http://127.0.0.1:5000/")
    config.get_settings.cache_clear()
    monkeypatch.setattr("backend.app.routing.osrm_client.httpx.AsyncClient", _RecordingClient)

    # Unaccepted assignment MUST fail prior to outbound OSRM HTTP request
    with pytest.raises(routing_service.RouteUnavailable):
        asyncio.run(
            routing_service.estimate_route(
                {"latitude": -6.360, "longitude": 106.820},
                {"latitude": -6.365, "longitude": 106.827},
                assignment_accepted=False,
            )
        )
    assert network_calls == []

    result = asyncio.run(
        routing_service.estimate_route(
            {"latitude": -6.360, "longitude": 106.820},
            {"latitude": -6.365, "longitude": 106.827},
            assignment_accepted=True,
            profile="foot",
            alternatives=True,
        )
    )
    assert len(network_calls) == 1
    assert network_calls[0]["url"] == "http://127.0.0.1:5000/route/v1/foot/106.82,-6.36;106.827,-6.365"
    assert network_calls[0]["params"]["alternatives"] == "true"
    assert network_calls[0]["params"]["geometries"] == "geojson"
    assert network_calls[0]["params"]["steps"] == "true"

    assert result["source"] == "osrm"
    assert result["estimate_only"] is False
    assert result["profile"] == "foot"
    assert result["distance_m"] == 740.2
    assert result["eta_s"] == 95.4
    assert result["points"] == [[-6.36, 106.82], [-6.363, 106.824], [-6.365, 106.827]]
    assert result["steps"][0]["maneuver_type"] == "turn"
    assert result["steps"][0]["modifier"] == "left"
    assert result["steps"][0]["location"] == [-6.363, 106.824]
    assert len(result["routes"]) == 2
    assert result["routes"][1]["points"] == [[38.5, -120.2], [40.7, -120.95]]
    config.get_settings.cache_clear()


@pytest.mark.parametrize(
    ("outcome", "expected_reason"),
    [
        ("timeout", "osrm_timeout"),
        ("neterr", "osrm_network_error"),
        ("http502", "osrm_http_502"),
        ("nosegment", "osrm_nosegment"),
    ],
)
def test_routing_service_fallback_on_osrm_failures(
    monkeypatch: pytest.MonkeyPatch,
    outcome: str,
    expected_reason: str,
) -> None:
    class _FailingClient:
        def __init__(self, *args: Any, **kwargs: Any) -> None:
            pass

        async def __aenter__(self) -> _FailingClient:
            return self

        async def __aexit__(self, *args: Any) -> None:
            return None

        async def get(self, url: str, params: dict[str, Any] | None = None) -> httpx.Response:
            if outcome == "timeout":
                raise httpx.ReadTimeout("timed out")
            if outcome == "neterr":
                raise httpx.ConnectError("connection refused")
            if outcome == "http502":
                return httpx.Response(502, text="Bad Gateway")
            return httpx.Response(200, json={"code": "NoSegment", "routes": []})

    monkeypatch.setenv("OSRM_BASE_URL", "http://127.0.0.1:5000")
    config.get_settings.cache_clear()
    monkeypatch.setattr("backend.app.routing.osrm_client.httpx.AsyncClient", _FailingClient)

    res = asyncio.run(
        routing_service.estimate_route(
            {"latitude": -6.360, "longitude": 106.820},
            {"latitude": -6.365, "longitude": 106.827},
            assignment_accepted=True,
        )
    )
    assert res["source"] == "straight_line_fallback"
    assert res["estimate_only"] is True
    assert res["fallback_reason"] == expected_reason
    assert res["distance_m"] > 0
    assert len(res["points"]) == 2
    config.get_settings.cache_clear()


def test_routing_service_sorts_routes_by_shortest_eta_and_stub_metadata(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("OSRM_BASE_URL", "")
    config.get_settings.cache_clear()
    stub = asyncio.run(
        routing_service.estimate_route(
            {"latitude": -6.360, "longitude": 106.820},
            {"latitude": -6.365, "longitude": 106.827},
            assignment_accepted=True,
        )
    )
    assert stub["fallback_reason"] == "routing_provider_unconfigured"
    assert stub["arrived"] is False
    assert stub["geometry"]["type"] == "LineString"
    assert stub["estimated_minutes"] >= 0
    assert "Estimasi" in stub["route_summary"]

    class _UnsortedOsrmClient:
        def __init__(self, *args: Any, **kwargs: Any) -> None:
            pass

        async def __aenter__(self) -> _UnsortedOsrmClient:
            return self

        async def __aexit__(self, *args: Any) -> None:
            return None

        async def get(self, url: str, params: dict[str, Any] | None = None) -> httpx.Response:
            return httpx.Response(
                200,
                json={
                    "code": "Ok",
                    "routes": [
                        {"distance": 1200.0, "duration": 240.0, "geometry": {"type": "LineString", "coordinates": [[106.82, -6.36], [106.827, -6.365]]}},
                        {"distance": 950.0, "duration": 80.0, "geometry": {"type": "LineString", "coordinates": [[106.82, -6.36], [106.824, -6.363], [106.827, -6.365]]}},
                    ],
                },
            )

    monkeypatch.setenv("OSRM_BASE_URL", "http://127.0.0.1:5000")
    config.get_settings.cache_clear()
    monkeypatch.setattr("backend.app.routing.osrm_client.httpx.AsyncClient", _UnsortedOsrmClient)
    sorted_res = asyncio.run(
        routing_service.estimate_route(
            {"latitude": -6.360, "longitude": 106.820},
            {"latitude": -6.365, "longitude": 106.827},
            assignment_accepted=True,
        )
    )
    assert sorted_res["eta_s"] == 80.0
    assert sorted_res["routes"][0]["index"] == 0
    assert sorted_res["routes"][1]["eta_s"] == 240.0
    assert len(sorted_res["alternatives"]) == 1
    assert "OSRM" in sorted_res["route_summary"]

    motor_res = asyncio.run(
        routing_service.estimate_route(
            {"latitude": -6.360, "longitude": 106.820},
            {"latitude": -6.365, "longitude": 106.827},
            assignment_accepted=True,
            profile="motorcycle",
        )
    )
    assert motor_res["profile"] == "motorcycle"
    assert motor_res["eta_s"] < sorted_res["eta_s"]
    config.get_settings.cache_clear()


def test_multimodal_corridor_and_fossgis_public_stack_produce_distinct_routes(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    from backend.app.routing.multimodal_engine import (
        build_dynamic_multimodal_corridor,
        query_public_multimodal_osrm,
    )

    foot_corridor = build_dynamic_multimodal_corridor(-6.3688, 106.8209, -6.3551, 106.8375, profile="foot")
    car_corridor = build_dynamic_multimodal_corridor(-6.3688, 106.8209, -6.3551, 106.8375, profile="driving")
    motor_corridor = build_dynamic_multimodal_corridor(-6.3688, 106.8209, -6.3551, 106.8375, profile="motorcycle")

    assert foot_corridor["profile"] == "foot"
    assert car_corridor["profile"] == "driving"
    assert motor_corridor["profile"] == "motorcycle"
    assert foot_corridor["source"] == "straight_line_fallback"
    assert foot_corridor["estimate_only"] is True
    assert len(foot_corridor["points"]) == 2
    assert len(car_corridor["points"]) == 2
    assert len(motor_corridor["points"]) == 2
    assert foot_corridor["steps"] == []
    assert foot_corridor["distance_m"] == motor_corridor["distance_m"] == car_corridor["distance_m"]
    assert motor_corridor["eta_s"] < car_corridor["eta_s"] < foot_corridor["eta_s"]

    called_urls: list[str] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        called_urls.append(str(request.url))
        is_foot = "routed-foot" in str(request.url)
        is_bike = "routed-bike" in str(request.url)
        dist = 1100.0 if is_foot else (1250.0 if is_bike else 1600.0)
        mid = -6.361 if is_foot else (-6.362 if is_bike else -6.364)
        return httpx.Response(
            200,
            json={
                "code": "Ok",
                "routes": [
                    {
                        "distance": dist,
                        "duration": 210.0,
                        "geometry": {
                            "type": "LineString",
                            "coordinates": [[106.8209, -6.3688], [106.829, mid], [106.8375, -6.3551]],
                        },
                        "legs": [{"steps": []}],
                    }
                ],
            },
        )

    transport = httpx.MockTransport(_handler)
    r_foot = asyncio.run(
        query_public_multimodal_osrm(-6.3688, 106.8209, -6.3551, 106.8375, profile="foot", transport=transport)
    )
    r_car = asyncio.run(
        query_public_multimodal_osrm(-6.3688, 106.8209, -6.3551, 106.8375, profile="driving", transport=transport)
    )
    r_motor = asyncio.run(
        query_public_multimodal_osrm(-6.3688, 106.8209, -6.3551, 106.8375, profile="motorcycle", transport=transport)
    )
    assert any("routed-foot" in u for u in called_urls)
    assert any("routed-car" in u for u in called_urls)
    assert any("routed-bike" in u for u in called_urls)
    assert r_foot["points"] != r_car["points"] != r_motor["points"]
    assert r_motor["eta_s"] < r_car["eta_s"] < r_foot["eta_s"]
