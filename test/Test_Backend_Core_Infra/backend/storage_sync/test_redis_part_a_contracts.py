"""Deterministic offline verification of Part A Redis 3-tier transport, wire, memory, session, OTP & JIT contracts."""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import socket
import threading
import time
from typing import Any

from fastapi import HTTPException
import pytest

from backend.app.auth.tokens import consume_admin_jit_token, issue_admin_jit_token
from backend.app.auth.otp_service import (
    OtpChallenge,
    consume_challenge_redis,
    lookup_challenge,
    store_challenge,
)
from backend.app.auth.seed_users import default_seed_users
from backend.app.cache import (
    CONSUME_IF_MATCH_LUA,
    MemoryRedisFallback,
    RedisClientProxy,
    RedisRemoteTransport,
    SessionMicroCache,
    redis_client,
)
from backend.app.cache.transport.resp_wire import build_wire_cmd, encode_resp_command, execute_resp_batch


def test_build_wire_cmd_supports_zadd_dict_hset_mget_and_georadius() -> None:
    assert build_wire_cmd("zadd", ("active_users", {"u1": 10.5, "u2": 20.0}), {}) == [
        "ZADD", "active_users", 10.5, "u1", 20.0, "u2",
    ]
    assert build_wire_cmd("mget", (["k1", "k2"],), {}) == ["MGET", "k1", "k2"]
    assert build_wire_cmd("hset", ("h:1",), {"mapping": {"a": "1"}}) == ["HSET", "h:1", "a", "1"]
    assert build_wire_cmd("georadius", ("geo:1", 106.8, -6.3, 500, "m"), {}) == [
        "GEORADIUS", "geo:1", 106.8, -6.3, 500, "m", "WITHDIST", "ASC",
    ]


def test_encode_resp_command_preserves_raw_bytes_and_pooled_loopback_roundtrip() -> None:
    wire = encode_resp_command(["SET", b"\x00\xffbin"])
    assert b"\x00\xffbin\r\n" in wire
    assert b"b'\\" not in wire

    accepted_conns = 0
    seen_auth = 0
    cmds: list[bytes] = []

    server = socket.create_server(("127.0.0.1", 0))
    port = server.getsockname()[1]

    def _serve() -> None:
        nonlocal accepted_conns, seen_auth
        server.settimeout(2.0)
        conn, _ = server.accept()
        accepted_conns += 1
        with conn:
            rfile = conn.makefile("rwb")
            for _ in range(4):
                hdr = rfile.readline()
                if not hdr:
                    break
                argc = int(hdr[1:].strip())
                parts: list[bytes] = []
                for _ in range(argc):
                    n = int(rfile.readline()[1:].strip())
                    parts.append(rfile.read(n))
                    rfile.read(2)
                cmds.append(b" ".join(parts))
                if parts[0] == b"AUTH":
                    seen_auth += 1
                rfile.write(b"+PONG\r\n" if parts[0] == b"PING" else b"+OK\r\n")
                rfile.flush()

    t = threading.Thread(target=_serve, daemon=True)
    t.start()
    try:
        url = f"redis://default:s3cr3t@127.0.0.1:{port}"
        assert execute_resp_batch(url, [["PING"]], timeout_s=1.0) == ["PONG"]
        assert execute_resp_batch(url, [["SET", "k", "v"]], timeout_s=1.0) == ["OK"]
        assert execute_resp_batch(url, [["PING"]], timeout_s=1.0) == ["PONG"]
        assert accepted_conns == 1
        assert seen_auth == 1
        assert len(cmds) == 4
    finally:
        from backend.app.cache.transport.resp_wire import clear_resp_pools

        clear_resp_pools()
        server.close()
        t.join(timeout=1.0)


def test_http_rest_pipeline_error_and_half_open_auto_recovery() -> None:
    state: dict[str, Any] = {"mode": "error_quota", "calls": []}

    class _Handler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:
            return

        def do_POST(self) -> None:
            length = int(self.headers.get("Content-Length", "0"))
            cmds = json.loads(self.rfile.read(length).decode("utf-8"))
            state["calls"].append(cmds)
            if state["mode"] == "error_quota":
                body = json.dumps([{"error": "ERR max daily request limit exceeded"}]).encode("utf-8")
                self.send_response(200)
                self.end_headers()
                self.wfile.write(body)
                return
            out = []
            for cmd in cmds:
                if cmd[0] == "PING":
                    out.append({"result": "PONG"})
                elif cmd[0] == "EVAL":
                    out.append({"result": 0})
                else:
                    out.append({"result": "OK"})
            self.send_response(200)
            self.end_headers()
            self.wfile.write(json.dumps(out).encode("utf-8"))

    srv = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
    thr = threading.Thread(target=srv.serve_forever, daemon=True)
    thr.start()
    try:
        proxy = RedisClientProxy(
            RedisRemoteTransport(rest_url=f"http://127.0.0.1:{srv.server_port}", rest_token="tok", timeout_s=1.0),
            fallback_cooldown_s=0.05,
        )
        # Triggers item["error"] check -> marks fallback
        assert proxy.ping() == "PONG"
        assert proxy.using_fallback is True
        assert "quota" in (proxy.fallback_reason or "").lower()

        # Recover when remote heals and cooldown expires + status probe
        state["mode"] = "ok"
        st = proxy.status(probe_remote=True)
        assert st.using_fallback is False
        assert st.mode == "redis"

        # Remote EVAL runs FIRST and does NOT pre-mutate memory_store
        proxy.memory_store.set("otp:once", "123456", ex=60)
        assert proxy.eval(CONSUME_IF_MATCH_LUA, 1, "otp:once", "123456") == 0
        assert proxy.memory_store.get("otp:once") == "123456"
    finally:
        srv.shutdown()
        srv.server_close()


def test_memory_fallback_collection_ttl_bounds_keys_and_lua_concurrency() -> None:
    store = MemoryRedisFallback(max_keys=3)
    store.sadd("s:exp", "a")
    assert store.expire("s:exp", 0.05) == 1
    assert store.ttl("s:exp") >= 0
    time.sleep(0.08)
    assert store.smembers("s:exp") == []
    assert store.ttl("s:exp") == -2

    for i in range(5):
        store.zadd("z:" + str(i), float(i), f"m{i}")
    assert len(store.zsets) <= 3
    assert "z:4" in store.keys("z:*")
    assert store.zrangebyscore("z:4", 0, 10) == ["m4"]
    assert store.zremrangebyscore("z:4", 0, 10) == 1

    with pytest.raises(ValueError):
        store.eval("return redis.call('FLUSHALL')", 0)

    store.set("race:key", "secret", ex=60)
    with ThreadPoolExecutor(max_workers=8) as pool:
        outcomes = list(pool.map(lambda _: store.eval(CONSUME_IF_MATCH_LUA, 1, "race:key", "secret"), range(8)))
    assert sum(outcomes) == 1


def test_session_micro_cache_otp_cross_worker_and_jit_replay_protection() -> None:
    cache = SessionMicroCache(client=redis_client, mem_ttl_s=2.5)
    cache.register_session("u1", "short-jti", ttl_s=1)
    assert cache._mem["short-jti"]["exp"] - time.time() <= 1.05
    cache.revoke_jti("short-jti")
    assert "short-jti" not in redis_client.smembers("auth:user-sessions:u1")

    worker1_reg: dict[str, OtpChallenge] = {}
    worker2_reg: dict[str, OtpChallenge] = {}
    ch = OtpChallenge(
        challenge_id="ch_1", purpose="login", user_id="u_otp", email="otp@example.com",
        username="otpuser", otp_code="654321", expires_at=time.time() + 120,
        lookup_keys=("ch_1", "otp@example.com"),
    )
    store_challenge(worker1_reg, ch)
    restored = lookup_challenge(worker2_reg, "otp@example.com")
    assert restored is not None and restored.challenge_id == "ch_1"
    consume_challenge_redis(restored, "654321")
    assert redis_client.get("otp:login:u_otp") is None
    assert redis_client.get("otp:payload:ch_1") is None

    admin = next(u for u in default_seed_users() if u["role"] == "admin")
    users = {admin["id"]: admin}
    jit_w1: dict[str, str] = {}
    jit_w2: dict[str, str] = {}
    issued = issue_admin_jit_token(users, jit_w1, admin["id"], admin["plain_password"] if "plain_password" in admin else "J0sh_j*l3K_G4nt3ng")
    assert consume_admin_jit_token(jit_w2, issued["jit_token"], admin["id"])
    with pytest.raises(HTTPException) as replay_err:
        consume_admin_jit_token(jit_w1, issued["jit_token"], admin["id"])
    assert replay_err.value.status_code == 403
