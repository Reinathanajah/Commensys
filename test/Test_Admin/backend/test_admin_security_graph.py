import os
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from backend.app import admin_control, config, main, security_guards
from backend.app import audit as audit_service
from backend.app.security_guard.client_resolver import is_loopback_ip


def _setup_isolated_env(tmp_path: Path, monkeypatch) -> None:
    db_path = tmp_path / "state_08.sqlite3"
    media_dir = tmp_path / "media_08"
    monkeypatch.setenv("MEDIA_DIR", str(media_dir))
    config.get_settings.cache_clear()
    security_guards.rate_limiter.reset()
    security_guards.security_telemetry.reset()
    audit_service.clear_security_events()
    admin_control.admin_control.update_flows({"strict_admin_auth": False, "remote_freeze": False})
    main.configure_state_store(db_path)


def _login(client: TestClient, username: str, password: str) -> dict:
    resp = client.post(
        "/api/auth/login",
        json={"username_or_email": username, "password": password},
    )
    assert resp.status_code == 200, resp.text
    return resp.json()


def test_commensys_payload_safety_xss_sqli_prototype_and_csrf_guards(
    tmp_path: Path, monkeypatch
) -> None:
    _setup_isolated_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        # 1. Prototype pollution rejected before reaching route
        proto_res = client.post(
            "/api/sos",
            content='{"latitude": -6.36, "longitude": 106.82, "accuracy_m": 10, "__proto__": {"polluted": true}}',
            headers={"Content-Type": "application/json"},
        )
        assert proto_res.status_code == 400

        # 2. XSS & SQL injection rejected at ingress middleware
        xss_res = client.post(
            "/api/incidents",
            json={
                "title": "<script>alert('xss')</script>",
                "description": "Kebakaran dekat rektorat",
                "latitude": -6.36,
                "longitude": 106.82,
            },
        )
        assert xss_res.status_code == 400

        sqli_res = client.post(
            "/api/auth/login",
            json={
                "username_or_email": "admin' OR '1'='1",
                "password": "invalid",
            },
        )
        assert sqli_res.status_code == 400

        # 3. Excessive nesting depth > 8 blocked
        deep: dict = {"leaf": "ok"}
        for _ in range(11):
            deep = {"nested": deep}
        deep_res = client.post("/api/sos", json=deep)
        assert deep_res.status_code == 400

        # 4. Non-finite JSON (1e999) still yields 422 cleanly (existing invariant)
        non_finite = client.post(
            "/api/sos",
            content='{"latitude": 1e999, "longitude": 106.82, "accuracy_m": 12}',
            headers={"Content-Type": "application/json"},
        )
        assert non_finite.status_code == 422

        # 5. L7 scanner User-Agent blocked with 403
        scanner_res = client.get("/health", headers={"User-Agent": "sqlmap/1.8"})
        assert scanner_res.status_code == 403

        # 6. Double-submit CSRF cookie enforcement on non-Bearer POSTs
        csrf_resp = client.get("/api/auth/csrf")
        assert csrf_resp.status_code == 200
        csrf_body = csrf_resp.json()
        csrf_token = csrf_body.get("csrfToken") or csrf_body.get("csrf_token")
        assert csrf_token

        bad_csrf = client.post(
            "/api/sos",
            json={"latitude": -6.36, "longitude": 106.82, "location_source": "gps", "accuracy_m": 10},
            headers={"X-CSRF-Token": "mismatch-token"},
        )
        assert bad_csrf.status_code == 403

        good_csrf = client.post(
            "/api/sos",
            json={"latitude": -6.36, "longitude": 106.82, "location_source": "gps", "accuracy_m": 10},
            headers={"X-CSRF-Token": csrf_token},
        )
        assert good_csrf.status_code == 201


def test_login_rate_limiter_returns_429_with_retry_after(tmp_path: Path, monkeypatch) -> None:
    _setup_isolated_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        statuses = []
        last_headers = {}
        for _ in range(18):
            res = client.post(
                "/api/auth/login",
                json={"username_or_email": "wahibjosh", "password": "wrong-password"},
            )
            statuses.append(res.status_code)
            last_headers = res.headers
        assert 401 in statuses
        assert statuses[-1] == 429
        assert int(last_headers.get("retry-after", "0")) >= 1


def test_admin_jit_gate_protected_bundle_integrity_and_aes256_gcm_credentials(
    tmp_path: Path, monkeypatch
) -> None:
    _setup_isolated_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        reporter_token = _login(client, "wahibjosh", "joshwahib")["access_token"]
        admin_token = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))["access_token"]

        # Reporter cannot request JIT, manifest, bundle, or graph
        assert (
            client.post(
                "/api/auth/jit",
                headers={"Authorization": f"Bearer {reporter_token}"},
                json={"password": "joshwahib"},
            ).status_code
            == 403
        )
        assert (
            client.get(
                "/api/admin/package/manifest",
                headers={"Authorization": f"Bearer {reporter_token}"},
            ).status_code
            == 403
        )

        # Admin obtains manifest
        manifest_resp = client.get(
            "/api/admin/package/manifest",
            headers={"Authorization": f"Bearer {admin_token}"},
        )
        assert manifest_resp.status_code == 200
        manifest = manifest_resp.json()
        assert manifest["loopback_default"]["uiHost"] == "127.0.0.1"
        assert manifest["file_count"] >= 5

        # Bundle download without JIT is blocked
        assert (
            client.get(
                "/api/admin/package/bundle",
                headers={"Authorization": f"Bearer {admin_token}"},
            ).status_code
            == 403
        )

        # Admin verifies password -> gets single-use JIT token
        jit_resp = client.post(
            "/api/auth/jit",
            headers={"Authorization": f"Bearer {admin_token}"},
            json={"password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")},
        )
        assert jit_resp.status_code == 200
        jit_token = jit_resp.json()["jit_token"]

        # JIT token cannot be abused as normal Bearer session JWT
        assert (
            client.get(
                "/api/auth/me",
                headers={"Authorization": f"Bearer {jit_token}"},
            ).status_code
            == 401
        )

        # First bundle download succeeds and SHA-256 matches manifest
        bundle_resp = client.get(
            "/api/admin/package/bundle",
            headers={
                "Authorization": f"Bearer {admin_token}",
                "X-JIT-Token": jit_token,
            },
        )
        assert bundle_resp.status_code == 200
        bundle = bundle_resp.json()
        assert bundle["bundle_sha256"] == manifest["bundle_sha256"]

        # Single-use JIT replay is rejected on second call
        replay_resp = client.get(
            "/api/admin/package/bundle",
            headers={
                "Authorization": f"Bearer {admin_token}",
                "X-JIT-Token": jit_token,
            },
        )
        assert replay_resp.status_code in {401, 403}

        # Verify AES-256-GCM encrypted credentials helper (Node-RED flows_cred equivalent)
        secret = "unit-test-credential-secret"
        envelope = admin_control.encrypt_credentials({"laya_api_key": "super-secret-xyz"}, secret)
        assert "super-secret-xyz" not in envelope["$"]
        assert admin_control.decrypt_credentials(envelope, secret)["laya_api_key"] == "super-secret-xyz"


def test_live_topology_graph_laya_ssrf_remote_control_and_flexible_audit_export(
    tmp_path: Path, monkeypatch
) -> None:
    _setup_isolated_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        reporter_login = _login(client, "wahibjosh", "joshwahib")
        admin_login = _login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        admin_token = admin_login["access_token"]

        # Create real ticket & set presence so graph links live users -> incident -> laya
        client.post(
            "/api/presence/location",
            headers={"Authorization": f"Bearer {reporter_login['access_token']}"},
            json={"latitude": -6.364, "longitude": 106.828, "location_source": "gps"},
        )
        sos = client.post(
            "/api/sos",
            headers={"Authorization": f"Bearer {reporter_login['access_token']}"},
            json={
                "latitude": -6.364,
                "longitude": 106.828,
                "location_source": "gps",
                "accuracy_m": 9.5,
            },
        )
        assert sos.status_code == 201
        ticket_id = sos.json()["id"]

        # Graph shows live nodes & edges connecting user -> incident -> laya
        graph_res = client.get(
            "/api/admin/graph",
            headers={"Authorization": f"Bearer {admin_token}"},
        )
        assert graph_res.status_code == 200
        graph = graph_res.json()
        node_ids = {n["id"] for n in graph["nodes"]}
        assert f"incident:{ticket_id}" in node_ids
        assert "model:laya" in node_ids
        assert any(
            e["from"] == f"incident:{ticket_id}" and e["to"] == "model:laya"
            for e in graph["edges"]
        )

        # SSRF protection rejects cloud metadata IP in Laya probe with HTTP 400
        ssrf_probe = client.post(
            "/api/admin/laya/probe",
            headers={"Authorization": f"Bearer {admin_token}"},
            json={"url": "http://169.254.169.254/latest/meta-data"},
        )
        assert ssrf_probe.status_code == 400
        assert "blocked" in ssrf_probe.json()["detail"].lower()

        # Remote control with JIT toggles strict_admin_auth and enforces verified admin on /api/audit/export
        jit = client.post(
            "/api/auth/jit",
            headers={"Authorization": f"Bearer {admin_token}"},
            json={"password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")},
        ).json()["jit_token"]
        rc_enable = client.post(
            "/api/admin/remote/control",
            headers={"Authorization": f"Bearer {admin_token}", "X-JIT-Token": jit},
            json={"command": "enable_strict_admin", "note": "Lockdown mode test"},
        )
        assert rc_enable.status_code == 200
        assert rc_enable.json()["flows"]["policy"]["strict_admin_auth"] is True

        # With strict_admin_auth=True, credentialless /api/audit/query returns 401
        assert client.get("/api/audit/query").status_code == 401

        # Restore strict_admin_auth=False so dev-gap compatibility remains intact
        jit2 = client.post(
            "/api/auth/jit",
            headers={"Authorization": f"Bearer {admin_token}"},
            json={"password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")},
        ).json()["jit_token"]
        rc_disable = client.post(
            "/api/admin/remote/control",
            headers={"Authorization": f"Bearer {admin_token}", "X-JIT-Token": jit2},
            json={"command": "disable_strict_admin"},
        )
        assert rc_disable.status_code == 200

        # Flexible audit query + formula-safe CSV export + SHA-256 chain check
        audit_service.record_security_event(
            actor="admin:usr_adm_test01",
            action="=HYPERLINK_TEST",
            detail={"formula": "=CMD|'/C calc'!A0"},
            ip="127.0.0.1",
            fingerprint="fp-test",
            surface="admin_web",
        )
        query_res = client.get(
            "/api/audit/query?q=HYPERLINK_TEST",
            headers={"Authorization": f"Bearer {admin_token}"},
        )
        assert query_res.status_code == 200
        qbody = query_res.json()
        assert qbody["total"] >= 1
        assert qbody["chain_valid"] is True

        csv_res = client.get(
            "/api/audit/export?fmt=csv&q=HYPERLINK_TEST",
            headers={"Authorization": f"Bearer {admin_token}"},
        )
        assert csv_res.status_code == 200
        assert "'=HYPERLINK_TEST" in csv_res.text


def test_loopback_enforcement_and_websocket_origin_guard(tmp_path: Path, monkeypatch) -> None:
    _setup_isolated_env(tmp_path, monkeypatch)
    assert is_loopback_ip("127.0.0.1") is True
    assert is_loopback_ip("localhost") is True
    assert is_loopback_ip("::1") is True
    assert is_loopback_ip("0.0.0.0") is False

    with TestClient(main.app) as client:
        # Allowed origin succeeds on /ws/alerts
        with client.websocket_connect("/ws/alerts", headers={"Origin": "http://127.0.0.1:8000"}) as ws:
            hello = ws.receive_json()
            assert hello["type"] == "hello"

        # Untrusted external origin is closed cleanly (policy violation 1008)
        with pytest.raises(Exception):
            with client.websocket_connect("/ws/alerts", headers={"Origin": "https://evil.example.org"}) as ws:
                ws.receive_json()


def test_dynamic_entry_without_static_index_html_and_lighthouse_headers(tmp_path: Path, monkeypatch) -> None:
    _setup_isolated_env(tmp_path, monkeypatch)
    repo_root = Path(__file__).resolve().parents[3]
    assert not (repo_root / "web" / "index.html").exists()

    with TestClient(main.app) as client:
        for route in ("/", "/admin"):
            res = client.get(route)
            assert res.status_code == 200
            assert res.headers.get("x-commensys-entry") == "dynamic-streaming"
            assert "strict-transport-security" in res.headers
            csp = res.headers.get("content-security-policy", "")
            assert "script-src 'self';" in csp
            assert "unpkg.com" not in csp
            assert "'unsafe-inline'" not in csp.split("script-src", 1)[1].split(";", 1)[0]
            assert "WebApplication" not in res.text
            assert "EmergencyManagement" not in res.text
            assert "/src/cad/security/security_graph_view.js" in res.text
            assert "/src/core/security/auth_client.js" in res.text
        for legacy in ("/index.html", "/cad.html", "/admin.html", "/volunteer.html"):
            assert client.get(legacy).status_code == 404

    part8_modules = [
        repo_root / "backend/app/security_guards.py",
        repo_root / "backend/app/security_guard/payload_inspector.py",
        repo_root / "backend/app/security_guard/client_resolver.py",
        repo_root / "backend/app/security_guard/rate_limiter.py",
        repo_root / "backend/app/security_guard/http_policies.py",
        repo_root / "backend/app/audit/__init__.py",
        repo_root / "backend/app/audit/hash_chain.py",
        repo_root / "backend/app/audit/explorer.py",
        repo_root / "backend/app/admin_control.py",
        repo_root / "backend/app/admin/flows_state.py",
        repo_root / "backend/app/admin/dynamic_shell.py",
        repo_root / "backend/app/admin/package_bundler.py",
        repo_root / "backend/app/admin/topology_graph.py",
        repo_root / "backend/app/routers/audit_router.py",
        repo_root / "backend/app/routers/admin_security_router.py",
    ]
    for mod in part8_modules:
        line_count = len(mod.read_text(encoding="utf-8").splitlines())
        assert line_count <= 350, f"{mod} exceeded 350 LOC cohesion ceiling ({line_count})"


def test_canonical_vs01_vs02_vs03_vertical_slice_topology(tmp_path: Path, monkeypatch) -> None:
    _setup_isolated_env(tmp_path, monkeypatch)
    with TestClient(main.app) as client:
        # VS-01 Reporter login & SOS
        vs01 = client.post("/api/auth/login", json={"username_or_email": "wahibjosh@gmail.com", "password": "joshwahib"})
        assert vs01.status_code == 200
        vs01_token = vs01.json()["access_token"]
        sos = client.post(
            "/api/sos",
            headers={"Authorization": f"Bearer {vs01_token}", "Idempotency-Key": "vs01-slice-08"},
            json={"latitude": -6.364, "longitude": 106.828, "location_source": "gps"},
        )
        assert sos.status_code == 201
        ticket_id = sos.json()["id"]

        # VS-03 Volunteer login, presence heartbeat, & ticket accept
        vs03 = client.post("/api/auth/login", json={"username_or_email": "ahmad@commensys.local", "password": "ahmadrelawan2026"})
        assert vs03.status_code == 200
        vs03_token = vs03.json()["access_token"]
        vs03_id = vs03.json()["user"]["id"]
        hb = client.post(
            "/api/presence/heartbeat",
            headers={"Authorization": f"Bearer {vs03_token}"},
            json={"latitude": -6.365, "longitude": 106.829},
        )
        assert hb.status_code == 200
        acc = client.post(
            f"/api/incidents/{ticket_id}/claim",
            headers={"Authorization": f"Bearer {vs03_token}"},
            json={},
        )
        assert acc.status_code == 200

        # VS-02 Admin verifies end-to-end live graph connects VS-01 -> incident -> VS-03
        vs02 = client.post("/api/auth/login", json={"username_or_email": "The-Chosen-One", "password": os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng")})
        assert vs02.status_code == 200
        graph = client.get("/api/admin/graph", headers={"Authorization": f"Bearer {vs02.json()['access_token']}"}).json()
        edges = graph["edges"]
        assert any(e["from"] == f"incident:{ticket_id}" and e["to"] == f"user:{vs03_id}" and e["relation"] == "ACCEPTED_BY" for e in edges)
        assert any(e["to"] == f"incident:{ticket_id}" and e["relation"] == "SUBMITTED" for e in edges)
