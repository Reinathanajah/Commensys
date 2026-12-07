"""Tests for Kalceria-aligned Indonesian address resolver, search/reverse endpoints, and seed normalization."""

from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient
import httpx
import pytest

from backend.app import main
from backend.app.incident_workflow import base_ticket, public_view
from backend.app.routing.geocoder import (
    compose_indonesian_location,
    deconstruct_indonesian_address,
    is_raw_or_seed_location_name,
    normalize_ticket_location_sync,
    reset_geocoder_cache,
    reset_provider_state,
    resolve_accurate_province,
    reverse_geocode_indonesia,
    search_indonesian_locations,
    sign_location_token,
    verify_location_token,
)


def test_kalceria_address_deconstructor_province_override_and_token_hmac() -> None:
    dec = deconstruct_indonesian_address("Perumahan Green Permata, Jl. Swadarma Raya No.10, Blok B4, RT 02/RW 05, Pesanggrahan")
    assert "Green Permata" in dec["estate_or_complex"]
    assert "Blok B4" in dec["micro_unit"]
    assert resolve_accurate_province("Banten", "Jakarta Selatan", "Pesanggrahan") == "DKI Jakarta"
    assert resolve_accurate_province("", "Depok", "Beji") == "Jawa Barat"

    built = compose_indonesian_location(
        road="Jalan Swadarma Raya", house_number="10", kelurahan="Ulujami",
        kecamatan="Pesanggrahan", city="Jakarta Selatan", province="Banten",
        lat=-6.2442, lon=106.7591, deconstructed=dec,
    )
    assert "Jl. Swadarma Raya No.10" in built["formatted"]
    assert "Kec. Pesanggrahan" in built["formatted"]
    assert built["province"] == "DKI Jakarta"
    assert verify_location_token(built["formatted"], built["selection_token"], -6.2442, 106.7591)
    assert not verify_location_token(built["formatted"], "tampered-token", -6.2442, 106.7591)


def test_public_view_normalizes_seeded_and_coordinate_locations() -> None:
    reset_geocoder_cache()
    assert is_raw_or_seed_location_name("taman kelurahan beji")
    assert is_raw_or_seed_location_name("Lokasi belum dikonfirmasi")
    assert is_raw_or_seed_location_name("-6.368, 106.822")
    assert not is_raw_or_seed_location_name("Jl. Swadarma Raya No.10, Kel. Ulujami, Kec. Pesanggrahan, Kota Jakarta Selatan, DKI Jakarta")

    ticket = base_ticket(
        ticket_id="LAI1904HE", title="Dahan Pohon Menjuntai", description="Ranting",
        category="other", severity="low", latitude=-6.3688, longitude=106.8209,
        location_source="gps", urgency="P4", urgency_source="reporter",
        location_name="taman kelurahan beji, -6.368, 106.822",
    )
    view = public_view(ticket)
    assert "taman kelurahan beji" not in view["location_name"].lower()
    assert "-6.368" not in view["location_name"]
    assert "Jl. Internal Area PVUI" in view["location_name"]
    assert "Kec. Beji" in view["location_name"]
    assert normalize_ticket_location_sync("Lokasi Terdeteksi", -6.2442, 106.7591).startswith("Jl. Swadarma Raya")


@pytest.mark.anyio
async def test_mock_transport_reverse_and_forward_search_with_grid_cache() -> None:
    reset_geocoder_cache()
    reset_provider_state()
    calls = {"rev": 0, "search": 0}

    def _handler(request: httpx.Request) -> httpx.Response:
        if "/reverse" in request.url.path:
            calls["rev"] += 1
            return httpx.Response(200, json={
                "place_id": 771,
                "address": {
                    "road": "Jalan Swadarma Raya", "house_number": "10",
                    "village": "Ulujami", "city_district": "Pesanggrahan",
                    "city": "Jakarta Selatan", "state": "DKI Jakarta",
                },
            })
        calls["search"] += 1
        return httpx.Response(200, json=[{
            "place_id": 882, "lat": "-6.2442", "lon": "106.7591",
            "address": {
                "road": "Jalan Swadarma Raya", "house_number": "10",
                "village": "Ulujami", "city_district": "Pesanggrahan",
                "city": "Jakarta Selatan", "state": "DKI Jakarta",
            },
        }])

    async with httpx.AsyncClient(transport=httpx.MockTransport(_handler)) as mock_client:
        rev1 = await reverse_geocode_indonesia(-6.24421, 106.75912, client=mock_client, allow_network=True)
        rev2 = await reverse_geocode_indonesia(-6.24424, 106.75914, client=mock_client, allow_network=True)
        assert calls["rev"] == 1
        assert rev1["formatted"] == rev2["formatted"]
        assert "Jl. Swadarma Raya No.10" in rev1["formatted"]

        fwd = await search_indonesian_locations("Jl. Swadarma Raya", client=mock_client, allow_network=True)
        assert fwd
        assert "Jl. Swadarma Raya No.10" in fwd[0]["formatted"]


def test_geo_endpoints_and_verified_token_incident_intake(tmp_path: Path) -> None:
    reset_geocoder_cache()
    main.configure_state_store(tmp_path / "geo_endpoints.sqlite3")
    with TestClient(main.app) as client:
        s_res = client.get("/api/geo/search?q=Swadarma")
        assert s_res.status_code == 200
        results = s_res.json()["results"]
        assert results and "Jl. Swadarma Raya" in results[0]["formatted"]

        r_res = client.get("/api/geo/reverse?lat=-6.3688&lng=106.8209")
        assert r_res.status_code == 200
        r_body = r_res.json()
        assert "Jl. Internal Area PVUI" in r_body["formatted"]
        assert "-6.3688" not in r_body["formatted"]

        tok = sign_location_token(r_body["formatted"], -6.3688, 106.8209)
        assert verify_location_token(r_body["formatted"], tok, -6.3688, 106.8209)
