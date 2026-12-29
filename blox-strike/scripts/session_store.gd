class_name SessionStore
extends RefCounted
## "Remember me": the login and a random token from the server, kept apart from the
## profile (SaveData replaces its whole data on every server profile). Only the token
## is stored, never the password.

const PATH := "user://session.cfg"


static func save(login: String, token: String) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("session", "login", login)
	cfg.set_value("session", "token", token)
	cfg.save(PATH)


## {} when nothing is remembered, else {"login", "token"}.
static func load_saved() -> Dictionary:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return {}
	var login := str(cfg.get_value("session", "login", ""))
	var token := str(cfg.get_value("session", "token", ""))
	if login == "" or token == "":
		return {}
	return {"login": login, "token": token}


static func clear() -> void:
	if FileAccess.file_exists(PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
