class_name UiSetup
extends Node
## Global UI setup: buttons react on press, and a portrait phone shows a
## "rotate to landscape" screen instead of a cut-off layout.

static var _rotate: Control


static func install() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree.node_added.is_connected(_on_node_added):
		return
	tree.node_added.connect(_on_node_added)
	for n in tree.root.find_children("*", "BaseButton", true, false):
		(n as BaseButton).action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	var ui := UiSetup.new()
	var layer := CanvasLayer.new()
	layer.layer = 95
	_rotate = Control.new()
	_rotate.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rotate.mouse_filter = Control.MOUSE_FILTER_STOP
	_rotate.visible = false
	_rotate.draw.connect(ui._draw_rotate)
	layer.add_child(_rotate)
	layer.add_child(ui)
	tree.root.add_child.call_deferred(layer)


static func _on_node_added(n: Node) -> void:
	if n is BaseButton:
		(n as BaseButton).action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS


func _process(_delta: float) -> void:
	if not is_instance_valid(_rotate):
		return
	var size := _rotate.get_viewport_rect().size
	var portrait := size.y > size.x
	if _rotate.visible != portrait:
		_rotate.visible = portrait
	if portrait:
		_rotate.queue_redraw()


func _draw_rotate() -> void:
	_rotate.draw_rect(Rect2(Vector2.ZERO, _rotate.size), Color(0.05, 0.06, 0.08, 1.0))
	_rotate.draw_string(ThemeDB.fallback_font, Vector2(0, _rotate.size.y * 0.5),
			"Поверните телефон горизонтально", HORIZONTAL_ALIGNMENT_CENTER, _rotate.size.x, 22,
			Color(1, 1, 1, 0.95))
