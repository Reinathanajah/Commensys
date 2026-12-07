"""Tests for verify-current password reset convergence, confirmed self-delete (7-day), and permanent admin-delete email bans."""

from __future__ import annotations

import time

from fastapi.testclient import TestClient
import pytest

from backend.app import auth_service, main
from backend.app.auth import email_mailer
from backend.app.auth.accounts.deletion_cooldown import (
    DELETED_EMAIL_COOLDOWN_SECONDS,
    PERMANENT_BAN_SENTINEL,
    SELF_DELETE_COOLDOWN_SECONDS,
    email_cooldown_digest,
)
from .conftest import auth_headers, login_as, register_and_verify_user


def test_verify_current_password_converges_into_reset_form(client: TestClient) -> None:
    """POST /api/auth/password/verify-current validates current password and issues reset token for /reset."""
    sess = register_and_verify_user(
        client,
        username="curflow09",
        phone="+6281771122334",
        email="curflow09@commensys.local",
        password="OldStrong#99",
    )
    old_hdrs = auth_headers(sess["access_token"])

    bad = client.post("/api/auth/password/verify-current", headers=old_hdrs, json={"current_password": "Wrong#99"})
    assert bad.status_code == 401

    ok = client.post("/api/auth/password/verify-current", headers=old_hdrs, json={"current_password": "OldStrong#99"})
    assert ok.status_code == 200, ok.text
    reset_token = ok.json()["reset_token"]
    assert reset_token

    done = client.post(
        "/api/auth/password/reset",
        json={"token": reset_token, "new_password": "NewStrong#99"},
    )
    assert done.status_code == 200, done.text
    assert client.get("/api/auth/me", headers=old_hdrs).status_code == 401
    rel_login = client.post(
        "/api/auth/login",
        json={"username_or_email": "curflow09", "password": "NewStrong#99"},
    )
    assert rel_login.status_code == 200, rel_login.text
    assert rel_login.json()["user"]["username"] == "curflow09"


def test_confirmed_self_delete_enforces_7day_email_cooldown_across_reload(
    client: TestClient,
    isolated_09_env: object,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    """Confirmed self-delete enforces guards, blocks email registration for 7 days generically, and clears after TTL."""
    assert DELETED_EMAIL_COOLDOWN_SECONDS == 7 * 86400

    # Last admin and canonical accounts remain protected even with confirmed=True.
    admin = login_as(client, "admin")
    assert client.request("DELETE", "/api/auth/me", headers=auth_headers(admin["access_token"]), json={"confirmed": True}).status_code == 400
    reporter = login_as(client, "reporter")
    assert client.request("DELETE", "/api/auth/me", headers=auth_headers(reporter["access_token"]), json={"confirmed": True}).status_code == 403

    temp = register_and_verify_user(
        client,
        username="cooldown09",
        phone="+6281772233445",
        email="CoolDown09@commensys.local",
        password="CoolDown#99",
    )
    del_resp = client.request(
        "DELETE",
        "/api/auth/me",
        headers=auth_headers(temp["access_token"]),
        json={"confirmed": True},
    )
    assert del_resp.status_code == 200, del_resp.text
    assert del_resp.json()["status"] == "account_deleted"
    self_mail = email_mailer.get_email_outbox()[-1]
    assert self_mail["purpose"] == "account_deleted_self"
    assert "<strong>atas permintaan Anda sendiri</strong>" in self_mail["html"]
    assert 'style="color:#B42318;"' in self_mail["html"] and "7 hari" in self_mail["html"]
    assert 'src="cid:commensys-logo"' in self_mail["html"]
    assert "<div" not in self_mail["html"].lower()

    # Re-registering immediately returns generic 400 error without exposing cooldown reason.
    blocked = client.post(
        "/api/auth/register",
        json={
            "username": "cooldown09_new",
            "phone": "+6281772233446",
            "email": "cooldown09@commensys.local",
            "password": "CoolDown#100",
        },
    )
    assert blocked.status_code == 400
    detail_lower = blocked.json()["detail"].lower()
    assert "7 hari" not in detail_lower and "3 hari" not in detail_lower and "cooldown" not in detail_lower and "hapus" not in detail_lower

    # Reloading SQLite store still preserves the persisted 7-day cooldown.
    assert SELF_DELETE_COOLDOWN_SECONDS == 7 * 86400
    assert PERMANENT_BAN_SENTINEL < 0
    main.configure_state_store(isolated_09_env)
    blocked_after_reload = client.post(
        "/api/auth/register",
        json={
            "username": "cooldown09_new",
            "phone": "+6281772233446",
            "email": "cooldown09@commensys.local",
            "password": "CoolDown#100",
        },
    )
    assert blocked_after_reload.status_code == 400

    # Advancing time past 7 days clears both cooldown checks and allows registration again.
    future = time.time() + DELETED_EMAIL_COOLDOWN_SECONDS + 5
    digest = email_cooldown_digest("cooldown09@commensys.local")
    assert auth_service.auth_service._deleted_email_cooldowns[digest] > time.time()
    monkeypatch.setattr("backend.app.auth.accounts.deletion_cooldown.time.time", lambda: future)
    unblocked = client.post(
        "/api/auth/register",
        json={
            "username": "cooldown09_new",
            "phone": "+6281772233446",
            "email": "cooldown09@commensys.local",
            "password": "CoolDown#100",
        },
    )
    assert unblocked.status_code == 201, unblocked.text


def test_admin_delete_enforces_permanent_email_ban_and_notifies_across_reload(
    client: TestClient, isolated_09_env: Path, monkeypatch: pytest.MonkeyPatch,
) -> None:
    target = register_and_verify_user(
        client,
        username="adminbanperm",
        phone="+6281772299001",
        email="adminbanperm@commensys.local",
        password="BanPass#300",
    )
    adm_h = auth_headers(login_as(client, "admin")["access_token"])
    base_ts = time.time()
    monkeypatch.setattr("backend.app.auth.accounts.deletion_cooldown.time.time", lambda: base_ts)
    res = client.delete(f"/api/users/{target['user']['id']}?force=true", headers=adm_h)
    assert res.status_code == 200, res.text

    admin_mail = email_mailer.get_email_outbox()[-1]
    assert admin_mail["purpose"] == "account_deleted_admin"
    assert "<strong>oleh Administrator Commensys</strong>" in admin_mail["html"]
    assert 'style="color:#B42318;"' in admin_mail["html"] and "selamanya" in admin_mail["html"].lower()
    assert 'src="cid:commensys-logo"' in admin_mail["html"]
    assert "<div" not in admin_mail["html"].lower()

    # Reload store & advance 100 years -> permanent admin ban STILL blocks re-registration.
    main.configure_state_store(isolated_09_env)
    monkeypatch.setattr("backend.app.auth.accounts.deletion_cooldown.time.time", lambda: base_ts + 100 * 365 * 86400)
    still_banned = client.post(
        "/api/auth/register",
        json={"username": "adminbanperm_retry", "phone": "+6281772299002", "email": "adminbanperm@commensys.local", "password": "BanPass#301"},
    )
    assert still_banned.status_code == 400
