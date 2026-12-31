class_name Arms
extends RefCounted
## First-person arms under the weapon. Their position is the base pose plus the offset the
## player sets in Settings ("arms": x, y, z in metres). The settings preview shows the same rig.

const BASE := Vector3.ZERO  # the settings offset moves the whole rig
const RANGE := 0.3  # the sliders go from -RANGE to +RANGE on each axis
const SKIN := Color(0.86, 0.68, 0.55)
const SLEEVE := Color(0.18, 0.2, 0.17)
# Long thin square bars, from the bottom screen corners towards the weapon (camera space, metres).
const SLEEVE_THICK := 0.07
const HAND_THICK := 0.06
const RIGHT_SLEEVE := [Vector3(0.62, -0.42, -0.05), Vector3(0.16, -0.25, -0.42)]
const RIGHT_HAND := [Vector3(0.52, -0.46, -0.02), Vector3(0.20, -0.26, -0.36)]
const LEFT_SLEEVE := [Vector3(-0.55, -0.44, -0.06), Vector3(0.02, -0.27, -0.55)]
const LEFT_HAND := [Vector3(-0.40, -0.42, -0.04), Vector3(-0.02, -0.26, -0.52)]


static func offset() -> Vector3:
	var a: Dictionary = SaveData.get_value("settings", {}).get("arms", {})
	return Vector3(float(a.get("x", 0.0)), float(a.get("y", 0.0)), float(a.get("z", 0.0)))


static func build() -> Node3D:
	var root := Node3D.new()
	root.name = "Arms"
	root.add_to_group("arms_rig")
	# position is set by the player every frame (see Player._update_arms)
	root.add_child(_bar(RIGHT_SLEEVE[0], RIGHT_SLEEVE[1], SLEEVE_THICK, SLEEVE))
	root.add_child(_bar(RIGHT_HAND[0], RIGHT_HAND[1], HAND_THICK, SKIN))
	root.add_child(_bar(LEFT_SLEEVE[0], LEFT_SLEEVE[1], SLEEVE_THICK, SLEEVE))
	root.add_child(_bar(LEFT_HAND[0], LEFT_HAND[1], HAND_THICK, SKIN))
	return root


## A preview of the arms in the settings: the same view as in the game, with the live offset.
static func preview(size: Vector2) -> SubViewportContainer:
	var holder := SubViewportContainer.new()
	holder.custom_minimum_size = size
	holder.stretch = true
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.size = Vector2i(int(size.x) * 2, int(size.y) * 2)
	holder.add_child(vp)
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.85, 0.85, 0.9)
	env.ambient_light_energy = 0.9
	var world := WorldEnvironment.new()
	world.environment = env
	vp.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35.0, -30.0, 0.0)
	vp.add_child(sun)
	var cam := Camera3D.new()
	cam.current = true
	vp.add_child(cam)
	var rig := build()
	vp.add_child(rig)
	holder.set_meta("rig", rig)
	return holder


static func update_preview(holder: SubViewportContainer) -> void:
	var rig := holder.get_meta("rig") as Node3D
	if rig != null:
		rig.position = BASE + offset()


static func _bar(a: Vector3, b: Vector3, thick: float, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(thick, thick, a.distance_to(b))
	mi.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mi.material_override = mat
	var d := (b - a).normalized()
	var up := Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT
	mi.transform = Transform3D(Basis.looking_at(d, up), (a + b) * 0.5)
	return mi


static func _piece(size: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mi.material_override = mat
	return mi
