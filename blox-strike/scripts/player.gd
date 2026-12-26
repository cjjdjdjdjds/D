extends CharacterBody3D
## Minimal FPS controller for the test range.
##
## WASD — move, mouse — look, Space — jump, Shift — sprint,
## LMB — attack, R — reload, F — inspect, 1/2 — switch weapon,
## Esc — release the mouse (click again to capture).

const SPEED := 5.0
const SPRINT_SPEED := 8.0
const JUMP_VELOCITY := 4.5
const GRAVITY := 12.0
const MOUSE_SENS := 0.0022

var _current: int = 0

@onready var camera: Camera3D = $Camera3D
@onready var weapons: Array[WeaponAnimator] = [
	$Camera3D/Viewmodel/AK47 as WeaponAnimator,
	$Camera3D/Viewmodel/Knife as WeaponAnimator,
]


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_select(0)


func _unhandled_input(event: InputEvent) -> void:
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
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	elif Input.is_physical_key_pressed(KEY_SPACE):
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

	var speed := SPRINT_SPEED if Input.is_key_pressed(KEY_SHIFT) else SPEED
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
