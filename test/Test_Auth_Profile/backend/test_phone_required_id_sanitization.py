"""Tests Part 4 mandatory sanitized Indonesia (+62) phone enforcement and user stats attribution."""

from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import main


def test_register_requires_sanitizes_and_normalizes_indonesian_phone(tmp_path: Path) -> None:
    db_path = tmp_path / "phone_part4.sqlite3"
    main.configure_state_store(db_path)

    with TestClient(main.app) as client:
        for idx, bad_phone in enumerate([
            "   ",
            "+62",
            "<script>08123456789</script>",
            "08123456789\u202e",
            "+15551234567",
            "0812",
            "0812345;DROP TABLE users",
        ]):
            res = client.post(
                "/api/auth/register",
                json={
                    "username": f"badphone_{idx}",
                    "phone": bad_phone,
                    "email": f"badphone_{idx}@commensys.local",
                    "password": "Password99!",
                },
            )
            assert res.status_code in {400, 422}, f"Expected 400/422 for {bad_phone!r}, got {res.status_code}: {res.text}"

        reg = client.post(
            "/api/auth/register",
            json={
                "username": "warga_id",
                "phone": "0812-3456-7890",
                "email": "warga.id@commensys.local",
                "password": "Password99!",
            },
        )
        assert reg.status_code == 201, reg.text
        reg_json = reg.json()
        assert reg_json["identifier"] == "+6281234567890"

        ver = client.post(
            "/api/auth/verify-otp",
            json={"identifier": "+6281234567890", "otp_code": reg_json["dev_otp_hint"]},
        )
        assert ver.status_code == 200, ver.text
        ver_json = ver.json()
        assert ver_json["user"]["phone"] == "+6281234567890"
        headers = {"Authorization": f"Bearer {ver_json['access_token']}"}

        dup = client.post(
            "/api/auth/register",
            json={
                "username": "warga_dup",
                "phone": "+6281234567890",
                "email": "warga.dup@commensys.local",
                "password": "Password99!",
            },
        )
        assert dup.status_code == 409, dup.text

        blank_patch = client.patch("/api/auth/me", headers=headers, json={"phone": "   "})
        assert blank_patch.status_code == 422, blank_patch.text

        stats = client.get("/api/auth/me/stats", headers=headers)
        assert stats.status_code == 200, stats.text
        assert stats.json()["user_summary"]["phone"] == "+6281234567890"

        login_local_fmt = client.post(
            "/api/auth/login",
            json={"username_or_email": "warga_id", "password": "Password99!", "phone": "0812-3456-7890"},
        )
        assert login_local_fmt.status_code == 200, login_local_fmt.text

        login_wrong_phone = client.post(
            "/api/auth/login",
            json={"username_or_email": "warga_id", "password": "Password99!", "phone": "081200000000"},
        )
        assert login_wrong_phone.status_code == 401, login_wrong_phone.text

        reg_no_phone = client.post(
            "/api/auth/register",
            json={
                "username": "warga_nophone",
                "phone": "",
                "email": "warga.nophone@commensys.local",
                "password": "Password99!",
            },
        )
        assert reg_no_phone.status_code == 201, reg_no_phone.text

        inc_res = client.post(
            "/api/incidents",
            headers=headers,
            json={
                "category": "facility",
                "title": "Lampu PJU Padam",
                "description": "Lampu jalan padam di simpang kampus.",
                "latitude": -6.3621,
                "longitude": 106.8249,
                "location_source": "gps",
                "reporter_name": "wahibjosh",
            },
        )
        assert inc_res.status_code in {200, 201}, inc_res.text
        inc_body = inc_res.json()
        ticket_id = inc_body.get("id") or inc_body.get("ticket_id") or (inc_body.get("incident") or {}).get("id")

        prof = client.get(f"/api/incidents/{ticket_id}/reporter-profile?surface=admin_web")
        assert prof.status_code == 200, prof.text
        prof_json = prof.json()
        assert prof_json["display_name"] in {"warga_id", "wahibjosh", "Wahib Josh"}
        assert prof_json["email"] in {"warga.id@commensys.local", "wahibjosh@gmail.com"}
        assert prof_json["joined_at"] != "-"

        call_res = client.post(
            f"/api/incidents/{ticket_id}/calls/{prof_json['user_id']}/signal?surface=admin_web",
            json={
                "signalType": "offer",
                "callId": "call_commenmin_test_01",
                "nonce": "nonce_commenmin_001",
                "mediaType": "video",
                "payload": {"sdp": {"type": "offer", "sdp": "v=0\r\n"}},
            },
        )
        assert call_res.status_code == 200, call_res.text
        assert call_res.json()["delivered"] is True

        polled = client.get("/api/calls/signals", headers=headers)
        assert polled.status_code == 200, polled.text
        env = polled.json()["signals"][0]
        assert env["caller_name"] == "Commenmin"
        assert env["caller_avatar_data"] == "asset:logo_gambar"
        assert env["media_type"] == "video"
