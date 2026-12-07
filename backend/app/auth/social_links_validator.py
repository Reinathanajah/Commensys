"""SSRF-safe sanitization and active live reachability / 404 validator for LinkedIn, Instagram, and Facebook profiles."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass
import html
import ipaddress
import os
import re
import socket
from urllib.parse import parse_qs, urljoin, urlparse

import httpx

_CONTROL_OR_BIDI_RE = re.compile(r"[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e]")
_MAX_URL_LEN = 240
_MAX_BODY_BYTES = 65536
_MAX_REDIRECTS = 3
_LIVE_TIMEOUT_S = 8.0
_PREVIEW_UA = "facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)"

_OG_TITLE_RE_A = re.compile(r"""property\s*=\s*["']og:title["'][^>]*content\s*=\s*["']([^"']*)["']""", re.I)
_OG_TITLE_RE_B = re.compile(r"""content\s*=\s*["']([^"']*)["'][^>]*property\s*=\s*["']og:title["']""", re.I)
_HTML_TITLE_RE = re.compile(r"<title[^>]*>(.*?)</title>", re.I | re.S)

_LINKEDIN_HOSTS = frozenset({"linkedin.com", "www.linkedin.com", "id.linkedin.com"})
_INSTAGRAM_HOSTS = frozenset({"instagram.com", "www.instagram.com"})
_FACEBOOK_HOSTS = frozenset({"facebook.com", "www.facebook.com", "m.facebook.com", "fb.com", "www.fb.com"})

_IG_RESERVED = frozenset({"p", "reel", "reels", "stories", "explore", "accounts", "tv", "direct", "about", "legal"})
_FB_RESERVED = frozenset(
    {
        "login",
        "watch",
        "marketplace",
        "groups",
        "events",
        "photo",
        "photos",
        "sharer",
        "share",
        "help",
        "privacy",
        "policies",
        "pages",
        "reel",
        "reels",
        "stories",
        "messages",
        "settings",
        "reg",
        "recover",
        "checkpoint",
    }
)
_AUTH_REDIRECT_PATHS = ("/login", "/authwall", "/checkpoint", "/404", "/accounts/login", "/uas/login")
_SOFT_404_MARKERS = (
    "profile not found",
    "page not found",
    "content not found",
    "this content isn't available",
    "sorry, this page isn't available",
    "the link you followed may be broken",
    "log in or sign up",
    "sign in to",
    "error",
)
_GENERIC_TITLES = frozenset({"linkedin", "instagram", "facebook", "log in", "sign in", "error"})


@dataclass(frozen=True)
class NormalizedSocialLink:
    platform: str
    stored_value: str
    probe_url: str
    allowed_hosts: frozenset[str]


def _check_base_hygiene(raw: str, label: str) -> str:
    trimmed = raw.strip()
    if len(trimmed) > _MAX_URL_LEN:
        raise ValueError(f"Tautan {label} terlalu panjang (maksimal {_MAX_URL_LEN} karakter).")
    if _CONTROL_OR_BIDI_RE.search(trimmed) or any(ch in trimmed for ch in (" ", "\t", "<", ">", '"', "'", "\\")):
        raise ValueError(f"Tautan {label} mengandung karakter tidak aman.")
    low = trimmed.lower()
    if any(low.startswith(bad) for bad in ("javascript:", "data:", "vbscript:", "file:", "ftp:", "gopher:", "http://")):
        raise ValueError(f"Tautan {label} wajib menggunakan HTTPS yang aman.")
    return trimmed


def _is_allowed_host(host: str, allowed_hosts: frozenset[str], label: str) -> bool:
    if host in allowed_hosts:
        return True
    return label == "LinkedIn" and bool(re.match(r"^[a-z]{2}\.linkedin\.com$", host))


def _parse_https_url(raw: str, *, allowed_hosts: frozenset[str], label: str) -> tuple[str, str, str]:
    with_scheme = raw if raw.lower().startswith("https://") else f"https://{raw}"
    parsed = urlparse(with_scheme)
    if parsed.scheme.lower() != "https" or parsed.username or parsed.password:
        raise ValueError(f"Format URL {label} tidak valid atau mengandung kredensial.")
    if parsed.port not in (None, 443):
        raise ValueError(f"URL {label} tidak boleh memakai port kustom.")
    host = (parsed.hostname or "").strip().lower().rstrip(".")
    if not host or not _is_allowed_host(host, allowed_hosts, label):
        raise ValueError(f"Domain URL harus mengarah ke {label} resmi.")
    try:
        ipaddress.ip_address(host)
        raise ValueError(f"URL {label} tidak boleh berupa alamat IP.")
    except ValueError as exc:
        if "alamat IP" in str(exc):
            raise
    if ".." in parsed.path:
        raise ValueError(f"Path URL {label} tidak valid.")
    return host, parsed.path, parsed.query


def normalize_linkedin_link(raw: str | None) -> NormalizedSocialLink | None:
    if raw is None or not raw.strip():
        return None
    cleaned = _check_base_hygiene(raw, "LinkedIn")
    if "://" not in cleaned and not re.match(r"^(?:(?:www|[a-z]{2})\.)?linkedin\.com/", cleaned, flags=re.I):
        slug = cleaned.lstrip("/").removeprefix("in/").strip("/")
        cleaned = f"https://www.linkedin.com/in/{slug}"
    _, path, _ = _parse_https_url(cleaned, allowed_hosts=_LINKEDIN_HOSTS, label="LinkedIn")
    segs = [s for s in path.split("/") if s]
    if len(segs) < 2 or segs[0].lower() not in {"in", "pub"}:
        raise ValueError("Masukkan tautan profil LinkedIn yang valid (contoh: https://www.linkedin.com/in/nama-anda).")
    slug = segs[1].strip()
    if not re.match(r"^[A-Za-z0-9._%-]{2,100}$", slug):
        raise ValueError("Username profil LinkedIn tidak valid.")
    canonical = f"https://www.linkedin.com/in/{slug}"
    return NormalizedSocialLink("LinkedIn", canonical, canonical, _LINKEDIN_HOSTS)


def normalize_instagram_link(raw: str | None) -> NormalizedSocialLink | None:
    if raw is None or not raw.strip():
        return None
    cleaned = _check_base_hygiene(raw, "Instagram")
    if re.match(r"^(?:https://|(?:www\.)?instagram\.com/)", cleaned, flags=re.I):
        _, path, _ = _parse_https_url(cleaned, allowed_hosts=_INSTAGRAM_HOSTS, label="Instagram")
        segs = [s for s in path.split("/") if s]
        if not segs or segs[0].lower() in _IG_RESERVED:
            raise ValueError("Masukkan tautan profil Instagram, bukan tautan konten.")
        handle = segs[0]
    elif "://" in cleaned or "/" in cleaned:
        raise ValueError("Domain URL harus mengarah ke Instagram resmi.")
    else:
        handle = cleaned.lstrip("@")
    if (
        len(handle) < 1
        or len(handle) > 30
        or not re.match(r"^[A-Za-z0-9._]+$", handle)
        or handle.startswith(".")
        or handle.endswith(".")
        or ".." in handle
    ):
        raise ValueError("Handle Instagram hanya boleh huruf, angka, titik, dan underscore.")
    return NormalizedSocialLink("Instagram", handle, f"https://www.instagram.com/{handle}/", _INSTAGRAM_HOSTS)


def normalize_facebook_link(raw: str | None) -> NormalizedSocialLink | None:
    if raw is None or not raw.strip():
        return None
    cleaned = _check_base_hygiene(raw, "Facebook")
    if "://" not in cleaned and not re.match(r"^(?:www\.|m\.)?(?:facebook|fb)\.com/", cleaned, flags=re.I):
        slug = cleaned.lstrip("@/")
        cleaned = f"https://www.facebook.com/{slug}"
    _, path, query = _parse_https_url(cleaned, allowed_hosts=_FACEBOOK_HOSTS, label="Facebook")
    segs = [s for s in path.split("/") if s]
    if not segs:
        raise ValueError("Masukkan tautan profil Facebook yang valid (contoh: https://www.facebook.com/nama.anda).")
    first = segs[0].strip()
    if first.lower() == "profile.php":
        ids = parse_qs(query).get("id") or []
        fb_id = ids[0].strip() if ids else ""
        if not re.match(r"^[0-9]{5,22}$", fb_id):
            raise ValueError("ID profil Facebook tidak valid.")
        canonical = f"https://www.facebook.com/profile.php?id={fb_id}"
        return NormalizedSocialLink("Facebook", canonical, canonical, _FACEBOOK_HOSTS)
    if first.lower() in _FB_RESERVED or not re.match(r"^[A-Za-z0-9._-]{3,80}$", first):
        raise ValueError("Tautan profil Facebook tidak valid.")
    canonical = f"https://www.facebook.com/{first}"
    return NormalizedSocialLink("Facebook", canonical, canonical, _FACEBOOK_HOSTS)


def assert_public_dns_target(host: str, *, resolver: Callable[..., list[object]] | None = None) -> None:
    """Resolve DNS and reject any private, loopback, link-local, multicast, or reserved address (anti-SSRF)."""
    fn = resolver or socket.getaddrinfo
    try:
        infos = fn(host, 443, type=socket.SOCK_STREAM)
    except OSError as exc:
        raise ValueError(f"Domain {host} tidak dapat dijangkau (DNS gagal).") from exc
    if not infos:
        raise ValueError(f"Domain {host} tidak memiliki alamat publik yang valid.")
    for item in infos:
        sockaddr = item[4] if isinstance(item, tuple) and len(item) >= 5 else None
        raw_ip = str(sockaddr[0]) if isinstance(sockaddr, tuple) and sockaddr else ""
        if not raw_ip:
            continue
        ip_obj = ipaddress.ip_address(raw_ip)
        if isinstance(ip_obj, ipaddress.IPv6Address) and ip_obj.ipv4_mapped is not None:
            ip_obj = ip_obj.ipv4_mapped
        if (
            not ip_obj.is_global
            or ip_obj.is_private
            or ip_obj.is_loopback
            or ip_obj.is_link_local
            or ip_obj.is_multicast
            or ip_obj.is_reserved
            or ip_obj.is_unspecified
        ):
            raise ValueError("Tautan ditolak oleh perlindungan anti-SSRF (alamat non-publik).")


def _extract_meta_titles(body: str) -> tuple[str, str]:
    m_og = _OG_TITLE_RE_A.search(body) or _OG_TITLE_RE_B.search(body)
    m_t = _HTML_TITLE_RE.search(body)
    og_title = html.unescape(m_og.group(1)).strip() if m_og else ""
    html_title = html.unescape(m_t.group(1)).strip() if m_t else ""
    return og_title, html_title


def _inspect_live_profile_response(platform: str, status_code: int, final_url: str, body: str) -> None:
    if status_code >= 400 or status_code < 200:
        raise ValueError(f"Profil {platform} tidak ditemukan atau rusak (HTTP {status_code}).")
    low_path = (urlparse(final_url).path or "").lower()
    if any(low_path.startswith(bad) for bad in _AUTH_REDIRECT_PATHS):
        raise ValueError(f"Profil {platform} tidak ditemukan atau tidak dapat diakses publik.")
    if len(body.strip()) < 32:
        raise ValueError(f"Halaman profil {platform} kosong atau tidak ditemukan.")
    og_title, html_title = _extract_meta_titles(body)
    combined = f"{og_title} {html_title}".strip().lower()
    if any(marker in combined for marker in _SOFT_404_MARKERS):
        raise ValueError(f"Profil {platform} tidak ditemukan (halaman kosong atau 404).")
    if not og_title or og_title.lower() in _GENERIC_TITLES:
        raise ValueError(f"Profil {platform} tidak ditemukan atau tautan tidak valid.")


def _should_verify_live_default() -> bool:
    override = os.environ.get("COMMENCYS_SOCIAL_LIVE_VERIFY", "").strip().lower()
    if override in {"1", "true", "yes", "on"}:
        return True
    if override in {"0", "false", "no", "off"}:
        return False
    return not bool(os.environ.get("PYTEST_CURRENT_TEST"))


def _read_bounded_html(resp: httpx.Response) -> str:
    chunks: list[bytes] = []
    total = 0
    for chunk in resp.iter_bytes():
        if not chunk:
            continue
        remaining = _MAX_BODY_BYTES - total
        if remaining <= 0:
            break
        chunks.append(chunk[:remaining])
        total += len(chunks[-1])
        if total >= _MAX_BODY_BYTES:
            break
    return b"".join(chunks).decode("utf-8", errors="ignore")


def verify_social_profile_live(
    link: NormalizedSocialLink,
    *,
    verify_live: bool | None = None,
    transport: httpx.BaseTransport | None = None,
    dns_resolver: Callable[..., list[object]] | None = None,
) -> str:
    """Actively probe the canonical HTTPS social profile with SSRF pinning and 404/soft-404 rejection."""
    do_live = _should_verify_live_default() if verify_live is None else verify_live
    if not do_live:
        return link.stored_value
    current_url = link.probe_url
    headers = {
        "User-Agent": _PREVIEW_UA,
        "Accept": "text/html,application/xhtml+xml",
        "Accept-Language": "en-US,en;q=0.9",
    }
    with httpx.Client(follow_redirects=False, timeout=_LIVE_TIMEOUT_S, transport=transport) as client:
        for _ in range(_MAX_REDIRECTS + 1):
            host, _, _ = _parse_https_url(current_url, allowed_hosts=link.allowed_hosts, label=link.platform)
            if transport is None:
                assert_public_dns_target(host, resolver=dns_resolver)
            try:
                with client.stream("GET", current_url, headers=headers) as resp:
                    if resp.status_code in (301, 302, 303, 307, 308):
                        loc = (resp.headers.get("location") or "").strip()
                        if not loc:
                            raise ValueError(f"Tautan profil {link.platform} mengarah ke tujuan kosong.")
                        current_url = urljoin(current_url, loc)
                        continue
                    body = _read_bounded_html(resp)
                    _inspect_live_profile_response(link.platform, resp.status_code, current_url, body)
                    return link.stored_value
            except httpx.HTTPError as exc:
                raise ValueError(f"Tautan profil {link.platform} tidak dapat dijangkau atau rusak.") from exc
    raise ValueError(f"Tautan profil {link.platform} terlalu banyak redirect.")


def validate_social_link(
    platform: str,
    raw: str | None,
    *,
    verify_live: bool | None = None,
    transport: httpx.BaseTransport | None = None,
    dns_resolver: Callable[..., list[object]] | None = None,
) -> str | None:
    """Validate, sanitize, and (when enabled) live-verify LinkedIn, Instagram, or Facebook profile links."""
    if raw is None:
        return None
    if not raw.strip():
        return ""
    key = platform.strip().lower()
    if key == "linkedin":
        norm = normalize_linkedin_link(raw)
    elif key == "instagram":
        norm = normalize_instagram_link(raw)
    elif key == "facebook":
        norm = normalize_facebook_link(raw)
    else:
        raise ValueError(f"Platform media sosial tidak dikenali: {platform}")
    if norm is None:
        return ""
    return verify_social_profile_live(norm, verify_live=verify_live, transport=transport, dns_resolver=dns_resolver)
