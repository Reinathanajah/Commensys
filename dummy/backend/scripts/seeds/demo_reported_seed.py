"""Idempotent dev-only Reported Account seed helper (no hardcoded credentials)."""

from __future__ import annotations

import os
import secrets
from typing import Any

from backend.app import auth_service
from backend.app.auth.crypto import hash_password
from backend.app.config import get_settings
from backend.app.moderation import moderation_service

DEMO_REPORT_ID_1 = "WARI482910"
DEMO_REPORT_ID_2 = "DIWB806868"
_LEGACY_DEMO_IDS = ("RA-DEMO01WA", "RA-DEMO02WA")

_DEMO_TARGETS: tuple[dict[str, Any], ...] = (
    {
        "id": "usr_rep_target_riko",
        "username": "rikopratama",
        "display_name": "Riko Pratama",
        "email": "riko.pratama@commensys.local",
        "phone": "+6281200004411",
        "role": "reporter",
        "created_at": "2026-11-04T08:15:00+00:00",
    },
    {
        "id": "usr_rep_target_dina",
        "username": "dinalestari",
        "display_name": "Dina Lestari",
        "email": "dina.lestari@commensys.local",
        "phone": "+6281300005522",
        "role": "volunteer",
        "created_at": "2026-11-08T10:20:00+00:00",
    },
)


def _ensure_target_users(state_store: Any, *, seed_password: str | None = None) -> None:
    svc = auth_service.auth_service
    secret = (seed_password or os.environ.get("COMMENCYS_DEV_SEED_PASSWORD") or "").strip() or secrets.token_urlsafe(12)
    pw_hash = hash_password(secret)
    for spec in _DEMO_TARGETS:
        if svc.get_user(spec["id"]) is not None:
            continue
        user_row = {
            "id": spec["id"],
            "username": spec["username"],
            "display_name": spec["display_name"],
            "password_hash": pw_hash,
            "phone": spec["phone"],
            "email": spec["email"],
            "role": spec["role"],
            "verified": True,
            "bio": "Pengguna contoh moderasi sandbox Commensys.",
            "instagram": "",
            "avatar_data": None,
            "is_dummy": True,
            "protected": False,
            "initial_lat": -6.3625,
            "initial_lng": 106.8305,
            "created_at": spec["created_at"],
            "updated_at": spec["created_at"],
        }
        if hasattr(state_store, "upsert_user"):
            state_store.upsert_user(user_row)
    svc.bind_store(state_store)


def ensure_demo_reported_accounts(state_store: Any, *, seed_password: str | None = None) -> int:
    """Persist dev-only Reported Account fixtures & retire legacy RA-DEMO placeholders."""
    if get_settings().is_production_env:
        raise RuntimeError("Demo seeders are forbidden in production.")
    if (
        state_store is None
        or not hasattr(state_store, "load_reported_accounts")
        or not hasattr(state_store, "upsert_reported_account")
    ):
        return 0
    _ensure_target_users(state_store, seed_password=seed_password)
    rep_id = "usr_demo_showcase_stat"
    existing = {str(r.get("id") or ""): dict(r) for r in state_store.load_reported_accounts()}

    for legacy_id in _LEGACY_DEMO_IDS:
        old = existing.get(legacy_id)
        if old is not None and not old.get("dismissed_by_admin"):
            old["dismissed_by_admin"] = True
            state_store.upsert_reported_account(old)

    records = [
        {
            "id": DEMO_REPORT_ID_1,
            "target_user_id": "usr_rep_target_riko",
            "target_identifier": "rikopratama",
            "reporter_user_id": rep_id,
            "incident_id": "DM02STATWA",
            "reason": "Mengirimkan laporan berulang dengan titik koordinat tidak akurat di sekitar Simpang UI.",
            "status": "Proceed",
            "admin_response": "Sedang diverifikasi silang dengan telemetri GPS laporan DM02STATWA.",
            "reviewed_by": "system:demo_reported_seed",
            "reviewed_at": "2026-11-21T03:45:00+00:00",
            "created_at": "2026-11-20T09:15:00+00:00",
            "dismissed_by_admin": False,
            "dispatched_notifications": [
                {
                    "id": f"sys:report_resp:{DEMO_REPORT_ID_1}:reporter:demo1",
                    "report_id": DEMO_REPORT_ID_1,
                    "reason": "Mengirimkan laporan berulang dengan titik koordinat tidak akurat di sekitar Simpang UI.",
                    "admin_response": "Laporan Anda sedang kami tindaklanjuti bersama tim verifikasi lapangan.",
                    "recipient_role": "reporter",
                    "recipient_user_id": rep_id,
                    "sent_at": "2026-11-21T03:45:00+00:00",
                }
            ],
        },
        {
            "id": DEMO_REPORT_ID_2,
            "target_user_id": rep_id,
            "target_identifier": "demo.showcase.stat",
            "reporter_user_id": "usr_rep_target_dina",
            "incident_id": "DM03TRIAWA",
            "reason": "Menerima tugas relawan namun tidak merespons panggilan koordinasi lapangan selama lebih dari 20 menit.",
            "status": "Pending",
            "admin_response": "",
            "reviewed_by": None,
            "reviewed_at": None,
            "created_at": "2026-11-21T04:40:00+00:00",
            "dismissed_by_admin": False,
            "dispatched_notifications": [],
        },
    ]
    inserted = 0
    for rec in records:
        if rec["id"] not in existing:
            state_store.upsert_reported_account(rec)
            inserted += 1
    moderation_service.moderation_service.bind_store(state_store)
    return inserted
