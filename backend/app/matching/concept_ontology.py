"""Semantic profile extraction and incident signal builders across the full spectrum."""

from __future__ import annotations

from typing import Any
from collections.abc import Iterable, Mapping

from .ontology_lexicon import DOMAIN_LABELS, DOMAIN_TERMS, SUBCONCEPT_LABELS, SUBCONCEPT_TERMS
from .text_normalizer import MATCHER_VERSION, analyze_text_clauses, normalize_text, stem_token, tokenize_and_stem

__all__ = [
    "DOMAIN_LABELS",
    "SUBCONCEPT_LABELS",
    "extract_phrase_signals",
    "extract_semantic_profile",
    "extract_ticket_signals",
]

# Format: (phrase_substrings, domain_boosts, domain_dampens, subconcept_hits)
_PHRASE_RULES: tuple[tuple[tuple[str, ...], dict[str, float], dict[str, float], tuple[str, ...]], ...] = (
    (
        ("luka bakar", "terbakar kulit", "kena air panas"),
        {"medical": 1.15},
        {"fire": 0.65},
        ("trauma_first_aid",),
    ),
    (
        ("penyakit kaki", "sakit kaki", "cedera kaki", "patah tulang", "keseleo kaki", "nyeri lutut", "sendi kaki"),
        {"medical": 1.1},
        {},
        ("orthopedic_limb",),
    ),
    (
        ("sesak napas", "nyeri dada", "serangan jantung", "henti jantung", "tidak sadar"),
        {"medical": 1.15},
        {},
        ("cardiorespiratory",),
    ),
    (
        ("sakit gigi", "gigi berlubang", "sakit mata", "telinga berdengung"),
        {"medical": 1.0},
        {},
        ("dental_ent_vision",),
    ),
    (
        ("ibu hamil", "mau melahirkan", "persalinan", "kejang anak", "bayi demam"),
        {"medical": 1.1},
        {},
        ("maternal_pediatric",),
    ),
    (
        ("lansia jatuh", "gejala stroke", "kursi roda", "disabilitas", "pendamping lansia"),
        {"medical": 1.0},
        {},
        ("geriatric_mobility",),
    ),
    (
        ("serangan panik", "krisis mental", "trauma psikis", "konseling darurat"),
        {"medical": 0.9},
        {},
        ("psychosocial_care",),
    ),
    (
        ("korsleting listrik", "panel listrik", "kabel putus", "tiang listrik", "trafo meledak"),
        {"fire": 0.85, "facility": 0.9},
        {},
        ("electrical_fire", "utility_infra"),
    ),
    (
        ("gas bocor", "kebocoran gas", "tabung lpg", "bau gas", "limbah kimia"),
        {"fire": 0.95, "facility": 0.75},
        {},
        ("hazmat_gas",),
    ),
    (
        ("pipa bocor", "pohon tumbang", "banjir bandang", "tanah longsor", "air bersih"),
        {"facility": 1.0, "accident": 0.5},
        {},
        ("utility_infra", "disaster_weather"),
    ),
    (
        ("gigitan ular", "ular masuk", "evakuasi ular", "sarang tawon", "biawak masuk", "hewan buas"),
        {"accident": 0.85, "security": 0.45},
        {},
        ("wildlife_hazard", "rescue_transport"),
    ),
    (
        ("tindak kekerasan", "anak hilang", "orang hilang", "begal motor", "pencurian bersenjata"),
        {"security": 1.1},
        {},
        ("public_safety",),
    ),
    (
        ("kecelakaan motor", "kecelakaan mobil", "korban terjepit", "mobil derek", "butuh ambulans"),
        {"accident": 1.1},
        {},
        ("rescue_transport",),
    ),
)


def extract_phrase_signals(normalized_text: str) -> dict[str, Any]:
    """Detect multi-word Indonesian contextual phrases and disambiguation adjustments."""
    text = f" {normalize_text(normalized_text)} "
    if len(text.strip()) < 3:
        return {"matched_phrases": [], "domain_adjustments": {}, "subconcepts": []}

    matched_phrases: list[str] = []
    domain_adjustments: dict[str, float] = {}
    subconcepts: list[str] = []

    for triggers, boosts, dampens, concepts in _PHRASE_RULES:
        hit = next((phrase for phrase in triggers if f" {phrase} " in text), None)
        if hit is None:
            continue
        matched_phrases.append(hit)
        for dom, weight in boosts.items():
            domain_adjustments[dom] = domain_adjustments.get(dom, 0.0) + weight
        for dom, penalty in dampens.items():
            domain_adjustments[dom] = domain_adjustments.get(dom, 0.0) - penalty
        subconcepts.extend(concepts)

    return {
        "matched_phrases": matched_phrases,
        "domain_adjustments": domain_adjustments,
        "subconcepts": list(dict.fromkeys(subconcepts)),
    }


_LAYA_NOISE_TOKENS: frozenset[str] = frozenset(
    {
        "fallback",
        "heuristik",
        "operator",
        "verifikasi",
        "manual",
        "tombol",
        "menunggu",
        "prioritas",
        "peninjauan",
        "mode",
        "lokal",
        "sinyal",
        "kategori",
        "mencukupi",
    }
)


def _score_domains_from_stems(
    stems: Iterable[str],
    phrase_adjustments: Mapping[str, float] | None = None,
) -> dict[str, float]:
    totals = dict.fromkeys(DOMAIN_TERMS, 0.0)
    for tok in stems:
        st = stem_token(tok)
        for domain, weights in DOMAIN_TERMS.items():
            if st in weights:
                totals[domain] += weights[st]
    for dom, delta in (phrase_adjustments or {}).items():
        if dom in totals:
            totals[dom] = max(0.0, totals[dom] + float(delta))
    peak = max(totals.values(), default=0.0)
    if peak <= 0.0:
        return dict.fromkeys(DOMAIN_TERMS, 0.0)
    return {domain: round(min(1.0, score / max(1.0, peak)), 4) for domain, score in totals.items()}


def _detect_subconcepts(stems: Iterable[str], phrase_concepts: Iterable[str] = ()) -> list[str]:
    stem_set = {stem_token(tok) for tok in stems}
    phrase_set = set(phrase_concepts)
    scored: list[tuple[int, str]] = []
    for name, terms in SUBCONCEPT_TERMS.items():
        hits = sum(1 for t in set(terms) if t in stem_set)
        if name in phrase_set:
            hits += 2
        if hits >= 2 or (name != "trauma_first_aid" and any(t in stem_set for t in terms[:4])):
            scored.append((hits, name))
    scored.sort(key=lambda pair: (-pair[0], pair[1]))
    return [name for _, name in scored]


def extract_semantic_profile(profession: str, interest_text: str) -> dict[str, Any]:
    """Build normalized hybrid profile from user profession and free-text interest."""
    prof_norm = normalize_text(profession)
    prof_stems = list(dict.fromkeys(tokenize_and_stem(profession, drop_stopwords=False)))
    clause_info = analyze_text_clauses(interest_text)
    pos_stems = list(dict.fromkeys([*prof_stems, *clause_info["positive_stems"]]))
    neg_stems = clause_info["negated_stems"]

    phrase_info = extract_phrase_signals(f"{prof_norm} {clause_info['normalized']}")
    domain_scores = _score_domains_from_stems(pos_stems, phrase_info["domain_adjustments"])
    neg_domain_scores = _score_domains_from_stems(neg_stems)
    excluded_domains = [d for d, val in neg_domain_scores.items() if val >= 0.5 and domain_scores.get(d, 0.0) < val]
    subconcepts = _detect_subconcepts(pos_stems, phrase_info["subconcepts"])

    active_labels = [DOMAIN_LABELS[d] for d, v in domain_scores.items() if v >= 0.45]
    expanded_parts = [*prof_stems, *pos_stems, *subconcepts]
    for dom, val in domain_scores.items():
        if val >= 0.5:
            expanded_parts.append(dom)
    return {
        "matcher_version": MATCHER_VERSION,
        "normalized_profession": prof_norm,
        "normalized_interest": clause_info["normalized"],
        "profession_stems": prof_stems,
        "positive_stems": pos_stems,
        "negated_stems": neg_stems,
        "domain_scores": domain_scores,
        "subconcepts": subconcepts,
        "matched_phrases": phrase_info["matched_phrases"],
        "excluded_domains": excluded_domains,
        "detected_labels": active_labels or ["Koordinasi Umum"],
        "expanded_document": " ".join(expanded_parts).strip(),
    }


def extract_ticket_signals(ticket: Mapping[str, Any]) -> dict[str, Any]:
    """Extract normalized card signals across title, description, media transcripts, and AI advice."""
    primary_parts = [
        str(ticket.get(k) or "").strip()
        for k in ("title", "description", "voice_transcript", "media_context_summary", "location_name")
        if str(ticket.get(k) or "").strip()
    ]
    raw_rationale = str(ticket.get("ai_rationale") or "").strip()
    if raw_rationale:
        clean_rationale_tokens = [
            tok for tok in tokenize_and_stem(raw_rationale, drop_stopwords=True) if tok not in _LAYA_NOISE_TOKENS
        ]
        if clean_rationale_tokens:
            primary_parts.append(" ".join(clean_rationale_tokens))
    combined = " ".join(primary_parts)

    raw_cat = str(ticket.get("category") or "other").strip().lower()
    ai_cat = str(ticket.get("ai_category") or "").strip().lower()
    eff_cat = ai_cat if ai_cat and ai_cat not in {"other", "sos"} else raw_cat

    phrase_info = extract_phrase_signals(combined)
    stems = list(dict.fromkeys(tokenize_and_stem(combined, drop_stopwords=True)))
    domain_scores = _score_domains_from_stems([*stems, eff_cat, raw_cat], phrase_info["domain_adjustments"])
    if eff_cat in domain_scores:
        domain_scores[eff_cat] = max(domain_scores[eff_cat], 0.85)
    subconcepts = _detect_subconcepts(stems, phrase_info["subconcepts"])
    expanded_doc = " ".join([*stems, eff_cat, *subconcepts]).strip()
    return {
        "effective_category": eff_cat,
        "stems": stems,
        "domain_scores": domain_scores,
        "subconcepts": subconcepts,
        "matched_phrases": phrase_info["matched_phrases"],
        "expanded_document": expanded_doc,
        "raw_normalized": normalize_text(combined),
    }
