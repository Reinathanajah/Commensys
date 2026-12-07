"""Indonesian PII redactor for external AI triage egress (Laya SystemOne)."""

from __future__ import annotations

import re

_EMAIL_RE = re.compile(r"\b[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,24}\b")
_NIK_RE = re.compile(r"(?<!\d)\d{16}(?!\d)")
_LONG_ACCOUNT_RE = re.compile(r"(?<!\d)(?:\d[ -]?){13,19}(?!\d)")
_ID_PHONE_RE = re.compile(
    r"(?<!\w)(?:\+?62|0)\s*[-.]?\s*8\d{1,2}(?:[\s.-]*\d){6,10}(?!\d)",
)


def redact_pii_for_ai(text: str) -> str:
    """Strip emails, 16-digit Indonesian NIKs, phone numbers, and card/account numbers before AI egress."""
    if not text:
        return ""
    out = _EMAIL_RE.sub("[REDACTED_EMAIL]", str(text))
    out = _ID_PHONE_RE.sub("[REDACTED_PHONE]", out)
    out = _NIK_RE.sub("[REDACTED_NIK]", out)
    out = _LONG_ACCOUNT_RE.sub("[REDACTED_ACCOUNT]", out)
    return out
