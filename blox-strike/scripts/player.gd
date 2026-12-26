extends CharacterBody3D
## Minimal FPS controller for the test range.
##
## Desktop: WASD — move, mouse — look, Space — jump, Shift — sprint,
##          LMB — attack, R — reload, F — inspect, 1/2 — switch weapon,
##          Esc — release the mouse (click again to capture).
## Mobile:  on-screen joystick (move), drag on the right side (look),
##          buttons for fire / jump / reload / inspect / switch.

const SPEED := 5.0
const SPRINT_SPEED := 8.0
const JUMP_VELOCITY := 4.5
const GRAVITY := 12.0
const MOUSE_SENS := 0.0022

var _current: int = 0
var _is_mobile := false
var _started := false
var _touch: MobileControls

@onready var camera: Camera3D = $Camera3D
@onready var weapons: Array[WeaponAnimator] = [
	$Camera3D/Viewmodel/AK47 as WeaponAnimator,
	$Camera3D/Viewmodel/Knife as WeaponAnimator,
]


func _ready() -> void:
	# Start screen: the player chooses PC or Mobile. Movement and input wait for it.
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	var menu := ModeSelect.new()
	layer.add_child(menu)
	menu.mode_chosen.connect(_on_mode_chosen)
	menu.setup(DeviceInfo.is_mobile())
	_select(0)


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
	_touch.attack_pressed.connect(func() -> void: _weapon().play_attack())
	_touch.reload_pressed.connect(func() -> void: _weapon().play_reload())
	_touch.inspect_pressed.connect(func() -> void: _weapon().play_inspect())
	_touch.switch_pressed.connect(func() -> void: _select((_current + 1) % weapons.size()))


func _unhandled_input(event: InputEvent) -> void:
	if not _started or _is_mobile:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		rotate_y(-mm.relative.x * MOUSE_SENS)
		camera.rotation.x = clampf(camera.rotation.x - mm.relative.y * MOUSE_SENS, -1.45, 1.45)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			else:
				_weapon().play_attack()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			match k.keycode:
				KEY_R:
					_weapon().play_reload()
				KEY_F:
					_weapon().play_inspect()
				KEY_1:
					_select(0)
				KEY_2:
					_select(1)
				KEY_ESCAPE:
					Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _physics_process(delta: float) -> void:
	if not _started:
		return
	if _is_mobile and _touch:
		var look := _touch.consume_look_delta()
		rotate_y(-look.x * MobileControls.LOOK_SENS)
		camera.rotation.x = clampf(camera.rotation.x - look.y * MobileControls.LOOK_SENS, -1.45, 1.45)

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


func _weapon() -> WeaponAnimator:
	return weapons[_current]


func _select(i: int) -> void:
	_current = i
	for j in weapons.size():
		weapons[j].visible = j == i
