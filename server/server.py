"""Ka Strike game server (WebSocket, JSON messages).

Client -> server:
  {"type": "register", "login", "password", "nick"}
  {"type": "login", "login", "password"}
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
SERVER_OWNED_KEYS = ("gold", "owned")
SLOTS = ("primary", "secondary", "melee")

store = None
matchmaker = None
rooms = {}
_locks = {}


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
    return ok("register", login=login, uid=uid, nick=nick, profile=profile)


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
    _bind(conn, login, user["uid"], user["nick"])
    return ok("login", login=login, uid=user["uid"], nick=user["nick"], profile=user["profile"])


def _bind(conn, login, uid, nick):
    conn.login = login
    conn.uid = uid
    conn.nick = nick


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


async def combat_purchase(login, item):
    """Buys a gun for the current match (called by the room). Gold is spent now."""
    slot, price = WEAPON_SLOT.get(item), PRICES.get(item)
    if slot is None or price is None:
        return {"type": "error", "code": "bad_item", "message": "Этот предмет нельзя купить в бою"}
    async with lock_for(login):
        user = await asyncio.to_thread(store.get_user, login)
        profile = user["profile"]
        if item in profile.get("owned", []):
            return {"type": "error", "code": "owned", "message": "Это оружие уже есть в инвентаре"}
        gold = int(profile.get("gold", 0))
        if gold < price:
            return {"type": "error", "code": "no_gold", "message": "Не хватает голды"}
        profile["gold"] = gold - price
        await asyncio.to_thread(store.save_profile, login, profile)
    return {"type": "ok", "action": "combat_buy", "item": item, "slot": slot, "gold": profile["gold"]}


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
    if kind == "register":
        return await handle_register(conn, msg)
    if kind == "login":
        return await handle_login(conn, msg)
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
                await ws.send(reply)
    finally:
        await matchmaker.leave(conn)
        if conn.room is not None and conn.uid in conn.room.players:
            await conn.room.handle_drop(conn.room.players[conn.uid])


def health_check(connection, request):
    if request.headers.get("Upgrade", "").lower() != "websocket":
        return Response(200, "OK", websockets.Headers({"Content-Type": "text/plain"}), b"ok\n")
    return None


async def main():
    global store, matchmaker
    store = make_store()
    await asyncio.to_thread(store.init)
    matchmaker = Matchmaker(_ServerView())
    port = int(os.environ.get("PORT", "8765"))
    async with serve(handler, "0.0.0.0", port, max_size=MAX_MESSAGE,
                     process_request=health_check):
        print("Ka Strike server listening on port %d" % port, flush=True)
        await asyncio.Future()


class _ServerView:
    """What match rooms need from the server: rewards and the rooms table."""

    rooms = rooms

    async def grant_gold(self, login, amount):
        return await grant_gold(login, amount)

    async def combat_purchase(self, login, item):
        return await combat_purchase(login, item)


if __name__ == "__main__":
    asyncio.run(main())
