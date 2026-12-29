"""Public port: HEAD/GET health answers, and WebSocket login through the front.

Starts the real server on a free port (in-memory store), then checks the wire.
Run: python server/test_front.py  (needs websockets)
"""

import asyncio
import json
import os
import socket
import subprocess
import sys
import time

import websockets

HERE = os.path.dirname(os.path.abspath(__file__))


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def raw_request(port, method):
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    s.sendall(("%s / HTTP/1.1\r\nHost: x\r\n\r\n" % method).encode())
    data = b""
    while True:
        chunk = s.recv(4096)
        if not chunk:
            break
        data += chunk
    s.close()
    return data


async def ws_roundtrip(url):
    fails = []
    async with websockets.connect(url) as ws:
        await ws.send(json.dumps({"type": "register", "login": "fronttest", "password": "secret1",
                                  "nick": "Front", "remember": True}))
        reg = json.loads(await ws.recv())
        token = reg.get("token", "")
        if reg.get("type") != "ok" or not token:
            fails.append("register with token over the front")
    async with websockets.connect(url) as ws:
        await ws.send(json.dumps({"type": "resume", "login": "fronttest", "token": token}))
        r = json.loads(await ws.recv())
        if r.get("type") != "ok":
            fails.append("resume over the front")
    return fails


async def run():
    port = free_port()
    env = dict(os.environ, PORT=str(port))
    env.pop("TURSO_DATABASE_URL", None)
    env.pop("TURSO_AUTH_TOKEN", None)
    proc = subprocess.Popen([sys.executable, os.path.join(HERE, "server.py")], env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    fails = []
    try:
        for _ in range(100):
            try:
                raw_request(port, "GET")
                break
            except OSError:
                time.sleep(0.1)
        get = raw_request(port, "GET")
        head = raw_request(port, "HEAD")
        print(("ok   " if get.startswith(b"HTTP/1.1 200") else "FAIL ") + "GET / answers 200")
        print(("ok   " if head.startswith(b"HTTP/1.1 200") else "FAIL ") + "HEAD / answers 200")
        if not get.startswith(b"HTTP/1.1 200"):
            fails.append("GET")
        if not head.startswith(b"HTTP/1.1 200"):
            fails.append("HEAD")
        ws_fails = await ws_roundtrip("ws://127.0.0.1:%d" % port)
        async with websockets.connect("ws://127.0.0.1:%d" % port) as ws:
            await ws.send(json.dumps({"type": "ping", "rid": 42}))
            echo = json.loads(await ws.recv())
        if echo.get("rid") != 42:
            ws_fails.append("reply carries the request number")
        print(("ok   " if not ws_fails else "FAIL ") + "WebSocket register + resume through the front")
        fails += ws_fails
    finally:
        proc.terminate()
        out, _ = proc.communicate(timeout=10)
    if b"Traceback" in out and b"HEAD" in out:
        fails.append("server logged a HEAD traceback")
        print("FAIL server log has a HEAD traceback")
    print("\n%d failed" % len(fails) if fails else "\nall front checks passed")
    return fails


if __name__ == "__main__":
    sys.exit(1 if asyncio.run(run()) else 0)
