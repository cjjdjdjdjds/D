class_name DamageArc
extends Control
## Red arc around the crosshair that points at the player who shot us. Fades out in about a second.

const RADIUS := 110.0
const SPAN := 0.42  # radians on each side of the direction
const TIME := 0.9

var _angle := 0.0  # screen angle, 0 = up, clockwise
var _left := 0.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func show_from(angle: float) -> void:
	_angle = angle
	_left = TIME
	queue_redraw()


func _process(delta: float) -> void:
	if _left <= 0.0:
		return
	_left = maxf(_left - delta, 0.0)
	queue_redraw()


func _draw() -> void:
	if _left <= 0.0:
		return
	var center := get_viewport_rect().size * 0.5
	var col := Color(1.0, 0.12, 0.12, _left / TIME)
	# draw_arc measures from +X; the screen angle is from up, so shift by a quarter turn
	draw_arc(center, RADIUS, _angle - PI * 0.5 - SPAN, _angle - PI * 0.5 + SPAN, 24, col, 6.0)
