class_name MobileControls
extends Control
## On-screen touch controls for phones and tablets.
##
## Left side: virtual joystick (movement).
## Right side: drag anywhere that is not a button to look around.
## Bottom-right: buttons for attack, jump, reload, inspect and weapon switch.
## Multi-touch is tracked per finger, so you can move and look at the same time.

signal attack_pressed
signal reload_pressed
signal inspect_pressed
signal switch_pressed

const LOOK_SENS := 0.006
const JOY_RADIUS := 95.0
const JOY_HINT_OFFSET := Vector2(150, 150)
const JOY_ZONE_MAX_X := 0.5
const JOY_ZONE_MIN_Y := 0.3

## name, offset from bottom-right corner, radius, colour
const BUTTONS := [
	{
		"id": "attack", "label": "ОГОНЬ", "pos": Vector2(-110, -110), "r": 60.0,
		"color": Color(0.85, 0.3, 0.25),
	},
	{
		"id": "jump", "label": "ПРЫЖОК", "pos": Vector2(-110, -235), "r": 44.0,
		"color": Color(0.3, 0.6, 0.9),
	},
	{
		"id": "reload", "label": "R", "pos": Vector2(-235, -110), "r": 44.0,
		"color": Color(0.9, 0.7, 0.2),
	},
	{
		"id": "inspect", "label": "F", "pos": Vector2(-235, -235), "r": 44.0,
		"color": Color(0.5, 0.8, 0.4),
	},
	{
		"id": "switch", "label": "1/2", "pos": Vector2(-350, -110), "r": 36.0,
		"color": Color(0.6, 0.6, 0.65),
	},
]

## Read by the player every frame.
var move_vector := Vector2.ZERO
var jump_held := false

var _look_delta := Vector2.ZERO
var _joy_touch := -1
var _look_touch := -1
var _button_touches: Dictionary = {}  # touch index -> button id
var _knob := Vector2.ZERO
var _joy_origin := Vector2.ZERO
var _touch_count := 0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process_input(true)


## Returns the accumulated look drag since the last call (in pixels).
func consume_look_delta() -> Vector2:
	var d := _look_delta
	_look_delta = Vector2.ZERO
	return d


func _button_at(p: Vector2) -> String:
	var s := size
	for b in BUTTONS:
		var c: Vector2 = s + (b["pos"] as Vector2)
		if p.distance_to(c) <= (b["r"] as float):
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
	_knob = (pos - _joy_origin).limit_length(JOY_RADIUS)
	move_vector = _knob / JOY_RADIUS


func _on_press(index: int, pos: Vector2) -> void:
	var btn := _button_at(pos)
	if btn != "":
		_button_touches[index] = btn
		match btn:
			"attack":
				attack_pressed.emit()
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
	if _joy_touch == -1 and pos.x < size.x * JOY_ZONE_MAX_X and pos.y > size.y * JOY_ZONE_MIN_Y:
		_joy_touch = index
		_joy_origin = pos
		_knob = Vector2.ZERO
		move_vector = Vector2.ZERO
		return
	if _look_touch == -1:
		_look_touch = index


func _on_release(index: int) -> void:
	if _button_touches.has(index):
		if _button_touches[index] == "jump":
			jump_held = false
		_button_touches.erase(index)
	if index == _joy_touch:
		_joy_touch = -1
		_knob = Vector2.ZERO
		move_vector = Vector2.ZERO
	if index == _look_touch:
		_look_touch = -1


func _notification(what: int) -> void:
	# Never keep movement or look stuck when the game loses focus.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_joy_touch = -1
		_look_touch = -1
		_knob = Vector2.ZERO
		move_vector = Vector2.ZERO
		_button_touches.clear()
		jump_held = false


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var s := size
	draw_string(font, Vector2(16, 28),
			"Мобильное управление · касаний: %d" % _touch_count,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.7))
	# Joystick: a faint hint ring where to touch, and the live stick while held.
	if _joy_touch == -1:
		var hint := Vector2(JOY_HINT_OFFSET.x, s.y - JOY_HINT_OFFSET.y)
		draw_arc(hint, JOY_RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.25), 2.0)
		draw_string(font, hint + Vector2(-JOY_RADIUS, JOY_RADIUS + 22), "ДВИЖЕНИЕ",
				HORIZONTAL_ALIGNMENT_CENTER, JOY_RADIUS * 2.0, 14, Color(1, 1, 1, 0.5))
	else:
		draw_circle(_joy_origin, JOY_RADIUS, Color(1, 1, 1, 0.12))
		draw_arc(_joy_origin, JOY_RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.35), 3.0)
		draw_circle(_joy_origin + _knob, 38.0, Color(1, 1, 1, 0.35))
	# Buttons.
	for b in BUTTONS:
		var c: Vector2 = s + (b["pos"] as Vector2)
		var r: float = b["r"]
		var col: Color = b["color"]
		var pressed: bool = _button_touches.values().has(b["id"])
		draw_circle(c, r, Color(col.r, col.g, col.b, 0.7 if pressed else 0.35))
		draw_arc(c, r, 0.0, TAU, 40, Color(1, 1, 1, 0.5), 2.0)
		draw_string(font, c + Vector2(-r, 6), b["label"] as String,
				HORIZONTAL_ALIGNMENT_CENTER, r * 2.0, 16, Color(1, 1, 1, 0.9))
