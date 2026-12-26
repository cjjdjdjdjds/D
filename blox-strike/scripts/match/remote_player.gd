class_name RemotePlayer
extends Node3D
## Another player in the match: a team-coloured capsule with a name tag. The collider is a
## StaticBody3D with the player's uid in meta "uid", so the local shots can hit it.
## Position and yaw come from "state" events and are smoothed in _process.

const SMOOTH := 12.0
const TEAM_COLOURS := [Color(0.25, 0.5, 1.0), Color(1.0, 0.35, 0.25)]

var uid := ""
var _target := Vector3.ZERO
var _yaw := 0.0


func setup(p_uid: String, nick: String, team: int, pos: Vector3) -> void:
	uid = p_uid
	_target = pos
	global_position = pos
	var colour: Color = TEAM_COLOURS[clampi(team, 0, 1)]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = colour

	var mesh_node := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.35
	capsule.height = 1.8
	mesh_node.mesh = capsule
	mesh_node.material_override = mat
	mesh_node.position = Vector3(0, 0.9, 0)
	add_child(mesh_node)

	var body := StaticBody3D.new()
	body.set_meta("uid", p_uid)
	var shape := CollisionShape3D.new()
	var col := CapsuleShape3D.new()
	col.radius = 0.35
	col.height = 1.8
	shape.shape = col
	shape.position = Vector3(0, 0.9, 0)
	body.add_child(shape)
	add_child(body)

	var tag := Label3D.new()
	tag.text = nick
	tag.position = Vector3(0, 2.15, 0)
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.font_size = 36
	tag.pixel_size = 0.005
	tag.outline_size = 8
	add_child(tag)


func set_state(pos: Vector3, yaw: float) -> void:
	_target = pos
	_yaw = yaw


func _process(delta: float) -> void:
	var t := minf(1.0, delta * SMOOTH)
	global_position = global_position.lerp(_target, t)
	rotation.y = lerp_angle(rotation.y, _yaw, t)
