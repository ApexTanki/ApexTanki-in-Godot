class_name PremiumAlerts
extends Control
## The premium account's alerts (owner request of 2026-10-25; docs/UI_SPEC.md "Premium account"), over every screen
## (main.tscn hosts it on its own CanvasLayer between the rank-up popup and the toasts):
##
## - **Welcome**: while the profile's `premiumWelcome` is "welcome" or "return", RSC's alert — "Welcome to the ranks of
##   Premium tankers!" (TEXT_PREMIUM_ALERT_WELCOM) or "Welcome back …" (TEXT_PREMIUM_ALERT_RETURN) — in the garage's
##   ConfirmAlert look (a TankWindow, the green inner with the shop's premium package art, the text, one OK). OK calls
##   NetClient.premium_welcome_seen(), whose answer clears the flag, so an offline grant still greets at the next login.
## - **About to expire**: a notification once premium has 24 h or less left (RSC `reminderCompletionPremiumTime`),
##   once per expiry: PremiumFormat remembers the warned expiry in user://, so it is not repeated at every login.
## - **Expired**: when premium ends while this session watches it (EventBus.premium_changed(false), the local clock or the
##   server's profile.updated), "Your Premium Account has expired." with an Extend button that opens the shop's premium
##   category through the screen's top bar (TopBar.open_premium_shop).
##
## The notifications sit at the top right under the top bar and leave by themselves (a Timer) or on a click.

## PanelModel.blur(): black at alpha 0.5, as the garage's ConfirmAlert.
const BLOCKER_COLOR: Color = Color(0.0, 0.0, 0.0, 0.5)
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const FONT_SIZE: int = 12
const WINDOW_MARGIN: int = 11
const SPACE_MODULE: int = 7
const ALERT_WIDTH: int = 300
const INNER_HEIGHT: int = 90
const BUTTON_SIZE: Vector2 = Vector2(96, 30)
## shop/items/premuimitem/PremiumPackageItemIcons_premiumIconClass (122 × 68): the shop's premium package art.
const WELCOME_ART_SYMBOL: String = "alternativa.tanks.model.shop.items.premuimitem.PremiumPackageItemIcons_premiumIconClass"
## shop/items/crystallitem/PremiumIconSmall (74 × 74), drawn at 36 px in the notifications.
const NOTICE_ART_SYMBOL: String = "alternativa.tanks.model.shop.items.crystallitem.PremiumIconSmall"
const NOTICE_ART_SIZE: Vector2 = Vector2(36, 36)
const NOTICE_WIDTH: int = 280
const NOTICE_TOP: int = 64
const NOTICE_RIGHT: int = 12
const NOTICE_SOON_SECONDS: float = 12.0
const NOTICE_EXPIRED_SECONDS: float = 30.0
## Seconds between two looks at the "about to expire" rule (the time left crosses 24 h while the client runs).
const SOON_CHECK_SECONDS: float = 60.0
const KIND_SOON: String = "soon"
const KIND_EXPIRED: String = "expired"

## The ConfigFile of the "about to expire" memory (tools point it at a scratch file).
var alerts_path: String = PremiumFormat.ALERTS_PATH
var _blocker: ColorRect
var _window: Panel
var _inner: Panel
var _art: TextureRect
var _message: Label
var _ok_button: Button
var _notice: Panel
var _notice_art: TextureRect
var _notice_text: Label
var _notice_button: Button
var _notice_timer: Timer
var _soon_timer: Timer
## The welcome kind on screen ("" = the alert is closed).
var _welcome_kind: String = ""
## `kind|until` of a welcome already answered OK in this session: a failed welcome-seen call does not raise it again.
var _welcome_answered: String = ""
## The notification on screen: KIND_SOON, KIND_EXPIRED or "".
var _notice_kind: String = ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	EventBus.profile_updated.connect(_on_event_bus_profile_updated)
	EventBus.premium_changed.connect(_on_event_bus_premium_changed)
	EventBus.auth_state_changed.connect(_on_event_bus_auth_state_changed)
	resized.connect(_layout)
	_soon_timer = Timer.new()
	_soon_timer.name = "SoonCheck"
	_soon_timer.wait_time = SOON_CHECK_SECONDS
	_soon_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_soon_timer.timeout.connect(check_soon)
	add_child(_soon_timer)
	_soon_timer.start()
	_check_profile()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_refresh_texts()


# --- Public (and tools) --------------------------------------------------------------------------------------------


## Shows the welcome alert of [param kind] ("welcome" | "return").
func show_welcome(kind: String) -> void:
	_welcome_kind = "return" if kind == "return" else "welcome"
	_blocker.visible = true
	_window.visible = true
	_refresh_texts()


## Shows the notification of [param kind] (KIND_SOON | KIND_EXPIRED), replacing one on screen.
func show_notice(kind: String) -> void:
	_notice_kind = kind
	_notice.visible = true
	_notice_button.visible = kind == KIND_EXPIRED
	_notice_timer.start(NOTICE_EXPIRED_SECONDS if kind == KIND_EXPIRED else NOTICE_SOON_SECONDS)
	_refresh_texts()


## The "about to expire" rule (also the 60 s timer's): due → shown and remembered for this expiry.
func check_soon() -> void:
	if not AppState.is_authenticated() or not _welcome_kind.is_empty() or not AppState.premium_welcome().is_empty():
		return
	var player_id: String = AppState.own_player_id()
	var until_utc: String = AppState.premium_until_utc()
	if not PremiumFormat.should_warn_soon(AppState.premium_seconds_left(), until_utc, PremiumFormat.warned_until(player_id, alerts_path)):
		return
	PremiumFormat.remember_warned(player_id, until_utc, alerts_path)
	show_notice(KIND_SOON)


## OK on the welcome alert (tools and the button).
func press_ok() -> void:
	_on_ok_button_pressed()


## Extend on the expired notification (tools and the button).
func press_extend() -> void:
	_on_notice_button_pressed()


## `{ welcome_visible, welcome_kind, welcome_text, notice_visible, notice_kind, notice_text, extend_visible,
## extend_text, window: Rect2, notice: Rect2 }` (tools).
func alert_state() -> Dictionary:
	return {
		"welcome_visible": _window.visible,
		"welcome_kind": _welcome_kind,
		"welcome_text": _message.text,
		"notice_visible": _notice.visible,
		"notice_kind": _notice_kind,
		"notice_text": _notice_text.text,
		"extend_visible": _notice_button.visible,
		"extend_text": _notice_button.text,
		"window": Rect2(_window.position, _window.size),
		"notice": Rect2(_notice.position, _notice.size),
	}


# --- Building and layout -------------------------------------------------------------------------------------------


func _build() -> void:
	_blocker = ColorRect.new()
	_blocker.name = "Blocker"
	_blocker.color = BLOCKER_COLOR
	_blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	_blocker.visible = false
	add_child(_blocker)
	_window = Panel.new()
	_window.name = "WelcomeWindow"
	_window.add_theme_stylebox_override("panel", ClassicSkin.window())
	_window.visible = false
	add_child(_window)
	_inner = Panel.new()
	_inner.name = "Inner"
	_inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_inner.add_theme_stylebox_override("panel", ClassicSkin.inner_window("green"))
	_window.add_child(_inner)
	_art = TextureRect.new()
	_art.name = "Art"
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_art.texture = ClassicSkin.texture(WELCOME_ART_SYMBOL)
	_window.add_child(_art)
	_message = _new_label("Message")
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_window.add_child(_message)
	_ok_button = Button.new()
	_ok_button.name = "OkButton"
	ClassicSkin.style_default_button(_ok_button)
	_ok_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_ok_button.pressed.connect(_on_ok_button_pressed)
	_window.add_child(_ok_button)

	_notice = Panel.new()
	_notice.name = "Notice"
	_notice.add_theme_stylebox_override("panel", ClassicSkin.window())
	_notice.mouse_filter = Control.MOUSE_FILTER_STOP
	_notice.visible = false
	_notice.gui_input.connect(_on_notice_gui_input)
	add_child(_notice)
	_notice_art = TextureRect.new()
	_notice_art.name = "Art"
	_notice_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_notice_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_notice_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_notice_art.texture = ClassicSkin.texture(NOTICE_ART_SYMBOL)
	_notice.add_child(_notice_art)
	_notice_text = _new_label("Text")
	_notice_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_notice.add_child(_notice_text)
	_notice_button = Button.new()
	_notice_button.name = "ExtendButton"
	ClassicSkin.style_default_button(_notice_button)
	_notice_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_notice_button.pressed.connect(_on_notice_button_pressed)
	_notice.add_child(_notice_button)
	_notice_timer = Timer.new()
	_notice_timer.name = "NoticeTimer"
	_notice_timer.one_shot = true
	_notice_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_notice_timer.timeout.connect(_close_notice)
	add_child(_notice_timer)


func _new_label(node_name: String) -> Label:
	var label: Label = Label.new()
	label.name = node_name
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_font_override("font", FONT)
	label.add_theme_font_size_override("font_size", FONT_SIZE)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	return label


func _refresh_texts() -> void:
	_message.text = tr("PREMIUM_WELCOME_BACK" if _welcome_kind == "return" else "PREMIUM_WELCOME")
	_ok_button.text = tr("COMMON_OK")
	_notice_text.text = tr("PREMIUM_EXPIRED" if _notice_kind == KIND_EXPIRED else "PREMIUM_SOON_EXPIRES")
	_notice_button.text = tr("PREMIUM_EXTEND")
	_layout()


## The welcome alert centred (GarageModel.as:577-581, as the ConfirmAlert); the notification at the top right.
func _layout() -> void:
	if _window == null:
		return
	_blocker.position = Vector2.ZERO
	_blocker.size = size
	var inner_width: int = ALERT_WIDTH - 2 * WINDOW_MARGIN
	_inner.position = Vector2(WINDOW_MARGIN, WINDOW_MARGIN)
	_inner.size = Vector2(inner_width, INNER_HEIGHT)
	var art_size: Vector2 = _art.texture.get_size() if _art.texture != null else Vector2.ZERO
	_art.size = art_size
	_art.position = Vector2(WINDOW_MARGIN + ((inner_width - int(art_size.x)) >> 1),
		WINDOW_MARGIN + ((INNER_HEIGHT - int(art_size.y)) >> 1))
	var message_y: int = WINDOW_MARGIN + INNER_HEIGHT + SPACE_MODULE
	_message.position = Vector2(WINDOW_MARGIN, message_y)
	_message.size = Vector2(inner_width, 0)
	_message.reset_size()
	_message.size.x = inner_width
	var message_height: int = int(ceilf(_message.get_minimum_size().y))
	var button_y: int = message_y + message_height + SPACE_MODULE
	_ok_button.size = BUTTON_SIZE
	_ok_button.position = Vector2((ALERT_WIDTH - int(BUTTON_SIZE.x)) >> 1, button_y)
	_window.size = Vector2(ALERT_WIDTH, button_y + int(BUTTON_SIZE.y) + WINDOW_MARGIN)
	_window.position = Vector2(int(size.x - _window.size.x) >> 1, int(size.y - _window.size.y) >> 1)

	var text_x: float = WINDOW_MARGIN + NOTICE_ART_SIZE.x + SPACE_MODULE
	var text_width: float = NOTICE_WIDTH - text_x - WINDOW_MARGIN
	_notice_art.position = Vector2(WINDOW_MARGIN, WINDOW_MARGIN)
	_notice_art.size = NOTICE_ART_SIZE
	_notice_text.position = Vector2(text_x, WINDOW_MARGIN)
	_notice_text.size = Vector2(text_width, 0)
	_notice_text.reset_size()
	_notice_text.size.x = text_width
	var text_height: float = maxf(_notice_text.get_minimum_size().y, NOTICE_ART_SIZE.y)
	_notice_text.size.y = text_height
	var height: float = WINDOW_MARGIN + text_height + WINDOW_MARGIN
	if _notice_button.visible:
		_notice_button.size = BUTTON_SIZE
		_notice_button.position = Vector2(NOTICE_WIDTH - WINDOW_MARGIN - BUTTON_SIZE.x, height - 2)
		height += BUTTON_SIZE.y + SPACE_MODULE
	_notice.size = Vector2(NOTICE_WIDTH, height)
	_notice.position = Vector2(size.x - NOTICE_WIDTH - NOTICE_RIGHT, NOTICE_TOP)


# --- Rules -----------------------------------------------------------------------------------------------------------


## A new profile: the welcome first; the "about to expire" rule waits until it is answered.
func _check_profile() -> void:
	if not AppState.is_authenticated():
		return
	var kind: String = AppState.premium_welcome()
	if not kind.is_empty() and _welcome_kind.is_empty() and _welcome_answered != kind + "|" + AppState.premium_until_utc():
		show_welcome(kind)
		return
	check_soon()


func _close_notice() -> void:
	_notice.visible = false
	_notice_kind = ""
	_notice_timer.stop()


func _on_event_bus_profile_updated(_profile: Dictionary) -> void:
	_check_profile()


func _on_event_bus_premium_changed(active: bool) -> void:
	if active:
		# A new premium replaces an "expired" notification still on screen.
		if _notice_kind == KIND_EXPIRED:
			_close_notice()
		return
	if AppState.is_authenticated():
		show_notice(KIND_EXPIRED)


func _on_event_bus_auth_state_changed(is_authenticated: bool) -> void:
	if is_authenticated:
		return
	_welcome_kind = ""
	_welcome_answered = ""
	_blocker.visible = false
	_window.visible = false
	_close_notice()


func _on_ok_button_pressed() -> void:
	if _welcome_kind.is_empty():
		return
	var until_utc: String = AppState.premium_until_utc()
	_welcome_answered = _welcome_kind + "|" + until_utc
	_welcome_kind = ""
	_blocker.visible = false
	_window.visible = false
	# ASSUMPTION (owner request of 2026-10-25): a premium that starts with a day or less (a 1-day grant) is not followed
	# at once by "about to expire" — the welcome counts as its warning; its expiry is still announced.
	if AppState.premium_seconds_left() > 0 and AppState.premium_seconds_left() <= PremiumFormat.SOON_SECONDS:
		PremiumFormat.remember_warned(AppState.own_player_id(), until_utc, alerts_path)
	if not AppState.is_authenticated():
		return
	var result: Dictionary = await NetClient.premium_welcome_seen()
	if not is_instance_valid(self) or not is_inside_tree():
		return
	if not bool(result.get("ok", false)):
		push_warning("PremiumAlerts: welcome-seen failed: %s" % str(result.get("error_message", "")))


func _on_notice_button_pressed() -> void:
	_close_notice()
	var bars: Array[Node] = get_tree().get_nodes_in_group(TopBar.GROUP)
	for index: int in range(bars.size() - 1, -1, -1):
		var bar: TopBar = bars[index] as TopBar
		if bar != null and bar.is_visible_in_tree():
			bar.open_premium_shop()
			return


func _on_notice_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		_close_notice()
