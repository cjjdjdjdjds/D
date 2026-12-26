class_name Catalog
extends RefCounted
## Shop and inventory items. "model" is empty until the model file exists;
## the menu still lists the item, it just cannot be used in a match yet.
## price -1 means the item is sold only by players on the market.

const ITEMS := [
	{"id": "ak47", "name": "AK-47", "slot": "primary", "price": 2700,
		"model": "res://models/ak47.glb"},
	{"id": "m4", "name": "M4A1", "slot": "primary", "price": 3100,
		"model": "res://models/m4.glb"},
	{"id": "awp", "name": "AWP", "slot": "primary", "price": 4750,
		"model": "res://models/awp.glb"},
	{"id": "usp", "name": "USP-S", "slot": "secondary", "price": 200,
		"model": "res://models/usp.glb"},
	{"id": "deagle", "name": "Desert Eagle", "slot": "secondary", "price": 700,
		"model": "res://models/deagle.glb"},
	{"id": "knife", "name": "Нож", "slot": "melee", "price": 0,
		"model": "res://models/knife.glb"},
	{"id": "m9", "name": "M9 Bayonet", "slot": "melee", "price": -1,
		"model": "res://models/m9.glb"},
]

const SLOTS := {"primary": "Основное", "secondary": "Пистолет", "melee": "Нож"}


static func get_item(id: String) -> Dictionary:
	for item in ITEMS:
		if item["id"] == id:
			return item
	return {}


## price -1 = market only: players set the price, the shop does not sell it.
static func is_market(item: Dictionary) -> bool:
	return int(item.get("price", 0)) < 0


static func by_slot(slot: String) -> Array:
	var out: Array = []
	for item in ITEMS:
		if item["slot"] == slot:
			out.append(item)
	return out
