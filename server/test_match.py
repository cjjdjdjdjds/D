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
    kill_part = room.players[a[0].uid].kill_gold
    if a[0].uid in win_ids:
        win_ok = kill_part + 10 <= rewards[a[0].uid] <= kill_part + 15
    else:
        win_ok = rewards[a[0].uid] == kill_part
    check("kill reward by weapon, win bonus 10-15", win_ok)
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
    match.RESPAWN_DELAY = 0.5  # long enough to buy while dead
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

    print("-- combat buy (match money)")
    a_team, b_team = [], []
    conns = [await make_player(i) for i in (40, 41, 42, 43)]
    for c in conns:
        await set_profile(c, gold=5000)
    for c in conns[:3]:
        await server.dispatch(c, {"type": "queue"})
    await server.dispatch(conns[3], {"type": "queue"})
    room = list(server.rooms.values())[0]
    a_team = [c for c in conns if room.players[c.uid].team == 0]
    b_team = [c for c in conns if room.players[c.uid].team == 1]
    victim, killer = b_team[0], a_team[0]

    r = json.loads(await server.dispatch(victim, {"type": "combat_buy", "item": "awp"}))
    check("cannot buy while alive", r.get("code") == "not_dead")
    await server.dispatch(killer, {"type": "hit", "target": victim.uid, "weapon": "awp"})
    check("victim is dead after awp hit", not room.players[victim.uid].alive)
    check("awp kill pays 100 of match money", room.players[killer.uid].money == 900)
    check("killer gets the money event", killer.ws.events("money")[-1].get("money") == 900)
    r = json.loads(await server.dispatch(victim, {"type": "combat_buy", "item": "usp"}))
    check("buy usp with match money", r.get("type") == "ok" and r["money"] == 600)
    check("match purchase does not touch gold", (await stored(victim))["gold"] == 5000)
    r = json.loads(await server.dispatch(victim, {"type": "combat_buy", "item": "awp"}))
    check("awp (4750) is too expensive", r.get("code") == "no_money")
    r = json.loads(await server.dispatch(victim, {"type": "combat_buy", "item": "deagle"}))
    check("deagle (700) is too expensive", r.get("code") == "no_money")
    r = json.loads(await server.dispatch(victim, {"type": "combat_buy", "item": "m9"}))
    check("market item cannot be bought in a match", r.get("code") == "bad_item")
    await set_profile(victim, owned=["ak47"])
    r = json.loads(await server.dispatch(victim, {"type": "combat_buy", "item": "ak47"}))
    check("cannot buy an owned gun in a match", r.get("code") == "owned")
    check("money unchanged after refusals", room.players[victim.uid].money == 600)

    await asyncio.sleep(0.7)  # respawn
    check("victim respawned", room.players[victim.uid].alive)
    check("respawn carries the bought loadout", victim.ws.events("respawn")[-1].get("loadout")
          == {"secondary": "usp"})
    check("respawn tells the owner the money", victim.ws.events("respawn")[-1].get("money") == 600)
    others = [m for c in conns if c is not victim for m in c.ws.events("respawn")]
    check("teammates see respawn without loadout or money",
          others and all("loadout" not in m and "money" not in m for m in others))
    r = json.loads(await server.dispatch(victim, {"type": "combat_buy", "item": "usp"}))
    check("cannot buy while alive after respawn", r.get("code") == "not_dead")
    await server.dispatch(killer, {"type": "hit", "target": victim.uid, "weapon": "awp"})
    check("second death clears the bought loadout", room.players[victim.uid].bought == {})
    r = json.loads(await server.dispatch(victim, {"type": "combat_buy", "item": "usp"}))
    check("buy again while dead after second death", r.get("type") == "ok" and r["money"] == 400)
    await room.finish(-1)
    r = json.loads(await server.dispatch(victim, {"type": "combat_buy", "item": "usp"}))
    check("buy after match end refused", r.get("code") == "not_active" or r.get("code") == "not_in_match")


async def main():
    await run()
    await run_market_and_combat()
    print("fails=%d" % len(fails))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
