"""Triage suggestion, deterministic local fallback heuristics, and peer clustering service.

Invariants enforced here:
- Triage outputs are advisory (`ai_*`) and never overwrite reporter fields or hold SOS acks.
- Urgency may escalate, never downgrade; SOS reports stay P1 and never invent `ai_category`.
"""

from __future__ import annotations

import re
from typing import Any
from collections.abc import Mapping, MutableMapping

from backend.app.routing.geo import haversine_m

REVIEW_THRESHOLD = 0.5
NO_SIGNAL_CONFIDENCE = 0.05
HEURISTIC_MODEL_VERSION = "heuristic-v2"

_KEYWORDS: dict[str, tuple[str, ...]] = {
    "fire": ("api", "kebakaran", "asap", "bakar", "terbakar", "bara", "menjalar", "ledakan"),
    "medical": (
        "medis",
        "pingsan",
        "sadar",
        "luka",
        "darah",
        "sesak",
        "sakit",
        "cedera",
        "ambulans",
        "napas",
        "patah",
        "demam",
    ),
    "accident": ("kecelakaan", "tabrakan", "menabrak", "tergelincir", "terjatuh", "terguling"),
    "security": ("keamanan", "begal", "rampok", "ancaman", "senjata", "maling", "kriminal"),
    "facility": (
        "fasilitas",
        "gedung",
        "lift",
        "listrik",
        "pipa",
        "roboh",
        "tumbang",
        "banjir",
        "jalan",
        "berlubang",
        "lampu",
        "jembatan",
        "rusak",
        "sampah",
        "pohon",
        "trotoar",
    ),
}

_HIT_WEIGHT = 0.25
_MAX_CONFIDENCE = 0.95

CATEGORY_URGENCY_MAP = {
    "fire": "P1",
    "medical": "P2",
    "accident": "P2",
    "security": "P2",
    "facility": "P3",
    "other": "P3",
}

_ESCALATION_RULES: tuple[tuple[tuple[str, ...], str, float], ...] = (
    (
        (
            "tidak sadar",
            "pingsan",
            "henti napas",
            "kritis",
            "sekarat",
            "api besar",
            "api menyala",
            "ledakan",
            "terjepit",
        ),
        "P1",
        0.8,
    ),
    (("luka berat", "darah", "terjebak", "kebakaran", "asap tebal"), "P2", 0.7),
)

URGENCY_RANK = {"P1": 1, "P2": 2, "P3": 3, "P4": 4}

__all__ = [
    "CATEGORY_URGENCY_MAP",
    "HEURISTIC_MODEL_VERSION",
    "NO_SIGNAL_CONFIDENCE",
    "REVIEW_THRESHOLD",
    "URGENCY_RANK",
    "classify",
    "cluster",
    "haversine_m",
    "heuristic_scores",
    "infer_urgency",
    "tokens",
]


def tokens(text: str) -> set[str]:
    """Split text into lowercase word tokens so substring accidents like 'terapi' -> 'api' never occur."""
    return set(re.findall(r"[a-z]+", text.lower()))


def heuristic_scores(text: str) -> dict[str, float]:
    """Score each category cleanly via exact word-token matching."""
    words = tokens(text)
    scores: dict[str, float] = {}
    for category, keywords in _KEYWORDS.items():
        hits = sum(1 for keyword in keywords if keyword in words)
        scores[category] = min(_MAX_CONFIDENCE, round(hits * _HIT_WEIGHT, 4))
    return scores


def infer_urgency(text: str, category: str = "other", current_urgency: str = "P3") -> dict[str, Any]:
    """Propose urgency escalations deterministically without ever downgrading."""
    _ = tokens(text)
    suggested = current_urgency
    confidence = 0.5
    lowered = text.lower()
    for triggers, urgency, rule_confidence in _ESCALATION_RULES:
        if any(trigger in lowered for trigger in triggers):
            if URGENCY_RANK[urgency] < URGENCY_RANK[suggested]:
                suggested = urgency
                confidence = rule_confidence
            break
    cat_urg = CATEGORY_URGENCY_MAP.get(category)
    if cat_urg and URGENCY_RANK[cat_urg] < URGENCY_RANK[suggested]:
        suggested = cat_urg
        confidence = max(confidence, 0.75)
    if category == "sos" and URGENCY_RANK.get(current_urgency, 99) < URGENCY_RANK.get(suggested, 99):
        suggested = current_urgency
    escalate = URGENCY_RANK.get(suggested, 99) < URGENCY_RANK.get(current_urgency, 99)
    if not escalate:
        confidence = 0.5
    return {"suggested": suggested, "confidence": confidence, "escalate": escalate}


def _apply_heuristic_fallback(result: dict[str, Any], *, is_sos: bool, laya_reason: str) -> dict[str, Any]:
    from backend.app.triage.laya_client import build_local_advice

    is_fallback = laya_reason.startswith(("laya_error", "ssrf_blocked"))
    provider = "local_heuristic_fallback" if is_fallback else "local_heuristic"
    triage_status = "fallback" if is_fallback else "completed"

    if is_sos:
        result["ai_category"] = None
        result["ai_confidence"] = None
        result["ai_suggested_urgency"] = result.get("urgency", "P1")
        result["ai_urgency_conf"] = None
        result["needs_review"] = True
        rationale = (
            "**Fallback Heuristik**: tombol darurat *SOS* menunggu verifikasi kategori manual operator."
            if is_fallback
            else "Laporan darurat *SOS* diprioritaskan **P1** dan menunggu verifikasi kategori manual operator."
        )
    else:
        text = " ".join(
            str(result.get(k) or "").strip()
            for k in ("title", "description", "voice_transcript", "media_context_summary")
            if result.get(k)
        )
        scores = heuristic_scores(text)
        best_category = max(scores, key=lambda name: scores[name])
        best_score = scores[best_category]
        if best_score <= 0.0:
            result["ai_category"] = "other"
            result["ai_confidence"] = NO_SIGNAL_CONFIDENCE
            rationale = "Sinyal kata kunci lokal belum mencukupi; ditandai untuk peninjauan operator."
        else:
            result["ai_category"] = best_category
            result["ai_confidence"] = best_score
            rationale = (
                f"**Fallback Heuristik**: kecocokan kata kunci lokal mengarah ke kategori *{best_category}*."
                if is_fallback
                else f"**Heuristik Lokal**: mendeteksi sinyal kata kunci kategori *{best_category}* (skor {best_score})."
            )
        urgency = infer_urgency(text, str(result.get("category", "other")), str(result.get("urgency", "P3")))
        result["ai_suggested_urgency"] = urgency["suggested"]
        result["ai_urgency_conf"] = urgency["confidence"]
        result["needs_review"] = bool((result["ai_confidence"] or 0.0) < REVIEW_THRESHOLD or urgency["escalate"])

    result["ai_rationale"] = rationale
    result["ai_model_version"] = HEURISTIC_MODEL_VERSION
    result["ai_provider"] = provider
    result["triage_status"] = triage_status
    result["laya_advice"] = build_local_advice(
        result,
        model_version=HEURISTIC_MODEL_VERSION,
        provider=provider,
        rationale=rationale,
        fallback_reason=laya_reason if is_fallback else None,
    )
    return result


async def classify(ticket: Mapping[str, Any], is_sos: bool | None = None) -> dict[str, Any]:
    """Generate non-blocking AI or local fallback triage suggestions for a ticket copy."""
    from backend.app.triage import laya_client

    result = dict(ticket)
    sos = (
        (
            str(result.get("category", "other")).lower() == "sos"
            or str(result.get("urgency_source") or "").lower() == "sos"
        )
        if is_sos is None
        else is_sos
    )
    laya_result, laya_reason = await laya_client.coalesced_laya_classify(
        result,
        is_sos=sos,
        single_fn=laya_client.try_laya_classify,
        batch_fn=laya_client.try_laya_batch_classify,
    )
    if laya_result is not None:
        result.update(laya_result)
        return result
    return _apply_heuristic_fallback(result, is_sos=sos, laya_reason=laya_reason)


async def cluster(
    ticket: Mapping[str, Any],
    neighbours: list[Mapping[str, Any]],
    *,
    radius_m: float | None = None,
    eps_m: float | None = None,
    window_minutes: int | None = None,
    min_samples: int = 2,
) -> list[str]:
    """Run spatio-temporal DBSCAN peer linking for one ticket against candidate neighbours."""
    from backend.app.triage.clustering import cluster_ticket

    effective_eps = float(eps_m if eps_m is not None else (radius_m if radius_m is not None else 150.0))
    effective_window = int(window_minutes if window_minutes is not None else 30)
    assignment = await cluster_ticket(
        ticket,
        neighbours,
        eps_m=effective_eps,
        window_minutes=effective_window,
        min_samples=int(min_samples),
    )
    if assignment is None:
        return []
    if isinstance(ticket, MutableMapping):
        ticket["cluster_id"] = assignment["cluster_id"]
        ticket["cluster_meta"] = assignment["cluster_meta"]
    return [pid for pid in assignment["cluster_meta"]["peer_ids"] if pid != ticket.get("id")]
