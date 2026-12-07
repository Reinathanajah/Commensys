"""Vectorized char/word TF-IDF cosine, small-corpus guard, and asymmetric fuzzy stem coverage."""

from __future__ import annotations

from collections import Counter
from difflib import SequenceMatcher
import math
import re
from collections.abc import Sequence

try:
    from sklearn.feature_extraction.text import TfidfVectorizer
    from sklearn.metrics.pairwise import cosine_similarity
except ImportError:  # pragma: no cover
    TfidfVectorizer = None
    cosine_similarity = None

_WORD_RE = re.compile(r"[a-z0-9]+")
_SUBLINEAR_VEC_CACHE: dict[tuple[str, str], tuple[dict[str, float], float]] = {}


def _sublinear_vec(text: str, kind: str) -> tuple[dict[str, float], float]:
    cache_key = (kind, text)
    if (cached := _SUBLINEAR_VEC_CACHE.get(cache_key)) is not None:
        return cached
    counts: Counter[str] = Counter()
    lowered = text.lower()
    if kind == "word":
        toks = _WORD_RE.findall(lowered)
        for idx, tok in enumerate(toks):
            counts[tok] += 1
            if idx + 1 < len(toks):
                counts[f"{tok} {toks[idx + 1]}"] += 1
    else:
        for word in lowered.split():
            padded = f" {word} "
            limit = len(padded)
            for n in (3, 4, 5):
                if limit >= n:
                    for i in range(limit - n + 1):
                        counts[padded[i : i + n]] += 1
    weights = {k: 1.0 + math.log(v) for k, v in counts.items()}
    norm = math.sqrt(sum(val * val for val in weights.values())) or 1.0
    if len(_SUBLINEAR_VEC_CACHE) >= 2048:
        _SUBLINEAR_VEC_CACHE.clear()
    _SUBLINEAR_VEC_CACHE[cache_key] = (weights, norm)
    return weights, norm


def _exact_sublinear_cosines(ticket_doc: str, user_docs: Sequence[str], kind: str) -> list[float]:
    t_w, t_norm = _sublinear_vec(ticket_doc, kind)
    out: list[float] = []
    for doc in user_docs:
        u_w, u_norm = _sublinear_vec(doc if doc.strip() else "__empty__", kind)
        dot = sum(t_w[k] * u_w[k] for k in t_w if k in u_w)
        out.append(float(dot / (t_norm * u_norm)) if dot else 0.0)
    return out


def _fallback_char_ngram_cosines(target: str, docs: Sequence[str]) -> list[float]:
    def _vec(text: str) -> Counter[str]:
        s = f" {text} "
        return Counter(s[i : i + n] for n in (3, 4) for i in range(max(0, len(s) - n + 1)))

    v0 = _vec(target)
    n0 = math.sqrt(sum(v * v for v in v0.values())) or 1.0
    out: list[float] = []
    for doc in docs:
        v1 = _vec(doc)
        n1 = math.sqrt(sum(v * v for v in v1.values())) or 1.0
        dot = sum(v0[k] * v1[k] for k in set(v0) & set(v1))
        out.append(float(dot / (n0 * n1)) if dot else 0.0)
    return out


def batch_tfidf_cosines(ticket_doc: str, user_docs: Sequence[str]) -> tuple[list[float], list[float]]:
    if not user_docs:
        return [], []
    if not ticket_doc.strip():
        return [0.0] * len(user_docs), [0.0] * len(user_docs)
    if TfidfVectorizer is None or cosine_similarity is None:
        ch = _fallback_char_ngram_cosines(ticket_doc, user_docs)
        return ch, ch
    use_idf = len(user_docs) + 1 >= 4
    if not use_idf:
        return _exact_sublinear_cosines(ticket_doc, user_docs, "char"), _exact_sublinear_cosines(
            ticket_doc, user_docs, "word"
        )
    corpus = [ticket_doc, *[d if d.strip() else "__empty__" for d in user_docs]]
    char_vec = TfidfVectorizer(analyzer="char_wb", ngram_range=(3, 5), sublinear_tf=True, use_idf=True)
    word_vec = TfidfVectorizer(token_pattern=r"[a-z0-9]+", ngram_range=(1, 2), sublinear_tf=True, use_idf=True)  # noqa: S106
    char_mat = char_vec.fit_transform(corpus)
    word_mat = word_vec.fit_transform(corpus)
    char_sims = [float(x) for x in cosine_similarity(char_mat[0:1], char_mat[1:])[0]]
    word_sims = [float(x) for x in cosine_similarity(word_mat[0:1], word_mat[1:])[0]]
    return char_sims, word_sims


def _token_pair_similarity(u_tok: str, t_tok: str) -> float:
    if u_tok == t_tok:
        return 1.0
    if len(u_tok) >= 5 and len(t_tok) >= 5 and u_tok[:5] == t_tok[:5]:
        return 0.85
    if len(u_tok) >= 4 and len(t_tok) >= 4 and abs(len(t_tok) - len(u_tok)) <= 3:
        return SequenceMatcher(None, u_tok, t_tok).ratio()
    return 0.0


def fuzzy_stem_match(user_stems: Sequence[str], ticket_stems: Sequence[str]) -> tuple[float, list[str]]:
    """Compute bounded asymmetric containment coverage between user stems and incident stems."""
    if not user_stems or not ticket_stems:
        return 0.0, []
    u_unique = list(dict.fromkeys(user_stems))
    t_unique = list(dict.fromkeys(ticket_stems))
    hits: list[str] = []
    best_sum = 0.0
    for u_tok in u_unique:
        if u_tok in t_unique:
            hits.append(u_tok)
            best_sum += 1.0
            continue
        if len(u_tok) < 4:
            continue
        best_ratio = max((_token_pair_similarity(u_tok, t_tok) for t_tok in t_unique), default=0.0)
        if best_ratio >= 0.80:
            hits.append(u_tok)
            best_sum += best_ratio
    denom = max(1.0, float(min(len(u_unique), 4)))
    coverage = min(1.0, best_sum / denom)
    return coverage, hits
