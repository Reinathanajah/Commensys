"""Laya SystemOne score calibration, hybrid facility rescue, and response normalization."""

from __future__ import annotations

import math
import re
from typing import Any
from collections.abc import Mapping

from backend.app.incident_workflow import now_iso
from backend.app.triage.ai_pipeline import heuristic_scores, infer_urgency
from backend.app.triage.laya_systemone_schema import looks_like_facility_maintenance

TEMPERATURE_SCALE = 1.65
_VALID_CATEGORIES = frozenset({"medical", "accident", "fire", "security", "facility", "other"})
_URGENCY_RANK = {"P1": 1, "P2": 2, "P3": 3, "P4": 4}
_HTML_TAG_RE = re.compile(r"<[^>]+>")
_INTERNAL_ERR_RE = re.compile(
    r"\(\s*(?:laya_error|ssrf_blocked|classify_exception|http_?\d{3}|\d{3})[^)]*\)", re.IGNORECASE
)
_FALLBACK_PREFIX_RE = re.compile(
    r"^(?:\*\*\s*)?(?:mode\s+)?fallback\s+heuristik(?:\s*\*\*)?\s*(?:\([^)]*\))?\s*:?\s*", re.IGNORECASE
)
_HEURISTIC_PREFIX_RE = re.compile(r"^(?:\*\*\s*)?heuristik\s+lokal(?:\s*\*\*)?\s*:?\s*", re.IGNORECASE)
_ITALIC_TERMS_RE = re.compile(
    r"(?<!\*)\b(medical|facility|fire|security|traffic|accident|emergency|critical|other|non-binding|fallback|heuristic|broadcast|acknowledged|resolved|sos)\b(?!\*)",
    re.IGNORECASE,
)


def clamp_conf(value: Any) -> float | None:
    try:
        parsed = float(value)
    except (TypeError, ValueError):
        return None
    return round(min(1.0, max(0.0, parsed)), 4) if math.isfinite(parsed) else None


def margin_needs_review(block: Mapping[str, Any]) -> bool:
    probs = block.get("probabilities")
    if not isinstance(probs, Mapping) or len(probs) < 2:
        return False
    scores = sorted((float(v) for v in probs.values() if isinstance(v, (int, float))), reverse=True)
    return len(scores) >= 2 and (scores[0] - scores[1]) < 0.15


def _calibrate_from_probabilities(probs: Mapping[str, Any], choice: Any) -> float | None:
    scaled: dict[str, float] = {}
    for k, v in probs.items():
        if isinstance(v, (int, float)) and math.isfinite(float(v)) and float(v) > 0.0:
            scaled[str(k)] = float(v) ** (1.0 / TEMPERATURE_SCALE)
    total = sum(scaled.values())
    if total <= 0.0:
        return None
    if isinstance(choice, str) and choice in scaled:
        return round(scaled[choice] / total, 4)
    return round(max(scaled.values()) / total, 4)


def resolve_calibrated_confidence(
    sysone: Mapping[str, Any], raw: Mapping[str, Any], ai_category: str | None
) -> float | None:
    """Use normalized margin confidence when present; temper raw T=1.0 answer_confidence otherwise."""
    explicit_conf = sysone.get("confidence")
    if explicit_conf is not None:
        return clamp_conf(explicit_conf)
    probs = sysone.get("probabilities")
    if isinstance(probs, Mapping) and probs:
        cal = _calibrate_from_probabilities(probs, sysone.get("choice"))
        if cal is not None:
            return cal
    ans_conf = clamp_conf(sysone.get("answer_confidence"))
    if ans_conf is not None:
        return clamp_conf(ans_conf ** (1.0 / TEMPERATURE_SCALE)) if ans_conf < 0.85 else round(ans_conf * 0.92, 4)
    flat_conf = raw.get("ai_confidence", raw.get("confidence", raw.get("score")))
    parsed = clamp_conf(flat_conf)
    if parsed is None and ai_category is not None:
        return 0.05
    return parsed


def apply_hybrid_facility_guard(
    ai_category: str,
    ticket: Mapping[str, Any],
    text_blob: str,
    sysone: Mapping[str, Any],
    ai_confidence: float | None,
    needs_review: bool,
) -> tuple[str, bool]:
    """Compensate Laya zero-shot 0%-F1 blind spot on facility infrastructure & over-triggered medical/security."""
    scores = heuristic_scores(text_blob)
    acute_max = max(scores.get(c, 0.0) for c in ("fire", "medical", "accident", "security"))
    if looks_like_facility_maintenance(text_blob) and acute_max == 0.0:
        fac_score = scores.get("facility", 0.0)
        ticket_is_facility = str(ticket.get("category") or "").strip().lower() == "facility"
        uncertain = margin_needs_review(sysone) or (ai_confidence or 0.0) < 0.65
        if ai_category == "other" and (ticket_is_facility or fac_score >= 0.25):
            return "facility", True
        if (fac_score >= 0.25 or ticket_is_facility) and (ai_category == "medical" or uncertain):
            return "facility", True
    if ai_category in ("medical", "security") and scores.get(ai_category, 0.0) == 0.0:
        if (ai_confidence or 0.0) < 0.55 or margin_needs_review(sysone):
            needs_review = True
    return ai_category, needs_review


def extract_usage_and_routing(raw: Mapping[str, Any]) -> dict[str, Any]:
    """Capture truncation, dropped state tokens, truncated questions, and routing metadata from SystemOne."""
    raw_usage = raw.get("usage")
    usage: Mapping[str, Any] = raw_usage if isinstance(raw_usage, Mapping) else {}
    raw_routing = raw.get("routing")
    routing: Mapping[str, Any] = raw_routing if isinstance(raw_routing, Mapping) else {}
    try:
        dropped = max(0, int(usage.get("state_tokens_dropped") or 0))
    except (TypeError, ValueError):
        dropped = 0
    raw_tq = usage.get("truncated_questions")
    trunc_q = [str(q) for q in raw_tq] if isinstance(raw_tq, list) else []
    return {
        "truncated": bool(usage.get("truncated", False)) or dropped > 0 or bool(trunc_q),
        "state_tokens_dropped": dropped,
        "truncated_questions": trunc_q,
        "routing_model": str(routing.get("model") or "").strip() or None,
        "routing_repo": str(routing.get("repo") or "").strip() or None,
    }


def sanitize_rationale(value: Any) -> str | None:
    if not isinstance(value, str):
        return None
    cleaned = " ".join(_HTML_TAG_RE.sub("", value).split()).strip()
    return cleaned[:600] if cleaned else None


def format_display_rationale(value: Any, *, is_fallback: bool = False) -> str | None:
    """Format AI/fallback rationale cleanly for App & CAD without raw HTTP error codes."""
    cleaned = sanitize_rationale(value)
    if not cleaned:
        return None
    text = _INTERNAL_ERR_RE.sub("", cleaned)
    text = re.sub(r"\s+([:.,;])", r"\1", text).strip()
    m_fb = _FALLBACK_PREFIX_RE.match(text)
    m_hl = _HEURISTIC_PREFIX_RE.match(text) if not m_fb else None
    prefix = ""
    if m_fb or is_fallback:
        rest = text[m_fb.end() :].strip() if m_fb else text
        prefix = "**Fallback Heuristik**: " if rest else "**Fallback Heuristik**"
        text = rest
    elif m_hl:
        prefix = "**Heuristik Lokal**: "
        text = text[m_hl.end() :].strip()
    text = _ITALIC_TERMS_RE.sub(lambda m: f"*{'SOS' if m.group(1).lower() == 'sos' else m.group(1).lower()}*", text)
    return (prefix + text).strip()[:600]


def _extract_systemone_block(raw: Mapping[str, Any]) -> Mapping[str, Any]:
    answers = raw.get("answers")
    cat = answers.get("category") if isinstance(answers, Mapping) else None
    return cat if isinstance(cat, Mapping) else {}


def normalize_laya_response(raw: Mapping[str, Any], ticket: Mapping[str, Any], *, is_sos: bool) -> dict[str, Any]:
    sysone = _extract_systemone_block(raw)
    meta = extract_usage_and_routing(raw)
    truncated = meta["truncated"]
    raw_cat = (
        sysone.get("choice")
        or raw.get("ai_category")
        or raw.get("category")
        or raw.get("prediction")
        or raw.get("predicted_category")
        or raw.get("label")
    )
    needs_review = bool(raw.get("needs_review", False)) or truncated or margin_needs_review(sysone)
    text_blob = " ".join(
        str(ticket.get(k) or "").strip()
        for k in ("title", "description", "voice_transcript", "media_context_summary")
        if ticket.get(k)
    ).strip()

    if is_sos:
        ai_category: str | None = None
        needs_review = True
    elif isinstance(raw_cat, str) and raw_cat.strip().lower() in _VALID_CATEGORIES:
        ai_category = raw_cat.strip().lower()
    else:
        ai_category = "other"
        needs_review = True

    ai_confidence = resolve_calibrated_confidence(sysone, raw, ai_category)
    if not is_sos and ai_category is not None:
        ai_category, needs_review = apply_hybrid_facility_guard(
            ai_category, ticket, text_blob, sysone, ai_confidence, needs_review
        )
    if ai_confidence is not None and ai_confidence < 0.5:
        needs_review = True

    current_urgency = str(ticket.get("urgency") or ("P1" if is_sos else "P3")).upper()
    if current_urgency not in _URGENCY_RANK:
        current_urgency = "P3"
    raw_urg = raw.get("ai_suggested_urgency") or raw.get("suggested_urgency")
    if isinstance(raw_urg, str) and raw_urg.strip().upper() in _URGENCY_RANK:
        cand_urg = raw_urg.strip().upper()
    else:
        cand_urg = infer_urgency(text_blob, ai_category or str(ticket.get("category") or "other"), current_urgency)[
            "suggested"
        ]
    ai_suggested_urgency = current_urgency if _URGENCY_RANK[cand_urg] > _URGENCY_RANK[current_urgency] else cand_urg
    if _URGENCY_RANK[ai_suggested_urgency] < _URGENCY_RANK[current_urgency]:
        needs_review = True

    ai_urgency_conf = clamp_conf(raw.get("ai_urgency_conf", raw.get("urgency_conf")))
    raw_rat = (
        sysone.get("rationale")
        or raw.get("ai_rationale")
        or raw.get("rationale")
        or raw.get("reason")
        or raw.get("explanation")
        or raw.get("summary")
        or raw.get("advice")
    )
    rationale = format_display_rationale(raw_rat, is_fallback=False)
    if rationale is None and ai_category is not None:
        pct = int(round((ai_confidence or 0.0) * 100))
        rationale = f"Klasifikasi Laya *SystemOne*: *{ai_category}* ({pct}%)."
    if truncated and rationale and "terpotong" not in rationale.lower():
        rationale = (rationale + " [Konteks terpotong - verifikasi operator]")[:600]
    model_version = (
        str(
            raw.get("model_version") or raw.get("ai_model_version") or raw.get("model") or "laya-systemone-v0.1"
        ).strip()[:80]
        or "laya-systemone-v0.1"
    )
    advice = {
        "category": ai_category,
        "confidence": ai_confidence,
        "suggested_urgency": ai_suggested_urgency,
        "urgency_conf": ai_urgency_conf,
        "rationale": rationale,
        "model_version": model_version,
        "provider": "laya_private",
        "truncated": truncated,
        "state_tokens_dropped": meta["state_tokens_dropped"],
        "truncated_questions": meta["truncated_questions"],
        "routing_model": meta["routing_model"],
        "analyzed_at": now_iso(),
    }
    return {
        "ai_category": ai_category,
        "ai_confidence": ai_confidence,
        "ai_suggested_urgency": ai_suggested_urgency,
        "ai_urgency_conf": ai_urgency_conf,
        "ai_rationale": rationale,
        "ai_model_version": model_version,
        "ai_provider": "laya_private",
        "triage_status": "completed",
        "needs_review": needs_review or (ai_category is None),
        "laya_advice": advice,
    }


def build_local_advice(
    classified: Mapping[str, Any],
    *,
    model_version: str,
    provider: str,
    rationale: str,
    fallback_reason: str | None = None,
) -> dict[str, Any]:
    return {
        "category": classified.get("ai_category"),
        "confidence": classified.get("ai_confidence"),
        "suggested_urgency": classified.get("ai_suggested_urgency"),
        "urgency_conf": classified.get("ai_urgency_conf"),
        "rationale": rationale,
        "model_version": model_version,
        "provider": provider,
        "fallback_reason": fallback_reason,
        "analyzed_at": now_iso(),
    }
