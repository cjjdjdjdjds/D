class_name Catalog
extends RefCounted
## Shop and inventory items. "scene" is the weapon scene used in a match. Firearms have
## "auto" (hold to fire), "interval" (seconds between shots), "mag" and "reload" (seconds).
## price -1 means the item is sold only by players on the market.

const ITEMS := [
	{
		"id": "ak47",
		"name": "AK-47",
		"slot": "primary",
		"price": 2700,
		"model": "res://models/ak47.glb",
		"scene": "res://scenes/weapons/ak47.tscn",
		"auto": true,
		"interval": 0.1,
		"mag": 30,
		"reload": 2.4,
	},
	{
		"id": "m4",
		"name": "M4A1",
		"slot": "primary",
		"price": 2900,
		"model": "res://models/m4.glb",
		"scene": "res://scenes/weapons/m4.tscn",
		"auto": true,
		"interval": 0.09,
		"mag": 30,
		"reload": 2.2,
	},
	{
		"id": "awp",
		"name": "AWP",
		"slot": "primary",
		"price": 4750,
		"model": "res://models/awp.glb",
		"scene": "res://scenes/weapons/awp.tscn",
		"auto": false,
		"interval": 1.2,
		"mag": 10,
		"reload": 3.4,
	},
	{
		"id": "usp",
		"name": "USP-S",
		"slot": "secondary",
		"price": 200,
		"model": "res://models/usp.glb",
		"scene": "res://scenes/weapons/usp.tscn",
		"auto": false,
		"interval": 0.18,
		"mag": 12,
		"reload": 2.0,
	},
	{
		"id": "deagle",
		"name": "Desert Eagle",
		"slot": "secondary",
		"price": 700,
		"model": "res://models/deagle.glb",
		"scene": "res://scenes/weapons/deagle.tscn",
		"auto": false,
		"interval": 0.3,
		"mag": 7,
		"reload": 2.2,
	},
	{
		"id": "knife",
		"name": "Нож",
		"slot": "melee",
		"price": 0,
		"model": "res://models/knife.glb",
		"scene": "res://scenes/weapons/knife.tscn",
	},
	{
		"id": "m9",
		"name": "Нож M9 Bayonet",
		"slot": "melee",
		"price": -1,  # a knife skin: it replaces the knife in the melee slot
		"model": "res://models/m9.glb",
		"scene": "res://scenes/weapons/m9.tscn",
	},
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


## Guns with a shop price (not knives, not market items): the list offered after a death.
static func priced_guns() -> Array:
	var out: Array = []
	for item in ITEMS:
		if int(item.get("price", 0)) > 0 and str(item.get("slot", "")) != "melee":
			out.append(item)
	return out


static func by_slot(slot: String) -> Array:
	var out: Array = []
	for item in ITEMS:
		if item["slot"] == slot:
			out.append(item)
	return out
