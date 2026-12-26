"""Blox Strike game server (WebSocket, JSON messages).

Client -> server messages (one JSON object per message):
  {"type": "register", "login": "...", "password": "...", "nick": "..."}
  {"type": "login",    "login": "...", "password": "..."}
  {"type": "save",     "profile": {...}}          (requires login)
  {"type": "ping"}

Server -> client:
  {"type": "ok", "action": "...", ...}            success; login/register also carry uid, nick, profile
  {"type": "error", "code": "...", "message": "..."}
"""

import asyncio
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
from store import make_store  # noqa: E402

LOGIN_RE = re.compile(r"^[A-Za-z0-9_]{3,16}$")
PBKDF2_ITERATIONS = 200_000
MAX_MESSAGE = 64 * 1024
MAX_PROFILE_JSON = 32 * 1024
LOGIN_FAIL_DELAY = 1.0

store = None


def hash_password(password, salt_hex):
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), bytes.fromhex(salt_hex), PBKDF2_ITERATIONS)
    return dk.hex()


def new_uid():
    # Random 8-digit player ID, as in the game client
    return "%08d" % secrets.randbelow(100_000_000)


def default_profile(nick):
    return {"nick": nick, "gold": 1000, "owned": [], "equipped": {}, "settings": {}, "stats": {}}


def err(code, message):
    return json.dumps({"type": "error", "code": code, "message": message})


def clean_nick(nick, login):
    nick = (nick or "").strip()[:16]
    return nick or login


async def handle_register(msg):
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
    return json.dumps({"type": "ok", "action": "register", "login": login, "uid": uid,
                       "nick": nick, "profile": profile})


async def handle_login(msg):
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
    return json.dumps({"type": "ok", "action": "login", "login": login, "uid": user["uid"],
                       "nick": user["nick"], "profile": user["profile"]})


async def handle_save(login, msg):
    profile = msg.get("profile")
    if not isinstance(profile, dict):
        return err("bad_profile", "Профиль должен быть объектом")
    raw = json.dumps(profile)
    if len(raw) > MAX_PROFILE_JSON:
        return err("too_big", "Профиль слишком большой")
    await asyncio.to_thread(store.save_profile, login, profile)
    return json.dumps({"type": "ok", "action": "save"})


async def handler(ws):
    login = None  # set after successful login/register on this connection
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
        kind = msg.get("type")
        try:
            if kind == "ping":
                reply = json.dumps({"type": "ok", "action": "ping"})
            elif kind == "register":
                reply = await handle_register(msg)
            elif kind == "login":
                reply = await handle_login(msg)
            elif kind == "save":
                if login is None:
                    reply = err("not_logged_in", "Сначала войдите")
                else:
                    reply = await handle_save(login, msg)
            else:
                reply = err("unknown", "Неизвестный запрос")
        except Exception as exc:  # keep the connection; log the type only
            print("request %s failed: %s" % (kind, type(exc).__name__), flush=True)
            reply = err("server", "Ошибка сервера, попробуйте позже")
        # remember who is logged in on this connection
        if kind in ("register", "login") and reply.startswith('{"type": "ok"'):
            login = json.loads(reply)["login"]
        await ws.send(reply)


def health_check(connection, request):
    # Plain HTTP GET (Render health check, browser test): answer ok
    if request.headers.get("Upgrade", "").lower() != "websocket":
        return Response(200, "OK", websockets.Headers({"Content-Type": "text/plain"}), b"ok\n")
    return None


async def main():
    global store
    store = make_store()
    await asyncio.to_thread(store.init)
    port = int(os.environ.get("PORT", "8765"))
    async with serve(handler, "0.0.0.0", port, max_size=MAX_MESSAGE,
                                process_request=health_check):
        print("Blox Strike server listening on port %d" % port, flush=True)
        await asyncio.Future()


if __name__ == "__main__":
    asyncio.run(main())
