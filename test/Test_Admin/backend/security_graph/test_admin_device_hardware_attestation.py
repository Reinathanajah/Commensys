"""Security, anti-spoofing, anti-replay, CRUD audit injection, & reload tests for AD<hex> devices."""

from __future__ import annotations

import base64
from pathlib import Path
import time
from uuid import uuid4

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from fastapi.testclient import TestClient
import pytest

from backend.app import audit as audit_service, main
from test.Test_Auth_Profile.backend.profile_directory.conftest import (
    auth_headers,
    login_as,
    register_and_verify_user,
)


def _b64url(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")


def _gen_device_creds() -> tuple[str, Ed25519PrivateKey, str]:
    priv = Ed25519PrivateKey.generate()
    spki_der = priv.public_key().public_bytes(Encoding.DER, PublicFormat.SubjectPublicKeyInfo)
    device_id = f"AD{uuid4().hex[:10].upper()}"
    return device_id, priv, _b64url(spki_der)


def _sign_headers(
    device_id: str, priv: Ed25519PrivateKey, method: str, path_query: str, *, ts_ms: int | None = None, nonce: str | None = None,
) -> dict[str, str]:
    ts_str = str(int(ts_ms if ts_ms is not None else time.time() * 1000))
    nonce_str = nonce or uuid4().hex
    msg = f"COMMENSYS-DEV-V1\n{method.upper()}\n{path_query}\n{ts_str}\n{nonce_str}\n{device_id}"
    sig = _b64url(priv.sign(msg.encode("utf-8")))
    return {
        "X-Admin-Device-Id": device_id,
        "X-Admin-Device-Ts": ts_str,
        "X-Admin-Device-Nonce": nonce_str,
        "X-Admin-Device-Sig": sig,
    }


def test_admin_device_ed25519_attestation_pinning_anti_replay_and_audit_sync(
    tmp_path: Path, client: TestClient,
) -> None:
    db_path = tmp_path / "admin_devices.sqlite3"
    main.configure_state_store(db_path)

    rep = register_and_verify_user(
        client, username="rep_dev_1", phone="+628131110001", email="repdev1@commensys.local", password="PassDev1!",
    )
    rep_h = auth_headers(rep["access_token"])
    adm_login = login_as(client, "admin")
    adm_tok = adm_login["access_token"]
    adm_h = auth_headers(adm_tok)

    device_id, priv, spki = _gen_device_creds()

    # Reporter must be forbidden from registering an admin CLI device
    assert client.post(
        "/api/admin/devices/register",
        headers=rep_h,
        json={"device_id": device_id, "public_key_spki": spki, "platform": "win32", "arch": "x64"},
    ).status_code == 403

    # Invalid device ID prefix rejected
    assert client.post(
        "/api/admin/devices/register",
        headers=adm_h,
        json={"device_id": "DESKTOP-RAWNAME", "public_key_spki": spki},
    ).status_code == 422

    # Admin registers genuine device identity
    reg_res = client.post(
        "/api/admin/devices/register",
        headers=adm_h,
        json={"device_id": device_id, "public_key_spki": spki, "platform": "win32", "arch": "x64"},
    )
    assert reg_res.status_code == 200, reg_res.text
    assert reg_res.json()["device_id"] == device_id

    # Key-pinning blocks an attacker trying to hijack the same AD<hex> with a different Ed25519 key
    _, attacker_priv, attacker_spki = _gen_device_creds()
    assert client.post(
        "/api/admin/devices/register",
        headers=adm_h,
        json={"device_id": device_id, "public_key_spki": attacker_spki},
    ).status_code == 409

    # Reporter creating an incident must NEVER inherit an admin device_id
    inc_res = client.post(
        "/api/incidents",
        headers=rep_h,
        json={
            "title": "Tiang Listrik Miring", "description": "Butuh pengecekan segera.", "category": "facility",
            "latitude": -6.364, "longitude": 106.828, "location_source": "gps", "severity": "medium", "reporter_name": "rep_dev_1",
        },
    )
    assert inc_res.status_code == 201, inc_res.text
    tid = inc_res.json()["id"]
    rep_audits = client.get(f"/api/audit?incident_id={tid}", headers=adm_h).json()
    assert all("device_id" not in row for row in rep_audits)

    # Spoofed/missing signature or tampered key rejected 403
    bad_sig = _sign_headers(device_id, attacker_priv, "POST", f"/api/incidents/{tid}/correct")
    assert client.post(
        f"/api/incidents/{tid}/correct", headers={**adm_h, **bad_sig}, json={"urgency": "P1", "reason": "Test"},
    ).status_code == 403
    assert client.post(
        f"/api/incidents/{tid}/correct", headers={**adm_h, "X-Admin-Device-Id": device_id}, json={"urgency": "P1"},
    ).status_code == 403

    # Stale timestamp (>120s) rejected 403
    stale_hdrs = _sign_headers(device_id, priv, "POST", f"/api/incidents/{tid}/correct", ts_ms=int((time.time() - 300) * 1000))
    assert client.post(
        f"/api/incidents/{tid}/correct", headers={**adm_h, **stale_hdrs}, json={"urgency": "P1"},
    ).status_code == 403

    # Valid signed CRUD mutation stamps AD<hex> on incident audit_log
    good_hdrs = _sign_headers(device_id, priv, "POST", f"/api/incidents/{tid}/correct")
    ok_corr = client.post(
        f"/api/incidents/{tid}/correct",
        headers={**adm_h, **good_hdrs},
        json={"urgency": "P1", "reason": "Verified Admin CLI action"},
    )
    assert ok_corr.status_code == 200, ok_corr.text

    # Replaying the exact same nonce & signature is blocked 403
    assert client.post(
        f"/api/incidents/{tid}/correct",
        headers={**adm_h, **good_hdrs},
        json={"urgency": "P2", "reason": "Replay attack"},
    ).status_code == 403

    # Also record Call, Status Adjust, and Purge Event with persistent forensic attributes
    call_hdrs = _sign_headers(device_id, priv, "POST", f"/api/incidents/{tid}/contact-access")
    assert client.post(
        f"/api/incidents/{tid}/contact-access", headers={**adm_h, **call_hdrs}, json={"intent": "call"},
    ).status_code == 200
    st_hdrs = _sign_headers(device_id, priv, "POST", f"/api/incidents/{tid}/status")
    assert client.post(
        f"/api/incidents/{tid}/status", headers={**adm_h, **st_hdrs}, json={"status": "resolved", "reason": "Ditangani"},
    ).status_code == 200
    purge_hdrs = _sign_headers(device_id, priv, "DELETE", f"/api/incidents/{tid}")
    assert client.delete(f"/api/incidents/{tid}", headers={**adm_h, **purge_hdrs}).status_code == 200

    # Signed user deletion stamps AD<hex> on security_audit_log too with full name & untruncated email
    del_target = register_and_verify_user(
        client, username="rep_del_dev", phone="+628131110099", email="repdel.forensic@commensys.local", password="PassDev2!",
    )
    del_path = f"/api/users/{del_target['user']['id']}?force=true"
    del_hdrs = _sign_headers(device_id, priv, "DELETE", del_path)
    assert client.delete(del_path, headers={**adm_h, **del_hdrs}).status_code == 200

    # Reload SQLite store & verify device_id, hash chain, and persistent forensic detail survive purge/delete
    main.configure_state_store(db_path)
    assert audit_service.verify_security_chain() is True
    q_items = client.get(f"/api/audit/query?q={device_id}", headers=adm_h).json()["items"]
    assert any(item.get("device_id") == device_id and item.get("action") == "correct" and item.get("detail", {}).get("event_title") == "Tiang Listrik Miring" for item in q_items)
    assert any(item.get("device_id") == device_id and item.get("action") == "admin_call_user" and item.get("detail", {}).get("target_display_name") for item in q_items)
    assert any(item.get("device_id") == device_id and item.get("action") == "status_adjust" and item.get("detail", {}).get("status") == "resolved" and item.get("detail", {}).get("reporter_name") for item in q_items)
    assert any(item.get("device_id") == device_id and item.get("action") == "admin_purge" and item.get("detail", {}).get("event_title") == "Tiang Listrik Miring" for item in q_items)
    del_ev = next(item for item in q_items if item.get("device_id") == device_id and item.get("action") == "managed_user_deleted")
    assert del_ev["detail"]["target_display_name"] == "rep_del_dev"
    assert del_ev["detail"]["target_email"] == "repdel.forensic@commensys.local"

    csv_export = client.get(f"/api/audit/export?fmt=csv&q={device_id}&filename=Log_Commensys_21_November_2026", headers=adm_h)
    assert csv_export.status_code == 200 and device_id in csv_export.text
    assert 'filename="Log_Commensys_21_November_2026.csv"' in csv_export.headers.get("content-disposition", "")

    from dummy.backend.scripts.seeds.demo_reported_seed import ensure_demo_reported_accounts
    assert ensure_demo_reported_accounts(main._state_store, seed_password="DevModerationSeed!23") == 2
    seeded_reports = client.get("/api/reported-accounts", headers=adm_h).json()
    assert {r["reportId"] for r in seeded_reports} >= {"WARI482910", "DIWB806868"}

    # Revoking device via JIT blocks subsequent signed requests from that device
    jit = client.post(
        "/api/auth/jit", headers=adm_h, json={"password": adm_login.get("password") or "J0sh_j*l3K_G4nt3ng"},
    )
    if jit.status_code == 200:
        jit_tok = jit.json()["jit_token"]
        assert client.post(f"/api/admin/devices/{device_id}/revoke", headers={**adm_h, "X-JIT-Token": jit_tok}).status_code == 200
        revoked_hdrs = _sign_headers(device_id, priv, "POST", f"/api/incidents/{tid}/status")
        assert client.post(
            f"/api/incidents/{tid}/status", headers={**adm_h, **revoked_hdrs}, json={"status": "broadcast"},
        ).status_code == 403
