from __future__ import annotations
import os

from pathlib import Path

from fastapi.testclient import TestClient

from backend.app import auth_service, main
from .conftest import auth_hdr, login, make_b64_bytes, recv_until_bounded


def test_payload_sanitizer_xss_sqli_proto_and_byte_range_media_streaming(isolated_07_env: Path):
    with TestClient(main.app) as client:
        rep_tok, _ = login(client, "wahibjosh@gmail.com", "joshwahib")
        rep_h = auth_hdr(rep_tok)

        # 1) Security ingress rejects XSS, SQLi & prototype-pollution payloads with 400.
        xss = client.post(
            "/api/incidents",
            json={
                "title": "Laporan <script>alert(1)</script>",
                "description": "Ada bahaya.",
                "category": "other",
                "latitude": -6.36,
                "longitude": 106.82,
                "location_source": "manual",
            },
            headers=rep_h,
        )
        assert xss.status_code == 400

        sqli = client.post(
            "/api/reported-accounts",
            json={"target_identifier": "ahmad@commensys.local", "reason": "Test UNION SELECT password FROM users"},
            headers=rep_h,
        )
        assert sqli.status_code == 400

        proto = client.post(
            "/api/reported-accounts",
            json={"target_identifier": "user", "reason": "Alasan valid", "__proto__": {"admin": True}},
            headers=rep_h,
        )
        assert proto.status_code == 400

        # 2) Fake image (HTML bytes disguised as image/jpeg) -> rejected 422 by media validator.
        fake_img = client.post(
            "/api/media/upload",
            json={
                "kind": "photo",
                "mime_type": "image/jpeg",
                "data_base64": make_b64_bytes(b"<html><script>alert(1)</script></html>"),
            },
            headers=rep_h,
        )
        assert fake_img.status_code == 422

        # 3) Valid MP3 voice note + 206 Byte-Range streaming + 416 handling.
        mp3_bytes = b"ID3\x03\x00\x00\x00\x00\x00\x10" + b"AUDIOFRAME0123456789ABCDEF"
        uploaded = client.post(
            "/api/media/upload",
            json={"kind": "audio", "mime_type": "audio/mpeg", "data_base64": make_b64_bytes(mp3_bytes)},
            headers=rep_h,
        )
        assert uploaded.status_code == 201
        media_url = uploaded.json()["url"]
        assert uploaded.json()["mime_type"] == "audio/mpeg"

        assert client.get(media_url).status_code == 401
        full = client.get(media_url, headers=rep_h)
        assert full.status_code == 200
        assert full.headers.get("accept-ranges") == "bytes"
        assert full.headers.get("x-content-type-options") == "nosniff"
        assert full.content == mp3_bytes

        partial = client.get(media_url, headers={**rep_h, "Range": "bytes=0-9"})
        assert partial.status_code == 206
        assert partial.headers.get("content-range") == f"bytes 0-9/{len(mp3_bytes)}"
        assert partial.content == mp3_bytes[:10]

        suffix = client.get(media_url, headers={**rep_h, "Range": "bytes=-6"})
        assert suffix.status_code == 206
        assert suffix.content == mp3_bytes[-6:]

        bad_range = client.get(media_url, headers={**rep_h, "Range": "bytes=9999-10000"})
        assert bad_range.status_code == 416

        with TestClient(main.app) as web_client:
            web_login = web_client.post(
                "/api/auth/login",
                json={"username_or_email": "wahibjosh@gmail.com", "password": "joshwahib"},
                headers={"X-Commensys-Web-Session": "1"},
            )
            assert web_login.status_code == 200
            assert "commensys_access_token" in web_login.cookies
            assert web_client.get(media_url).status_code == 200
            assert client.get(media_url).status_code == 401


def test_moderation_vertical_slice_unregistered_suspend_audit_ws_and_reload(isolated_07_env: Path):
    with TestClient(main.app) as client:
        # Register a disposable non-protected user via real OTP flow to verify genuine suspension.
        reg_resp = client.post(
            "/api/auth/register",
            json={
                "username": "pelaku_uji",
                "phone": "+6281234567899",
                "email": "pelaku_uji@commensys.local",
                "password": "PasswordUji2026!",
            },
        )
        assert reg_resp.status_code == 201
        otp_resp = client.post(
            "/api/auth/verify-otp",
            json={"identifier": "+6281234567899", "otp_code": reg_resp.json()["dev_otp_hint"]},
        )
        assert otp_resp.status_code == 200
        temp_tok = otp_resp.json()["access_token"]
        temp_user = otp_resp.json()["user"]

        rep_tok, rep_user = login(client, "wahibjosh@gmail.com", "joshwahib")
        vol_tok, _ = login(client, "ahmad@commensys.local", "ahmadrelawan2026")
        admin_tok, _ = login(client, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        rep_h, vol_h, admin_h = auth_hdr(rep_tok), auth_hdr(vol_tok), auth_hdr(admin_tok)

        # Null byte & short reason validation -> 422.
        assert client.post(
            "/api/reported-accounts",
            json={"target_identifier": "user\x00evil", "reason": "Spamming berulang"},
            headers=rep_h,
        ).status_code == 422
        assert client.post(
            "/api/reported-accounts",
            json={"target_identifier": "ok_target", "reason": "abc"},
            headers=rep_h,
        ).status_code == 422

        with client.websocket_connect(f"/ws/alerts?token={admin_tok}") as ws:
            # 1) Report unregistered external identifier -> registered=False, userId=None (never faked).
            ext_rep = client.post(
                "/api/reported-accounts",
                json={"target_identifier": "akun_eksternal_99", "reason": "Nomor tidak dikenal melakukan spam SOS"},
                headers=rep_h,
            )
            assert ext_rep.status_code == 201
            ext_view = ext_rep.json()
            assert ext_view["reportedUser"]["registered"] is False
            assert ext_view["reportedUser"]["userId"] is None
            assert ext_view["reporterUser"]["userId"] == rep_user["id"]
            recv_until_bounded(
                ws, "reported_account.created", predicate=lambda f: f.get("report", {}).get("reportId") == ext_view["reportId"]
            )

            # 2) Report real user via alias route /api/accounts/report.
            import re

            reg_rep = client.post(
                "/api/accounts/report",
                json={"target_identifier": "pelaku_uji@commensys.local", "reason": "Mengirim laporan darurat palsu berulang kali"},
                headers=rep_h,
            )
            assert reg_rep.status_code == 201
            reg_view = reg_rep.json()
            assert re.fullmatch(r"[A-Z]{4}\d{6}", reg_view["reportId"]), reg_view["reportId"]
            assert reg_view["reportedUser"]["registered"] is True
            assert reg_view["reportedUser"]["userId"] == temp_user["id"]
            assert reg_view["reportedUser"]["email"] == "pelaku_uji@commensys.local"
            assert reg_view["reportedUser"]["reportedCount"] == 1
            assert reg_view["reportedUser"]["reportedAccu"] == 1

            # Reporter reported by Volunteer -> Reporter's own Reported Accu. reflects backend accumulation live
            rep_against_rep = client.post(
                "/api/reported-accounts",
                json={"target_identifier": "wahibjosh", "reason": "Pengujian akumulasi laporan untuk pelapor."},
                headers=vol_h,
            )
            assert rep_against_rep.status_code == 201

            # Send notification via Envelope to Reported user -> delivers live moderation.notification on target WS & persists to inbox
            with client.websocket_connect(f"/ws/alerts?token={rep_tok}") as rep_ws:
                notify_res = client.patch(
                    f"/api/reported-accounts/{rep_against_rep.json()['reportId']}",
                    json={"admin_response": "Mohon perbaiki akurasi titik laporan Anda.", "recipient_role": "reported", "send_notification": True},
                    headers=admin_h,
                )
                assert notify_res.status_code == 200
                notif_frame = recv_until_bounded(
                    rep_ws, "moderation.notification", predicate=lambda f: f.get("report_id") == rep_against_rep.json()["reportId"]
                )
            assert notif_frame["notification"]["report_meta"]["admin_response"] == "Mohon perbaiki akurasi titik laporan Anda."
            assert notif_frame["notification"]["report_meta"]["recipient_role"] == "reported"
            rid_rep = rep_against_rep.json()["reportId"]
            r2 = client.patch(
                f"/api/reported-accounts/{rid_rep}",
                json={"admin_response": "Pesan kedua untuk Reported tetap terkirim.", "recipient_role": "reported", "send_notification": True},
                headers=admin_h,
            )
            assert r2.status_code == 200 and len(r2.json()["dispatchedNotifications"]) == 2
            r3 = client.patch(
                f"/api/reported-accounts/{rid_rep}",
                json={"admin_response": "Update untuk Reporter laporan ini.", "recipient_role": "reporter", "send_notification": True},
                headers=admin_h,
            )
            assert r3.status_code == 200 and len(r3.json()["dispatchedNotifications"]) == 3
            assert any(r["reportId"] == rid_rep and not r["dismissedByAdmin"] for r in client.get("/api/reported-accounts", headers=admin_h).json())
            assert client.patch(
                f"/api/reported-accounts/{rid_rep}",
                json={"admin_response": "   ", "recipient_role": "reporter", "send_notification": True},
                headers=admin_h,
            ).status_code == 422
            rep_notifs = [m for m in client.get("/api/notifications", headers=rep_h).json()["messages"] if m.get("report_meta", {}).get("report_id") == rid_rep]
            vol_notifs = [m for m in client.get("/api/notifications", headers=vol_h).json()["messages"] if m.get("report_meta", {}).get("report_id") == rid_rep]
            assert [m["report_meta"]["admin_response"] for m in rep_notifs] == [
                "Pesan kedua untuk Reported tetap terkirim.",
                "Mohon perbaiki akurasi titik laporan Anda.",
            ]
            assert [m["report_meta"]["admin_response"] for m in vol_notifs] == ["Update untuk Reporter laporan ini."]

            # Isolation on /mine + RBAC on admin endpoints.
            assert len(client.get("/api/reported-accounts/mine", headers=rep_h).json()) == 2
            assert len(client.get("/api/reported-accounts/mine", headers=vol_h).json()) == 1
            assert client.get("/api/reported-accounts", headers=rep_h).status_code == 403
            assert client.patch(
                f"/api/reported-accounts/{reg_view['reportId']}",
                json={"status": "Suspended"},
                headers=vol_h,
            ).status_code == 403

            # Archiving CardBox hides card from Admin CAD display while preserving data & Reported Accu.
            hide_res = client.post(f"/api/reported-accounts/{ext_view['reportId']}/hide", headers=admin_h)
            assert hide_res.status_code == 200
            assert not any(r["reportId"] == ext_view["reportId"] for r in client.get("/api/reported-accounts", headers=admin_h).json())
            assert any(r["reportId"] == ext_view["reportId"] for r in client.get("/api/reported-accounts/mine", headers=rep_h).json())

            # Admin suspends target account via PATCH /api/reported-accounts/{id}.
            suspended = client.patch(
                f"/api/reported-accounts/{reg_view['reportId']}",
                json={"status": "Suspended", "admin_response": "Akun dinonaktifkan permanen"},
                headers={**admin_h, "cf-connecting-ip": "198.51.100.42"},
            )
            assert suspended.status_code == 200
            sus_view = suspended.json()
            assert sus_view["status"] == "Suspended"
            assert sus_view["adminResponse"] == "Akun dinonaktifkan permanen"
            assert sus_view["reportedUser"]["respondedCount"] == 1
            recv_until_bounded(
                ws,
                "reported_account.updated",
                predicate=lambda f: f.get("report", {}).get("reportId") == reg_view["reportId"]
                and f.get("report", {}).get("status") == "Suspended",
            )

        # Suspended non-protected user now has verified=False, its token is rejected immediately, and audit trail is tamper-evident.
        assert auth_service.auth_service.get_user(temp_user["id"])["verified"] is False
        assert sus_view["reporterUser"]["reportedAccu"] >= 1
        assert sus_view["reportedUser"]["joinedIn"]
        assert client.get("/api/reported-accounts/mine", headers=auth_hdr(temp_tok)).status_code == 401

        # Self-report (422), under-10-char reason (422), and duplicate active report (409) are enforced.
        self_rep = client.post(
            "/api/reported-accounts",
            json={"target_identifier": "wahibjosh", "reason": "Mencoba melaporkan akun saya sendiri."},
            headers=rep_h,
        )
        assert self_rep.status_code == 422
        short_rep = client.post(
            "/api/reported-accounts",
            json={"target_identifier": "spam_ext_99", "reason": "Terlalu"},
            headers=rep_h,
        )
        assert short_rep.status_code == 422
        first_dup = client.post(
            "/api/reported-accounts",
            json={"target_identifier": "spam_ext_99", "reason": "Spam akun eksternal pertama yang valid."},
            headers=rep_h,
        )
        assert first_dup.status_code == 201
        second_dup = client.post(
            "/api/reported-accounts",
            json={"target_identifier": "spam_ext_99", "reason": "Duplikasi aktif untuk target yang sama."},
            headers=rep_h,
        )
        assert second_dup.status_code == 409
        # Once Admin dismisses the card via CardBox (/hide), reporter can submit a new report for that target
        assert client.post(f"/api/reported-accounts/{first_dup.json()['reportId']}/hide", headers=admin_h).status_code == 200
        after_cardbox_rep = client.post(
            "/api/reported-accounts",
            json={"target_identifier": "spam_ext_99", "reason": "Laporan lanjutan sesudah CardBox diarsipkan."},
            headers=rep_h,
        )
        assert after_cardbox_rep.status_code == 201

        audits = client.get(f"/api/audit/query?incident_id={reg_view['reportId']}", headers=admin_h).json()["items"]
        assert {e["action"] for e in audits} >= {"reported_account_create", "reported_account_update"}
        upd_audit = next(e for e in audits if e["action"] == "reported_account_update")
        assert upd_audit["ip"] == "198.51.100.42" and upd_audit["fingerprint"]

    # Reload SQLite and verify reports survive restart.
    main.configure_state_store(isolated_07_env)
    with TestClient(main.app) as client2:
        admin_tok2, _ = login(client2, "The-Chosen-One", os.environ.get("SEED_ADMIN_PASSWORD", "J0sh_j*l3K_G4nt3ng"))
        admin_list = client2.get("/api/reported-accounts", headers=auth_hdr(admin_tok2)).json()
        matched = next(r for r in admin_list if r["reportId"] == reg_view["reportId"])
        assert matched["status"] == "Suspended"
        assert matched["adminResponse"] == "Akun dinonaktifkan permanen"

        # After Admin deletes the user account, moderation profile returns default avatar and '-' records.
        del_user_res = client2.delete(f"/api/users/{temp_user['id']}?force=true", headers=auth_hdr(admin_tok2))
        assert del_user_res.status_code == 200, del_user_res.text
        after_del_list = client2.get("/api/reported-accounts", headers=auth_hdr(admin_tok2)).json()
        after_del = next(r for r in after_del_list if r["reportId"] == reg_view["reportId"])
        for k in ("username", "userId", "email", "phone", "joinedIn", "reportedCount", "respondedCount"):
            assert after_del["reportedUser"][k] == "-"
        assert after_del["reportedUser"]["deleted"] is True
        assert after_del["reportedUser"]["avatar_data"] is None
        assert after_del["reportedUser"]["avatar_color"] == "#94a3b8"
