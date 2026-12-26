class_name TouchUI
extends Node
## Touch support for menu screens. The project turns touch-to-mouse emulation off so the
## game controls can read raw touches, which means Buttons and LineEdits never get a tap.
## This node sends a tap to the Button or LineEdit under the finger.

var _root: Control


static func attach(root: Control) -> void:
	var t := TouchUI.new()
	t._root = root
	root.add_child(t)


func _input(event: InputEvent) -> void:
	if not (event is InputEventScreenTouch):
		return
	var touch := event as InputEventScreenTouch
	if not touch.pressed or not is_instance_valid(_root) or not _root.is_visible_in_tree():
		return
	var target := _find(_root, touch.position)
	if target == null:
		return
	get_viewport().set_input_as_handled()
	if target is LineEdit:
		var edit := target as LineEdit
		edit.grab_focus()
		DisplayServer.virtual_keyboard_show(edit.text)
	else:
		target.emit_signal("pressed")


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
