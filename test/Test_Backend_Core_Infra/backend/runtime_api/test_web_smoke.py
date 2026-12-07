# Penyajian dashboard dan integrasinya dengan API serta socket diperiksa di sini.
# Pemeriksaan ini membuktikan berkasnya tersaji dan memuat fungsi bernama,
# bukan bahwa kendali di peramban benar-benar bekerja.
from fastapi.testclient import TestClient

from backend.app import main


client = TestClient(main.app)


def test_browser_console_and_assets_are_served_by_api_origin():
    page = client.get("/")
    styles = client.get("/styles.css")
    script = client.get("/app.js")

    assert page.status_code == 200
    assert 'id="app-root"' in page.text
    assert 'id="view-admin"' in page.text
    assert "/src/cad/cad_shell.js" in page.text
    assert 'id="sos-button"' not in page.text
    assert 'id="report-button"' not in page.text
    assert styles.status_code == 200
    assert ".workspace" in styles.text
    assert script.status_code == 200
    assert "function connectSocket()" in script.text
    assert "async function responderAction" in script.text
    assert "async function resolveIncident" in script.text


def test_browser_api_and_websocket_share_the_same_app():
    created = client.post(
        "/api/incidents",
        json={
            "title": "Web console smoke report",
            "latitude": -6.2,
            "longitude": 106.8,
            "location_source": "manual",
        },
    )
    assert created.status_code == 201

    with client.websocket_connect("/ws/alerts") as socket:
        assert socket.receive_json() == {
            "type": "hello",
            "service": "commencys-mvp",
        }


def test_cors_preflight_allows_flutter_web_device_tz_header():
    for origin in ("http://localhost:8080", "http://127.0.0.1:8080"):
        resp = client.options(
            "/api/auth/login",
            headers={
                "Origin": origin,
                "Access-Control-Request-Method": "POST",
                "Access-Control-Request-Headers": "content-type, x-device-tz-offset, authorization",
            },
        )
        assert resp.status_code == 200, resp.text
        allowed_hdrs = resp.headers.get("access-control-allow-headers", "").lower()
        assert "x-device-tz-offset" in allowed_hdrs
        assert resp.headers.get("access-control-allow-origin") == origin
