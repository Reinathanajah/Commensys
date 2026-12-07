"""Idempotent dev-only persisted showcase events (isolated dummy reporters per active broadcast)."""

from __future__ import annotations

from datetime import datetime, timedelta, UTC
import os
import secrets
from typing import Any

from backend.app.auth.crypto import hash_password
from backend.app.config import get_settings
from backend.app.incident_workflow import STATUS_BROADCAST, STATUS_CANCELLED, audit_entry, base_ticket
from backend.app.matching.chatbox.admin_events import record_admin_notification_event

DEMO_PURGE_ID = "DM01PURGWA"
DEMO_STATUS_ID = "DM02STATWA"
DEMO_TRIASE_ID = "DM03TRIAWA"
_SHOWCASE_REPORTERS: tuple[tuple[str, str, str], ...] = (
    ("usr_demo_showcase_purge", "demo.showcase.purge", "Pelapor Showcase 1"),
    ("usr_demo_showcase_stat", "demo.showcase.stat", "Pelapor Showcase 2"),
    ("usr_demo_showcase_tria", "demo.showcase.tria", "Pelapor Showcase 3"),
)


def _ensure_showcase_users(state_store: Any, now_iso: str, pw_hash: str) -> None:
    if not hasattr(state_store, "upsert_user"):
        return
    for uid, uname, dname in _SHOWCASE_REPORTERS:
        state_store.upsert_user(
            {
                "id": uid,
                "username": uname,
                "display_name": dname,
                "password_hash": pw_hash,
                "phone": None,
                "email": f"{uname}@commensys.local",
                "role": "reporter",
                "verified": True,
                "bio": "Akun contoh showcase widget dev.",
                "instagram": "",
                "avatar_data": None,
                "is_dummy": True,
                "protected": False,
                "initial_lat": None,
                "initial_lng": None,
                "created_at": now_iso,
                "updated_at": now_iso,
            }
        )


def _make_ticket(
    *,
    ticket_id: str,
    title: str,
    desc: str,
    category: str,
    severity: str,
    urgency: str,
    lat: float,
    lng: float,
    loc_name: str,
    reporter_id: str,
    reporter_name: str,
    created_at: datetime,
) -> dict[str, Any]:
    t_created, t_bcast = created_at.isoformat(), (created_at + timedelta(seconds=8)).isoformat()
    ticket = base_ticket(
        ticket_id=ticket_id,
        title=title,
        description=desc,
        category=category,
        severity=severity,
        latitude=lat,
        longitude=lng,
        accuracy_m=10.0,
        location_source="gps",
        reporter_name=reporter_name,
        reporter_ref=reporter_id,
        reporter_verified=True,
        location_name=loc_name,
        urgency=urgency,
        urgency_source="reporter",
    )
    ticket.update(
        {
            "status": STATUS_BROADCAST,
            "created_at": t_created,
            "triage_status": "completed",
            "ai_category": category,
            "ai_confidence": 0.88,
            "ai_suggested_urgency": urgency,
            "ai_rationale": f"Analisis awal untuk laporan {title}.",
            "stage_timestamps": {"acknowledged": t_created, "broadcast": t_bcast, "triaged": t_bcast},
            "pipeline_stages": [
                {"stage": "acknowledged", "timestamp": t_created, "completed": True, "actor": reporter_id},
                {"stage": "broadcast", "timestamp": t_bcast, "completed": True, "actor": "system:broadcast"},
                {"stage": "triaged", "timestamp": t_bcast, "completed": True, "actor": "system:triage"},
            ],
        }
    )
    return ticket


def ensure_demo_widget_showcase_events(
    state_store: Any,
    *,
    now_utc: datetime | None = None,
    reporter_id: str | None = None,
    seed_password: str | None = None,
) -> int:
    """Persist 3 showcase events in non-production stores while keeping Rule C strictly intact."""
    if get_settings().is_production_env:
        raise RuntimeError("Demo seeders are forbidden in production.")
    if state_store is None:
        return 0
    base_now = now_utc or datetime.now(UTC)
    secret = (seed_password or os.environ.get("COMMENCYS_DEV_SEED_PASSWORD") or "").strip() or secrets.token_urlsafe(12)
    if not reporter_id:
        _ensure_showcase_users(state_store, base_now.isoformat(), hash_password(secret))

    existing, _, _ = state_store.load()
    to_commit: list[dict[str, Any]] = []

    if DEMO_PURGE_ID not in existing:
        rid, rname = (
            (reporter_id, "Pelapor Showcase") if reporter_id else (_SHOWCASE_REPORTERS[0][0], _SHOWCASE_REPORTERS[0][2])
        )
        purged_at = (base_now - timedelta(minutes=26)).isoformat()
        t1 = _make_ticket(
            ticket_id=DEMO_PURGE_ID,
            title="Kabel Menjuntai di Jl. Margonda",
            desc="Kabel rendah menghambat akses trotoar selatan.",
            category="facility",
            severity="medium",
            urgency="P3",
            lat=-6.3642,
            lng=106.8286,
            loc_name="Jl. Margonda Raya, Pondok Cina, Beji, Kota Depok",
            reporter_id=rid,
            reporter_name=rname,
            created_at=base_now - timedelta(minutes=48),
        )
        t1.update(
            {
                "status": STATUS_CANCELLED,
                "purged_by_admin": True,
                "purged_at": purged_at,
                "cancelled_at": purged_at,
                "updated_at": purged_at,
                "purged_previous_status": STATUS_BROADCAST,
                "purged_reason": "Laporan duplikat yang sudah ditangani petugas lapangan.",
                "purged_actor": "admin:coordinator",
            }
        )
        record_admin_notification_event(
            t1,
            kind="admin_event_purged",
            new_value="cancelled",
            previous_value=STATUS_BROADCAST,
            previous_status=STATUS_BROADCAST,
            reason=t1["purged_reason"],
            actor_ref="admin:coordinator",
            acted_at=purged_at,
        )
        to_commit.append(t1)

    if DEMO_STATUS_ID not in existing:
        rid, rname = (
            (reporter_id, "Pelapor Showcase") if reporter_id else (_SHOWCASE_REPORTERS[1][0], _SHOWCASE_REPORTERS[1][2])
        )
        adj_at = (base_now - timedelta(minutes=16)).isoformat()
        t2 = _make_ticket(
            ticket_id=DEMO_STATUS_ID,
            title="Lampu PJU Mati Simpang UI",
            desc="Penerangan simpang utama padam sejak magrib.",
            category="facility",
            severity="high",
            urgency="P2",
            lat=-6.3618,
            lng=106.8312,
            loc_name="Jl. Prof. Dr. R. Slamet Iman Santoso, Pondok Cina, Depok",
            reporter_id=rid,
            reporter_name=rname,
            created_at=base_now - timedelta(minutes=40),
        )
        t2["updated_at"] = adj_at
        record_admin_notification_event(
            t2,
            kind="admin_status_adjusted",
            new_value="broadcast",
            previous_value="acknowledged",
            previous_status="acknowledged",
            reason="Verifikasi awal selesai, disiarkan ke relawan sekitar radius 5 km.",
            actor_ref="admin:coordinator",
            acted_at=adj_at,
        )
        to_commit.append(t2)

    if DEMO_TRIASE_ID not in existing:
        rid, rname = (
            (reporter_id, "Pelapor Showcase") if reporter_id else (_SHOWCASE_REPORTERS[2][0], _SHOWCASE_REPORTERS[2][2])
        )
        tri_at = (base_now - timedelta(minutes=9)).isoformat()
        t3 = _make_ticket(
            ticket_id=DEMO_TRIASE_ID,
            title="Kebocoran Pipa Saluran Warga",
            desc="Genangan cepat meluas mendekati panel gardu.",
            category="other",
            severity="critical",
            urgency="P1",
            lat=-6.3589,
            lng=106.8244,
            loc_name="Jl. Juragan Sinda II, Kukusan, Beji, Kota Depok",
            reporter_id=rid,
            reporter_name=rname,
            created_at=base_now - timedelta(minutes=34),
        )
        t3.update({"urgency_source": "coordinator_corrected", "triage_status": "reviewed", "updated_at": tri_at})
        record_admin_notification_event(
            t3,
            kind="admin_triage_updated",
            new_value="P1",
            previous_value="P3",
            previous_status=STATUS_BROADCAST,
            reason="Aliran air mendekati gardu listrik, triase dinaikkan ke Darurat.",
            actor_ref="admin:coordinator",
            acted_at=tri_at,
        )
        to_commit.append(t3)

    if not to_commit:
        return 0
    entry = audit_entry(
        str(to_commit[0]["id"]),
        "system:demo_widget_seed",
        "create",
        detail={"seeded_ids": [t["id"] for t in to_commit]},
        model_version=None,
    )
    state_store.commit_batch(to_commit, entry)
    return len(to_commit)
