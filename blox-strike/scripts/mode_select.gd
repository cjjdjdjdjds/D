class_name ModeSelect
extends Control
## Start screen: the player picks "PC" (keyboard + mouse) or "Mobile" (touch).
##
## Buttons are hit-tested by hand, because touch-to-mouse emulation is off
## (see project.godot) and regular Buttons would not react to taps on phones.

signal mode_chosen(mobile: bool)

const BTN_MAX_WIDTH := 340.0
const BTN_HEIGHT := 120.0
const GAP := 24.0

var _recommend_mobile := false
var _done := false


func setup(recommend_mobile: bool) -> void:
	_recommend_mobile = recommend_mobile
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process_input(true)
	queue_redraw()


func _button_rects() -> Dictionary:
	var s := size
	var w := minf(BTN_MAX_WIDTH, s.x * 0.8)
	var top := s.y * 0.5 - BTN_HEIGHT - GAP * 0.5
	var pc := Rect2(Vector2(s.x * 0.5 - w * 0.5, top), Vector2(w, BTN_HEIGHT))
	var mob := Rect2(Vector2(s.x * 0.5 - w * 0.5, top + BTN_HEIGHT + GAP), Vector2(w, BTN_HEIGHT))
	return {"pc": pc, "mobile": mob}


func _input(event: InputEvent) -> void:
	if _done:
		return
	var pos := Vector2.INF
	if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		pos = (event as InputEventScreenTouch).position
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			pos = mb.position
	if pos == Vector2.INF:
		return
	get_viewport().set_input_as_handled()
	var rects := _button_rects()
	if (rects["pc"] as Rect2).has_point(pos):
		_choose(false)
	elif (rects["mobile"] as Rect2).has_point(pos):
		_choose(true)


func _choose(mobile: bool) -> void:
	_done = true
	mode_chosen.emit(mobile)
	queue_free()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var s := size
	draw_rect(Rect2(Vector2.ZERO, s), Color(0.05, 0.06, 0.08, 0.9))
	draw_string(font, Vector2(0, s.y * 0.5 - BTN_HEIGHT - 60), "BLOX STRIKE",
			HORIZONTAL_ALIGNMENT_CENTER, s.x, 44, Color(1, 1, 1, 0.95))
	draw_string(font, Vector2(0, s.y * 0.5 - BTN_HEIGHT - 20), "Выберите управление",
			HORIZONTAL_ALIGNMENT_CENTER, s.x, 20, Color(1, 1, 1, 0.6))
	var rects := _button_rects()
	_draw_button(font, rects["pc"], "ПК", "WASD · мышь", not _recommend_mobile)
	_draw_button(font, rects["mobile"], "Мобильное", "джойстик · кнопки на экране", _recommend_mobile)


func _draw_button(font: Font, r: Rect2, title: String, sub: String, recommended: bool) -> void:
	var fill := Color(0.22, 0.45, 0.7, 0.9) if recommended else Color(0.18, 0.2, 0.25, 0.95)
	draw_rect(r, fill)
	draw_rect(r, Color(1, 1, 1, 0.5), false, 2.0)
	draw_string(font, r.position + Vector2(0, r.size.y * 0.45), title,
			HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 30, Color(1, 1, 1, 1))
	draw_string(font, r.position + Vector2(0, r.size.y * 0.75), sub,
			HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 16, Color(1, 1, 1, 0.75))
	if recommended:
		draw_string(font, r.position + Vector2(0, -8), "рекомендуется для этого устройства",
				HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 14, Color(1, 1, 1, 0.6))
