extends Node
## Autoload "TouchBridge": makes taps and drags on a phone act as mouse clicks for the UI.
##
## Buttons, text fields and sliders then react to taps the same way on every device.
## Godot also emulates a mouse click from each touch; those copies are dropped so every tap
## happens once. Clicks sent by this bridge are marked with meta TAG and are not handled again.

const TAG := "ka_touch_bridge"
## Mouse events that arrive this soon after a touch are copies of that touch
const COPY_WINDOW_MS := 150

var _last_touch_ms := -COPY_WINDOW_MS * 10


func _input(event: InputEvent) -> void:
	if event.has_meta(TAG):
		return  # our own click, coming back through the input queue
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		_last_touch_ms = Time.get_ticks_msec()
		_send(_click(t.position, t.pressed))
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		_last_touch_ms = Time.get_ticks_msec()
		_send(_drag(d.position, d.relative))
	elif event is InputEventMouseButton or event is InputEventMouseMotion:
		if Time.get_ticks_msec() - _last_touch_ms < COPY_WINDOW_MS:
			get_viewport().set_input_as_handled()  # emulated copy of a touch: already sent


func _send(ev: InputEvent) -> void:
	ev.set_meta(TAG, true)
	Input.parse_input_event(ev)


func _click(pos: Vector2, pressed: bool) -> InputEventMouseButton:
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = pressed
	mb.position = pos
	mb.global_position = pos
	mb.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	return mb


func _drag(pos: Vector2, rel: Vector2) -> InputEventMouseMotion:
	var mm := InputEventMouseMotion.new()
	mm.position = pos
	mm.global_position = pos
	mm.relative = rel
	mm.button_mask = MOUSE_BUTTON_MASK_LEFT
	return mm
