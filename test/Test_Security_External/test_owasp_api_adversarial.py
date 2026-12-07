"""Adversarial OWASP API checks: XFF rate-limit spoofing, SSRF IPv6, JWT alg=none, IDOR, polyglot upload."""

from __future__ import annotations

import base64
import os

from fastapi.testclient import TestClient

from backend.app import main
from backend.app.security_guard.http_policies import validate_service_url
from test.Test_Security_External.conftest import forge_alg_none_jwt, login_seed_user


def test_ssrf_blocks_metadata_ipv4_and_ipv6_mapped_loopback() -> None:
    for url in (
        "http://169.254.169.254/latest/meta-data/",
        "http://[::ffff:127.0.0.1]:8000/metrics",
        "http://[::ffff:169.254.169.254]/latest/meta-data/",
        "http://0.0.0.0:8000/",
        "gopher://127.0.0.1:6379/_INFO",
    ):
        ok, _ = validate_service_url(url, allow_private_hosts=False)
        assert ok is False, f"SSRF payload unexpectedly permitted: {url}"


def test_jwt_alg_none_and_signature_tamper_rejected() -> None:
    with TestClient(main.app) as client:
        forged = forge_alg_none_jwt("usr_adm_commenmin", "admin")
        assert client.get("/api/audit/query", headers={"Authorization": f"Bearer {forged}"}).status_code == 401
        assert client.get("/api/admin/package/manifest", headers={"Authorization": f"Bearer {forged}"}).status_code == 401
        assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {forged}"}).status_code == 401

        rep = login_seed_user(client, os.environ["SEED_REPORTER_USERNAME"], os.environ["SEED_REPORTER_PASSWORD"])
        tok = rep["access_token"]
        h, b, s = tok.split(".")
        tampered = f"{h}.{b}.{'A' if s[0] != 'A' else 'B'}{s[1:]}"
        assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {tampered}"}).status_code == 401


def test_xff_spoof_cannot_bypass_login_rate_limiter() -> None:
    from fastapi import Request

    from backend.app.security_guard.client_resolver import resolve_client_ip

    scope = {
        "type": "http", "method": "POST", "path": "/api/auth/login",
        "headers": [(b"x-forwarded-for", b"1.2.3.4"), (b"cf-connecting-ip", b"9.9.9.9")],
        "client": ("198.51.100.42", 54321),
    }
    req = Request(scope)
    resolved = resolve_client_ip(req, trusted_proxies={"127.0.0.1", "10.0.0.0/8"})
    assert resolved == "198.51.100.42"


def test_idor_participants_media_and_polyglot_upload_blocked() -> None:
    with TestClient(main.app) as client:
        rep = login_seed_user(client, os.environ["SEED_REPORTER_USERNAME"], os.environ["SEED_REPORTER_PASSWORD"])
        vol = login_seed_user(client, os.environ["SEED_VOLUNTEER_USERNAME"], os.environ["SEED_VOLUNTEER_PASSWORD"])
        rep_h = {"Authorization": f"Bearer {rep['access_token']}"}
        vol_h = {"Authorization": f"Bearer {vol['access_token']}"}

        created = client.post("/api/incidents", json={"title": "IDOR test", "latitude": -6.36, "longitude": 106.82, "location_source": "gps"}, headers=rep_h)
        assert created.status_code == 201
        tid = created.json()["id"]

        assert client.get(f"/api/incidents/{tid}/participants").status_code == 401
        assert client.get(f"/api/incidents/{tid}/participants", headers=vol_h).status_code in {200, 403}
        assert client.post(f"/api/incidents/{tid}/correct", json={"category": "fire"}, headers=rep_h).status_code == 403
        assert client.get("/api/media/nonexistent-id").status_code == 401

        polyglot_b64 = base64.b64encode(b"<script>alert('xss')</script><html>body</html>").decode("ascii")
        bad_up = client.post("/api/media/upload", json={"kind": "photo", "mime_type": "image/png", "data_base64": polyglot_b64}, headers=rep_h)
        assert bad_up.status_code in {400, 415, 422}

        sqli = client.post("/api/incidents", json={"title": "' OR 1=1 --", "latitude": -6.36, "longitude": 106.82}, headers=rep_h)
        assert sqli.status_code == 400
