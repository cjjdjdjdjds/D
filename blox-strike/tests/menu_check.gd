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
		_check(Catalog.get_item("m9").has("price"), "m9 is in the catalog")
		_check(Catalog.get_item("m9")["price"] == 1500, "m9 price 1500")
		print("MENUCHECK DONE fails=%d" % _fail)
		quit(1 if _fail > 0 else 0)
		return true
	return false
