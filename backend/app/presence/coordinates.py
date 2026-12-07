# Kebijakan penyajian koordinat. Satu-satunya tempat aturan ini ditulis.
#
# ATURAN YANG BERLAKU SEKARANG (dipilih pemilik proyek, dapat diganti):
#   - Admin melihat koordinat tepat.
#   - Relawan yang **sudah menerima** laporan itu melihat koordinat tepat.
#   - Semua peran lain menerima koordinat yang dibulatkan.
#
# Yang disamarkan hanya posisinya. `accuracy_m` tetap disajikan apa adanya: angka ketelitian
# sendirian tidak menunjuk ke mana pun, dan menyembunyikannya membuat laporan yang tidak
# berhak terlihat lebih tepat daripada kenyataannya.
#
# Aturan ini sengaja dikumpulkan di sini karena dokumen proyek menyebut kebijakan koordinat
# sebagai keputusan yang masih terbuka ("restrict exact coordinates to the people who need them").
# Saat kebijakan resmi ditetapkan, hanya berkas ini yang perlu diubah.

from __future__ import annotations

from typing import Any
from collections.abc import Mapping

from backend.app.security import ADMIN_ROLE, VOLUNTEER_ROLE

# Jumlah desimal untuk koordinat kasar. Tiga desimal ≈ 110 m pada lintang Indonesia.
# Cukup untuk menunjukkan kawasan, tidak cukup untuk menunjuk satu pintu.
COARSE_DECIMALS = 3


def may_view_exact(actor: Mapping[str, Any] | None, incident: Mapping[str, Any]) -> bool:
    # Tentukan apakah aktor berhak atas koordinat tepat untuk laporan ini.
    # Relawan hanya berhak atas laporan yang benar-benar ia terima, bukan seluruh daftar.
    # Pelapor terverifikasi berhak atas koordinat tepat untuk laporannya sendiri.
    if actor is None:
        return False
    if actor.get("role") == ADMIN_ROLE:
        return True
    reporter_ref = incident.get("reporter_ref")
    if (
        actor.get("verified") is True
        and incident.get("reporter_verified") is True
        and reporter_ref
        and actor.get("id") == reporter_ref
    ):
        return True
    if actor.get("role") != VOLUNTEER_ROLE:
        return False
    actor_id = actor.get("id")
    accepted_by = incident.get("accepted_by")
    accepted_ids = incident.get("accepted_volunteer_ids") or ()
    return bool(actor_id) and (accepted_by == actor_id or actor_id in accepted_ids)


def _coarse(value: float) -> float:
    # Bulatkan ke jumlah desimal kebijakan. Pembulatan biasa sudah cukup;
    # yang penting hasilnya tidak lagi menunjuk satu titik presisi.
    return round(float(value), COARSE_DECIMALS)


def present(incident: Mapping[str, Any], actor: Mapping[str, Any] | None) -> dict[str, Any]:
    # Salin laporan dan terapkan kebijakan koordinat pada salinan itu.
    # Salinan dipakai supaya data tersimpan tidak pernah ikut berubah karena penyajian.
    view = dict(incident)
    latitude = view.get("latitude")
    longitude = view.get("longitude")

    if latitude is None or longitude is None:
        # Laporan tanpa koordinat tetap disajikan apa adanya; tidak ada yang perlu disamarkan.
        return view

    if may_view_exact(actor, incident):
        view["location_precision"] = "exact"
        return view

    # Koordinat tepat diganti, bukan ditambah: menyertakan keduanya akan membuat
    # penyamaran ini tidak ada gunanya.
    view.pop("latitude", None)
    view.pop("longitude", None)
    view["approx_latitude"] = _coarse(latitude)
    view["approx_longitude"] = _coarse(longitude)
    view["location_precision"] = "coarse"
    return view


def present_many(incidents: list[Mapping[str, Any]], actor: Mapping[str, Any] | None) -> list[dict[str, Any]]:
    # Terapkan kebijakan yang sama pada daftar tanpa mengubah urutannya.
    return [present(incident, actor) for incident in incidents]
