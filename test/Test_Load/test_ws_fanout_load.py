"""Async L4 WebSocket fanout storm, 5 km radius scoping, coord-leak, & dead-socket purge tests."""

from __future__ import annotations

import asyncio
import json
import socket
import threading
import time
from typing import Any

import uvicorn
import websockets

from backend.app import main
from backend.app.realtime.broadcaster import IncidentBroadcaster
from backend.app.realtime.broadcaster import _FORBIDDEN_WS_COORD_KEYS, SubscriberMeta, build_ws_scope


class _LoadWebSocket:
    def __init__(self, *, fail_send: bool = False, delay_s: float = 0.0) -> None:
        self.fail_send = fail_send
        self.delay_s = delay_s
        self.received: list[dict[str, Any]] = []

    async def send_json(self, data: dict[str, Any]) -> None:
        if self.delay_s > 0:
            await asyncio.sleep(self.delay_s)
        if self.fail_send:
            raise ConnectionResetError("peer reset")
        self.received.append(data)


def _has_forbidden_coord_keys(node: Any) -> bool:
    if isinstance(node, dict):
        if any(k in _FORBIDDEN_WS_COORD_KEYS or k in {"_scope", "_match_context"} for k in node):
            return True
        return any(_has_forbidden_coord_keys(v) for v in node.values())
    if isinstance(node, list):
        return any(_has_forbidden_coord_keys(v) for v in node)
    return False


def test_150_ws_subscriber_fanout_5km_scoping_and_dead_socket_cleanup() -> None:
    async def _run() -> None:
        broadcaster = IncidentBroadcaster()
        near_sockets: list[_LoadWebSocket] = []
        far_sockets: list[_LoadWebSocket] = []
        dead_sockets: list[_LoadWebSocket] = []

        for idx in range(75):
            ws = _LoadWebSocket()
            near_sockets.append(ws)
            await broadcaster.register(
                ws,
                meta=SubscriberMeta(user_id=f"usr_near_{idx}", role="volunteer", latitude=-6.368, longitude=106.822),
            )
        for idx in range(50):
            ws = _LoadWebSocket()
            far_sockets.append(ws)
            await broadcaster.register(
                ws,
                meta=SubscriberMeta(user_id=f"usr_far_{idx}", role="volunteer", latitude=-6.597, longitude=106.806),
            )
        for idx in range(25):
            ws = _LoadWebSocket(fail_send=True)
            dead_sockets.append(ws)
            await broadcaster.register(
                ws,
                meta=SubscriberMeta(user_id=f"usr_dead_{idx}", role="volunteer", latitude=-6.368, longitude=106.822),
            )

        ticket = {
            "id": "MEDLOAD01",
            "title": "Uji Fanout 5 km",
            "status": "broadcast",
            "reporter_ref": "usr_rep_origin",
            "latitude": -6.3682,
            "longitude": 106.8225,
            "offered_to_list": [],
            "accepted_volunteer_ids": [],
        }
        frame = {
            "type": "incident.broadcast",
            "incident": {**ticket, "approx_latitude": -6.368, "approx_longitude": 106.822},
            "_scope": build_ws_scope(ticket, radius_m=5000.0),
        }

        t0 = time.perf_counter()
        delivered = await broadcaster.send(frame, _from_remote=True)
        elapsed_ms = (time.perf_counter() - t0) * 1000.0

        assert elapsed_ms < 300.0, f"150-subscriber fanout exceeded 300ms budget: {elapsed_ms:.1f}ms"
        assert delivered == 75
        assert all(len(ws.received) == 1 for ws in near_sockets)
        assert all(len(ws.received) == 0 for ws in far_sockets)
        assert all(not _has_forbidden_coord_keys(ws.received[0]) for ws in near_sockets)
        assert len(broadcaster._connections) == 125
        for dead in dead_sockets:
            assert dead not in broadcaster._connections

    asyncio.run(_run())


def test_live_loopback_uvicorn_ws_alerts_concurrency_smoke() -> None:
    sock = socket.socket()
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
    sock.close()

    cfg = uvicorn.Config(main.app, host="127.0.0.1", port=port, log_level="warning")
    server = uvicorn.Server(cfg)
    thread = threading.Thread(target=server.run, daemon=True)
    thread.start()
    try:
        deadline = time.time() + 10.0
        while not server.started and time.time() < deadline:
            time.sleep(0.05)
        assert server.started, "Uvicorn loopback load server failed to start."

        async def _ws_storm() -> None:
            uri = f"ws://127.0.0.1:{port}/ws/alerts?lat=-6.368&lng=106.822"

            async def _client_cycle() -> None:
                async with websockets.connect(uri) as ws:
                    hello = json.loads(await asyncio.wait_for(ws.recv(), timeout=3.0))
                    assert hello["type"] == "hello"
                    await ws.send(json.dumps({"type": "ping"}))
                    pong = json.loads(await asyncio.wait_for(ws.recv(), timeout=3.0))
                    assert pong["type"] == "pong"

            await asyncio.gather(*(_client_cycle() for _ in range(15)))

        asyncio.run(_ws_storm())
    finally:
        server.should_exit = True
        thread.join(timeout=5.0)
