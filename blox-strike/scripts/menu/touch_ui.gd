class_name TouchUI
extends Node
## Temporary on-screen report of the last tap (used to find why taps fail on phones).
## It does not handle input: Buttons get taps through touch-to-mouse emulation.

var _debug: Label


static func attach(root: Control) -> void:
	var t := TouchUI.new()
	root.add_child(t)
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
	if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		var p := (event as InputEventScreenTouch).position
		_show("касание (%d, %d)" % [p.x, p.y])
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		var p := (event as InputEventMouseButton).position
		_show("клик (%d, %d)" % [p.x, p.y])


func _show(text: String) -> void:
	if is_instance_valid(_debug):
		_debug.text = "ввод: " + text
