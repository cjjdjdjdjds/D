class_name Session
extends RefCounted
## Data of the online match that is about to start or is running. Filled from the
## "match_start" event; cleared when the match screen is left.

static var info: Dictionary = {}


static func in_match() -> bool:
	return not info.is_empty()


static func spawn_point() -> Vector3:
	var s: Array = info.get("spawn", [0.0, 1.0, 0.0])
	return Vector3(float(s[0]), float(s[1]), float(s[2]))


static func clear() -> void:
	info = {}
