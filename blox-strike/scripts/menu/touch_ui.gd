class_name TouchUI
extends Node
## Temporary on-screen log (used to find why taps and the keyboard fail on phones).
## Shows the last taps and the last screen steps. It does not handle input.

static var _label: Label
static var _lines: Array[String] = []


static func attach(_root: Control) -> void:
	_ensure()


static func log(text: String) -> void:
	_ensure()
	_lines.append(text)
	while _lines.size() > 5:
		_lines.pop_front()
	_label.text = "\n".join(_lines)


static func _ensure() -> void:
	if is_instance_valid(_label):
		return
	var layer := CanvasLayer.new()
	layer.layer = 100
	_label = Label.new()
	_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_label.offset_top = -130.0
	_label.offset_bottom = -4.0
	_label.offset_left = 8.0
	_label.offset_right = -8.0
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_color_override("font_color", Color(1, 1, 0.4))
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_label)
	layer.add_child(TouchUI.new())
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child.call_deferred(layer)
	log("журнал: готов, платформа %s" % OS.get_name())


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		var p := (event as InputEventScreenTouch).position
		TouchUI.log("касание (%d, %d)" % [p.x, p.y])
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		var p := (event as InputEventMouseButton).position
		TouchUI.log("клик (%d, %d)" % [p.x, p.y])
