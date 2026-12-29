"""Remember me: token login, logout, and what the server never sends back.

Run: python server/test_session.py  (needs websockets)
"""

import asyncio
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import server  # noqa: E402
from store import MemoryStore  # noqa: E402


class FakeWs:
    async def close(self, code=None, reason=None):
        pass


def fresh_conn():
    return server.Conn(FakeWs())


async def check(name, cond, fails):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


async def run():
    fails = []
    server.store = MemoryStore()
    reg = json.loads(await server.handle_register(fresh_conn(), {
        "login": "remme", "password": "secret1", "nick": "Remme", "remember": True}))
    await check("register with remember gives a token", bool(reg.get("token")), fails)
    await check("register reply has no session hash", "session" not in reg.get("profile", {}), fails)

    token = reg.get("token", "")
    stored = server.store.get_user("remme")["profile"]["session"]
    await check("server keeps only a hash of the token", stored != token and len(stored) == 64, fails)

    r = json.loads(await server.handle_resume(fresh_conn(), {"login": "remme", "token": token}))
    await check("resume with the right token signs in", r.get("type") == "ok" and r.get("uid"), fails)

    r = json.loads(await server.handle_resume(fresh_conn(), {"login": "remme", "token": "wrong"}))
    await check("resume with a wrong token is refused", r.get("code") == "bad_session", fails)

    r = json.loads(await server.handle_resume(fresh_conn(), {"login": "remme", "token": ""}))
    await check("resume with an empty token is refused", r.get("code") == "bad_session", fails)

    r = json.loads(await server.handle_login(fresh_conn(), {"login": "remme", "password": "secret1"}))
    await check("login without remember gives no token", r.get("type") == "ok" and "token" not in r, fails)
    await check("login reply has no session hash", "session" not in r.get("profile", {}), fails)

    conn = fresh_conn()
    await server.handle_login(conn, {"login": "remme", "password": "secret1", "remember": True})
    r = json.loads(await server.handle_logout(conn))
    await check("logout ok", r.get("type") == "ok", fails)
    r = json.loads(await server.handle_resume(fresh_conn(), {"login": "remme", "token": token}))
    await check("old token stops working after logout", r.get("code") == "bad_session", fails)

    # a save from the client must not bring back or change the session
    conn = fresh_conn()
    await server.handle_login(conn, {"login": "remme", "password": "secret1", "remember": True})
    await server.handle_save(conn, {"profile": {"session": "hacked", "gold": 5}})
    stored = server.store.get_user("remme")["profile"]
    await check("save cannot overwrite the session", stored.get("session") not in (None, "hacked"), fails)

    print("\n%d failed" % len(fails) if fails else "\nall session checks passed")
    return fails


if __name__ == "__main__":
    sys.exit(1 if asyncio.run(run()) else 0)
