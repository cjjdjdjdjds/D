class_name Catalog
extends RefCounted
## Shop and inventory items. "model" is empty until the model file exists;
## the menu still lists the item, it just cannot be used in a match yet.

const ITEMS := [
	{"id": "ak47", "name": "AK-47", "slot": "primary", "price": 2700,
		"model": "res://models/ak47.glb"},
	{"id": "m4", "name": "M4A1", "slot": "primary", "price": 3100, "model": ""},
	{"id": "awp", "name": "AWP", "slot": "primary", "price": 4750, "model": ""},
	{"id": "usp", "name": "USP-S", "slot": "secondary", "price": 200, "model": ""},
	{"id": "deagle", "name": "Desert Eagle", "slot": "secondary", "price": 700, "model": ""},
	{"id": "knife", "name": "Нож", "slot": "melee", "price": 0,
		"model": "res://models/knife.glb"},
	{"id": "m9", "name": "M9 Bayonet", "slot": "melee", "price": 1500, "model": ""},
]

const SLOTS := {"primary": "Основное", "secondary": "Пистолет", "melee": "Нож"}


static func get_item(id: String) -> Dictionary:
	for item in ITEMS:
		if item["id"] == id:
			return item
	return {}


static func by_slot(slot: String) -> Array:
	var out: Array = []
	for item in ITEMS:
		if item["slot"] == slot:
			out.append(item)
	return out
