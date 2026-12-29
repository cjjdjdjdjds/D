class_name ServerClient
extends Node
## WebSocket client for the game server (accounts, profile sync, shop, market, 2 on 2 matches).
## Requests get exactly one reply, in order. Match events are pushed by the server and are
## delivered through the "event" signal. This node is the autoload "Net".
## Render's free tier can sleep, so the first request may wait up to TIMEOUT seconds.

signal event(msg: Dictionary)

const EVENT_TYPES := ["queued", "match_start", "state", "hit", "death", "respawn", "match_end",
	"money", "round", "round_end", "loadout"]

const URL := "wss://blox-strike-server.onrender.com"
const TIMEOUT := 90.0
const RETRY := 2.0
const SYNC_DELAY := 1.5

## Login name while signed in; empty when playing offline.
var logged_in_as := ""
## Account ID (8 digits) and admin flag, from the login reply.
var logged_in_uid := ""
var is_admin := false

var _ws: WebSocketPeer = null
var _queue: Array = []  # requests not sent yet: {msg, cb, t}
var _waiting: Array = []  # sent requests waiting for a reply, in order
var _retry_in := 0.0
var _next_rid := 1  # every request gets a number; the reply carries it back
var _sync_in := -1.0


func request(msg: Dictionary, cb: Callable) -> void:
	var out := msg.duplicate()
	out["rid"] = _next_rid
	_next_rid += 1
	_queue.append({"msg": out, "cb": cb, "t": 0.0, "rid": int(out["rid"])})


## Fire-and-forget (position updates, hits): no reply is expected. Dropped when offline.
func send_now(msg: Dictionary) -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(msg))


## Shop purchase on the server. The server answers with the new gold and owned list.
func buy(item_id: String) -> void:
	request({"type": "buy", "item": item_id}, _on_buy_reply)


func _on_buy_reply(reply: Dictionary) -> void:
	if reply.get("type") == "ok":
		SaveData.apply_wallet(int(reply.get("gold", 0)), reply.get("owned", []))
	else:
		push_warning("buy failed: %s" % reply.get("code", "?"))


## Gold, owned items and equipped slots as the server has them (after trades made elsewhere).
func refresh_wallet() -> void:
	if logged_in_as != "":
		request({"type": "wallet"}, _wallet_then.bind(Callable()))


## Signs out: the server forgets the remembered token; the local token is removed too.
func logout() -> void:
	SessionStore.clear()
	request({"type": "logout"}, _ignore)
	logged_in_as = ""
	logged_in_uid = ""
	is_admin = false


func _ignore(_reply: Dictionary) -> void:
	pass


## Market: sales of an item, anyone may look (no login needed). cb gets the reply.
func market_list(item_id: String, cb: Callable) -> void:
	request({"type": "market_list", "item": item_id}, cb)


## Puts an owned item on sale. cb gets the reply; the wallet is updated on success.
func market_sell(item_id: String, price: int, cb: Callable) -> void:
	request({"type": "market_sell", "item": item_id, "price": price}, _wallet_then.bind(cb))


func market_buy(listing_id: String, cb: Callable) -> void:
	request({"type": "market_buy", "listing": listing_id}, _wallet_then.bind(cb))


func market_cancel(listing_id: String, cb: Callable) -> void:
	request({"type": "market_cancel", "listing": listing_id}, _wallet_then.bind(cb))


## Buys a gun during a match, only while dead. The gun is for this life.
func combat_buy(item_id: String, cb: Callable) -> void:
	request({"type": "combat_buy", "item": item_id}, _wallet_then.bind(cb))


## Applies gold / owned / equipped from a successful reply, then calls cb with the reply.
func _wallet_then(reply: Dictionary, cb: Callable) -> void:
	if reply.get("type") == "ok" and reply.has("gold"):
		# Some replies (a purchase in a match) carry gold only: keep the owned list as it is
		var owned: Array = reply.get("owned", SaveData.get_value("owned", []))
		SaveData.apply_wallet(int(reply.get("gold", 0)), owned, reply.get("equipped", null))
	if cb.is_valid():
		cb.call(reply)


## Called after every local profile change; uploads the profile shortly after.
func schedule_sync() -> void:
	if logged_in_as != "":
		_sync_in = SYNC_DELAY


func _process(delta: float) -> void:
	_tick_sync(delta)
	for e in _queue:
		e["t"] += delta
	for e in _waiting:
		e["t"] += delta
	_check_timeouts()
	if _ws == null:
		if _queue.is_empty() and _waiting.is_empty():
			return
		_retry_in -= delta
		if _retry_in > 0.0:
			return
		_ws = WebSocketPeer.new()
		_ws.connect_to_url(URL)
	# Poll every frame: match events (positions, hits, deaths) arrive without a request
	_ws.poll()
	var state := _ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		_send_queue()
		_read_packets()
	elif state == WebSocketPeer.STATE_CLOSED:
		# Connection failed or dropped: resend unanswered requests after a pause
		_ws = null
		_retry_in = RETRY
		_queue = _waiting + _queue
		_waiting = []


func _send_queue() -> void:
	while not _queue.is_empty():
		var e: Dictionary = _queue.pop_front()
		_ws.send_text(JSON.stringify(e["msg"]))
		_waiting.append(e)


func _read_replies() -> void:
	_read_packets()


func _read_packets() -> void:
	while _ws.get_available_packet_count() > 0:
		var text := _ws.get_packet().get_string_from_utf8()
		var msg: Variant = JSON.parse_string(text)
		if typeof(msg) != TYPE_DICTIONARY:
			continue
		if (msg as Dictionary).get("type") in EVENT_TYPES:
			event.emit(msg)
		elif msg.has("rid"):
			# match by number; a reply to a request that already timed out is dropped
			for i in _waiting.size():
				if int(_waiting[i]["rid"]) == int(msg["rid"]):
					var e: Dictionary = _waiting[i]
					_waiting.remove_at(i)
					(e["cb"] as Callable).call(msg)
					break
		elif not _waiting.is_empty():
			var e: Dictionary = _waiting.pop_front()
			(e["cb"] as Callable).call(msg)


func _check_timeouts() -> void:
	var stuck := false
	for e in _queue + _waiting:
		if e["t"] > TIMEOUT:
			stuck = true
	if not stuck:
		return
	var all := _waiting + _queue
	_queue = []
	_waiting = []
	if _ws != null:
		_ws.close()
		_ws = null
	for e in all:
		if e["t"] > TIMEOUT:
			(e["cb"] as Callable).call({"type": "error", "code": "timeout",
				"message": "Сервер не ответил. Попробуйте ещё раз."})
		else:
			_queue.append(e)


func _tick_sync(delta: float) -> void:
	if _sync_in < 0.0:
		return
	_sync_in -= delta
	if _sync_in > 0.0:
		return
	_sync_in = -1.0
	request({"type": "save", "profile": SaveData.export_profile()}, _on_save_reply)


func _on_save_reply(reply: Dictionary) -> void:
	if reply.get("type") != "ok":
		push_warning("profile sync failed: %s" % reply.get("code", "?"))
