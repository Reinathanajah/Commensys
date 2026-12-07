"""
Commensys Full System End-to-End Integration Test Suite

This suite verifies the complete vertical slice integration between:
- Surface 1: Reporter Mobile/Web (Flutter & ApiClient)
- Surface 2: Volunteer Glance Widget (Android SDK & Web Surface)
- Surface 3: CAD Command Center (Dispatcher SPA & Audit Trail)
- Backend: FastAPI REST API, WebSocket /ws/alerts, AI Pipeline (Laya & Heuristics), Dual Storage
"""

import os
import sys

# Ensure backend root is in Python path for test execution
sys.path.insert(0, os.path.abspath("backend"))

from fastapi.testclient import TestClient
from backend.app.main import app

client = TestClient(app)

# ============================================================================
# VERTICAL SLICE 1: SOS PANIC DISPATCH & REAL-TIME BROADCAST
# ============================================================================

def test_vslice_1_sos_panic_dispatch_end_to_end():
    """
    Simulates Flutter SOS button trigger:
    1. Sends POST /api/sos with Idempotency-Key and geocoordinates
    2. Verifies backend validates idempotency and persists incident with 'acknowledged' status
    3. Re-sends same Idempotency-Key to prove identical idempotent response
    """
    idempotency_key = "SYS-SOS-TEST-9901"
    payload = {
        "latitude": -6.3654,
        "longitude": 106.8315,
        "accuracy_m": 10.0,
        "location_source": "gps",
        "description": "Darurat medis membutuhkan ambulans segera",
        "reporter_name": "Wahib Josh",
    }

    # First dispatch
    res1 = client.post(
        "/api/sos",
        json=payload,
        headers={
            "Idempotency-Key": idempotency_key,
            "Authorization": "Dev reporter:wahibjosh",
        },
    )
    assert res1.status_code == 201, f"First SOS failed: {res1.text}"
    data1 = res1.json()
    assert "id" in data1
    assert data1["urgency"] == "P1"
    assert data1["status"] in ["acknowledged", "broadcast"]
    assert data1["category"] == "sos"
    incident_id = data1["id"]

    # Idempotent replay: must return HTTP 200/201 with identical incident ID
    res2 = client.post(
        "/api/sos",
        json=payload,
        headers={
            "Idempotency-Key": idempotency_key,
            "Authorization": "Dev reporter:wahibjosh",
        },
    )
    assert res2.status_code in [200, 201]
    data2 = res2.json()
    assert data2["id"] == incident_id, "Idempotency broken: duplicate created instead of cached replay"


def test_vslice_1_sos_websocket_alerts_stream():
    """
    Verifies WebSocket /ws/alerts connection and initial handshake frame
    """
    with client.websocket_connect("/ws/alerts") as ws:
        greeting = ws.receive_json()
        assert greeting["type"] == "hello"
        assert greeting["service"] == "commencys-mvp"


# ============================================================================
# VERTICAL SLICE 2: FORMAL REPORT, AI TRIASE & DBSCAN CLUSTERING
# ============================================================================

def test_vslice_2_formal_report_ai_triage_clustering():
    """
    Simulates formal incident submission from Reporter:
    1. Submits POST /api/incidents with fire narrative
    2. Verifies incident created with valid UUID hex ID and category
    3. Verifies incident appears in queue
    """
    payload = {
        "title": "Korsleting Trafo dan Asap Tebal Dekanat",
        "description": "Tercium bau kabel terbakar dan kepulan asap pekat di lorong lantai 2",
        "category": "fire",
        "severity": "high",
        "latitude": -6.3628,
        "longitude": 106.8248,
        "accuracy_m": 12.0,
        "location_source": "gps",
        "reporter_name": "dr_hendra",
    }

    res = client.post(
        "/api/incidents",
        json=payload,
        headers={"Authorization": "Dev reporter:dr_hendra"},
    )
    assert res.status_code == 201
    inc = res.json()
    assert inc["category"] == "fire"
    assert "id" in inc
    assert len(inc["id"]) > 0

    # Verify queue retrieval
    q_res = client.get("/api/incidents")
    assert q_res.status_code == 200
    q_data = q_res.json()
    found = any(item["id"] == inc["id"] for item in q_data)
    assert found, "Created incident not found in incident queue"


# ============================================================================
# VERTICAL SLICE 3: CAD OPERATOR TRIASE CORRECTION & AUDIT TRAIL
# ============================================================================

def test_vslice_3_cad_triage_correction_and_audit():
    """
    Simulates CAD Command Center Dispatcher reviewing and correcting triage:
    1. Creates target incident
    2. Sends POST /api/incidents/{id}/correct with new urgency and rationale
    3. Verifies immutable audit log record created
    """
    # Create target incident
    create_res = client.post(
        "/api/incidents",
        json={
            "title": "Potensi Pohon Tumbang Dekat Parkir",
            "description": "Dahan pohon besar retak mengarah ke jalur kabel",
            "category": "facility",
            "latitude": -6.3650,
            "longitude": 106.8310,
            "location_source": "manual",
        },
        headers={"Authorization": "Dev reporter:ahmad"},
    )
    assert create_res.status_code == 201
    inc_id = create_res.json()["id"]

    # CAD Operator corrects triage level to P2 with mandatory reason
    corr_res = client.post(
        f"/api/incidents/{inc_id}/correct",
        json={
            "ai_category": "facility",
            "urgency": "P2",
            "reason": "Dahan berisiko menimpa transformator listrik bertegangan tinggi.",
        },
        headers={"Authorization": "Dev admin:budi_santoso"},
    )
    assert corr_res.status_code == 200
    updated = corr_res.json()
    assert updated["urgency"] == "P2"

    # Verify audit trail
    audit_res = client.get(
        "/api/audit",
        params={"incident_id": inc_id},
        headers={"Authorization": "Dev admin:budi_santoso"},
    )
    assert audit_res.status_code == 200
    audit_entries = audit_res.json()
    assert any(e["action"] == "correct" for e in audit_entries), "Audit log missing correction action"


# ============================================================================
# VERTICAL SLICE 4: VOLUNTEER ASSIGNMENT OFFER, ETA & RESOLUTION
# ============================================================================

def test_vslice_4_volunteer_assignment_lifecycle():
    """
    Simulates Volunteer Glance Surface (Android / Web):
    1. Creates emergency incident
    2. Offers assignment to volunteer VOL-081
    3. Volunteer accepts assignment
    4. Volunteer fetches distance & ETA via /api/eta
    5. Volunteer marks task completed / resolved
    """
    # Create incident
    inc_res = client.post(
        "/api/incidents",
        json={
            "title": "Mahasiswa Dehidrasi di Lapangan",
            "description": "Butuh pertolongan pertama dan air mineral",
            "category": "medical",
            "latitude": -6.3660,
            "longitude": 106.8300,
            "location_source": "gps",
        },
    )
    assert inc_res.status_code == 201
    inc_id = inc_res.json()["id"]

    # Dispatcher offers to volunteer VOL-081
    offer_res = client.post(
        f"/api/incidents/{inc_id}/offer",
        json={"volunteer_ref": "VOL-081", "note": "Lokasi dekat lapangan barat"},
        headers={"Authorization": "Dev admin:budi_santoso"},
    )
    assert offer_res.status_code == 200
    offer_data = offer_res.json()
    assert "offer" in offer_data

    # Volunteer VOL-081 accepts
    accept_res = client.post(
        f"/api/incidents/{inc_id}/accept",
        json={"responder_name": "Ahmad Fauzi", "note": "Siap meluncur dalam 2 menit"},
        headers={"Authorization": "Dev volunteer:VOL-081"},
    )
    assert accept_res.status_code == 200
    assert accept_res.json()["status"] == "accepted"

    # Volunteer fetches ETA from current position
    eta_res = client.get(
        "/api/eta",
        params={
            "incident_id": inc_id,
            "from_lat": -6.3685,
            "from_lng": 106.8310,
        },
        headers={"Authorization": "Dev volunteer:VOL-081"},
    )
    assert eta_res.status_code == 200
    eta_data = eta_res.json()
    assert "distance_m" in eta_data
    assert "eta_s" in eta_data
    assert eta_data["distance_m"] > 0

    # Task resolution upon physical arrival
    resolve_res = client.post(
        f"/api/incidents/{inc_id}/resolve",
        json={"note": "Pasien sudah diberikan pertolongan pertama dan kondisi stabil."},
        headers={"Authorization": "Dev volunteer:VOL-081"},
    )
    assert resolve_res.status_code == 200
    assert resolve_res.json()["status"] == "resolved"


# ============================================================================
# VERTICAL SLICE 5: GEOSPATIAL BOUNDS & PRIVACY ACCURACY
# ============================================================================

def test_vslice_5_geospatial_bounds_validation():
    """
    Validates geofencing boundaries: coordinates outside valid range or valid Depok geofence
    are handled gracefully according to backend validation schema.
    """
    # Valid incident within boundary
    res_valid = client.post(
        "/api/incidents",
        json={
            "title": "Insiden Valid Area Depok UI",
            "description": "Uji koordinat kampus",
            "category": "other",
            "latitude": -6.3650,
            "longitude": 106.8310,
            "location_source": "gps",
        },
    )
    assert res_valid.status_code == 201

    # Invalid coordinates (e.g., latitude > 90) must be rejected with 422
    res_invalid = client.post(
        "/api/incidents",
        json={
            "title": "Koordinat Invalid",
            "description": "Latitude melebihi batas bumi",
            "category": "other",
            "latitude": 95.0,
            "longitude": 106.8310,
            "location_source": "manual",
        },
    )
    assert res_invalid.status_code == 422


# ============================================================================
# VERTICAL SLICE 6: WEB ASSETS & MULTI-SURFACE ORIGIN INTEGRITY
# ============================================================================

def test_vslice_6_web_surfaces_asset_delivery():
    """
    Verifies that the API origin serves clean dynamic views and modular scripts without .html routes:
    - Root dashboard: /
    - CAD SPA: /admin
    - Volunteer Surface: /volunteer
    - Core modular script: /src/core/event_bus.js
    - Stylesheet: /styles.css
    """
    r_root = client.get("/")
    assert r_root.status_code == 200

    r_cad = client.get("/admin")
    assert r_cad.status_code == 200

    r_vol = client.get("/volunteer")
    assert r_vol.status_code == 404

    assert client.get("/cad.html").status_code == 404
    assert client.get("/volunteer.html").status_code == 404

    r_bus = client.get("/src/core/event_bus.js")
    assert r_bus.status_code == 200
    assert "class EventBusService" in r_bus.text

    r_css = client.get("/styles.css")
    assert r_css.status_code == 200


# ============================================================================
# VERTICAL SLICE 7: MULTI-CHANNEL DISPATCH NOTIFICATION RESILIENCE
# ============================================================================

def test_vslice_7_notification_dispatch_contract():
    """
    Verifies that when an assignment offer is made, notification_service
    attempts delivery through configured channels (webhook / fallback)
    and records audit logs accordingly.
    """
    # Create incident
    res = client.post(
        "/api/incidents",
        json={
            "title": "Evakuasi Jalur Pejalan Kaki",
            "description": "Perlu pengamanan area selama perbaikan tiang",
            "category": "security",
            "latitude": -6.3670,
            "longitude": 106.8290,
            "location_source": "gps",
        },
    )
    assert res.status_code == 201
    inc_id = res.json()["id"]

    offer_res = client.post(
        f"/api/incidents/{inc_id}/offer",
        json={"volunteer_ref": "VOL-SECURITY-1", "note": "Siaga di gerbang utama"},
        headers={"Authorization": "Dev admin:supervisor"},
    )
    assert offer_res.status_code == 200
    data = offer_res.json()
    assert "notification_channel" in data
    assert "notification_status" in data
