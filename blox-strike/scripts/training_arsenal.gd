class_name TrainingArsenal
extends Control
## Training only: every weapon for free, to try them. A tile puts the weapon into its slot.
## B or "Закрыть" closes it.

signal picked(item: Dictionary)
signal closed


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.0, 0.0, 0.55)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)

	var title := Label.new()
	title.text = "Оружие — тренировка, бесплатно"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 24)
	box.add_child(title)

	var grid := MarketSection.grid(box)
	for item in Catalog.ITEMS:
		if str(item.get("scene", "")) == "":
			continue
		MarketSection.tile(grid, item, _on_tile.bind(item))

	var close := Button.new()
	close.text = "Закрыть"
	close.custom_minimum_size = Vector2(0, 46)
	close.pressed.connect(_close)
	box.add_child(close)


func _on_tile(item: Dictionary) -> void:
	picked.emit(item)


func _close() -> void:
	closed.emit()
