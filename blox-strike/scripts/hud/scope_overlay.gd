class_name ScopeOverlay
extends Control
## AWP scope: big black bars on the left and right, a soft dark corner vignette and a
## thin crosshair in the centre. Shown only while the right mouse button is held with
## the AWP in hand (PC only).

const SHADER := """
shader_type canvas_item;
uniform float half_width = 0.36;
void fragment() {
	vec2 p = (SCREEN_UV - vec2(0.5)) * vec2(SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x, 1.0);
	float side = smoothstep(half_width, half_width + 0.06, abs(p.x));
	float corner = smoothstep(0.45, 0.85, length(p)) * 0.6;
	COLOR = vec4(0.0, 0.0, 0.0, clamp(max(side, corner), 0.0, 1.0));
}
"""


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	shade.material = mat
	add_child(shade)
	resized.connect(queue_redraw)


func _draw() -> void:
	# centre crosshair: thin lines with a gap, black outline for contrast on bright walls
	var c := size * 0.5
	var gap := 6.0
	var reach := size.y * 0.06
	var outline := Color.BLACK
	var fill := Color(0.85, 1.0, 0.85)
	var arms := [
		[Vector2(-reach, 0), Vector2(-gap, 0)],
		[Vector2(gap, 0), Vector2(reach, 0)],
		[Vector2(0, -reach), Vector2(0, -gap)],
		[Vector2(0, gap), Vector2(0, reach)],
	]
	for arm in arms:
		draw_line(c + arm[0], c + arm[1], outline, 3.0)
		draw_line(c + arm[0], c + arm[1], fill, 1.0)
	draw_circle(c, 1.5, fill)
