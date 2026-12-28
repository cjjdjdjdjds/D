"""2 on 2 team battle: queue, rooms, hits, deaths, respawns, win conditions, gold rewards.

The server is the authority for hp, kills, deaths and gold. Clients send their
position and claim hits; the server checks the claim and applies the damage.

Buying in a match: a dead player may buy a gun until the respawn (the respawn delay is
the 3 s buy window). The gun is used for that life only, from the team's spawn point,
and is sent back to that player at respawn only.
"""

import asyncio
import json
import random
import secrets

TEAM_SIZE = 2
KILLS_TO_WIN = 15
TIME_LIMIT = 300.0
RESPAWN_DELAY = 3.0
MAX_HP = 100
KILL_GOLD = 300
# Money in a match buys guns for that life only (the gold stays on the account). Like CS2 it
# starts at 800 and every kill pays the same amount as the gold reward above.
START_MONEY = 800
# Kill reward as in CS2: AWP pays 100, knife and M9 pay 1500, everything else 300.
KILL_GOLD_BY_WEAPON = {"awp": 100, "knife": 1500, "m9": 1500}
WIN_GOLD_MIN = 10
WIN_GOLD_MAX = 15
MAX_HITS_PER_SEC = 8
DUEL_KILLS_TO_WIN = 10
MODE_SIZE = {"team": 4, "duel": 2}  # players per room
MAP = "warehouse"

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
        self.kill_gold = 0
        self.money = START_MONEY
        self.deaths = 0
        self.spawn = 0
        self.connected = True
        self.hit_times = []
        self.bought = {}  # slot -> weapon id bought after the last death


class Room:
    def __init__(self, server, conns, mode="team"):
        self.server = server
        self.id = secrets.token_hex(3)
        self.mode = mode
        self.kills_to_win = DUEL_KILLS_TO_WIN if mode == "duel" else KILLS_TO_WIN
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
        self.timer_task = None
        self.respawn_tasks = set()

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
                                 "kills_to_win": self.kills_to_win, "time_limit": TIME_LIMIT})
        self.timer_task = asyncio.create_task(self._timer())

    async def _timer(self):
        await asyncio.sleep(TIME_LIMIT)
        if self.active:
            k = self._team_kills()
            winner = -1 if k[0] == k[1] else (0 if k[0] > k[1] else 1)
            await self.finish(winner)

    def _team_kills(self):
        totals = [0, 0]
        for p in self.players.values():
            totals[p.team] += p.kills
        return totals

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
        """Buys a gun with the match money while the player is dead (before the respawn)."""
        if not self.active:
            return {"type": "error", "code": "not_active", "message": "Матч уже закончился"}
        if p.alive:
            return {"type": "error", "code": "not_dead",
                    "message": "Покупка открыта только после смерти, до возрождения"}
        check = await self.server.combat_check(p.login, str(msg.get("item", "")))
        if check.get("type") != "ok":
            return check
        # no await between the money check and the payment: two buys cannot overspend
        if p.money < check["price"]:
            return {"type": "error", "code": "no_money", "message": "Не хватает денег"}
        p.money -= check["price"]
        p.bought[check["slot"]] = check["item"]
        return {"type": "ok", "action": "combat_buy", "item": check["item"],
                "slot": check["slot"], "money": p.money}

    async def handle_hit(self, attacker, msg):
        if not self.active or not attacker.alive:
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
        victim.bought = {}  # the guns of the last life are gone; buying opens now
        if killer.team != victim.team:
            killer.kills += 1
            reward = KILL_GOLD_BY_WEAPON.get(weapon, KILL_GOLD)
            killer.kill_gold += reward
            killer.money += reward
            if killer.connected:
                await self._send(killer, {"type": "money", "money": killer.money})
        await self.broadcast({"type": "death", "victim": victim.uid, "killer": killer.uid,
                              "kills": {p.uid: p.kills for p in self.players.values()}})
        totals = self._team_kills()
        if max(totals) >= self.kills_to_win:
            await self.finish(0 if totals[0] > totals[1] else 1)
            return
        task = asyncio.create_task(self._respawn(victim))
        self.respawn_tasks.add(task)
        task.add_done_callback(self.respawn_tasks.discard)

    async def _respawn(self, victim):
        await asyncio.sleep(RESPAWN_DELAY)
        if not self.active or not victim.connected:
            return
        victim.alive = True
        victim.hp = MAX_HP
        spawn = SPAWNS[victim.team][random.randrange(len(SPAWNS[victim.team]))]
        msg = {"type": "respawn", "uid": victim.uid, "pos": spawn, "hp": MAX_HP}
        for q in list(self.players.values()):
            if q.connected:
                # Bought guns and money are private: only the owner gets them
                if q is victim:
                    await self._send(q, dict(msg, loadout=dict(victim.bought), money=victim.money))
                else:
                    await self._send(q, msg)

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
        if self.timer_task and self.timer_task is not asyncio.current_task():
            self.timer_task.cancel()
        for task in self.respawn_tasks:
            task.cancel()
        results = []
        for p in self.players.values():
            win = random.randint(WIN_GOLD_MIN, WIN_GOLD_MAX) if p.team == winner else 0
            reward = p.kill_gold + win
            gold = await self.server.grant_gold(p.login, reward)
            results.append({"uid": p.uid, "nick": p.nick, "team": p.team, "kills": p.kills,
                            "deaths": p.deaths, "reward": reward, "gold": gold})
        msg = {"type": "match_end", "winner": winner, "results": results}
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
