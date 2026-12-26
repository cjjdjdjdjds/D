"""Smoke test: runs the server with the in-memory store and checks the protocol.

Run: python server/test_server.py  (needs websockets)
"""

import asyncio
import json
import os
import subprocess
import sys
import time

import websockets

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = 8799
URL = "ws://127.0.0.1:%d" % PORT


async def send(ws, obj):
    await ws.send(json.dumps(obj))
    return json.loads(await ws.recv())


async def check(name, cond, fails):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


async def run_checks():
    fails = []
    async with websockets.connect(URL) as ws:
        r = await send(ws, {"type": "ping"})
        await check("ping", r.get("type") == "ok", fails)

        r = await send(ws, {"type": "save", "profile": {}})
        await check("save before login refused", r.get("code") == "not_logged_in", fails)

        r = await send(ws, {"type": "register", "login": "ab", "password": "secret1"})
        await check("short login refused", r.get("code") == "bad_login", fails)

        r = await send(ws, {"type": "register", "login": "player_1", "password": "123"})
        await check("short password refused", r.get("code") == "bad_password", fails)

        r = await send(ws, {"type": "register", "login": "player_1", "password": "secret1", "nick": "  Вася  "})
        await check("register ok", r.get("type") == "ok" and r.get("action") == "register", fails)
        await check("uid is 8 digits", len(r.get("uid", "")) == 8 and r.get("uid", "").isdigit(), fails)
        await check("start gold 1000", r.get("profile", {}).get("gold") == 1000, fails)

        r = await send(ws, {"type": "save", "profile": {"gold": 1500, "owned": ["usp"], "nick": "Вася"}})
        await check("save profile", r.get("type") == "ok", fails)

    async with websockets.connect(URL) as ws:
        r = await send(ws, {"type": "register", "login": "player_1", "password": "other123"})
        await check("duplicate login refused", r.get("code") == "exists", fails)

        r = await send(ws, {"type": "login", "login": "player_1", "password": "wrong!!"})
        await check("wrong password refused", r.get("code") == "bad_credentials", fails)

        r = await send(ws, {"type": "login", "login": "nobody", "password": "secret1"})
        await check("unknown login refused", r.get("code") == "bad_credentials", fails)

        r = await send(ws, {"type": "login", "login": "player_1", "password": "secret1"})
        await check("login ok", r.get("type") == "ok", fails)
        await check("gold from client ignored (stays 1000)", r.get("profile", {}).get("gold") == 1000, fails)
        await check("owned from client ignored", r.get("profile", {}).get("owned") == ["ak47", "knife"], fails)
        r = await send(ws, {"type": "buy", "item": "usp"})
        await check("buy works after login", r.get("type") == "ok" and r.get("gold") == 800, fails)

        r = await send(ws, {"type": "save", "profile": {"gold": 1700, "owned": ["usp"]}})
        await check("save after login", r.get("type") == "ok", fails)

        r = await send(ws, {"type": "save", "profile": "not-an-object"})
        await check("non-object profile refused", r.get("code") == "bad_profile", fails)

    return fails


def main():
    env = dict(os.environ, PORT=str(PORT))
    env.pop("TURSO_DATABASE_URL", None)
    env.pop("TURSO_AUTH_TOKEN", None)
    proc = subprocess.Popen([sys.executable, os.path.join(HERE, "server.py")], env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        for _ in range(100):
            if proc.poll() is not None:
                print(proc.stdout.read())
                sys.exit("server exited")
            try:
                import socket
                socket.create_connection(("127.0.0.1", PORT), timeout=0.2).close()
                break
            except OSError:
                time.sleep(0.1)
        fails = asyncio.run(run_checks())
    finally:
        proc.terminate()
        proc.wait(timeout=5)
    print("fails=%d" % len(fails))
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
