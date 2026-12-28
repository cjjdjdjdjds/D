"""2 on 2 and 1 on 1 matches played in rounds: queue, rooms, hits, deaths, rounds and rewards.

The server is the authority for hp, kills, deaths, money and gold. Clients send their
position and claim hits; the server checks the claim and applies the damage.

Round: every player respawns and the buy phase starts (BUY_TIME seconds). Everyone starts a
round with the USP pistol only; guns bought in the buy phase are for that round. Then the round
is live for ROUND_TIME seconds. The round ends when a whole team is dead (that team loses) or
the time runs out (nobody wins). The match goes to ROUNDS_TO_WIN round wins.
Money carries over between rounds (START_MONEY at the start of the match, plus kill money).
Account gold: only the winning team gets WIN_GOLD (10-15) per match.
"""

import asyncio
import json
import random
import secrets

MAX_HP = 100
BUY_TIME = 12.0
ROUND_TIME = 180.0
ROUND_END_DELAY = 3.0  # seconds to show the round result before the next buy phase
ROUNDS_TO_WIN = {"team": 10, "duel": 8}  # 2 on 2 to 10, 1 on 1 to 8
ROUND_BASE_LOADOUT = {"primary": "", "secondary": "usp"}  # no rifles at the start of a round
MAX_HITS_PER_SEC = 8
MODE_SIZE = {"team": 4, "duel": 2}  # players per room
MAP = "warehouse"

# Money in a match buys guns for one round. Like CS2 it starts at 800 and carries over.
START_MONEY = 800
KILL_MONEY = 300
# Kill money as in CS2: AWP pays 100, knife and M9 pay 1500, everything else 300.
KILL_MONEY_BY_WEAPON = {"awp": 100, "knife": 1500, "m9": 1500}
# Account gold for the match: winners only.
WIN_GOLD_MIN = 10
WIN_GOLD_MAX = 15

# Damage per weapon id. The server uses this table, not the client's number.
WEAPON_DAMAGE = {"ak47": 36, "m4": 33, "usp": 35, "deagle": 60, "awp": 115, "knife": 40, "m9": 45}

# Spawn points on the enlarged warehouse (metres). Team 0 starts at +z, team 1 at -z.
SPAWNS = {
    0: [[-6.0, 1.0, 34.0], [-2.0, 1.0, 34.0], [2.0, 1.0, 34.0], [6.0, 1.0, 34.0]],
    1: [[-6.0, 1.0, -34.0], [-2.0, 1.0, -34.0], [2.0, 1.0, -34.0], [6.0, 1.0, -34.0]],
}


class Player:
    def __init__(self, conn, team):
        self.conn = conn
        self.uid = conn.uid
        self.login = conn.login
        self.nick = conn.nick
        self.team = team
        self.hp = MAX_HP
        self.alive = True
        self.kills = 0
        self.deaths = 0
        self.money = START_MONEY
        self.spawn = 0
        self.connected = True
        self.hit_times = []
        self.bought = {}  # slot -> weapon id bought in this round


class Room:
    def __init__(self, server, conns, mode="team"):
        self.server = server
        self.id = secrets.token_hex(3)
        self.mode = mode
        self.rounds_to_win = ROUNDS_TO_WIN.get(mode, ROUNDS_TO_WIN["team"])
        size = len(conns) // 2
        shuffled = list(conns)
        random.shuffle(shuffled)
        self.players = {}
        for i, conn in enumerate(shuffled):
            team = 0 if i < size else 1
            p = Player(conn, team)
            p.spawn = i % size
            self.players[p.uid] = p
            conn.room = self
        self.active = False
        self.phase = "idle"  # idle, buy, live, over
        self.round = 0
        self.score = [0, 0]  # round wins per team
        self.round_over = None  # asyncio.Event, set when the live round ends
        self.loop_task = None

    async def _send(self, p, msg):
        try:
            await p.conn.ws.send(_dump(msg))
        except Exception:
            p.connected = False

    async def broadcast(self, msg, exclude=None):
        for p in list(self.players.values()):
            if p is not exclude and p.connected:
                await self._send(p, msg)

    async def start(self):
        self.active = True
        roster = [{"uid": p.uid, "nick": p.nick, "team": p.team} for p in self.players.values()]
        for p in self.players.values():
            await self._send(p, {"type": "match_start", "room": self.id, "map": MAP, "mode": self.mode,
                                 "you": p.uid, "team": p.team, "spawn": SPAWNS[p.team][p.spawn],
                                 "hp": MAX_HP, "players": roster, "money": START_MONEY,
                                 "rounds_to_win": self.rounds_to_win, "buy_time": BUY_TIME,
                                 "round_time": ROUND_TIME})
        self.loop_task = asyncio.create_task(self._rounds())

    async def _rounds(self):
        while self.active:
            self.round += 1
            self.phase = "buy"
            self.round_over = asyncio.Event()
            await self._respawn_all()
            await self.broadcast({"type": "round", "phase": "buy", "seconds": BUY_TIME,
                                  "round": self.round, "score": self.score})
            await asyncio.sleep(BUY_TIME)
            if not self.active:
                return
            self.phase = "live"
            await self.broadcast({"type": "round", "phase": "live", "seconds": ROUND_TIME,
                                  "round": self.round, "score": self.score})
            try:
                await asyncio.wait_for(self.round_over.wait(), ROUND_TIME)
            except asyncio.TimeoutError:
                await self._end_round(-1)
            if not self.active:
                return
            if max(self.score) >= self.rounds_to_win:
                await self.finish(0 if self.score[0] > self.score[1] else 1)
                return
            await asyncio.sleep(ROUND_END_DELAY)

    async def _respawn_all(self):
        """Every player goes back to a spawn point with the round loadout."""
        for p in self.players.values():
            p.alive = True
            p.hp = MAX_HP
            p.bought = {}
            p.hit_times = []
            spawn = SPAWNS[p.team][random.randrange(len(SPAWNS[p.team]))]
            msg = {"type": "respawn", "uid": p.uid, "pos": spawn, "hp": MAX_HP}
            await self.broadcast(msg, exclude=p)
            # Bought guns and money are private: only the owner gets them
            await self._send(p, dict(msg, loadout=self._loadout(p), money=p.money))

    def _loadout(self, p):
        loadout = dict(ROUND_BASE_LOADOUT)
        loadout.update(p.bought)
        return loadout

    async def _end_round(self, winner):
        """winner: 0 or 1 for a team, -1 for a draw (time ran out)."""
        if self.phase != "live":
            return
        self.phase = "over"
        if winner in (0, 1):
            self.score[winner] += 1
        await self.broadcast({"type": "round_end", "winner": winner, "score": self.score,
                              "round": self.round})
        self.round_over.set()

    async def handle_state(self, p, msg):
        if not self.active or not p.alive:
            return
        pos, yaw, pitch = msg.get("pos"), msg.get("yaw"), msg.get("pitch")
        if not (isinstance(pos, list) and len(pos) == 3 and all(_num(v) for v in pos)):
            return
        if not (_num(yaw) and _num(pitch)):
            return
        await self.broadcast({"type": "state", "uid": p.uid, "pos": pos,
                              "yaw": float(yaw), "pitch": float(pitch)}, exclude=p)

    async def handle_combat_buy(self, p, msg):
        """Buys a gun with the match money, in the buy phase of a round."""
        if not self.active:
            return {"type": "error", "code": "not_active", "message": "Матч уже закончился"}
        if self.phase != "buy":
            return {"type": "error", "code": "not_buy_phase",
                    "message": "Покупка только в начале раунда"}
        check = await self.server.combat_check(p.login, str(msg.get("item", "")))
        if check.get("type") != "ok":
            return check
        if check["item"] in p.bought.values():
            return {"type": "error", "code": "owned", "message": "Это оружие уже куплено в этом раунде"}
        # no await between the money check and the payment: two buys cannot overspend
        if p.money < check["price"]:
            return {"type": "error", "code": "no_money", "message": "Не хватает денег"}
        p.money -= check["price"]
        p.bought[check["slot"]] = check["item"]
        # the owner's loadout changes at once, not only at the next round
        await self._send(p, {"type": "loadout", "loadout": self._loadout(p)})
        return {"type": "ok", "action": "combat_buy", "item": check["item"],
                "slot": check["slot"], "money": p.money}

    async def handle_hit(self, attacker, msg):
        if not self.active or self.phase != "live" or not attacker.alive:
            return
        target = self.players.get(str(msg.get("target", "")))
        weapon = str(msg.get("weapon", ""))
        if target is None or target.team == attacker.team or not target.alive:
            return
        if weapon not in WEAPON_DAMAGE:
            return
        now = asyncio.get_running_loop().time()
        attacker.hit_times = [t for t in attacker.hit_times if now - t < 1.0]
        if len(attacker.hit_times) >= MAX_HITS_PER_SEC:
            return
        attacker.hit_times.append(now)
        target.hp = max(0, target.hp - WEAPON_DAMAGE[weapon])
        await self.broadcast({"type": "hit", "target": target.uid, "attacker": attacker.uid,
                              "hp": target.hp})
        if target.hp <= 0:
            await self._die(target, attacker, weapon)

    async def _die(self, victim, killer, weapon=""):
        victim.alive = False
        victim.deaths += 1
        if killer.team != victim.team:
            killer.kills += 1
            killer.money += KILL_MONEY_BY_WEAPON.get(weapon, KILL_MONEY)
            if killer.connected:
                await self._send(killer, {"type": "money", "money": killer.money})
        await self.broadcast({"type": "death", "victim": victim.uid, "killer": killer.uid,
                              "kills": {p.uid: p.kills for p in self.players.values()}})
        # the team is out of the round when none of its players is alive and connected
        if not any(q.alive and q.connected for q in self.players.values() if q.team == victim.team):
            await self._end_round(1 - victim.team)

    async def handle_drop(self, p):
        p.connected = False
        if not self.active:
            return
        alive_teams = {q.team for q in self.players.values() if q.connected}
        if len(alive_teams) < 2:
            # One side left: the other side wins
            await self.finish(alive_teams.pop() if alive_teams else -1)

    async def finish(self, winner):
        if not self.active:
            return
        self.active = False
        self.phase = "over"
        if self.loop_task and self.loop_task is not asyncio.current_task():
            self.loop_task.cancel()
        results = []
        for p in self.players.values():
            reward = random.randint(WIN_GOLD_MIN, WIN_GOLD_MAX) if p.team == winner else 0
            gold = await self.server.grant_gold(p.login, reward)
            results.append({"uid": p.uid, "nick": p.nick, "team": p.team, "kills": p.kills,
                            "deaths": p.deaths, "reward": reward, "gold": gold})
        msg = {"type": "match_end", "winner": winner, "score": self.score, "results": results}
        for p in self.players.values():
            p.conn.room = None
            if p.connected:
                await self._send(p, dict(msg, you=p.uid))
        self.server.rooms.pop(self.id, None)


class Matchmaker:
    """Collects players into rooms: 4 for team 2 on 2, 2 for a 1 on 1 duel."""

    def __init__(self, server):
        self.server = server
        self.queues = {mode: [] for mode in MODE_SIZE}

    def _mode_of(self, conn):
        for mode, q in self.queues.items():
            if conn in q:
                return mode
        return None

    async def join(self, conn, mode="team"):
        if mode not in MODE_SIZE:
            mode = "team"
        if self._mode_of(conn) is not None:
            return
        q = self.queues[mode]
        q.append(conn)
        await self._notify(mode)
        need = MODE_SIZE[mode]
        if len(q) >= need:
            group, self.queues[mode] = q[:need], q[need:]
            room = Room(self.server, group, mode)
            self.server.rooms[room.id] = room
            await room.start()
            await self._notify(mode)

    async def leave(self, conn):
        mode = self._mode_of(conn)
        if mode is not None:
            self.queues[mode].remove(conn)
            await self._notify(mode)

    async def _notify(self, mode):
        q = self.queues[mode]
        for i, conn in enumerate(q):
            try:
                await conn.ws.send(_dump({"type": "queued", "count": len(q),
                                          "need": MODE_SIZE[mode], "position": i + 1}))
            except Exception:
                pass


def _num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and abs(v) < 1e5


def _dump(msg):
    return json.dumps(msg)
