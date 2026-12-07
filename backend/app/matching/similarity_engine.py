"""Composite 4-tier semantic alignment & recommendation scorer."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping, Sequence

from .concept_ontology import DOMAIN_LABELS, SUBCONCEPT_LABELS, extract_semantic_profile, extract_ticket_signals
from .text_normalizer import MATCHER_VERSION
from .tfidf_cosine import batch_tfidf_cosines, fuzzy_stem_match

STRONG_THRESHOLD = 0.45
RECOMMEND_THRESHOLD = 0.28
ADJACENT_THRESHOLD = 0.15


def _score_band(score: float) -> str:
    return "strong" if score >= STRONG_THRESHOLD else ("moderate" if score >= 0.22 else "low")


def _recommendation_tier(score: float, *, excluded_by_preference: bool) -> str:
    if excluded_by_preference:
        return "excluded"
    if score >= STRONG_THRESHOLD:
        return "recommended"
    if score >= RECOMMEND_THRESHOLD:
        return "relevant"
    return "adjacent" if score >= ADJACENT_THRESHOLD else "unrelated"


def _caption_text(
    *,
    recommended: bool,
    excluded_by_preference: bool,
    score: float,
    profession: str,
    best_dom: str,
    shared_sub: list[str],
    fuzzy_hits: list[str],
) -> str:
    if excluded_by_preference:
        return "Dikecualikan berdasarkan preferensi minat yang Anda nonaktifkan."
    if not recommended:
        return "Laporan komunitas umum di area Anda."
    prof_label = profession.strip() or DOMAIN_LABELS.get(best_dom) or "Minat Anda"
    detail = (
        SUBCONCEPT_LABELS.get(shared_sub[0])
        if shared_sub
        else (
            DOMAIN_LABELS.get(best_dom)
            or (f"Kata kunci {', '.join(fuzzy_hits[:2])}" if fuzzy_hits else "Profil minat Anda")
        )
    )
    return f"Direkomendasikan untuk {prof_label} ({round(score * 100)}%, {detail})"


def score_ticket_against_profiles(
    ticket: Mapping[str, Any],
    profiles: Sequence[Mapping[str, Any]],
) -> list[dict[str, Any]]:
    """Score one ticket against N user semantic profiles in one vectorized pass."""
    t_sig = extract_ticket_signals(ticket)
    char_cosines, word_cosines = batch_tfidf_cosines(
        t_sig["expanded_document"],
        [str(p.get("expanded_document") or "") for p in profiles],
    )
    t_domains, t_sub, t_stems = t_sig["domain_scores"], set(t_sig["subconcepts"]), t_sig["stems"]

    results: list[dict[str, Any]] = []
    for prof, c_cos, w_cos in zip(profiles, char_cosines, word_cosines):
        u_domains, u_sub = prof.get("domain_scores") or {}, set(prof.get("subconcepts") or ())
        pos_stems, neg_stems = list(prof.get("positive_stems") or ()), set(prof.get("negated_stems") or ())
        excl_domains = set(prof.get("excluded_domains") or ())

        domain_pairs = {
            d: min(float(u_domains.get(d, 0.0)), float(t_domains.get(d, 0.0))) for d in DOMAIN_LABELS if d in u_domains
        }
        matched_domains = [d for d, val in sorted(domain_pairs.items(), key=lambda kv: -kv[1]) if val >= 0.45]
        best_dom = max(domain_pairs, key=lambda k: domain_pairs[k], default="")
        domain_score = domain_pairs.get(best_dom, 0.0)
        shared_sub = sorted(u_sub & t_sub)
        sub_score = min(1.0, len(shared_sub) * 0.6) if shared_sub else 0.0
        fuzzy_score, fuzzy_hits = fuzzy_stem_match(pos_stems, t_stems)

        excluded_dom = t_sig["effective_category"] in excl_domains or any(
            float(t_domains.get(d, 0.0)) >= 0.65 for d in excl_domains
        )
        excluded_neg = bool(neg_stems & set(t_stems))
        excluded_by_pref = bool(excluded_dom or excluded_neg)
        penalty = (0.45 if excluded_dom else 0.0) + (0.35 if excluded_neg else 0.0)

        tfidf_blend = 0.55 * w_cos + 0.45 * c_cos
        lexical_signal = 0.65 * fuzzy_score + 0.35 * tfidf_blend
        ontology_blend = 0.34 * domain_score + 0.28 * fuzzy_score + 0.20 * tfidf_blend + 0.18 * sub_score
        adaptive_lexical = 0.72 * lexical_signal + 0.28 * max(domain_score, sub_score)
        raw_score = max(ontology_blend, adaptive_lexical)
        if u_sub and t_sub and not shared_sub and fuzzy_score < 0.35:
            raw_score *= 0.85
        total = round(max(0.0, min(1.0, raw_score - penalty)), 4)
        recommended = (not excluded_by_pref) and total >= RECOMMEND_THRESHOLD

        reasons: list[str] = []
        if domain_score >= 0.45 and best_dom in DOMAIN_LABELS:
            reasons.append(f"Profesi/Minat cocok domain {DOMAIN_LABELS[best_dom]}")
        if shared_sub:
            reasons.append(f"Subtopik selaras: {SUBCONCEPT_LABELS.get(shared_sub[0], shared_sub[0])}")
        if fuzzy_hits:
            reasons.append(f"Kecocokan adaptif: {', '.join(fuzzy_hits[:4])}")
        elif c_cos >= 0.25:
            reasons.append("Kemiripan morfologi karakter tinggi")
        if excluded_by_pref:
            reasons.append("Penyesuaian pengecualian minat aktif")

        profession = str(prof.get("normalized_profession") or "")
        results.append(
            {
                "score": total,
                "band": _score_band(total),
                "recommendation_tier": _recommendation_tier(total, excluded_by_preference=excluded_by_pref),
                "recommended": recommended,
                "auto_offer_eligible": (not excluded_by_pref) and total >= 0.35,
                "excluded_by_preference": excluded_by_pref,
                "matched_domains": matched_domains,
                "matched_concepts": shared_sub,
                "matched_terms": fuzzy_hits[:6],
                "domain_score": round(domain_score, 4),
                "fuzzy_score": round(fuzzy_score, 4),
                "tfidf_score": round(tfidf_blend, 4),
                "subconcept_score": round(sub_score, 4),
                "penalty": round(penalty, 4),
                "reasons": reasons,
                "notification_caption": _caption_text(
                    recommended=recommended,
                    excluded_by_preference=excluded_by_pref,
                    score=total,
                    profession=profession.title() if profession else "",
                    best_dom=best_dom,
                    shared_sub=shared_sub,
                    fuzzy_hits=fuzzy_hits,
                ),
                "matcher_version": MATCHER_VERSION,
            }
        )
    return results


_USER_TICKET_SCORE_CACHE: dict[tuple[Any, ...], dict[str, Any]] = {}


def _clone_score(item: Mapping[str, Any]) -> dict[str, Any]:
    return {
        **item,
        "matched_domains": list(item.get("matched_domains") or ()),
        "matched_concepts": list(item.get("matched_concepts") or ()),
        "matched_terms": list(item.get("matched_terms") or ()),
        "reasons": list(item.get("reasons") or ()),
    }


def score_ticket_for_user(ticket: Mapping[str, Any], user: Mapping[str, Any]) -> dict[str, Any]:
    key = (
        str(ticket.get("id") or ""),
        int(ticket.get("_revision") or 0),
        str(ticket.get("updated_at") or ""),
        str(ticket.get("title") or ""),
        str(ticket.get("description") or ""),
        str(ticket.get("category") or ""),
        str(ticket.get("effective_category") or ""),
        str(user.get("id") or ""),
        str(user.get("profession") or ""),
        str(user.get("interest_text") or ""),
        str(user.get("survey_updated_at") or user.get("survey_completed_at") or ""),
        tuple(sorted(str(x) for x in (user.get("excluded_domains") or ()))),
        MATCHER_VERSION,
    )
    if (cached := _USER_TICKET_SCORE_CACHE.get(key)) is not None:
        return _clone_score(cached)
    stored = user.get("survey_profile")
    profile = (
        stored
        if isinstance(stored, Mapping) and stored.get("expanded_document")
        else extract_semantic_profile(str(user.get("profession") or ""), str(user.get("interest_text") or ""))
    )
    computed = score_ticket_against_profiles(ticket, [profile])[0]
    if len(_USER_TICKET_SCORE_CACHE) >= 4096:
        _USER_TICKET_SCORE_CACHE.clear()
    _USER_TICKET_SCORE_CACHE[key] = _clone_score(computed)
    return computed
