extends Node3D
## Test-range setup: builds the sun and environment in code so the scene
## file stays small (pattern from the godot-3d-essentials skill).

func _ready() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, -30.0, 0.0)
	sun.shadow_enabled = true
	sun.light_energy = 1.15
	add_child(sun)

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.sky.sky_material = ProceduralSkyMaterial.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	# Online 2 on 2: the warehouse map replaces the training boxes, and the match runs here
	if Session.in_match():
		MatchMap.build(self)
		add_child(MatchController.new())
