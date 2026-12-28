class_name Crosshair
extends Control
## Crosshair at the centre of the screen. In the settings it is also shown as a live preview.

const STYLE_NAMES := ["Крест", "Точка", "Крест и точка"]
const COLOR_NAMES := ["Белый", "Зелёный", "Красный", "Жёлтый", "Голубой"]
const COLOR_VALUES := [Color(1, 1, 1), Color(0.35, 1.0, 0.35), Color(1.0, 0.3, 0.3),
		Color(1.0, 0.95, 0.3), Color(0.4, 0.9, 1.0)]
const DEFAULT := {"style": 2, "color": 0, "size": 8, "gap": 4, "thick": 2}

var preview := false
## Extra opening in pixels, set by the player while the weapon spreads (0 in the settings).
var spread_px := 0.0


static func config() -> Dictionary:
	var s: Dictionary = SaveData.get_value("settings", {})
	var out := DEFAULT.duplicate()
	out.merge(s.get("crosshair", {}), true)
	return out


func _process(_delta: float) -> void:
	if not preview:
		queue_redraw()


func _draw() -> void:
	var c := config()
	if preview:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.08, 0.1, 0.13, 1.0))
		draw_crosshair(self, size * 0.5, c)
	else:
		c["gap"] = float(c.get("gap", 4)) + spread_px
		draw_crosshair(self, get_viewport_rect().size * 0.5, c)


static func draw_crosshair(ci: CanvasItem, center: Vector2, c: Dictionary) -> void:
	var style := int(c.get("style", 2))
	var col: Color = COLOR_VALUES[clampi(int(c.get("color", 0)), 0, COLOR_VALUES.size() - 1)]
	var length := float(c.get("size", 8))
	var gap := float(c.get("gap", 4))
	var thick := float(c.get("thick", 2))
	if style != 1:
		ci.draw_line(center + Vector2(-gap - length, 0), center + Vector2(-gap, 0), col, thick)
		ci.draw_line(center + Vector2(gap, 0), center + Vector2(gap + length, 0), col, thick)
		ci.draw_line(center + Vector2(0, -gap - length), center + Vector2(0, -gap), col, thick)
		ci.draw_line(center + Vector2(0, gap), center + Vector2(0, gap + length), col, thick)
	if style != 0:
		ci.draw_circle(center, thick * 0.5 + 0.5, col)
