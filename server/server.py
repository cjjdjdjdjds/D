"""Ka Strike game server (WebSocket, JSON messages).

Client -> server:
  {"type": "register", "login", "password", "nick"}
  {"type": "login", "login", "password", "remember"}  remember=true also returns a token
  {"type": "resume", "login", "token"}           signs in with the token from an earlier login
  {"type": "logout"}                              forgets the token (needs login)
  {"type": "wallet"}                              gold, owned, equipped (needs login)
  {"type": "save", "profile": {...}}            nick, equipped, settings, stats (gold/owned are ignored)
  {"type": "buy", "item": "usp"}                 shop: spends server gold, adds the item
  {"type": "market_list", "item": "m9"}          sales of an item (no login needed)
  {"type": "market_sell", "item", "price"}       puts an owned item on sale (needs login)
  {"type": "market_buy", "listing": id}          buys a sale (needs login)
  {"type": "market_cancel", "listing": id}       takes your own sale back (needs login)
  {"type": "combat_buy", "item": "awp"}          in match, only while dead: buys a gun for this life
  {"type": "queue"} / {"type": "leave_queue"}    2 on 2 matchmaking (needs login)
  {"type": "state", "pos": [x,y,z], "yaw", "pitch"}   in match
  {"type": "hit", "target": uid, "weapon": id}        in match, server applies the damage
  {"type": "ping"}
Admins only (the account uid must be in ADMIN_UIDS):
  {"type": "admin_find", "uid": "12345678"}      one player by ID
  {"type": "admin_list", "query": ""}             players (nick, ID or login contains query)
  {"type": "admin_ban", "uid", "seconds", "reason"}  seconds 0 = forever
  {"type": "admin_unban", "uid"}
  {"type": "admin_give", "uid", "item"}          any item, including knives from the market

Server -> client: "ok" / "error" replies, plus match events (queued, match_start, state,
hit, death, respawn, match_end). Gold is kept on the server only.
"""

import asyncio
import contextlib
import hashlib
import hmac
import json
import os
import re
import secrets
import sys
import time

import logging

import websockets
from websockets.asyncio.server import serve
from websockets.http11 import Response

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from match import Matchmaker  # noqa: E402
from store import make_store  # noqa: E402

LOGIN_RE = re.compile(r"^[A-Za-z0-9_]{3,16}$")
PBKDF2_ITERATIONS = 200_000
MAX_MESSAGE = 64 * 1024
MAX_PROFILE_JSON = 32 * 1024
LOGIN_FAIL_DELAY = 1.0
START_GOLD = 1000

# Shop prices. Keep in sync with scripts/catalog.gd. Market-only items are not listed.
PRICES = {"ak47": 2700, "m4": 2900, "awp": 4750, "usp": 200, "deagle": 700}
# Slot of each gun that can be bought (shop or during a match)
WEAPON_SLOT = {"ak47": "primary", "m4": "primary", "awp": "primary", "usp": "secondary", "deagle": "secondary"}
# Items that are sold only between players
MARKET_ITEMS = ("m9",)
MAX_PRICE = 1_000_000
LISTING_ID_RE = re.compile(r"^[0-9a-f]{12}$")
SERVER_OWNED_KEYS = ("gold", "owned", "ban", "session")
# Admins: account IDs (8 digits). Override with the ADMIN_UIDS env variable, comma-separated.
ADMIN_UIDS = frozenset(u.strip() for u in os.environ.get("ADMIN_UIDS", "92411361").split(",") if u.strip())
ADMIN_ITEMS = frozenset(PRICES) | frozenset(MARKET_ITEMS) | {"knife"}
PERMANENT = -1
MAX_BAN_SECONDS = 365 * 24 * 3600
TARGET_UID_RE = re.compile(r"^[0-9]{8}$")
SLOTS = ("primary", "secondary", "melee")

store = None
matchmaker = None
rooms = {}
_locks = {}


_online = set()  # every open connection, to disconnect a banned player at once


class Conn:
    def __init__(self, ws):
        self.ws = ws
        self.login = None
        self.uid = None
        self.nick = None
        self.room = None


def hash_password(password, salt_hex):
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), bytes.fromhex(salt_hex),
                             PBKDF2_ITERATIONS)
    return dk.hex()


def new_uid():
    return "%08d" % secrets.randbelow(100_000_000)


def default_profile(nick):
    return {"nick": nick, "gold": START_GOLD, "owned": ["ak47", "knife"],
            "equipped": {"primary": "ak47", "secondary": "", "melee": "knife"},
            "settings": {}, "stats": {}}


def err(code, message):
    return json.dumps({"type": "error", "code": code, "message": message})


def ok(action, **extra):
    return json.dumps(dict({"type": "ok", "action": action}, **extra))


def clean_nick(nick, login):
    nick = (nick or "").strip()[:16]
    return nick or login


def lock_for(login):
    if login not in _locks:
        _locks[login] = asyncio.Lock()
    return _locks[login]


@contextlib.asynccontextmanager
async def locked(*logins):
    """Locks several accounts in a fixed order, so two trades cannot deadlock."""
    async with contextlib.AsyncExitStack() as stack:
        for login in sorted(set(logins)):
            await stack.enter_async_context(lock_for(login))
        yield


def fix_equipped(equipped, owned):
    """Keeps only equipped items the player owns; the melee slot falls back to the knife."""
    equipped = equipped if isinstance(equipped, dict) else {}
    out = {}
    for slot in SLOTS:
        item = equipped.get(slot, "")
        if item in owned:
            out[slot] = item
        else:
            out[slot] = "knife" if slot == "melee" and "knife" in owned else ""
    return out


def valid_price(price):
    return isinstance(price, int) and not isinstance(price, bool) and 1 <= price <= MAX_PRICE


async def grant_gold(login, amount):
    """Adds gold to an account (match rewards). Returns the new balance."""
    async with lock_for(login):
        user = await asyncio.to_thread(store.get_user, login)
        if user is None:
            return 0
        profile = user["profile"]
        profile["gold"] = int(profile.get("gold", 0)) + int(amount)
        await asyncio.to_thread(store.save_profile, login, profile)
        return profile["gold"]


async def handle_register(conn, msg):
    login = str(msg.get("login", "")).strip()
    password = str(msg.get("password", ""))
    if not LOGIN_RE.match(login):
        return err("bad_login", "Логин: 3–16 символов, латиница, цифры или _")
    if not (6 <= len(password) <= 72):
        return err("bad_password", "Пароль: от 6 до 72 символов")
    salt = secrets.token_hex(16)
    pass_hash = await asyncio.to_thread(hash_password, password, salt)
    nick = clean_nick(msg.get("nick"), login)
    uid = new_uid()
    profile = default_profile(nick)
    created = await asyncio.to_thread(store.create_user, login, pass_hash, salt, uid, nick, profile)
    if not created:
        return err("exists", "Такой логин уже занят")
    _bind(conn, login, uid, nick)
    extra = {}
    if msg.get("remember") is True:
        extra["token"] = await issue_session(login, {"profile": profile})
    return ok("register", login=login, uid=uid, nick=nick, profile=public_profile(profile), **extra)


class _ProbeNoise(logging.Filter):
    """Hides handshake errors from health checks (HEAD requests, plain GET): they are not failed logins."""

    def filter(self, record):
        text = str(record.exc_info[1]) if record.exc_info and record.exc_info[1] else ""
        return "unsupported HTTP method" not in text and "rejected WebSocket connection: HTTP 200" not in text


logging.getLogger("websockets.server").addFilter(_ProbeNoise())


def token_hash(token):
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def public_profile(profile):
    return {k: v for k, v in profile.items() if k != "session"}


async def handle_login(conn, msg):
    login = str(msg.get("login", "")).strip()
    password = str(msg.get("password", ""))
    user = await asyncio.to_thread(store.get_user, login)
    if user is None:
        await asyncio.sleep(LOGIN_FAIL_DELAY)
        return err("bad_credentials", "Неверный логин или пароль")
    h = await asyncio.to_thread(hash_password, password, user["salt"])
    if not hmac.compare_digest(h, user["pass_hash"]):
        await asyncio.sleep(LOGIN_FAIL_DELAY)
        return err("bad_credentials", "Неверный логин или пароль")
    ban = active_ban(user["profile"])
    if ban is not None:
        return err("banned", ban_message(ban))
    _bind(conn, login, user["uid"], user["nick"])
    extra = {}
    if msg.get("remember") is True:
        extra["token"] = await issue_session(login, user)
    return ok("login", login=login, uid=user["uid"], nick=user["nick"],
              profile=public_profile(user["profile"]), admin=is_admin_uid(user["uid"]), **extra)


async def issue_session(login, user):
    """A new random token for \"remember me\"; only its hash is kept on the server."""
    token = secrets.token_hex(32)
    async with lock_for(login):
        profile = (await asyncio.to_thread(store.get_user, login))["profile"]
        profile["session"] = token_hash(token)
        await asyncio.to_thread(store.save_profile, login, profile)
    user["profile"] = profile
    return token


async def handle_resume(conn, msg):
    login = str(msg.get("login", "")).strip()
    token = str(msg.get("token", ""))
    user = await asyncio.to_thread(store.get_user, login) if LOGIN_RE.match(login) else None
    stored = user["profile"].get("session") if user else None
    if not isinstance(stored, str) or not token or not hmac.compare_digest(stored, token_hash(token)):
        return err("bad_session", "Войдите снова")
    ban = active_ban(user["profile"])
    if ban is not None:
        return err("banned", ban_message(ban))
    _bind(conn, login, user["uid"], user["nick"])
    return ok("login", login=login, uid=user["uid"], nick=user["nick"],
              profile=public_profile(user["profile"]), admin=is_admin_uid(user["uid"]))


async def handle_logout(conn):
    async with lock_for(conn.login):
        profile = (await asyncio.to_thread(store.get_user, conn.login))["profile"]
        profile["session"] = None
        await asyncio.to_thread(store.save_profile, conn.login, profile)
    return ok("logout")


def active_ban(profile):
    """The ban dict while it is in force, else None."""
    ban = profile.get("ban") if isinstance(profile, dict) else None
    if not isinstance(ban, dict):
        return None
    until = ban.get("until")
    if until == PERMANENT or (isinstance(until, (int, float)) and until > time.time()):
        return ban
    return None


def ban_message(ban):
    if ban.get("until") == PERMANENT:
        return "Аккаунт заблокирован навсегда"
    left = max(1, int((ban["until"] - time.time()) // 60))
    return "Аккаунт заблокирован ещё примерно %d мин" % left


def is_admin_uid(uid):
    return str(uid) in ADMIN_UIDS


def _bind(conn, login, uid, nick):
    conn.login = login
    conn.uid = uid
    conn.nick = nick


def _player_view(user):
    profile = user["profile"]
    return {"uid": user["uid"], "nick": user["nick"], "login": user["login"],
            "gold": int(profile.get("gold", 0)), "owned": list(profile.get("owned", [])),
            "ban": active_ban(profile), "online": any(c.uid == user["uid"] for c in _online)}


async def _admin_target(msg):
    uid = str(msg.get("uid", "")).strip()
    if not TARGET_UID_RE.match(uid):
        return None, err("bad_uid", "Введите ID из 8 цифр")
    user = await asyncio.to_thread(store.get_user_by_uid, uid)
    if user is None:
        return None, err("not_found", "Игрок с таким ID не найден")
    return user, None


async def handle_admin_find(conn, msg):
    user, failure = await _admin_target(msg)
    if failure:
        return failure
    return ok("admin_find", player=_player_view(user))


async def handle_admin_list(conn, msg):
    query = str(msg.get("query", "")).strip()[:16]
    rows = await asyncio.to_thread(store.list_users, query, 50)
    return ok("admin_list", players=[_player_view(r) for r in rows])


async def handle_admin_ban(conn, msg):
    seconds = msg.get("seconds")
    if not isinstance(seconds, int) or isinstance(seconds, bool) or not (0 <= seconds <= MAX_BAN_SECONDS):
        return err("bad_time", "Срок бана: от 0 (навсегда) до года")
    reason = str(msg.get("reason", ""))[:80]
    user, failure = await _admin_target(msg)
    if failure:
        return failure
    if user["uid"] == conn.uid:
        return err("self", "Нельзя забанить себя")
    async with lock_for(user["login"]):
        profile = (await asyncio.to_thread(store.get_user, user["login"]))["profile"]
        until = PERMANENT if seconds == 0 else int(time.time()) + seconds
        profile["ban"] = {"until": until, "reason": reason}
        await asyncio.to_thread(store.save_profile, user["login"], profile)
    user["profile"] = profile
    for other in list(_online):
        if other.uid == user["uid"]:
            await other.ws.close(code=4003, reason="banned")
    return ok("admin_ban", player=_player_view(user))


async def handle_admin_unban(conn, msg):
    user, failure = await _admin_target(msg)
    if failure:
        return failure
    async with lock_for(user["login"]):
        profile = (await asyncio.to_thread(store.get_user, user["login"]))["profile"]
        profile["ban"] = None
        await asyncio.to_thread(store.save_profile, user["login"], profile)
    user["profile"] = profile
    return ok("admin_unban", player=_player_view(user))


async def handle_admin_give(conn, msg):
    item = str(msg.get("item", ""))
    if item not in ADMIN_ITEMS:
        return err("bad_item", "Такого предмета нет")
    user, failure = await _admin_target(msg)
    if failure:
        return failure
    async with lock_for(user["login"]):
        profile = (await asyncio.to_thread(store.get_user, user["login"]))["profile"]
        owned = list(profile.get("owned", []))
        if item not in owned:
            owned.append(item)
        profile["owned"] = owned
        await asyncio.to_thread(store.save_profile, user["login"], profile)
    user["profile"] = profile
    return ok("admin_give", player=_player_view(user))


ADMIN_KINDS = {
    "admin_find": handle_admin_find,
    "admin_list": handle_admin_list,
    "admin_ban": handle_admin_ban,
    "admin_unban": handle_admin_unban,
    "admin_give": handle_admin_give,
}


async def handle_wallet(conn):
    profile = (await asyncio.to_thread(store.get_user, conn.login))["profile"]
    return ok("wallet", gold=profile.get("gold", 0), owned=profile.get("owned", []),
              equipped=fix_equipped(profile.get("equipped"), profile.get("owned", [])))


async def handle_save(conn, msg):
    profile = msg.get("profile")
    if not isinstance(profile, dict):
        return err("bad_profile", "Профиль должен быть объектом")
    if len(json.dumps(profile)) > MAX_PROFILE_JSON:
        return err("too_big", "Профиль слишком большой")
    async with lock_for(conn.login):
        stored = (await asyncio.to_thread(store.get_user, conn.login))["profile"]
        new = {k: v for k, v in profile.items() if k not in SERVER_OWNED_KEYS}
        for key in SERVER_OWNED_KEYS:
            new[key] = stored.get(key)
        new["equipped"] = fix_equipped(new.get("equipped"), new["owned"])
        if isinstance(new.get("nick"), str):
            conn.nick = new["nick"][:16]
        await asyncio.to_thread(store.save_profile, conn.login, new)
    return ok("save", gold=new["gold"], owned=new["owned"])


async def handle_buy(conn, msg):
    item = str(msg.get("item", ""))
    price = PRICES.get(item)
    if price is None:
        return err("bad_item", "Этот предмет нельзя купить")
    async with lock_for(conn.login):
        user = await asyncio.to_thread(store.get_user, conn.login)
        profile = user["profile"]
        owned = list(profile.get("owned", []))
        if item in owned:
            return err("owned", "Уже куплено")
        gold = int(profile.get("gold", 0))
        if gold < price:
            return err("no_gold", "Не хватает голды")
        owned.append(item)
        profile["owned"] = owned
        profile["gold"] = gold - price
        await asyncio.to_thread(store.save_profile, conn.login, profile)
    return ok("buy", gold=profile["gold"], owned=owned)


async def combat_check(login, item):
    """Checks that a gun can be bought in a match: a priced gun, not a knife or a market item.
    Nothing is spent here: the room pays with the match money."""
    slot, price = WEAPON_SLOT.get(item), PRICES.get(item)
    if slot is None or price is None:
        return {"type": "error", "code": "bad_item", "message": "Этот предмет нельзя купить в бою"}
    return {"type": "ok", "item": item, "slot": slot, "price": price}


def _market_item(msg):
    item = str(msg.get("item", ""))
    return item if item in MARKET_ITEMS else None


async def handle_market_list(conn, msg):
    item = _market_item(msg)
    if item is None:
        return err("bad_item", "Этот предмет нельзя продать на рынке")
    rows = await asyncio.to_thread(store.list_listings, item)
    listings = [{"id": r["id"], "nick": r["seller_nick"], "price": r["price"],
                 "mine": conn.login is not None and r["seller_login"] == conn.login} for r in rows]
    return ok("market_list", item=item, listings=listings)


async def handle_market_sell(conn, msg):
    item = _market_item(msg)
    if item is None:
        return err("bad_item", "Этот предмет нельзя продать на рынке")
    price = msg.get("price")
    if not valid_price(price):
        return err("bad_price", "Цена: от 1 до %d голды" % MAX_PRICE)
    async with lock_for(conn.login):
        profile = (await asyncio.to_thread(store.get_user, conn.login))["profile"]
        owned = list(profile.get("owned", []))
        if item not in owned:
            return err("not_owned", "Этого оружия нет в инвентаре")
        owned.remove(item)
        equipped = fix_equipped(profile.get("equipped"), owned)
        profile["owned"], profile["equipped"] = owned, equipped
        listing_id = secrets.token_hex(6)
        await asyncio.to_thread(store.add_listing, listing_id, item, conn.login,
                                conn.nick or conn.login, price)
        try:
            await asyncio.to_thread(store.save_profile, conn.login, profile)
        except Exception:
            await asyncio.to_thread(store.delete_listing, listing_id)  # undo: item stays owned
            raise
    return ok("market_sell", listing=listing_id, gold=profile.get("gold", 0), owned=owned,
              equipped=equipped)


async def handle_market_buy(conn, msg):
    listing_id = str(msg.get("listing", ""))
    if not LISTING_ID_RE.match(listing_id):
        return err("bad_listing", "Такого объявления нет")
    listing = await asyncio.to_thread(store.get_listing, listing_id)
    if listing is None:
        return err("gone", "Объявление уже закрыто")
    seller = listing["seller_login"]
    if seller == conn.login:
        return err("own", "Это ваше объявление")
    async with locked(conn.login, seller):
        buyer_user = await asyncio.to_thread(store.get_user, conn.login)
        seller_user = await asyncio.to_thread(store.get_user, seller)
        if seller_user is None:
            return err("gone", "Объявление уже закрыто")
        buyer = buyer_user["profile"]
        owned = list(buyer.get("owned", []))
        item, price = listing["item"], listing["price"]
        if item in owned:
            return err("owned", "Это оружие уже есть в инвентаре")
        gold = int(buyer.get("gold", 0))
        if gold < price:
            return err("no_gold", "Не хватает голды")
        if not await asyncio.to_thread(store.delete_listing, listing_id):
            return err("gone", "Объявление уже закрыто")  # someone else bought it first
        owned.append(item)
        buyer["owned"], buyer["gold"] = owned, gold - price
        seller_profile = seller_user["profile"]
        seller_profile["gold"] = int(seller_profile.get("gold", 0)) + price
        await asyncio.to_thread(store.save_profile, conn.login, buyer)
        await asyncio.to_thread(store.save_profile, seller, seller_profile)
    return ok("market_buy", gold=buyer["gold"], owned=owned,
              equipped=fix_equipped(buyer.get("equipped"), owned))


async def handle_market_cancel(conn, msg):
    listing_id = str(msg.get("listing", ""))
    if not LISTING_ID_RE.match(listing_id):
        return err("bad_listing", "Такого объявления нет")
    listing = await asyncio.to_thread(store.get_listing, listing_id)
    if listing is None:
        return err("gone", "Объявление уже закрыто")
    if listing["seller_login"] != conn.login:
        return err("not_yours", "Это не ваше объявление")
    async with lock_for(conn.login):
        if not await asyncio.to_thread(store.delete_listing, listing_id):
            return err("gone", "Объявление уже закрыто")
        profile = (await asyncio.to_thread(store.get_user, conn.login))["profile"]
        owned = list(profile.get("owned", []))
        if listing["item"] not in owned:
            owned.append(listing["item"])
        profile["owned"] = owned
        await asyncio.to_thread(store.save_profile, conn.login, profile)
    return ok("market_cancel", gold=profile.get("gold", 0), owned=owned,
              equipped=fix_equipped(profile.get("equipped"), owned))


async def dispatch(conn, msg):
    kind = msg.get("type")
    if kind == "ping":
        return ok("ping")
    if kind in ADMIN_KINDS:
        if not conn.login:
            return err("not_logged_in", "Сначала войдите")
        if not is_admin_uid(conn.uid):
            return err("forbidden", "Нет доступа")
        return await ADMIN_KINDS[kind](conn, msg)
    if kind == "register":
        return await handle_register(conn, msg)
    if kind == "login":
        return await handle_login(conn, msg)
    if kind == "resume":
        return await handle_resume(conn, msg)
    if kind == "logout":
        return await handle_logout(conn) if conn.login else err("not_logged_in", "Сначала войдите")
    if kind == "save":
        return await handle_save(conn, msg) if conn.login else err("not_logged_in", "Сначала войдите")
    if kind == "buy":
        return await handle_buy(conn, msg) if conn.login else err("not_logged_in", "Сначала войдите")
    if kind == "wallet":
        return await handle_wallet(conn) if conn.login else err("not_logged_in", "Сначала войдите")
    if kind == "market_list":
        return await handle_market_list(conn, msg)
    if kind in ("market_sell", "market_buy", "market_cancel"):
        if not conn.login:
            return err("not_logged_in", "Сначала войдите")
        handler = {"market_sell": handle_market_sell, "market_buy": handle_market_buy,
                   "market_cancel": handle_market_cancel}[kind]
        return await handler(conn, msg)
    if kind == "combat_buy":
        room = conn.room
        if room is None or conn.uid not in room.players:
            return err("not_in_match", "Покупка доступна только в бою")
        return json.dumps(await room.handle_combat_buy(room.players[conn.uid], msg))
    if kind == "queue":
        if not conn.login:
            return err("not_logged_in", "Сначала войдите")
        if conn.room is not None:
            return err("in_match", "Вы уже в бою")
        await matchmaker.join(conn, str(msg.get("mode", "team")))
        return ok("queue")
    if kind == "leave_queue":
        await matchmaker.leave(conn)
        return ok("leave_queue")
    if kind in ("state", "hit"):
        room = conn.room
        if room is None or conn.uid not in room.players:
            return None  # stale position or hit after the match ended: no reply
        player = room.players[conn.uid]
        if kind == "state":
            await room.handle_state(player, msg)
        else:
            await room.handle_hit(player, msg)
        return None
    return err("unknown", "Неизвестный запрос")


async def handler(ws):
    conn = Conn(ws)
    _online.add(conn)
    try:
        async for raw in ws:
            if len(raw) > MAX_MESSAGE:
                await ws.send(err("too_big", "Сообщение слишком большое"))
                continue
            try:
                msg = json.loads(raw)
                if not isinstance(msg, dict):
                    raise ValueError
            except ValueError:
                await ws.send(err("bad_json", "Нужен JSON-объект"))
                continue
            try:
                reply = await dispatch(conn, msg)
            except Exception as exc:  # keep the connection; log the type only
                print("request %s failed: %s" % (msg.get("type"), type(exc).__name__), flush=True)
                reply = err("server", "Ошибка сервера, попробуйте позже")
            if reply:
                if "rid" in msg:
                    # the client matches each reply to its request by this number
                    data = json.loads(reply)
                    data["rid"] = msg["rid"]
                    reply = json.dumps(data)
                await ws.send(reply)
    finally:
        _online.discard(conn)
        await matchmaker.leave(conn)
        if conn.room is not None and conn.uid in conn.room.players:
            await conn.room.handle_drop(conn.room.players[conn.uid])


def health_check(connection, request):
    if request.headers.get("Upgrade", "").lower() != "websocket":
        return Response(200, "OK", websockets.Headers({"Content-Type": "text/plain"}), b"ok\n")
    return None


WS_UPGRADE_RE = re.compile(rb"(?im)^upgrade:\s*websocket")


async def _pipe(src, dst):
    try:
        while True:
            data = await src.read(65536)
            if not data:
                break
            dst.write(data)
            await dst.drain()
    except (ConnectionError, OSError):
        pass
    finally:
        with contextlib.suppress(Exception):
            dst.close()


async def _front(reader, writer, inner_port):
    """The public port. Plain HTTP requests (Render health checks, HEAD or GET) get a
    200 answer here. WebSocket connections are passed on to the websocket server, unchanged."""
    try:
        head = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), timeout=10)
    except (asyncio.IncompleteReadError, asyncio.LimitOverrunError, asyncio.TimeoutError, ConnectionError):
        writer.close()
        return
    method = head.split(b" ", 1)[0]
    if not WS_UPGRADE_RE.search(head):
        body = b"" if method == b"HEAD" else b"ok\n"
        writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 3\r\n"
                     b"Connection: close\r\n\r\n" + body)
        await writer.drain()
        writer.close()
        return
    try:
        inner_reader, inner_writer = await asyncio.open_connection("127.0.0.1", inner_port)
    except OSError:
        writer.close()
        return
    inner_writer.write(head)
    await asyncio.gather(_pipe(reader, inner_writer), _pipe(inner_reader, writer))


async def main():
    global store, matchmaker
    store = make_store()
    await asyncio.to_thread(store.init)
    matchmaker = Matchmaker(_ServerView())
    port = int(os.environ.get("PORT", "8765"))
    async with serve(handler, "127.0.0.1", 0, max_size=MAX_MESSAGE,
                     process_request=health_check) as inner:
        inner_port = inner.sockets[0].getsockname()[1]
        front = await asyncio.start_server(lambda r, w: _front(r, w, inner_port), "0.0.0.0", port,
                                           limit=2 ** 16)
        print("Ka Strike server listening on port %d" % port, flush=True)
        async with front:
            await front.serve_forever()


class _ServerView:
    """What match rooms need from the server: rewards and the rooms table."""

    rooms = rooms

    async def grant_gold(self, login, amount):
        return await grant_gold(login, amount)

    async def combat_check(self, login, item):
        return await combat_check(login, item)


if __name__ == "__main__":
    asyncio.run(main())
