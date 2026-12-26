class_name MatchMap
extends RefCounted
## Warehouse map for 2 on 2, built in code: 80 x 80 m floor, outer walls, crate rows and
## two containers. Replaces the training-range boxes in the scene.

const HALF := 40.0
const WALL_H := 6.0
const CRATE := Vector3(2.0, 2.0, 2.0)


static func build(root: Node3D) -> void:
	for child in root.get_children():
		if child is StaticBody3D:
			root.remove_child(child)
			child.queue_free()
	var concrete := Color(0.36, 0.37, 0.40)
	var wall := Color(0.46, 0.48, 0.52)
	var crate_col := Color(0.62, 0.45, 0.25)
	var container := Color(0.22, 0.40, 0.55)
	_box(root, Vector3(HALF * 2.0, 1.0, HALF * 2.0), Vector3(0, -0.5, 0), concrete)
	_box(root, Vector3(HALF * 2.0, WALL_H, 1.0), Vector3(0, WALL_H / 2.0, -HALF), wall)
	_box(root, Vector3(HALF * 2.0, WALL_H, 1.0), Vector3(0, WALL_H / 2.0, HALF), wall)
	_box(root, Vector3(1.0, WALL_H, HALF * 2.0), Vector3(-HALF, WALL_H / 2.0, 0), wall)
	_box(root, Vector3(1.0, WALL_H, HALF * 2.0), Vector3(HALF, WALL_H / 2.0, 0), wall)
	# Crate rows (kept away from the spawn zones at |z| > 28)
	for x in [-30.0, -20.0, -10.0, 0.0, 10.0, 20.0, 30.0]:
		for z in [-20.0, -10.0, 0.0, 10.0, 20.0]:
			if absf(x) < 4.0 and absf(z) < 4.0:
				continue  # centre stays open
			_box(root, CRATE, Vector3(x, CRATE.y / 2.0, z), crate_col)
	# Containers along the long sides
	_box(root, Vector3(3.0, 2.6, 8.0), Vector3(-34.0, 1.3, 0.0), container)
	_box(root, Vector3(3.0, 2.6, 8.0), Vector3(34.0, 1.3, 0.0), container)
	_box(root, Vector3(8.0, 2.6, 3.0), Vector3(0.0, 1.3, -12.0), container)
	_box(root, Vector3(8.0, 2.6, 3.0), Vector3(0.0, 1.3, 12.0), container)


static func _box(root: Node3D, size: Vector3, pos: Vector3, colour: Color) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mesh_node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh_node.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = colour
	mesh_node.material_override = mat
	body.add_child(mesh_node)
	root.add_child(body)
