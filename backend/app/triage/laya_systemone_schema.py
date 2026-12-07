"""Laya SystemOne HTTP protocol schema, URL canonicalizer, and semantic cache key helpers."""

from __future__ import annotations

import hashlib
from typing import Any
from collections.abc import Mapping, Sequence
from urllib.parse import urlparse, urlunparse

from .pii_redactor import redact_pii_for_ai

SYSTEMONE_DEFAULT_PATH = "/v1/systemone"
SYSTEMONE_BATCH_PATH = "/v1/systemone/batch"
SEMANTIC_CACHE_TTL_S = 600

SYSTEMONE_CATEGORY_INSTRUCTIONS = (
    "Klasifikasikan laporan insiden darurat kampus ke TEPAT SATU kategori dari criteria "
    "berdasarkan isi kejadian sebenarnya, bukan asumsi tombol pelapor."
)

SYSTEMONE_CATEGORY_CRITERIA: dict[str, str] = {
    "fire": "Fire / Kebakaran: api, asap tebal, kebakaran bangunan, korsleting menyala, ledakan.",
    "medical": "Medical / Medis: pingsan, henti napas, sesak, luka parah, patah tulang, pendarahan, overdosis.",
    "accident": "Accident / Kecelakaan: tabrakan kendaraan, jatuh dari ketinggian, tertimpa benda, tenggelam.",
    "security": "Security / Keamanan: ancaman senjata, perampokan, penyerangan, kekerasan, penyusup, pencurian.",
    "facility": "Facility / Fasilitas: pipa bocor, mati listrik, lift macet, banjir gedung, kerusakan AC/struktur.",
    "other": "Other / Lainnya: laporan umum atau teks tidak jelas yang tidak cocok kelima kategori di atas.",
}

_FACILITY_MAINT_HINTS = (
    "pipa",
    "bocor",
    "lampu",
    "listrik",
    "padam",
    "lift",
    "macet",
    "ac",
    "toilet",
    "parkir",
    "pintu",
    "kursi",
    "meja",
    "genset",
    "panel",
    "banjir",
    "jalan",
    "berlubang",
    "jembatan",
    "rusak",
    "sampah",
    "pohon",
    "tumbang",
    "trotoar",
    "drainase",
)
_LEGACY_SINGLE_PATHS = frozenset({"", "/predict", "/laya/predict", "/classify", "/laya/classify"})
_LEGACY_BATCH_PATHS = frozenset({"", "/batch", "/laya/batch"})


def canonicalize_laya_base_url(raw_url: str) -> str:
    """Strip trailing slashes and legacy '/laya' suffix from a Laya base URL."""
    raw = str(raw_url or "").strip()
    if not raw:
        return ""
    parsed = urlparse(raw)
    path = parsed.path.rstrip("/")
    if path.lower().endswith("/laya"):
        path = path[:-5]
    return urlunparse((parsed.scheme, parsed.netloc, path.rstrip("/"), "", "", "")).rstrip("/")


def canonicalize_laya_path(raw_path: str | None, *, default_path: str = SYSTEMONE_DEFAULT_PATH) -> str:
    """Normalize legacy /predict, /classify, /batch, or /laya/* paths onto live SystemOne routes."""
    norm = "/" + str(raw_path or "").strip().lstrip("/")
    norm = norm.rstrip("/") or "/"
    low = norm.lower()
    if low == "/" or low in _LEGACY_SINGLE_PATHS:
        return SYSTEMONE_DEFAULT_PATH if default_path == SYSTEMONE_DEFAULT_PATH else default_path
    if low in _LEGACY_BATCH_PATHS:
        return SYSTEMONE_BATCH_PATH
    if low.startswith("/laya/"):
        return "/" + norm[6:]
    return norm


def build_systemone_state(ticket: Mapping[str, Any], *, is_sos: bool = False) -> str:
    """Format compact structured context string expected by POST /v1/systemone with PII redacted."""
    title = redact_pii_for_ai(str(ticket.get("title") or "").strip())
    desc = redact_pii_for_ai(str(ticket.get("description") or "").strip())
    transcript = redact_pii_for_ai(str(ticket.get("voice_transcript") or "").strip())
    media_summary = redact_pii_for_ai(str(ticket.get("media_context_summary") or "").strip())
    cat = str(ticket.get("category") or "other").strip()
    urg = str(ticket.get("urgency") or ("P1" if is_sos else "P3")).strip()
    loc = redact_pii_for_ai(str(ticket.get("location_name") or "").strip())
    lines = [
        f"JUDUL: {title or 'Laporan darurat SOS Commensys'}",
        f"DESKRIPSI: {desc or transcript or title or 'Sinyal darurat segera'}",
        f"KATEGORI_PELAPOR: {cat} | URGENSI: {urg} | SOS: {'ya' if is_sos else 'tidak'}",
    ]
    if transcript:
        lines.append(f"TRANSKRIP_SUARA: {transcript}")
    if loc:
        lines.append(f"LOKASI: {loc}")
    if media_summary:
        lines.append(f"KONTEKS_MEDIA: {media_summary}")
    elif (
        ticket.get("photo_url")
        or ticket.get("video_url")
        or ticket.get("media_items")
        or ticket.get("voice_url")
        or ticket.get("is_voice_note")
    ):
        has_p = bool(ticket.get("photo_url"))
        has_vid = bool(ticket.get("video_url"))
        has_v = bool(ticket.get("voice_url") or ticket.get("is_voice_note"))
        lines.append(f"LAMPIRAN: foto={has_p}, video={has_vid}, suara={has_v}")
    return "\n".join(lines)


def _question_spec() -> dict[str, Any]:
    return {
        "category": {
            "type": "choice",
            "instructions": SYSTEMONE_CATEGORY_INSTRUCTIONS,
            "criteria": dict(SYSTEMONE_CATEGORY_CRITERIA),
        }
    }


def build_systemone_payload(
    ticket: Mapping[str, Any],
    *,
    is_sos: bool = False,
    checkpoint: str = "",
) -> dict[str, Any]:
    """Build canonical POST /v1/systemone request body (pinning single checkpoint when configured)."""
    payload: dict[str, Any] = {"state": build_systemone_state(ticket, is_sos=is_sos), "questions": _question_spec()}
    cp = str(checkpoint or "").strip()
    if cp:
        payload["checkpoint"] = cp
    return payload


def build_systemone_batch_payload(tickets: Sequence[Mapping[str, Any]], *, checkpoint: str = "") -> dict[str, Any]:
    """Build canonical POST /v1/systemone/batch request body."""
    states = [build_systemone_state(t, is_sos=(str(t.get("category") or "").lower() == "sos")) for t in tickets]
    payload: dict[str, Any] = {"questions": _question_spec(), "states": states}
    cp = str(checkpoint or "").strip()
    if cp:
        payload["checkpoint"] = cp
    return payload


def build_semantic_cache_key(endpoint: str, state_text: str, *, checkpoint: str = "") -> str:
    """Build Redis 3-tier cache key scoped by endpoint + checkpoint + SystemOne state SHA-256."""
    digest = hashlib.sha256(f"{endpoint}|{checkpoint.strip()}|{state_text}".encode()).hexdigest()[:32]
    return f"laya:triage:{digest}"


def looks_like_facility_maintenance(text: str) -> bool:
    """Return True when text signals facility upkeep rather than acute physical harm."""
    lowered = text.lower()
    return any(hint in lowered for hint in _FACILITY_MAINT_HINTS)
