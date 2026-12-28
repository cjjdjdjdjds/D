class_name BuyMenu
extends Control
## Purchase panel shown after the player's death, until the respawn (3 seconds).
## Guns cost the shop price, paid from the server gold. A gun bought here is used for this
## life only, from the team's spawn point (see server/match.py).

const WINDOW := 3.0

var _left := 0.0
var _timer: Label
var _gold: Label
var _status: Label
var _rows: Dictionary = {}  # gun id -> Button


func _ready() -> void:
	# A Control under a CanvasLayer does not get the screen size on its own
	_fit_to_window()
	get_viewport().size_changed.connect(_fit_to_window)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.0, 0.0, 0.45)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(360, 0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	_timer = _label(box, "", 22)
	_gold = _label(box, "", 18)
	_gold.add_theme_color_override("font_color", Color(1.0, 0.82, 0.3))
	for item in Catalog.priced_guns():
		var b := Button.new()
		b.custom_minimum_size = Vector2(0, 48)
		b.add_theme_font_size_override("font_size", 18)
		b.pressed.connect(_on_buy.bind(str(item["id"])))
		box.add_child(b)
		_rows[str(item["id"])] = b
	_status = _label(box, "", 15)


func open() -> void:
	_left = WINDOW
	_status.text = ""
	visible = true
	_refresh()


func close() -> void:
	visible = false


func _process(delta: float) -> void:
	if not visible:
		return
	_left = maxf(_left - delta, 0.0)
	_timer.text = "Покупка до возрождения: %.1f с" % _left
	if _left <= 0.0:
		visible = false
	_refresh()


func _refresh() -> void:
	var gold := int(SaveData.get_value("gold", 0))
	var owned: Array = SaveData.get_value("owned", [])
	for item in Catalog.priced_guns():
		var id := str(item["id"])
		var price := int(item["price"])
		var b: Button = _rows[id]
		b.text = "%s — %d%s" % [item["name"], price, "  (есть)" if owned.has(id) else ""]
		b.disabled = _left <= 0.0 or owned.has(id) or gold < price
	_gold.text = "Голда: %d" % gold


func _on_buy(id: String) -> void:
	if _left <= 0.0:
		return
	_status.text = "Покупаем…"
	Net.combat_buy(id, _on_reply)


func _on_reply(reply: Dictionary) -> void:
	if reply.get("type") == "ok":
		var gun_name := str(Catalog.get_item(str(reply.get("item", ""))).get("name", ""))
		_status.text = "Куплено: %s" % gun_name
	else:
		_status.text = str(reply.get("message", "Не получилось купить."))
	_refresh()


func _label(parent: Node, text: String, font_px: int) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", font_px)
	parent.add_child(l)
	return l


func _fit_to_window() -> void:
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	size = get_viewport_rect().size
