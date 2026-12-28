extends CharacterBody3D
## FPS controller for the test range.
##
## Desktop: WASD — move, mouse — look, Space — jump, Shift — sprint,
##          LMB — fire (automatic guns: hold; pistols and AWP: click) / slash (knife),
##          Q — melee bash, R — reload, F — inspect, 1/2/3 — primary / secondary / knife,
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

@onready var camera: Camera3D = $Camera3D
@onready var _viewmodel: Node3D = $Camera3D/Viewmodel


func _ready() -> void:
	add_to_group("player")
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


func die() -> void:
	dead = true
	hp = 0
	_reload_left = 0.0
	_update_hud()


## loadout: guns bought after the last death (slot -> id); empty means the equipped guns.
func respawn_at(pos: Vector3, loadout: Dictionary = {}) -> void:
	dead = false
	hp = 100
	global_position = pos
	velocity = Vector3.ZERO
	_rebuild_for_life(loadout)
	_update_hud()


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
	var crosshair := Crosshair.new()
	crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(crosshair)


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
	return float((SaveData.get_value("settings", {}) as Dictionary).get("sensitivity", 1.0))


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
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		rotate_y(-mm.relative.x * MOUSE_SENS * _sens())
		camera.rotation.x = clampf(camera.rotation.x - mm.relative.y * MOUSE_SENS * _sens(), -1.45, 1.45)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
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
				KEY_3:
					_select_slot("melee")
				KEY_ESCAPE:
					Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _physics_process(delta: float) -> void:
	if not _started or dead or _frozen:
		return
	_fire_cooldown = maxf(_fire_cooldown - delta, 0.0)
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
	_weapon().play_fire()
	Sfx.gunshot()
	_shoot(FIRE_RANGE, true)
	_update_hud()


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
	var to := from + forward * max_dist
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


func _is_auto() -> bool:
	return bool(_slots[_current]["auto"])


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
	weapons[i].play_draw()
	_update_hud()


func _update_hud() -> void:
	if _hud_label == null or _slots.is_empty():
		return
	var s: Dictionary = _slots[_current]
	var weapon_line := str(s["name"])
	if not bool(s["melee"]):
		var status := "  перезарядка..." if _reload_left > 0.0 else ""
		weapon_line = "%s   %d / %d%s" % [s["name"], int(s["ammo"]), int(s["mag"]), status]
	var top := ""
	if Session.in_match():
		top = "ВЫ ПОГИБЛИ" if dead else "HP %d" % hp
	_hud_label.text = weapon_line if top == "" else top + "\n" + weapon_line
