"""Adaptive Indonesian-English text normalization, typo repair, nasal stemming, and clause negation."""

from __future__ import annotations

import re
import unicodedata
from typing import Any

MATCHER_VERSION = "adaptive-hybrid-v2"

_TYPO_MAP: dict[str, str] = {
    "ynag": "yang",
    "yg": "yang",
    "yng": "yang",
    "dgn": "dengan",
    "dg": "dengan",
    "utk": "untuk",
    "krn": "karena",
    "karna": "karena",
    "tp": "tapi",
    "tpi": "tapi",
    "tdk": "tidak",
    "gak": "tidak",
    "gk": "tidak",
    "nggak": "tidak",
    "ngga": "tidak",
    "ga": "tidak",
    "tak": "tidak",
    "bkn": "bukan",
    "jgn": "jangan",
    "jg": "juga",
    "sy": "saya",
    "sya": "saya",
    "ak": "aku",
    "org": "orang",
    "orng": "orang",
    "bgt": "sangat",
    "bgd": "sangat",
    "pnyakit": "penyakit",
    "pnykt": "penyakit",
    "skit": "sakit",
    "ambulan": "ambulans",
    "konslet": "korsleting",
    "korslet": "korsleting",
    "kesetrum": "setrum",
    "kebakran": "kebakaran",
    "kebakar": "bakar",
    "kecelakan": "kecelakaan",
    "laka": "kecelakaan",
    "ketabrak": "tabrak",
    "kepleset": "keseleo",
    "kepeleset": "keseleo",
    "kesleo": "keseleo",
    "doktr": "dokter",
    "dkter": "dokter",
    "dr": "dokter",
    "prwt": "perawat",
    "kpl": "kepala",
    "nafas": "napas",
    "sesek": "sesak",
    "pernafasan": "napas",
    "pernapasan": "napas",
    "pendarahan": "darah",
    "perdarahan": "darah",
    "pinsan": "pingsan",
    "pntu": "pintu",
    "kslmatan": "selamat",
    "bencana": "banjir",
    "darurat": "gawat",
    "ortopedi": "orthopedi",
    "kardio": "jantung",
    "psikologi": "psikolog",
    "kelindes": "tabrak",
    "kdrt": "kekerasan",
}

_IRREGULAR_STEMS: dict[str, str] = {
    "penyakit": "sakit",
    "kesakitan": "sakit",
    "menyakitkan": "sakit",
    "pertolongan": "tolong",
    "menolong": "tolong",
    "ditolong": "tolong",
    "penanganan": "tangan",
    "menangani": "tangan",
    "ditangani": "tangan",
    "perawatan": "rawat",
    "merawat": "rawat",
    "dirawat": "rawat",
    "pengobatan": "obat",
    "mengobati": "obat",
    "diobati": "obat",
    "kebakaran": "bakar",
    "terbakar": "bakar",
    "membakar": "bakar",
    "pemadam": "padam",
    "memadamkan": "padam",
    "pemadaman": "padam",
    "pengamanan": "aman",
    "mengamankan": "aman",
    "keamanan": "aman",
    "kecelakaan": "celaka",
    "menabrak": "tabrak",
    "tertabrak": "tabrak",
    "kerusakan": "rusak",
    "perbaikan": "baik",
    "memperbaiki": "baik",
    "patahnya": "patah",
    "terkilir": "kilir",
    "keseleo": "keseleo",
    "kesehatan": "sehat",
    "sehat": "sehat",
    "medis": "medis",
    "setrum": "setrum",
    "kejadian": "jadi",
    "perampokan": "rampok",
    "pencurian": "curi",
    "mencuri": "curi",
    "penganiayaan": "aniaya",
    "kekerasan": "keras",
    "kebocoran": "bocor",
    "melahirkan": "lahir",
    "kehamilan": "hamil",
    "keracunan": "racun",
    "ketergantungan": "gantung",
    "evakuasi": "evakuasi",
    "penyelamatan": "selamat",
    "menyelamatkan": "selamat",
    "tersesat": "sesat",
}

_STOPWORDS: frozenset[str] = frozenset(
    {
        "saya",
        "aku",
        "kami",
        "kita",
        "anda",
        "kamu",
        "mereka",
        "ingin",
        "mau",
        "suka",
        "harap",
        "berharap",
        "siap",
        "bantu",
        "membantu",
        "tolong",
        "menolong",
        "orang",
        "punya",
        "memiliki",
        "miliki",
        "ada",
        "yang",
        "untuk",
        "bagi",
        "dengan",
        "dan",
        "atau",
        "serta",
        "pada",
        "dalam",
        "dari",
        "tentang",
        "soal",
        "hal",
        "masalah",
        "sebagai",
        "adalah",
        "ialah",
        "merupakan",
        "minat",
        "profesi",
        "bidang",
        "fokus",
        "khusus",
        "spesifik",
        "sedang",
        "akan",
        "bisa",
        "dapat",
        "para",
        "sekitar",
        "warga",
        "masyarakat",
        "terutama",
        "biasanya",
        "sangat",
        "lebih",
        "juga",
        "terhadap",
        "mengenai",
        "seputar",
        "agar",
        "supaya",
        "bila",
        "jika",
    }
)

_NEGATION_CUES: frozenset[str] = frozenset(
    {"tidak", "bukan", "jangan", "tanpa", "hindari", "selain", "kecuali", "kurang"}
)
_CONTRAST_RESET: frozenset[str] = frozenset({"tapi", "tetapi", "namun", "melainkan", "sedangkan"})
_PREFIXES: tuple[str, ...] = (
    "meng",
    "meny",
    "men",
    "mem",
    "me",
    "peng",
    "peny",
    "pen",
    "pem",
    "ber",
    "be",
    "ter",
    "per",
    "ke",
    "se",
    "di",
)
_SUFFIXES: tuple[str, ...] = ("kannya", "annya", "inya", "nya", "kah", "lah", "kan", "an", "i")
_VOWELS = frozenset("aiueo")


def normalize_text(raw: str | None) -> str:
    """Clean, squeeze elongations, repair common typos, and normalize spacing."""
    if not raw:
        return ""
    text = unicodedata.normalize("NFKC", str(raw)).lower()
    text = re.sub(r"<[^>]+>", " ", text)
    text = re.sub(r"([a-z])\1{2,}", r"\1", text)
    tokens = re.findall(r"[a-z0-9]+", re.sub(r"[/\-_+&]+", " ", text))
    return " ".join(_TYPO_MAP.get(tok, tok) for tok in tokens)


def _strip_nasal_prefix(stem: str) -> str:
    if stem.startswith(("meny", "peny")) and len(stem) >= 7 and stem[4] in _VOWELS:
        return "s" + stem[4:]
    if stem.startswith(("mem", "pem")) and len(stem) >= 7 and stem[3] in _VOWELS:
        return "p" + stem[3:]
    for prefix in _PREFIXES:
        if stem.startswith(prefix) and len(stem) - len(prefix) >= 4:
            cand = stem[len(prefix) :]
            if cand not in _STOPWORDS:
                return cand
    return stem


def stem_token(token: str) -> str:
    """Apply Indonesian nasal/affix stemming while protecting short domain roots."""
    clean = _TYPO_MAP.get(token.strip().lower(), token.strip().lower())
    if not clean or len(clean) <= 3:
        return clean
    if clean in _IRREGULAR_STEMS:
        return _IRREGULAR_STEMS[clean]
    if clean.endswith("i") and len(clean) <= 5:
        stem = clean
    else:
        stem = clean
        for suffix in _SUFFIXES:
            if stem.endswith(suffix) and len(stem) - len(suffix) >= 4:
                stem = stem[: -len(suffix)]
                break
    return _IRREGULAR_STEMS.get(res := _strip_nasal_prefix(stem), res)


def tokenize_and_stem(raw: str | None, *, drop_stopwords: bool = True) -> list[str]:
    """Return ordered list of stems with optional boilerplate stopword removal."""
    out: list[str] = []
    for raw_tok in normalize_text(raw).split():
        if raw_tok in _STOPWORDS and drop_stopwords:
            continue
        stemmed = stem_token(raw_tok)
        if not stemmed or (drop_stopwords and stemmed in _STOPWORDS) or len(stemmed) < 2:
            continue
        out.append(stemmed)
    return out


def analyze_text_clauses(raw: str | None) -> dict[str, Any]:
    """Split clauses using lookahead boundaries so negation cues like 'kecuali' stay intact."""
    cleaned = unicodedata.normalize("NFKC", str(raw or "")).lower()
    clauses = re.split(r"[,.;!?]+|\s+(?=(?:tapi|tetapi|namun|sedangkan|melainkan|kecuali|selain)\b)", cleaned)
    positive_tokens: list[str] = []
    negated_tokens: list[str] = []
    for clause in clauses:
        norm = normalize_text(clause)
        if not norm:
            continue
        is_negated = False
        for word in norm.split():
            if word in _CONTRAST_RESET:
                is_negated = False
                continue
            if word in _NEGATION_CUES:
                is_negated = True
                continue
            if word in _STOPWORDS:
                continue
            stemmed = stem_token(word)
            if not stemmed or stemmed in _STOPWORDS or len(stemmed) < 2:
                continue
            (negated_tokens if is_negated else positive_tokens).append(stemmed)
    return {
        "normalized": normalize_text(raw),
        "positive_stems": list(dict.fromkeys(positive_tokens)),
        "negated_stems": list(dict.fromkeys(negated_tokens)),
    }
