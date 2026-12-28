class_name Arms
extends RefCounted
## First-person arms under the weapon. Their position is the base pose plus the offset the
## player sets in Settings ("arms": x, y, z in metres). The settings preview shows the same rig.

const BASE := Vector3(0.0, -0.22, -0.12)
const RANGE := 0.3  # the sliders go from -RANGE to +RANGE on each axis
const SKIN := Color(0.86, 0.68, 0.55)
const SLEEVE := Color(0.16, 0.18, 0.15)


static func offset() -> Vector3:
	var a: Dictionary = SaveData.get_value("settings", {}).get("arms", {})
	return Vector3(float(a.get("x", 0.0)), float(a.get("y", 0.0)), float(a.get("z", 0.0)))


static func build() -> Node3D:
	var root := Node3D.new()
	root.name = "Arms"
	root.position = BASE + offset()
	for side in [-1.0, 1.0]:
		root.add_child(_arm(side))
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


static func _arm(side: float) -> Node3D:
	var arm := Node3D.new()
	arm.position = Vector3(0.16 * side, 0.0, 0.0)
	var sleeve := _piece(Vector3(0.085, 0.085, 0.34), SLEEVE)
	sleeve.position = Vector3(0.0, -0.03, 0.14)
	sleeve.rotation_degrees.x = -8.0
	arm.add_child(sleeve)
	var hand := _piece(Vector3(0.08, 0.07, 0.1), SKIN)
	hand.position = Vector3(-0.03 * side, 0.0, -0.06)
	arm.add_child(hand)
	return arm


static func _piece(size: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mi.material_override = mat
	return mi
