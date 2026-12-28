class_name BuyMenu
extends Control
## Purchase panel in a match. It opens by itself when the player dies and the B key toggles it
## while the window lasts (3 seconds, until the respawn). Guns cost the match money (kills pay it),
## and a gun bought here is used for this life only, from the team's spawn point (server/match.py).

const WINDOW := 3.0
const MONEY_COLOR := Color(0.55, 1.0, 0.55)

var _left := 0.0
var _money := 0
var _timer: Label
var _money_label: Label
var _status: Label
var _rows: Dictionary = {}  # gun id -> Button


func _ready() -> void:
	# A Control under a CanvasLayer does not get the screen size on its own
	_fit_to_window()
	get_viewport().size_changed.connect(_fit_to_window)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.0, 0.0, 0.5)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(400, 0)
	var frame := StyleBoxFlat.new()
	frame.bg_color = Color(0.07, 0.08, 0.1, 0.94)
	frame.set_border_width_all(2)
	frame.border_color = Color(1, 1, 1, 0.85)
	frame.set_corner_radius_all(14)
	frame.content_margin_left = 22
	frame.content_margin_right = 22
	frame.content_margin_top = 18
	frame.content_margin_bottom = 18
	panel.add_theme_stylebox_override("panel", frame)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)

	_timer = _label(box, "", 20, Color(0.8, 0.8, 0.85))
	_money_label = _label(box, "", 30, MONEY_COLOR)
	for item in Catalog.priced_guns():
		var b := Button.new()
		b.custom_minimum_size = Vector2(0, 52)
		b.add_theme_font_size_override("font_size", 20)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(_on_buy.bind(str(item["id"])))
		box.add_child(b)
		_rows[str(item["id"])] = b
	_status = _label(box, "", 16, Color(0.9, 0.9, 0.9))
	_status.custom_minimum_size = Vector2(0, 24)


## Opens the window after a death (the timer starts again).
func open() -> void:
	_left = WINDOW
	_status.text = ""
	visible = true
	_refresh()


func close() -> void:
	_left = 0.0
	visible = false


## B key: shows or hides the panel while the window lasts.
func toggle() -> void:
	if _left <= 0.0:
		return
	visible = not visible
	if visible:
		_refresh()


func is_window_open() -> bool:
	return _left > 0.0


func set_money(value: int) -> void:
	_money = value
	_refresh()


func _process(delta: float) -> void:
	if _left > 0.0:
		_left = maxf(_left - delta, 0.0)
		if _left <= 0.0:
			visible = false
	if visible:
		_timer.text = "Покупка до возрождения: %.1f с" % _left
		_refresh()


func _refresh() -> void:
	_money_label.text = "$ %d" % _money
	for item in Catalog.priced_guns():
		var id := str(item["id"])
		var price := int(item["price"])
		var b: Button = _rows[id]
		b.text = "%s\t\t$%d" % [item["name"], price]
		b.disabled = _left <= 0.0 or _money < price


func _on_buy(id: String) -> void:
	if _left <= 0.0:
		return
	_status.text = "Покупаем…"
	Net.combat_buy(id, _on_reply)


func _on_reply(reply: Dictionary) -> void:
	if reply.get("type") == "ok":
		var gun_name := str(Catalog.get_item(str(reply.get("item", ""))).get("name", ""))
		_status.text = "Куплено: %s" % gun_name
		set_money(int(reply.get("money", _money)))
	else:
		_status.text = str(reply.get("message", "Не получилось купить."))
		_refresh()


func _label(parent: Node, text: String, font_px: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", font_px)
	l.add_theme_color_override("font_color", color)
	parent.add_child(l)
	return l


func _fit_to_window() -> void:
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	size = get_viewport_rect().size
