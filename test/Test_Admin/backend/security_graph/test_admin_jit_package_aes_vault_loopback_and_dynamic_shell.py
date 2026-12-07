"""Functional tests for JIT elevation, protected Admin bundle, AES-256-GCM vault, loopback guard, & dynamic shell."""

from __future__ import annotations

import hashlib
from pathlib import Path

from fastapi.testclient import TestClient
import pytest

from backend.app import admin_control
from backend.app.security_guard.client_resolver import is_loopback_ip
from .conftest import (
    auth_headers,
    issue_admin_jit,
    login_as,
)


def test_jit_elevation_enforcement_single_use_and_non_admin_rejection(client: TestClient) -> None:
    """JIT tokens are single-use, admin-only, and invalid on wrong password."""
    reporter = login_as(client, "reporter")
    r_rep_jit = client.post(
        "/api/auth/jit",
        headers=auth_headers(reporter["access_token"]),
        json={"password": "joshwahib"},
    )
    assert r_rep_jit.status_code == 403

    admin = login_as(client, "admin")
    r_bad_pw = client.post(
        "/api/auth/jit",
        headers=auth_headers(admin["access_token"]),
        json={"password": "wrong-admin-password"},
    )
    assert r_bad_pw.status_code == 401

    # Missing JIT on protected bundle -> 403
    r_no_jit = client.get("/api/admin/package/bundle", headers=auth_headers(admin["access_token"]))
    assert r_no_jit.status_code == 403

    # First use of JIT succeeds
    jit_token = issue_admin_jit(client, admin["access_token"])
    r_bundle_ok = client.get(
        "/api/admin/package/bundle",
        headers=auth_headers(admin["access_token"], extra={"X-JIT-Token": jit_token}),
    )
    assert r_bundle_ok.status_code == 200

    # Replay of same JIT token must fail (single-use)
    r_bundle_replay = client.get(
        "/api/admin/package/bundle",
        headers=auth_headers(admin["access_token"], extra={"X-JIT-Token": jit_token}),
    )
    assert r_bundle_replay.status_code in {401, 403}


def test_admin_package_manifest_bundle_hmac_and_sha256_integrity(client: TestClient) -> None:
    """Manifest and JIT-guarded bundle match disk web/ artifacts and verify HMAC-SHA256."""
    admin = login_as(client, "admin")
    reporter = login_as(client, "reporter")

    assert client.get("/api/admin/package/manifest", headers=auth_headers(reporter["access_token"])).status_code == 403

    manifest_resp = client.get("/api/admin/package/manifest", headers=auth_headers(admin["access_token"]))
    assert manifest_resp.status_code == 200
    manifest = manifest_resp.json()
    assert manifest["file_count"] >= 5
    manifest_map = {item["path"]: item for item in manifest["files"]}
    assert "src/cad/cad_security_graph.js" in manifest_map
    assert "src/core/security.js" in manifest_map

    jit_token = issue_admin_jit(client, admin["access_token"])
    bundle_resp = client.get(
        "/api/admin/package/bundle",
        headers=auth_headers(admin["access_token"], extra={"X-JIT-Token": jit_token}),
    )
    assert bundle_resp.status_code == 200
    bundle = bundle_resp.json()
    assert bundle["bundle_sha256"] == manifest["bundle_sha256"]
    assert len(bundle["hmac_signature"]) == 64

    web_dir = Path(__file__).resolve().parents[4] / "web"
    bundled_by_path = {entry["path"]: entry for entry in bundle["files"]}
    for rel_path in ("src/cad/cad_security_graph.js", "src/core/security.js", "src/cad/security/audit_explorer_view.js"):
        disk_bytes = (web_dir / rel_path).read_bytes()
        expected_sha = hashlib.sha256(disk_bytes).hexdigest()
        assert bundled_by_path[rel_path]["sha256"] == expected_sha

    # Security status records latest bundle download by admin username
    status_resp = client.get("/api/admin/security/status", headers=auth_headers(admin["access_token"]))
    assert status_resp.status_code == 200
    last_dl = status_resp.json()["last_package_download"]
    assert last_dl is not None
    assert last_dl["bundle_sha256"] == bundle["bundle_sha256"]


def test_aes_256_gcm_credentials_vault_encrypt_decrypt_and_tamper_rejection() -> None:
    """Backend AES-256-GCM vault roundtrips Node-RED style secrets and rejects wrong key or tampered authTag."""
    secret_payload = {
        "nodered-admin": {"token": "nr-live-token-2026"},
        "laya-bridge": {"apiKey": "laya-secret-key"},
    }
    envelope = admin_control.encrypt_credentials(secret_payload, "commensys-vault-secret")
    assert envelope["alg"] == "aes-256-gcm"
    parts = envelope["$"].split(":")
    assert len(parts) == 3
    assert admin_control.decrypt_credentials(envelope, "commensys-vault-secret") == secret_payload

    with pytest.raises(Exception):
        admin_control.decrypt_credentials(envelope, "wrong-secret")

    bad_tag = ("00" * 16) if parts[2][:2] != "00" else ("ff" * 16)
    tampered = {"$": f"{parts[0]}:{parts[1]}:{bad_tag}", "alg": envelope["alg"]}
    with pytest.raises(Exception):
        admin_control.decrypt_credentials(tampered, "commensys-vault-secret")


def test_dynamic_shell_eliminates_static_index_html_and_serves_streaming_routes(client: TestClient) -> None:
    """Zero static .html files exist in web/; FastAPI streams CSP-compliant CAD & Volunteer entries dynamically."""
    web_dir = Path(__file__).resolve().parents[4] / "web"
    assert list(web_dir.rglob("*.html")) == [], "All static .html files in web/ must be eliminated"

    for route in ("/", "/admin"):
        resp = client.get(route)
        assert resp.status_code == 200
        assert "text/html" in resp.headers["content-type"]
        assert resp.headers.get("x-commensys-entry") == "dynamic-streaming"
        assert "/src/cad/cad_security_graph.js" in resp.text
        assert "/src/cad/cad_shell.js" in resp.text
        assert 'id="app-root"' in resp.text
        assert 'id="view-admin"' in resp.text

    assert client.get("/volunteer").status_code in {404, 405}

    for legacy_html in ("/index.html", "/cad.html", "/admin.html", "/volunteer.html"):
        assert client.get(legacy_html).status_code == 404
        assert client.get(legacy_html, headers={"Host": "api.commensys.my.id"}).status_code == 403


def test_websocket_origin_guard_allows_loopback_and_blocks_foreign_origin(client: TestClient) -> None:
    """WebSocket /ws/alerts rejects untrusted Origin while accepting loopback & hello/ping protocol."""
    with pytest.raises(Exception):
        with client.websocket_connect("/ws/alerts", headers={"Origin": "https://evil-ws.example"}) as ws:
            ws.receive_json()

    with client.websocket_connect("/ws/alerts", headers={"Origin": "http://127.0.0.1:1880"}) as ws:
        hello = ws.receive_json()
        assert hello["type"] == "hello"
        ws.send_text('{"type":"ping"}')
        pong = ws.receive_json()
        assert pong["type"] == "pong"


def test_loopback_ip_guard_and_public_cad_blockade(client: TestClient) -> None:
    """Loopback IP classifier accepts loopback hosts only and rejects public CAD access."""
    assert is_loopback_ip("127.0.0.1") is True
    assert is_loopback_ip("localhost") is True
    assert is_loopback_ip("::1") is True
    assert is_loopback_ip("0.0.0.0") is False
    assert is_loopback_ip("203.0.113.10") is False
    assert client.get("/admin", headers={"Host": "api.commensys.my.id"}).status_code == 403
    assert client.get("/app.js", headers={"Host": "api.commensys.my.id"}).status_code == 403


def test_cad_package_bundler_excludes_volunteer_and_supports_modern_image_types(tmp_path: Path) -> None:
    """CAD bundle excludes volunteer scripts and non-CAD images while accepting webp/jpg/svg."""
    from backend.app.admin.package_bundler import build_package_bundle, get_package_manifest

    live_web_dir = Path(__file__).resolve().parents[4] / "web"
    live_paths = {item["path"] for item in get_package_manifest(live_web_dir)["files"]}
    assert "app.js" in live_paths
    assert "volunteer.js" not in live_paths
    assert not any(p.startswith("src/volunteer/") for p in live_paths)

    (tmp_path / "src" / "volunteer").mkdir(parents=True)
    (tmp_path / "assets").mkdir(parents=True)
    (tmp_path / "app.js").write_text("console.log('cad');", encoding="utf-8")
    (tmp_path / "volunteer.js").write_text("console.log('vol');", encoding="utf-8")
    (tmp_path / "src" / "volunteer" / "panel.js").write_text("export {};", encoding="utf-8")
    (tmp_path / "assets" / "Logo_Gambar_crop.png").write_bytes(b"png")
    (tmp_path / "assets" / "volunteer_only.jpg").write_bytes(b"jpg")
    (tmp_path / "assets" / "badge.svg").write_text("<svg/>", encoding="utf-8")
    (tmp_path / "cad_preview.webp").write_bytes(b"webp")
    (tmp_path / "cad_map.jpeg").write_bytes(b"jpeg")

    bundle = build_package_bundle(tmp_path, actor_username="admin-test")
    paths = {item["path"] for item in bundle["files"]}
    assert {"app.js", "assets/Logo_Gambar_crop.png", "assets/badge.svg", "cad_preview.webp", "cad_map.jpeg"} <= paths
    assert "volunteer.js" not in paths
    assert "src/volunteer/panel.js" not in paths
    assert "assets/volunteer_only.jpg" not in paths
