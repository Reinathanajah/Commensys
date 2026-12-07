"""Functional tests for Community Directory (/api/users/directory & /api/directory/community), privacy & distance."""

from __future__ import annotations

from fastapi.testclient import TestClient

from .conftest import auth_headers, login_as, register_and_verify_user


def test_directory_sorts_online_first_computes_haversine_distance_and_protects_other_phones(
    client: TestClient,
) -> None:
    """Directory aggregates registered & online users, hides peers' phone numbers, and drops distance when offline."""
    assert client.get("/api/users/directory").status_code == 401

    reporter = login_as(client, "reporter")
    volunteer = login_as(client, "volunteer")
    rep_hdrs = auth_headers(reporter["access_token"])
    vol_hdrs = auth_headers(volunteer["access_token"])

    # Also register one offline user
    register_and_verify_user(
        client,
        username="offline_member_09",
        phone="+6281550011223",
        email="offline09@commensys.local",
        password="OfflinePass09!",
    )

    # Set reporter profile & publish reporter + volunteer coordinates ~111m apart (0.001 deg lat)
    assert (
        client.patch(
            "/api/auth/me",
            headers=rep_hdrs,
            json={"display_name": "Alpha Pelapor", "bio": "Posko Selatan", "phone": "+6281200001111"},
        ).status_code
        == 200
    )
    assert (
        client.patch(
            "/api/auth/me",
            headers=vol_hdrs,
            json={"display_name": "Bravo Relawan", "phone": "+6281300002222", "instagram": "bravo_ui"},
        ).status_code
        == 200
    )

    assert (
        client.post(
            "/api/presence/location",
            headers=rep_hdrs,
            json={"latitude": -6.3650, "longitude": 106.8270, "location_source": "gps", "accuracy_m": 6.0},
        ).status_code
        == 200
    )
    assert (
        client.post(
            "/api/presence/location",
            headers=vol_hdrs,
            json={"latitude": -6.3660, "longitude": 106.8270, "location_source": "gps", "accuracy_m": 8.0},
        ).status_code
        == 200
    )

    entries = client.get("/api/users/directory", headers=rep_hdrs).json()
    assert len(entries) >= 4

    # Online users must precede offline users
    seen_offline = False
    for entry in entries:
        if not entry["is_online"]:
            seen_offline = True
        else:
            assert seen_offline is False, "Offline entry appeared before online entry"

    self_entry = next(item for item in entries if item["is_self"])
    assert self_entry["phone"] == "+6281200001111"
    assert self_entry["distance_m"] is None

    vol_entry = next(item for item in entries if item["username"] == "vol-ahmad")
    assert vol_entry["is_online"] is True
    assert vol_entry["phone"] is None, "Peer phone must remain masked in community directory"
    assert vol_entry["instagram"] == "bravo_ui"
    assert 90.0 <= float(vol_entry["distance_m"]) <= 130.0
    assert vol_entry["latitude"] is not None and vol_entry["longitude"] is not None

    offline_entry = next(item for item in entries if item["username"] == "offline_member_09")
    assert offline_entry["is_online"] is False
    assert offline_entry["latitude"] is None
    assert offline_entry["longitude"] is None
    assert offline_entry["distance_m"] is None

    # Volunteer signs out -> disappears from live online status & coordinates in /api/directory/community alias
    assert client.post("/api/auth/logout", headers=vol_hdrs).status_code == 200
    alias_entries = client.get("/api/directory/community", headers=rep_hdrs).json()
    vol_after = next(item for item in alias_entries if item["username"] == "vol-ahmad")
    assert vol_after["is_online"] is False
    assert vol_after["latitude"] is None
    assert vol_after["distance_m"] is None
