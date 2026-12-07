"""Idempotent development persistence of Nov 1-19 broadcast sandbox events."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone, UTC
import re
from typing import Any

from backend.app.config import get_settings
from backend.app.incident_workflow import STATUS_BROADCAST, audit_entry, base_ticket
from backend.app.routing.geocoder import is_raw_or_seed_location_name, normalize_ticket_location_sync
from backend.app.triage.clustering import compute_dbscan_clusters

_WIB = timezone(timedelta(hours=7))
_SEED_LOC_SUFFIX_RE = re.compile(r"\s*·\s*Lokasi\s+\d+(?:\.\d+)?\s*$")
_NOV_DAY_COUNTS: dict[int, int] = {
    1: 1,
    2: 4,
    3: 2,
    4: 7,
    5: 1,
    6: 10,
    7: 0,
    8: 3,
    9: 15,
    10: 5,
    11: 1,
    12: 12,
    13: 8,
    14: 4,
    15: 18,
    16: 3,
    17: 9,
    18: 14,
    19: 4,
}
_TEMPLATES: tuple[tuple[str, str, str, str, str, float, float, str, str], ...] = (
    (
        "FAS",
        "facility",
        "medium",
        "P3",
        "Lampu Jalan Padam",
        "Penerangan jalan utama padam sejak sore hari di simpang warga.",
        -6.3642,
        106.8286,
        "Jl. Prof. Dr. Nugroho Notosusanto, Kel. Pondok Cina, Kec. Beji, Kota Depok, Jawa Barat",
    ),
    (
        "MED",
        "medical",
        "high",
        "P2",
        "Cedera Ringan Pejalan",
        "Warga mengalami keseleo dan butuh bantuan perban P3K di halte.",
        -6.3618,
        106.8312,
        "Jl. Prof. Dr. R. Slamet Iman Santoso, Kel. Pondok Cina, Kec. Beji, Kota Depok, Jawa Barat",
    ),
    (
        "KEB",
        "fire",
        "high",
        "P2",
        "Bau Asap Gardu Listrik",
        "Terlihat percikan ringan dan asap tipis dari panel tiang sudut gang.",
        -6.3589,
        106.8224,
        "Jl. Juragan Sinda II, Kel. Kukusan, Kec. Beji, Kota Depok, Jawa Barat",
    ),
    (
        "KEA",
        "security",
        "medium",
        "P3",
        "Portal Akses Rusak",
        "Palang portal akses lingkungan tidak dapat tertutup rapat saat malam.",
        -6.3704,
        106.8341,
        "Gang Lenckeng, Kel. Pondok Cina, Kec. Beji, Kota Depok, Jawa Barat",
    ),
    (
        "KEC",
        "accident",
        "high",
        "P2",
        "Senggolan Motor Ringan",
        "Dua pengendara tersenggol di tikungan basah, butuh pengamanan jalur.",
        -6.3665,
        106.8261,
        "Jl. Prof. Dr. Sudjono D. Pusponegoro, Kel. Pondok Cina, Kec. Beji, Kota Depok, Jawa Barat",
    ),
    (
        "DAR",
        "sos",
        "critical",
        "P1",
        "Banjir Luapan Kali",
        "Debit air naik cepat hingga selutut di akses masuk blok selatan.",
        -6.3551,
        106.8375,
        "Jl. Margonda Raya, Kel. Pondok Cina, Kec. Beji, Kota Depok, Jawa Barat",
    ),
    (
        "LAI",
        "other",
        "low",
        "P4",
        "Dahan Pohon Menjuntai",
        "Ranting besar hampir menyentuh kabel jaringan di sisi trotoar.",
        -6.3688,
        106.8209,
        "Jl. Internal Area PVUI, Kel. Kukusan, Kec. Beji, Kota Depok, Jawa Barat",
    ),
)
_REPORTERS: tuple[tuple[str, str], ...] = (
    ("Budi Santoso", "BU"),
    ("Anisa Putri", "AN"),
    ("Rahmat Hidayat", "RA"),
    ("Dewi Lestari", "DE"),
    ("Fikri Pratama", "FI"),
    ("Sari Wulandari", "SA"),
    ("Hendra Wijaya", "HE"),
    ("Nadia Kusuma", "NA"),
    ("Warga Contoh", "WA"),
)
_RATIONALE_BY_CAT = {
    "facility": "Analisis mengklasifikasikan laporan ke kategori facility karena kendala prasarana lingkungan aktif.",
    "medical": "Terdapat indikasi kebutuhan pertolongan pertama non-ambulans sehingga diarahkan ke kategori medical.",
    "fire": "Indikator potensi api dan kelistrikan memicu prioritas peninjauan kategori fire.",
    "security": "Laporan menyangkut gangguan akses pengamanan area publik ke kategori security.",
    "accident": "Insiden lalu lintas skala ringan dipetakan ke kategori accident untuk koordinasi cepat.",
    "sos": "Kondisi darurat komunitas berstatus P1 diprioritaskan pada kategori sos.",
    "other": "Laporan kebersihan dan ketertiban area diarahkan ke kategori other untuk tindak lanjut warga.",
}
_CLUSTER_PARTNERS: dict[tuple[int, int], tuple[int, int, int]] = {
    (19, 2): (1, 11, 1),
    (18, 12): (11, 12, 1),
    (18, 7): (6, 11, 1),
    (17, 6): (5, 10, 1),
    (15, 14): (13, 12, 1),
    (15, 7): (6, 9, 1),
    (13, 5): (4, 13, 1),
    (12, 8): (7, 10, 1),
    (9, 11): (10, 14, 1),
    (9, 4): (3, 9, 1),
    (6, 6): (5, 12, 1),
    (4, 4): (3, 11, 1),
}
_REFRESH_KEYS = (
    "title",
    "category",
    "severity",
    "urgency",
    "latitude",
    "longitude",
    "location_name",
    "created_at",
    "stage_timestamps",
    "pipeline_stages",
    "ai_category",
    "ai_confidence",
    "ai_rationale",
    "laya_advice",
    "cluster_id",
    "cluster_meta",
)


def _assert_dev_seed_allowed() -> None:
    if get_settings().is_production_env:
        raise RuntimeError("Demo seeders are forbidden in production.")


def _seed_slot_spec(
    day: int, slot: int, seq: int, year: int
) -> tuple[tuple[str, str, str, str, str, float, float, str, str], datetime, float, float]:
    spec = _CLUSTER_PARTNERS.get((day, slot))
    if spec is not None:
        base_slot, delta_min, delta_step = spec
        tmpl = _TEMPLATES[(seq - (slot - base_slot) + day) % len(_TEMPLATES)]
        base_dt = datetime(year, 11, day, (7 + base_slot) % 23, (11 + base_slot * 7) % 59, (seq * 13) % 59, tzinfo=_WIB)
        return (
            tmpl,
            base_dt + timedelta(minutes=delta_min),
            round(tmpl[6] + ((base_slot % 5) - 2) * 0.0004 + delta_step * 0.00035, 6),
            round(tmpl[7] + ((day % 4) - 1) * 0.0004 + delta_step * 0.00025, 6),
        )
    tmpl = _TEMPLATES[(seq + day) % len(_TEMPLATES)]
    wib_dt = datetime(year, 11, day, (7 + slot) % 23, (11 + slot * 7) % 59, (seq * 13) % 59, tzinfo=_WIB)
    return tmpl, wib_dt, round(tmpl[6] + ((slot % 5) - 2) * 0.0004, 6), round(tmpl[7] + ((day % 4) - 1) * 0.0004, 6)


def build_november_broadcast_tickets(*, year: int = 2026) -> list[dict[str, Any]]:
    """Generate deterministic Nov 1-19 broadcast sandbox payloads with fitted DBSCAN clusters."""
    tickets: list[dict[str, Any]] = []
    seq = 0
    for day, count in _NOV_DAY_COUNTS.items():
        for slot in range(count):
            (prefix, cat, sev, urg, title, desc, _, _, loc_name), wib_dt, lat, lng = _seed_slot_spec(
                day, slot, seq, year
            )
            rep_name, rep_tag = _REPORTERS[(seq + slot) % len(_REPORTERS)]
            ticket_id = f"{prefix}{day:02d}{slot + 1:02d}{rep_tag}"
            created_utc = wib_dt.astimezone(UTC)
            t_created, t_bcast, t_triage = (
                created_utc.isoformat(),
                (created_utc + timedelta(seconds=3)).isoformat(),
                (created_utc + timedelta(seconds=6)).isoformat(),
            )
            t = base_ticket(
                ticket_id=ticket_id,
                title=title,
                description=desc,
                category=cat,
                severity=sev,
                latitude=lat,
                longitude=lng,
                accuracy_m=12.0,
                location_source="gps",
                reporter_name=rep_name,
                reporter_ref=f"usr_seed_{rep_tag.lower()}",
                reporter_verified=True,
                location_name=loc_name,
                urgency=urg,
                urgency_source="reporter",
            )
            t["status"], t["created_at"] = STATUS_BROADCAST, t_created
            t["stage_timestamps"] = {"acknowledged": t_created, "broadcast": t_bcast, "triaged": t_triage}
            t["pipeline_stages"] = [
                {"stage": "acknowledged", "timestamp": t_created, "completed": True, "actor": t["reporter_ref"]},
                {"stage": "broadcast", "timestamp": t_bcast, "completed": True, "actor": "system:broadcast"},
                {"stage": "triaged", "timestamp": t_triage, "completed": True, "actor": "system:triage"},
            ]
            conf, rationale = round(0.72 + ((seq % 5) * 0.05), 2), _RATIONALE_BY_CAT[cat]
            t.update(
                {
                    "triage_status": "completed",
                    "ai_category": cat,
                    "ai_confidence": conf,
                    "ai_suggested_urgency": urg,
                    "ai_urgency_conf": 0.85,
                    "ai_rationale": rationale,
                    "ai_model_version": "laya-triage-v2",
                    "ai_provider": "commensys-laya",
                    "needs_review": False,
                    "laya_advice": {
                        "category": cat,
                        "confidence": conf,
                        "suggested_urgency": urg,
                        "urgency_conf": 0.85,
                        "rationale": rationale,
                        "model_version": "laya-triage-v2",
                        "provider": "commensys-laya",
                        "analyzed_at": t_triage,
                    },
                }
            )
            tickets.append(t)
            seq += 1
    assignments = compute_dbscan_clusters(tickets, eps_m=150.0, window_minutes=30, min_samples=2)
    for t in tickets:
        if info := assignments.get(str(t["id"])):
            t["cluster_id"], t["cluster_meta"] = info["cluster_id"], info["cluster_meta"]
    return tickets


def ensure_november_broadcast_seed(state_store: Any, *, year: int = 2026) -> int:
    """Persist missing Nov 1-19 sandbox broadcast tickets in non-production stores."""
    _assert_dev_seed_allowed()
    existing, _, _ = state_store.load()
    candidates = build_november_broadcast_tickets(year=year)
    cand_map = {str(t["id"]): t for t in candidates}
    missing = [t for t in candidates if str(t["id"]) not in existing]
    cleaned: list[dict[str, Any]] = []
    for tid, row in existing.items():
        updated = dict(row)
        cand = cand_map.get(str(tid))
        is_seed_row = cand is not None or str(row.get("reporter_ref") or "").startswith("usr_seed_")
        if (
            cand is not None
            and row.get("status") == STATUS_BROADCAST
            and not row.get("cluster_split_locked")
            and not row.get("deduplicated_into")
        ):
            for k in _REFRESH_KEYS:
                updated[k] = cand[k]
        if is_seed_row:
            updated["title"] = _SEED_LOC_SUFFIX_RE.sub("", str(updated.get("title") or "")).strip()
        lat, lng, raw_loc = updated.get("latitude"), updated.get("longitude"), str(updated.get("location_name") or "")
        if (is_seed_row or is_raw_or_seed_location_name(raw_loc)) and lat is not None and lng is not None:
            updated["location_name"] = normalize_ticket_location_sync(
                "" if is_seed_row else raw_loc, float(lat), float(lng)
            )
        if updated != row:
            updated["_revision"] = int(updated.get("_revision", 0)) + 1
            cleaned.append(updated)
    batch = [*missing, *cleaned]
    if not batch:
        return 0
    entry = audit_entry(
        str(batch[0]["id"]),
        "system:seed_nov_broadcast",
        "create",
        detail={
            "inserted_count": len(missing),
            "cleaned_count": len(cleaned),
            "window": f"{year}-11-01..{year}-11-19",
            "status": STATUS_BROADCAST,
        },
    )
    state_store.commit_batch(batch, entry)
    return len(missing)
