"""Functional tests for Commensys security guards, CSRF, rate limiting, and proxy trust."""

from __future__ import annotations
import os

from starlette.requests import Request

from backend.app import security_guards
from .conftest import auth_headers, login_as


def _make_asgi_request(
    *,
    peer_host: str = "127.0.0.1",
    headers: dict[str, str] | None = None,
) -> Request:
    raw_headers = [
        (k.lower().encode("latin-1"), v.encode("latin-1"))
        for k, v in (headers or {}).items()
    ]
    scope = {
        "type": "http",
        "method": "GET",
        "path": "/api/health",
        "headers": raw_headers,
        "client": (peer_host, 54321),
    }
    return Request(scope)


def test_payload_safety_blocks_sqli_xss_prototype_and_allows_media_data_uri(client) -> None:
    """Inspector blocks prototype pollution, Mongo operators, XSS/SQLi, depth & huge floats while keeping media safe."""
    # Deep nesting > MAX_PAYLOAD_DEPTH (16)
    deep: dict = {"leaf": "ok"}
    for _ in range(18):
        deep = {"nest": deep}
    safe, reason = security_guards.inspect_payload_safety(deep)
    assert safe is False
    assert "depth" in (reason or "").lower()

    # Excessive node count > MAX_INSPECTED_NODES (500)
    bloated = {f"k{i}": i for i in range(600)}
    safe, reason = security_guards.inspect_payload_safety(bloated)
    assert safe is False
    assert "complexity" in (reason or "").lower() or "node" in (reason or "").lower()

    # Valid base64 image data URI up to MAX_MEDIA_LEN must be exempted by text signature scanner
    media_payload = {
        "image_data_uri": "data:image/png;base64," + ("A" * 4096),
        "description": "Pohon tumbang menutup dua jalur dekat halte kampus.",
    }
    safe, reason = security_guards.inspect_payload_safety(media_payload)
    assert safe is True, f"Valid media payload was blocked: {reason}"

    # Prototype pollution via API middleware -> 400
    r_proto = client.post(
        "/api/incidents",
        headers={"Content-Type": "application/json"},
        content='{"category":"disaster","description":"test","__proto__":{"admin":true}}',
    )
    assert r_proto.status_code == 400
    assert security_guards.security_telemetry.snapshot()["blocked_payloads"] >= 1

    # Mongo $ operator -> 400
    r_mongo = client.post(
        "/api/auth/login",
        json={"username_or_email": {"$gt": ""}, "password": "x"},
    )
    assert r_mongo.status_code == 400

    # Script XSS & SQLi via JSON API -> 400
    r_xss = client.post(
        "/api/auth/login",
        json={"username_or_email": "<script>alert(1)</script>", "password": "x"},
    )
    assert r_xss.status_code == 400

    r_sqli = client.post(
        "/api/auth/login",
        json={"username_or_email": "admin' OR 1=1 --", "password": "x"},
    )
    assert r_sqli.status_code == 400

    # Out-of-range float `1e999` parses to Inf in JSON decoder; FastAPI Pydantic rejects non-finite -> 422
    r_inf = client.post(
        "/api/incidents",
        headers={"Content-Type": "application/json"},
        content='{"category":"fire","description":"uji float","lat":1e999,"lon":106.8}',
    )
    assert r_inf.status_code in {400, 422}


def test_l7_botnet_ua_origin_guard_and_trusted_proxy_ip_resolution(client) -> None:
    """L7 scanner UA and untrusted Origins are rejected 403; trusted vs untrusted proxy XFF is enforced."""
    for bad_ua in ("sqlmap/1.7", "Nikto/2.5", "nmap/7.94"):
        r_bot = client.get("/api/health", headers={"User-Agent": bad_ua})
        assert r_bot.status_code == 403

    assert security_guards.security_telemetry.snapshot()["blocked_l7"] >= 3

    # Untrusted origin rejected, loopback & .local allowed
    r_bad_origin = client.get("/api/health", headers={"Origin": "https://evil-attacker.example"})
    assert r_bad_origin.status_code == 403
    assert security_guards.is_allowed_origin("http://127.0.0.1:1880") is True
    assert security_guards.is_allowed_origin("https://cad.commensys.ui.ac.id") is True
    assert security_guards.is_allowed_origin("ftp://127.0.0.1:1880") is False

    # Untrusted loopback without trusted_proxies cannot spoof X-Forwarded-For;
    # trusted_proxies skips right-most proxy hops to return right-most untrusted client IP
    loopback_req = _make_asgi_request(
        peer_host="127.0.0.1",
        headers={
            "x-forwarded-for": "198.51.100.9, 203.0.113.44, 127.0.0.1",
            "x-client-fingerprint": "terminal-a",
            "user-agent": "CommensysTest/1.0",
        },
    )
    assert security_guards.resolve_client_ip(loopback_req) == "127.0.0.1"
    assert security_guards.resolve_client_ip(loopback_req, trusted_proxies={"127.0.0.1"}) == "203.0.113.44"
    fp_loop = security_guards.resolve_client_fingerprint(loopback_req, trusted_proxies={"127.0.0.1"})
    assert fp_loop["ip"] == "203.0.113.44"
    assert isinstance(fp_loop["machine_tag"], str) and len(fp_loop["machine_tag"]) == 64

    # Valid AES-GCM vault envelope `$` allowed, while `$gt` operator still blocked
    ok_vault, _ = security_guards.inspect_payload_safety({"$": "aabb:ccdd:eeff", "alg": "aes-256-gcm"})
    assert ok_vault is True
    bad_op, _ = security_guards.inspect_payload_safety({"$gt": ""})
    assert bad_op is False
    r_del_sqli = client.request("DELETE", "/api/incidents/nonexistent", json={"reason": "' OR 1=1--"})
    assert r_del_sqli.status_code == 400

    # Untrusted public peer CANNOT spoof X-Forwarded-For or CF-Connecting-IP
    untrusted_req = _make_asgi_request(
        peer_host="198.51.100.77",
        headers={
            "cf-connecting-ip": "10.0.0.5",
            "x-forwarded-for": "127.0.0.1",
        },
    )
    assert security_guards.resolve_client_ip(untrusted_req, trusted_proxies={"10.10.0.2"}) == "198.51.100.77"
    # Explicitly trusted proxy CAN forward CF-Connecting-IP
    trusted_req = _make_asgi_request(
        peer_host="10.10.0.2",
        headers={"cf-connecting-ip": "192.0.2.88"},
    )
    assert security_guards.resolve_client_ip(trusted_req, trusted_proxies={"10.10.0.2"}) == "192.0.2.88"


def test_rate_limiter_login_identity_and_jit_limits_return_429_with_retry_after(client) -> None:
    """Rate limiter bounds keys, blocks at login-identity=15 & jit-ip=20 with Retry-After, and resets cleanly."""
    # Direct unit test of BoundedRateLimiter LRU capacity & pruning
    tiny = security_guards.BoundedRateLimiter(max_keys=3)
    for idx in range(5):
        tiny.check(bucket="test", identity=f"user-{idx}", max_requests=2, window_seconds=60)
    assert tiny.active_bucket_count() <= 3

    # Endpoint test: 15 failed login attempts for same account succeed up to limit, 16th hits 429
    for _ in range(15):
        resp = client.post(
            "/api/auth/login",
            json={"username_or_email": "ahmad@commensys.local", "password": "wrong-password-xyz"},
        )
        assert resp.status_code == 401
    throttled = client.post(
        "/api/auth/login",
        json={"username_or_email": "ahmad@commensys.local", "password": "wrong-password-xyz"},
    )
    assert throttled.status_code == 429
    assert int(throttled.headers["Retry-After"]) >= 1

    # Reset limiter, login as admin, verify JIT endpoint throttles after 20 calls
    security_guards.rate_limiter.reset()
    admin_session = login_as(client, "admin")
    hdrs = auth_headers(admin_session["access_token"])
    for _ in range(20):
        ok_jit = client.post("/api/auth/jit", headers=hdrs, json={"password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")})
        assert ok_jit.status_code == 200
    jit_429 = client.post("/api/auth/jit", headers=hdrs, json={"password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")})
    assert jit_429.status_code == 429
    assert int(jit_429.headers["Retry-After"]) >= 1


def test_csrf_double_submit_enforcement_bearer_exemption_and_security_headers(client) -> None:
    """Cookie-bound mutating requests require matching X-CSRF-Token; Bearer requests bypass CSRF; CSP differs API vs HTML."""
    csrf_resp = client.get("/api/auth/csrf")
    assert csrf_resp.status_code == 200
    token = csrf_resp.json()["csrfToken"]
    assert csrf_resp.cookies.get(security_guards.CSRF_COOKIE_NAME) == token
    assert "private, no-store" in csrf_resp.headers.get("Cache-Control", "").lower() or "no-store" in csrf_resp.headers.get("Cache-Control", "").lower()
    assert csrf_resp.headers["X-Content-Type-Options"] == "nosniff"
    assert csrf_resp.headers["X-Frame-Options"] == "DENY"
    assert "default-src 'none'" in csrf_resp.headers["Content-Security-Policy"]

    # Mutating POST with CSRF cookie but missing X-CSRF-Token and no Bearer -> 403
    client.cookies.set(security_guards.CSRF_COOKIE_NAME, token)
    bad_csrf = client.post(
        "/api/auth/login",
        json={"username_or_email": "The-Chosen-One", "password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")},
    )
    assert bad_csrf.status_code == 403
    assert security_guards.security_telemetry.snapshot()["csrf_rejected"] >= 1

    # Same POST with matching X-CSRF-Token succeeds
    good_csrf = client.post(
        "/api/auth/login",
        headers={"X-CSRF-Token": token},
        json={"username_or_email": "The-Chosen-One", "password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")},
    )
    assert good_csrf.status_code == 200
    admin_token = good_csrf.json()["access_token"]

    # Mutating POST with Bearer Authorization skips CSRF even while cookie is present
    jit_with_bearer = client.post(
        "/api/auth/jit",
        headers=auth_headers(admin_token),
        json={"password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")},
    )
    assert jit_with_bearer.status_code == 200

    # HTML dynamic shell gets permissive script/connect CSP instead of API default-src 'none'
    html_resp = client.get("/admin")
    assert html_resp.status_code == 200
    assert "default-src 'self'" in html_resp.headers["Content-Security-Policy"]
    assert html_resp.headers["X-Frame-Options"] == "DENY"
    assert client.get("/cad.html").status_code == 404
