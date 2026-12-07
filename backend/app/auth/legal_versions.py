"""Canonical UU PDP legal policy version metadata and public disclosure payload."""

from __future__ import annotations

from typing import Any

from ..config import Settings, get_settings

LEGAL_EFFECTIVE_DATE = "2026-04-01"
LEGAL_BASIS_ID = "UU No. 27 Tahun 2022 tentang Pelindungan Data Pribadi (UU PDP)"
PRIVACY_SUMMARY_ID = (
    "Commensys mengumpulkan identitas akun, laporan insiden, serta koordinat lokasi hanya untuk "
    "koordinasi darurat komunitas dalam radius operasional 5 km, deduplikasi spasial, dan pengiriman "
    "rute relawan. Lampiran media insiden yang selesai dihapus otomatis setelah 168 jam. "
    "Anda berhak mengakses, mengekspor, memperbaiki, mengajukan keberatan triase AI, dan menghapus akun."
)


def resolve_legal_versions(settings: Settings | None = None) -> tuple[str, str]:
    """Return active (privacy_policy_version, terms_version) strings."""
    cfg = settings or get_settings()
    privacy_ver = (cfg.privacy_policy_version or "2026-04-v1").strip() or "2026-04-v1"
    terms_ver = (cfg.terms_version or "2026-04-v1").strip() or "2026-04-v1"
    return privacy_ver, terms_ver


def build_legal_current_payload(settings: Settings | None = None) -> dict[str, Any]:
    """Build the public GET /api/legal/current disclosure payload."""
    cfg = settings or get_settings()
    privacy_ver, terms_ver = resolve_legal_versions(cfg)
    cooldown_days = max(1, int(cfg.account_deletion_cooldown_days))
    retention_hours = max(1, int(cfg.media_retention_hours))
    return {
        "privacy_policy_version": privacy_ver,
        "terms_version": terms_ver,
        "effective_date": LEGAL_EFFECTIVE_DATE,
        "legal_basis": LEGAL_BASIS_ID,
        "summary_id": PRIVACY_SUMMARY_ID,
        "require_registration_consent": bool(cfg.require_registration_consent),
        "deletion_cooldown_days": cooldown_days,
        "admin_delete_permanent_ban": True,
        "media_retention_hours": retention_hours,
        "broadcast_radius_m": float(cfg.broadcast_radius_m),
        "dpo_contact": (cfg.dpo_contact_email or "privacy@commensys.my.id").strip(),
        "rights": [
            "access_and_portability",
            "rectification",
            "erasure_self_service",
            "object_automated_triage",
        ],
    }
