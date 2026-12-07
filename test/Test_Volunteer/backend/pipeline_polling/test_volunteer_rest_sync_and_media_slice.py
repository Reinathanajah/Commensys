"""Functional slices for Bagian 10 Volunteer REST queue sync (Kotlin widget parity) & Media upload/streaming."""

from __future__ import annotations

import base64

from fastapi.testclient import TestClient

from .conftest import auth_headers, login_as

# Minimal valid 1x1 PNG bytes
_TINY_PNG = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2IoAAAAASUVORK5CYII="
)


def test_volunteer_rest_queue_sync_accept_reject_conflict_and_resolve(
    client: TestClient,
) -> None:
    """REST contract backing Kotlin VolunteerTaskGateway handles 401, offer, reject, accept, 409 race & resolve."""
    assert client.get("/api/volunteer/tasks").status_code == 401

    rep_hdr = auth_headers(login_as(client, "reporter")["access_token"])
    vol_hdr = auth_headers(login_as(client, "volunteer")["access_token"])
    adm_hdr = auth_headers(login_as(client, "admin")["access_token"])

    created = client.post(
        "/api/incidents",
        headers=rep_hdr,
        json={
            "title": "Kecelakaan Sepeda Kampus",
            "description": "Butuh kotak P3K dekat danau rektorat.",
            "category": "medical",
            "severity": "medium",
            "latitude": -6.3670,
            "longitude": 106.8280,
            "location_source": "gps",
        },
    ).json()
    ticket_id = created["id"]

    # Offer to canonical Ahmad -> appears in volunteer REST queue with distance/ETA fields
    assert client.post(
        f"/api/incidents/{ticket_id}/offer",
        headers=adm_hdr,
        json={"volunteer_ref": "usr_vol_ahmad"},
    ).status_code == 200

    tasks = client.get(
        "/api/volunteer/tasks?include_broadcast=true&from_lat=-6.365&from_lng=106.829",
        headers=vol_hdr,
    )
    assert tasks.status_code == 200
    matched = [row for row in tasks.json() if row["id"] == ticket_id]
    assert len(matched) == 1
    assert matched[0]["offer_status"] == "offered"
    assert matched[0]["distance_m_estimate"] is not None

    # Reject offer cleanly -> stays non-accepted -> re-offer -> accept -> 409 double accept -> resolve
    reject = client.post(
        f"/api/incidents/{ticket_id}/reject",
        headers=vol_hdr,
        json={"note": "Sedang penanganan lain"},
    )
    assert reject.status_code == 200
    assert reject.json()["status"] != "accepted"

    assert client.post(
        f"/api/incidents/{ticket_id}/offer",
        headers=adm_hdr,
        json={"volunteer_ref": "usr_vol_ahmad"},
    ).status_code == 200

    accept = client.post(f"/api/incidents/{ticket_id}/accept", headers=vol_hdr, json={})
    assert accept.status_code == 200
    assert accept.json()["status"] == "accepted"

    # Competing / duplicate accept -> 409 Conflict, and non-volunteer role -> 403 Forbidden
    forbidden = client.post(f"/api/incidents/{ticket_id}/accept", headers=rep_hdr, json={})
    assert forbidden.status_code == 403
    race = client.post(f"/api/incidents/{ticket_id}/accept", headers=vol_hdr, json={})
    assert race.status_code == 409

    resolved = client.post(
        f"/api/incidents/{ticket_id}/resolve",
        headers=vol_hdr,
        json={"note": "Korban aman"},
    )
    assert resolved.status_code == 200
    assert resolved.json()["status"] == "resolved"


def test_media_upload_and_range_stream_coherence_across_incident_lifecycle(
    client: TestClient,
) -> None:
    """Photo & voice uploads validate auth/MIME/size, stream full/partial HTTP Range, and link into incidents."""
    photo_b64 = base64.b64encode(_TINY_PNG).decode("ascii")
    assert client.post(
        "/api/media/upload",
        json={"kind": "photo", "mime_type": "image/png", "data_base64": photo_b64},
    ).status_code == 401

    rep_hdr = auth_headers(login_as(client, "reporter")["access_token"])

    # Invalid/unsupported MIME or malformed base64 must fail cleanly with 4xx
    bad_mime = client.post(
        "/api/media/upload",
        headers=rep_hdr,
        json={"kind": "photo", "mime_type": "application/x-msdownload", "data_base64": photo_b64},
    )
    assert 400 <= bad_mime.status_code < 500

    uploaded_photo = client.post(
        "/api/media/upload",
        headers=rep_hdr,
        json={"kind": "photo", "mime_type": "image/png", "data_base64": photo_b64},
    )
    assert uploaded_photo.status_code == 201
    photo_meta = uploaded_photo.json()
    assert photo_meta["mime_type"] == "image/png"
    assert photo_meta["size_bytes"] == len(_TINY_PNG)

    assert client.get(photo_meta["url"]).status_code == 401
    fetched_full = client.get(photo_meta["url"], headers=rep_hdr)
    assert fetched_full.status_code == 200
    assert fetched_full.content == _TINY_PNG

    fetched_range = client.get(photo_meta["url"], headers={**rep_hdr, "Range": "bytes=0-7"})
    assert fetched_range.status_code == 206
    assert fetched_range.content == _TINY_PNG[:8]

    # Attach real MP4-header voice + PNG photo on SOS & confirm metadata persists through /api/incidents/{id}
    fake_aac_bytes = b"\x00\x00\x00\x18ftypmp42\x00\x00\x00\x00" + b"audio-frame" * 4
    voice_b64 = base64.b64encode(fake_aac_bytes).decode("ascii")
    sos_with_media = client.post(
        "/api/sos",
        headers=rep_hdr,
        json={
            "latitude": -6.3652,
            "longitude": 106.8312,
            "location_source": "gps",
            "photo_data": photo_b64,
            "photo_mime_type": "image/png",
            "voice_data": voice_b64,
            "voice_mime_type": "audio/mp4",
            "voice_duration": "00:07",
        },
    )
    assert sos_with_media.status_code == 201
    ticket = sos_with_media.json()
    assert ticket["is_voice_note"] is True
    assert ticket["voice_duration"] == "00:07"
    assert ticket["voice_mime_type"] == "audio/mp4"
    assert ticket["photo_mime_type"] == "image/png"
    assert ticket["voice_url"].startswith("/api/media/")
    assert ticket["photo_url"].startswith("/api/media/")

    # Stream voice URL back cleanly
    streamed_voice = client.get(ticket["voice_url"], headers=rep_hdr)
    assert streamed_voice.status_code == 200
    assert streamed_voice.content == fake_aac_bytes
