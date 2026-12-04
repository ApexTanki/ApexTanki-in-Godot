extends Control
## Original CheckPassword / RegisterForm geometry with the existing auth flow.
##
## Two toggle buttons act as mutually exclusive tabs (exactly one is always
## pressed). Client-side validation mirrors the server rules (PROTOCOL.md);
## the request then goes through NetClient. On success the session is stored
## in AppState, the realtime socket is opened and the lobby is shown.

enum Mode { LOGIN, REGISTER }

const USERNAME_PATTERN: String = "^[A-Za-z0-9_]{3,20}$"
const USERNAME_MIN_LENGTH: int = 3
const USERNAME_MAX_LENGTH: int = 20
const PASSWORD_MIN_LENGTH: int = 8
const PASSWORD_MAX_LENGTH: int = 64
const REMEMBER_PATH: String = "user://auth_ui.cfg"

## NetClient error_code -> translation key. Anything else maps to FALLBACK_ERROR_KEY.
const ERROR_KEYS: Dictionary[String, String] = {
	"invalid_credentials": "AUTH_ERROR_INVALID_CREDENTIALS",
	"username_taken": "AUTH_ERROR_USERNAME_TAKEN",
	"invalid_username": "AUTH_ERROR_USERNAME_RULES",
	"weak_password": "AUTH_ERROR_PASSWORD_RULES",
	"network": "AUTH_ERROR_NETWORK",
}
const FALLBACK_ERROR_KEY: String = "AUTH_ERROR_SERVER"

@onready var _back_button: Button = %BackButton
@onready var _login_tab_button: Button = %LoginTabButton
@onready var _register_tab_button: Button = %RegisterTabButton
@onready var _username_input: LineEdit = %UsernameInput
@onready var _password_input: LineEdit = %PasswordInput
@onready var _confirm_password_input: LineEdit = %ConfirmPasswordInput
@onready var _error_label: Label = %ErrorLabel
@onready var _submit_button: Button = %SubmitButton
@onready var _busy_label: Label = %BusyLabel
@onready var _card: Panel = %Card
@onready var _remember_check: Button = %RememberCheck

var _mode: Mode = Mode.LOGIN
var _is_busy: bool = false
## Translation key of the error currently shown; "" when no error is shown.
var _error_key: String = ""
var _username_regex: RegEx = null
## True once _ready has wired the nodes; guards notifications delivered earlier.
var _is_initialized: bool = false


func _ready() -> void:
	_username_regex = RegEx.new()
	var compile_error: Error = _username_regex.compile(USERNAME_PATTERN)
	if compile_error != OK:
		push_error("AuthScreen: failed to compile the username pattern")

	_back_button.pressed.connect(_on_back_button_pressed)
	_login_tab_button.toggled.connect(_on_login_tab_button_toggled)
	_register_tab_button.toggled.connect(_on_register_tab_button_toggled)
	_username_input.text_submitted.connect(_on_input_text_submitted)
	_password_input.text_submitted.connect(_on_input_text_submitted)
	_confirm_password_input.text_submitted.connect(_on_input_text_submitted)
	_submit_button.pressed.connect(_on_submit_button_pressed)
	_remember_check.toggled.connect(_on_remember_toggled)
	_restore_remembered_username()
	var link_style: StyleBoxEmpty = StyleBoxEmpty.new()
	for link: Button in [_login_tab_button, _register_tab_button]:
		for state: String in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
			link.add_theme_stylebox_override(state, link_style)
		link.add_theme_color_override("font_hover_color", Color.hex(0x59ff32ff))
		link.add_theme_color_override("font_color", Color.hex(0x59ff32ff))
		link.add_theme_color_override("font_pressed_color", Color.hex(0x59ff32ff))

	_apply_mode(Mode.LOGIN)
	_set_busy(false)
	_is_initialized = true
	_username_input.grab_focus()


func _notification(what: int) -> void:
	# NOTIFICATION_TRANSLATION_CHANGED is also delivered on POST_ENTER_TREE,
	# i.e. before _ready, while the @onready references are still null
	# (is_node_ready() is already true at that point), hence the explicit flag.
	if what == NOTIFICATION_TRANSLATION_CHANGED and _is_initialized:
		_refresh_texts()


# --- Signal handlers ---------------------------------------------------------


func _on_back_button_pressed() -> void:
	if _is_busy:
		return
	SceneRouter.go_to_main_menu()


func _on_login_tab_button_toggled(toggled_on: bool) -> void:
	if toggled_on:
		if _mode != Mode.LOGIN:
			_apply_mode(Mode.LOGIN)
	elif _mode == Mode.LOGIN:
		# The active tab cannot be unpressed: exactly one tab is always pressed.
		_login_tab_button.set_pressed_no_signal(true)


func _on_register_tab_button_toggled(toggled_on: bool) -> void:
	if toggled_on:
		if _mode != Mode.REGISTER:
			_apply_mode(Mode.REGISTER)
	elif _mode == Mode.REGISTER:
		# The active tab cannot be unpressed: exactly one tab is always pressed.
		_register_tab_button.set_pressed_no_signal(true)


func _on_input_text_submitted(_new_text: String) -> void:
	_submit()


func _on_submit_button_pressed() -> void:
	_submit()


# --- Mode / presentation -----------------------------------------------------


func _apply_mode(mode: Mode) -> void:
	_mode = mode
	var is_register: bool = mode == Mode.REGISTER
	_login_tab_button.set_pressed_no_signal(not is_register)
	_register_tab_button.set_pressed_no_signal(is_register)
	_confirm_password_input.visible = is_register
	%ConfirmPasswordLabel.visible = is_register
	_login_tab_button.visible = is_register
	_register_tab_button.visible = not is_register
	%RegistrationTitle.visible = is_register
	_error_key = ""
	_refresh_texts()
	_layout_classic_form()
	_username_input.grab_focus()


func _refresh_texts() -> void:
	_submit_button.text = tr("AUTH_CLASSIC_PLAY")
	_remember_check.text = "AUTH_REMEMBER_ME"
	_remember_check.queue_redraw()
	_register_tab_button.text = tr("AUTH_CLASSIC_NEW_PLAYER")
	_login_tab_button.text = tr("AUTH_CLASSIC_EXISTING")
	%UsernameLabel.text = tr("AUTH_CLASSIC_CALLSIGN")
	%ConfirmPasswordLabel.text = tr("AUTH_CLASSIC_REPEAT")
	%RegistrationTitle.text = tr("AUTH_CLASSIC_ACCOUNT_NOTE")
	ClassicSkin.apply_window(_card, "AUTH_TAB_REGISTER" if _mode == Mode.REGISTER else "AUTH_TAB_LOGIN")
	if _error_key.is_empty():
		_error_label.text = ""
		_error_label.visible = false
	else:
		_error_label.text = tr(_error_key)
		_error_label.visible = true


func _show_error(key: String) -> void:
	_error_key = key
	_refresh_texts()


func _set_busy(busy: bool) -> void:
	_is_busy = busy
	_back_button.disabled = busy
	_login_tab_button.disabled = busy
	_register_tab_button.disabled = busy
	_username_input.editable = not busy
	_password_input.editable = not busy
	_confirm_password_input.editable = not busy
	_submit_button.disabled = busy
	_busy_label.visible = busy
	_remember_check.disabled = busy
	_remember_check.queue_redraw()


## Geometry taken directly from CheckPassword.as and RegisterForm.as.
func _layout_classic_form() -> void:
	var registering: bool = _mode == Mode.REGISTER
	var form_size: Vector2 = Vector2(380, 290) if registering else Vector2(373, 194)
	var center_offset: float = 0.0 if registering else -50.0
	_card.offset_left = -floorf(form_size.x * 0.5)
	_card.offset_right = _card.offset_left + form_size.x
	_card.offset_top = -floorf(form_size.y * 0.5) + center_offset
	_card.offset_bottom = _card.offset_top + form_size.y
	var field_x: float = 80.0 if registering else 105.0
	var field_width: float = 275.0 if registering else 240.0
	var fields: Array[LineEdit] = [_username_input, _password_input, _confirm_password_input]
	var captions: Array[Label] = [%UsernameLabel, %PasswordLabel, %ConfirmPasswordLabel]
	for i: int in range(fields.size()):
		var field_y: float = 60.0 + i * 40.0 if registering else 58.0 + i * 39.0
		fields[i].position = Vector2(field_x, field_y)
		fields[i].size = Vector2(field_width, 32)
		captions[i].position = Vector2(5, field_y + 7)
		captions[i].size = Vector2(field_x - 15, 20)
	_submit_button.position = Vector2(255, 190) if registering else Vector2(250, 146)
	_submit_button.size = Vector2(104, 33)
	_remember_check.position = Vector2(80, 190) if registering else Vector2(107, 146)
	_remember_check.size = Vector2(170 if registering else 137, 27)
	_error_label.position = Vector2(0, form_size.y + 8)
	_error_label.size = Vector2(form_size.x, 40)
	_busy_label.position = Vector2(0, form_size.y + 49)
	_busy_label.size = Vector2(form_size.x, 20)


func _restore_remembered_username() -> void:
	var preferences: ConfigFile = ConfigFile.new()
	if preferences.load(REMEMBER_PATH) == OK:
		var remembered: String = str(preferences.get_value("login", "username", ""))
		_username_input.text = remembered
		_remember_check.set_pressed_no_signal(not remembered.is_empty())


func _on_remember_toggled(remember: bool) -> void:
	if not remember:
		_save_remembered_username("")


func _save_remembered_username(username: String) -> void:
	# Remember only the callsign; passwords and access tokens remain in memory.
	var preferences: ConfigFile = ConfigFile.new()
	preferences.set_value("login", "username", username)
	preferences.save(REMEMBER_PATH)


# --- Submit flow -------------------------------------------------------------


func _submit() -> void:
	# Guards against double submit: Enter in a LineEdit still emits
	# text_submitted while the field is non-editable.
	if _is_busy:
		return
	_show_error("")

	var is_register: bool = _mode == Mode.REGISTER
	# Username is trimmed; the password is never trimmed.
	var username: String = _username_input.text.strip_edges()
	var password: String = _password_input.text
	var confirm_password: String = _confirm_password_input.text
	if _username_input.text != username:
		_username_input.text = username

	var validation_key: String = _validate(username, password, confirm_password, is_register)
	if not validation_key.is_empty():
		_show_error(validation_key)
		return

	_set_busy(true)
	var result: Dictionary = {}
	if is_register:
		result = await NetClient.register(username, password)
	else:
		result = await NetClient.login(username, password)
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_set_busy(false)

	if not bool(result.get("ok", false)):
		# Failed attempt: keep the typed values, only show the error.
		_show_error(_map_error_key(result))
		return

	var data_value: Variant = result.get("data")
	if not (data_value is Dictionary):
		_show_error(FALLBACK_ERROR_KEY)
		return
	var data: Dictionary = data_value

	var token: String = ""
	var token_value: Variant = data.get("accessToken", "")
	if token_value is String:
		token = token_value
	var player_value: Variant = data.get("player", {})
	if token.is_empty() or not (player_value is Dictionary):
		_show_error(FALLBACK_ERROR_KEY)
		return
	var player: Dictionary = player_value

	_save_remembered_username(username if _remember_check.button_pressed else "")
	AppState.set_session(token, player)
	NetClient.connect_realtime()
	SceneRouter.go_to_lobby()


## Returns the translation key of the first failed rule, or "" when valid.
func _validate(username: String, password: String, confirm_password: String, is_register: bool) -> String:
	if not _is_username_valid(username):
		return "AUTH_ERROR_USERNAME_RULES"
	var password_length: int = password.length()
	if password_length < PASSWORD_MIN_LENGTH or password_length > PASSWORD_MAX_LENGTH:
		return "AUTH_ERROR_PASSWORD_RULES"
	if is_register and confirm_password != password:
		return "AUTH_ERROR_PASSWORDS_MISMATCH"
	return ""


func _is_username_valid(username: String) -> bool:
	if _username_regex != null and _username_regex.is_valid():
		return _username_regex.search(username) != null
	# Fallback (pattern failed to compile): the same rule checked by hand,
	# so the screen can never become a dead end.
	var length: int = username.length()
	if length < USERNAME_MIN_LENGTH or length > USERNAME_MAX_LENGTH:
		return false
	for i: int in length:
		var code: int = username.unicode_at(i)
		var is_letter: bool = (code >= 65 and code <= 90) or (code >= 97 and code <= 122)
		var is_digit: bool = code >= 48 and code <= 57
		if not (is_letter or is_digit or code == 95):
			return false
	return true


func _map_error_key(result: Dictionary) -> String:
	var code: String = ""
	var code_value: Variant = result.get("error_code", "")
	if code_value is String:
		code = code_value
	if ERROR_KEYS.has(code):
		return ERROR_KEYS[code]
	return FALLBACK_ERROR_KEY
