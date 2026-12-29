"""Admin tools: access, bans, item grants. Uses the in-memory store.

Run: python server/test_admin.py  (needs websockets)
"""

import asyncio
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import server  # noqa: E402
from store import MemoryStore  # noqa: E402

SALT = "ab" * 16


class FakeWs:
    def __init__(self):
        self.closed = None

    async def close(self, code=None, reason=None):
        self.closed = (code, reason)


def conn_for(login, uid, nick):
    c = server.Conn(FakeWs())
    c.login, c.uid, c.nick = login, uid, nick
    return c


def add_user(login, uid, nick, password):
    profile = server.default_profile(nick)
    pass_hash = server.hash_password(password, SALT)
    server.store.create_user(login, pass_hash, SALT, uid, nick, profile)


async def check(name, cond, fails):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


async def run():
    fails = []
    server.store = MemoryStore()
    add_user("boss", "92411361", "Boss", "secret1")
    add_user("pl", "11111111", "Pl", "secret1")
    admin = conn_for("boss", "92411361", "Boss")
    player = conn_for("pl", "11111111", "Pl")
    server._online.update({admin, player})

    r = json.loads(await server.dispatch(player, {"type": "admin_find", "uid": "92411361"}))
    await check("non-admin is refused", r.get("code") == "forbidden", fails)

    r = json.loads(await server.dispatch(admin, {"type": "admin_find", "uid": "11111111"}))
    await check("admin finds a player by ID", r.get("type") == "ok" and r["player"]["nick"] == "Pl", fails)

    r = json.loads(await server.dispatch(admin, {"type": "admin_find", "uid": "1234"}))
    await check("bad ID format refused", r.get("code") == "bad_uid", fails)

    r = json.loads(await server.dispatch(admin, {"type": "admin_find", "uid": "99999999"}))
    await check("unknown ID: not found", r.get("code") == "not_found", fails)

    r = json.loads(await server.dispatch(admin, {"type": "admin_list", "query": "pl"}))
    await check("list finds by nick", [p["uid"] for p in r.get("players", [])] == ["11111111"], fails)

    r = json.loads(await server.dispatch(admin, {"type": "admin_give", "uid": "11111111", "item": "m9"}))
    await check("admin gives a market knife", r.get("type") == "ok" and "m9" in r["player"]["owned"], fails)

    r = json.loads(await server.dispatch(admin, {"type": "admin_give", "uid": "92411361", "item": "m9"}))
    await check("admin gives an item to self", r.get("type") == "ok" and "m9" in r["player"]["owned"], fails)

    r = json.loads(await server.dispatch(admin, {"type": "admin_give", "uid": "11111111", "item": "hack"}))
    await check("unknown item refused", r.get("code") == "bad_item", fails)

    r = json.loads(await server.dispatch(admin, {"type": "admin_ban", "uid": "92411361", "seconds": 0}))
    await check("cannot ban yourself", r.get("code") == "self", fails)

    r = json.loads(await server.dispatch(admin, {"type": "admin_ban", "uid": "11111111", "seconds": 3600,
                                                 "reason": "test"}))
    await check("temporary ban applied", r.get("type") == "ok" and r["player"]["ban"] is not None, fails)
    await check("banned player is disconnected", player.ws.closed == (4003, "banned"), fails)

    login = await server.handle_login(server.Conn(FakeWs()), {"login": "pl", "password": "secret1"})
    await check("banned account cannot log in", json.loads(login).get("code") == "banned", fails)

    # the player saves a profile trying to clear the ban: the server keeps it
    await server.handle_save(player, {"profile": {"gold": 999999, "ban": None}})
    stored = server.store.get_user("pl")["profile"]
    await check("save cannot clear a ban", server.active_ban(stored) is not None, fails)
    await check("save cannot raise gold", stored.get("gold") != 999999, fails)

    r = json.loads(await server.dispatch(admin, {"type": "admin_unban", "uid": "11111111"}))
    await check("unban works", r.get("type") == "ok" and r["player"]["ban"] is None, fails)
    login = json.loads(await server.handle_login(server.Conn(FakeWs()), {"login": "pl", "password": "secret1"}))
    await check("unbanned account logs in", login.get("type") == "ok" and login.get("admin") is False, fails)

    r = json.loads(await server.dispatch(admin, {"type": "admin_ban", "uid": "11111111", "seconds": 0}))
    await check("permanent ban (0 seconds)", r["player"]["ban"]["until"] == server.PERMANENT, fails)

    expired = {"ban": {"until": time.time() - 5}}
    await check("expired ban is not active", server.active_ban(expired) is None, fails)

    login = json.loads(await server.handle_login(server.Conn(FakeWs()), {"login": "boss", "password": "secret1"}))
    await check("admin login reports admin", login.get("admin") is True, fails)

    print("\n%d failed" % len(fails) if fails else "\nall admin checks passed")
    return fails


if __name__ == "__main__":
    sys.exit(1 if asyncio.run(run()) else 0)
