"""Kalceria-ported Indonesian address deconstructor, province normalizer, & composer."""

from __future__ import annotations

import hashlib
import hmac
import re
from typing import Any
from collections.abc import Mapping

from backend.app.config import get_settings

INDONESIAN_PROVINCES: tuple[str, ...] = (
    "Aceh",
    "Sumatera Utara",
    "Sumatera Barat",
    "Riau",
    "Kepulauan Riau",
    "Jambi",
    "Sumatera Selatan",
    "Kepulauan Bangka Belitung",
    "Bengkulu",
    "Lampung",
    "DKI Jakarta",
    "Jawa Barat",
    "Jawa Tengah",
    "Daerah Istimewa Yogyakarta",
    "Jawa Timur",
    "Banten",
    "Bali",
    "Nusa Tenggara Barat",
    "Nusa Tenggara Timur",
    "Kalimantan Barat",
    "Kalimantan Tengah",
    "Kalimantan Selatan",
    "Kalimantan Timur",
    "Kalimantan Utara",
    "Sulawesi Utara",
    "Gorontalo",
    "Sulawesi Tengah",
    "Sulawesi Barat",
    "Sulawesi Selatan",
    "Sulawesi Tenggara",
    "Maluku",
    "Maluku Utara",
    "Papua",
    "Papua Barat",
    "Papua Selatan",
    "Papua Tengah",
    "Papua Pegunungan",
    "Papua Barat Daya",
)
_SEED_PLACEHOLDERS = frozenset(
    {
        "",
        "lokasi terdeteksi",
        "lokasi belum dikonfirmasi",
        "koordinat gps",
        "pin manual",
        "other",
        "taman kelurahan beji",
        "halte stasiun pondok cina",
        "simpang kukusan timur",
        "gerbang perumahan beji",
        "tikungan tanah baru",
        "jembatan kemiri muka",
        "jl. margonda raya, depok",
    }
)
_COORD_PAIR_RE = re.compile(r"[-+]?\d{1,3}\.\d+\s*,\s*[-+]?\d{1,3}\.\d+")
_TRAILING_COORD_RE = re.compile(r"(?:\s*,\s*|\s+)[-+]?\d{1,3}\.\d{2,}\s*,\s*[-+]?\d{1,3}\.\d{2,}\s*$")
_MICRO_RE = re.compile(
    r"\b((?:blok|block|no|nomor|rt|rw|kav|kavling|unit|lt|lantai)\b\s*[.:/-]?\s*[a-z0-9]+(?:\s+[a-z0-9/-]+)?)", re.I
)
_ESTATE_RE = re.compile(
    r"\b((?:perumahan|perum|komplek|komp|cluster|apartemen|apt|villa|graha|griyo|griya|pesona|taman)\s+[a-z0-9\s.'-]+?)(?=,|$|\b(?:blok|no|rt|rw|jl|jalan)\b)",
    re.I,
)


def is_raw_or_seed_location_name(raw: Any) -> bool:
    text = str(raw or "").strip()
    stripped = strip_trailing_coords(text)
    if not stripped or stripped.lower() in _SEED_PLACEHOLDERS or text.lower() in _SEED_PLACEHOLDERS:
        return True
    if _COORD_PAIR_RE.search(text) or stripped.lower().startswith("pin manual") or len(stripped) < 4:
        return True
    return bool(re.search(r"\blokasi\s+\d", stripped, flags=re.I) or "," not in stripped)


def strip_trailing_coords(raw: Any) -> str:
    return _TRAILING_COORD_RE.sub("", str(raw or "").strip()).strip(" ,")


def sign_location_token(formatted: str, lat: float | str = "", lon: float | str = "") -> str:
    secret = get_settings().auth_jwt_secret.get_secret_value() or "commensys-geo-hmac"
    lat_s = f"{float(lat):.4f}" if lat not in ("", None) else ""
    lon_s = f"{float(lon):.4f}" if lon not in ("", None) else ""
    return hmac.new(
        secret.encode("utf-8"), f"{formatted.strip().lower()}:{lat_s}:{lon_s}".encode(), hashlib.sha256
    ).hexdigest()


def verify_location_token(formatted: str, token: str | None, lat: float | str = "", lon: float | str = "") -> bool:
    return bool(token and formatted.strip()) and hmac.compare_digest(
        sign_location_token(formatted, lat, lon), str(token).strip()
    )


def deconstruct_indonesian_address(raw_query: str) -> dict[str, Any]:
    raw = str(raw_query or "").strip()
    if not raw:
        return {"raw": "", "estate_or_complex": "", "micro_unit": "", "search_candidates": []}
    micro = ", ".join(m.group(1).strip() for m in _MICRO_RE.finditer(raw))
    estate_m = _ESTATE_RE.search(raw)
    estate = estate_m.group(1).strip() if estate_m else ""
    no_micro = re.sub(
        r"\s+", " ", re.sub(r"^,\s*|\s*,\s*$", "", re.sub(r",\s*,+", ",", _MICRO_RE.sub("", raw)))
    ).strip()
    no_micro = re.sub(r"\bgg\.?\s+", "Gang ", re.sub(r"\b(?:jl|jln)\.?\s+", "Jalan ", no_micro, flags=re.I), flags=re.I)
    core = re.sub(r"\b(?:perumahan|perum|komplek|komp|cluster)\s+", "", no_micro, flags=re.I).strip()
    cands = [x for x in dict.fromkeys((no_micro, core)) if len(x) >= 2]
    segs = [s.strip() for s in no_micro.split(",") if len(s.strip()) >= 3]
    if len(segs) >= 2:
        first = re.sub(r"\b(?:perumahan|perum|komplek|cluster)\s+", "", segs[0], flags=re.I).strip()
        for item in (first, f"{first} {segs[-1]}", segs[-1]):
            if len(item) >= 3 and item not in cands:
                cands.append(item)
    return {"raw": raw, "estate_or_complex": estate, "micro_unit": micro, "search_candidates": cands}


def resolve_accurate_province(raw_province: str, city: str = "", district: str = "") -> str:
    combined = f"{city} {district} {raw_province}".lower()
    if re.search(
        r"jakarta\s+(selatan|pusat|barat|timur|utara)|kepulauan\s+seribu|pesanggrahan|kebayoran|cilandak|tebet|setiabudi|mampang|pancoran|jagakarsa|pasar\s+minggu",
        combined,
    ):
        return "DKI Jakarta"
    if re.search(
        r"kota\s+depok|\bdepok\b|\bbeji\b|kukusan|pondok\s+cina|margonda|bekasi|bogor|bandung|cimahi|cikarang", combined
    ):
        return "Jawa Barat"
    if re.search(r"tangerang|bintaro|serpong|bsd|ciputat|cilegon|serang|pandeglang", combined):
        return "Banten"
    if re.search(r"way\s+halim|bandar\s+lampung|lampung", combined):
        return "Lampung"
    if re.search(r"yogyakarta|sleman|bantul|kulon\s+progo|gunung\s*kidul", combined):
        return "Daerah Istimewa Yogyakarta"
    low = str(raw_province or "").strip().lower()
    return next(
        (p for p in INDONESIAN_PROVINCES if low == p.lower() or p.lower() in low), str(raw_province or "").strip()
    )


def format_road_name(road: str, house_number: str = "") -> str:
    text = re.sub(r"^(?:Jalan|Jl\.?)\s+", "Jl. ", str(road or "").strip(), flags=re.I).strip()
    if house_number and f"No.{house_number}" not in text and f"No. {house_number}" not in text:
        text = f"{text} No.{house_number}".strip()
    return text


def compose_indonesian_location(
    *,
    name: str = "",
    road: str = "",
    house_number: str = "",
    residential: str = "",
    neighbourhood: str = "",
    kelurahan: str = "",
    kecamatan: str = "",
    city: str = "",
    province: str = "",
    lat: float = 0.0,
    lon: float = 0.0,
    deconstructed: Mapping[str, Any] | None = None,
    source_id: str = "",
    source: str = "nominatim",
) -> dict[str, Any]:
    dec = deconstructed or {}
    estate, micro = str(dec.get("estate_or_complex") or ""), str(dec.get("micro_unit") or "")
    true_prov = resolve_accurate_province(province, city, kecamatan)
    road_lbl = format_road_name(road, house_number)
    primary = residential or neighbourhood or name or ""
    if estate and (not primary or primary.lower() in {kecamatan.lower(), kelurahan.lower()}):
        primary = estate
    if road_lbl and primary.lower() == road.strip().lower():
        primary = ""
    head_parts = [
        p
        for p in (
            primary,
            micro if micro and micro.lower() not in primary.lower() else "",
            road_lbl if road_lbl and road_lbl.lower() != primary.lower() else "",
        )
        if p
    ]
    admin: list[str] = []
    if kelurahan and kelurahan.lower() != primary.lower():
        admin.append(kelurahan if kelurahan.lower().startswith("kel.") else f"Kel. {kelurahan}")
    if kecamatan and kecamatan.lower() != kelurahan.lower():
        admin.append(kecamatan if kecamatan.lower().startswith("kec.") else f"Kec. {kecamatan}")
    if city and city.lower() != kecamatan.lower() and "daerah khusus" not in city.lower():
        admin.append(city if city.lower().startswith(("kota ", "kab")) else f"Kota {city}")
    if true_prov:
        admin.append(true_prov)
    headline = ", ".join(head_parts) or (admin[0] if admin else "")
    subtitle = ", ".join(p for p in admin if p.lower() != headline.lower())
    formatted = ", ".join(p for p in (headline, subtitle) if p)
    return {
        "id": source_id or f"geo-{hashlib.md5(formatted.encode('utf-8'), usedforsecurity=False).hexdigest()[:10]}",
        "headline": headline,
        "subtitle": subtitle,
        "formatted": formatted,
        "selection_token": sign_location_token(formatted, lat, lon),
        "road": road_lbl,
        "kelurahan": kelurahan,
        "kecamatan": kecamatan,
        "city": city,
        "province": true_prov,
        "lat": round(float(lat), 6),
        "lon": round(float(lon), 6),
        "source": source,
    }


def is_valid_indonesian_location(raw: str) -> bool:
    clean = str(raw or "").strip()
    if not (3 <= len(clean) <= 300) or is_raw_or_seed_location_name(clean):
        return False
    segs = [s.strip().lower() for s in clean.split(",") if s.strip()]
    return len(segs) >= 2 and any(p.lower() in " ".join(segs[-2:]) for p in INDONESIAN_PROVINCES)
