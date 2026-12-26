extends SceneTree
## Headless check: loads the test range, lists the weapon animations and
## plays them, printing what the engine actually does. Used by CI only.

var _frames := 0
var _root: Node


func _say(msg: String) -> void:
	print("ANIMCHECK " + msg)


func _report(tag: String) -> void:
	for wname in ["AK47", "Knife"]:
		var w := _root.find_child(wname, true, false) as Node3D
		if w == null:
			_say("%s %s: NOT FOUND" % [tag, wname])
			continue
		var ap := w.get_node("AnimationPlayer") as AnimationPlayer
		var pivot := w.get_node("Pivot") as Node3D
		_say("%s %s visible=%s anims=%s root=%s playing=%s current=%s" % [
			tag, wname, str(w.visible), str(ap.get_animation_list()), str(ap.root_node),
			str(ap.is_playing()), ap.current_animation])
		_say("%s %s pivot pos=%s rot=%s" % [tag, wname, str(pivot.position), str(pivot.rotation)])


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 1:
		var scene := load("res://scenes/test_range.tscn") as PackedScene
		_root = scene.instantiate()
		get_root().add_child(_root)
	elif _frames == 5:
		_report("start")
		var knife := _root.find_child("Knife", true, false) as Node3D
		var ak := _root.find_child("AK47", true, false) as Node3D
		if ak:
			(ak.get_node("AnimationPlayer") as AnimationPlayer).play("fire")
		if knife:
			(knife.get_node("AnimationPlayer") as AnimationPlayer).play("attack")
	elif _frames == 20:
		_report("after-play")
		quit(0)
	return false
