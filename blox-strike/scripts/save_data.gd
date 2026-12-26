class_name SaveData
extends RefCounted
## Local profile: gold, owned items, equipped loadout, settings, stats.
## Stored in user://save.json. Server sync comes with the backend step.

const PATH := "user://save.json"
const START_GOLD := 1000

static var _data: Dictionary = {}
static var _loaded := false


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


static func _defaults() -> Dictionary:
	return {
		"nick": "Player",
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
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(_data, "\t"))


static func owns(id: String) -> bool:
	return id in get_value("owned", [])


static func buy(id: String) -> bool:
	var item := Catalog.get_item(id)
	if item.is_empty() or owns(id):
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
	return true


static func add_gold(amount: int) -> void:
	set_value("gold", int(get_value("gold", 0)) + amount)


static func equip(slot: String, id: String) -> void:
	var equipped: Dictionary = (get_value("equipped", {}) as Dictionary).duplicate()
	equipped[slot] = id
	set_value("equipped", equipped)
