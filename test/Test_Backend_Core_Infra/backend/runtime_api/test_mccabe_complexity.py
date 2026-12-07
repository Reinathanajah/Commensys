"""Automated McCabe cyclomatic complexity (CC <= 20) guard for Dart (lib/) and CAD/Web JS (web/, tools/)."""

from __future__ import annotations

from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[4]
MAX_MCCABE_CC = 20

# Pure 49-field immutable data-class copyWith boilerplate (control-flow CC = 2).
DART_MCCABE_ALLOWLIST: frozenset[tuple[str, str]] = frozenset({
    ("lib/models/incident_codec.dart", "_incidentCopyWith"),
})

NULLABLE_TYPE_RE = re.compile(
    r"(?:(?<=[A-Za-z0-9_>\]])\?)(?=\s*[,\)\]>]|\s+[A-Za-z_][A-Za-z0-9_]*\b)"
)
BRANCH_TOKEN_RE = re.compile(r"\b(?:if|for|while|catch|case)\b|&&|\|\||\?\?|\?(?![.\[\?])")
JS_FN_SIG_RE = re.compile(
    r"^\s*(?:export\s+)?(?:async\s+)?(?:function\s+([A-Za-z_$][\w$]*)"
    r"|(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*=\s*(?:async\s*)?\([^)]*\)\s*=>)\s*\{?"
)
DART_FN_SIG_RE = re.compile(
    r"^\s*(?:static\s+|factory\s+)?(?:Future<[^>]+>|Stream<[^>]+>|Widget|void|bool|int|double|"
    r"String|List<[^>]+>|Map<[^>]+>|Set<[^>]+>|dynamic|[A-Z][A-Za-z0-9_<>, ?]*)\s+"
    r"([A-Za-z_][A-Za-z0-9_.]*)\s*(?:<[^>]*>)?\s*\("
)
CONTROL_KEYWORDS = frozenset({"if", "for", "while", "switch", "catch", "return"})


def _strip_comments_and_strings(src: str) -> str:
    out = re.sub(r"/\*.*?\*/", " ", src, flags=re.S)
    out = re.sub(r"//.*", " ", out)
    out = re.sub(r"'(?:\\.|[^'\\])*'", "''", out)
    out = re.sub(r'"(?:\\.|[^"\\])*"', '""', out)
    return out


def _find_matching_delimiter(text: str, open_idx: int, opener: str, closer: str) -> int:
    depth = 0
    for idx in range(open_idx, len(text)):
        ch = text[idx]
        if ch == opener:
            depth += 1
        elif ch == closer:
            depth -= 1
            if depth == 0:
                return idx
    return -1


def _find_arrow_body_end(text: str, start_idx: int) -> int:
    depth_p = 0
    depth_b = 0
    depth_s = 0
    idx = start_idx
    while idx < len(text):
        ch = text[idx]
        if ch == "(":
            depth_p += 1
        elif ch == ")":
            depth_p = max(0, depth_p - 1)
        elif ch == "{":
            depth_b += 1
        elif ch == "}":
            depth_b = max(0, depth_b - 1)
        elif ch == "[":
            depth_s += 1
        elif ch == "]":
            depth_s = max(0, depth_s - 1)
        elif ch == ";" and depth_p == 0 and depth_b == 0 and depth_s == 0:
            break
        idx += 1
    return idx


def _skip_async_modifier(text: str, cursor: int) -> int:
    while cursor < len(text) and text[cursor] in " \t\r\n":
        cursor += 1
    for kw in ("async", "sync"):
        if text[cursor : cursor + len(kw)] == kw:
            cursor += len(kw)
            if cursor < len(text) and text[cursor] == "*":
                cursor += 1
            while cursor < len(text) and text[cursor] in " \t\r\n":
                cursor += 1
            break
    return cursor


def _compute_mccabe(body: str, is_js: bool) -> int:
    cleaned = body if is_js else NULLABLE_TYPE_RE.sub("", body)
    return 1 + len(BRANCH_TOKEN_RE.findall(cleaned))


def _extract_body_span(clean: str, line_offset: int) -> tuple[str, int] | None:
    open_paren = clean.find("(", line_offset)
    if open_paren == -1:
        return None
    close_paren = _find_matching_delimiter(clean, open_paren, "(", ")")
    if close_paren == -1:
        return None
    cursor = _skip_async_modifier(clean, close_paren + 1)
    if cursor >= len(clean):
        return None
    if clean[cursor] == "{":
        end_idx = _find_matching_delimiter(clean, cursor, "{", "}")
        return None if end_idx == -1 else (clean[cursor : end_idx + 1], end_idx)
    if clean[cursor : cursor + 2] == "=>":
        end_idx = _find_arrow_body_end(clean, cursor + 2)
        return (clean[cursor + 2 : end_idx], end_idx)
    return None


def _scan_file_functions(path: Path, is_js: bool) -> list[tuple[str, int, int]]:
    clean = _strip_comments_and_strings(path.read_text(encoding="utf-8", errors="ignore"))
    lines = clean.splitlines(keepends=True)
    offsets: list[int] = []
    pos = 0
    for ln in lines:
        offsets.append(pos)
        pos += len(ln)

    sig_re = JS_FN_SIG_RE if is_js else DART_FN_SIG_RE
    results: list[tuple[str, int, int]] = []
    idx = 0
    while idx < len(lines):
        match = sig_re.match(lines[idx])
        if not match:
            idx += 1
            continue
        name = next((g for g in match.groups() if g), "<anon>")
        if name in CONTROL_KEYWORDS:
            idx += 1
            continue
        span = _extract_body_span(clean, offsets[idx])
        if span is None:
            idx += 1
            continue
        body, end_idx = span
        results.append((name, idx + 1, _compute_mccabe(body, is_js=is_js)))
        while idx < len(lines) and offsets[idx] <= end_idx:
            idx += 1
    return results


def test_dart_lib_functions_obey_mccabe_complexity_ceiling() -> None:
    violations: list[str] = []
    for dart_file in sorted((ROOT / "lib").rglob("*.dart")):
        rel = dart_file.relative_to(ROOT).as_posix()
        for fn_name, line_no, cc in _scan_file_functions(dart_file, is_js=False):
            if cc > MAX_MCCABE_CC and (rel, fn_name) not in DART_MCCABE_ALLOWLIST:
                violations.append(f"{rel}:{line_no} {fn_name} (CC={cc})")
    assert not violations, f"Dart functions exceeding McCabe CC>{MAX_MCCABE_CC}: {violations}"


def test_js_and_mjs_functions_obey_mccabe_complexity_ceiling() -> None:
    violations: list[str] = []
    for base in (ROOT / "web", ROOT / "tools"):
        if not base.exists():
            continue
        assets = sorted(list(base.rglob("*.js")) + list(base.rglob("*.mjs")))
        for asset in assets:
            rel = asset.relative_to(ROOT).as_posix()
            if rel.startswith("web/assets/") or asset.name == "leaflet.js" or "node_modules" in asset.parts:
                continue
            for fn_name, line_no, cc in _scan_file_functions(asset, is_js=True):
                if cc > MAX_MCCABE_CC:
                    violations.append(f"{rel}:{line_no} {fn_name} (CC={cc})")
    assert not violations, f"JS/MJS functions exceeding McCabe CC>{MAX_MCCABE_CC}: {violations}"
