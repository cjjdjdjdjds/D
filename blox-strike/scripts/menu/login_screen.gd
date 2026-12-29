class_name LoginScreen
extends Control
## Sign-in screen shown before the main menu. Account = login + password (no email).
## "Играть без входа" keeps a local profile and does not sync.
## Taps reach the buttons and fields through TouchBridge (autoload), as mouse clicks.
## The buttons stay enabled while the server answers; a second request waits for the first.

signal finished

const MIN_LOGIN := 3
const MIN_PASSWORD := 6
const WAIT_TEXT := "Подключение к серверу… первый вход может занять до минуты."

var _server: ServerClient
var _login: LineEdit
var _pass: LineEdit
var _status: Label
var _buttons: Array[Button] = []
var _busy := false
var _remember: CheckBox


func setup(server: ServerClient) -> void:
	_server = server


func _ready() -> void:
	_fit_to_window()
	get_viewport().size_changed.connect(_fit_to_window)
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.06, 0.08, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(360, 0)
	box.add_theme_constant_override("separation", 12)
	center.add_child(box)

	var title := Label.new()
	title.text = "KA STRIKE"
	title.add_theme_font_size_override("font_size", 30)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	_login = LineEdit.new()
	_login.placeholder_text = "Логин (3–16: латиница, цифры, _)"
	_login.max_length = 16
	_login.text = str(SaveData.get_value("last_login", ""))
	_login.custom_minimum_size = Vector2(0, 48)
	box.add_child(_login)

	_pass = LineEdit.new()
	_pass.placeholder_text = "Пароль (от 6 символов)"
	_pass.secret = true
	_pass.custom_minimum_size = Vector2(0, 48)
	box.add_child(_pass)

	_remember = CheckBox.new()
	_remember.text = "Запомнить меня"
	_remember.button_pressed = true
	box.add_child(_remember)

	_buttons.append(_button(box, "Войти", _on_login_pressed))
	_buttons.append(_button(box, "Регистрация", _on_register_pressed))
	_buttons.append(_button(box, "Играть без входа", _on_offline_pressed))

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_status)

	# Remembered login: sign in with the saved token, no password needed
	var saved := SessionStore.load_saved()
	if not saved.is_empty() and _server != null:
		_set_busy(true)
		_status.text = "Входим в сохранённый аккаунт…"
		_server.request({"type": "resume", "login": saved["login"], "token": saved["token"]},
				_on_resume.bind(str(saved["login"])))


func _button(box: VBoxContainer, text: String, handler: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 52)
	b.add_theme_font_size_override("font_size", 18)
	b.pressed.connect(handler)
	box.add_child(b)
	return b


func _set_busy(busy: bool) -> void:
	_busy = busy


func _on_login_pressed() -> void:
	_send("login", _login.text.strip_edges(), _pass.text)


func _on_register_pressed() -> void:
	var login := _login.text.strip_edges()
	# Nick starts as the login; the player can change it in the profile
	_send("register", login, _pass.text, login)


func _send(kind: String, login: String, password: String, nick := "") -> void:
	if login.length() < MIN_LOGIN:
		_status.text = "Введите логин (от 3 символов)."
		return
	if password.length() < MIN_PASSWORD:
		_status.text = "Введите пароль (от 6 символов)."
		return
	if _busy:
		_status.text = WAIT_TEXT
		return
	var msg := {"type": kind, "login": login, "password": password}
	msg["remember"] = _remember.button_pressed
	if nick != "":
		msg["nick"] = nick
	_set_busy(true)
	_status.text = WAIT_TEXT
	_server.request(msg, _on_reply.bind(login))


func _on_reply(reply: Dictionary, login: String) -> void:
	_set_busy(false)
	if reply.get("type") != "ok":
		_status.text = str(reply.get("message", "Ошибка входа."))
		return
	if str(reply.get("token", "")) != "":
		SessionStore.save(login, str(reply["token"]))
	_finish(reply, login)


## The saved token did not work: the login screen stays, the player signs in again.
func _on_resume(reply: Dictionary, login: String) -> void:
	_set_busy(false)
	if reply.get("type") != "ok":
		SessionStore.clear()
		_status.text = "Войдите снова."
		return
	_finish(reply, login)


func _finish(reply: Dictionary, login: String) -> void:
	var profile: Dictionary = reply.get("profile", {})
	profile["uid"] = str(reply.get("uid", ""))
	SaveData.apply_remote(profile)
	SaveData.set_value("last_login", login)
	_server.logged_in_as = login
	_server.logged_in_uid = str(reply.get("uid", ""))
	_server.is_admin = bool(reply.get("admin", false))
	SaveData.on_change = _server.schedule_sync
	SaveData.on_purchase = _server.buy
	finished.emit()


func _on_offline_pressed() -> void:
	finished.emit()


## Root screens get an explicit size equal to the window. Anchors alone left the menu at
## zero size under a CanvasLayer, so the background and sections were not drawn.
func _fit_to_window() -> void:
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	size = get_viewport_rect().size
