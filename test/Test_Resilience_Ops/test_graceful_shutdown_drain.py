"""Subprocess graceful shutdown drain test verifying WS Close 1012 and SQLite rehydration."""

from __future__ import annotations

import asyncio
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import time

import httpx
import websockets
from websockets.exceptions import ConnectionClosed

_REPO_ROOT = Path(__file__).resolve().parents[2]


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def _spawn_uvicorn(port: int, db_path: Path, media_dir: Path) -> subprocess.Popen[str]:
    env = {
        **os.environ,
        "STATE_BACKEND": "sqlite",
        "STATE_PATH": str(db_path),
        "MEDIA_DIR": str(media_dir),
        "APP_ENV": "development",
        "REDIS_URL": "",
        "COMMENCYS_FORCE_MEMORY_REDIS": "1",
        "LAYA_BASE_URL": "",
        "OSRM_BASE_URL": "",
        "TRIAGE_SWEEP_INTERVAL_S": "0",
        "PYTHONUNBUFFERED": "1",
    }
    kwargs: dict[str, object] = {
        "cwd": str(_REPO_ROOT),
        "env": env,
        "stdout": subprocess.PIPE,
        "stderr": subprocess.PIPE,
        "text": True,
    }
    if os.name == "nt":
        kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP
    return subprocess.Popen(
        [sys.executable, "-m", "uvicorn", "backend.app.main:app", "--host", "127.0.0.1", "--port", str(port), "--log-level", "warning"],
        **kwargs,  # type: ignore[arg-type]
    )


def _wait_ready(base_url: str, proc: subprocess.Popen[str], timeout_s: float = 25.0) -> None:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise AssertionError(f"uvicorn exited prematurely ({proc.returncode}): {proc.stderr.read() if proc.stderr else ''}")
        try:
            r = httpx.get(f"{base_url}/health", timeout=0.5)
            if r.status_code == 200:
                return
        except httpx.HTTPError:
            pass
        time.sleep(0.1)
    raise TimeoutError(f"uvicorn did not become healthy at {base_url}")


def _send_graceful_stop(proc: subprocess.Popen[str]) -> None:
    if os.name == "nt":
        proc.send_signal(signal.CTRL_BREAK_EVENT)
    else:
        proc.terminate()


async def _ws_connect_and_wait_drain(ws_url: str, proc: subprocess.Popen[str]) -> int | None:
    async with websockets.connect(ws_url, open_timeout=5.0) as ws:
        hello = await asyncio.wait_for(ws.recv(), timeout=5.0)
        assert "commencys-mvp" in str(hello)
        _send_graceful_stop(proc)
        try:
            while True:
                await asyncio.wait_for(ws.recv(), timeout=6.0)
        except ConnectionClosed as closed:
            return closed.rcvd.code if closed.rcvd is not None else closed.code
    return None


def test_graceful_shutdown_closes_ws_1012_and_persists_sos_across_restart(tmp_path: Path) -> None:
    db_path = tmp_path / "drain_state.sqlite3"
    media_dir = tmp_path / "media"
    port1 = _free_port()
    base1 = f"http://127.0.0.1:{port1}"
    proc1 = _spawn_uvicorn(port1, db_path, media_dir)
    ticket_id = ""
    try:
        _wait_ready(base1, proc1)
        sos = httpx.post(
            f"{base1}/api/incidents",
            json={"title": "SOS Drain Probe", "latitude": -6.364, "longitude": 106.828, "location_source": "gps"},
            timeout=5.0,
        )
        assert sos.status_code == 201, sos.text
        ticket_id = sos.json()["id"]

        close_code = asyncio.run(_ws_connect_and_wait_drain(f"ws://127.0.0.1:{port1}/ws/alerts", proc1))
        assert close_code == 1012, f"Expected WS close code 1012 (Service Restart), got {close_code}"
        proc1.wait(timeout=15.0)
    finally:
        if proc1.poll() is None:
            proc1.kill()
            proc1.wait(timeout=3.0)

    port2 = _free_port()
    base2 = f"http://127.0.0.1:{port2}"
    proc2 = _spawn_uvicorn(port2, db_path, media_dir)
    try:
        _wait_ready(base2, proc2)
        rehydrated = httpx.get(f"{base2}/api/incidents/{ticket_id}", timeout=5.0)
        assert rehydrated.status_code == 200, rehydrated.text
        assert rehydrated.json()["id"] == ticket_id
    finally:
        _send_graceful_stop(proc2)
        try:
            proc2.wait(timeout=6.0)
        except subprocess.TimeoutExpired:
            proc2.kill()
            proc2.wait(timeout=3.0)
