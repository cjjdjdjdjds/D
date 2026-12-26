class_name TouchUI
extends Node
## Tap support for menu screens. The project turns touch-to-mouse emulation off so the
## game controls can read raw touches; on phones the browser may send the tap as a touch
## or only as a mouse click. This node accepts both and sends the tap to the Button or
## LineEdit under the finger. The event is marked handled, so Godot's GUI does not
## fire the same button a second time.

const MOUSE_AFTER_TOUCH_MS := 600

var _root: Control
var _last_touch_ms := -100000
var _debug: Label


static func attach(root: Control) -> void:
	var t := TouchUI.new()
	t._root = root
	root.add_child(t)
	# Temporary on-screen report of what input arrived (to find why taps fail on phones)
	var layer := CanvasLayer.new()
	layer.layer = 60
	t.add_child(layer)
	t._debug = Label.new()
	t._debug.text = "ввод: событий нет"
	t._debug.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	t._debug.offset_top = -40.0
	t._debug.offset_bottom = -8.0
	t._debug.offset_left = 8.0
	t._debug.offset_right = 600.0
	t._debug.add_theme_font_size_override("font_size", 16)
	t._debug.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(t._debug)


func _input(event: InputEvent) -> void:
	var pos := Vector2.ZERO
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if not touch.pressed:
			return
		_last_touch_ms = Time.get_ticks_msec()
		pos = touch.position
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
			return
		# Browsers send a mouse click after a touch; that one is already handled
		if Time.get_ticks_msec() - _last_touch_ms < MOUSE_AFTER_TOUCH_MS:
			get_viewport().set_input_as_handled()
			return
		pos = mb.position
	else:
		return
	var kind := "касание" if event is InputEventScreenTouch else "клик"
	if not is_instance_valid(_root) or not _root.is_visible_in_tree():
		_show_debug("%s %s: экран не виден" % [kind, pos])
		return
	var target := _find(_root, pos)
	if target == null:
		_show_debug("%s (%d, %d): кнопка не найдена" % [kind, pos.x, pos.y])
		return
	_show_debug("%s (%d, %d): нажато %s" % [kind, pos.x, pos.y, _label_of(target)])
	get_viewport().set_input_as_handled()
	if target is LineEdit:
		var edit := target as LineEdit
		edit.grab_focus()
		DisplayServer.virtual_keyboard_show(edit.text)
	else:
		target.emit_signal("pressed")


func _show_debug(text: String) -> void:
	if is_instance_valid(_debug):
		_debug.text = "ввод: " + text


func _label_of(c: Control) -> String:
	if c is Button:
		return "«%s»" % (c as Button).text
	if c is LineEdit:
		return "поле ввода"
	return c.get_class()


## The topmost enabled Button or LineEdit under the point (last in tree order wins).
func _find(node: Node, point: Vector2) -> Control:
	var found: Control = null
	for child in node.get_children():
		var inner := _find(child, point)
		if inner != null:
			found = inner
	if node is LineEdit or (node is BaseButton and not (node as BaseButton).disabled):
		var c := node as Control
		if c.is_visible_in_tree() and c.get_global_rect().has_point(point):
			found = c
	return found
