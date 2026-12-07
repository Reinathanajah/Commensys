"""Offline Indonesian city & road-corridor fallback index for zero-coordinate display."""

from __future__ import annotations

import math
from typing import Any

from .address_parser import compose_indonesian_location

ID_BOUNDS = (-11.2, 6.2, 94.9, 141.1)
# fmt: off
INDONESIAN_PROVINCES: tuple[str, ...] = (
    "Aceh", "Sumatera Utara", "Sumatera Barat", "Riau", "Kepulauan Riau", "Jambi",
    "Sumatera Selatan", "Kepulauan Bangka Belitung", "Bengkulu", "Lampung",
    "DKI Jakarta", "Jawa Barat", "Jawa Tengah", "Daerah Istimewa Yogyakarta", "Jawa Timur",
    "Banten", "Bali", "Nusa Tenggara Barat", "Nusa Tenggara Timur",
    "Kalimantan Barat", "Kalimantan Tengah", "Kalimantan Selatan", "Kalimantan Timur", "Kalimantan Utara",
    "Sulawesi Utara", "Gorontalo", "Sulawesi Tengah", "Sulawesi Barat", "Sulawesi Selatan", "Sulawesi Tenggara",
    "Maluku", "Maluku Utara", "Papua", "Papua Barat", "Papua Selatan", "Papua Tengah", "Papua Pegunungan", "Papua Barat Daya",
)

INDONESIAN_CITY_INDEX: tuple[dict[str, Any], ...] = (
    {"name": "Depok", "province": "Jawa Barat", "district": "Beji", "suburb": "Kukusan", "road": "Jl. Internal Area PVUI", "lat": -6.3688, "lng": 106.8209, "aliases": ("kukusan", "pvui", "beji")},
    {"name": "Depok", "province": "Jawa Barat", "district": "Beji", "suburb": "Pondok Cina", "road": "Jl. Prof. Dr. Nugroho Notosusanto", "lat": -6.3642, "lng": 106.8286, "aliases": ("ui", "ftui", "pondok cina", "margonda")},
    {"name": "Depok", "province": "Jawa Barat", "district": "Beji", "suburb": "Pondok Cina", "road": "Jl. Prof. Dr. R. Slamet Iman Santoso", "lat": -6.3618, "lng": 106.8312, "aliases": ("fisip", "rektorat")},
    {"name": "Depok", "province": "Jawa Barat", "district": "Beji", "suburb": "Kukusan", "road": "Jl. Juragan Sinda II", "lat": -6.3589, "lng": 106.8224, "aliases": ("kukusan timur", "juragan sinda")},
    {"name": "Depok", "province": "Jawa Barat", "district": "Beji", "suburb": "Pondok Cina", "road": "Gang Lenckeng", "lat": -6.3704, "lng": 106.8341, "aliases": ("beji timur", "margonda")},
    {"name": "Depok", "province": "Jawa Barat", "district": "Beji", "suburb": "Pondok Cina", "road": "Jl. Prof. Dr. Sudjono D. Pusponegoro", "lat": -6.3665, "lng": 106.8261, "aliases": ("danau ui", "kampus ui")},
    {"name": "Depok", "province": "Jawa Barat", "district": "Beji", "suburb": "Pondok Cina", "road": "Jl. Margonda Raya", "lat": -6.3551, "lng": 106.8375, "aliases": ("kemiri muka", "detos", "margo city")},
    {"name": "Jakarta Selatan", "province": "DKI Jakarta", "district": "Pesanggrahan", "suburb": "Ulujami", "road": "Jl. Swadarma Raya", "lat": -6.2442, "lng": 106.7591, "aliases": ("swadarma", "ulujami", "pesanggrahan")},
    {"name": "Jakarta Selatan", "province": "DKI Jakarta", "district": "Kebayoran Baru", "suburb": "Senayan", "road": "Jl. Jend. Sudirman", "lat": -6.2248, "lng": 106.8087, "aliases": ("sudirman", "senopati", "kemang", "blok m", "cilandak")},
    {"name": "Jakarta Barat", "province": "DKI Jakarta", "district": "Kebon Jeruk", "suburb": "Kebon Jeruk", "road": "Jl. Perjuangan", "lat": -6.1972, "lng": 106.7642, "aliases": ("kebon jeruk", "kembangan", "puri indah", "palmerah")},
    {"name": "Jakarta Pusat", "province": "DKI Jakarta", "district": "Menteng", "suburb": "Menteng", "road": "Jl. M.H. Thamrin", "lat": -6.1865, "lng": 106.8235, "aliases": ("thamrin", "gambir", "monas", "tanah abang", "cikini")},
    {"name": "Jakarta Timur", "province": "DKI Jakarta", "district": "Jatinegara", "suburb": "Bidara Cina", "road": "Jl. Matraman Raya", "lat": -6.2250, "lng": 106.8686, "aliases": ("jatinegara", "rawamangun", "cawang", "cibubur")},
    {"name": "Jakarta Utara", "province": "DKI Jakarta", "district": "Kelapa Gading", "suburb": "Kelapa Gading Timur", "road": "Jl. Boulevard Raya", "lat": -6.1586, "lng": 106.9056, "aliases": ("kelapa gading", "pluit", "pik", "sunter")},
    {"name": "Tangerang Selatan", "province": "Banten", "district": "Pondok Aren", "suburb": "Pondok Jaya", "road": "Jl. Boulevard Bintaro Jaya", "lat": -6.2715, "lng": 106.7135, "aliases": ("bintaro", "bsd", "serpong", "ciputat")},
    {"name": "Tangerang", "province": "Banten", "district": "Cibodas", "suburb": "Karawaci", "road": "Jl. Jend. Sudirman", "lat": -6.1783, "lng": 106.6319, "aliases": ("karawaci", "alam sutera", "gading serpong")},
    {"name": "Bekasi", "province": "Jawa Barat", "district": "Bekasi Selatan", "suburb": "Margajaya", "road": "Jl. Ahmad Yani", "lat": -6.2383, "lng": 106.9936, "aliases": ("summarecon bekasi", "jatiasih", "pondok gede", "cikarang")},
    {"name": "Bogor", "province": "Jawa Barat", "district": "Bogor Tengah", "suburb": "Paledang", "road": "Jl. Ir. H. Juanda", "lat": -6.5971, "lng": 106.7981, "aliases": ("sentul", "cibinong", "pajajaran")},
    {"name": "Bandung", "province": "Jawa Barat", "district": "Coblong", "suburb": "Dago", "road": "Jl. Ir. H. Djuanda", "lat": -6.8915, "lng": 107.6132, "aliases": ("dago", "braga", "cihampelas", "pasteur")},
    {"name": "Semarang", "province": "Jawa Tengah", "district": "Semarang Tengah", "suburb": "Pekunden", "road": "Jl. Pandanaran", "lat": -6.9897, "lng": 110.4227, "aliases": ("simpang lima", "tembalang", "banyumanik")},
    {"name": "Yogyakarta", "province": "Daerah Istimewa Yogyakarta", "district": "Gondokusuman", "suburb": "Terban", "road": "Jl. Jend. Sudirman", "lat": -7.7828, "lng": 110.3752, "aliases": ("malioboro", "sleman", "ugm", "gejayan")},
    {"name": "Surabaya", "province": "Jawa Timur", "district": "Genteng", "suburb": "Embong Kaliasin", "road": "Jl. Tunjungan", "lat": -7.2619, "lng": 112.7378, "aliases": ("tunjungan", "gubeng", "wonokromo", "rungkut")},
    {"name": "Malang", "province": "Jawa Timur", "district": "Klojen", "suburb": "Kauman", "road": "Jl. Basuki Rahmat", "lat": -7.9797, "lng": 112.6304, "aliases": ("klojen", "soekarno hatta", "lowokwaru")},
    {"name": "Denpasar", "province": "Bali", "district": "Denpasar Selatan", "suburb": "Renon", "road": "Jl. Raya Puputan", "lat": -8.6705, "lng": 115.2317, "aliases": ("kuta", "seminyak", "ubud", "canggu")},
    {"name": "Bandar Lampung", "province": "Lampung", "district": "Way Halim", "suburb": "Perumnas Way Halim", "road": "Jl. Kimaja", "lat": -5.3886, "lng": 105.2764, "aliases": ("way halim", "kedaton", "tanjung karang")},
    {"name": "Medan", "province": "Sumatera Utara", "district": "Medan Polonia", "suburb": "Madras Hulu", "road": "Jl. Jend. Sudirman", "lat": 3.5825, "lng": 98.6716, "aliases": ("polonia", "petisah", "johor")},
    {"name": "Palembang", "province": "Sumatera Selatan", "district": "Ilir Timur I", "suburb": "Kepandean Baru", "road": "Jl. Jend. Sudirman", "lat": -2.9761, "lng": 104.7568, "aliases": ("ampera", "jakabaring", "sukarami")},
    {"name": "Makassar", "province": "Sulawesi Selatan", "district": "Ujung Pandang", "suburb": "Losari", "road": "Jl. Penghibur", "lat": -5.1436, "lng": 119.4074, "aliases": ("losari", "panakkukang", "tamalanrea")},
    {"name": "Balikpapan", "province": "Kalimantan Timur", "district": "Balikpapan Kota", "suburb": "Prapatan", "road": "Jl. Jend. Sudirman", "lat": -1.2752, "lng": 116.8428, "aliases": ("sepinggan", "klandasan")},
)


# fmt: on


def is_within_indonesia_bounds(lat: float, lng: float) -> bool:
    return (
        math.isfinite(lat)
        and math.isfinite(lng)
        and ID_BOUNDS[0] <= lat <= ID_BOUNDS[1]
        and ID_BOUNDS[2] <= lng <= ID_BOUNDS[3]
    )


def _to_location_dict(entry: dict[str, Any], lat: float, lng: float, *, sid: str, src: str) -> dict[str, Any]:
    return compose_indonesian_location(
        road=entry["road"],
        kelurahan=entry["suburb"],
        kecamatan=entry["district"],
        city=entry["name"],
        province=entry["province"],
        lat=lat,
        lon=lng,
        source_id=sid,
        source=src,
    )


def nearest_indonesian_location(lat: float, lng: float) -> dict[str, Any]:
    if not is_within_indonesia_bounds(lat, lng):
        return compose_indonesian_location(
            road="Jl. Nasional",
            kelurahan="Area Pemantauan",
            kecamatan="Wilayah Terdekat",
            city="Komunitas",
            province="Indonesia",
            lat=lat,
            lon=lng,
            source_id="coord-region-fallback",
            source="city_fallback",
        )
    best = min(INDONESIAN_CITY_INDEX, key=lambda c: math.hypot(c["lat"] - lat, c["lng"] - lng))
    return _to_location_dict(
        best, lat, lng, sid=f"local-nearest-{best['name'].lower().replace(' ', '-')}", src="city_fallback"
    )


def search_city_fallback(query: str, *, limit: int = 6) -> list[dict[str, Any]]:
    norm = query.strip().lower()
    if len(norm) < 2:
        return []
    out: list[dict[str, Any]] = []
    seen: set[str] = set()
    for idx, entry in enumerate(INDONESIAN_CITY_INDEX):
        haystack = " ".join(
            (entry["road"], entry["suburb"], entry["district"], entry["name"], entry["province"], *entry["aliases"])
        ).lower()
        if any(tok in haystack for tok in norm.split() if len(tok) >= 2):
            loc = _to_location_dict(entry, entry["lat"], entry["lng"], sid=f"local-search-{idx}", src="city_fallback")
            key = loc["formatted"].lower()
            if key not in seen:
                seen.add(key)
                out.append(loc)
        if len(out) >= limit:
            break
    return out
