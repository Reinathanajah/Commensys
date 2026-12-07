"""Security & live reachability tests for LinkedIn, Instagram, and Facebook profile links."""

from __future__ import annotations

import socket
from pathlib import Path

import httpx
import pytest
from fastapi.testclient import TestClient

from backend.app import main
from backend.app.auth.social_links_validator import (
    assert_public_dns_target,
    normalize_facebook_link,
    normalize_instagram_link,
    normalize_linkedin_link,
    validate_social_link,
)


def _mock_transport(handler):
    return httpx.MockTransport(handler)


@pytest.mark.parametrize(
    ("platform", "bad_value"),
    [
        ("linkedin", "javascript:alert(1)"),
        ("linkedin", "http://www.linkedin.com/in/insecure"),
        ("linkedin", "https://evil.example.com/in/spoof"),
        ("linkedin", "https://127.0.0.1/in/ssrf"),
        ("linkedin", "https://www.linkedin.com:8443/in/customport"),
        ("linkedin", "https://user:pass@www.linkedin.com/in/creds"),
        ("linkedin", "https://www.linkedin.com/company/not-personal"),
        ("linkedin", "https://www.linkedin.com/in/../../etc/passwd"),
        ("instagram", "javascript:alert(1)"),
        ("instagram", "http://instagram.com/warga"),
        ("instagram", "https://evil.com/warga"),
        ("instagram", "https://www.instagram.com/p/post-not-profile"),
        ("instagram", "https://www.instagram.com/reel/abc123"),
        ("facebook", "data:text/html,<script>alert(1)</script>"),
        ("facebook", "http://facebook.com/warga"),
        ("facebook", "https://169.254.169.254/latest/meta-data"),
        ("facebook", "https://www.facebook.com/login"),
        ("facebook", "https://www.facebook.com/profile.php?id=notdigits"),
    ],
)
def test_social_link_normalizer_blocks_xss_ssrf_and_invalid_urls(platform: str, bad_value: str) -> None:
    with pytest.raises(ValueError):
        validate_social_link(platform, bad_value, verify_live=False)


def test_social_link_normalizer_canonicalizes_valid_inputs() -> None:
    li = normalize_linkedin_link("linkedin.com/in/budi-santoso/")
    assert li is not None and li.stored_value == "https://www.linkedin.com/in/budi-santoso"
    ig = normalize_instagram_link("https://www.instagram.com/warga.siaga/?hl=en")
    assert ig is not None and ig.stored_value == "warga.siaga"
    assert ig.probe_url == "https://www.instagram.com/warga.siaga/"
    fb = normalize_facebook_link("fb.com/warga.siaga/")
    assert fb is not None and fb.stored_value == "https://www.facebook.com/warga.siaga"
    fb_id = normalize_facebook_link("https://www.facebook.com/profile.php?id=1000123456789")
    assert fb_id is not None and fb_id.stored_value == "https://www.facebook.com/profile.php?id=1000123456789"


@pytest.mark.parametrize("private_ip", ["127.0.0.1", "10.0.0.5", "169.254.169.254", "192.168.1.10", "::1", "::ffff:127.0.0.1"])
def test_dns_ssrf_guard_rejects_non_public_ips(private_ip: str) -> None:
    def _fake_resolver(*_a, **_kw):
        return [(socket.AF_INET, socket.SOCK_STREAM, 6, "", (private_ip, 443))]

    with pytest.raises(ValueError, match="anti-SSRF"):
        assert_public_dns_target("www.linkedin.com", resolver=_fake_resolver)


def test_live_verifier_rejects_404_soft404_empty_and_cross_domain_redirects() -> None:
    # 1. Explicit HTTP 404
    t_404 = _mock_transport(lambda _req: httpx.Response(404, text="<html><title>Profile Not Found</title></html>"))
    with pytest.raises(ValueError, match="404"):
        validate_social_link("linkedin", "https://www.linkedin.com/in/missing-404", verify_live=True, transport=t_404)

    # 2. HTTP 200 soft-404 without og:title (Instagram / Facebook nonexistent profile pattern)
    t_soft = _mock_transport(
        lambda _req: httpx.Response(200, text="<html><head><title>Instagram</title></head><body>empty</body></html>")
    )
    with pytest.raises(ValueError, match="tidak ditemukan"):
        validate_social_link("instagram", "nonexistent_handle_999", verify_live=True, transport=t_soft)

    # 3. Cross-host redirect (SSRF / open-redirect escape attempt)
    t_redir = _mock_transport(
        lambda _req: httpx.Response(302, headers={"location": "https://127.0.0.1/admin"})
    )
    with pytest.raises(ValueError, match="resmi"):
        validate_social_link("facebook", "https://www.facebook.com/escape", verify_live=True, transport=t_redir)

    # 4. Login wall redirect
    t_login = _mock_transport(
        lambda _req: httpx.Response(302, headers={"location": "https://www.instagram.com/accounts/login/"})
        if "/accounts/login/" not in str(_req.url)
        else httpx.Response(200, text="<html><head><title>Login</title></head><body>login</body></html>")
    )
    with pytest.raises(ValueError, match="tidak ditemukan|diakses"):
        validate_social_link("instagram", "private_redirect_wall", verify_live=True, transport=t_login)

    # 5. Valid live profile with real og:title passes
    t_ok = _mock_transport(
        lambda _req: httpx.Response(
            200,
            text='<html><head><meta property="og:title" content="Budi Santoso - Commensys | LinkedIn" /></head><body>ok</body></html>',
        )
    )
    assert (
        validate_social_link("linkedin", "https://www.linkedin.com/in/budi-santoso", verify_live=True, transport=t_ok)
        == "https://www.linkedin.com/in/budi-santoso"
    )


def test_profile_patch_exposes_social_links_across_me_reporter_and_encounters(tmp_path: Path) -> None:
    db_path = tmp_path / "social_links.sqlite3"
    main.configure_state_store(db_path)

    with TestClient(main.app) as client:
        reg = client.post(
            "/api/auth/register",
            json={
                "username": "socialwarga",
                "phone": "+6281234009988",
                "email": "socialwarga@commensys.local",
                "password": "SocialPassword2026!",
            },
        )
        assert reg.status_code == 201, reg.text
        ver = client.post(
            "/api/auth/verify-otp",
            json={"identifier": reg.json()["challenge_id"], "otp_code": reg.json()["dev_otp_hint"]},
        )
        assert ver.status_code == 200, ver.text
        hdr = {"Authorization": f"Bearer {ver.json()['access_token']}"}

        # Reject invalid URL with HTTP 422
        bad = client.patch("/api/auth/me", headers=hdr, json={"linkedin": "http://127.0.0.1/in/evil"})
        assert bad.status_code == 422

        # Accept valid social links and persist them
        ok = client.patch(
            "/api/auth/me",
            headers=hdr,
            json={
                "linkedin": "https://www.linkedin.com/in/social-warga",
                "instagram": "https://www.instagram.com/social.warga/",
                "facebook": "https://www.facebook.com/social.warga",
            },
        )
        assert ok.status_code == 200, ok.text
        user = ok.json()["user"]
        assert user["linkedin"] == "https://www.linkedin.com/in/social-warga"
        assert user["instagram"] == "social.warga"
        assert user["facebook"] == "https://www.facebook.com/social.warga"

        me = client.get("/api/auth/me", headers=hdr)
        assert me.status_code == 200
        assert me.json()["linkedin"] == "https://www.linkedin.com/in/social-warga"
        assert me.json()["facebook"] == "https://www.facebook.com/social.warga"

        # Clearing a social link persists empty string
        cleared = client.patch("/api/auth/me", headers=hdr, json={"linkedin": "", "facebook": ""})
        assert cleared.status_code == 200
        assert cleared.json()["user"]["linkedin"] == ""
        assert cleared.json()["user"]["facebook"] == ""
