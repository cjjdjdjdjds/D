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
    match.BUY_TIME = 0.3
    match.ROUND_TIME = 3.0
    match.ROUND_END_DELAY = 0.05
    conns = [await make_player(i) for i in range(4)]

    # Queue: three players wait, the fourth starts the match
    for c in conns[:3]:
        await server.dispatch(c, {"type": "queue"})
    check("no room with 3 players", len(server.rooms) == 0)
    await server.dispatch(conns[3], {"type": "queue"})
    check("room created with 4 players", len(server.rooms) == 1)
    room = list(server.rooms.values())[0]
    check("every player gets match_start", all(len(c.ws.events("match_start")) == 1 for c in conns))
    check("match_start has the rounds to win", conns[0].ws.events("match_start")[0]
          .get("rounds_to_win") == 10)
    teams = [room.players[c.uid].team for c in conns]
    check("two per team", sorted(teams) == [0, 0, 1, 1])
    a = [c for c in conns if room.players[c.uid].team == 0]
    b = [c for c in conns if room.players[c.uid].team == 1]
    await asyncio.sleep(0.05)

    # Round 1 buy phase: everyone respawns with the USP pistol only
    check("round 1 starts in the buy phase", room.phase == "buy" and room.round == 1)
    own = [[m for m in c.ws.events("respawn") if m["uid"] == c.uid][-1] for c in conns]
    check("everyone gets the USP round loadout", all(
        m.get("loadout") == {"primary": "", "secondary": "usp"} for m in own))
    check("everyone starts with 800 money", all(m.get("money") == 800 for m in own))
    check("teammates see no loadout or money", all(
        "loadout" not in m and "money" not in m for c in conns for m in c.ws.events("respawn")
        if m.get("uid") != c.uid))
    rounds = [m for m in conns[0].ws.events("round") if m["phase"] == "buy"]
    check("buy phase timer sent", bool(rounds) and rounds[-1]["seconds"] == 0.3)
    await server.dispatch(a[0], {"type": "hit", "target": b[0].uid, "weapon": "ak47"})
    check("no damage in the buy phase", room.players[b[0].uid].hp == 100)
    await asyncio.sleep(0.35)
    check("round goes live after the buy phase", room.phase == "live")

    # Hits: same team ignored, unknown weapon ignored, enemy hit lowers hp
    await server.dispatch(a[0], {"type": "hit", "target": a[1].uid, "weapon": "ak47"})
    check("team hit ignored", room.players[a[1].uid].hp == 100)
    await server.dispatch(a[0], {"type": "hit", "target": b[0].uid, "weapon": "fake"})
    check("unknown weapon ignored", room.players[b[0].uid].hp == 100)
    await server.dispatch(a[0], {"type": "hit", "target": b[0].uid, "weapon": "ak47"})
    check("enemy hit does 36 damage", room.players[b[0].uid].hp == 64)

    # Rate limit: 8 hits per second per attacker (high hp so the target stays alive)
    victim = b[1]
    room.players[victim.uid].hp = 100000
    for _ in range(12):
        await server.dispatch(a[1], {"type": "hit", "target": victim.uid, "weapon": "usp"})
    check("hit rate limited", room.players[victim.uid].hp >= 100000 - 8 * 35)
    room.players[victim.uid].hp = 100

    # Kill: two AK hits on b[0] (64 hp left after one)
    await server.dispatch(a[0], {"type": "hit", "target": b[0].uid, "weapon": "ak47"})
    await server.dispatch(a[0], {"type": "hit", "target": b[0].uid, "weapon": "ak47"})
    check("death event sent", len(a[0].ws.events("death")) >= 1)
    check("killer gets a kill", room.players[a[0].uid].kills == 1)
    check("ak kill pays 300 match money", room.players[a[0].uid].money == 1100)
    check("killer gets the money event", a[0].ws.events("money")[-1].get("money") == 1100)
    check("victim is dead", not room.players[b[0].uid].alive)

    # Dead players cannot hit; the round goes on while a teammate is alive
    await server.dispatch(b[0], {"type": "hit", "target": a[0].uid, "weapon": "awp"})
    check("dead player cannot hit", room.players[a[0].uid].hp == 100)
    check("round still live while a teammate lives", room.phase == "live")

    # State relay goes to others, not back to the sender
    await server.dispatch(a[0], {"type": "state", "pos": [1, 2, 3], "yaw": 0.5, "pitch": 0.1})
    check("state relayed to teammate and enemies", len(a[1].ws.events("state")) == 1
          and len(b[0].ws.events("state")) == 1)
    check("state not echoed to sender", len(a[0].ws.events("state")) == 0)
    bad = await server.dispatch(a[0], {"type": "state", "pos": ["x"], "yaw": 0, "pitch": 0})
    check("bad state dropped", bad is None)

    # Round 1 ends when the whole team of b is dead: team a wins the round
    room.players[victim.uid].hp = 1
    await server.dispatch(a[0], {"type": "hit", "target": victim.uid, "weapon": "usp"})
    check("round_end sent to all", all(c.ws.events("round_end") for c in conns))
    check("victim kill pays 300 more", room.players[a[0].uid].money == 1400)
    ends = conns[0].ws.events("round_end")
    check("team a wins round 1", ends[-1]["winner"] == 0 and ends[-1]["score"] == [1, 0])
    await asyncio.sleep(0.1)
    check("round 2 buy phase starts after the result", room.round == 2 and room.phase == "buy")
    check("everyone is alive again", all(p.alive for p in room.players.values()))
    own_round2 = [m for m in a[0].ws.events("respawn") if m["uid"] == a[0].uid][-1]
    check("money carries over to round 2 (kill money of round 1 kept)", own_round2.get("money") == 1400)

    # Round 2 buy phase: money and guns
    r = json.loads(await server.dispatch(a[0], {"type": "combat_buy", "item": "awp"}))
    check("awp (4750) too expensive", r.get("code") == "no_money")
    r = json.loads(await server.dispatch(a[0], {"type": "combat_buy", "item": "ak47"}))
    check("ak47 (2700) too expensive", r.get("code") == "no_money")
    r = json.loads(await server.dispatch(a[0], {"type": "combat_buy", "item": "deagle"}))
    check("buy deagle (700) with match money", r.get("type") == "ok" and r["money"] == 700)
    check("purchase does not touch gold", (await stored(a[0]))["gold"] == 1000)
    check("owner gets the new loadout at once", a[0].ws.events("loadout")[-1]["loadout"]
          == {"primary": "", "secondary": "deagle"})
    r = json.loads(await server.dispatch(a[0], {"type": "combat_buy", "item": "m9"}))
    check("market item cannot be bought in a match", r.get("code") == "bad_item")
    r = json.loads(await server.dispatch(a[0], {"type": "combat_buy", "item": "deagle"}))
    check("cannot buy the same gun twice in a round", r.get("code") == "owned")
    await asyncio.sleep(0.35)
    check("round 2 live", room.phase == "live")
    r = json.loads(await server.dispatch(a[0], {"type": "combat_buy", "item": "usp"}))
    check("no buying in the live phase", r.get("code") == "not_buy_phase")

    # Round 2 ends by time: nobody wins the round
    await asyncio.sleep(3.1)
    ends = conns[0].ws.events("round_end")
    check("time up is a draw", ends[-1]["winner"] == -1 and ends[-1]["score"] == [1, 0])
    await asyncio.sleep(0.1)
    check("round 3 starts after a draw", room.round == 3 and room.phase == "buy")

    # Finish: only the winning team gets account gold (10-15), kill money is not paid out
    stored_before = {c.uid: (await stored(c))["gold"] for c in conns}
    await room.finish(0)
    ends = [c.ws.events("match_end") for c in conns]
    check("match_end sent to all", all(len(e) == 1 for e in ends))
    check("room removed after match", len(server.rooms) == 0)
    results = {r["uid"]: r for r in ends[0][0]["results"]}
    check("winners get 10-15 gold", all(10 <= results[c.uid]["reward"] <= 15 for c in a))
    check("losers get no gold", all(results[c.uid]["reward"] == 0 for c in b))
    gained = True
    for c in conns:
        gained = gained and (await stored(c))["gold"] - stored_before[c.uid] == results[c.uid]["reward"]
    check("stored gold matches the reward", gained)
    check("match_end carries the score", ends[0][0].get("score") == [1, 0])
    check("rounds to win: 10 for 2 on 2, 8 for 1 on 1",
          match.ROUNDS_TO_WIN["team"] == 10 and match.ROUNDS_TO_WIN["duel"] == 8)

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
    stored_profile = (await asyncio.to_thread(server.store.get_user, rich.login))["profile"]
    check("client cannot raise gold", stored_profile["gold"] == 800)
    check("client cannot add owned items", "awp" not in stored_profile["owned"])
    check("client nick saved", stored_profile["nick"] == "Rich")


async def set_profile(conn, **fields):
    user = await asyncio.to_thread(server.store.get_user, conn.login)
    profile = user["profile"]
    profile.update(fields)
    await asyncio.to_thread(server.store.save_profile, conn.login, profile)


async def stored(conn):
    return (await asyncio.to_thread(server.store.get_user, conn.login))["profile"]


async def run_market_and_combat():
    server.store = MemoryStore()
    server.matchmaker = server.Matchmaker(server._ServerView())
    print("-- market")
    seller, buyer, other = [await make_player(i) for i in (30, 31, 32)]
    await set_profile(seller, owned=["ak47", "knife", "m9"], gold=100)
    await set_profile(buyer, gold=2000)

    r = json.loads(await server.dispatch(other, {"type": "market_sell", "item": "m9", "price": 1500}))
    check("sell refused when not owned", r.get("code") == "not_owned")
    r = json.loads(await server.dispatch(seller, {"type": "market_sell", "item": "m9", "price": 0}))
    check("price 0 refused", r.get("code") == "bad_price")
    r = json.loads(await server.dispatch(seller, {"type": "market_sell", "item": "m9", "price": True}))
    check("bool price refused", r.get("code") == "bad_price")
    r = json.loads(await server.dispatch(seller, {"type": "market_sell", "item": "awp", "price": 5}))
    check("only market items can be sold", r.get("code") == "bad_item")

    r = json.loads(await server.dispatch(seller, {"type": "market_sell", "item": "m9", "price": 1500}))
    check("sell m9 for 1500", r.get("type") == "ok" and "m9" not in r["owned"])
    listing = r["listing"]
    check("listing id is 12 hex chars", len(listing) == 12)
    check("unequipped knife kept after sell", r["equipped"].get("melee") == "knife")
    check("m9 no longer owned on server", "m9" not in (await stored(seller))["owned"])

    r = json.loads(await server.dispatch(other, {"type": "market_list", "item": "m9"}))
    check("market list is public", r.get("type") == "ok" and len(r["listings"]) == 1)
    check("listing shows nick and price", r["listings"][0]["nick"] == "P30"
          and r["listings"][0]["price"] == 1500)
    check("seller sees own listing as mine", r["listings"][0]["mine"] is False
          and json.loads(await server.dispatch(seller, {"type": "market_list", "item": "m9"}))
          ["listings"][0]["mine"] is True)

    r = json.loads(await server.dispatch(seller, {"type": "market_buy", "listing": listing}))
    check("seller cannot buy own listing", r.get("code") == "own")
    r = json.loads(await server.dispatch(buyer, {"type": "market_buy", "listing": "zzz"}))
    check("bad listing id refused", r.get("code") == "bad_listing")
    r = json.loads(await server.dispatch(buyer, {"type": "market_buy", "listing": listing}))
    check("buyer pays 1500 and gets m9", r.get("type") == "ok" and r["gold"] == 500 and "m9" in r["owned"])
    check("seller receives 1500", (await stored(seller))["gold"] == 1600)
    r = json.loads(await server.dispatch(other, {"type": "market_buy", "listing": listing}))
    check("sold listing cannot be bought twice", r.get("code") == "gone")
    r = json.loads(await server.dispatch(other, {"type": "market_list", "item": "m9"}))
    check("sold listing gone from list", r["listings"] == [])

    r = json.loads(await server.dispatch(buyer, {"type": "market_sell", "item": "m9", "price": 900}))
    listing2 = r["listing"]
    r = json.loads(await server.dispatch(other, {"type": "market_cancel", "listing": listing2}))
    check("other player cannot cancel", r.get("code") == "not_yours")
    r = json.loads(await server.dispatch(buyer, {"type": "market_cancel", "listing": listing2}))
    check("seller cancels and gets m9 back", r.get("type") == "ok" and "m9" in r["owned"])
    r = json.loads(await server.dispatch(buyer, {"type": "wallet"}))
    check("wallet returns gold and owned", r.get("type") == "ok" and r["gold"] == 500)
    await server.dispatch(buyer, {"type": "save", "profile": {"equipped": {"melee": "m9"}}})
    check("equipped m9 kept while owned", (await stored(buyer))["equipped"]["melee"] == "m9")
    r = json.loads(await server.dispatch(buyer, {"type": "market_sell", "item": "m9", "price": 700}))
    check("selling equipped m9 puts the knife back", r.get("equipped", {}).get("melee") == "knife")
    await server.dispatch(buyer, {"type": "save", "profile": {"equipped": {"melee": "m9"}}})
    check("client cannot equip an item it does not own", (await stored(buyer))["equipped"]["melee"] == "knife")
    r = json.loads(await server.dispatch(buyer, {"type": "market_cancel", "listing": r["listing"]}))
    check("cancel returns the item", r.get("type") == "ok" and "m9" in r["owned"])


async def main():
    await run()
    await run_market_and_combat()
    print("fails=%d" % len(fails))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
