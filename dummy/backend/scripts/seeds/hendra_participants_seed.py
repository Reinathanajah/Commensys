"""Idempotent dev/sandbox seeding of Hendra Wijaya's event with 5 dummy volunteer participants."""

from __future__ import annotations

from datetime import datetime, UTC
import os
import secrets
import time
from typing import Any

from backend.app.config import get_settings
from backend.app.incident_workflow import STATUS_ACCEPTED, audit_entry, base_ticket, bump

TARGET_EVENT_ID = "LAI1904HE"
TARGET_REPORTER_ID = "usr_seed_he"

_HENDRA_REPORTER_SPEC: dict[str, str] = {
    "id": TARGET_REPORTER_ID,
    "username": "hendra.wijaya",
    "display_name": "Hendra Wijaya",
    "email": "hendra.wijaya@commensys.local",
    "phone": "+6281200001000",
    "instagram": "hendrawijaya.rt04",
    "bio": "Koordinator warga Kukusan RT 04 - sandbox pengujian.",
    "profession": "Ketua RT / Koordinator Warga",
    "interest_text": "Pelaporan cepat pohon menjuntai, lampu jalan padam, dan kondisi akses warga.",
    "created_at": "2026-10-10T07:30:00+00:00",
}

HENDRA_EVENT_PARTICIPANTS: tuple[dict[str, Any], ...] = (
    {
        "id": "usr_seed_vol_a",
        "username": "vol.a.sandbox",
        "display_name": "Relawan A Sandbox",
        "email": "vol.a@commensys.local",
        "phone": "+6281200001001",
        "instagram": "vola.sandbox",
        "bio": "Relawan tanggap darurat lingkungan & koordinasi evakuasi wilayah Beji-Depok.",
        "profession": "Koordinator Relawan",
        "interest_text": "Penanganan pohon tumbang, lampu jalan padam, dan koordinasi tanggap warga cepat.",
        "initial_lat": -6.3612,
        "initial_lng": 106.8235,
        "speed_mps": 0.0,
        "created_at": "2026-10-08T09:15:00+00:00",
    },
    {
        "id": "usr_vol_nadia_kusuma",
        "username": "nadia.kusuma",
        "display_name": "Nadia Kusuma",
        "email": "nadia.kusuma@commensys.local",
        "phone": "+6281200001002",
        "instagram": "nadiakusuma.id",
        "bio": "Perawat relawan & tim pertolongan pertama komunitas UI-Kukusan.",
        "profession": "Tenaga Kesehatan",
        "interest_text": "Pertolongan pertama, medis darurat, dan evakuasi aman warga sekitar kampus.",
        "initial_lat": -6.3738,
        "initial_lng": 106.8142,
        "speed_mps": 0.0,
        "created_at": "2026-10-14T11:20:00+00:00",
    },
    {
        "id": "usr_vol_bima_pratama",
        "username": "bima.pratama",
        "display_name": "Bima Pratama",
        "email": "bima.pratama@commensys.local",
        "phone": "+6281200001003",
        "instagram": "bimapratama.tech",
        "bio": "Teknisi kelistrikan & pembersihan jalur apabila ada ranting menyentuh kabel.",
        "profession": "Teknisi Utilitas",
        "interest_text": "Dahan pohon menjuntai, kabel jaringan, lampu jalan padam, dan utilitas publik.",
        "initial_lat": -6.3629,
        "initial_lng": 106.8115,
        "speed_mps": 0.0,
        "created_at": "2026-10-19T14:40:00+00:00",
    },
    {
        "id": "usr_vol_tari_wulandari",
        "username": "tari.wulandari",
        "display_name": "Tari Wulandari",
        "email": "tari.wulandari@commensys.local",
        "phone": "+6281200001004",
        "instagram": "tariwul.kks",
        "bio": "Karang taruna Kukusan; fokus pengamanan akses jalan dan dokumentasi lapangan.",
        "profession": "Keamanan / Satpam",
        "interest_text": "Pengamanan jalur lalu lintas, rambu sementara, dan penanganan gangguan fasilitas.",
        "initial_lat": -6.3754,
        "initial_lng": 106.8268,
        "speed_mps": 0.0,
        "created_at": "2026-10-25T07:50:00+00:00",
    },
    {
        "id": "usr_vol_rafiandra_putra",
        "username": "rafiandra.putra",
        "display_name": "Rafiandra Putra",
        "email": "rafiandra.putra@commensys.local",
        "phone": "+6281200001005",
        "instagram": "rafiandra.p",
        "bio": "Relawan logistik sepeda motor & respon cepat kelurahan Pondok Cina.",
        "profession": "Relawan Lapangan",
        "interest_text": "Mobilisasi cepat alat potong ranting, bantuan darurat banjir, dan fasilitas umum.",
        "initial_lat": -6.3578,
        "initial_lng": 106.8295,
        "speed_mps": 13.5,
        "created_at": "2026-11-02T10:10:00+00:00",
    },
)


def _resolve_seed_secret(explicit: str | None) -> str:
    val = (explicit or os.environ.get("COMMENCYS_DEV_SEED_PASSWORD") or "").strip()
    return val or secrets.token_urlsafe(12)


def _to_user_and_survey(
    spec: dict[str, Any], *, role: str, password_hash: str
) -> tuple[dict[str, Any], dict[str, Any]]:
    from backend.app.matching.concept_ontology import extract_semantic_profile

    ts, now = spec["created_at"], datetime.now(UTC).isoformat()
    user = {
        "id": spec["id"],
        "username": spec["username"],
        "display_name": spec["display_name"],
        "password_hash": password_hash,
        "phone": spec["phone"],
        "email": spec["email"],
        "role": role,
        "verified": True,
        "bio": spec["bio"],
        "instagram": spec["instagram"],
        "avatar_data": None,
        "is_dummy": True,
        "protected": False,
        "initial_lat": spec.get("initial_lat"),
        "initial_lng": spec.get("initial_lng"),
        "created_at": ts,
        "updated_at": now,
    }
    survey = {
        "user_id": spec["id"],
        "profession": spec["profession"],
        "interest_text": spec["interest_text"],
        "survey_completed": True,
        "survey_completed_at": ts,
        "survey_profile": extract_semantic_profile(spec["profession"], spec["interest_text"]),
        "offer_opt_in": True,
        "updated_at": now,
    }
    return user, survey


def _pick_hendra_ticket(tickets: dict[str, dict[str, Any]], ticket_id: str) -> dict[str, Any]:
    existing = tickets.get(ticket_id) or next(
        (
            t
            for t in sorted(tickets.values(), key=lambda r: str(r.get("created_at") or ""), reverse=True)
            if str(t.get("reporter_ref") or "").strip() == TARGET_REPORTER_ID
        ),
        None,
    )
    if existing is not None:
        return dict(existing)
    t = base_ticket(
        ticket_id=ticket_id,
        title="Dahan Pohon Menjuntai",
        description="Ranting besar hampir menyentuh kabel jaringan di sisi trotoar.",
        category="other",
        severity="low",
        latitude=-6.3688,
        longitude=106.8209,
        accuracy_m=12.0,
        location_source="gps",
        reporter_name="Hendra Wijaya",
        reporter_ref=TARGET_REPORTER_ID,
        reporter_verified=True,
        location_name="Jl. Akses Program Vokasi UI, Kel. Kukusan, Kec. Beji, Kota Depok, Jawa Barat",
        urgency="P4",
        urgency_source="reporter",
    )
    t["created_at"] = "2026-11-19T03:32:26+00:00"
    t["stage_timestamps"] = {"acknowledged": "2026-11-19T03:32:26+00:00", "broadcast": "2026-11-19T03:32:29+00:00"}
    return t


def ensure_hendra_event_participants(
    state_store: Any, *, ticket_id: str = TARGET_EVENT_ID, seed_password: str | None = None
) -> dict[str, Any]:
    """Idempotently upsert sandbox dummy profiles and bind 5 participants to Hendra's sandbox event."""
    if get_settings().is_production_env:
        raise RuntimeError("Demo seeders are forbidden in production.")
    from backend.app.auth.crypto import hash_password
    from backend.app.realtime import volunteer_queue

    pw_hash = hash_password(_resolve_seed_secret(seed_password))
    for spec, role in [(_HENDRA_REPORTER_SPEC, "reporter"), *((p, "volunteer") for p in HENDRA_EVENT_PARTICIPANTS)]:
        user, survey = _to_user_and_survey(spec, role=role, password_hash=pw_hash)
        state_store.upsert_user(user)
        if hasattr(state_store, "upsert_user_survey"):
            state_store.upsert_user_survey(survey)

    tickets, _, _ = state_store.load()
    ticket = _pick_hendra_ticket(tickets, ticket_id)
    tid, accepted_at = str(ticket["id"]), "2026-11-19T03:45:00+00:00"
    ticket["status"], ticket["reporter_ref"], ticket["reporter_name"] = (
        STATUS_ACCEPTED,
        ticket.get("reporter_ref") or TARGET_REPORTER_ID,
        "Hendra Wijaya",
    )
    ticket["reporter_verified"], ticket["accepted_by"], ticket["accepted_by_verified"] = (
        True,
        HENDRA_EVENT_PARTICIPANTS[0]["id"],
        True,
    )
    ticket["accepted_volunteer_ids"] = [p["id"] for p in HENDRA_EVENT_PARTICIPANTS]
    ticket["offered_to"], ticket["offered_to_list"] = None, []
    ticket["offers"] = [
        {
            "id": f"off_{tid.lower()}_{idx + 1}",
            "incident_id": tid,
            "volunteer_ref": p["id"],
            "offered_by": "system:survey-matcher",
            "status": "accepted",
            "offered_at": ticket.get("created_at") or "2026-11-19T03:32:29+00:00",
            "responded_at": accepted_at,
            "response_note": f"{p['display_name']} siap membantu penanganan insiden.",
        }
        for idx, p in enumerate(HENDRA_EVENT_PARTICIPANTS)
    ]
    stamps = dict(ticket.get("stage_timestamps") or {})
    stamps.setdefault("acknowledged", ticket.get("created_at") or accepted_at)
    stamps.setdefault("broadcast", ticket.get("created_at") or accepted_at)
    stamps["accepted"] = accepted_at
    ticket["stage_timestamps"] = stamps
    stages = [
        dict(s) for s in (ticket.get("pipeline_stages") or []) if isinstance(s, dict) and s.get("stage") != "accepted"
    ]
    stages.append(
        {"stage": "accepted", "timestamp": accepted_at, "completed": True, "actor": HENDRA_EVENT_PARTICIPANTS[0]["id"]}
    )
    ticket["pipeline_stages"] = stages
    bump(ticket)

    entry = audit_entry(
        tid,
        "system:hendra_participants_seed",
        "accept",
        detail={
            "participant_count": len(HENDRA_EVENT_PARTICIPANTS),
            "participant_ids": volunteer_queue.accepted_volunteer_ids(ticket),
        },
    )
    state_store.commit_change(tid, ticket, entry)
    if hasattr(state_store, "upsert_presence"):
        now_epoch, now_iso = time.time(), datetime.now(UTC).isoformat()
        for p in HENDRA_EVENT_PARTICIPANTS:
            state_store.upsert_presence(
                {
                    "user_id": p["id"],
                    "username": p["username"],
                    "display_name": p["display_name"],
                    "role": "volunteer",
                    "latitude": float(p["initial_lat"]),
                    "longitude": float(p["initial_lng"]),
                    "accuracy_m": 10.0,
                    "heading": None,
                    "speed_mps": float(p.get("speed_mps") or 0.0),
                    "incident_id": tid,
                    "client_surface": "flutter_app",
                    "device_id": f"seed_{p['id']}",
                    "location_source": "gps",
                    "updated_at": now_iso,
                    "updated_epoch": now_epoch,
                    "is_online": True,
                }
            )
    return {
        "ticket_id": tid,
        "participant_count": len(ticket["accepted_volunteer_ids"]),
        "participant_ids": list(ticket["accepted_volunteer_ids"]),
    }
