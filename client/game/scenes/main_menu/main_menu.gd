extends Control
## Main menu screen (UI_SPEC "MainMenu"): social link buttons, language switch, website link, account management
## and the Play button. Talks to the rest of the client only through the
## autoloads (LocaleManager, EventBus, SceneRouter, AppState) - never by node path.

const DISCORD_URL_SETTING: String = "game/links/discord_url"
const TIKTOK_URL_SETTING: String = "game/links/tiktok_url"
const WEBSITE_URL_SETTING: String = "game/links/website_url"

@onready var _discord_button: TextureButton = %DiscordButton
@onready var _tiktok_button: TextureButton = %TikTokButton
@onready var _language_button: OptionButton = %LanguageButton
@onready var _play_button: Button = %PlayButton
@onready var _website_logo: TextureButton = %WebsiteLogo
@onready var _account_button: Button = %AccountButton
@onready var _version_label: Label = %VersionLabel

## True while this script itself is changing the OptionButton selection or the
## locale, so the resulting signals (item_selected / EventBus.locale_changed)
## never feed back into a second change.
var _syncing: bool = false


func _ready() -> void:
	_populate_language_button()
	_discord_button.pressed.connect(_on_discord_button_pressed)
	_tiktok_button.pressed.connect(_on_tiktok_button_pressed)
	_website_logo.pressed.connect(_on_website_logo_pressed)
	_language_button.item_selected.connect(_on_language_button_item_selected)
	_play_button.pressed.connect(_on_play_button_pressed)
	_account_button.pressed.connect(_on_account_button_pressed)
	if not EventBus.locale_changed.is_connected(_on_event_bus_locale_changed):
		EventBus.locale_changed.connect(_on_event_bus_locale_changed)

	_play_button.grab_focus()
	_update_account_button_state()
	_update_version_label()


## Builds the language items from LocaleManager.SUPPORTED_LOCALES in key order.
## Item id == index, item metadata == locale code. Selects the current locale.
func _populate_language_button() -> void:
	_syncing = true
	_language_button.clear()
	var index: int = 0
	for code: String in LocaleManager.SUPPORTED_LOCALES.keys():
		var display_name: String = LocaleManager.get_display_name(code)
		if display_name.is_empty():
			display_name = code
		_language_button.add_item(display_name, index)
		_language_button.set_item_metadata(index, code)
		index += 1
	_select_locale(LocaleManager.get_locale())
	_syncing = false


## Moves the OptionButton selection to the item whose metadata equals [param locale].
## OptionButton.select() does not emit item_selected, so this never re-enters.
func _select_locale(locale: String) -> void:
	for i: int in _language_button.item_count:
		if str(_language_button.get_item_metadata(i)) == locale:
			if _language_button.selected != i:
				_language_button.select(i)
			return


## Same as _select_locale but wrapped in the re-entrancy guard, preserving any
## outer guard state (it may be called from inside _on_language_button_item_selected).
func _select_locale_silently(locale: String) -> void:
	var was_syncing: bool = _syncing
	_syncing = true
	_select_locale(locale)
	_syncing = was_syncing


func _on_language_button_item_selected(index: int) -> void:
	if _syncing:
		return
	if index < 0 or index >= _language_button.item_count:
		return
	var locale_code: String = str(_language_button.get_item_metadata(index))
	if locale_code.is_empty() or locale_code == LocaleManager.get_locale():
		return
	_syncing = true
	LocaleManager.set_locale(locale_code)
	_syncing = false
	# LocaleManager ignores unsupported codes; make sure the dropdown shows the
	# locale that is actually active.
	_select_locale_silently(LocaleManager.get_locale())


func _on_event_bus_locale_changed(locale: String) -> void:
	_select_locale_silently(locale)
	# The button's text is assigned in code (tr), so it does not follow a language switch by itself.
	_update_account_button_state()
	_update_version_label()


func _on_discord_button_pressed() -> void:
	_open_external_link(DISCORD_URL_SETTING)


func _on_tiktok_button_pressed() -> void:
	_open_external_link(TIKTOK_URL_SETTING)


func _on_website_logo_pressed() -> void:
	_open_external_link(WEBSITE_URL_SETTING)


## Opens the URL stored in the given project setting. Empty/missing setting
## -> ERROR_LINK_MISSING toast; OS failure -> ERROR_GENERIC toast.
func _open_external_link(setting_name: String) -> void:
	var url: String = str(ProjectSettings.get_setting(setting_name, "")).strip_edges()
	if url.is_empty():
		EventBus.toast_requested.emit(tr("ERROR_LINK_MISSING"))
		return
	var error: int = OS.shell_open(url)
	if error != OK:
		push_warning("MainMenu: OS.shell_open failed for '%s' (error %d)." % [url, error])
		EventBus.toast_requested.emit(tr("ERROR_GENERIC"))


func _on_play_button_pressed() -> void:
	if _play_button.disabled:
		return
	# Disable first so a second click during the same frame cannot start a
	# second transition.
	_play_button.disabled = true
	SceneRouter.go_to_loading()
	if SceneRouter.current_screen == SceneRouter.Screen.MAIN_MENU:
		# The router refused the transition (it logs a warning). Never leave the
		# player on a screen with a dead Play button.
		_play_button.disabled = false


## Sign-in and account management live in the launcher alone (docs/ARCHITECTURE.md), so both states of the button hand
## the player over to it; the client has no auth form of its own to open here.
func _on_account_button_pressed() -> void:
	SceneRouter.leave_to_launcher()


## "LineageTanks  ·  Version 1.0.0b": the public name (project.godot config/name, whose arena_public override is the
## release's window title) and this client's version, the same text the WebSocket handshake sends (NetClient).
func _update_version_label() -> void:
	var game_name: String = str(ProjectSettings.get_setting("application/config/name", ""))
	var version: String = str(ProjectSettings.get_setting("application/config/version", ""))
	_version_label.text = (game_name + "  ·  " if not game_name.is_empty() else "") + tr("MENU_VERSION") % version


func _is_user_logged_in() -> bool:
	return AppState.is_authenticated()


func _update_account_button_state() -> void:
	if _is_user_logged_in():
		_account_button.text = tr("MENU_ACCOUNT")
		_account_button.tooltip_text = tr("MENU_ACCOUNT_TOOLTIP")
	else:
		_account_button.text = tr("MENU_LOGIN")
		_account_button.tooltip_text = tr("MENU_LOGIN_TOOLTIP")