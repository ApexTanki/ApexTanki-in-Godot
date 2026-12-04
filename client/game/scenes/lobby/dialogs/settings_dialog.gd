class_name SettingsDialog
extends Window
## The settings window (docs/UI_SPEC.md "SettingsDialog"): the original game's classic 775 x 610 window, back since
## 2026-10-15 at the owner's request ("bring back the legacy settings"; the call-of-duty-style full-screen screen of
## 2026-10-13 is archived under .work/settings_cod_and_flat_shop_backup_2026-10-15). It is a borderless transparent
## Window of its own, drawn from the extracted art (ClassicSkin: the stone frame with its caption tab, the inner
## window of the pages, the tab buttons with their icons, the SWF check boxes, the classic slider and scroll bar).
##
## TABS (the ids show_tab() takes), one button each, 104 x 33, one ButtonGroup:
##   GENERAL   the language (LocaleManager.SUPPORTED_LOCALES), the Sound group (the master volume and the weather
##             sound, 0..1: the bus follows every step of a drag, settings.cfg is written once when it ends) and the
##             "Show damage" check box.
##   GRAPHICS  the ON/OFF page of 2026-10-22 (the owner's requirement: every graphics option a plain check box with a
##             fixed quality behind it, no tier, slider or quality drop-down a player picks), with two exceptions the owner
##             asked for on 2026-11-05 (Alternativa3D's graphics options): twelve check boxes in two columns - Show FPS
##             and ping, Mip-mapping, Show skybox, Fog, Shot marks, Legacy bushes, Dynamic lighting, Soft particles,
##             Anti-aliasing, Anisotropic filtering, Full screen, Unlocked FPS (the "Shadows" box of RSC's ambient tank
##             shadow was removed on 2026-10-25: the sun's dynamic shadows are the only shadows) - then a row of two
##             drop-downs, GRAPHICS_SELECTS: Dynamic shadows Off / ON / ON+ and the 3D scaling 100 % ... 50 % - then the
##             monitor's refresh rate and "Every change applies immediately". A
##             ticked box asks GraphicsSettings for GraphicsSettings.BOX_ON_VALUES[id], a cleared one for
##             BOX_OFF_VALUES[id] (the profile, RenderOptionText "THE ON/OFF PAGE": Dynamic lighting
##             Low, Anti-aliasing 2x MSAA, Anisotropic filtering 4x; Full screen is borderless, cleared windowed,
##             what F11 does). The page of 2026-10-09 had ten of the boxes and the drop-downs Anti-aliasing (the mode),
##             MSAA samples, Anisotropic filtering and FPS mode. There is no Low-end PC mode and no VSync (owner,
##             2026-10-13 and 2026-10-09).
##   (IMAGE    the preset, display mode, resolution, render scale, field of view, gamma, saturation and the four level
##             drop-downs of 2026-10-13: removed with the ON/OFF page on 2026-10-22.)
##   ACCOUNT   the signed-in player's name, rank and badge (the top bar's defensive reading) and LOG OUT.
##   CONTROLS  the mouse panel (docs/CONTROLS_SPEC.md 3), RSC's "Inverse turn controls while moving back" box (CH-51)
##             and the whole action table of InputBindings; a click on a
##             binding starts listening, the next physical key becomes it, Esc cancels, a mouse button binds only on
##             the rows of InputBindings.MOUSE_ACTIONS, and a binding another action holds is TAKEN from it - the
##             message line names the action that lost it. Nothing here knows a key code.
##
## Every box goes through GraphicsSettings.set_option(), which stores it and applies it to the running game at once - a
## battle behind the window re-lights itself without reloading its map.
## The window keeps no value of its own: GraphicsSettings.changed re-reads every control.
##
## The hosts (lobby, garage, battle) open it with open() and close it with close(); [member backdrop] is only a
## hand-over from the full-screen screen's days and is ignored: this window floats over its host.

## Which backdrop the host asked for (docs/UI_SPEC.md); the classic window has none of its own.
enum Backdrop { OWN_BACKGROUND, BLURRED_GAME }

## Tab ids.
const TAB_GENERAL: String = "general"
const TAB_GRAPHICS: String = "graphics"
const TAB_ACCOUNT: String = "account"
const TAB_CONTROLS: String = "controls"
const TAB_ORDER: Array[String] = [TAB_GENERAL, TAB_GRAPHICS, TAB_ACCOUNT, TAB_CONTROLS]
## The caption key and the icon class of each tab (alternativa.tanks.gui.settings.controls.TabIcons_<icon>TabIconClass).
const TAB_CAPTIONS: Dictionary[String, String] = {
	TAB_GENERAL: "SETTINGS_TAB_GENERAL", TAB_GRAPHICS: "SETTINGS_TAB_GRAPHICS", TAB_ACCOUNT: "SETTINGS_TAB_ACCOUNT",
	TAB_CONTROLS: "SETTINGS_TAB_CONTROLS",
}
const TAB_ICONS: Dictionary[String, String] = {
	TAB_GENERAL: "game", TAB_GRAPHICS: "graphic", TAB_ACCOUNT: "account", TAB_CONTROLS: "control",
}

## Other row ids the tools drive.
const ROW_LANGUAGE: String = "language"
const ROW_SHOW_DAMAGE: String = "show_damage"
const ROW_MASTER_VOLUME: String = "master_volume"
const ROW_WEATHER_VOLUME: String = "weather_volume"

## The mouse panel's option ids set_mouse_option() takes (tools/controls_check.gd), one per control of the panel.
const MOUSE_OPTION_CONTROL: String = "control"
const MOUSE_OPTION_SENSITIVITY: String = "sensitivity"
const MOUSE_OPTION_Y_INVERSE: String = "y_inverse"
const MOUSE_OPTION_Y_INVERSE_SHAFT_AIM: String = "y_inverse_shaft_aim"

## GRAPHICS: the check boxes in page order, two to a row (the grid fills across): the option id and the caption key.
## What a ticked and a cleared box asks for is GraphicsSettings.BOX_ON_VALUES / BOX_OFF_VALUES of the id (the profile).
const GRAPHICS_CHECKS: Array[Dictionary] = [
	{"id": GraphicsSettings.OPTION_SHOW_FPS, "label": "SETTINGS_GFX_SHOW_FPS"},
	{"id": GraphicsSettings.OPTION_MIPMAPPING, "label": "SETTINGS_GFX_MIPMAPPING"},
	{"id": GraphicsSettings.OPTION_SKYBOX, "label": "SETTINGS_GFX_SHOW_SKYBOX"},
	{"id": GraphicsSettings.OPTION_FOG, "label": "SETTINGS_GFX_FOG"},
	{"id": GraphicsSettings.OPTION_SHOT_MARKS, "label": "SETTINGS_GFX_SHOT_MARKS"},
	{"id": GraphicsSettings.OPTION_LEGACY_BUSHES, "label": "SETTINGS_GFX_LEGACY_BUSHES"},
	{"id": GraphicsSettings.OPTION_LIGHTING, "label": "SETTINGS_GFX_DYNAMIC_LIGHT"},
	{"id": GraphicsSettings.OPTION_PARTICLES, "label": "SETTINGS_GFX_PARTICLES"},
	{"id": GraphicsSettings.OPTION_AA_MODE, "label": "SETTINGS_GFX_ANTI_ALIASING"},
	{"id": GraphicsSettings.OPTION_TEXTURE_FILTERING, "label": "SETTINGS_GFX_TEXTURE_FILTERING"},
	{"id": GraphicsSettings.OPTION_DISPLAY_MODE, "label": "SETTINGS_GFX_FULL_SCREEN"},
	{"id": GraphicsSettings.OPTION_FPS_MODE, "label": "SETTINGS_GFX_FPS_UNLOCKED"},
]
## GRAPHICS: the drop-downs under the boxes, two to a row: the option id, the caption key, the values it offers in the
## order shown (set_option()'s vocabulary) and the text of each — a translation key, or "" for the value's own number
## shown as a percentage. Dynamic shadows is Off / ON / ON+ (stored off / low / medium: RenderConstants "THE SUN'S SHADOW
## IS ONE FIXED VOLUME") and the 3D scaling is the share of the window's resolution the 3D world is drawn at, stretched
## back over the window with the interface left at full size (Alternativa3D's View: a back buffer of its own size, the
## stage scaling it up; ViewportRules.render_scale()).
const GRAPHICS_SELECTS: Array[Dictionary] = [
	{"id": GraphicsSettings.OPTION_SHADOWS, "label": "SETTINGS_GFX_SHADOWS", "values": ["off", "low", "medium"],
		"texts": ["SETTINGS_GFX_VALUE_OFF", "SETTINGS_GFX_VALUE_ON", "SETTINGS_GFX_VALUE_ON_PLUS"]},
	{"id": GraphicsSettings.OPTION_RENDER_SCALE, "label": "SETTINGS_GFX_RENDER_SCALE",
		"values": ["100", "90", "80", "70", "60", "50"], "texts": ["", "", "", "", "", ""]},
]
const SELECT_CAPTION_WIDTH: float = 175.0
const SELECT_WIDTH: float = 130.0

## The line under the boxes: the refresh rate of the monitor the window is on, what Unlocked FPS follows.
const REFRESH_RATE_KEY: String = "SETTINGS_GFX_REFRESH_RATE"
const REFRESH_UNKNOWN_KEY: String = "SETTINGS_GFX_REFRESH_UNKNOWN"
## The refresh rate to at most two decimals with the trailing zeros dropped (239.76, 59.94, 60), written with the
## language's decimal separator (239,76 in Russian).
const REFRESH_RATE_FORMAT: String = "%.2f"
const DECIMAL_SEPARATOR_KEY: String = "SETTINGS_GFX_DECIMAL_SEPARATOR"
const GRAPHICS_NOTE_KEY: String = "SETTINGS_GFX_NOTE"
const CONTROLS_PROMPT_KEY: String = "SETTINGS_CONTROLS_PRESS_KEY"
const CONTROLS_CONFLICT_KEY: String = "SETTINGS_CONTROLS_CONFLICT_FORMAT"
const CONTROL_LISTENING_COLOR: Color = Color(0.984, 0.749, 0.141, 1.0)

## The window (original SettingsWindow.as: a 775 x 560 body with its caption tab above, 12 px margins, 104 x 33 tabs).
const WINDOW_SIZE: Vector2i = Vector2i(775, 610)
const FRAME_RECT: Rect2 = Rect2(0.0, 25.0, 775.0, 560.0)
const TAB_ORIGIN: Vector2 = Vector2(12.0, 12.0)
const TAB_SIZE: Vector2 = Vector2(104.0, 33.0)
const TAB_GAP: int = 8
const PAGES_RECT: Rect2 = Rect2(12.0, 53.0, 751.0, 462.0)
const CLOSE_RECT: Rect2 = Rect2(659.0, 515.0, 104.0, 33.0)
## Page geometry: the left margin, the two columns' x, and the rows of the GRAPHICS page; the gap between its last row
## of boxes and the refresh-rate line, and the note's distance from the page's bottom.
const PAGE_MARGIN: float = 8.0
const COLUMN_X: Array[float] = [8.0, 380.0]
const CAPTION_WIDTH: float = 187.0
const CHECK_ROW_HEIGHT: float = 35.0
const REFRESH_LINE_GAP: float = 14.0
const NOTE_BOTTOM_OFFSET: float = 52.0
const CHECK_HEIGHT: float = 27.0
const CHECK_TEXT_X: float = 29.0
const CHECK_FONT_SIZE: int = 12
const CHECK_TEXT_SLACK: float = 4.0
const SLIDER_SIZE: Vector2 = Vector2(340.0, 30.0)
const SLIDER_TICK_COUNT: int = 20
const ORIGINAL_CHECKBOX_SCRIPT: GDScript = preload("res://scenes/lobby/dialogs/original_checkbox.gd")
const RANK_ID_DEFAULT: String = "recruit"
const CONTROL_LABEL_WIDTH: float = 250.0
const CONTROL_BUTTON_SIZE: Vector2 = Vector2(210.0, 34.0)
const CONTROL_ROW_SEPARATION: int = 12
const CONTROL_GROUP_FONT_SIZE: int = 17
const CONTROL_GROUP_HEIGHT: float = 28.0
const MOUSE_PANEL_SEPARATION: int = 8
const MOUSE_SLIDER_HEIGHT: float = 30.0
const MOUSE_SLIDER_TICK_COUNT: int = 20

## Hosts set it (battle.tscn, GarageScreen); the classic window floats over whatever it is opened on.
@export var backdrop: Backdrop = Backdrop.OWN_BACKGROUND

## The tab the window was last on, shared by every instance of the process (the lobby's, the garage's, the battle's).
static var _last_tab: String = TAB_GRAPHICS

var _frame: Panel = null
var _tab_bar: HBoxContainer = null
var _pages_panel: Panel = null
var _close_button: Button = null
var _tab_buttons: Dictionary[String, Button] = {}
var _tab_pages: Dictionary[String, Control] = {}
var _current_tab: String = TAB_GRAPHICS
## Option id -> its check box of GRAPHICS.
var _option_checks: Dictionary[String, Button] = {}
## Option id -> its drop-down of GRAPHICS (GRAPHICS_SELECTS).
var _option_selects: Dictionary[String, OptionButton] = {}
var _language_option: OptionButton = null
var _volume_slider: HSlider = null
var _weather_slider: HSlider = null
var _damage_check: Button = null
var _refresh_label: Label = null
var _account_name_label: Label = null
var _account_rank_icon: TextureRect = null
var _account_rank_label: Label = null
var _log_out_button: Button = null
var _controls_list: VBoxContainer = null
var _controls_message_label: Label = null
var _binding_buttons: Dictionary[StringName, Button] = {}
var _control_labels: Array[Label] = []
var _control_label_keys: PackedStringArray = PackedStringArray()
var _mouse_checks: Array[Button] = []
var _mouse_control_check: Button = null
var _mouse_sensitivity_slider: HSlider = null
var _mouse_y_inverse_check: Button = null
var _mouse_y_inverse_shaft_check: Button = null
## RSC's "Inverse turn controls while moving back" (CH-51; docs/RSC_PORT_SPEC.md 8.1 O-C6), right under the mouse panel.
var _inverse_back_check: Button = null
var _listening_action: StringName = StringName()
var _controls_message_key: String = ""
var _controls_message_action: StringName = StringName()
var _controls_message_binding: String = ""
var _pending_release_button: int = MOUSE_BUTTON_NONE
var _is_initialized: bool = false
var _volume_dragging: bool = false
var _weather_dragging: bool = false
var _mouse_sensitivity_dragging: bool = false
var _held_windows: Array[Window] = []


func _ready() -> void:
	title = tr("SETTINGS_TITLE")
	size = WINDOW_SIZE
	_build_frame()
	_build_general_page()
	_build_graphics_page()
	_build_account_page()
	_build_controls_page()
	_current_tab = _last_tab if _tab_pages.has(_last_tab) else TAB_GRAPHICS

	close_requested.connect(close)
	window_input.connect(_on_window_input)
	visibility_changed.connect(_on_visibility_changed)
	about_to_popup.connect(_on_about_to_popup)
	EventBus.locale_changed.connect(_on_event_bus_locale_changed)
	EventBus.profile_updated.connect(_on_event_bus_profile_updated)
	GraphicsSettings.changed.connect(_on_graphics_settings_changed)
	InputBindings.changed.connect(_on_input_bindings_changed)
	InputBindings.mouse_settings_changed.connect(_on_input_bindings_mouse_settings_changed)

	_is_initialized = true
	var _shown: bool = show_tab(_current_tab)
	_sync_from_stores()
	_refresh_texts()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and _is_initialized:
		_refresh_texts()


## The rebind capture of the CONTROLS tab. It lives in _input(), which runs inside push_input() before the GUI sees
## anything, so the key or button that is being bound never also presses the control under the cursor. Esc is the
## one key spelled out here: CONTROLS_SPEC 2 makes it the cancel gesture of a rebind, so it is never a binding the
## player can pick. A mouse button binds only on the rows that take one (InputBindings.MOUSE_ACTIONS); on any other
## row it cancels, so a click meant for somewhere else leaves the row as it was.
func _input(event: InputEvent) -> void:
	if not visible:
		return
	if _pending_release_button != MOUSE_BUTTON_NONE:
		# The release of the click that just bound a mouse button: the button under the cursor would read it as a
		# click of its own and start listening again.
		var release: InputEventMouseButton = event as InputEventMouseButton
		if release != null and int(release.button_index) == _pending_release_button and not release.pressed:
			_pending_release_button = MOUSE_BUTTON_NONE
			get_viewport().set_input_as_handled()
			return
	if _listening_action == StringName():
		return
	var key_event: InputEventKey = event as InputEventKey
	if key_event != null:
		get_viewport().set_input_as_handled()
		if not key_event.pressed or key_event.echo:
			return
		var physical_keycode: int = int(key_event.physical_keycode)
		if physical_keycode == 0:
			return
		if physical_keycode == KEY_ESCAPE:
			cancel_rebind()
			return
		var _bound: bool = _apply_binding(InputBindings.make_key_event(physical_keycode))
		return
	var button_event: InputEventMouseButton = event as InputEventMouseButton
	if button_event != null:
		get_viewport().set_input_as_handled()
		if not button_event.pressed:
			return
		_pending_release_button = int(button_event.button_index)
		if not InputBindings.allows_mouse(_listening_action):
			cancel_rebind()
			return
		var _mouse_bound: bool = _apply_binding(InputBindings.make_mouse_event(int(button_event.button_index)))


## window_input runs before push_input, i.e. before _input(). While a CONTROLS row waits for a key, Esc belongs to
## that row (it cancels the rebind) and must not close the window out from under it.
func _on_window_input(event: InputEvent) -> void:
	if _listening_action != StringName():
		return
	if event.is_action_pressed(&"ui_cancel"):
		close()


## Hands [param event] to InputBindings as the row's new binding and says what it cost: an event another action held
## is taken from it, and the message line names that action.
func _apply_binding(event: InputEvent) -> bool:
	var action: StringName = _listening_action
	if action == StringName():
		return false
	# Cleared first, so the InputBindings.changed this triggers already redraws the row as bound.
	_listening_action = StringName()
	var result: Dictionary = InputBindings.set_binding(action, event)
	if not bool(result.get("changed", false)):
		_set_controls_message("", StringName(), "")
		_refresh_binding_buttons()
		return false
	var displaced: StringName = result.get("displaced", StringName())
	if displaced == StringName():
		_set_controls_message("", StringName(), "")
	else:
		_set_controls_message(CONTROLS_CONFLICT_KEY, displaced, InputBindings.event_text(event))
	_refresh_binding_buttons()
	return true


# --- Public (the hosts, and tools/ui_shot.gd and the checks) ----------------------------------------


## Opens the window over its host, centred, and takes its input until close(). Opening an open window does nothing.
func open() -> void:
	if not is_inside_tree():
		push_warning("SettingsDialog.open() called while the window is not inside the scene tree.")
		return
	if visible:
		return
	popup_centered(WINDOW_SIZE)


## Closes the window - what CLOSE, Esc and the title bar's close do.
func close() -> void:
	hide()


## True while the window is up.
func is_open() -> bool:
	return visible and is_inside_tree()


## Which tab is showing.
func current_tab() -> String:
	return _current_tab


## Shows the page of [param tab_id] (TAB_GENERAL ... TAB_CONTROLS) and marks its button. False for an unknown id,
## which leaves the current tab alone.
func show_tab(tab_id: String) -> bool:
	if not _tab_pages.has(tab_id):
		push_warning("SettingsDialog: unknown tab '%s'." % tab_id)
		return false
	if tab_id != TAB_CONTROLS:
		cancel_rebind()
	_current_tab = tab_id
	_last_tab = tab_id
	for id: String in _tab_pages:
		_tab_pages[id].visible = id == tab_id
	# Part of a ButtonGroup: assigning button_pressed emits "toggled", not "pressed", so the handler is not re-entered.
	_tab_buttons[tab_id].button_pressed = true
	return true


## The option ids a tab shows a control for, in page order (GRAPHICS: the twelve boxes, then the two drop-downs; GENERAL:
## the language, the volumes and show damage).
func page_option_ids(tab_id: String) -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	match tab_id:
		TAB_GRAPHICS:
			for entry: Dictionary in GRAPHICS_CHECKS:
				ids.append(str(entry["id"]))
			for entry: Dictionary in GRAPHICS_SELECTS:
				ids.append(str(entry["id"]))
		TAB_GENERAL:
			ids.append_array(PackedStringArray([ROW_LANGUAGE, ROW_MASTER_VOLUME, ROW_WEATHER_VOLUME, ROW_SHOW_DAMAGE]))
	return ids


## The check box of GRAPHICS for [param option_id], or null.
func graphics_check(option_id: String) -> Button:
	return _option_checks.get(option_id.strip_edges().to_lower())


## The drop-down of GRAPHICS for [param option_id] (GRAPHICS_SELECTS), or null.
func graphics_select(option_id: String) -> OptionButton:
	return _option_selects.get(option_id.strip_edges().to_lower())


## What the check box of [param option_id] says: "on" or "off"; what its drop-down says: the value chosen, in
## set_option()'s vocabulary. "" for an option with neither.
func option_text(option_id: String) -> String:
	var id: String = option_id.strip_edges().to_lower()
	if _option_checks.has(id):
		return "on" if _option_checks[id].button_pressed else "off"
	if _option_selects.has(id):
		var select: OptionButton = _option_selects[id]
		return str(select.get_item_metadata(select.selected)) if select.selected >= 0 else ""
	return ""


## Sets one GRAPHICS option the way the player does: its box is ticked or cleared and the box's own handler runs.
## [param value] ticks the box when it is an "on" spelling (GraphicsSettings.ON_VALUES) or the box's ON value
## (BOX_ON_VALUES: "fxaa", "4", "unlocked", ...), and clears it when it is an "off" spelling or the box's OFF value. Any
## other value — a level, a mode or a number no box stands for, the dev tools' cap — goes straight to
## GraphicsSettings.set_option(), the dev tools' path, and the box shows what it reads as. False (with a warning) for an
## unknown option or value.
func set_graphics_option(option_id: String, value: String) -> bool:
	var id: String = option_id.strip_edges().to_lower()
	var wanted: String = value.strip_edges().to_lower()
	if _option_checks.has(id):
		var turned_on: bool = GraphicsSettings.ON_VALUES.has(wanted) or wanted == GraphicsSettings.BOX_ON_VALUES[id]
		if turned_on or GraphicsSettings.OFF_VALUES.has(wanted) or wanted == GraphicsSettings.BOX_OFF_VALUES[id]:
			_option_checks[id].set_pressed_no_signal(turned_on)
			_on_check_toggled(turned_on, id)
			return true
	if not GraphicsSettings.set_option(id, wanted):
		return false
	_sync_from_stores()
	return true


## Starts the rebind of [param action]'s row: it shows the prompt and the next key becomes its binding. What a click
## on the row's binding button does, and what tools/controls_check.gd calls to render the waiting state. False for an
## action that is not in the table.
func begin_rebind(action: StringName) -> bool:
	if not _binding_buttons.has(action):
		push_warning("SettingsDialog: no CONTROLS row for action '%s'." % action)
		return false
	_listening_action = action
	_pending_release_button = MOUSE_BUTTON_NONE
	_set_controls_message(CONTROLS_PROMPT_KEY, StringName(), "")
	_refresh_binding_buttons()
	return true


## Stops listening and leaves the binding as it was - what Esc does.
func cancel_rebind() -> void:
	if _listening_action == StringName():
		return
	_listening_action = StringName()
	_set_controls_message("", StringName(), "")
	_refresh_binding_buttons()


## Binds [param event] to [param action] through the page's own path, conflict message included: begin_rebind()
## followed by the event the player would have pressed (tools/controls_check.gd).
func apply_rebind(action: StringName, event: InputEvent) -> bool:
	if not begin_rebind(action):
		return false
	return _apply_binding(event)


## Puts the whole table back on its defaults - the Reset to defaults button.
func reset_controls() -> void:
	cancel_rebind()
	InputBindings.reset_to_defaults()
	_set_controls_message("", StringName(), "")
	_refresh_binding_buttons()


## What the CONTROLS tab's binding button of [param action] says.
func binding_text(action: StringName) -> String:
	var button: Button = _binding_buttons.get(action)
	return button.text if button != null else ""


## The action ids of the CONTROLS tab's key table, in its order.
func binding_actions() -> Array[StringName]:
	var actions: Array[StringName] = []
	for action: StringName in _binding_buttons:
		actions.append(action)
	return actions


## Sets one control of the mouse panel the way the player does: a check box is toggled and the slider moved, and the
## control's own handler runs. [param option_id] is one of the MOUSE_OPTION_* ids; [param value] a bool for a check
## box, a number for the sensitivity. False (with a warning) for an unknown id (tools/controls_check.gd).
func set_mouse_option(option_id: String, value: Variant) -> bool:
	match option_id:
		MOUSE_OPTION_CONTROL:
			_mouse_control_check.button_pressed = bool(value)
		MOUSE_OPTION_SENSITIVITY:
			_mouse_sensitivity_slider.value = float(value)
		MOUSE_OPTION_Y_INVERSE:
			_mouse_y_inverse_check.button_pressed = bool(value)
		MOUSE_OPTION_Y_INVERSE_SHAFT_AIM:
			_mouse_y_inverse_shaft_check.button_pressed = bool(value)
		_:
			push_warning("SettingsDialog: no mouse option '%s'." % option_id)
			return false
	return true


## The mouse panel's controls by option id, for the checks that read their state; null for an unknown id.
func mouse_control(option_id: String) -> Control:
	match option_id:
		MOUSE_OPTION_CONTROL:
			return _mouse_control_check
		MOUSE_OPTION_SENSITIVITY:
			return _mouse_sensitivity_slider
		MOUSE_OPTION_Y_INVERSE:
			return _mouse_y_inverse_check
		MOUSE_OPTION_Y_INVERSE_SHAFT_AIM:
			return _mouse_y_inverse_shaft_check
	return null


## Every translation key the window shows (captions, tab names, labels, the refresh-rate line), for the checks that prove
## each has an English and a Russian text.
func caption_keys() -> PackedStringArray:
	var keys: PackedStringArray = PackedStringArray(["SETTINGS_TITLE", "COMMON_CLOSE", "SETTINGS_LANGUAGE", "TOP_SOUND",
		"SETTINGS_VOLUME", "SETTINGS_WEATHER_VOLUME", "SETTINGS_SHOW_DAMAGE", GRAPHICS_NOTE_KEY,
		"SETTINGS_ACCOUNT_USERNAME", "SETTINGS_ACCOUNT_RANK", "SETTINGS_ACCOUNT_LOG_OUT", "SETTINGS_ACCOUNT_SIGNED_OUT",
		"SETTINGS_CONTROLS_NOTE", "SETTINGS_CONTROLS_RESET", CONTROLS_PROMPT_KEY, CONTROLS_CONFLICT_KEY, REFRESH_RATE_KEY,
		REFRESH_UNKNOWN_KEY, "SETTINGS_MOUSE_CONTROL", "SETTINGS_MOUSE_SENSITIVITY",
		"SETTINGS_MOUSE_Y_INVERSE", "SETTINGS_MOUSE_Y_INVERSE_SHAFT_AIM", "SETTINGS_INVERSE_BACK_DRIVING"])
	for key: String in TAB_CAPTIONS.values():
		keys.append(key)
	for entry: Dictionary in GRAPHICS_CHECKS:
		keys.append(str(entry["label"]))
	for entry: Dictionary in GRAPHICS_SELECTS:
		keys.append(str(entry["label"]))
		for text_key: String in entry["texts"]:
			if not text_key.is_empty():
				keys.append(text_key)
	return keys


## The master volume slider, the weather slider, the language drop-down, the "Show damage" box: the GENERAL tab's
## controls by row id (ROW_*), for the checks; null for an unknown id.
func general_control(row_id: String) -> Control:
	match row_id:
		ROW_LANGUAGE:
			return _language_option
		ROW_MASTER_VOLUME:
			return _volume_slider
		ROW_WEATHER_VOLUME:
			return _weather_slider
		ROW_SHOW_DAMAGE:
			return _damage_check
	return null


# --- Building --------------------------------------------------------------------------------------


func _build_frame() -> void:
	_frame = Panel.new()
	_frame.name = "Frame"
	_frame.position = FRAME_RECT.position
	_frame.size = FRAME_RECT.size
	add_child(_frame)
	ClassicSkin.apply_window(_frame, "SETTINGS_TITLE")

	_tab_bar = HBoxContainer.new()
	_tab_bar.name = "TabBar"
	_tab_bar.position = TAB_ORIGIN
	_tab_bar.add_theme_constant_override(&"separation", TAB_GAP)
	_frame.add_child(_tab_bar)
	var group: ButtonGroup = ButtonGroup.new()
	for tab_id: String in TAB_ORDER:
		var button: Button = Button.new()
		button.name = tab_id.capitalize() + "TabButton"
		button.custom_minimum_size = TAB_SIZE
		button.toggle_mode = true
		button.button_group = group
		button.text = TAB_CAPTIONS[tab_id]
		button.icon = ClassicSkin.texture("alternativa.tanks.gui.settings.controls.TabIcons_" + TAB_ICONS[tab_id] + "TabIconClass")
		# The source's selected tab wears the ordinary disabled button skin.
		var selected: ClassicStyleBox = ClassicSkin.strip("assets.button.button_", "OFF")
		button.add_theme_stylebox_override(&"pressed", selected)
		button.add_theme_stylebox_override(&"hover_pressed", selected)
		button.pressed.connect(_on_tab_button_pressed.bind(tab_id))
		_tab_bar.add_child(button)
		_tab_buttons[tab_id] = button

	_pages_panel = Panel.new()
	_pages_panel.name = "Pages"
	_pages_panel.position = PAGES_RECT.position
	_pages_panel.size = PAGES_RECT.size
	_pages_panel.add_theme_stylebox_override(&"panel", ClassicSkin.window(true))
	_frame.add_child(_pages_panel)
	for tab_id: String in TAB_ORDER:
		var page: Control = Control.new()
		page.name = tab_id.capitalize() + "Page"
		page.size = PAGES_RECT.size
		page.visible = false
		_pages_panel.add_child(page)
		_tab_pages[tab_id] = page

	_close_button = Button.new()
	_close_button.name = "CloseButton"
	_close_button.position = CLOSE_RECT.position
	_close_button.size = CLOSE_RECT.size
	_close_button.text = "COMMON_CLOSE"
	_close_button.pressed.connect(close)
	_frame.add_child(_close_button)


## A caption label of a page: [param key] is a translation key (the engine translates it), at [param at].
func _add_caption(page: Control, key: String, at: Vector2, width: float = CAPTION_WIDTH) -> Label:
	var label: Label = Label.new()
	label.text = key
	label.position = at
	label.size = Vector2(width, 20.0)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	page.add_child(label)
	return label


## A check box of the SWF art (original_checkbox.gd): keeps no focus, draws tr(text) itself.
func _make_check(node_name: String, key: String) -> Button:
	var check: Button = ORIGINAL_CHECKBOX_SCRIPT.new() as Button
	check.name = node_name
	check.text = key
	check.focus_mode = Control.FOCUS_NONE
	check.custom_minimum_size = Vector2(0.0, CHECK_HEIGHT)
	check.size = Vector2(160.0, CHECK_HEIGHT)
	return check


## The box plus its label is what a click may hit: sized to the text as original_checkbox.gd draws it (12 px from
## x 29), re-run on a locale change because the text changes width.
func _fit_check(check: Button) -> void:
	var font: Font = check.get_theme_font(&"font")
	var text_width: float = 0.0
	if font != null:
		text_width = font.get_string_size(tr(check.text), HORIZONTAL_ALIGNMENT_LEFT, -1.0, CHECK_FONT_SIZE).x
	var width: float = ceilf(CHECK_TEXT_X + text_width + CHECK_TEXT_SLACK)
	check.custom_minimum_size = Vector2(width, CHECK_HEIGHT)
	check.size = Vector2(width, CHECK_HEIGHT)
	check.queue_redraw()


## Lays [param slider]'s track over the whole control, level with its handle and its ticks, the way the original
## draws them (SliderTrack.as draws the track at y 0-30 with its tick lines inside it): the theme's track is a
## ClassicStyleBox strip whose minimum height is 0, so HSlider would centre a zero-height track and the strip would
## then paint its full height half outside the control. Content margins of half the strip's height make HSlider place
## it from the control's top. The override is a copy, so the theme's own box is left as it is.
func _fit_slider_track(slider: HSlider) -> void:
	var track: ClassicStyleBox = slider.get_theme_stylebox(&"slider") as ClassicStyleBox
	if track == null or not track.horizontal_strip or track.center_texture == null:
		return
	var fitted: ClassicStyleBox = track.duplicate() as ClassicStyleBox
	var half_height: float = float(track.center_texture.get_height()) * 0.5
	fitted.content_margin_top = half_height
	fitted.content_margin_bottom = half_height
	slider.add_theme_stylebox_override(&"slider", fitted)


func _build_general_page() -> void:
	var page: Control = _tab_pages[TAB_GENERAL]
	var _language_caption: Label = _add_caption(page, "SETTINGS_LANGUAGE", Vector2(8.0, 15.0))
	_language_option = OptionButton.new()
	_language_option.name = "LanguageOption"
	_language_option.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_language_option.position = Vector2(203.0, 8.0)
	_language_option.size = Vector2(180.0, 33.0)
	page.add_child(_language_option)
	var codes: Array = LocaleManager.SUPPORTED_LOCALES.keys()
	for i: int in range(codes.size()):
		var code: String = str(codes[i])
		var display_name: String = LocaleManager.get_display_name(code)
		_language_option.add_item(display_name if not display_name.is_empty() else code, i)
		_language_option.set_item_metadata(i, code)
	_language_option.item_selected.connect(_on_language_selected)

	var _sound_caption: Label = _add_caption(page, "TOP_SOUND", Vector2(8.0, 51.0))
	var _volume_caption: Label = _add_caption(page, "SETTINGS_VOLUME", Vector2(8.0, 89.0))
	_volume_slider = _make_volume_slider("VolumeSlider", Vector2(203.0, 82.0))
	page.add_child(_volume_slider)
	_volume_slider.value_changed.connect(_on_volume_value_changed)
	_volume_slider.drag_started.connect(func() -> void: _volume_dragging = true)
	_volume_slider.drag_ended.connect(_on_volume_drag_ended)
	var _weather_caption: Label = _add_caption(page, "SETTINGS_WEATHER_VOLUME", Vector2(8.0, 133.0))
	_weather_slider = _make_volume_slider("WeatherVolumeSlider", Vector2(203.0, 126.0))
	page.add_child(_weather_slider)
	_weather_slider.value_changed.connect(_on_weather_value_changed)
	_weather_slider.drag_started.connect(func() -> void: _weather_dragging = true)
	_weather_slider.drag_ended.connect(_on_weather_drag_ended)

	_damage_check = _make_check("ShowDamageCheck", "SETTINGS_SHOW_DAMAGE")
	_damage_check.position = Vector2(8.0, 176.0)
	page.add_child(_damage_check)
	_damage_check.toggled.connect(func(pressed: bool) -> void: SettingsStore.set_show_damage(pressed))


func _make_volume_slider(node_name: String, at: Vector2) -> HSlider:
	var slider: HSlider = HSlider.new()
	slider.name = node_name
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.01
	slider.value = 1.0
	slider.position = at
	slider.size = SLIDER_SIZE
	slider.focus_mode = Control.FOCUS_NONE
	_fit_slider_track(slider)
	return slider


func _build_graphics_page() -> void:
	var page: Control = _tab_pages[TAB_GRAPHICS]
	for index: int in GRAPHICS_CHECKS.size():
		var entry: Dictionary = GRAPHICS_CHECKS[index]
		var option_id: String = str(entry["id"])
		var check: Button = _make_check(option_id.capitalize().replace(" ", "") + "Check", str(entry["label"]))
		check.position = Vector2(COLUMN_X[index % 2], PAGE_MARGIN + CHECK_ROW_HEIGHT * float(index / 2))
		page.add_child(check)
		check.toggled.connect(_on_check_toggled.bind(option_id))
		_option_checks[option_id] = check
	# Under the boxes, two to a row: the drop-downs (their captions, then the drop-down itself).
	var check_rows: int = (GRAPHICS_CHECKS.size() + 1) / 2
	for index: int in GRAPHICS_SELECTS.size():
		var entry: Dictionary = GRAPHICS_SELECTS[index]
		var option_id: String = str(entry["id"])
		var row_y: float = PAGE_MARGIN + CHECK_ROW_HEIGHT * float(check_rows + index / 2)
		var column_x: float = COLUMN_X[index % 2]
		var _caption: Label = _add_caption(page, str(entry["label"]), Vector2(column_x, row_y + 3.0), SELECT_CAPTION_WIDTH)
		var select: OptionButton = OptionButton.new()
		select.name = option_id.capitalize().replace(" ", "") + "Select"
		select.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		select.focus_mode = Control.FOCUS_NONE
		select.position = Vector2(column_x + SELECT_CAPTION_WIDTH, row_y)
		select.size = Vector2(SELECT_WIDTH, CHECK_HEIGHT)
		page.add_child(select)
		var values: Array = entry["values"]
		for value_index: int in values.size():
			select.add_item("", value_index)
			select.set_item_metadata(value_index, str(values[value_index]))
		select.item_selected.connect(_on_select_chosen.bind(option_id))
		_option_selects[option_id] = select
	# Under the last row, across the page: the refresh rate; the note keeps the page's foot.
	var rows: int = check_rows + (GRAPHICS_SELECTS.size() + 1) / 2
	_refresh_label = Label.new()
	_refresh_label.name = "RefreshRateLabel"
	_refresh_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_refresh_label.position = Vector2(PAGE_MARGIN, PAGE_MARGIN + CHECK_ROW_HEIGHT * float(rows) + REFRESH_LINE_GAP)
	_refresh_label.size = Vector2(PAGES_RECT.size.x - 2.0 * PAGE_MARGIN, 20.0)
	page.add_child(_refresh_label)
	var note: Label = Label.new()
	note.name = "GraphicsNote"
	note.text = GRAPHICS_NOTE_KEY
	note.position = Vector2(PAGE_MARGIN, PAGES_RECT.size.y - NOTE_BOTTOM_OFFSET)
	note.size = Vector2(PAGES_RECT.size.x - 2.0 * PAGE_MARGIN, 24.0)
	page.add_child(note)


func _build_account_page() -> void:
	var page: Control = _tab_pages[TAB_ACCOUNT]
	var _name_caption: Label = _add_caption(page, "SETTINGS_ACCOUNT_USERNAME", Vector2(8.0, 15.0))
	_account_name_label = Label.new()
	_account_name_label.name = "AccountNameLabel"
	_account_name_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_account_name_label.position = Vector2(203.0, 15.0)
	_account_name_label.size = Vector2(527.0, 20.0)
	_account_name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	page.add_child(_account_name_label)
	var _rank_caption: Label = _add_caption(page, "SETTINGS_ACCOUNT_RANK", Vector2(8.0, 58.0))
	_account_rank_icon = TextureRect.new()
	_account_rank_icon.name = "AccountRankIcon"
	_account_rank_icon.position = Vector2(203.0, 59.0)
	_account_rank_icon.size = Vector2(13.0, 13.0)
	_account_rank_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	page.add_child(_account_rank_icon)
	_account_rank_label = Label.new()
	_account_rank_label.name = "AccountRankLabel"
	_account_rank_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_account_rank_label.position = Vector2(222.0, 58.0)
	_account_rank_label.size = Vector2(508.0, 20.0)
	_account_rank_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	page.add_child(_account_rank_label)
	_log_out_button = Button.new()
	_log_out_button.name = "LogOutButton"
	_log_out_button.text = "SETTINGS_ACCOUNT_LOG_OUT"
	_log_out_button.position = Vector2(8.0, 102.0)
	_log_out_button.size = Vector2(104.0, 33.0)
	_log_out_button.pressed.connect(_on_log_out_pressed)
	page.add_child(_log_out_button)


func _build_controls_page() -> void:
	var page: Control = _tab_pages[TAB_CONTROLS]
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.name = "ControlsScroll"
	scroll.position = Vector2(8.0, 8.0)
	scroll.size = Vector2(735.0, 341.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	page.add_child(scroll)
	_controls_list = VBoxContainer.new()
	_controls_list.name = "ControlsList"
	_controls_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_controls_list.add_theme_constant_override(&"separation", 8)
	scroll.add_child(_controls_list)
	var note: Label = Label.new()
	note.name = "ControlsNote"
	note.text = "SETTINGS_CONTROLS_NOTE"
	note.position = Vector2(8.0, 357.0)
	note.size = Vector2(735.0, 37.0)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(note)
	_controls_message_label = Label.new()
	_controls_message_label.name = "ControlsMessage"
	_controls_message_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_controls_message_label.position = Vector2(8.0, 395.0)
	_controls_message_label.size = Vector2(735.0, 24.0)
	_controls_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(_controls_message_label)
	var reset: Button = Button.new()
	reset.name = "ControlsResetButton"
	reset.text = "SETTINGS_CONTROLS_RESET"
	reset.position = Vector2(8.0, 421.0)
	reset.size = Vector2(190.0, 33.0)
	reset.pressed.connect(reset_controls)
	page.add_child(reset)
	_build_control_rows()


## The whole action table of InputBindings, in its own order: a caption per group and, under it, one row per action -
## its name and a button carrying the binding. The page holds no key code of its own; every name is a translation key.
func _build_control_rows() -> void:
	_binding_buttons.clear()
	_control_labels.clear()
	_control_label_keys = PackedStringArray()
	# The reference's CONTROL tab puts its mouse panel first, above the key bindings (ControlSettingsTab.as:43-46).
	_build_mouse_panel()
	_build_driving_option()
	var current_group: String = ""
	for entry: Dictionary in InputBindings.ACTIONS:
		var group_id: String = entry["group"]
		if group_id != current_group:
			current_group = group_id
			var caption: Label = _make_control_label(InputBindings.group_label(group_id))
			caption.add_theme_font_size_override(&"font_size", CONTROL_GROUP_FONT_SIZE)
			caption.custom_minimum_size = Vector2(0.0, CONTROL_GROUP_HEIGHT)
			caption.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
			_controls_list.add_child(caption)
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override(&"separation", CONTROL_ROW_SEPARATION)
		var action_label: Label = _make_control_label(entry["label"])
		action_label.custom_minimum_size = Vector2(CONTROL_LABEL_WIDTH, 0.0)
		action_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		action_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(action_label)
		var action: StringName = entry["id"]
		var button: Button = Button.new()
		button.custom_minimum_size = CONTROL_BUTTON_SIZE
		button.clip_text = true
		# A binding button that keeps the keyboard focus would answer the next Space or Enter as a click of itself,
		# which is exactly the key the player is trying to bind somewhere else.
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(_on_binding_button_pressed.bind(action))
		row.add_child(button)
		_controls_list.add_child(row)
		_binding_buttons[action] = button
	_refresh_binding_buttons()


## The mouse panel of ControlSettingsTab.createMouseControlPanel (:50-59), first in the list: the "Mouse controls"
## check box, the sensitivity block (label, then the slider) and the two inversion check boxes.
func _build_mouse_panel() -> void:
	var panel: VBoxContainer = VBoxContainer.new()
	panel.name = "MousePanel"
	panel.add_theme_constant_override(&"separation", MOUSE_PANEL_SEPARATION)
	_controls_list.add_child(panel)

	_mouse_control_check = _make_mouse_check("MouseControlCheck", "SETTINGS_MOUSE_CONTROL")
	panel.add_child(_mouse_control_check)
	_mouse_control_check.toggled.connect(func(pressed: bool) -> void: InputBindings.set_mouse_control_enabled(pressed))

	var sensitivity_row: HBoxContainer = HBoxContainer.new()
	sensitivity_row.name = "MouseSensitivityRow"
	sensitivity_row.add_theme_constant_override(&"separation", MOUSE_PANEL_SEPARATION)
	var sensitivity_label: Label = _make_control_label("SETTINGS_MOUSE_SENSITIVITY")
	sensitivity_label.name = "MouseSensitivityLabel"
	sensitivity_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	sensitivity_row.add_child(sensitivity_label)
	_mouse_sensitivity_slider = HSlider.new()
	_mouse_sensitivity_slider.name = "MouseSensitivitySlider"
	_mouse_sensitivity_slider.min_value = float(InputBindings.MOUSE_SENSITIVITY_MIN)
	_mouse_sensitivity_slider.max_value = float(InputBindings.MOUSE_SENSITIVITY_MAX)
	_mouse_sensitivity_slider.step = 1.0
	_mouse_sensitivity_slider.rounded = true
	_mouse_sensitivity_slider.tick_count = MOUSE_SLIDER_TICK_COUNT
	_mouse_sensitivity_slider.ticks_on_borders = false
	_mouse_sensitivity_slider.ticks_position = Slider.TICK_POSITION_CENTER
	# The page scrolls; a wheel notch over the slider must scroll the page, not move the value.
	_mouse_sensitivity_slider.scrollable = false
	_mouse_sensitivity_slider.focus_mode = Control.FOCUS_NONE
	_mouse_sensitivity_slider.custom_minimum_size = Vector2(0.0, MOUSE_SLIDER_HEIGHT)
	_mouse_sensitivity_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mouse_sensitivity_slider.value = float(InputBindings.mouse_sensitivity())
	sensitivity_row.add_child(_mouse_sensitivity_slider)
	panel.add_child(sensitivity_row)
	_fit_slider_track(_mouse_sensitivity_slider)
	_mouse_sensitivity_slider.value_changed.connect(_on_mouse_sensitivity_value_changed)
	_mouse_sensitivity_slider.drag_started.connect(func() -> void: _mouse_sensitivity_dragging = true)
	_mouse_sensitivity_slider.drag_ended.connect(_on_mouse_sensitivity_drag_ended)

	_mouse_y_inverse_check = _make_mouse_check("MouseYInverseCheck", "SETTINGS_MOUSE_Y_INVERSE")
	panel.add_child(_mouse_y_inverse_check)
	_mouse_y_inverse_check.toggled.connect(func(pressed: bool) -> void: InputBindings.set_mouse_y_inverse(pressed))
	_mouse_y_inverse_shaft_check = _make_mouse_check("MouseYInverseShaftCheck", "SETTINGS_MOUSE_Y_INVERSE_SHAFT_AIM")
	panel.add_child(_mouse_y_inverse_shaft_check)
	_mouse_y_inverse_shaft_check.toggled.connect(func(pressed: bool) -> void: InputBindings.set_mouse_y_inverse_shaft_aim(pressed))
	_sync_mouse_panel()


## RSC's "Inverse turn controls while moving back" box (CH-51), between the mouse panel and the key table as on RSC's
## CONTROLS tab (`AS/obfuscation/jaso/Biretihap.as:42-45`): it writes [method InputBindings.set_inverse_back_driving],
## which mirrors the steering of the keyboard-driven tank while it reverses (`PlayerTank._inverse_back_active`;
## `AS/obfuscation/garud/Rocuva.as:105-116`). Off unless the player ticks it (`SettingsService.as:85-88`).
func _build_driving_option() -> void:
	_inverse_back_check = _make_mouse_check("InverseBackDrivingCheck", "SETTINGS_INVERSE_BACK_DRIVING")
	_controls_list.add_child(_inverse_back_check)
	_inverse_back_check.toggled.connect(func(pressed: bool) -> void: InputBindings.set_inverse_back_driving(pressed))
	_inverse_back_check.set_pressed_no_signal(InputBindings.inverse_back_driving())


func _make_mouse_check(node_name: String, key: String) -> Button:
	var check: Button = _make_check(node_name, key)
	check.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_mouse_checks.append(check)
	return check


## A Label of the CONTROLS tab, remembered with the translation key it shows so a locale change re-translates the
## table in place instead of rebuilding it under a rebind in progress.
func _make_control_label(key: String) -> Label:
	var label: Label = Label.new()
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.text = tr(key)
	_control_labels.append(label)
	_control_label_keys.append(key)
	return label


# --- Rendering -------------------------------------------------------------------------------------


## The refresh-rate line: what the Unlocked FPS mode follows.
func _refresh_rate_text() -> String:
	var refresh_hz: float = GraphicsSettings.refresh_rate()
	if refresh_hz > 0.0:
		var text: String = (REFRESH_RATE_FORMAT % refresh_hz).rstrip("0").trim_suffix(".")
		return tr(REFRESH_RATE_KEY).format({"hz": text.replace(".", tr(DECIMAL_SEPARATOR_KEY))})
	return tr(REFRESH_UNKNOWN_KEY)


## Every string this script builds in code: the window caption, the refresh-rate line, the CONTROLS tab's labels; and
## the boxes' click areas, which follow their captions' width. The static captions are translation keys the engine
## translates by itself.
func _refresh_texts() -> void:
	title = tr("SETTINGS_TITLE")
	ClassicSkin.apply_window(_frame, "SETTINGS_TITLE")
	for check: Button in _option_checks.values():
		_fit_check(check)
	_refresh_select_texts()
	for check: Button in _mouse_checks:
		_fit_check(check)
	_fit_check(_damage_check)
	for index: int in mini(_control_labels.size(), _control_label_keys.size()):
		_control_labels[index].text = tr(_control_label_keys[index])
	_refresh_binding_buttons()
	_refresh_controls_message()
	_sync_from_stores()
	_render_account()


## Re-reads every store so the controls always show what is actually in effect (the window can be opened after a
## tool or another screen changed something). It never sets anything.
func _sync_from_stores() -> void:
	if not _is_initialized:
		return
	for option_id: String in _option_checks:
		_option_checks[option_id].set_pressed_no_signal(_option_is_on(option_id))
		_option_checks[option_id].queue_redraw()
	for option_id: String in _option_selects:
		var select: OptionButton = _option_selects[option_id]
		var current: String = GraphicsSettings.option_value(option_id)
		for value_index: int in select.item_count:
			if str(select.get_item_metadata(value_index)) == current:
				if select.selected != value_index:
					select.select(value_index)
				break
	_refresh_label.text = _refresh_rate_text()
	var language_code: String = LocaleManager.get_locale()
	for index: int in _language_option.item_count:
		if str(_language_option.get_item_metadata(index)) == language_code:
			if _language_option.selected != index:
				_language_option.select(index)
			break
	if not _volume_dragging:
		_volume_slider.set_value_no_signal(SettingsStore.get_master_volume())
	if not _weather_dragging:
		_weather_slider.set_value_no_signal(SettingsStore.get_weather_volume())
	_damage_check.set_pressed_no_signal(SettingsStore.get_show_damage())
	_damage_check.queue_redraw()
	_sync_mouse_panel()


## A box is ticked while its option is anything but the box's OFF value (a level a dev tool set reads as ticked).
func _option_is_on(option_id: String) -> bool:
	return GraphicsSettings.option_value(option_id) != GraphicsSettings.BOX_OFF_VALUES[option_id]


## The mouse panel's controls on the value InputBindings has (set_*_no_signal: this never sets anything).
func _sync_mouse_panel() -> void:
	if _mouse_control_check == null:
		return
	_mouse_control_check.set_pressed_no_signal(InputBindings.mouse_control_enabled())
	_mouse_y_inverse_check.set_pressed_no_signal(InputBindings.mouse_y_inverse())
	_mouse_y_inverse_shaft_check.set_pressed_no_signal(InputBindings.mouse_y_inverse_shaft_aim())
	if _inverse_back_check != null:
		_inverse_back_check.set_pressed_no_signal(InputBindings.inverse_back_driving())
	for check: Button in _mouse_checks:
		check.queue_redraw()
	if not _mouse_sensitivity_dragging:
		_mouse_sensitivity_slider.set_value_no_signal(float(InputBindings.mouse_sensitivity()))


## Every binding button: the row that is listening shows the prompt and the listening tint, the others their current
## binding (or the translated "not bound" when a conflict took it away).
func _refresh_binding_buttons() -> void:
	for action: StringName in _binding_buttons:
		var button: Button = _binding_buttons[action]
		var is_listening: bool = action == _listening_action
		button.text = tr(CONTROLS_PROMPT_KEY) if is_listening else InputBindings.get_binding_text(action)
		button.modulate = CONTROL_LISTENING_COLOR if is_listening else Color.WHITE


## The line under the table: after a rebind that had to take the binding from somewhere, the sentence naming the
## action that lost it - CONTROLS_SPEC 2 asks for that out loud instead of two rows quietly holding the same key.
func _refresh_controls_message() -> void:
	if _controls_message_label == null:
		return
	if _controls_message_key.is_empty():
		_controls_message_label.text = ""
	elif _controls_message_key == CONTROLS_CONFLICT_KEY:
		_controls_message_label.text = tr(CONTROLS_CONFLICT_KEY).format({
			"binding": _controls_message_binding,
			"action": tr(InputBindings.action_label(_controls_message_action)),
		})
	else:
		_controls_message_label.text = tr(_controls_message_key)


func _set_controls_message(key: String, action: StringName, binding: String) -> void:
	_controls_message_key = key
	_controls_message_action = action
	_controls_message_binding = binding
	_refresh_controls_message()


## The ACCOUNT tab from AppState.player. Every field is read defensively: {} (no session yet) shows
## SETTINGS_ACCOUNT_SIGNED_OUT and the Recruit badge, and LOG OUT is disabled with them.
func _render_account() -> void:
	var profile: Dictionary = AppState.player
	var username: String = _read_string(profile, "username", "").strip_edges()
	_account_name_label.text = username if not username.is_empty() else tr("SETTINGS_ACCOUNT_SIGNED_OUT")
	_account_rank_label.text = _rank_display_name(profile)
	_account_rank_icon.texture = ClassicSkin.rank_texture(_read_rank_id(profile), true)
	_log_out_button.disabled = not AppState.is_authenticated()


## Translated rank name. An id without a translation falls back to the English name the server sent, then to the key
## itself.
func _rank_display_name(profile: Dictionary) -> String:
	var rank: Dictionary = _read_dictionary(profile, "rank")
	var rank_key: String = "RANK_" + _read_rank_id(profile).to_upper()
	var rank_name: String = tr(rank_key)
	if rank_name == rank_key:
		rank_name = _read_string(rank, "name", rank_key)
	return rank_name


func _read_rank_id(profile: Dictionary) -> String:
	var rank_id: String = _read_string(_read_dictionary(profile, "rank"), "id", "").strip_edges().to_lower()
	if rank_id.is_empty():
		return RANK_ID_DEFAULT
	return rank_id


func _read_dictionary(source: Dictionary, key: String) -> Dictionary:
	var value: Variant = source.get(key)
	if value is Dictionary:
		return value
	return {}


func _read_string(source: Dictionary, key: String, fallback: String) -> String:
	var value: Variant = source.get(key)
	if value is String:
		return value
	return fallback


# --- Opening and closing -----------------------------------------------------------------------------


func _on_about_to_popup() -> void:
	if not _is_initialized:
		return
	# Re-read the stores each time the window opens, in case they changed elsewhere; a row left waiting when the
	# window was closed must not still be waiting when it reopens.
	_sync_from_stores()
	_render_account()
	cancel_rebind()
	_hold_back_windows()


func _on_visibility_changed() -> void:
	if visible:
		return
	cancel_rebind()
	_pending_release_button = MOUSE_BUTTON_NONE
	_release_held_windows()


## An embedded Window is drawn over every canvas layer and takes the pointer first, so the one thing this window
## cannot cover is another one that is up when it opens (the lobby's create-battle form). They are hidden for as long
## as the window is open - a hide and a show, nothing of their state is touched.
func _hold_back_windows() -> void:
	_held_windows.clear()
	var viewport: Viewport = get_viewport()
	while viewport != null and not viewport.gui_embed_subwindows and viewport.get_parent() != null:
		viewport = viewport.get_parent().get_viewport()
	if viewport == null:
		return
	for window: Window in viewport.get_embedded_subwindows():
		if window != self and window.visible and not (window is Popup):
			_held_windows.append(window)
			window.hide()


func _release_held_windows() -> void:
	for window: Window in _held_windows:
		if is_instance_valid(window) and window.is_inside_tree() and not window.visible:
			window.show()
	_held_windows.clear()


# --- Signal handlers ---------------------------------------------------------------------------------


func _on_tab_button_pressed(tab_id: String) -> void:
	var _shown: bool = show_tab(tab_id)


## A box was ticked or cleared: GraphicsSettings is asked for the box's ON or OFF value (the profile), stores it and
## applies it at once; the boxes are then re-read from what is actually in effect.
func _on_check_toggled(pressed: bool, option_id: String) -> void:
	var value: String = GraphicsSettings.BOX_ON_VALUES[option_id] if pressed else GraphicsSettings.BOX_OFF_VALUES[option_id]
	var _accepted: bool = GraphicsSettings.set_option(option_id, value)
	_sync_from_stores()


## A drop-down of GRAPHICS was chosen: GraphicsSettings is asked for the value item [param index] stands for, stores it
## and applies it at once; the controls are then re-read from what is actually in effect.
func _on_select_chosen(index: int, option_id: String) -> void:
	var select: OptionButton = _option_selects[option_id]
	if index < 0 or index >= select.item_count:
		return
	var _accepted: bool = GraphicsSettings.set_option(option_id, str(select.get_item_metadata(index)))
	_sync_from_stores()


## The text of every drop-down item of GRAPHICS in the language in force: the value's translation key, or the value
## itself as a percentage for a row whose entry has none (the 3D scaling).
func _refresh_select_texts() -> void:
	for entry: Dictionary in GRAPHICS_SELECTS:
		var select: OptionButton = _option_selects.get(str(entry["id"]))
		if select == null:
			continue
		var texts: Array = entry["texts"]
		var values: Array = entry["values"]
		for value_index: int in mini(select.item_count, texts.size()):
			var key: String = str(texts[value_index])
			select.set_item_text(value_index, tr(key) if not key.is_empty() else "%s%%" % str(values[value_index]))


func _on_language_selected(index: int) -> void:
	if index < 0 or index >= _language_option.item_count:
		return
	var code: String = str(_language_option.get_item_metadata(index))
	if code.is_empty() or code == LocaleManager.get_locale():
		return
	LocaleManager.set_locale(code)


## The master volume is min 0 / max 1 / step 0.01, so a drag from silent to full fires this a hundred times. Only the
## audio bus follows every step; the disk write happens once, when the drag ends. A change that is not a drag
## (keyboard, a tool) has no drag_ended to wait for and persists at once.
func _on_volume_value_changed(value: float) -> void:
	if _volume_dragging:
		SettingsStore.preview_master_volume(value)
	else:
		SettingsStore.set_master_volume(value)


func _on_volume_drag_ended(has_changed: bool) -> void:
	_volume_dragging = false
	if has_changed:
		SettingsStore.set_master_volume(_volume_slider.value)


## The weather sound slider, exactly the master slider's rule: the Weather bus follows every step of a drag (no disk
## write), the drag's end persists once, and any other change persists at once.
func _on_weather_value_changed(value: float) -> void:
	if _weather_dragging:
		SettingsStore.preview_weather_volume(value)
	else:
		SettingsStore.set_weather_volume(value)


func _on_weather_drag_ended(has_changed: bool) -> void:
	_weather_dragging = false
	if has_changed:
		SettingsStore.set_weather_volume(_weather_slider.value)


## The reference's CHANGE_VALUE handler writes the value and hands it to the camera at once
## (ControlSettingsTab.as:82-86); here every step applies at once too, and the file is written when a drag ends - or
## at once for a change that is not a drag.
func _on_mouse_sensitivity_value_changed(value: float) -> void:
	InputBindings.set_mouse_sensitivity(int(value), not _mouse_sensitivity_dragging)


func _on_mouse_sensitivity_drag_ended(has_changed: bool) -> void:
	_mouse_sensitivity_dragging = false
	if has_changed:
		InputBindings.set_mouse_sensitivity(int(_mouse_sensitivity_slider.value), true)


func _on_binding_button_pressed(action: StringName) -> void:
	# Clicking the row that is already listening is the player changing their mind.
	if _listening_action == action:
		cancel_rebind()
		return
	var _started: bool = begin_rebind(action)


## The same sequence NetClient runs when the server drops the session (_handle_session_lost), minus its toast: stop
## the socket and its reconnect, clear the session (AppState emits auth_state_changed(false), which makes the lobby
## close its dialogs) and go back to the launcher.
func _on_log_out_pressed() -> void:
	if not AppState.is_authenticated():
		return
	close()
	NetClient.disconnect_realtime()
	AppState.clear_session()
	# Dev tools instantiate the lobby without a router container; they must not route.
	if SceneRouter.has_container():
		# Signing in again is the launcher's job, so logging out goes back there - as a log out, so the launcher
		# forgets the remembered account and ends the session on the server instead of coming back signed in.
		SceneRouter.leave_to_launcher(SceneRouter.LEAVE_LOGOUT)


func _on_event_bus_locale_changed(_locale: String) -> void:
	if _is_initialized:
		_sync_from_stores()


func _on_event_bus_profile_updated(_profile: Dictionary) -> void:
	if _is_initialized:
		_render_account()


## An option changed - here, in another instance of the window, in a tool - or the window moved to another screen:
## every control is re-read; the window never caches a value of its own.
func _on_graphics_settings_changed() -> void:
	if _is_initialized:
		_sync_from_stores()


func _on_input_bindings_changed() -> void:
	if _is_initialized:
		_refresh_binding_buttons()


func _on_input_bindings_mouse_settings_changed() -> void:
	if _is_initialized:
		_sync_mouse_panel()
