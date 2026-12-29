class_name AdminSection
extends RefCounted
## Admin panel, shown only to admin accounts. The server checks every request again.
## Find a player by ID or list players, ban for a time or forever, unban, give any item.

const BAN_OPTIONS := [["1 час", 3600], ["1 день", 86400], ["7 дней", 604800], ["Навсегда", 0]]


static func build(panel: Node, _menu: MainMenu) -> void:
	var status := _text(panel, "", 16)
	var search := LineEdit.new()
	search.placeholder_text = "ID игрока (8 цифр) или ник для списка"
	search.custom_minimum_size = Vector2(0, 48)
	panel.add_child(search)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	panel.add_child(row)
	var find := _button(row, "Найти по ID")
	var listing := _button(row, "Список игроков")
	var detail := VBoxContainer.new()
	detail.add_theme_constant_override("separation", 10)
	panel.add_child(detail)
	find.pressed.connect(_on_find.bind(search, detail, status))
	listing.pressed.connect(_on_list.bind(search, detail, status))


static func _on_find(search: LineEdit, detail: VBoxContainer, status: Label) -> void:
	Net.request({"type": "admin_find", "uid": search.text.strip_edges()},
			_on_player_reply.bind(detail, status))


static func _on_list(search: LineEdit, detail: VBoxContainer, status: Label) -> void:
	Net.request({"type": "admin_list", "query": search.text.strip_edges()},
			_on_list_reply.bind(detail, status))


static func _on_list_reply(reply: Dictionary, detail: VBoxContainer, status: Label) -> void:
	if reply.get("type") != "ok":
		status.text = str(reply.get("message", "Не получилось."))
		return
	_clear(detail)
	var players: Array = reply.get("players", [])
	status.text = "Найдено игроков: %d (до 50)" % players.size()
	for p in players:
		var b := Button.new()
		b.text = "%s · ID %s%s" % [p.get("nick", ""), p.get("uid", ""), _ban_tag(p)]
		b.custom_minimum_size = Vector2(0, 46)
		b.pressed.connect(_show_player.bind(p, detail, status))
		detail.add_child(b)


static func _on_player_reply(reply: Dictionary, detail: VBoxContainer, status: Label) -> void:
	if reply.get("type") != "ok":
		status.text = str(reply.get("message", "Не получилось."))
		return
	_show_player(reply.get("player", {}), detail, status)


## The card of one player: facts, bans, and item grants.
static func _show_player(p: Dictionary, detail: VBoxContainer, status: Label) -> void:
	_clear(detail)
	var uid := str(p.get("uid", ""))
	_text(detail, "Ник: %s" % p.get("nick", ""), 22)
	_text(detail, "ID: %s    Логин: %s" % [uid, p.get("login", "")], 16)
	var online := "да" if p.get("online", false) else "нет"
	_text(detail, "Голда: %d    Онлайн: %s" % [int(p.get("gold", 0)), online], 16)
	_text(detail, "Предметы: %s" % ", ".join(PackedStringArray(p.get("owned", []))), 14)
	_text(detail, "Бан: %s" % _ban_text(p), 16)

	_text(detail, "Забанить:", 16)
	var bans := GridContainer.new()
	bans.columns = 2
	bans.add_theme_constant_override("h_separation", 10)
	bans.add_theme_constant_override("v_separation", 10)
	detail.add_child(bans)
	for option in BAN_OPTIONS:
		var b := _button(bans, str(option[0]))
		b.pressed.connect(_send.bind({"type": "admin_ban", "uid": uid, "seconds": int(option[1]),
				"reason": "admin panel"}, detail, status))
	var unban := _button(detail, "Снять бан")
	unban.pressed.connect(_send.bind({"type": "admin_unban", "uid": uid}, detail, status))

	_text(detail, "Выдать предмет:", 16)
	var pick := OptionButton.new()
	pick.custom_minimum_size = Vector2(0, 46)
	for item in Catalog.ITEMS:
		pick.add_item(str(item.get("name", item.get("id", ""))))
		pick.set_item_metadata(pick.item_count - 1, str(item.get("id", "")))
	detail.add_child(pick)
	var give := _button(detail, "Выдать игроку")
	give.pressed.connect(_give.bind(uid, pick, detail, status))
	var give_self := _button(detail, "Выдать себе")
	give_self.pressed.connect(_give.bind(Net.logged_in_uid, pick, detail, status))
	status.text = ""


static func _give(uid: String, pick: OptionButton, detail: VBoxContainer, status: Label) -> void:
	if pick.selected < 0:
		return
	var item := str(pick.get_item_metadata(pick.selected))
	Net.request({"type": "admin_give", "uid": uid, "item": item},
			_after_action.bind(detail, status, "Выдано"))


## Sends a ban or unban request; the card is shown again with the new state.
static func _send(msg: Dictionary, detail: VBoxContainer, status: Label) -> void:
	var banning := str(msg.get("type", "")) == "admin_ban"
	var label := "Бан поставлен" if banning else "Бан снят"
	Net.request(msg, _after_action.bind(detail, status, label))


static func _after_action(reply: Dictionary, detail: VBoxContainer, status: Label,
		done: String) -> void:
	if reply.get("type") != "ok":
		status.text = str(reply.get("message", "Не получилось."))
		return
	var p: Dictionary = reply.get("player", {})
	if p.is_empty():
		status.text = done
		return
	_show_player(p, detail, status)
	status.text = done


static func _ban_text(p: Dictionary) -> String:
	var ban: Variant = p.get("ban")
	if not (ban is Dictionary):
		return "нет"
	var until := int((ban as Dictionary).get("until", 0))
	if until == -1:
		return "навсегда"
	return "до %s (UTC)" % Time.get_datetime_string_from_unix_time(until)


static func _ban_tag(p: Dictionary) -> String:
	return "  [бан]" if p.get("ban") is Dictionary else ""


static func _clear(node: Node) -> void:
	for child in node.get_children():
		child.queue_free()


static func _text(parent: Node, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


static func _button(parent: Node, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 52)
	b.add_theme_font_size_override("font_size", 18)
	parent.add_child(b)
	return b
