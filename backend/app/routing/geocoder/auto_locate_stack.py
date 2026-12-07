"""Multi-tier cloud + Wi-Fi BSSID + presence-pool + W3C geolocation stack (< 1 MB)."""

from __future__ import annotations

import asyncio
import ipaddress
import math
import os
import platform
import re
import shutil
import subprocess
from typing import Any

import httpx

from backend.app import presence_service
from .city_index import is_within_indonesia_bounds
from .resolver import reverse_geocode_indonesia

_TEST_TRANSPORT: httpx.BaseTransport | None = None
_BSSID_RE = re.compile(r"([0-9a-fA-F]{2}(?::[0-9a-fA-F]{2}){5})")


def set_autolocate_transport_for_tests(transport: httpx.BaseTransport | None) -> None:
    """Inject mock httpx transport for offline deterministic Auto-Locate tests."""
    global _TEST_TRANSPORT
    _TEST_TRANSPORT = transport


def _valid_coord(lat: Any, lng: Any) -> tuple[float, float] | None:
    if isinstance(lat, bool) or isinstance(lng, bool):
        return None
    try:
        la, ln = float(lat), float(lng)
    except (TypeError, ValueError):
        return None
    if (
        not (math.isfinite(la) and math.isfinite(ln))
        or abs(la) > 90.0
        or abs(ln) > 180.0
        or (abs(la) < 1e-6 and abs(ln) < 1e-6)
    ):
        return None
    return la, ln


def _global_client_ip(raw_ip: str) -> str:
    try:
        obj = ipaddress.ip_address(str(raw_ip or "").strip())
        return str(obj) if obj.is_global else ""
    except ValueError:
        return ""


def _scan_wifi_bssids() -> list[dict[str, Any]]:
    if os.environ.get("PYTEST_CURRENT_TEST"):
        return []
    sys_name = platform.system().lower()
    try:
        if "windows" in sys_name:
            netsh_bin = shutil.which("netsh")
            if not netsh_bin:
                return []
            out = subprocess.run(  # noqa: S603
                [netsh_bin, "wlan", "show", "networks", "mode=bssid"],
                capture_output=True,
                text=True,
                timeout=1.5,
                shell=False,
                errors="ignore",
            ).stdout
            pairs = re.findall(r"BSSID\s+\d+\s*:\s*([0-9a-fA-F:]{17}).*?Signal\s*:\s*(\d+)%", out, re.S)
            return [{"macAddress": m.lower(), "signalStrength": int(int(s) / 2 - 100)} for m, s in pairs[:15]]
        if "linux" in sys_name:
            nmcli_bin = shutil.which("nmcli")
            if not nmcli_bin:
                return []
            out = subprocess.run(  # noqa: S603
                [nmcli_bin, "-t", "-f", "BSSID", "dev", "wifi", "list"],
                capture_output=True,
                text=True,
                timeout=1.5,
                shell=False,
                errors="ignore",
            ).stdout
            return [
                {"macAddress": m.group(1).lower()}
                for line in out.splitlines()
                if (m := _BSSID_RE.search(line.replace("\\:", ":")))
            ][:15]
    except (OSError, subprocess.SubprocessError, ValueError):
        pass
    return []


async def _query_cloud_beacondb(aps: list[dict[str, Any]], client: httpx.AsyncClient) -> dict[str, Any] | None:
    if not aps:
        return None
    try:
        res = await client.post(
            "https://api.beacondb.net/v1/geolocate",
            json={"wifiAccessPoints": aps[:15]},
            headers={"User-Agent": "CommensysCAD/1.0 (+https://commensys.my.id)"},
            timeout=3.5,
        )
        data = res.json() if res.status_code == 200 else {}
        loc = data.get("location") if isinstance(data, dict) else None
        if not (coords := _valid_coord((loc or {}).get("lat"), (loc or {}).get("lng"))):
            return None
        acc, is_ip = float(data.get("accuracy") or 25000.0), str(data.get("fallback") or "") == "ipf"
        return {
            "lat": coords[0],
            "lng": coords[1],
            "accuracy_m": max(acc, 5000.0 if is_ip else 35.0),
            "source": "cloud_ip_beacondb" if is_ip else "cloud_wifi_beacondb",
        }
    except (httpx.HTTPError, ValueError):
        return None


async def _query_cloud_ip_cascade(global_ip: str, client: httpx.AsyncClient) -> list[dict[str, Any]]:
    targets = (
        ("cloud_ip_ipwho", f"https://ipwho.is/{global_ip}" if global_ip else "https://ipwho.is/"),
        (
            "cloud_ip_geojs",
            f"https://get.geojs.io/v1/ip/geo/{global_ip}.json" if global_ip else "https://get.geojs.io/v1/ip/geo.json",
        ),
    )
    hits: list[dict[str, Any]] = []
    for src, url in targets:
        try:
            res = await client.get(url, timeout=3.0)
            body = res.json() if res.status_code == 200 else {}
            if not isinstance(body, dict) or (src == "cloud_ip_ipwho" and not body.get("success", True)):
                continue
            if coords := _valid_coord(
                body.get("latitude") or body.get("lat"), body.get("longitude") or body.get("lon") or body.get("lng")
            ):
                acc_raw = body.get("accuracy")
                acc_m = (
                    max(float(acc_raw) * 1000.0, 3000.0)
                    if src == "cloud_ip_geojs" and isinstance(acc_raw, (int, float))
                    else 12000.0
                )
                hits.append({"lat": coords[0], "lng": coords[1], "accuracy_m": min(acc_m, 35000.0), "source": src})
        except (httpx.HTTPError, ValueError):
            continue
    return hits


def _elect_best_candidate(candidates: list[dict[str, Any]]) -> dict[str, Any] | None:
    if not candidates:
        return None
    ranked = sorted(candidates, key=lambda c: float(c.get("accuracy_m") or 50000.0))
    best = ranked[0]
    best_acc = float(best.get("accuracy_m") or 50000.0)
    cluster = [
        c
        for c in ranked
        if float(c.get("accuracy_m") or 50000.0) <= max(best_acc * 3.0, 250.0)
        and abs(c["lat"] - best["lat"]) < 0.08
        and abs(c["lng"] - best["lng"]) < 0.08
    ]
    weights = [1.0 / max(float(c.get("accuracy_m") or 500.0), 15.0) ** 2 for c in cluster]
    w_sum = sum(weights)
    return {
        "lat": sum(c["lat"] * w for c, w in zip(cluster, weights)) / w_sum,
        "lng": sum(c["lng"] * w for c, w in zip(cluster, weights)) / w_sum,
        "accuracy_m": round(best_acc, 1),
        "source": str(best["source"]),
        "candidates_count": len(candidates),
    }


async def auto_locate_device(
    *,
    actor: dict[str, Any] | None = None,
    browser_lat: float | None = None,
    browser_lng: float | None = None,
    browser_accuracy_m: float | None = None,
    client_ip: str = "",
) -> dict[str, Any]:
    """Locate current device via W3C sensor, in-app presence pool, BeaconDB Wi-Fi, & cloud IP fusion."""
    candidates: list[dict[str, Any]] = []
    if b_coords := _valid_coord(browser_lat, browser_lng):
        candidates.append(
            {
                "lat": b_coords[0],
                "lng": b_coords[1],
                "accuracy_m": max(float(browser_accuracy_m or 65.0), 5.0),
                "source": "w3c_browser_geolocation",
            }
        )
    if actor and actor.get("id"):
        ps = presence_service.presence_service
        with ps._lock:
            pooled = ps._pool.elect_best(str(actor["id"]))
        if pooled and (p_coords := _valid_coord(pooled.get("latitude"), pooled.get("longitude"))):
            candidates.append(
                {
                    "lat": p_coords[0],
                    "lng": p_coords[1],
                    "accuracy_m": max(float(pooled.get("accuracy_m") or 80.0), 5.0),
                    "source": f"inapp_presence_{pooled.get('location_source') or 'gps'}",
                }
            )
    if (not candidates or min(c["accuracy_m"] for c in candidates) > 1500.0) and (
        not os.environ.get("PYTEST_CURRENT_TEST") or _TEST_TRANSPORT is not None
    ):
        global_ip = _global_client_ip(client_ip)
        kw: dict[str, Any] = {
            "timeout": 4.0,
            "follow_redirects": True,
            **({"transport": _TEST_TRANSPORT} if _TEST_TRANSPORT is not None else {}),
        }
        async with httpx.AsyncClient(**kw) as client:
            if (
                not global_ip
                and (bssids := await asyncio.to_thread(_scan_wifi_bssids))
                and (b_hit := await _query_cloud_beacondb(bssids, client))
            ):
                candidates.append(b_hit)
            candidates.extend(await _query_cloud_ip_cascade(global_ip, client))
    direct = [c for c in candidates if not str(c.get("source") or "").startswith("cloud_ip_")]
    id_only = [c for c in candidates if is_within_indonesia_bounds(c["lat"], c["lng"])]
    if not (elected := _elect_best_candidate(direct or id_only or candidates)):
        return {"resolved": False, "detail": "Lokasi perangkat belum dapat ditentukan."}
    rev = await reverse_geocode_indonesia(elected["lat"], elected["lng"])
    parts = [
        str(rev.get(k) or "").strip()
        for k in ("village", "suburb", "district", "city", "regency", "province")
        if str(rev.get(k) or "").strip()
    ]
    dedup_parts = list(dict.fromkeys(parts))
    rich_label = str(rev.get("formatted") or "").strip() or (
        ", ".join(dedup_parts) if dedup_parts else str(rev.get("display_name") or "").strip()
    )
    return {
        "resolved": True,
        **elected,
        "label": rich_label or "Indonesia",
    }
