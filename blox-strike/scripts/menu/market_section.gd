class_name MarketSection
extends RefCounted
## The shop's skins and the market (sales between players), and selling from the inventory.
## Views are built into the content panel of MainMenu. Market items (price -1 in Catalog)
## are sold only by players: the shop lists them as skins, the inventory offers "Продать".

const SELL_MIN := 1
const SELL_MAX := 1000000


## Shop: the list of skins (market items). Opens the market of one skin.
static func skins(panel: Node, menu: MainMenu) -> void:
	_label(panel, "Скины", 22)
	for item in Catalog.ITEMS:
		if not Catalog.is_market(item):
			continue
		var b := _button(panel, "%s — продажи игроков" % item["name"], true)
		b.pressed.connect(menu.open_market.bind(str(item["id"])))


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
	_label(left, "Цену задают игроки", 15)
	_button(left, "Назад", true).pressed.connect(menu.back_to_section)

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 10)
	row.add_child(right)
	_label(right, "Продажи игроков", 22)
	var status := _label(right, "Загрузка…", 16)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 8)
	right.add_child(list)
	_button(right, "Обновить", true).pressed.connect(_load_listings.bind(item_id, menu, list, status))
	_load_listings(item_id, menu, list, status)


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
		_label(line, "%d" % price, 18).add_theme_color_override("font_color", Color(1.0, 0.82, 0.3))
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


## Inventory: the item menu of a market item. "В руки", "Продать" above "Отмена".
static func item_body(panel: Node, menu: MainMenu, item_id: String) -> void:
	var item := Catalog.get_item(item_id)
	var preview := ItemPreview.new()
	preview.setup(str(item.get("model", "")))
	panel.add_child(preview)
	_label(panel, str(item.get("name", "")), 24)
	var equipped: Dictionary = SaveData.get_value("equipped", {})
	var in_hand: bool = equipped.get(str(item.get("slot", "")), "") == item_id
	if not in_hand:
		_button(panel, "В руки", true).pressed.connect(_equip.bind(item, menu))
	var owned := SaveData.owns(item_id)
	var sell := _button(panel, "Продать", owned)
	sell.pressed.connect(menu.open_view.bind(str(item.get("name", "")),
			MarketSection.sell_body.bind(menu, item_id)))
	_button(panel, "Отмена", true).pressed.connect(menu.back_to_section)


static func _equip(item: Dictionary, menu: MainMenu) -> void:
	SaveData.equip(str(item.get("slot", "")), str(item.get("id", "")))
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
