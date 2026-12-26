class_name ServerClient
extends Node
## WebSocket client for the game server (accounts and profile sync).
## Requests are sent in order; the server answers in the same order.
## Render's free tier can sleep, so the first request may wait up to TIMEOUT seconds.

const URL := "wss://blox-strike-server.onrender.com"
const TIMEOUT := 90.0
const RETRY := 2.0
const SYNC_DELAY := 1.5

## Login name while signed in; empty when playing offline.
var logged_in_as := ""

var _ws: WebSocketPeer = null
var _queue: Array = []  # requests not sent yet: {msg, cb, t}
var _waiting: Array = []  # sent requests waiting for a reply, in order
var _retry_in := 0.0
var _sync_in := -1.0


func request(msg: Dictionary, cb: Callable) -> void:
	_queue.append({"msg": msg, "cb": cb, "t": 0.0})


## Called after every local profile change; uploads the profile shortly after.
func schedule_sync() -> void:
	if logged_in_as != "":
		_sync_in = SYNC_DELAY


func _process(delta: float) -> void:
	_tick_sync(delta)
	if _queue.is_empty() and _waiting.is_empty():
		return
	for e in _queue:
		e["t"] += delta
	for e in _waiting:
		e["t"] += delta
	_check_timeouts()
	if _queue.is_empty() and _waiting.is_empty():
		return
	if _ws == null:
		_retry_in -= delta
		if _retry_in > 0.0:
			return
		_ws = WebSocketPeer.new()
		_ws.connect_to_url(URL)
	_ws.poll()
	var state := _ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		_send_queue()
		_read_replies()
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
	while _ws.get_available_packet_count() > 0:
		var text := _ws.get_packet().get_string_from_utf8()
		if _waiting.is_empty():
			continue
		var e: Dictionary = _waiting.pop_front()
		var reply: Variant = JSON.parse_string(text)
		if typeof(reply) != TYPE_DICTIONARY:
			reply = {"type": "error", "code": "bad_reply", "message": "Сервер ответил непонятно"}
		(e["cb"] as Callable).call(reply)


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
