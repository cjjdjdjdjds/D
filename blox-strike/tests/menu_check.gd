extends SceneTree
## Headless smoke test for the main menu and the shop / equip logic.
## Prints MENUCHECK OK/FAIL lines; quits with exit code 1 on any failure.

var _frames := 0
var _fail := 0
var _menu: MainMenu


func _check(ok: bool, msg: String) -> void:
	print("MENUCHECK %s %s" % ["OK" if ok else "FAIL", msg])
	if not ok:
		_fail += 1


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 1:
		_menu = MainMenu.new()
		root.add_child(_menu)
		return false
	if _frames == 2:
		for i in MainMenu.SECTIONS.size():
			_menu._open(i)
			_check(_menu._panel.get_child_count() > 1, "section %s has content" % MainMenu.SECTIONS[i])
		SaveData.set_value("gold", 1000)
		SaveData.set_value("owned", ["ak47", "knife"])
		_check(SaveData.buy("usp"), "buy usp for 200")
		_check(int(SaveData.get_value("gold", 0)) == 800, "gold is 800 after usp")
		_check(not SaveData.buy("awp"), "awp (4750) not affordable with 800")
		_check(not SaveData.buy("usp"), "cannot buy usp twice")
		SaveData.equip("secondary", "usp")
		_check((SaveData.get_value("equipped", {}) as Dictionary).get("secondary", "") == "usp",
			"usp equipped as secondary")
		_check(Catalog.is_market(Catalog.get_item("m9")), "m9 is market-only")
		_check(not SaveData.buy("m9"), "m9 cannot be bought in the shop")
		_check(SaveData.get_uid().length() == 8, "player id is 8 digits")
		_check(SaveData.set_nick("  Ivan  ") and SaveData.get_value("nick", "") == "Ivan",
			"nick is saved and trimmed")
		_check(not SaveData.set_nick("   "), "empty nick rejected")
		_check_login()
		_check_weapons()
		_check_match()
		_check_market()
		print("MENUCHECK DONE fails=%d" % _fail)
		quit(1 if _fail > 0 else 0)
		return true
	return false


func _check_login() -> void:
	var server := ServerClient.new()
	root.add_child(server)
	var login := LoginScreen.new()
	login.setup(server)
	root.add_child(login)
	_check(login._buttons.size() == 3, "login screen has login / register / offline buttons")
	login._login.text = "ab"
	login._pass.text = "secret1"
	login._on_login_pressed()
	_check(login._status.text.contains("от 3"), "short login rejected on device")
	login._login.text = "player_1"
	login._pass.text = "123"
	login._on_register_pressed()
	_check(login._status.text.contains("от 6"), "short password rejected on device")
	_check(server._queue.is_empty(), "invalid input sends nothing to the server")
	# Server profile replaces the local one and is exported back for upload
	SaveData.apply_remote({"nick": "Server", "gold": 4321, "owned": ["ak47"], "uid": "12345678"})
	_check(int(SaveData.get_value("gold", 0)) == 4321, "server profile applied (gold)")
	_check(SaveData.get_uid() == "12345678", "server uid applied")
	_check(int(SaveData.export_profile().get("gold", 0)) == 4321, "profile exported for upload")
	server.free()
	login.free()


func _check_weapons() -> void:
	for item in Catalog.ITEMS:
		if str(item.get("scene", "")) == "":
			continue
		var id: String = item["id"]
		_check(ResourceLoader.exists(item["scene"]), "%s scene exists" % id)
		var node := (load(item["scene"]) as PackedScene).instantiate() as WeaponAnimator
		root.add_child(node)
		var player := node.get_node("AnimationPlayer") as AnimationPlayer
		_check(player.has_animation("draw") and player.has_animation("attack"),
			"%s has draw and attack clips" % id)
		if item["slot"] == "melee":
			_check(player.has_animation("flip") and player.has_animation("inspect"),
				"%s has knife flip and inspect" % id)
		else:
			_check(player.has_animation("reload") and player.has_animation("fire"),
				"%s has reload and fire clips" % id)
		_check(int(item.get("mag", 1)) > 0 or item["slot"] == "melee", "%s has a magazine size" % id)
		node.free()


func _check_match() -> void:
	var holder := Node3D.new()
	root.add_child(holder)
	MatchMap.build(holder)
	var bodies := 0
	for c in holder.get_children():
		if c is StaticBody3D:
			bodies += 1
	_check(bodies > 60, "warehouse map has floor, walls, crates and containers (%d bodies)" % bodies)
	var remote := RemotePlayer.new()
	root.add_child(remote)
	remote.setup("12345678", "Ivan", 1, Vector3(0, 0, 30))
	var tagged := false
	for c in remote.get_children():
		if c is StaticBody3D and c.has_meta("uid") and c.get_meta("uid") == "12345678":
			tagged = true
	_check(tagged, "remote player collider carries its uid for hits")
	Session.info = {"spawn": [1.0, 2.0, 3.0]}
	_check(Session.in_match() and Session.spawn_point() == Vector3(1, 2, 3), "session spawn point")
	Session.clear()
	_check(not Session.in_match(), "session cleared")
	SaveData.apply_wallet(777, ["ak47", "knife"])
	_check(int(SaveData.get_value("gold", 0)) == 777, "server wallet applied")
	holder.free()
	remote.free()


func _check_market() -> void:
	_check(Catalog.priced_guns().size() == 5, "five guns can be bought during a match")
	for path in Sfx.GUNSHOTS + Sfx.RELOADS + Sfx.HITS + Sfx.STEPS:
		_check(ResourceLoader.exists(path), "sound file exists: %s" % path)
	var m9 := Catalog.get_item("m9")
	_check(Catalog.is_market(m9), "m9 is a market item")
	_check(ResourceLoader.exists(str(m9["model"])), "m9 model exists")
	var preview := ItemPreview.new()
	preview.setup(str(m9["model"]))
	root.add_child(preview)
	_check(preview.get_child_count() == 1, "m9 preview has its viewport")
	preview.free()
	var buy := BuyMenu.new()
	root.add_child(buy)
	_check(not buy.visible, "buy menu hidden while alive")
	buy.open(12.0)
	_check(buy.visible, "buy menu opens at the buy phase")
	buy.close()
	buy.free()
	SaveData.apply_wallet(500, ["ak47", "knife"],
		{"primary": "ak47", "secondary": "", "melee": "knife"})
	_check((SaveData.get_value("equipped", {}) as Dictionary).get("melee", "") == "knife",
		"wallet sync sets equipped slots")
