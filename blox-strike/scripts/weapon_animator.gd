class_name WeaponAnimator
extends Node3D
## Weapon viewmodel animator.
##
## Attach to a weapon root scene that contains:
##   Pivot (Node3D) -> Model (instance of the weapon .glb)
##   AnimationPlayer
##
## On _ready() this script builds keyframed clips in code:
##   "draw"    — raise the weapon from below (on equip)
##   "fire"    — AK: short recoil kick (on every shot)
##   "reload"  — AK: magazine out/in + bolt rack; knife: flip trick
##   "attack"  — AK: melee bash; knife: slash
##   "inspect" — slow turn to show the weapon
## If the .glb contains child nodes named "Magazine" / "Bolt", the reload
## clip animates them too. Call play_reload() / play_attack() /
## play_inspect() from the player controller; is_busy() reports whether
## a clip is currently playing.

const BASE_POS_AK := Vector3(0.24, -0.20, -0.55)
const BASE_ROT_AK := Vector3(0.0, 0.12, 0.0)
const BASE_POS_KNIFE := Vector3(0.20, -0.18, -0.40)
# Knife blade points along -Z in the model; a positive X tilt raises the tip.
const BASE_ROT_KNIFE := Vector3(1.1, -0.15, 0.0)

## rifle and pistol use the firearm clips (reload, fire, attack); knife uses the blade clips.
@export_enum("rifle", "pistol", "knife") var kind := "rifle"
## Knife skins (M9): the blade spins once fast while it is drawn.
@export var spin_on_draw := false
var _player: AnimationPlayer
var _pivot: Node3D
var _magazine: Node3D
var _bolt: Node3D
var _is_ak: bool = false
var _base_pos: Vector3
var _base_rot: Vector3


func _ready() -> void:
	_pivot = $Pivot as Node3D
	_player = $AnimationPlayer as AnimationPlayer
	_magazine = find_child("Magazine", true, false) as Node3D
	_bolt = find_child("Bolt", true, false) as Node3D
	_is_ak = kind != "knife"
	if _is_ak:
		_base_pos = BASE_POS_AK
		_base_rot = BASE_ROT_AK
	else:
		_base_pos = BASE_POS_KNIFE
		_base_rot = BASE_ROT_KNIFE
	_pivot.position = _base_pos
	_pivot.rotation = _base_rot
	_build_animations()


## The node the animations move. The arms are a child of it, so they follow the weapon.
func pivot() -> Node3D:
	return _pivot


## The pose the weapon rests in (before any animation). The arms are placed relative to it.
func rest_transform() -> Transform3D:
	return Transform3D(Basis.from_euler(_base_rot), _base_pos)


func is_busy() -> bool:
	return _player.is_playing()


func play_reload() -> void:
	if _is_ak:
		_player.play("reload")
	else:
		_player.play("flip")  # a knife has no magazine — flip it instead


func play_attack() -> void:
	_player.play("attack")


func play_inspect() -> void:
	_player.play("inspect")


func play_draw() -> void:
	_player.play("draw")


func play_fire() -> void:
	if _is_ak:
		_player.play("fire")


# --- animation building -------------------------------------------------

func _build_animations() -> void:
	_build_draw()
	if _is_ak:
		_build_reload()
		_build_fire_ak()
		_build_attack_ak()
		_build_inspect_ak()
	else:
		_build_flip()
		_build_attack_knife()
		_build_inspect_knife()


# Position and rotation use VALUE tracks with Vector3 keys, which is what
# Node3D.position and Node3D.rotation (Euler angles) expect.
func _vec_track(anim: Animation, node: Node3D, prop: String) -> int:
	var t := anim.add_track(Animation.TYPE_VALUE)
	anim.track_set_path(t, NodePath(str(get_path_to(node)) + ":" + prop))
	anim.track_set_interpolation_type(t, Animation.INTERPOLATION_CUBIC)
	return t


func _pos_track(anim: Animation, node: Node3D) -> int:
	return _vec_track(anim, node, "position")


func _rot_track(anim: Animation, node: Node3D) -> int:
	return _vec_track(anim, node, "rotation")


func _key(anim: Animation, track: int, time: float, value: Variant) -> void:
	anim.track_insert_key(track, time, value)
	var idx := anim.track_get_key_count(track) - 1
	anim.track_set_key_transition(track, idx, 1.0)


func _new_anim(length: float) -> Animation:
	var anim := Animation.new()
	anim.length = length
	return anim


func _register(anim: Animation, clip_name: String) -> void:
	if not _player.has_animation_library(""):
		_player.add_animation_library("", AnimationLibrary.new())
	_player.get_animation_library("").add_animation(clip_name, anim)


func _build_draw() -> void:
	# Start low and turned away, then raise the weapon into the view.
	var anim := _new_anim(0.5)
	var p_pos := _pos_track(anim, _pivot)
	var p_rot := _rot_track(anim, _pivot)
	var low_pos := _base_pos + Vector3(0.0, -0.45, 0.1)
	var low_rot := _base_rot + Vector3(-1.2, 0.0, 0.0)
	_key(anim, p_pos, 0.0, low_pos)
	_key(anim, p_pos, 0.5, _base_pos)
	_key(anim, p_rot, 0.0, low_rot)
	if spin_on_draw:
		# one full turn around the blade (-Z) in 0.25 s, then it settles
		var spun := _base_rot + Vector3(0.0, 0.0, TAU)
		_key(anim, p_rot, 0.25, spun)
		_key(anim, p_rot, 0.5, spun)
		_key(anim, p_pos, 0.25, _base_pos)
	else:
		_key(anim, p_rot, 0.5, _base_rot)
	_register(anim, "draw")


func _build_fire_ak() -> void:
	# Recoil: the muzzle kicks up and back, then settles.
	var anim := _new_anim(0.12)
	var p_pos := _pos_track(anim, _pivot)
	var p_rot := _rot_track(anim, _pivot)
	_key(anim, p_pos, 0.0, _base_pos)
	_key(anim, p_pos, 0.03, _base_pos + Vector3(0.0, 0.01, 0.05))
	_key(anim, p_pos, 0.12, _base_pos)
	_key(anim, p_rot, 0.0, _base_rot)
	_key(anim, p_rot, 0.03, _base_rot + Vector3(-0.08, 0.0, 0.0))
	_key(anim, p_rot, 0.12, _base_rot)
	_register(anim, "fire")


func _build_reload() -> void:
	var anim := _new_anim(2.4)
	var p_pos := _pos_track(anim, _pivot)
	var p_rot := _rot_track(anim, _pivot)
	# Tilt the gun down-right while the magazine swap happens.
	_key(anim, p_pos, 0.0, _base_pos)
	_key(anim, p_pos, 0.35, _base_pos + Vector3(0.02, -0.06, 0.05))
	_key(anim, p_pos, 1.70, _base_pos + Vector3(0.02, -0.06, 0.05))
	_key(anim, p_pos, 2.10, _base_pos)
	_key(anim, p_pos, 2.40, _base_pos)
	_key(anim, p_rot, 0.0, _base_rot)
	_key(anim, p_rot, 0.35, _base_rot + Vector3(-0.35, 0.15, 0.55))
	_key(anim, p_rot, 1.70, _base_rot + Vector3(-0.35, 0.15, 0.55))
	_key(anim, p_rot, 2.10, _base_rot)
	_key(anim, p_rot, 2.40, _base_rot)
	# Magazine: pull the old one out, seat the new one.
	if _magazine != null:
		var m_pos := _pos_track(anim, _magazine)
		var m0 := _magazine.position
		_key(anim, m_pos, 0.0, m0)
		_key(anim, m_pos, 0.55, m0)
		_key(anim, m_pos, 0.85, m0 + Vector3(0.0, -0.14, 0.02))
		_key(anim, m_pos, 1.25, m0 + Vector3(0.0, -0.14, 0.02))
		_key(anim, m_pos, 1.55, m0)
		_key(anim, m_pos, 2.40, m0)
	# Bolt: rack it back, let it slam forward.
	if _bolt != null:
		var b_pos := _pos_track(anim, _bolt)
		var b0 := _bolt.position
		_key(anim, b_pos, 0.0, b0)
		_key(anim, b_pos, 1.60, b0)
		_key(anim, b_pos, 1.85, b0 + Vector3(0.0, 0.0, 0.07))
		_key(anim, b_pos, 2.05, b0)
		_key(anim, b_pos, 2.40, b0)
	_register(anim, "reload")


func _build_attack_ak() -> void:
	# Melee bash: quick thrust forward.
	var anim := _new_anim(0.45)
	var p_pos := _pos_track(anim, _pivot)
	var p_rot := _rot_track(anim, _pivot)
	_key(anim, p_pos, 0.0, _base_pos)
	_key(anim, p_pos, 0.12, _base_pos + Vector3(0.0, 0.02, -0.28))
	_key(anim, p_pos, 0.28, _base_pos + Vector3(0.0, 0.0, -0.05))
	_key(anim, p_pos, 0.45, _base_pos)
	_key(anim, p_rot, 0.0, _base_rot)
	_key(anim, p_rot, 0.12, _base_rot + Vector3(-0.25, 0.0, 0.0))
	_key(anim, p_rot, 0.45, _base_rot)
	_register(anim, "attack")


func _build_inspect_ak() -> void:
	# Slow turn to show the left side of the rifle.
	var anim := _new_anim(3.2)
	var p_pos := _pos_track(anim, _pivot)
	var p_rot := _rot_track(anim, _pivot)
	_key(anim, p_pos, 0.0, _base_pos)
	_key(anim, p_pos, 0.5, _base_pos + Vector3(-0.08, 0.02, 0.02))
	_key(anim, p_pos, 2.5, _base_pos + Vector3(-0.08, 0.02, 0.02))
	_key(anim, p_pos, 3.2, _base_pos)
	_key(anim, p_rot, 0.0, _base_rot)
	_key(anim, p_rot, 0.5, _base_rot + Vector3(0.15, -1.1, 0.35))
	_key(anim, p_rot, 2.5, _base_rot + Vector3(0.15, -1.1, 0.35))
	_key(anim, p_rot, 3.2, _base_rot)
	_register(anim, "inspect")


func _build_flip() -> void:
	# Knife "reload": toss it up and spin it 360 degrees.
	var anim := _new_anim(1.1)
	var p_pos := _pos_track(anim, _pivot)
	var p_rot := _rot_track(anim, _pivot)
	_key(anim, p_pos, 0.0, _base_pos)
	_key(anim, p_pos, 0.2, _base_pos + Vector3(0.0, 0.08, 0.0))
	_key(anim, p_pos, 0.8, _base_pos + Vector3(0.0, 0.08, 0.0))
	_key(anim, p_pos, 1.1, _base_pos)
	_key(anim, p_rot, 0.0, _base_rot)
	_key(anim, p_rot, 0.2, _base_rot + Vector3(0.35, 0.0, 0.0))
	_key(anim, p_rot, 0.8, _base_rot + Vector3(TAU + 0.35, 0.0, 0.0))
	_key(anim, p_rot, 1.1, _base_rot + Vector3(TAU, 0.0, 0.0))
	_register(anim, "flip")


func _build_attack_knife() -> void:
	# Slash: wind up right, cut across to the left.
	var anim := _new_anim(0.5)
	var p_pos := _pos_track(anim, _pivot)
	var p_rot := _rot_track(anim, _pivot)
	_key(anim, p_pos, 0.0, _base_pos)
	_key(anim, p_pos, 0.15, _base_pos + Vector3(0.06, 0.03, -0.05))
	_key(anim, p_pos, 0.30, _base_pos + Vector3(-0.12, -0.02, -0.12))
	_key(anim, p_pos, 0.50, _base_pos)
	_key(anim, p_rot, 0.0, _base_rot)
	_key(anim, p_rot, 0.15, _base_rot + Vector3(0.2, 0.7, 0.3))
	_key(anim, p_rot, 0.30, _base_rot + Vector3(-0.3, -1.3, -0.4))
	_key(anim, p_rot, 0.50, _base_rot)
	_register(anim, "attack")


func _build_inspect_knife() -> void:
	# Turn the blade to show the edge.
	var anim := _new_anim(2.8)
	var p_pos := _pos_track(anim, _pivot)
	var p_rot := _rot_track(anim, _pivot)
	_key(anim, p_pos, 0.0, _base_pos)
	_key(anim, p_pos, 0.45, _base_pos + Vector3(-0.04, 0.03, 0.0))
	_key(anim, p_pos, 2.2, _base_pos + Vector3(-0.04, 0.03, 0.0))
	_key(anim, p_pos, 2.8, _base_pos)
	_key(anim, p_rot, 0.0, _base_rot)
	_key(anim, p_rot, 0.45, _base_rot + Vector3(0.1, 1.3, -0.6))
	_key(anim, p_rot, 2.2, _base_rot + Vector3(0.1, 1.3, -0.6))
	_key(anim, p_rot, 2.8, _base_rot)
	_register(anim, "inspect")
