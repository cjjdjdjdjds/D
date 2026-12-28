class_name MatchController
extends Node
## Runs one match on the client, played in rounds: remote players, sending our position, the
## round timer and score HUD, the buy panel in the buy phase, round results and the match result.
## Talks to the server only through the Net autoload.

const SEND_INTERVAL := 0.1
const RETURN_DELAY := 7.0
const TEAM_NAMES := ["Синие", "Красные"]

var _me := ""
var _team := 0
var _teams := {}  # uid -> team
var _kills := {}  # uid -> kills
var _round_phase := ""  # "buy" or "live"
var _phase_left := 0.0  # seconds left in the current phase
var _round_score := [0, 0]
var _banner: Label
var _remotes := {}  # uid -> RemotePlayer
var _player = null
var _buy: BuyMenu
var _hud: Label
var _result: Label
var _send_in := 0.0
var _return_in := -1.0
var _ended := false


func _ready() -> void:
	var info := Session.info
	_me = str(info.get("you", ""))
	_team = int(info.get("team", 0))
	_player = get_tree().get_first_node_in_group("player")
	var layer := CanvasLayer.new()
	layer.layer = 6
	add_child(layer)
	_hud = Label.new()
	_hud.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_hud.offset_top = 8.0
	_hud.offset_left = -300.0
	_hud.offset_right = 300.0
	_hud.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hud.add_theme_font_size_override("font_size", 22)
	layer.add_child(_hud)
	_banner = Label.new()
	_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_banner.offset_top = 56.0
	_banner.offset_left = -300.0
	_banner.offset_right = 300.0
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.add_theme_font_size_override("font_size", 26)
	layer.add_child(_banner)
	_result = Label.new()
	_result.set_anchors_preset(Control.PRESET_CENTER)
	_result.offset_left = -300.0
	_result.offset_right = 300.0
	_result.offset_top = -80.0
	_result.offset_bottom = 80.0
	_result.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_result.add_theme_font_size_override("font_size", 30)
	layer.add_child(_result)
	_buy = BuyMenu.new()
	layer.add_child(_buy)
	_set_money(int(info.get("money", 0)))  # the start money of the match

	var index := 0
	for p in info.get("players", []):
		var uid := str(p["uid"])
		var team := int(p["team"])
		_teams[uid] = team
		_kills[uid] = 0
		if uid != _me:
			var remote := RemotePlayer.new()
			add_child(remote)
			remote.setup(uid, str(p["nick"]), team, _start_pos(team, index))
			_remotes[uid] = remote
		index += 1
	Net.event.connect(_on_event)


func _start_pos(team: int, index: int) -> Vector3:
	return Vector3(-6.0 + 4.0 * float(index % 4), 1.0, 34.0 if team == 0 else -34.0)


func _process(delta: float) -> void:
	if _player == null:
		return
	if _phase_left > 0.0:
		_phase_left = maxf(_phase_left - delta, 0.0)
	_send_in -= delta
	if _send_in <= 0.0 and not _ended and not bool(_player.get("dead")):
		_send_in = SEND_INTERVAL
		var p: Vector3 = _player.global_position
		Net.send_now({"type": "state", "pos": [p.x, p.y, p.z], "yaw": _player.rotation.y,
			"pitch": _player.camera.rotation.x})
	if _return_in > 0.0:
		_return_in -= delta
		if _return_in <= 0.0:
			_leave()
	_update_hud()


func _update_hud() -> void:
	var phase_text := ""
	if _round_phase == "buy":
		phase_text = "Покупка: %d с" % ceili(_phase_left)
	elif _round_phase == "live":
		var t := ceili(_phase_left)
		phase_text = "Раунд: %d:%02d" % [floori(t / 60.0), t % 60]
	_hud.text = "%s %d : %d %s\n%s   |   убийства: %d" % [
		TEAM_NAMES[0], _round_score[0], _round_score[1], TEAM_NAMES[1], phase_text,
		int(_kills.get(_me, 0))]


func _on_event(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"state":
			_on_state(msg)
		"hit":
			if str(msg.get("target", "")) == _me and _player != null:
				_player.set_hp(int(msg.get("hp", 0)))
				var attacker := str(msg.get("attacker", ""))
				if _remotes.has(attacker):
					_player.show_damage_from(_remotes[attacker].global_position)
		"money":
			_set_money(int(msg.get("money", 0)))
		"round":
			_on_round(msg)
		"round_end":
			_on_round_end(msg)
		"loadout":
			if _player != null:
				_player.set_loadout(msg.get("loadout", {}))
		"death":
			_on_death(msg)
		"respawn":
			_on_respawn(msg)
		"match_end":
			_on_match_end(msg)


func _on_state(msg: Dictionary) -> void:
	var uid := str(msg.get("uid", ""))
	if uid == _me or not _remotes.has(uid):
		return
	var pos: Array = msg.get("pos", [0.0, 0.0, 0.0])
	_remotes[uid].set_state(Vector3(float(pos[0]), float(pos[1]), float(pos[2])),
		float(msg.get("yaw", 0.0)))


func _on_death(msg: Dictionary) -> void:
	var kills: Dictionary = msg.get("kills", {})
	for uid in kills:
		_kills[str(uid)] = int(kills[uid])
	var victim := str(msg.get("victim", ""))
	if victim == _me and _player != null:
		_player.die()  # back in the next round, at the buy phase
	elif _remotes.has(victim):
		_remotes[victim].visible = false


func _on_respawn(msg: Dictionary) -> void:
	var uid := str(msg.get("uid", ""))
	var pos: Array = msg.get("pos", [0.0, 1.0, 0.0])
	var at := Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
	if uid == _me and _player != null:
		_buy.close()
		_player.respawn_at(at, msg.get("loadout", {}))
		if msg.has("money"):
			_set_money(int(msg["money"]))
		if not _player.uses_touch():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif _remotes.has(uid):
		var remote: RemotePlayer = _remotes[uid]
		remote.visible = true
		remote.global_position = at
		remote.set_state(at, 0.0)


## Round phases from the server: "buy" (guns can be bought) and "live" (the round is on).
func _on_round(msg: Dictionary) -> void:
	_round_phase = str(msg.get("phase", ""))
	_phase_left = float(msg.get("seconds", 0.0))
	_round_score = msg.get("score", [0, 0])
	if _round_phase == "buy":
		_buy.open(_phase_left)
	else:
		_buy.close()
	if _player != null and not _player.uses_touch():
		# the buy buttons need the pointer; the live round captures it again
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if _round_phase == "buy" \
			else Input.MOUSE_MODE_CAPTURED
	_update_hud()


func _on_round_end(msg: Dictionary) -> void:
	var winner := int(msg.get("winner", -1))
	var text := "Ничья: время вышло" if winner < 0 else "%s выиграли раунд" % TEAM_NAMES[winner]
	var score: Array = msg.get("score", [0, 0])
	_banner.text = "%s   %d : %d" % [text, int(score[0]), int(score[1])]
	get_tree().create_timer(2.5).timeout.connect(func() -> void: _banner.text = "")
	_round_score = score
	_update_hud()


func _set_money(value: int) -> void:
	_buy.set_money(value)
	if _player != null:
		_player.set_money(value)


## B shows or hides the buy panel while the buy phase lasts.
func _unhandled_input(event: InputEvent) -> void:
	if _player == null or _ended or not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not (k.pressed and not k.echo and k.keycode == KEY_B and _buy.is_window_open()):
		return
	_buy.toggle()
	if not _player.uses_touch():
		# the buy buttons need the pointer; hiding the panel gives the mouse back to the game
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if _buy.visible else Input.MOUSE_MODE_CAPTURED


func _on_match_end(msg: Dictionary) -> void:
	if _ended:
		return
	_ended = true
	_buy.close()
	if _player != null:
		_player.freeze()
	var winner := int(msg.get("winner", -1))
	var mine := {}
	for r in msg.get("results", []):
		if str(r.get("uid", "")) == _me:
			mine = r
	var title := "Ничья"
	if winner == _team:
		title = "Победа!"
	elif winner >= 0:
		title = "Поражение"
	var text := title
	if not mine.is_empty():
		text += "\nУбийств: %d   Смертей: %d\n+%d голды (всего %d)" % [
			int(mine["kills"]), int(mine["deaths"]), int(mine["reward"]), int(mine["gold"])]
		SaveData.apply_wallet(int(mine["gold"]), SaveData.get_value("owned", []))
		var stats: Dictionary = (SaveData.get_value("stats", {}) as Dictionary).duplicate()
		stats["kills"] = int(stats.get("kills", 0)) + int(mine["kills"])
		stats["deaths"] = int(stats.get("deaths", 0)) + int(mine["deaths"])
		if winner == _team:
			stats["wins"] = int(stats.get("wins", 0)) + 1
		SaveData.set_value("stats", stats)
	_result.text = text
	_return_in = RETURN_DELAY


func _leave() -> void:
	if Net.event.is_connected(_on_event):
		Net.event.disconnect(_on_event)
	Session.clear()
	get_tree().call_deferred("change_scene_to_file", "res://scenes/test_range.tscn")
