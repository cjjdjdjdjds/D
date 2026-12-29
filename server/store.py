"""Storage for accounts and profiles.

TursoStore talks to Turso over its HTTP pipeline API (stdlib only).
MemoryStore is used for local tests when no Turso URL is configured.
"""

import json
import os
import threading
import urllib.request


class TursoError(RuntimeError):
    pass


class TursoStore:
    def __init__(self, url, token):
        # Turso gives libsql://host ; the HTTP API lives at https://host
        if url.startswith("libsql://"):
            url = "https://" + url[len("libsql://"):]
        self.endpoint = url.rstrip("/") + "/v2/pipeline"
        self.token = token

    def _run(self, statements):
        requests = []
        for sql, args in statements:
            requests.append({"type": "execute", "stmt": {"sql": sql, "args": [_arg(a) for a in args]}})
        requests.append({"type": "close"})
        body = json.dumps({"requests": requests}).encode("utf-8")
        req = urllib.request.Request(
            self.endpoint,
            data=body,
            headers={"Authorization": "Bearer " + self.token, "Content-Type": "application/json"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                data = json.loads(resp.read().decode("utf-8"))
        except Exception as exc:  # network or auth failure; never include the token
            raise TursoError("turso request failed: %s" % type(exc).__name__) from None
        results = []
        for item in data.get("results", []):
            if item.get("type") == "error":
                raise TursoError("turso sql error: %s" % item.get("error", {}).get("message", "?"))
            if item.get("response", {}).get("type") == "execute":
                results.append(item["response"].get("result") or {})
        return results

    def init(self):
        self._run([(
            "CREATE TABLE IF NOT EXISTS users ("
            " login TEXT PRIMARY KEY,"
            " pass_hash TEXT NOT NULL,"
            " salt TEXT NOT NULL,"
            " uid TEXT NOT NULL,"
            " nick TEXT NOT NULL,"
            " profile TEXT NOT NULL DEFAULT '{}')",
            [],
        ), (
            "CREATE TABLE IF NOT EXISTS listings (\n"
            " id TEXT PRIMARY KEY,\n"
            " item TEXT NOT NULL,\n"
            " seller_login TEXT NOT NULL,\n"
            " seller_nick TEXT NOT NULL,\n"
            " price INTEGER NOT NULL)",
            [],
        )])

    def get_user_by_uid(self, uid):
        (res,) = self._run([("SELECT login, pass_hash, salt, uid, nick, profile FROM users WHERE uid = ? LIMIT 1",
                             [uid])])
        rows = res.get("rows", []) if res else []
        return _user_from_row(rows[0]) if rows else None

    def list_users(self, query, limit=50):
        pat = "%" + query + "%"
        (res,) = self._run([(
            "SELECT login, pass_hash, salt, uid, nick, profile FROM users"
            " WHERE nick LIKE ? OR uid LIKE ? OR login LIKE ? ORDER BY uid LIMIT ?",
            [pat, pat, pat, limit])])
        return [_user_from_row(r) for r in (res.get("rows", []) if res else [])]

    def get_user(self, login):
        (res,) = self._run([("SELECT login, pass_hash, salt, uid, nick, profile FROM users WHERE login = ?", [login])])
        rows = res.get("rows", []) if res else []
        if not rows:
            return None
        vals = [_val(c) for c in rows[0]]
        return {"login": vals[0], "pass_hash": vals[1], "salt": vals[2], "uid": vals[3], "nick": vals[4],
                "profile": json.loads(vals[5] or "{}")}

    def create_user(self, login, pass_hash, salt, uid, nick, profile):
        # INSERT OR IGNORE: returns False if the login already exists
        (res,) = self._run([(
            "INSERT OR IGNORE INTO users (login, pass_hash, salt, uid, nick, profile) VALUES (?, ?, ?, ?, ?, ?)",
            [login, pass_hash, salt, uid, nick, json.dumps(profile)],
        )])
        return int(res.get("affected_row_count", 0)) == 1

    def save_profile(self, login, profile):
        self._run([("UPDATE users SET profile = ? WHERE login = ?", [json.dumps(profile), login])])

    def add_listing(self, lid, item, login, nick, price):
        self._run([(
            "INSERT INTO listings (id, item, seller_login, seller_nick, price) VALUES (?, ?, ?, ?, ?)",
            [lid, item, login, nick, price],
        )])

    def get_listing(self, lid):
        (res,) = self._run([(
            "SELECT id, item, seller_login, seller_nick, price FROM listings WHERE id = ?", [lid])])
        rows = res.get("rows", []) if res else []
        if not rows:
            return None
        vals = [_val(c) for c in rows[0]]
        return {"id": vals[0], "item": vals[1], "seller_login": vals[2], "seller_nick": vals[3],
                "price": int(vals[4])}

    def list_listings(self, item, limit=50):
        (res,) = self._run([(
            "SELECT id, item, seller_login, seller_nick, price FROM listings WHERE item = ?"
            " ORDER BY price ASC, id ASC LIMIT ?", [item, limit])])
        out = []
        for row in res.get("rows", []) if res else []:
            vals = [_val(c) for c in row]
            out.append({"id": vals[0], "item": vals[1], "seller_login": vals[2],
                        "seller_nick": vals[3], "price": int(vals[4])})
        return out

    def delete_listing(self, lid):
        # Returns True only for the call that actually removed the row (no double sale)
        (res,) = self._run([("DELETE FROM listings WHERE id = ?", [lid])])
        return int(res.get("affected_row_count", 0)) == 1


class MemoryStore:
    def __init__(self):
        self.users = {}
        self.listings = {}
        self.lock = threading.Lock()

    def init(self):
        pass

    def get_user_by_uid(self, uid):
        with self.lock:
            for u in self.users.values():
                if u["uid"] == uid:
                    return dict(u, profile=dict(u["profile"]))
            return None

    def list_users(self, query, limit=50):
        q = query.lower()
        with self.lock:
            rows = [dict(u, profile=dict(u["profile"])) for u in self.users.values()
                    if not q or q in u["nick"].lower() or q in u["uid"] or q in u["login"].lower()]
        rows.sort(key=lambda u: u["uid"])
        return rows[:limit]

    def get_user(self, login):
        with self.lock:
            u = self.users.get(login)
            return dict(u, profile=dict(u["profile"])) if u else None

    def create_user(self, login, pass_hash, salt, uid, nick, profile):
        with self.lock:
            if login in self.users:
                return False
            self.users[login] = {"login": login, "pass_hash": pass_hash, "salt": salt, "uid": uid,
                                 "nick": nick, "profile": dict(profile)}
            return True

    def save_profile(self, login, profile):
        with self.lock:
            self.users[login]["profile"] = dict(profile)

    def add_listing(self, lid, item, login, nick, price):
        with self.lock:
            self.listings[lid] = {"id": lid, "item": item, "seller_login": login,
                                  "seller_nick": nick, "price": int(price)}

    def get_listing(self, lid):
        with self.lock:
            row = self.listings.get(lid)
            return dict(row) if row else None

    def list_listings(self, item, limit=50):
        with self.lock:
            rows = [dict(r) for r in self.listings.values() if r["item"] == item]
        rows.sort(key=lambda r: (r["price"], r["id"]))
        return rows[:limit]

    def delete_listing(self, lid):
        with self.lock:
            return self.listings.pop(lid, None) is not None


def _user_from_row(row):
    vals = [_val(c) for c in row]
    return {"login": vals[0], "pass_hash": vals[1], "salt": vals[2], "uid": vals[3], "nick": vals[4],
            "profile": json.loads(vals[5] or "{}")}


def _arg(v):
    if v is None:
        return {"type": "null"}
    if isinstance(v, bool):
        return {"type": "integer", "value": str(int(v))}
    if isinstance(v, int):
        return {"type": "integer", "value": str(v)}
    return {"type": "text", "value": str(v)}


def _val(c):
    if c.get("type") == "null":
        return None
    return c.get("value")


def make_store():
    url = os.environ.get("TURSO_DATABASE_URL", "").strip()
    token = os.environ.get("TURSO_AUTH_TOKEN", "").strip()
    if url and token:
        return TursoStore(url, token)
    print("WARNING: TURSO_DATABASE_URL/TURSO_AUTH_TOKEN not set; using in-memory store (data is lost on restart)")
    return MemoryStore()
