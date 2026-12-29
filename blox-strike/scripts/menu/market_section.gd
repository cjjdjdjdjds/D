class_name MarketSection
extends RefCounted
## Skins: the shop's list of market skins, the market view of one skin (sales between
## players), and the inventory's skin grid with its small menu. Views are built into the
## content panel of MainMenu.
## Market items (price -1 in Catalog) are sold only by players, never by the shop.

const SELL_MIN := 1
const SELL_MAX := 1000000
## What a slot holds when a skin is taken out of it.
const DEFAULT_IN_SLOT := {"melee": "knife"}


## Shop: the skins (market items) as square tiles, six in a row. Opens the market of one skin.
static func skins(panel: Node, menu: MainMenu) -> void:
	var grid := MarketSection.grid(panel)
	for item in Catalog.ITEMS:
		if not Catalog.is_market(item):
			continue
		MarketSection.tile(grid, item, menu.open_market.bind(str(item["id"])))


## One square tile: a white frame, the 3D preview on top and the name under it (like the mock-up).
static func tile(parent: Node, item: Dictionary, pressed: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(124, 136)
	b.text = ""
	b.add_theme_stylebox_override("normal", _frame(Color(0.10, 0.10, 0.12)))
	b.add_theme_stylebox_override("hover", _frame(Color(0.16, 0.16, 0.19)))
	b.add_theme_stylebox_override("pressed", _frame(Color(0.22, 0.22, 0.26)))
	b.add_theme_stylebox_override("focus", _frame(Color(0.10, 0.10, 0.12)))
	parent.add_child(b)
	b.pressed.connect(pressed)
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 2)
	b.add_child(box)
	var preview := ItemPreview.new()
	preview.setup(str(item.get("model", "")), Vector2(112, 92))
	box.add_child(preview)
	var name_label := _label(box, str(item.get("name", "")), 14)
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return b


static func _frame(bg: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_border_width_all(2)
	sb.border_color = Color.WHITE
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


static func grid(panel: Node) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	panel.add_child(grid)
	return grid


## Market view of one skin: preview and name on the left, sales of players on the right.
static func market_body(panel: Node, menu: MainMenu, item_id: String) -> void:
	var item := Catalog.get_item(item_id)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 24)
	panel.add_child(row)

	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(260, 0)
	row.add_child(left)
	var preview := ItemPreview.new()
	preview.setup(str(item.get("model", "")))
	left.add_child(preview)
	_label(left, str(item.get("name", "")), 24)
	_button(left, "Назад", true).pressed.connect(menu.back_to_section)
	# Sell form: only with the item in the inventory; otherwise the button is grey and off
	_button(left, "Продать", SaveData.owns(item_id)).pressed.connect(_open_sell.bind(menu, item_id))

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 10)
	row.add_child(right)
	var status := _label(right, "Загрузка…", 16)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 8)
	right.add_child(list)
	_button(right, "Обновить", true).pressed.connect(_load_listings.bind(item_id, menu, list, status))
	_load_listings(item_id, menu, list, status)


static func _open_sell(menu: MainMenu, item_id: String) -> void:
	menu.open_view("Продажа", MarketSection.sell_body.bind(menu, item_id))


static func _load_listings(item_id: String, menu: MainMenu, list: VBoxContainer,
		status: Label) -> void:
	status.text = "Загрузка…"
	Net.market_list(item_id, _on_listings.bind(item_id, menu, list, status))


static func _on_listings(reply: Dictionary, item_id: String, menu: MainMenu,
		list: VBoxContainer, status: Label) -> void:
	if not is_instance_valid(list):
		return  # the player has left the view
	for child in list.get_children():
		child.queue_free()
	if reply.get("type") != "ok":
		status.text = str(reply.get("message", "Не удалось загрузить продажи."))
		return
	var sales: Array = reply.get("listings", [])
	status.text = "Продаж: %d" % sales.size() if not sales.is_empty() else "Пока нет продаж."
	var gold := int(SaveData.get_value("gold", 0))
	for sale in sales:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 12)
		list.add_child(line)
		var who := _label(line, str(sale.get("nick", "")), 18)
		who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var price := int(sale.get("price", 0))
		var price_label := _label(line, "%d" % price, 18)
		price_label.autowrap_mode = TextServer.AUTOWRAP_OFF  # one line: digits must not wrap downwards
		price_label.add_theme_color_override("font_color", Color(1.0, 0.82, 0.3))
		var listing_id := str(sale.get("id", ""))
		if bool(sale.get("mine", false)):
			_button(line, "Снять", true).pressed.connect(
				_cancel.bind(listing_id, item_id, menu, status))
		else:
			var buy := _button(line, "Купить", gold >= price)
			buy.pressed.connect(_buy.bind(listing_id, item_id, menu, status))


static func _buy(listing_id: String, item_id: String, menu: MainMenu, status: Label) -> void:
	if Net.logged_in_as == "":
		status.text = "Войдите в аккаунт, чтобы покупать."
		return
	status.text = "Покупаем…"
	Net.market_buy(listing_id, _on_trade.bind(item_id, menu, status))


static func _cancel(listing_id: String, item_id: String, menu: MainMenu, status: Label) -> void:
	status.text = "Снимаем с продажи…"
	Net.market_cancel(listing_id, _on_trade.bind(item_id, menu, status))


static func _on_trade(reply: Dictionary, item_id: String, menu: MainMenu, status: Label) -> void:
	if reply.get("type") == "ok":
		menu.open_market(item_id)  # rebuild: new gold, new list
	elif is_instance_valid(status):
		status.text = str(reply.get("message", "Не получилось."))


## Inventory: the owned skins as square tiles. Pressing one opens a small menu under the grid:
## "Применить" (or "Снять" when it is in hand) and "Рынок" (the market of this skin).
static func inventory_skins(panel: Node, menu: MainMenu) -> void:
	var owned: Array = []
	for item in Catalog.ITEMS:
		if Catalog.is_market(item) and SaveData.owns(str(item["id"])):
			owned.append(item)
	if owned.is_empty():
		_label(panel, "Скинов пока нет.", 18)
		return
	var grid := MarketSection.grid(panel)
	var detail := VBoxContainer.new()
	detail.add_theme_constant_override("separation", 10)
	panel.add_child(detail)
	for item in owned:
		MarketSection.tile(grid, item, _select_skin.bind(str(item["id"]), detail, menu))


static func _select_skin(item_id: String, detail: VBoxContainer, menu: MainMenu) -> void:
	var was_open := str(detail.get_meta("skin", "")) == item_id
	for child in detail.get_children():
		child.queue_free()
	detail.set_meta("skin", "" if was_open else item_id)
	if was_open:
		return
	var item := Catalog.get_item(item_id)
	var equipped: Dictionary = SaveData.get_value("equipped", {})
	var in_hand: bool = equipped.get(str(item.get("slot", "")), "") == item_id
	_label(detail, str(item.get("name", "")), 20)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	detail.add_child(row)
	var apply := _button(row, "Снять" if in_hand else "Применить", true)
	apply.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	apply.pressed.connect(_toggle_hand.bind(item, in_hand, menu))
	var market := _button(row, "Рынок", true)
	market.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	market.pressed.connect(menu.open_market.bind(item_id))


## Puts the skin in its slot, or takes it out (the slot falls back to its default item).
static func _toggle_hand(item: Dictionary, in_hand: bool, menu: MainMenu) -> void:
	var slot := str(item.get("slot", ""))
	var id := str(item.get("id", ""))
	SaveData.equip(slot, DEFAULT_IN_SLOT.get(slot, "") if in_hand else id)
	menu.back_to_section()


## Sell form: price field and the "Продать" button. Needs the item in the inventory.
static func sell_body(panel: Node, menu: MainMenu, item_id: String) -> void:
	var item := Catalog.get_item(item_id)
	_label(panel, "Продажа: %s" % item.get("name", ""), 22)
	_label(panel, "Цена, голда (от %d до %d)" % [SELL_MIN, SELL_MAX], 16)
	var edit := LineEdit.new()
	edit.placeholder_text = "Например, 1500"
	edit.custom_minimum_size = Vector2(0, 48)
	edit.max_length = 7
	edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	edit.text_changed.connect(_digits_only.bind(edit))
	panel.add_child(edit)
	var status := _label(panel, "", 16)
	_button(panel, "Продать", true).pressed.connect(_on_sell.bind(item_id, edit, menu, status))
	_button(panel, "Отмена", true).pressed.connect(menu.back_to_section)


static func _digits_only(text: String, edit: LineEdit) -> void:
	var clean := ""
	for i in text.length():
		if text[i].is_valid_int():
			clean += text[i]
	if clean != text:
		edit.text = clean
		edit.caret_column = clean.length()


static func _on_sell(item_id: String, edit: LineEdit, menu: MainMenu, status: Label) -> void:
	if not SaveData.owns(item_id):
		status.text = "Этого оружия нет в инвентаре."
		return
	if Net.logged_in_as == "":
		status.text = "Войдите в аккаунт, чтобы продавать."
		return
	var text := edit.text.strip_edges()
	var price := int(text) if text.is_valid_int() else 0
	if price < SELL_MIN or price > SELL_MAX:
		status.text = "Введите цену от %d до %d." % [SELL_MIN, SELL_MAX]
		return
	status.text = "Выставляем на рынок…"
	Net.market_sell(item_id, price, _on_sold.bind(menu, status))


static func _on_sold(reply: Dictionary, menu: MainMenu, status: Label) -> void:
	if reply.get("type") == "ok":
		menu.back_to_section()  # the item is gone from the inventory until it is sold or taken back
	elif is_instance_valid(status):
		status.text = str(reply.get("message", "Не получилось выставить."))


static func _label(parent: Node, text: String, size := 18) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


static func _button(parent: Node, text: String, enabled: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.disabled = not enabled
	b.custom_minimum_size = Vector2(0, 52)
	b.add_theme_font_size_override("font_size", 18)
	parent.add_child(b)
	return b
