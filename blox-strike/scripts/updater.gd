extends Node
## In-game updates for the Android build (autoload, runs before the main scene).
##
## Every build published to GitHub Releases has the tag "build-<N>" and two files:
##   blox-strike.apk — full install (sideload once)
##   update.pck      — content pack with the newest game files
## On start the game asks GitHub for the latest release. If its build number is
## higher than the one running, a "Скачать обновление" banner appears. Tapping it
## downloads update.pck, checks its SHA-256 and stores it. The pack is loaded on
## the next start, before the main scene, so the new content is used cleanly.
## Desktop editor and web builds do not check for updates.

const REPO := "cjjdjdjdjds/D"
const API_URL := "https://api.github.com/repos/%s/releases/latest"
const PCK_NAME := "update.pck"
const PCK_PATH := "user://update.pck"
const TMP_PATH := "user://update.part"
const STATE_PATH := "user://update_state.json"
const BUILD_INFO := "res://build_info.json"
const BANNER_SIZE := Vector2(380, 56)

var base_build := 0
var installed_build := 0
var remote_build := 0

var _state := "idle"  # idle | available | downloading | ready | error
var _progress := 0.0
var _pck_url := ""
var _pck_sha := ""
var _api: HTTPRequest
var _download: HTTPRequest
var _panel: Control


func _ready() -> void:
	if OS.has_feature("editor") or OS.has_feature("web"):
		return
	# Read the APK's own build number first, before any update pack is mounted.
	base_build = _read_base_build()
	installed_build = _read_installed_build()
	if installed_build > base_build and FileAccess.file_exists(PCK_PATH):
		if not ProjectSettings.load_resource_pack(PCK_PATH, true):
			push_warning("Update pack could not be loaded: " + PCK_PATH)
	_build_ui()

	_api = HTTPRequest.new()
	add_child(_api)
	_api.request_completed.connect(_on_api_completed)
	_api.request(API_URL % REPO, ["Accept: application/vnd.github+json",
			"User-Agent: blox-strike-godot"])

	_download = HTTPRequest.new()
	add_child(_download)
	_download.request_completed.connect(_on_download_completed)


func _process(_delta: float) -> void:
	if _state == "downloading" and _download != null:
		var total := _download.get_body_size()
		if total > 0:
			_progress = float(_download.get_downloaded_bytes()) / float(total)
		_panel.queue_redraw()


func _input(event: InputEvent) -> void:
	if _panel == null or (_state != "available" and _state != "error"):
		return
	var pos := Vector2.INF
	if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		pos = (event as InputEventScreenTouch).position
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			pos = mb.position
	if pos == Vector2.INF or not _banner_rect().has_point(pos):
		return
	get_viewport().set_input_as_handled()
	_start_download()


func _on_api_completed(result: int, code: int, _headers: PackedStringArray,
		body: PackedByteArray) -> void:
	# Offline, rate-limited or no release yet: stay silent, the game still runs.
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		return
	var dict := data as Dictionary
	var tag := str(dict.get("tag_name", ""))
	if not tag.begins_with("build-"):
		return
	var assets: Array = dict.get("assets", [])
	for asset in assets:
		if asset is Dictionary and str((asset as Dictionary).get("name", "")) == PCK_NAME:
			var a := asset as Dictionary
			_pck_url = str(a.get("browser_download_url", ""))
			_pck_sha = str(a.get("digest", "")).trim_prefix("sha256:")
			remote_build = tag.trim_prefix("build-").to_int()
	if _pck_url != "" and remote_build > maxi(base_build, installed_build):
		_set_state("available")


func _start_download() -> void:
	if _state == "downloading" or _pck_url == "":
		return
	_download.download_file = TMP_PATH
	_download.request(_pck_url, ["User-Agent: blox-strike-godot"])
	_progress = 0.0
	_set_state("downloading")


func _on_download_completed(result: int, code: int, _headers: PackedStringArray,
		_body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_fail()
		return
	if _pck_sha != "" and FileAccess.get_sha256(TMP_PATH) != _pck_sha:
		DirAccess.remove_absolute(TMP_PATH)
		_fail()
		return
	if FileAccess.file_exists(PCK_PATH):
		DirAccess.remove_absolute(PCK_PATH)
	DirAccess.rename_absolute(TMP_PATH, PCK_PATH)
	installed_build = remote_build
	_save_state()
	_set_state("ready")


func _fail() -> void:
	_set_state("error")


func _set_state(s: String) -> void:
	_state = s
	if _panel != null:
		_panel.queue_redraw()


func _read_base_build() -> int:
	if not FileAccess.file_exists(BUILD_INFO):
		return 0
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(BUILD_INFO))
	if typeof(data) == TYPE_DICTIONARY:
		return int((data as Dictionary).get("build", 0))
	return 0


func _read_installed_build() -> int:
	if not FileAccess.file_exists(STATE_PATH):
		return 0
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(STATE_PATH))
	if typeof(data) == TYPE_DICTIONARY:
		return int((data as Dictionary).get("installed_build", 0))
	return 0


func _save_state() -> void:
	var f := FileAccess.open(STATE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"installed_build": installed_build}))


# --- banner UI ----------------------------------------------------------

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 30
	add_child(layer)
	_panel = Control.new()
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.draw.connect(_draw_banner)
	layer.add_child(_panel)


func _banner_rect() -> Rect2:
	var vw := _panel.get_viewport_rect().size.x
	return Rect2(Vector2((vw - BANNER_SIZE.x) * 0.5, 64.0), BANNER_SIZE)


func _banner_text() -> String:
	match _state:
		"available":
			return "Скачать обновление (сборка %d)" % remote_build
		"downloading":
			return "Загрузка обновления... %d%%" % int(_progress * 100.0)
		"ready":
			return "Обновление скачано. Перезапустите игру"
		"error":
			return "Не удалось скачать. Нажмите, чтобы повторить"
	return ""


func _draw_banner() -> void:
	if _state == "idle":
		return
	var r := _banner_rect()
	_panel.draw_rect(r, Color(0.12, 0.16, 0.22, 0.95))
	_panel.draw_rect(r, Color(1, 1, 1, 0.5), false, 2.0)
	_panel.draw_string(ThemeDB.fallback_font, r.position + Vector2(0, r.size.y * 0.62),
			_banner_text(), HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 18,
			Color(1, 1, 1, 0.95))
	if _state == "downloading":
		_panel.draw_rect(Rect2(r.position.x, r.end.y - 5.0, r.size.x * _progress, 5.0),
				Color(0.4, 0.85, 0.4))
