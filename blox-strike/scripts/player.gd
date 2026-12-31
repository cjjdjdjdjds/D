extends CharacterBody3D
## FPS controller for the test range.
##
## Desktop: WASD — move, mouse — look, Space — jump, Shift — sprint,
##          LMB — fire (automatic guns: hold; pistols and AWP: click) / slash (knife),
##          Q — melee bash, R — reload, F — inspect, 1/2/3 — primary / secondary / knife,
##          B — all weapons for free (training only),
##          Esc — release the mouse (click again to capture).
## Mobile:  joystick (move), drag on the right half (look), buttons for
##          fire (hold), melee, jump, reload, inspect and switch.
## Sounds: gunshots, reloads, hits on enemies and footsteps (see Sfx).

const SPEED := 5.0
const SPRINT_SPEED := 8.0
const JUMP_VELOCITY := 4.5
const GRAVITY := 12.0
const MOUSE_SENS := 0.0022
const MAX_LOOK_PER_FRAME := 60.0
const FIRE_RANGE := 120.0
const MELEE_RANGE := 1.8
# Accuracy as in CS2 (radians: the bullet goes to a random point in a cone around the
# crosshair). Standing still is the most accurate, walking and sprinting open it,
# jumping opens it most.
# Shots in a row open the cone a little more; it closes again when the trigger is released.
const BASE_CONE := 0.004
const WALK_CONE := 0.02
const RUN_CONE := 0.04
const AIR_CONE := 0.14
const RUN_SPEED := 6.0  # horizontal speed above this counts as sprinting
const SHOT_CONE_PER_SHOT := 0.008
const SHOT_CONE_MAX := 0.05
const SHOT_CONE_RECOVER := 0.1  # per second
# Recoil: each shot pushes the view up and a little sideways; the view comes back over time.
const KICK_UP_PER_SHOT := 0.012
const KICK_SIDE_PER_SHOT := 0.006
const KICK_RECOVER := 4.0  # fraction of the kick that comes back per second
const SPREAD_PX_PER_RAD := 300.0  # how far the crosshair opens for the same cone

var weapons: Array[WeaponAnimator] = []
var hp := 100
var dead := false
var _current: int = 0
var _is_mobile := false
var _started := false
var _menu_layer: CanvasLayer
var _touch: MobileControls
## One entry per equipped weapon: {id, name, slot, melee, auto, interval, mag, reload, ammo}.
var _slots: Array = []
## slot name ("primary", "secondary", "melee") -> index in weapons / _slots
var _slot_index: Dictionary = {}
var _reload_left := 0.0
var _fire_cooldown := 0.0
var _hud_label: Label
var _frozen := false
var _step_dist := 0.0  # metres walked since the last footstep sound
var _spread := 0.0  # extra cone from shots in a row
var _kick_up := 0.0  # view kick still to recover (radians)
var _arsenal: TrainingArsenal = null  # training: the free weapon list (B)
var _pause_layer: CanvasLayer = null  # training: ESC menu
var _settings_layer: CanvasLayer = null  # settings opened from the ESC menu
var _arsenal_layer: CanvasLayer = null
var _training_loadout := {}  # slot -> weapon id picked in training
var _kick_side := 0.0
var _hp_bar: ProgressBar
var _hp_number: Label
var _money_label: Label
var _damage_arc: DamageArc
var _scope: ScopeOverlay
var _scoped := false  # AWP scope: right mouse held
var _base_fov := 75.0
var _crosshair: Crosshair

@onready var camera: Camera3D = $Camera3D
@onready var _viewmodel: Node3D = $Camera3D/Viewmodel


func _ready() -> void:
	add_to_group("player")
	_base_fov = camera.fov
	UiSetup.install()
	Net.event.connect(_on_net_event)
	# Start screen: the player chooses PC or Mobile. Movement and input wait for it.
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	_menu_layer = layer
	_build_hud()
	_build_loadout()
	_select_slot("primary")
	if Session.in_match():
		# Online match: spawn at the team's point and go straight to PC / Mobile choice
		global_position = Session.spawn_point()
		_show_mode_select()
	elif Net.logged_in_as != "":
		_show_main_menu()
	else:
		# Sign-in first, then the main menu (Играть / Профиль / Инвентарь / Магазин / Настройки).
		var login := LoginScreen.new()
		login.setup(Net)
		layer.add_child(login)
		login.finished.connect(_on_login_finished.bind(login))


## Builds the weapons from the equipped loadout (only owned items with a scene).
## overrides: slot -> gun id bought during the match (replaces the equipped gun of that slot
## for one life). Bought guns are not owned, so they skip the ownership check.
func _build_loadout(overrides: Dictionary = {}) -> void:
	for child in _viewmodel.get_children():
		_viewmodel.remove_child(child)
		child.queue_free()
	_viewmodel.add_child(Arms.build())
	weapons.clear()
	_slots.clear()
	_slot_index.clear()
	var equipped: Dictionary = SaveData.get_value("equipped", {})
	for slot in ["primary", "secondary", "melee"]:
		var bought := overrides.has(slot)
		var id := str(overrides[slot]) if bought else str(equipped.get(slot, ""))
		var item := Catalog.get_item(id)
		if item.is_empty() or item.get("scene", "") == "" or (not bought and not SaveData.owns(id)):
			continue
		var node := (load(item["scene"]) as PackedScene).instantiate() as WeaponAnimator
		_viewmodel.add_child(node)
		node.visible = false
		_slot_index[slot] = weapons.size()
		weapons.append(node)
		_slots.append({
			"id": id,
			"slot": slot,
			"name": item["name"],
			"melee": slot == "melee",
			"auto": bool(item.get("auto", false)),
			"interval": float(item.get("interval", 0.1)),
			"mag": int(item.get("mag", 30)),
			"reload": float(item.get("reload", 2.4)),
			"ammo": int(item.get("mag", 30)),
		})
	if weapons.is_empty():
		push_warning("no weapons equipped")


func _on_login_finished(login: Control) -> void:
	login.queue_free()
	_show_main_menu()


func _show_main_menu() -> void:
	var main_menu := MainMenu.new()
	_menu_layer.add_child(main_menu)
	main_menu.play_requested.connect(_on_play_requested.bind(main_menu))


func _on_net_event(msg: Dictionary) -> void:
	if msg.get("type") == "match_start":
		Session.info = msg
		get_tree().call_deferred("change_scene_to_file", "res://scenes/test_range.tscn")


func set_hp(value: int) -> void:
	hp = value
	_update_hud()


## Money for buying in the match (kills pay it, see the server). Shown on the left.
func set_money(value: int) -> void:
	if _money_label != null:
		_money_label.text = "$ %d" % value


## Red arc towards the shooter. world_pos: where the shooter stands.
func show_damage_from(world_pos: Vector3) -> void:
	if _damage_arc == null:
		return
	var local := global_transform.affine_inverse() * world_pos
	_damage_arc.show_from(atan2(local.x, -local.z))


func die() -> void:
	dead = true
	_set_scope(false)
	hp = 0
	_reload_left = 0.0
	_update_hud()


## loadout: guns bought after the last death (slot -> id); empty means the equipped guns.
func respawn_at(pos: Vector3, loadout: Dictionary = {}) -> void:
	dead = false
	hp = 100
	_spread = 0.0
	_kick_up = 0.0
	_kick_side = 0.0
	global_position = pos
	velocity = Vector3.ZERO
	_rebuild_for_life(loadout)
	_update_hud()


## Training: B opens the list of all weapons, free to try. A pick goes into its slot.
func _toggle_arsenal() -> void:
	if _arsenal != null:
		_close_arsenal()
		return
	_arsenal_layer = CanvasLayer.new()
	_arsenal_layer.layer = 25
	add_child(_arsenal_layer)
	_arsenal = TrainingArsenal.new()
	_arsenal.picked.connect(_on_arsenal_picked)
	_arsenal.closed.connect(_close_arsenal)
	_arsenal_layer.add_child(_arsenal)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## ESC in training: a pause menu with continue, settings and back to the main menu.
func _open_pause() -> void:
	if _pause_layer != null:
		return
	_pause_layer = CanvasLayer.new()
	_pause_layer.layer = 30
	add_child(_pause_layer)
	var menu := PauseMenu.new()
	menu.resume_pressed.connect(_close_pause)
	menu.settings_pressed.connect(_open_settings)
	menu.exit_pressed.connect(_exit_to_menu)
	_pause_layer.add_child(menu)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _close_pause() -> void:
	_close_settings()
	if _pause_layer != null:
		_pause_layer.queue_free()
	_pause_layer = null
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _open_settings() -> void:
	if _settings_layer != null:
		return
	_settings_layer = CanvasLayer.new()
	_settings_layer.layer = 31
	add_child(_settings_layer)
	var settings := MainMenu.new()
	settings.settings_only = true
	settings.back_requested.connect(_close_settings)
	_settings_layer.add_child(settings)


func _close_settings() -> void:
	if _settings_layer != null:
		_settings_layer.queue_free()
	_settings_layer = null


func _exit_to_menu() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().reload_current_scene()


func _close_arsenal() -> void:
	if _arsenal_layer != null:
		_arsenal_layer.queue_free()
	_arsenal = null
	_arsenal_layer = null
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _on_arsenal_picked(item: Dictionary) -> void:
	_training_loadout[str(item.get("slot", ""))] = str(item.get("id", ""))
	_rebuild_for_life(_training_loadout.duplicate())
	_close_arsenal()


## The guns for this round changed (a purchase in the buy phase): rebuild them, keep the slot.
func set_loadout(loadout: Dictionary) -> void:
	_rebuild_for_life(loadout)


func _rebuild_for_life(loadout: Dictionary) -> void:
	var keep := "primary"
	if not _slots.is_empty():
		keep = str(_slots[_current]["slot"])
	_build_loadout(loadout)
	if weapons.is_empty():
		return
	if _slot_index.has(keep):
		_select_slot(keep)
	else:
		_select(0)


func uses_touch() -> bool:
	return _is_mobile


func freeze() -> void:
	_frozen = true
	velocity = Vector3.ZERO


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	_hud_label = Label.new()
	_hud_label.anchor_left = 1.0
	_hud_label.anchor_right = 1.0
	_hud_label.offset_left = -340.0
	_hud_label.offset_right = -16.0
	_hud_label.offset_top = 12.0
	_hud_label.offset_bottom = 52.0
	_hud_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hud_label.add_theme_font_size_override("font_size", 22)
	layer.add_child(_hud_label)
	_build_hp_bar(layer)
	_money_label = Label.new()
	_money_label.anchor_top = 0.5
	_money_label.anchor_bottom = 0.5
	_money_label.offset_left = 16.0
	_money_label.offset_right = 260.0
	_money_label.offset_top = -24.0
	_money_label.offset_bottom = 24.0
	_money_label.add_theme_font_size_override("font_size", 28)
	_money_label.add_theme_color_override("font_color", Color(0.55, 1.0, 0.55))
	_money_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_money_label.add_theme_constant_override("outline_size", 6)
	_money_label.visible = Session.in_match()
	layer.add_child(_money_label)
	_scope = ScopeOverlay.new()
	layer.add_child(_scope)
	_damage_arc = DamageArc.new()
	layer.add_child(_damage_arc)
	_crosshair = Crosshair.new()
	_crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_crosshair)
	_update_hp()


## Health bar at the bottom centre: a red fill with the number on top.
func _build_hp_bar(layer: CanvasLayer) -> void:
	_hp_bar = ProgressBar.new()
	_hp_bar.min_value = 0
	_hp_bar.max_value = 100
	_hp_bar.step = 1
	_hp_bar.show_percentage = false
	_hp_bar.anchor_left = 0.5
	_hp_bar.anchor_right = 0.5
	_hp_bar.anchor_top = 1.0
	_hp_bar.anchor_bottom = 1.0
	_hp_bar.offset_left = -150.0
	_hp_bar.offset_right = 150.0
	_hp_bar.offset_top = -60.0
	_hp_bar.offset_bottom = -20.0
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.05, 0.05, 0.06, 0.8)
	back.set_corner_radius_all(10)
	_hp_bar.add_theme_stylebox_override("background", back)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.86, 0.16, 0.18)
	fill.set_corner_radius_all(10)
	_hp_bar.add_theme_stylebox_override("fill", fill)
	layer.add_child(_hp_bar)
	_hp_number = Label.new()
	_hp_number.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hp_number.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hp_number.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hp_number.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_number.add_theme_font_size_override("font_size", 22)
	_hp_number.add_theme_constant_override("outline_size", 6)
	_hp_number.add_theme_color_override("font_outline_color", Color.BLACK)
	_hp_bar.add_child(_hp_number)


func _update_hp() -> void:
	if _hp_bar == null:
		return
	var shown := 0 if dead else clampi(hp, 0, 100)
	_hp_bar.value = shown
	_hp_number.text = str(shown)


func _on_play_requested(main_menu: Control) -> void:
	main_menu.queue_free()
	Net.request({"type": "leave_queue"}, _ignore_reply)  # training: leave any online queue
	_show_mode_select()


func _ignore_reply(_reply: Dictionary) -> void:
	pass


func _show_mode_select() -> void:
	var menu := ModeSelect.new()
	_menu_layer.add_child(menu)
	menu.mode_chosen.connect(_on_mode_chosen)
	menu.setup(DeviceInfo.is_mobile())


func _sens() -> float:
	# slower mouse while zoomed in, so the scope is steady
	var zoom := camera.fov / _base_fov
	return float((SaveData.get_value("settings", {}) as Dictionary).get("sensitivity", 1.0)) * zoom


func _on_mode_chosen(mobile: bool) -> void:
	_is_mobile = mobile
	_started = true
	if _is_mobile:
		print("Controls: mobile (touch)")
		_setup_touch_controls()
	else:
		print("Controls: PC (keyboard + mouse)")
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _setup_touch_controls() -> void:
	# A Control must sit under a CanvasLayer (not a 3D node) to get the screen size.
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)
	_touch = MobileControls.new()
	layer.add_child(_touch)
	_touch.attack_pressed.connect(_on_attack_tapped)
	_touch.melee_pressed.connect(_melee)
	_touch.reload_pressed.connect(_start_reload)
	_touch.inspect_pressed.connect(func() -> void: _weapon().play_inspect())
	_touch.switch_pressed.connect(func() -> void: _select((_current + 1) % weapons.size()))


func _unhandled_input(event: InputEvent) -> void:
	if not _started or _is_mobile:
		return
	if _pause_layer != null or _settings_layer != null:
		# only ESC works here: it closes settings first, then the pause menu
		var esc := event as InputEventKey
		if esc != null and esc.pressed and not esc.echo and esc.keycode == KEY_ESCAPE:
			if _settings_layer != null:
				_close_settings()
			else:
				_close_pause()
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		rotate_y(-mm.relative.x * MOUSE_SENS * _sens())
		camera.rotation.x = clampf(camera.rotation.x - mm.relative.y * MOUSE_SENS * _sens(), -1.45, 1.45)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_set_scope(mb.pressed and _is_awp())
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			elif _is_melee():
				_melee()  # knife: one slash per click
			elif not _is_auto():
				_fire()  # pistols and AWP: one shot per click; automatic guns fire while held
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			match k.keycode:
				KEY_R:
					_start_reload()
				KEY_F:
					_weapon().play_inspect()
				KEY_Q:
					_melee()
				KEY_1:
					_select_slot("primary")
				KEY_2:
					_select_slot("secondary")
				KEY_B:
					if not Session.in_match() and not _is_mobile:
						_toggle_arsenal()
				KEY_3:
					_select_slot("melee")
				KEY_ESCAPE:
					if _arsenal != null:
						_close_arsenal()
					elif not Session.in_match():
						_open_pause()
					else:
						Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _physics_process(delta: float) -> void:
	if not _started or dead or _frozen or _arsenal != null or _pause_layer != null:
		return
	_fire_cooldown = maxf(_fire_cooldown - delta, 0.0)
	_spread = maxf(_spread - SHOT_CONE_RECOVER * delta, 0.0)
	_recover_kick(delta)
	if _crosshair != null:
		_crosshair.spread_px = _current_cone() * SPREAD_PX_PER_RAD
	if _reload_left > 0.0:
		_reload_left -= delta
		if _reload_left <= 0.0:
			_slots[_current]["ammo"] = _slots[_current]["mag"]
			_update_hud()

	var holding := false
	if _is_mobile and _touch:
		var look := _touch.consume_look_delta().limit_length(MAX_LOOK_PER_FRAME)
		rotate_y(-look.x * MobileControls.LOOK_SENS)
		camera.rotation.x = clampf(camera.rotation.x - look.y * MobileControls.LOOK_SENS, -1.45, 1.45)
		holding = _touch.attack_held
	else:
		var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		holding = captured and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	if holding and not _is_melee() and _is_auto():
		_fire()

	var jumping := Input.is_physical_key_pressed(KEY_SPACE) or (_touch != null and _touch.jump_held)
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	elif jumping:
		velocity.y = JUMP_VELOCITY

	var input_dir := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W):
		input_dir.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S):
		input_dir.y += 1.0
	if Input.is_physical_key_pressed(KEY_A):
		input_dir.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D):
		input_dir.x += 1.0
	if _touch:
		input_dir += _touch.move_vector
		input_dir = input_dir.limit_length(1.0)

	var sprinting := Input.is_key_pressed(KEY_SHIFT)
	var speed := SPRINT_SPEED if sprinting else SPEED
	var dir := (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()
	if dir != Vector3.ZERO:
		velocity.x = dir.x * speed
		velocity.z = dir.z * speed
	else:
		velocity.x = move_toward(velocity.x, 0.0, speed * 4.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, speed * 4.0 * delta)
	move_and_slide()
	_footsteps(delta)


## One footstep sound every 2.2 metres walked on the ground.
func _footsteps(delta: float) -> void:
	if not is_on_floor():
		_step_dist = 0.0
		return
	_step_dist += Vector2(velocity.x, velocity.z).length() * delta
	if _step_dist >= 2.2:
		_step_dist = 0.0
		Sfx.step()


# --- combat -------------------------------------------------------------

func _on_attack_tapped() -> void:
	# Touch: a tap slashes with the knife or fires a semi-automatic gun;
	# automatic guns fire from the held state in _physics_process.
	if _is_melee():
		_melee()
	elif not _is_auto():
		_fire()


func _fire() -> void:
	var s: Dictionary = _slots[_current]
	if dead or _frozen or _reload_left > 0.0 or _fire_cooldown > 0.0:
		return
	if int(s["ammo"]) <= 0:
		_start_reload()
		return
	s["ammo"] = int(s["ammo"]) - 1
	_fire_cooldown = float(s["interval"])
	_spread = minf(_spread + SHOT_CONE_PER_SHOT, SHOT_CONE_MAX)
	_kick()
	_weapon().play_fire()
	Sfx.gunshot()
	_shoot(FIRE_RANGE, true)
	_update_hud()


## The cone of the next bullet: standing, walking, sprinting or in the air, plus shots in a row.
func _current_cone() -> float:
	var move := BASE_CONE
	if not is_on_floor():
		move = AIR_CONE
	else:
		var speed := Vector2(velocity.x, velocity.z).length()
		if speed > RUN_SPEED:
			move = RUN_CONE
		elif speed > 0.5:
			move = WALK_CONE
	return move + _spread


## View kick of one shot. Automatic guns kick the same way every shot; the view comes back after.
func _kick() -> void:
	var up := KICK_UP_PER_SHOT
	var side := randf_range(-KICK_SIDE_PER_SHOT, KICK_SIDE_PER_SHOT)
	camera.rotation.x = clampf(camera.rotation.x + up, -1.45, 1.45)
	rotate_y(side)
	_kick_up += up
	_kick_side += side


func _recover_kick(delta: float) -> void:
	var f := minf(1.0, KICK_RECOVER * delta)
	var up := _kick_up * f
	var side := _kick_side * f
	camera.rotation.x = clampf(camera.rotation.x - up, -1.45, 1.45)
	rotate_y(-side)
	_kick_up -= up
	_kick_side -= side


func _melee() -> void:
	if dead or _frozen:
		return
	_weapon().play_attack()
	_shoot(MELEE_RANGE, false)


func _start_reload() -> void:
	var s: Dictionary = _slots[_current]
	if bool(s["melee"]):
		_weapon().play_reload()  # knife: flip trick
		return
	if _reload_left > 0.0 or int(s["ammo"]) >= int(s["mag"]):
		return
	_reload_left = float(s["reload"])
	_weapon().play_reload()
	Sfx.reload()
	_update_hud()


## Ray from the screen centre. Shows a tracer for shots, and a hit marker on impact.
func _shoot(max_dist: float, show_tracer: bool) -> void:
	var cam_basis := camera.global_transform.basis
	var forward := -cam_basis.z
	var from := camera.global_position
	var dir := forward
	if show_tracer:
		# a random point in a cone around the crosshair: the bullet does not fly exactly to it
		var cone := _current_cone()
		var r := sqrt(randf()) * cone
		var a := randf() * TAU
		dir = (forward + cam_basis.x * (r * cos(a)) + cam_basis.y * (r * sin(a))).normalized()
	var to := from + dir * max_dist
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	var end := to
	if not hit.is_empty():
		end = hit["position"] as Vector3
		_spawn_hit_marker(end)
		var target: Object = hit["collider"]
		if target.has_meta("uid"):
			Sfx.hit()  # confirms damage on an enemy
		if Session.in_match() and target.has_meta("uid"):
			Net.send_now({"type": "hit", "target": str(target.get_meta("uid")),
				"weapon": str(_slots[_current]["id"])})
	if show_tracer:
		var muzzle := from + forward * 0.45 + cam_basis.x * 0.22 - cam_basis.y * 0.18
		_spawn_tracer(muzzle, end)


func _spawn_hit_marker(pos: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.05
	sphere.height = 0.1
	mi.mesh = sphere
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.7, 0.2)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.6, 0.1)
	mi.material_override = mat
	get_tree().current_scene.add_child(mi)
	mi.global_position = pos
	get_tree().create_timer(0.4).timeout.connect(mi.queue_free)


func _spawn_tracer(a: Vector3, b: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	im.surface_add_vertex(a)
	im.surface_add_vertex(b)
	im.surface_end()
	mi.mesh = im
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.92, 0.5)
	mi.material_override = mat
	get_tree().current_scene.add_child(mi)
	get_tree().create_timer(0.06).timeout.connect(mi.queue_free)


# --- helpers ------------------------------------------------------------

func _weapon() -> WeaponAnimator:
	return weapons[_current]


func _is_melee() -> bool:
	return bool(_slots[_current]["melee"])


func _is_awp() -> bool:
	return not _slots.is_empty() and str(_slots[_current]["id"]) == "awp"


## Right mouse with the AWP: zoom the camera, hide the gun and show the scope.
func _set_scope(on: bool) -> void:
	if on == _scoped:
		return
	_scoped = on
	camera.fov = 22.0 if on else _base_fov
	_viewmodel.visible = not on
	_scope.visible = on
	if _crosshair != null:
		_crosshair.visible = not on


func _is_auto() -> bool:
	return bool(_slots[_current]["auto"])


func _process(_delta: float) -> void:
	_update_arms()


## The arms are a child of the active weapon's pivot, so weapon animations move them too.
## Their pose is the camera-space pose (base + settings offset), converted to the pivot's space.
func _update_arms() -> void:
	var rig := _arms_rig()
	if rig == null:
		return
	var target := Transform3D(Basis(), Arms.BASE + Arms.offset())
	if not weapons.is_empty():
		var w := weapons[_current]
		if rig.get_parent() != w.pivot():
			rig.get_parent().remove_child(rig)
			w.pivot().add_child(rig)
		rig.transform = w.rest_transform().affine_inverse() * target
	elif rig.get_parent() != _viewmodel:
		rig.get_parent().remove_child(rig)
		_viewmodel.add_child(rig)
		rig.transform = target


func _arms_rig() -> Node3D:
	for child in get_tree().get_nodes_in_group("arms_rig"):
		if is_ancestor_of(child):
			return child as Node3D
	return null


func _select_slot(slot: String) -> void:
	if _slot_index.has(slot):
		_select(int(_slot_index[slot]))


func _select(i: int) -> void:
	if weapons.is_empty():
		return
	_current = i
	_reload_left = 0.0  # switching cancels a reload
	for j in weapons.size():
		weapons[j].visible = j == i
	_update_arms()
	weapons[i].play_draw()
	_set_scope(_scoped and _is_awp())
	_update_hud()


func _update_hud() -> void:
	_update_hp()
	if _hud_label == null or _slots.is_empty():
		return
	var s: Dictionary = _slots[_current]
	var weapon_line := str(s["name"])
	if not bool(s["melee"]):
		var status := "  перезарядка..." if _reload_left > 0.0 else ""
		weapon_line = "%s   %d / %d%s" % [s["name"], int(s["ammo"]), int(s["mag"]), status]
	var top := "ВЫ ПОГИБЛИ" if dead and Session.in_match() else ""
	_hud_label.text = weapon_line if top == "" else top + "\n" + weapon_line
