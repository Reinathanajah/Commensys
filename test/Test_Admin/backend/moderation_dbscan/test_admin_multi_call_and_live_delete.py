"""Backend contract tests for unlimited concurrent admin calls, per-call signal clear, and live delete eviction."""

from __future__ import annotations

from typing import Any

from fastapi.testclient import TestClient

from backend.app import auth_service, main
from backend.app.calls.signal_locks import clear_call_signals, enqueue_call_signal, get_call_lock, pop_call_signals


def _create_user(client: TestClient, *, username: str, display_name: str, email: str, phone: str) -> dict[str, Any]:
    created = auth_service.auth_service.create_managed_user(
        username=username,
        password="Password123!",
        display_name=display_name,
        email=email,
        phone=phone,
        role="reporter",
        is_dummy=False,
    )
    login = client.post("/api/auth/login", json={"username_or_email": username, "password": "Password123!"})
    assert login.status_code == 200, login.text
    return {"user": created, "headers": {"Authorization": f"Bearer {login.json()['access_token']}"}}


def test_admin_can_call_unlimited_concurrent_users_and_preserve_per_call_signals(tmp_path) -> None:
    main.configure_state_store(tmp_path / "admin-multi-call.sqlite3")
    client = TestClient(main.app)

    admin = auth_service.auth_service.create_managed_user(
        username="admin_multiline",
        password="AdminPassword123!",
        display_name="Admin MultiLine",
        role="admin",
        is_dummy=False,
    )
    admin_login = client.post(
        "/api/auth/login",
        json={"username_or_email": admin["username"], "password": "AdminPassword123!"},
    )
    assert admin_login.status_code == 200, admin_login.text
    admin_headers = {"Authorization": f"Bearer {admin_login.json()['access_token']}"}

    users = [
        _create_user(
            client,
            username=f"peer_{i}",
            display_name=f"Peer {i}",
            email=f"peer{i}@commensys.test",
            phone=f"+628123456790{i}",
        )
        for i in range(1, 5)
    ]

    for idx, entry in enumerate(users, start=1):
        uid = entry["user"]["id"]
        media_type = "video" if idx % 2 == 0 else "voice"
        resp = client.post(
            f"/api/incidents/SYSTEM-DIRECTORY/calls/{uid}/signal",
            headers=admin_headers,
            json={
                "signal_type": "offer",
                "call_id": f"call_adm_{idx}",
                "nonce": f"nonce_adm_{idx}",
                "media_type": media_type,
                "payload": {"sdp": {"type": "offer", "sdp": "v=0"}},
            },
        )
        assert resp.status_code == 200, resp.text
        assert resp.json()["delivered"] is True

    assert get_call_lock(main.app.state.runtime, admin["id"]) is None
    for idx, entry in enumerate(users, start=1):
        lock = get_call_lock(main.app.state.runtime, entry["user"]["id"])
        assert lock is not None
        assert lock["call_id"] == f"call_adm_{idx}"

    # Per-call clear must only drop packets for the specified call_id, keeping other active calls' signals intact.
    rt = main.app.state.runtime
    enqueue_call_signal(
        rt,
        admin["id"],
        {"call_id": "call_adm_1", "signal_type": "answer", "from_user_id": users[0]["user"]["id"], "created_at_ms": 10},
    )
    enqueue_call_signal(
        rt,
        admin["id"],
        {"call_id": "call_adm_2", "signal_type": "answer", "from_user_id": users[1]["user"]["id"], "created_at_ms": 20},
    )
    clear_call_signals(rt, admin["id"], call_id="call_adm_1")
    remaining = pop_call_signals(rt, admin["id"], after_ms=0)
    assert [pkt["call_id"] for pkt in remaining] == ["call_adm_2"]


def test_admin_delete_user_broadcasts_live_account_deleted_and_clears_active_call(tmp_path) -> None:
    main.configure_state_store(tmp_path / "admin-live-delete.sqlite3")
    client = TestClient(main.app)

    admin = auth_service.auth_service.create_managed_user(
        username="admin_deleter",
        password="AdminPassword123!",
        display_name="Admin Deleter",
        role="admin",
        is_dummy=False,
    )
    admin_login = client.post(
        "/api/auth/login",
        json={"username_or_email": admin["username"], "password": "AdminPassword123!"},
    )
    assert admin_login.status_code == 200, admin_login.text
    admin_headers = {"Authorization": f"Bearer {admin_login.json()['access_token']}"}

    victim = _create_user(
        client,
        username="live_victim",
        display_name="Live Victim",
        email="victim@commensys.test",
        phone="+6281234567999",
    )
    victim_id = victim["user"]["id"]

    offer = client.post(
        f"/api/incidents/SYSTEM-DIRECTORY/calls/{victim_id}/signal",
        headers=admin_headers,
        json={
            "signal_type": "offer",
            "call_id": "call_victim_live",
            "nonce": "nonce_victim_1",
            "media_type": "voice",
            "payload": {"sdp": {"type": "offer", "sdp": "v=0"}},
        },
    )
    assert offer.status_code == 200, offer.text

    captured_frames: list[dict[str, Any]] = []
    bc = main.app.state.runtime.broadcaster
    orig_send = bc.send

    async def _capture_send(frame: dict[str, Any], *, _from_remote: bool = False) -> int:
        captured_frames.append(dict(frame))
        return await orig_send(frame, _from_remote=_from_remote)

    bc.send = _capture_send  # type: ignore[method-assign]
    try:
        deleted = client.delete(f"/api/users/{victim_id}?force=true", headers=admin_headers)
        assert deleted.status_code == 200, deleted.text
    finally:
        bc.send = orig_send  # type: ignore[method-assign]

    assert get_call_lock(main.app.state.runtime, victim_id) is None
    assert any(f.get("type") == "account.deleted" and f.get("target_user_id") == victim_id for f in captured_frames), (
        captured_frames
    )
    assert any(
        f.get("type") == "call.signal"
        and f.get("target_user_id") == admin["id"]
        and (f.get("packet") or {}).get("signal_type") == "hangup"
        and (f.get("packet") or {}).get("call_id") == "call_victim_live"
        for f in captured_frames
    ), captured_frames
    assert any(
        f.get("type") == "admin.users_updated" and f.get("action") == "user_deleted" and f.get("user_id") == victim_id
        for f in captured_frames
    ), captured_frames
