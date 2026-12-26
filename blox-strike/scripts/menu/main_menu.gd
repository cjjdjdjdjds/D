class_name MainMenu
extends Control
## Main menu: a sidebar with sections on the left, the section content on the right.
## "Играть" emits play_requested; the game then shows the PC / Mobile choice.

signal play_requested

const SECTIONS := ["Играть", "Профиль", "Инвентарь", "Магазин", "Настройки"]
const SIDEBAR_W := 230.0

var _panel: VBoxContainer
var _current := 0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.06, 0.08, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var side := VBoxContainer.new()
	side.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	side.offset_left = 16.0
	side.offset_top = 16.0
	side.offset_right = SIDEBAR_W
	side.offset_bottom = -16.0
	side.add_theme_constant_override("separation", 10)
	add_child(side)

	var title := Label.new()
	title.text = "BLOX STRIKE"
	title.add_theme_font_size_override("font_size", 26)
	side.add_child(title)
	for i in SECTIONS.size():
		var b := Button.new()
		b.text = SECTIONS[i]
		b.custom_minimum_size = Vector2(0, 56)
		b.add_theme_font_size_override("font_size", 20)
		b.pressed.connect(_open.bind(i))
		side.add_child(b)

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = SIDEBAR_W + 32.0
	panel.offset_top = 16.0
	panel.offset_right = -16.0
	panel.offset_bottom = -16.0
	add_child(panel)
	var scroll := ScrollContainer.new()
	panel.add_child(scroll)
	_panel = VBoxContainer.new()
	_panel.custom_minimum_size = Vector2(400, 0)
	_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_panel.add_theme_constant_override("separation", 12)
	scroll.add_child(_panel)
	_open(0)
	TouchUI.attach(self)


func _open(index: int) -> void:
	_current = index
	for child in _panel.get_children():
		child.queue_free()
	_header(SECTIONS[index])
	match index:
		0: _section_play()
		1: _section_profile()
		2: _section_inventory()
		3: _section_shop()
		4: _section_settings()


func _header(text: String) -> void:
	var h := Label.new()
	h.text = text
	h.add_theme_font_size_override("font_size", 28)
	_panel.add_child(h)
	var gold := Label.new()
	gold.text = "Голда: %d" % int(SaveData.get_value("gold", 0))
	gold.add_theme_font_size_override("font_size", 18)
	gold.add_theme_color_override("font_color", Color(1.0, 0.82, 0.3))
	_panel.add_child(gold)


func _text(text: String, size := 18) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_panel.add_child(l)


func _button(text: String, enabled := true) -> Button:
	var b := Button.new()
	b.text = text
	b.disabled = not enabled
	b.custom_minimum_size = Vector2(0, 52)
	b.add_theme_font_size_override("font_size", 18)
	_panel.add_child(b)
	return b


func _section_play() -> void:
	_text("Командный бой 2 на 2. Карта: склад (увеличенная).")
	_text("Онлайн-комнаты подключатся вместе с сервером. Пока игра идёт против ботов.", 15)
	var b := _button("В бой")
	b.pressed.connect(_on_play_pressed)


func _on_play_pressed() -> void:
	play_requested.emit()


func _section_profile() -> void:
	var stats: Dictionary = SaveData.get_value("stats", {})
	_text("ID игрока: %s" % SaveData.get_uid())
	_text("Ник: %s" % SaveData.get_value("nick", "Player"))
	_text("Убийства: %d    Смерти: %d    Победы: %d" % [
		int(stats.get("kills", 0)), int(stats.get("deaths", 0)), int(stats.get("wins", 0))])
	_text("Новый ник (до 16 символов):", 16)
	var edit := LineEdit.new()
	edit.placeholder_text = "Введите ник"
	edit.text = str(SaveData.get_value("nick", "Player"))
	edit.max_length = 16
	edit.custom_minimum_size = Vector2(0, 48)
	_panel.add_child(edit)
	var b := _button("Сохранить ник")
	b.pressed.connect(_on_nick_save.bind(edit))


func _on_nick_save(edit: LineEdit) -> void:
	if SaveData.set_nick(edit.text):
		_open(_current)


func _section_inventory() -> void:
	var equipped: Dictionary = SaveData.get_value("equipped", {})
	for slot in Catalog.SLOTS:
		_text(Catalog.SLOTS[slot], 22)
		for item in Catalog.by_slot(slot):
			if not SaveData.owns(item["id"]):
				continue
			var is_equipped: bool = equipped.get(slot, "") == item["id"]
			var label: String = item["name"] + (" (в руках)" if is_equipped else "")
			var b := _button(label, not is_equipped)
			b.pressed.connect(_on_equip_pressed.bind(slot, item["id"]))


func _on_equip_pressed(slot: String, id: String) -> void:
	SaveData.equip(slot, id)
	_open(_current)


func _section_shop() -> void:
	for slot in Catalog.SLOTS:
		_text(Catalog.SLOTS[slot], 22)
		for item in Catalog.by_slot(slot):
			if SaveData.owns(item["id"]):
				_text("%s — куплено" % item["name"], 16)
				continue
			if Catalog.is_market(item):
				_text("%s — только на рынке (цену задают игроки)" % item["name"], 16)
				continue
			var can := int(SaveData.get_value("gold", 0)) >= int(item["price"])
			var b := _button("%s — %d голды" % [item["name"], item["price"]], can)
			b.pressed.connect(_on_buy_pressed.bind(item["id"]))


func _on_buy_pressed(id: String) -> void:
	SaveData.buy(id)
	_open(_current)


func _section_settings() -> void:
	var s: Dictionary = SaveData.get_value("settings", {})
	_text("Чувствительность мыши / обзора")
	var sens := HSlider.new()
	sens.min_value = 0.2
	sens.max_value = 3.0
	sens.step = 0.05
	sens.value = float(s.get("sensitivity", 1.0))
	sens.custom_minimum_size = Vector2(0, 36)
	sens.value_changed.connect(_on_setting_changed.bind("sensitivity"))
	_panel.add_child(sens)
	_text("Громкость")
	var vol := HSlider.new()
	vol.min_value = 0.0
	vol.max_value = 1.0
	vol.step = 0.05
	vol.value = float(s.get("volume", 0.8))
	vol.custom_minimum_size = Vector2(0, 36)
	vol.value_changed.connect(_on_setting_changed.bind("volume"))
	_panel.add_child(vol)


func _on_setting_changed(value: float, key: String) -> void:
	var s: Dictionary = SaveData.get_value("settings", {})
	s[key] = value
	SaveData.set_value("settings", s)
