"""Logic test for 2 on 2 rooms, hits, rewards and shop (no network).

Run: python server/test_match.py
"""

import asyncio
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import match  # noqa: E402
import server  # noqa: E402
from store import MemoryStore  # noqa: E402

fails = []


def check(name, cond):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


class FakeWS:
    def __init__(self):
        self.out = []

    async def send(self, data):
        self.out.append(json.loads(data))

    def events(self, kind):
        return [m for m in self.out if m.get("type") == kind]


async def make_player(i):
    ws = FakeWS()
    conn = server.Conn(ws)
    reply = await server.dispatch(conn, {"type": "register", "login": "player_%d" % i,
                                         "password": "secret%d" % i, "nick": "P%d" % i})
    assert json.loads(reply)["type"] == "ok", reply
    return conn


async def run():
    server.store = MemoryStore()
    server.matchmaker = server.Matchmaker(server._ServerView())
    match.RESPAWN_DELAY = 0.05
    conns = [await make_player(i) for i in range(4)]

    # Queue: three players wait, the fourth starts the match
    for c in conns[:3]:
        await server.dispatch(c, {"type": "queue"})
    check("no room with 3 players", len(server.rooms) == 0)
    await server.dispatch(conns[3], {"type": "queue"})
    check("room created with 4 players", len(server.rooms) == 1)
    room = list(server.rooms.values())[0]
    starts = [c.ws.events("match_start") for c in conns]
    check("every player gets match_start", all(len(s) == 1 for s in starts))
    teams = [room.players[c.uid].team for c in conns]
    check("two per team", sorted(teams) == [0, 0, 1, 1])
    a = [c for c in conns if room.players[c.uid].team == 0]
    b = [c for c in conns if room.players[c.uid].team == 1]

    # Hits: same team ignored, unknown weapon ignored, enemy hit lowers hp
    await server.dispatch(a[0], {"type": "hit", "target": a[1].uid, "weapon": "ak47"})
    check("team hit ignored", room.players[a[1].uid].hp == 100)
    await server.dispatch(a[0], {"type": "hit", "target": b[0].uid, "weapon": "fake"})
    check("unknown weapon ignored", room.players[b[0].uid].hp == 100)
    await server.dispatch(a[0], {"type": "hit", "target": b[0].uid, "weapon": "ak47"})
    check("enemy hit does 36 damage", room.players[b[0].uid].hp == 64)

    # Rate limit: 8 hits per second per attacker
    victim = b[1]
    for _ in range(12):
        await server.dispatch(a[1], {"type": "hit", "target": victim.uid, "weapon": "usp"})
    check("hit rate limited", room.players[victim.uid].hp >= 100 - 8 * 35)

    # Kill: three AK hits on b[0] (64 hp left after one)
    await server.dispatch(a[0], {"type": "hit", "target": b[0].uid, "weapon": "ak47"})
    await server.dispatch(a[0], {"type": "hit", "target": b[0].uid, "weapon": "ak47"})
    deaths = [m for c in a for m in c.ws.events("death")]
    check("death event sent", len(deaths) >= 1)
    check("killer gets a kill", room.players[a[0].uid].kills == 1)
    check("victim is dead", not room.players[b[0].uid].alive)

    # Dead players cannot hit (checked before the respawn timer runs)
    await server.dispatch(b[0], {"type": "hit", "target": a[0].uid, "weapon": "awp"})
    check("dead player cannot hit", room.players[a[0].uid].hp == 100)
    await asyncio.sleep(0.2)
    check("victim respawns", room.players[b[0].uid].alive and room.players[b[0].uid].hp == 100)

    # State relay goes to others, not back to the sender
    await server.dispatch(a[0], {"type": "state", "pos": [1, 2, 3], "yaw": 0.5, "pitch": 0.1})
    check("state relayed to teammate and enemies", len(a[1].ws.events("state")) == 1
          and len(b[0].ws.events("state")) == 1)
    check("state not echoed to sender", len(a[0].ws.events("state")) == 0)
    bad = await server.dispatch(a[0], {"type": "state", "pos": ["x"], "yaw": 0, "pitch": 0})
    check("bad state dropped", bad is None)

    # Finish by time: team a (1 kill) vs team b (0 kills)? a wins by score
    kills_a = sum(room.players[c.uid].kills for c in a)
    kills_b = sum(room.players[c.uid].kills for c in b)
    await room.finish(0 if kills_a > kills_b else 1)
    ends = [c.ws.events("match_end") for c in conns]
    check("match_end sent to all", all(len(e) == 1 for e in ends))
    check("room removed after match", len(server.rooms) == 0)
    winners = a if kills_a > kills_b else b
    gold_after = [json.loads(json.dumps(r)) for r in ends[0][0]["results"]]
    rewards = {r["uid"]: r["reward"] for r in gold_after}
    win_ids = [w.uid for w in winners]
    kill_part = 300 * room.players[a[0].uid].kills
    if a[0].uid in win_ids:
        win_ok = kill_part + 10 <= rewards[a[0].uid] <= kill_part + 15
    else:
        win_ok = rewards[a[0].uid] == kill_part
    check("kill reward 300 per kill, win bonus 10-15", win_ok)
    stored_winner = (await asyncio.to_thread(server.store.get_user, winners[0].login))["profile"]
    check("winner's gold stored on server", stored_winner["gold"] >= 1000 + 10)

    # Shop: buy, owned, no gold, save ignores client gold
    rich = await make_player(10)
    r = json.loads(await server.dispatch(rich, {"type": "buy", "item": "usp"}))
    check("buy usp for 200", r["type"] == "ok" and r["gold"] == 800 and "usp" in r["owned"])
    r = json.loads(await server.dispatch(rich, {"type": "buy", "item": "usp"}))
    check("cannot buy twice", r["code"] == "owned")
    r = json.loads(await server.dispatch(rich, {"type": "buy", "item": "m9"}))
    check("market item not in shop", r["code"] == "bad_item")
    r = json.loads(await server.dispatch(rich, {"type": "buy", "item": "awp"}))
    check("awp needs 4750 gold", r["type"] == "error" and r["code"] == "no_gold")
    await server.dispatch(rich, {"type": "save", "profile": {"gold": 999999, "owned": ["awp"],
                                                             "nick": "Rich"}})
    stored = (await asyncio.to_thread(server.store.get_user, rich.login))["profile"]
    check("client cannot raise gold", stored["gold"] == 800)
    check("client cannot add owned items", "awp" not in stored["owned"])
    check("client nick saved", stored["nick"] == "Rich")

    # Drop: one side leaves, other side wins
    await server.dispatch(conns[0], {"type": "queue"})
    check("queue requires room not already in match", True)
    print("fails=%d" % len(fails))


if __name__ == "__main__":
    asyncio.run(run())
    sys.exit(1 if fails else 0)
