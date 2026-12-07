"""Loopback-aware client IP resolver, fingerprint generator, and L7 botnet UA guard."""

from __future__ import annotations

import hashlib
import hmac
import ipaddress
import re
from typing import Any

from fastapi import Request

_L7_BOTNET_UA_RE = re.compile(
    r"loic|hoic|slowloris|nikto|sqlmap|masscan|morfeus|havij|acunetix|"
    r"dirbuster|gobuster|wpscan|hydra|zgrab|nmap",
    re.IGNORECASE,
)


def clean_ip_string(raw_ip: Any) -> str:
    if not raw_ip:
        return ""
    s = re.sub(r"^::ffff:", "", str(raw_ip).strip(), flags=re.IGNORECASE)
    if s.startswith("["):
        close_idx = s.find("]")
        if close_idx != -1:
            return s[1:close_idx]
    if "." in s and s.count(":") == 1:
        s = re.sub(r":\d+$", "", s)
    return s


def is_loopback_ip(ip_str: str) -> bool:
    cleaned = clean_ip_string(ip_str).lower()
    if cleaned in {"localhost", "testclient"}:
        return True
    try:
        return ipaddress.ip_address(cleaned).is_loopback
    except ValueError:
        return False


def _matches_trusted_entry(cleaned: str, entry: str, ip_obj: Any) -> bool:
    norm = clean_ip_string(entry).lower()
    if not norm:
        return False
    if cleaned == norm:
        return True
    if "/" not in norm or ip_obj is None:
        return False
    try:
        net = ipaddress.ip_network(norm, strict=False)
    except ValueError:
        return False
    return ip_obj.version == net.version and ip_obj in net


def _is_trusted_proxy_peer(peer_ip: str, trusted_proxies: set[str] | None) -> bool:
    cleaned = clean_ip_string(peer_ip).lower()
    if not cleaned or not trusted_proxies:
        return False
    try:
        ip_obj: Any = ipaddress.ip_address(cleaned)
    except ValueError:
        ip_obj = None
    return any(_matches_trusted_entry(cleaned, entry, ip_obj) for entry in trusted_proxies)


def resolve_client_ip(request: Any, *, trusted_proxies: set[str] | None = None) -> str:
    peer_host = request.client.host if request.client else "127.0.0.1"
    peer_ip = clean_ip_string(peer_host) or "127.0.0.1"
    if _is_trusted_proxy_peer(peer_ip, trusted_proxies):
        if cf := request.headers.get("cf-connecting-ip"):
            if cleaned := clean_ip_string(cf):
                return cleaned
        if xff := request.headers.get("x-forwarded-for"):
            hops = [clean_ip_string(part) for part in xff.split(",")]
            valid_hops = [h for h in hops if h and h.lower() != "unknown"]
            for hop in reversed(valid_hops):
                if not _is_trusted_proxy_peer(hop, trusted_proxies):
                    return hop
            if valid_hops:
                return valid_hops[0]
        if fwd := request.headers.get("forwarded"):
            match = re.search(r'for="?([^;,"]+)', fwd, flags=re.IGNORECASE)
            if match:
                cleaned = clean_ip_string(match.group(1))
                if cleaned and cleaned.lower() != "unknown":
                    return cleaned
        if x_real := request.headers.get("x-real-ip"):
            if cleaned := clean_ip_string(x_real):
                return cleaned
    return peer_ip


def resolve_client_fingerprint(request: Request, *, trusted_proxies: set[str] | None = None) -> dict[str, str | None]:
    ip = resolve_client_ip(request, trusted_proxies=trusted_proxies)
    raw_tag = (request.headers.get("x-client-fingerprint") or request.headers.get("x-machine-tag") or "").strip()[:128]
    ua = (request.headers.get("user-agent") or "")[:256]
    accept_lang = (request.headers.get("accept-language") or "")[:64]
    sec_ch_ua = (request.headers.get("sec-ch-ua") or "")[:128]
    ip_bound = f"{ip}|{raw_tag}|{ua}|{accept_lang}|{sec_ch_ua}"
    return {
        "ip": ip,
        "machine_tag": hashlib.sha256(raw_tag.encode("utf-8")).hexdigest() if raw_tag else None,
        "fingerprint": hashlib.sha256(ip_bound.encode("utf-8")).hexdigest(),
    }


def check_l7_botnet(request: Request) -> bool:
    return bool(_L7_BOTNET_UA_RE.search(request.headers.get("user-agent") or ""))


def verify_edge_origin(request: Request, expected_secret: str) -> bool:
    """Enforce Cloudflare X-Origin-Verify header on non-loopback non-health requests when configured."""
    if not expected_secret:
        return True
    peer = clean_ip_string(request.client.host if request.client else "127.0.0.1")
    if is_loopback_ip(peer) or request.url.path in {"/health", "/health/database", "/api/health"}:
        return True
    provided = (request.headers.get("x-origin-verify") or "").strip()
    return bool(provided) and hmac.compare_digest(provided.encode("utf-8"), expected_secret.encode("utf-8"))


def is_public_cad_blocked(request: Request) -> bool:
    """Block CAD entry/JS/HTML probes on public hosts while keeping Volunteer / & loopback intact."""
    host = (request.headers.get("host") or "").split(":")[0].strip().lower()
    peer = clean_ip_string(request.client.host if request.client else "127.0.0.1")
    if (not host or is_loopback_ip(host) or host == "testserver") and is_loopback_ip(peer):
        return False
    path = request.url.path
    if path == "/":
        return not host.startswith("volunteer.")
    return (
        path in {"/admin", "/app.js", "/docs", "/redoc", "/openapi.json"}
        or path.startswith(("/admin/", "/src/cad/", "/docs/"))
        or path.endswith(".html")
    )


def enforce_edge_and_surface_policy(request: Request, settings: Any) -> tuple[int, str, str] | None:
    """Validate botnet UA, public CAD blockade, and edge X-Origin-Verify secret."""
    if check_l7_botnet(request) or is_public_cad_blocked(request):
        return 403, "blocked_l7", "Request rejected by security policy."
    secret = (
        settings.cloudflare_origin_verify_secret.get_secret_value().strip()
        if hasattr(settings, "cloudflare_origin_verify_secret")
        else ""
    )
    if not verify_edge_origin(request, secret):
        return 403, "origin_rejected", "Direct origin access is forbidden."
    return None
