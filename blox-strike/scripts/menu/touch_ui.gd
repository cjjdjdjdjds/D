class_name TouchUI
extends Node
## Temporary on-screen log (used to find why taps and the keyboard fail on phones).
## Shows the last taps and the last screen steps. It does not handle input.

static var _label: Label
static var _lines: Array[String] = []
static var _rotate: Control


static func attach(_root: Control) -> void:
	_ensure()


## Every Button fires on press (not on release): on phones the release is often lost,
## so a tap showed the pressed look but never triggered the action.
static func install() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree.node_added.is_connected(_on_node_added):
		return
	tree.node_added.connect(_on_node_added)
	for n in tree.root.find_children("*", "BaseButton", true, false):
		(n as BaseButton).action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS


static func _on_node_added(n: Node) -> void:
	if n is BaseButton:
		(n as BaseButton).action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS


static func log(text: String) -> void:
	_ensure()
	_lines.append(text)
	while _lines.size() > 4:
		_lines.pop_front()
	_label.text = "\n".join(_lines)


static func _ensure() -> void:
	if is_instance_valid(_label):
		return
	var layer := CanvasLayer.new()
	layer.layer = 100
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_TOP_WIDE)
	panel.offset_top = 0.0
	panel.offset_bottom = 84.0
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0, 0, 0, 0.8)
	panel.add_theme_stylebox_override("panel", bg)
	layer.add_child(panel)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 13)
	_label.add_theme_color_override("font_color", Color(1, 1, 0.4))
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(_label)
	var ui := TouchUI.new()
	layer.add_child(ui)
	_rotate = Control.new()
	_rotate.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rotate.mouse_filter = Control.MOUSE_FILTER_STOP
	_rotate.visible = false
	_rotate.draw.connect(ui._draw_rotate)
	var rot_layer := CanvasLayer.new()
	rot_layer.layer = 95
	rot_layer.add_child(_rotate)
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child.call_deferred(layer)
	tree.root.add_child.call_deferred(rot_layer)
	log("журнал v4")


func _process(_delta: float) -> void:
	if not is_instance_valid(_rotate):
		return
	var portrait := _rotate.get_viewport_rect().size.y > _rotate.get_viewport_rect().size.x
	if _rotate.visible != portrait:
		_rotate.visible = portrait
	if portrait:
		_rotate.queue_redraw()


func _draw_rotate() -> void:
	_rotate.draw_rect(Rect2(Vector2.ZERO, _rotate.size), Color(0.05, 0.06, 0.08, 1.0))
	_rotate.draw_string(ThemeDB.fallback_font, Vector2(0, _rotate.size.y * 0.5),
			"Поверните телефон горизонтально", HORIZONTAL_ALIGNMENT_CENTER, _rotate.size.x, 22,
			Color(1, 1, 1, 0.95))


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		var p := (event as InputEventScreenTouch).position
		TouchUI.log("касание (%d, %d)" % [p.x, p.y])
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		var p := (event as InputEventMouseButton).position
		TouchUI.log("клик (%d, %d)" % [p.x, p.y])
