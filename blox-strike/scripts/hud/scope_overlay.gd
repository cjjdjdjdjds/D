class_name ScopeOverlay
extends Control
## AWP scope: black around a circle and a thin crosshair. Shown only while the
## right mouse button is held with the AWP in hand (PC only).

const SHADER := """
shader_type canvas_item;
uniform float radius = 0.34;
void fragment() {
	vec2 p = (SCREEN_UV - vec2(0.5)) * vec2(SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x, 1.0);
	float d = length(p);
	COLOR = vec4(0.0, 0.0, 0.0, smoothstep(radius, radius + 0.004, d));
}
"""
const RADIUS := 0.34  # circle radius as a fraction of the screen height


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
	mat.set_shader_parameter("radius", RADIUS)
	shade.material = mat
	add_child(shade)
	resized.connect(queue_redraw)


func _draw() -> void:
	var c := size * 0.5
	var r := size.y * RADIUS
	var line := Color(0.0, 0.0, 0.0, 0.9)
	draw_arc(c, r, 0.0, TAU, 96, line, 2.0)
	draw_line(Vector2(c.x - r, c.y), Vector2(c.x + r, c.y), line, 1.5)
	draw_line(Vector2(c.x, c.y - r), Vector2(c.x, c.y + r), line, 1.5)
	# a short centre line, leaving a gap in the middle
	draw_line(Vector2(c.x - 6.0, c.y), Vector2(c.x + 6.0, c.y), Color.WHITE, 1.0)
	draw_line(Vector2(c.x, c.y - 6.0), Vector2(c.x, c.y + 6.0), Color.WHITE, 1.0)
