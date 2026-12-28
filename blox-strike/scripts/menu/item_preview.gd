class_name ItemPreview
extends SubViewportContainer
## 3D preview of a weapon model (models/*.glb). The model is scaled to fit and turns slowly.
## Used by the shop skins list, the market view and the inventory item menu.

const SPIN_SPEED := 0.9
const FIT_SIZE := 1.2  # metres: the longest side of the model after scaling

var _pivot: Node3D


func setup(model_path: String, size := Vector2(260, 260)) -> void:
	custom_minimum_size = size
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.size = Vector2i(int(size.x) * 2, int(size.y) * 2)
	add_child(vp)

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
	sun.light_energy = 1.2
	vp.add_child(sun)

	# The camera looks down -Z, so the model at the origin is centred without look_at()
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 0.1, 2.6)
	cam.current = true
	vp.add_child(cam)

	_pivot = Node3D.new()
	vp.add_child(_pivot)
	var scene := load(model_path) as PackedScene
	if scene == null:
		return
	var model := scene.instantiate() as Node3D
	if model == null:
		return
	_pivot.add_child(model)
	_fit(model)


func _process(delta: float) -> void:
	if _pivot != null:
		_pivot.rotate_y(delta * SPIN_SPEED)


## Scales and moves the pivot so the model's centre sits on the origin and fills the frame.
func _fit(model: Node3D) -> void:
	var boxes: Array = []
	_collect(model, Transform3D.IDENTITY, boxes)
	if boxes.is_empty():
		return
	var total: AABB = boxes[0]
	for i in range(1, boxes.size()):
		total = total.merge(boxes[i])
	var longest := maxf(total.size.x, maxf(total.size.y, total.size.z))
	if longest <= 0.0001:
		return
	var s := FIT_SIZE / longest
	_pivot.scale = Vector3.ONE * s
	_pivot.position = -total.get_center() * s


func _collect(node: Node, parent_xf: Transform3D, boxes: Array) -> void:
	var xf := parent_xf
	if node is Node3D:
		xf = parent_xf * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		boxes.append(xf * (node as MeshInstance3D).mesh.get_aabb())
	for child in node.get_children():
		_collect(child, xf, boxes)
