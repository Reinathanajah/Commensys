"""Security, default avatar color, and Profesi/Minat alignment tests for Profile routes."""

from __future__ import annotations

import base64
from pathlib import Path
import struct

from fastapi.testclient import TestClient

from backend.app import config, main
from backend.app.security_guard.avatar_security import DEFAULT_AVATAR_COLORS, resolve_default_avatar_color

_VALID_PNG_BYTES = (
    b"\x89PNG\r\n\x1a\n"
    b"\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89"
    b"\x00\x00\x00\nIDATx\x9cc\x00\x01\x00\x00\x05\x00\x01\r\n-\xb4\x00\x00\x00\x00IEND\xaeB`\x82"
)


def _data_uri(mime: str, raw: bytes) -> str:
    return f"data:{mime};base64,{base64.b64encode(raw).decode('ascii')}"


def _setup_app(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.setenv("MEDIA_DIR", str(tmp_path / "media"))
    config.get_settings.cache_clear()
    main.configure_state_store(tmp_path / "profile_align.sqlite3")


def test_avatar_upload_blocks_malicious_payloads_and_keeps_default_color(tmp_path: Path, monkeypatch) -> None:
    _setup_app(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        reg = client.post(
            "/api/auth/register",
            json={"username": "profil_aman", "phone": "+628135550011", "email": "profilaman@commensys.local", "password": "SafePassword99!"},
        )
        ver = client.post("/api/auth/verify-otp", json={"identifier": reg.json()["challenge_id"], "otp_code": reg.json()["dev_otp_hint"]})
        token = ver.json()["access_token"]
        uid = ver.json()["user"]["id"]
        hdrs = {"Authorization": f"Bearer {token}"}

        # 1. Malicious / disallowed payloads rejected cleanly (SVG, HTML-as-PNG, EXE-as-JPEG, GIF, PNG polyglot, oversize IHDR)
        svg_xss = _data_uri("image/svg+xml", b'<svg onload="alert(1)"></svg>')
        assert client.patch("/api/auth/me", headers=hdrs, json={"avatar_data": svg_xss}).status_code in (400, 422)

        html_spoof = _data_uri("image/png", b"<html><script>alert(1)</script></html>")
        assert client.patch("/api/auth/me", headers=hdrs, json={"avatar_data": html_spoof}).status_code == 422

        exe_spoof = _data_uri("image/jpeg", b"MZ\x90\x00evil-pe")
        assert client.patch("/api/auth/me", headers=hdrs, json={"avatar_data": exe_spoof}).status_code == 422

        gif_img = _data_uri("image/gif", b"GIF89a\x01\x00\x01\x00\x00\x00\x00;")
        assert client.patch("/api/auth/me", headers=hdrs, json={"avatar_data": gif_img}).status_code == 422

        polyglot_png = _data_uri("image/png", _VALID_PNG_BYTES + b"<script>alert(1)</script>")
        assert client.patch("/api/auth/me", headers=hdrs, json={"avatar_data": polyglot_png}).status_code == 422

        oversize_ihdr = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + struct.pack(">II", 9999, 9999) + b"\x08\x06\x00\x00\x00"
        assert client.patch("/api/auth/me", headers=hdrs, json={"avatar_data": _data_uri("image/png", oversize_ihdr)}).status_code == 422

        # 2. Valid cropped PNG upload succeeds and updates directory + /api/auth/me
        valid_uri = _data_uri("image/png", _VALID_PNG_BYTES)
        ok_resp = client.patch("/api/auth/me", headers=hdrs, json={"avatar_data": valid_uri})
        assert ok_resp.status_code == 200, ok_resp.text
        body = ok_resp.json()
        assert body["user"]["avatar_data"] == valid_uri
        expected_color = resolve_default_avatar_color(uid)
        assert expected_color in DEFAULT_AVATAR_COLORS
        assert body["avatar_color"] == expected_color

        # 3. Clearing avatar reverts to None while retaining deterministic default avatar_color
        cleared = client.patch("/api/auth/me", headers=hdrs, json={"avatar_data": ""})
        assert cleared.status_code == 200
        assert cleared.json()["user"]["avatar_data"] is None
        assert cleared.json()["avatar_color"] == expected_color


def test_patch_me_syncs_profession_interest_to_me_directory_and_recommendations_without_route_creep(
    tmp_path: Path, monkeypatch
) -> None:
    _setup_app(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        rep = client.post(
            "/api/auth/register",
            json={"username": "warga_kaki", "phone": "+628135550033", "email": "wargakaki@commensys.local", "password": "SafePassword99!"},
        )
        rep_ver = client.post("/api/auth/verify-otp", json={"identifier": rep.json()["challenge_id"], "otp_code": rep.json()["dev_otp_hint"]})
        rep_hdrs = {"Authorization": f"Bearer {rep_ver.json()['access_token']}"}

        reg = client.post(
            "/api/auth/register",
            json={"username": "dr_profil", "phone": "+628135550022", "email": "drprofil@commensys.local", "password": "SafePassword99!"},
        )
        ver = client.post("/api/auth/verify-otp", json={"identifier": reg.json()["challenge_id"], "otp_code": reg.json()["dev_otp_hint"]})
        hdrs = {"Authorization": f"Bearer {ver.json()['access_token']}"}

        # Another reporter creates a broadcast ticket matching orthopedic/foot issue
        inc_res = client.post(
            "/api/incidents",
            headers=rep_hdrs,
            json={"title": "Cedera pergelangan kaki di lapangan", "description": "Butuh penanganan medis kaki segera", "category": "medical", "severity": "high", "location_source": "manual", "latitude": -6.365, "longitude": 106.827},
        )
        assert inc_res.status_code == 201, inc_res.text

        # Reject 1-char profession
        assert client.patch("/api/auth/me", headers=hdrs, json={"profession": "D"}).status_code == 422

        # Update Profesi & Minat cleanly via existing PATCH /api/auth/me
        patch = client.patch(
            "/api/auth/me",
            headers=hdrs,
            json={
                "display_name": "dr. Profil Align",
                "profession": "Dokter",
                "interest_text": "Saya ingin membantu orang ynag punya penyakit kaki",
                "survey_offer_opt_in": True,
            },
        )
        assert patch.status_code == 200, patch.text
        survey = patch.json()["survey"]
        assert survey["profession"] == "Dokter"
        assert "medis" in " ".join(survey["survey_profile"].get("detected_labels") or []).lower()

        me = client.get("/api/auth/me", headers=hdrs).json()
        assert me["profession"] == "Dokter"
        assert "penyakit kaki" in me["interest_text"]
        assert me["avatar_color"] in DEFAULT_AVATAR_COLORS

        directory = client.get("/api/users/directory", headers=hdrs).json()
        self_entry = next(u for u in directory if u["username"] == "dr_profil")
        assert self_entry["profession"] == "Dokter"
        assert "penyakit kaki" in self_entry["interest_text"]
        assert self_entry["avatar_color"] == me["avatar_color"]
        assert self_entry["detected_labels"]

        recs = client.get("/api/incidents/recommended", headers=hdrs).json()
        assert isinstance(recs, list)
        assert any("kaki" in (item.get("title") or "").lower() for item in recs)
