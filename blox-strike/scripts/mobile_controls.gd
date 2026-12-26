class_name MobileControls
extends Control
## On-screen touch controls for phones and tablets. Designed for landscape.
##
## Left side: floating joystick (movement): touch the lower-left area and drag.
## Right side: drag anywhere that is not a button to look around.
## Bottom-right: buttons for attack, jump, reload, inspect and weapon switch.
## Portrait: the game asks the player to rotate the phone and ignores touches.
## Multi-touch is tracked per finger, so you can move and look at the same time.

signal attack_pressed
signal reload_pressed
signal inspect_pressed
signal switch_pressed
signal melee_pressed

const LOOK_SENS := 0.006
const REF_HEIGHT := 480.0
const UI_SCALE_MIN := 0.8
const UI_SCALE_MAX := 1.2
const JOY_BASE_RADIUS := 80.0
const JOY_ZONE_MAX_X := 0.5
const JOY_ZONE_MIN_Y := 0.3
## Joystick hint position: offset from the bottom-left corner (unscaled).
const JOY_HINT_OFFSET := Vector2(130, 120)

## id, label, offset from bottom-right corner (unscaled), radius (unscaled), colour.
const BUTTONS := [
	{
		"id": "attack", "label": "ОГОНЬ", "pos": Vector2(-100, -100), "r": 56.0,
		"color": Color(0.85, 0.3, 0.25),
	},
	{
		"id": "jump", "label": "ПРЫЖОК", "pos": Vector2(-100, -205), "r": 40.0,
		"color": Color(0.3, 0.6, 0.9),
	},
	{
		"id": "reload", "label": "R", "pos": Vector2(-215, -100), "r": 40.0,
		"color": Color(0.9, 0.7, 0.2),
	},
	{
		"id": "inspect", "label": "F", "pos": Vector2(-215, -205), "r": 40.0,
		"color": Color(0.5, 0.8, 0.4),
	},
	{
		"id": "switch", "label": "1/2", "pos": Vector2(-320, -100), "r": 34.0,
		"color": Color(0.6, 0.6, 0.65),
	},
	{
		"id": "melee", "label": "УДАР", "pos": Vector2(-320, -205), "r": 34.0,
		"color": Color(0.7, 0.5, 0.3),
	},
]

## Read by the player every frame.
var move_vector := Vector2.ZERO
var jump_held := false
## True while the fire button is held (AK fires automatically while held).
var attack_held := false

var _look_delta := Vector2.ZERO
var _joy_touch := -1
var _look_touch := -1
var _joy_origin := Vector2.ZERO
var _knob := Vector2.ZERO
var _button_touches: Dictionary = {}  # touch index -> button id
var _touch_count := 0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process_input(true)
	get_viewport().size_changed.connect(_reset_touches)


## Returns the accumulated look drag since the last call (in pixels).
func consume_look_delta() -> Vector2:
	var d := _look_delta
	_look_delta = Vector2.ZERO
	return d


func _view() -> Vector2:
	return get_viewport_rect().size


func _ui_scale() -> float:
	return clampf(_view().y / REF_HEIGHT, UI_SCALE_MIN, UI_SCALE_MAX)


func _joy_radius() -> float:
	return JOY_BASE_RADIUS * _ui_scale()


func _is_portrait() -> bool:
	return _view().y > _view().x


func _button_at(p: Vector2) -> String:
	var k := _ui_scale()
	for b in BUTTONS:
		var c: Vector2 = _view() + (b["pos"] as Vector2) * k
		if p.distance_to(c) <= (b["r"] as float) * k:
			return b["id"] as String
	return ""


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed and not t.canceled:
			_touch_count += 1
			_on_press(t.index, t.position)
		else:
			# Lifted or cancelled (e.g. the browser took the gesture): both end the touch.
			_touch_count = maxi(_touch_count - 1, 0)
			_on_release(t.index)
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index == _joy_touch:
			_update_stick(d.position)
		elif d.index == _look_touch:
			_look_delta += d.relative
	queue_redraw()


func _update_stick(pos: Vector2) -> void:
	var r := _joy_radius()
	_knob = (pos - _joy_origin).limit_length(r)
	move_vector = _knob / r


func _on_press(index: int, pos: Vector2) -> void:
	var btn := _button_at(pos)
	if btn != "":
		_button_touches[index] = btn
		match btn:
			"attack":
				attack_held = true
				attack_pressed.emit()
			"melee":
				melee_pressed.emit()
			"reload":
				reload_pressed.emit()
			"inspect":
				inspect_pressed.emit()
			"switch":
				switch_pressed.emit()
			"jump":
				jump_held = true
		return
	# Floating stick: it appears under the finger, anywhere in the lower-left zone.
	if _joy_touch == -1 and pos.x < _view().x * JOY_ZONE_MAX_X and pos.y > _view().y * JOY_ZONE_MIN_Y:
		_joy_touch = index
		_joy_origin = pos
		_knob = Vector2.ZERO
		move_vector = Vector2.ZERO
		return
	# Look only starts on the right half, so a stray left-side touch never turns the view.
	if _look_touch == -1 and pos.x >= _view().x * 0.5:
		_look_touch = index


func _on_release(index: int) -> void:
	if _button_touches.has(index):
		if _button_touches[index] == "jump":
			jump_held = false
		elif _button_touches[index] == "attack":
			attack_held = false
		_button_touches.erase(index)
	if index == _joy_touch:
		_joy_touch = -1
		_knob = Vector2.ZERO
		move_vector = Vector2.ZERO
	if index == _look_touch:
		_look_touch = -1


## Drops every active touch (focus lost, orientation changed).
func _reset_touches() -> void:
	_joy_touch = -1
	_look_touch = -1
	_knob = Vector2.ZERO
	move_vector = Vector2.ZERO
	_button_touches.clear()
	_touch_count = 0
	jump_held = false
	attack_held = false
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_reset_touches()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var s := _view()
	var k := _ui_scale()
	var r_joy := _joy_radius()
	# Diagnostics line: shows the live screen size and active touches.
	draw_string(font, Vector2(16, 26),
			"Мобильное управление · %dx%d · касаний: %d · джойстик: %s" % [
				int(s.x), int(s.y), _touch_count, "да" if _joy_touch != -1 else "нет"],
			HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.7))
	if _is_portrait():
		draw_string(font, Vector2(0, 52), "Поверните телефон горизонтально",
				HORIZONTAL_ALIGNMENT_CENTER, s.x, 16, Color(1, 0.85, 0.4, 0.95))

	# Joystick: a faint hint ring where to touch, and the live stick while held.
	if _joy_touch == -1:
		var hint := Vector2(JOY_HINT_OFFSET.x * k, s.y - JOY_HINT_OFFSET.y * k)
		draw_arc(hint, r_joy, 0.0, TAU, 48, Color(1, 1, 1, 0.25), 2.0)
		draw_string(font, hint + Vector2(-r_joy, r_joy + 20), "ДВИЖЕНИЕ",
				HORIZONTAL_ALIGNMENT_CENTER, r_joy * 2.0, 13, Color(1, 1, 1, 0.5))
	else:
		draw_circle(_joy_origin, r_joy, Color(1, 1, 1, 0.12))
		draw_arc(_joy_origin, r_joy, 0.0, TAU, 48, Color(1, 1, 1, 0.35), 3.0)
		draw_circle(_joy_origin + _knob, r_joy * 0.45, Color(1, 1, 1, 0.35))

	# Buttons.
	for b in BUTTONS:
		var c: Vector2 = s + (b["pos"] as Vector2) * k
		var r: float = (b["r"] as float) * k
		var col: Color = b["color"]
		var pressed: bool = _button_touches.values().has(b["id"])
		draw_circle(c, r, Color(col.r, col.g, col.b, 0.7 if pressed else 0.35))
		draw_arc(c, r, 0.0, TAU, 40, Color(1, 1, 1, 0.5), 2.0)
		draw_string(font, c + Vector2(-r, 6), b["label"] as String,
				HORIZONTAL_ALIGNMENT_CENTER, r * 2.0, 15, Color(1, 1, 1, 0.9))
