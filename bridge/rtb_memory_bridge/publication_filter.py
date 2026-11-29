"""Reject unsuitable observations before publication."""

from dataclasses import dataclass
import re


MAX_ITEM_BYTES = 16384


@dataclass
class FilterResult:
    ok: bool
    reasons: list[str]


_SECRET_PATTERNS = (
    re.compile(r'-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----', re.IGNORECASE),
    re.compile(r'\bBearer\s+[A-Za-z0-9._~+/=-]{16,}', re.IGNORECASE),
    re.compile(r'(?<![A-Za-z0-9_-])eyJ[A-Za-z0-9_-]{7,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}(?![A-Za-z0-9_-])'),
    re.compile(r'\b(?:api_key|apikey|secret|token|access_token|client_secret)\s*[:=]\s*\S+', re.IGNORECASE),
    re.compile(r'\bAuthorization\s*:\s*(?:Bearer|Basic)\s+\S+', re.IGNORECASE),
    re.compile(r'\b[A-Za-z][A-Za-z0-9+.-]*://[^\s/:@]+:[^\s/@]+@[^\s/]+', re.IGNORECASE),
    re.compile(r'\[private\]|<private>|\bprivate\s*:', re.IGNORECASE),
    re.compile(r'\bAKIA[A-Z0-9]{16}\b'),
    re.compile(r'\b(?:sk-|ghp_|xox[bp]-)[A-Za-z0-9_-]+', re.IGNORECASE),
    re.compile(r'\b(?:password\s*[:=]|pwd\s*=)\s*\S+', re.IGNORECASE),
)


def check(title: str, content: str, *, private: bool = False,
          max_bytes: int = MAX_ITEM_BYTES) -> FilterResult:
    reasons = []
    if private:
        reasons.append('Private content')
    if not content.strip():
        reasons.append('Empty content')
    elif sum(not char.isspace() for char in content) < 20:
        reasons.append('Trivial content')
    if len(content.encode('utf-8')) > max_bytes:
        reasons.append('Content too large')
    if any(pattern.search(text) for text in (title, content) for pattern in _SECRET_PATTERNS):
        reasons.append('Possible secret')
    return FilterResult(ok=not reasons, reasons=reasons)
