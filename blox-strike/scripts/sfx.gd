class_name Sfx
extends RefCounted
## One-shot sound effects (CC0 clips, see sounds/CREDITS.md). Volume comes from Settings.

# Preloaded: the clips are part of the export, and a missing one fails the build, not the sound.
const GUNSHOTS := [
	preload("res://sounds/weapons/gunshot_1.mp3"),
	preload("res://sounds/weapons/gunshot_2.mp3"),
	preload("res://sounds/weapons/gunshot_3.mp3"),
	preload("res://sounds/weapons/gunshot_4.mp3"),
]
const RELOADS := [
	preload("res://sounds/weapons/reload_1.mp3"),
	preload("res://sounds/weapons/reload_2.mp3"),
	preload("res://sounds/weapons/reload_3.mp3"),
	preload("res://sounds/weapons/reload_4.mp3"),
]
const HITS := [
	preload("res://sounds/hits/metal_hit_000.mp3"),
	preload("res://sounds/hits/metal_hit_001.mp3"),
]
const STEPS := [
	preload("res://sounds/footsteps/concrete_000.mp3"),
	preload("res://sounds/footsteps/concrete_001.mp3"),
]


static func gunshot() -> void:
	_play_random(GUNSHOTS, 0.06)


static func reload() -> void:
	_play_random(RELOADS, 0.0)


static func hit() -> void:
	_play_random(HITS, 0.04)


static func step() -> void:
	_play_random(STEPS, 0.08)


static func _play_random(streams: Array, pitch_spread: float) -> void:
	var stream := streams[randi() % streams.size()] as AudioStream
	if stream == null:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return
	var player := AudioStreamPlayer.new()
	player.stream = stream
	player.volume_db = _volume_db()
	player.pitch_scale = 1.0 + randf_range(-pitch_spread, pitch_spread)
	tree.root.add_child(player)
	player.finished.connect(player.queue_free)
	player.play()


static func _volume_db() -> float:
	var settings: Dictionary = SaveData.get_value("settings", {})
	var volume := clampf(float(settings.get("volume", 0.8)), 0.0, 1.0)
	return linear_to_db(maxf(volume, 0.001))
