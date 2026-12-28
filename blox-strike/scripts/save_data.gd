class_name SaveData
extends RefCounted
## Local profile: gold, owned items, equipped loadout, settings, stats.
## Stored in user://save.json. When signed in, the server holds the same profile (see ServerClient).

const PATH := "user://save.json"
const START_GOLD := 1000

static var _data: Dictionary = {}
static var _loaded := false
## Called after each local change; the server client uses it to upload the profile.
static var on_change := Callable()
## Called with the item id after a local purchase; signed-in players buy on the server.
static var on_purchase := Callable()


static func _ensure() -> void:
	if _loaded:
		return
	_loaded = true
	_data = _defaults()
	if FileAccess.file_exists(PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		if typeof(parsed) == TYPE_DICTIONARY:
			for key in parsed:
				_data[key] = parsed[key]
	if str(_data.get("uid", "")) == "":
		_data["uid"] = _new_uid()
		save()


## Random 8-digit player ID, created once per profile.
static func _new_uid() -> String:
	return str(randi_range(10000000, 99999999))


static func get_uid() -> String:
	_ensure()
	return str(_data.get("uid", ""))


## Returns false if the nick is empty after trimming.
static func set_nick(nick: String) -> bool:
	var clean := nick.strip_edges()
	if clean == "":
		return false
	set_value("nick", clean.left(16))
	return true


static func _defaults() -> Dictionary:
	return {
		"nick": "Player",
		"uid": "",
		"gold": START_GOLD,
		"owned": ["ak47", "knife"],
		"equipped": {"primary": "ak47", "secondary": "", "melee": "knife"},
		"settings": {"sensitivity": 1.0, "volume": 0.8},
		"stats": {"kills": 0, "deaths": 0, "wins": 0},
	}


static func get_value(key: String, fallback: Variant = null) -> Variant:
	_ensure()
	return _data.get(key, fallback)


static func set_value(key: String, value: Variant) -> void:
	_ensure()
	_data[key] = value
	save()


static func save() -> void:
	_write()
	if on_change.is_valid():
		on_change.call()


static func _write() -> void:
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(_data, "\t"))


## Full profile copy for upload to the server.
static func export_profile() -> Dictionary:
	_ensure()
	return _data.duplicate(true)


## Replaces the local profile with the server's copy (no upload back).
static func apply_remote(profile: Dictionary) -> void:
	_ensure()
	var merged := _defaults()
	for key in profile:
		merged[key] = profile[key]
	_data = merged
	_write()


static func owns(id: String) -> bool:
	return id in get_value("owned", [])


static func buy(id: String) -> bool:
	var item := Catalog.get_item(id)
	if item.is_empty() or owns(id) or Catalog.is_market(item):
		return false
	var gold: int = get_value("gold", 0)
	var price: int = item["price"]
	if gold < price:
		return false
	var owned: Array = (get_value("owned", []) as Array).duplicate()
	owned.append(id)
	_data["owned"] = owned
	_data["gold"] = gold - price
	save()
	if on_purchase.is_valid():
		on_purchase.call(id)
	return true


## Gold and owned items as the server reports them (purchases, trades, match rewards).
## equipped is optional: the server drops items that were sold while equipped.
static func apply_wallet(gold: int, owned: Array, equipped: Variant = null) -> void:
	_ensure()
	_data["gold"] = gold
	_data["owned"] = owned
	if typeof(equipped) == TYPE_DICTIONARY:
		_data["equipped"] = equipped
	_write()


static func add_gold(amount: int) -> void:
	set_value("gold", int(get_value("gold", 0)) + amount)


static func equip(slot: String, id: String) -> void:
	var equipped: Dictionary = (get_value("equipped", {}) as Dictionary).duplicate()
	equipped[slot] = id
	set_value("equipped", equipped)
