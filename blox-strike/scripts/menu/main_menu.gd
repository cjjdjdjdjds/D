class_name MainMenu
extends Control
## Main menu: a sidebar with sections on the left, the section content on the right.
## "Играть" emits play_requested; the game then shows the PC / Mobile choice.
## Market views (skins, sales, selling) are built by MarketSection.

signal play_requested
## Settings-only mode (opened from the pause menu): "Назад" emits this.
signal back_requested

const SECTIONS := ["Играть", "Профиль", "Инвентарь", "Магазин", "Настройки"]
const SIDEBAR_W := 230.0

var settings_only := false
var _panel: VBoxContainer
var _current := 0
var _queued_mode := ""  # "" when not in a queue, else "team" or "duel"
var _queue_msg := ""
var _queue_label: Label


func _ready() -> void:
	_fit_to_window()
	get_viewport().size_changed.connect(_fit_to_window)
	get_viewport().size_changed.connect(queue_redraw)
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.06, 0.08, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	if settings_only:
		_build_settings_only()
		return

	var side := VBoxContainer.new()
	side.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	side.offset_left = 16.0
	side.offset_top = 16.0
	side.offset_right = SIDEBAR_W
	side.offset_bottom = -16.0
	side.add_theme_constant_override("separation", 10)
	add_child(side)

	var title := Label.new()
	title.text = "KA STRIKE"
	title.add_theme_font_size_override("font_size", 26)
	side.add_child(title)
	for i in SECTIONS.size():
		var b := Button.new()
		b.text = SECTIONS[i]
		b.custom_minimum_size = Vector2(0, 56)
		b.add_theme_font_size_override("font_size", 20)
		b.pressed.connect(_open.bind(i))
		side.add_child(b)

	if Net.is_admin:
		var admin_btn := Button.new()
		admin_btn.text = "Админ"
		admin_btn.custom_minimum_size = Vector2(0, 56)
		admin_btn.add_theme_font_size_override("font_size", 20)
		admin_btn.pressed.connect(_open_admin)
		side.add_child(admin_btn)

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
	Net.event.connect(_on_net_event)
	Net.refresh_wallet()  # gold and items may have changed through a trade on another device


## Only the settings page, full window, with a back button (pause menu in training).
func _build_settings_only() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 32.0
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
	open_view("Настройки", Callable(self, "_section_body").bind(4))
	var back := _button("Назад в игру")
	back.pressed.connect(func() -> void: back_requested.emit())


func _open(index: int) -> void:
	_current = index
	open_view(SECTIONS[index], Callable(self, "_section_body").bind(index))


## Builder for a section; open_view passes the content panel first, then the bound index.
func _section_body(_content: Node, index: int) -> void:
	match index:
		0: _section_play()
		1: _section_profile()
		2: _section_inventory()
		3: _section_shop()
		4: _section_settings()


## Shows a view in the content area: a title, the gold, and what the builder adds.
func open_view(title: String, builder: Callable) -> void:
	for child in _panel.get_children():
		child.queue_free()
	_header(title)
	builder.call(_panel)


## Back to the section that was open (Shop or Inventory), rebuilt with fresh data.
func back_to_section() -> void:
	_open(_current)


## Admin panel: only for admin accounts (the server refuses the requests of others).
func _open_admin() -> void:
	open_view("Админ", Callable(AdminSection, "build").bind(self))


func open_market(item_id: String) -> void:
	var item := Catalog.get_item(item_id)
	open_view(str(item.get("name", "Рынок")),
			MarketSection.market_body.bind(self, item_id))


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


func _text(text: String, size := 18) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_panel.add_child(l)
	return l


func _button(text: String, enabled := true) -> Button:
	var b := Button.new()
	b.text = text
	b.disabled = not enabled
	b.custom_minimum_size = Vector2(0, 52)
	b.add_theme_font_size_override("font_size", 18)
	_panel.add_child(b)
	return b


func _section_play() -> void:
	_text("Онлайн на карте «Склад». Голда за убийства и победы.")
	if Net.logged_in_as == "":
		_text("Чтобы играть онлайн, войдите в аккаунт.", 15)
		_button("Команда 2 на 2", false)
		_button("Дуэль 1 на 1", false)
	else:
		_mode_button("team", "Команда 2 на 2")
		_mode_button("duel", "Дуэль 1 на 1")
		_queue_label = _text(_queue_text(), 16)
	_text("Тренировка: полигон с ящиками, без онлайна.", 15)
	var b := _button("Тренировка")
	b.pressed.connect(_on_play_pressed)


func _mode_button(mode: String, title: String) -> void:
	var b := _button("Выйти из очереди" if _queued_mode == mode else title)
	b.pressed.connect(_on_queue_pressed.bind(mode))


func _queue_text() -> String:
	return "В очереди..." if _queued_mode != "" else _queue_msg


func _on_queue_pressed(mode: String) -> void:
	if _queued_mode == mode:
		_queued_mode = ""
		Net.request({"type": "leave_queue"}, _on_queue_reply)
	else:
		if _queued_mode != "":
			Net.request({"type": "leave_queue"}, _on_queue_reply)
		_queued_mode = mode
		_queue_msg = ""
		Net.request({"type": "queue", "mode": mode}, _on_queue_reply)
	_open(_current)


func _on_queue_reply(reply: Dictionary) -> void:
	if reply.get("type") == "error":
		_queued_mode = ""
		_queue_msg = str(reply.get("message", "Не удалось начать поиск."))
		if _current == 0:
			_open(0)


func _on_net_event(msg: Dictionary) -> void:
	if msg.get("type") == "queued" and _queued_mode != "" and is_instance_valid(_queue_label):
		_queue_label.text = "В очереди: %d из %d" % [int(msg.get("count", 0)), int(msg.get("need", 4))]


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
	if Net.logged_in_as != "":
		var out := _button("Выйти из аккаунта")
		out.pressed.connect(_on_logout_pressed)


## Forgets this device's sign-in and returns to the sign-in screen.
func _on_logout_pressed() -> void:
	Net.logout()
	get_tree().reload_current_scene()


func _on_nick_save(edit: LineEdit) -> void:
	if SaveData.set_nick(edit.text):
		_open(_current)


func _section_inventory() -> void:
	MarketSection.inventory_skins(_panel, self)


func _section_shop() -> void:
	MarketSection.skins(_panel, self)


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
	_section_crosshair()
	_section_arms()


## Arms: position X, Y, Z (metres) with a live preview of the view in the game.
func _section_arms() -> void:
	_text("Руки", 22)
	var preview := Arms.preview(Vector2(260, 200))
	_panel.add_child(preview)
	var a: Dictionary = (SaveData.get_value("settings", {}) as Dictionary).get("arms", {})
	for axis in ["x", "y", "z"]:
		_text("Положение %s" % axis.to_upper(), 16)
		var slider := HSlider.new()
		slider.min_value = -Arms.RANGE
		slider.max_value = Arms.RANGE
		slider.step = 0.01
		slider.value = float(a.get(axis, 0.0))
		slider.custom_minimum_size = Vector2(0, 36)
		slider.value_changed.connect(_on_arms_changed.bind(axis, preview))
		_panel.add_child(slider)


func _on_arms_changed(value: float, axis: String, preview: SubViewportContainer) -> void:
	var s: Dictionary = SaveData.get_value("settings", {})
	var a: Dictionary = (s.get("arms", {}) as Dictionary).duplicate()
	a[axis] = snappedf(value, 0.01)
	s["arms"] = a
	SaveData.set_value("settings", s)
	Arms.update_preview(preview)


func _section_crosshair() -> void:
	_text("Прицел", 22)
	var preview := Crosshair.new()
	preview.preview = true
	preview.custom_minimum_size = Vector2(220, 220)
	_panel.add_child(preview)
	var cfg := Crosshair.config()
	var style := OptionButton.new()
	for name in Crosshair.STYLE_NAMES:
		style.add_item(name)
	style.select(int(cfg["style"]))
	style.item_selected.connect(_on_crosshair_changed.bind("style", preview))
	_panel.add_child(style)
	var color := OptionButton.new()
	for name in Crosshair.COLOR_NAMES:
		color.add_item(name)
	color.select(int(cfg["color"]))
	color.item_selected.connect(_on_crosshair_changed.bind("color", preview))
	_panel.add_child(color)
	_crosshair_slider("Размер", "size", 2, 20, cfg, preview)
	_crosshair_slider("Отступ от центра", "gap", 0, 20, cfg, preview)
	_crosshair_slider("Толщина", "thick", 1, 6, cfg, preview)


func _crosshair_slider(title: String, key: String, lo: float, hi: float, cfg: Dictionary,
		preview: Control) -> void:
	_text(title, 16)
	var slider := HSlider.new()
	slider.min_value = lo
	slider.max_value = hi
	slider.step = 1.0
	slider.value = float(cfg[key])
	slider.custom_minimum_size = Vector2(0, 36)
	slider.value_changed.connect(_on_crosshair_changed.bind(key, preview))
	_panel.add_child(slider)


func _on_crosshair_changed(value: float, key: String, preview: Control) -> void:
	var s: Dictionary = SaveData.get_value("settings", {})
	var c: Dictionary = (s.get("crosshair", {}) as Dictionary).duplicate()
	c[key] = int(value)
	s["crosshair"] = c
	SaveData.set_value("settings", s)
	preview.queue_redraw()


func _on_setting_changed(value: float, key: String) -> void:
	var s: Dictionary = SaveData.get_value("settings", {})
	s[key] = value
	SaveData.set_value("settings", s)


## Root screens get an explicit size equal to the window. Anchors alone left the menu at
## zero size under a CanvasLayer, so the background and sections were not drawn.
func _fit_to_window() -> void:
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	size = get_viewport_rect().size
	queue_redraw()


## The background is drawn directly, so it shows even if child layout is wrong.
func _draw() -> void:
	draw_rect(get_viewport_rect(), Color(0.05, 0.06, 0.08, 1.0))
