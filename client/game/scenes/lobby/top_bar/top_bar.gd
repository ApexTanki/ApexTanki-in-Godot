class_name TopBar
extends PanelContainer
## The original MainPanel / Indicators / ButtonBar composition, at native SWF pixels.
## Profile data, defensive readers and the lobby/garage navigation signals remain shared.

signal garage_pressed
## BATTLES pressed while a battle is on screen (set_battle_mode), the button the original's panel
## enables on startBattle (client-main PanelModel.as:807). The battle screen asks "Leave the battle?"
## first (LeaveBattleDialog, PanelModel.as:1520-1545) and goes to the battle list only on YES.
signal lobby_pressed
signal shop_pressed
signal missions_pressed
signal friends_pressed
signal clan_pressed
signal settings_pressed
signal quit_pressed
## Garage in battle (owner request of 2026-09-24: TankiVerse parity): the red return arrow that replaces QUIT while the
## in-battle garage is open (set_garage_overlay_mode) was pressed. The reference's `closeButton1`, a GPButton of type 10
## (CLOSE) whose click goes to `showQuitDialog` → `closeGarageInBattle` (client-main forms/ButtonBar.as:44, :94-97;
## PanelModel.as:1090-1093, :1644-1650).
signal return_pressed

const NativeButtonSkin = preload("res://scenes/lobby/top_bar/native_button_skin.gd")
const DEFAULT_RANK_ID: String = "recruit"
const DEFAULT_XP_FOR_NEXT_LEVEL: int = 100
const INDICATOR_COLOR: Color = Color(0.070588, 1.0, 0.0, 1.0)

@onready var _rank_icon: TextureRect = %RankIcon
@onready var _name_label: Label = %NameLabel
@onready var _rank_label: Label = %RankLabel
@onready var _level_label: Label = %LevelLabel
@onready var _identity: Control = %Identity
@onready var _xp_bar: ProgressBar = %XpBar
@onready var _crystals_label: Label = %CrystalsLabel
@onready var _stars_label: Label = %StarsLabel
@onready var _crystal_icon: TextureRect = %CrystalIcon
@onready var _star_icon: TextureRect = %StarIcon
@onready var _battles_button: Button = %BattlesButton
@onready var _garage_button: Button = %GarageButton
@onready var _shop_button: Button = %ShopButton
@onready var _missions_button: Button = %MissionsButton
@onready var _friends_button: Button = %FriendsButton
@onready var _clan_button: Button = %ClanButton
@onready var _settings_button: Button = %SettingsButton
@onready var _sound_button: Button = %SoundButton
@onready var _fullscreen_button: Button = %FullscreenButton
@onready var _help_button: Button = %HelpButton
@onready var _quit_button: Button = %QuitButton

var _profile: Dictionary = {}
var _is_initialized: bool = false
var _in_garage: bool = false
var _garage_locked: bool = false
var _in_battle: bool = false
var _name_strip_width: float = 0.0
var _star_strip_x: float = 0.0
var _indicator_left: Texture2D
var _indicator_center: Texture2D
var _indicator_connector: Texture2D
var _indicator_right: Texture2D
var _last_audible_volume: float = 1.0
var _sound_is_enabled: bool = true
# --- Garage in battle: the return arrow (owner request of 2026-09-24: TankiVerse parity) -------------------------------
## The GPButton's only art: `forms/buttons/4.png`, 24 × 23, embedded as `add1` (client-main forms/buttons/GPButton.as:17-26).
const RETURN_ARROW_SYMBOL: String = "forms.buttons.GPButton_add1"
const RETURN_ARROW_SIZE: Vector2 = Vector2(24, 23)
## True while the in-battle garage is open over this bar (set_garage_overlay_mode): QUIT is hidden and the return arrow
## stands in its place.
var _in_garage_overlay: bool = false
## Built on the first set_garage_overlay_mode(true); null on every bar that never needs it (the lobby, the garage screen).
var _return_button: Button = null
# --- Premium account (owner request of 2026-10-25; docs/UI_SPEC.md "Premium account") ----------------------------------
## Every top bar is in this group, so the premium notifications can open the shop through the screen's own bar.
const GROUP: StringName = &"top_bars"
const ShopDialogScript = preload("res://scenes/lobby/dialogs/shop_dialog.gd")
const PREMIUM_SHOP_CATEGORY: String = "premium"
## RangIconNormal.premiumR (client-main controls/rangicons/RangIconNormal.as): the rank bitmap at (10, 5) on the
## PremiumBG plate, 4 px further left for the last rank.
const PREMIUM_RANK_OFFSET: Vector2 = Vector2(10, 5)
const PREMIUM_RANK_OFFSET_LAST: Vector2 = Vector2(6, 5)
## The time-left button: under the name strip, left of the lobby's chat tab, in the shop's premium gold.
const PREMIUM_TIME_POSITION: Vector2 = Vector2(80, 35)
const PREMIUM_TIME_SIZE: Vector2 = Vector2(92, 18)
const PREMIUM_TIME_COLOR: Color = Color(0.984, 0.749, 0.141, 1.0)
const PREMIUM_TIME_HOVER_COLOR: Color = Color(1.0, 0.9, 0.5, 1.0)
## The PremiumBG plate under the rank icon; shown only while this player has premium.
var _premium_bg: TextureRect = null
## The time left ("12d 4h"), a flat button that opens the shop's premium category.
var _premium_button: Button = null
## The seconds the time-left text was last written for (the bar re-writes it once a second while premium lasts).
var _premium_shown_seconds: int = -1


func _ready() -> void:
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_indicator_left = ClassicSkin.texture("character_165")
	_indicator_center = ClassicSkin.texture("character_168")
	_indicator_connector = ClassicSkin.texture("character_171")
	_indicator_right = ClassicSkin.texture("character_174")
	_crystal_icon.texture = ClassicSkin.texture("character_176")
	_star_icon.texture = ClassicSkin.texture("forms.starscount.StarsCounter_add")
	for label: Label in [_name_label, _rank_label, _level_label, _crystals_label, _stars_label]:
		label.add_theme_font_size_override("font_size", 12)
		label.add_theme_color_override("font_color", INDICATOR_COLOR)
	_xp_bar.add_theme_stylebox_override("background", StyleBoxEmpty.new())
	var xp_fill: StyleBoxFlat = StyleBoxFlat.new()
	xp_fill.bg_color = Color(INDICATOR_COLOR, 0.2)
	_xp_bar.add_theme_stylebox_override("fill", xp_fill)
	_configure_sprite_button(_battles_button, "MainPanelBattlesButton", Vector2(93, 29), 27)
	_configure_sprite_button(_garage_button, "MainPanelGarageButton", Vector2(93, 29), 27)
	_configure_bitmap_button(_shop_button, "MainPanelDonateButton", Vector2(90, 29), Vector2(3, 3), 25)
	_configure_bitmap_button(_clan_button, "MainPanelClanButton", Vector2(90, 28), Vector2(3, 3), 18)
	_configure_bitmap_button(_missions_button, "MainPanelChallengeButton", Vector2(29, 29), Vector2(3, 4))
	_configure_bitmap_button(_friends_button, "MainPanelFriendsButton", Vector2(29, 29), Vector2(2, 2))
	_configure_sprite_button(_settings_button, "MainPanelConfigButton", Vector2(28, 29))
	_configure_sprite_button(_help_button, "MainPanelHelpButton", Vector2(28, 29))
	_configure_sprite_button(_quit_button, "MainPanelCloseButton", Vector2(23, 23), 0, true)
	_refresh_sound_art()
	_refresh_fullscreen_art()
	_garage_button.pressed.connect(_on_garage_button_pressed)
	_battles_button.pressed.connect(_on_battles_button_pressed)
	_shop_button.pressed.connect(_on_shop_button_pressed)
	_missions_button.pressed.connect(_on_missions_button_pressed)
	_friends_button.pressed.connect(_on_friends_button_pressed)
	_clan_button.pressed.connect(_on_clan_button_pressed)
	_settings_button.pressed.connect(_on_settings_button_pressed)
	_help_button.pressed.connect(_on_settings_button_pressed)
	_quit_button.pressed.connect(_on_quit_button_pressed)
	_sound_button.pressed.connect(_on_sound_button_pressed)
	_fullscreen_button.pressed.connect(_on_fullscreen_button_pressed)
	# F11 and the Settings drop-down change the display mode too; the icon follows whichever changed it.
	GraphicsSettings.changed.connect(_refresh_fullscreen_art)
	if not EventBus.profile_updated.is_connected(_on_event_bus_profile_updated):
		EventBus.profile_updated.connect(_on_event_bus_profile_updated)
	_build_premium()
	EventBus.premium_changed.connect(_on_event_bus_premium_changed)
	add_to_group(GROUP)
	_is_initialized = true
	resized.connect(_layout_original_bar)
	get_viewport().size_changed.connect(_layout_original_bar)
	_render_profile(AppState.player)
	_layout_original_bar.call_deferred()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and _is_initialized:
		_refresh_texts()


func _process(_delta: float) -> void:
	# Settings can change the volume while this bar remains visible behind the dialog.
	if _is_initialized and (SettingsStore.get_master_volume() > 0.0) != _sound_is_enabled:
		_refresh_sound_art()
	# Premium: the time left counts down on screen (the text changes at most once a second).
	if _is_initialized and _premium_button != null and _premium_button.visible \
			and AppState.premium_seconds_left() != _premium_shown_seconds:
		_render_premium()


func set_garage_button_mode(in_garage: bool) -> void:
	_in_garage = in_garage
	if _is_initialized:
		_refresh_texts()


## GARAGE greyed out: an admin spectator (docs/BATTLE_SPEC.md §8.9) has no tank to dress, and the server answers its garage
## messages with `not_in_battle`.
func set_garage_locked(locked: bool) -> void:
	_garage_locked = locked
	if _is_initialized:
		_refresh_texts()


## The bar sits over a battle: BATTLES is enabled and emits lobby_pressed.
func set_battle_mode(in_battle: bool) -> void:
	_in_battle = in_battle
	if _is_initialized:
		_refresh_texts()


## Garage in battle (docs/GARAGE_SPEC.md "In-battle mode"; owner request of 2026-09-24: TankiVerse parity): the in-battle
## garage's bar hides QUIT and shows the reference's red return arrow at the same x — `closeButton.visible = false;
## closeButton1.visible = true` (client-main GarageWindow.as:88-91; ButtonBar.as:131-132 puts both at help.x + help.width
## + 11). The arrow emits [signal return_pressed]. Off restores QUIT. The arrow is built on first use, so the lobby's and
## the garage screen's bars never carry it.
func set_garage_overlay_mode(on: bool) -> void:
	_in_garage_overlay = on
	if on and _return_button == null:
		_return_button = Button.new()
		_return_button.name = "ReturnButton"
		_return_button.focus_mode = Control.FOCUS_NONE
		var art: Texture2D = ClassicSkin.texture(RETURN_ARROW_SYMBOL)
		# The GPButton has no states of its own (a BaseButton MovieClip with one bitmap child): the same art in all four.
		for state: String in ["normal", "hover", "pressed", "disabled"]:
			_set_native_style(_return_button, state, art, RETURN_ARROW_SIZE, null, Vector2.ZERO)
		_finish_button(_return_button, RETURN_ARROW_SIZE)
		_return_button.pressed.connect(_on_return_button_pressed)
		# Beside QUIT on the bar's free-layout Canvas: the bar itself is a PanelContainer, which would stretch it.
		_quit_button.get_parent().add_child(_return_button)
	if _return_button != null:
		_return_button.visible = on
	_quit_button.visible = not on
	if _is_initialized:
		_layout_original_bar()


## True while the bar is in the in-battle garage's mode (tools).
func is_garage_overlay_mode() -> bool:
	return _in_garage_overlay


func _render_profile(profile: Dictionary) -> void:
	_profile = profile
	var progress: Vector2i = _read_xp_progress(_profile)
	_rank_icon.texture = _load_rank_texture(_read_rank_id(_profile))
	var username: String = _read_string(_profile, "username", "").strip_edges()
	_name_label.text = username
	_name_label.visible = not username.is_empty()
	_xp_bar.max_value = float(progress.y)
	_xp_bar.value = float(progress.x)
	_xp_bar.tooltip_text = str(_read_int(_profile, "totalXp", 0)) if _is_top_rank(_profile) else "%d / %d" % [progress.x, progress.y]
	_crystals_label.text = GarageFormat.price(_read_int(_profile, "crystals", 0))
	_apply_texts()
	_render_premium()
	_layout_original_bar()


func _apply_texts() -> void:
	_rank_label.text = _rank_display_name(_profile)
	var progress: Vector2i = _read_xp_progress(_profile)
	if _is_top_rank(_profile):
		# Legend has no next rank: the total xp alone, over a full bar.
		_level_label.text = GarageFormat.price(_read_int(_profile, "totalXp", 0))
	else:
		_level_label.text = tr("TOP_XP_FORMAT").format({"xp": GarageFormat.price(progress.x), "next": GarageFormat.price(progress.y)})
	_garage_button.text = "TOP_GARAGE"
	_battles_button.text = "TOP_LOBBY"
	_garage_button.disabled = _in_garage or _garage_locked
	# The classic skin draws a disabled tab as the CURRENT one: a locked GARAGE is dimmed so it reads as unavailable instead.
	_garage_button.modulate = Color(1.0, 1.0, 1.0, 0.45) if _garage_locked and not _in_garage else Color.WHITE
	_battles_button.disabled = not (_in_garage or _in_battle)
	_rank_icon.tooltip_text = _rank_label.text
	_identity.tooltip_text = "%s %s %s" % [_level_label.text, _rank_label.text, _name_label.text]
	_crystals_label.tooltip_text = tr("TOP_CRYSTALS_TOOLTIP")
	_render_stars()


## The STARS counter: the profile's `stars`. The label ignores the mouse.
func _render_stars() -> void:
	_stars_label.text = GarageFormat.price(_read_int(_profile, "stars", 0))
	_stars_label.tooltip_text = tr("TOP_STARS_TOOLTIP")
	_stars_label.mouse_filter = Control.MOUSE_FILTER_IGNORE


func _refresh_texts() -> void:
	_apply_texts()
	_render_premium()
	_layout_original_bar()


func _rank_display_name(profile: Dictionary) -> String:
	var rank: Dictionary = _read_dictionary(profile, "rank")
	var rank_key: String = "RANK_" + _read_rank_id(profile).to_upper()
	var rank_name: String = tr(rank_key)
	if rank_name == rank_key:
		rank_name = _read_string(rank, "name", rank_key)
	return rank_name


func _load_rank_texture(rank_id: String) -> Texture2D:
	return ClassicSkin.rank_texture(rank_id)


# --- Premium account (owner request of 2026-10-25; docs/UI_SPEC.md "Premium account") --------------------------------


## The PremiumBG plate (under the rank icon, on the same free-layout Canvas) and the time-left button.
func _build_premium() -> void:
	_premium_bg = TextureRect.new()
	_premium_bg.name = "PremiumBg"
	_premium_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_premium_bg.texture = ClassicSkin.texture(ClassicSkin.PREMIUM_BG_SYMBOL)
	_premium_bg.visible = false
	var canvas: Node = _rank_icon.get_parent()
	canvas.add_child(_premium_bg)
	canvas.move_child(_premium_bg, _rank_icon.get_index())
	_premium_button = Button.new()
	_premium_button.name = "PremiumTimeButton"
	_premium_button.flat = true
	_premium_button.focus_mode = Control.FOCUS_NONE
	_premium_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_premium_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_premium_button.clip_text = true
	_premium_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		_premium_button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	_premium_button.add_theme_font_size_override("font_size", 12)
	_premium_button.add_theme_color_override("font_color", PREMIUM_TIME_COLOR)
	_premium_button.add_theme_color_override("font_pressed_color", PREMIUM_TIME_COLOR)
	_premium_button.add_theme_color_override("font_hover_color", PREMIUM_TIME_HOVER_COLOR)
	_premium_button.add_theme_color_override("font_hover_pressed_color", PREMIUM_TIME_HOVER_COLOR)
	_premium_button.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.8))
	_premium_button.add_theme_constant_override("outline_size", 3)
	_premium_button.visible = false
	_premium_button.pressed.connect(open_premium_shop)
	canvas.add_child(_premium_button)


## Shows or hides the plate and the time left, from AppState (judged on the server's clock).
func _render_premium() -> void:
	if _premium_bg == null or _premium_button == null:
		return
	var seconds_left: int = AppState.premium_seconds_left()
	var active: bool = seconds_left > 0
	_premium_bg.visible = active and _premium_bg.texture != null
	_premium_button.visible = active
	_premium_shown_seconds = seconds_left
	if not active:
		return
	var time_text: String = PremiumFormat.time_left(seconds_left)
	_premium_button.text = tr("PREMIUM_TIME_LEFT").format({"time": time_text})
	_premium_button.tooltip_text = tr("PREMIUM_TIME_LEFT_TOOLTIP").format({"time": time_text})


## The shop on its premium category, through this screen's own SHOP handler (the battle holds its tank for it).
func open_premium_shop() -> void:
	ShopDialogScript.requested_category = PREMIUM_SHOP_CATEGORY
	shop_pressed.emit()


## Whether the premium plate and time are shown, and the time text (tools).
func premium_state() -> Dictionary:
	return {
		"bg_visible": _premium_bg != null and _premium_bg.visible,
		"bg_rect": Rect2(_premium_bg.position, _premium_bg.size) if _premium_bg != null else Rect2(),
		"rank_rect": Rect2(_rank_icon.position, _rank_icon.size),
		"time_visible": _premium_button != null and _premium_button.visible,
		"time_text": _premium_button.text if _premium_button != null else "",
	}


func _on_event_bus_premium_changed(_active: bool) -> void:
	_render_premium()
	_layout_original_bar()


func _configure_sprite_button(button: Button, symbol: String, hit_size: Vector2, label_left: int = 0, single_frame: bool = false) -> void:
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var frame: int = 1 if single_frame else int({"normal": 2, "hover": 3, "pressed": 4, "disabled": 1}[state])
		var art: Texture2D = ClassicSkin.texture(symbol + "@%d" % frame)
		_set_native_style(button, state, art, hit_size, null, Vector2.ZERO, label_left)
	_finish_button(button, hit_size)


func _configure_bitmap_button(button: Button, symbol: String, hit_size: Vector2, icon_position: Vector2, label_left: int = 0) -> void:
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var bitmap_state: String = "overBtn" if state == "hover" else "normalBtn"
		var art: Texture2D = ClassicSkin.texture("forms.buttons." + symbol + "_" + bitmap_state)
		var icon_art: Texture2D = ClassicSkin.texture("forms.buttons." + symbol + "_iconN")
		_set_native_style(button, state, art, hit_size, icon_art, icon_position, label_left)
	_finish_button(button, hit_size)


func _set_native_style(button: Button, state: String, art: Texture2D, hit_size: Vector2, icon_art: Texture2D, icon_position: Vector2, label_left: int = 0) -> void:
	var style: NativeButtonSkin = NativeButtonSkin.new()
	style.art = art
	style.hit_size = hit_size
	style.overlay = icon_art
	style.overlay_position = icon_position
	style.content_margin_left = label_left
	style.content_margin_right = 3
	style.content_margin_top = 0
	style.content_margin_bottom = 3
	button.add_theme_stylebox_override(state, style)


func _finish_button(button: Button, hit_size: Vector2) -> void:
	button.custom_minimum_size = hit_size
	button.size = hit_size
	button.clip_text = true
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	button.add_theme_font_size_override("font_size", 12)
	button.add_theme_color_override("font_color", Color.WHITE)
	button.add_theme_color_override("font_disabled_color", Color.WHITE)


func _layout_original_bar() -> void:
	if not _is_initialized:
		return
	# ButtonBar's native spacing: shop +8; clan +5; friends overlaps1px; close +11.
	var buttons: Array[Button] = [_shop_button, _battles_button, _garage_button, _clan_button, _missions_button,
		_friends_button, _settings_button, _sound_button, _fullscreen_button, _help_button, _quit_button]
	var widths: Array[float] = [90, 93, 93, 90, 29, 29, 28, 28, 28, 28, 23]
	var gaps: Array[float] = [0, 8, 0, 0, 5, -1, 0, 0, 0, 0, 11]
	var total: float = 0
	for index: int in range(widths.size()):
		total += widths[index] + gaps[index]
	var button_x: float = floorf(size.x - total - 4)
	_star_strip_x = button_x - 72
	_name_strip_width = maxf(40.0, _star_strip_x - 74 - 112 - 4)
	for index: int in range(buttons.size()):
		button_x += gaps[index]
		buttons[index].position = Vector2(button_x, 3)
		buttons[index].size = Vector2(widths[index], 23 if buttons[index] == _quit_button else 29)
		button_x += widths[index]
	# Garage in battle: the return arrow stands exactly where QUIT does (ButtonBar.as:131-132).
	if _return_button != null:
		_return_button.position = _quit_button.position
		_return_button.size = RETURN_ARROW_SIZE
	if _rank_icon.texture != null:
		_rank_icon.position = Vector2(38, 32) - _rank_icon.texture.get_size() * 0.5
		_rank_icon.size = _rank_icon.texture.get_size()
		if _premium_bg != null and _premium_bg.texture != null:
			var last_rank: bool = GarageFormat.rank_index(_read_rank_id(_profile)) + 1 >= ClassicSkin.RANK_COUNT
			_premium_bg.position = _rank_icon.position - (PREMIUM_RANK_OFFSET_LAST if last_rank else PREMIUM_RANK_OFFSET)
			_premium_bg.size = _premium_bg.texture.get_size()
	if _premium_button != null:
		_premium_button.position = PREMIUM_TIME_POSITION
		_premium_button.size = PREMIUM_TIME_SIZE
	_xp_bar.position = Vector2(79, 8)
	_xp_bar.size = Vector2(_name_strip_width + 4, 16)
	_identity.position = Vector2(80, 7)
	_identity.size = Vector2(maxf(0, _name_strip_width - 2), 18)
	var text_x: float = 0.0
	for label: Label in [_level_label, _rank_label, _name_label]:
		label.position = Vector2(text_x, 0)
		label.size = Vector2(label.get_minimum_size().x, 18)
		text_x += label.size.x + 4
	var crystal_x: float = 74 + 7 + _name_strip_width + 28
	_crystals_label.position = Vector2(crystal_x - 2, 7)
	_crystals_label.size = Vector2(59, 18)
	_crystal_icon.position = Vector2(crystal_x + 56, 10)
	_stars_label.position = Vector2(_star_strip_x + 4, 7)
	_stars_label.size = Vector2(48, 18)
	_star_icon.position = Vector2(_star_strip_x + 53, 10)
	_refresh_fullscreen_art()
	queue_redraw()


func _draw() -> void:
	if not _is_initialized:
		return
	var point: Vector2 = Vector2(74, 3)
	_indicator_left.draw(get_canvas_item(), point)
	_indicator_center.draw_rect(get_canvas_item(), Rect2(point + Vector2(7, 0), Vector2(_name_strip_width, 29)), true)
	_indicator_connector.draw(get_canvas_item(), point + Vector2(7 + _name_strip_width, 0))
	_indicator_center.draw_rect(get_canvas_item(), Rect2(point + Vector2(35 + _name_strip_width, 0), Vector2(67, 29)), true)
	_indicator_right.draw(get_canvas_item(), point + Vector2(102 + _name_strip_width, 0))
	_indicator_left.draw(get_canvas_item(), Vector2(_star_strip_x, 3))
	_indicator_center.draw_rect(get_canvas_item(), Rect2(_star_strip_x + 7, 3, 55, 29), true)
	_indicator_right.draw(get_canvas_item(), Vector2(_star_strip_x + 62, 3))


func _on_battles_button_pressed() -> void:
	if _in_garage:
		garage_pressed.emit()
	elif _in_battle:
		lobby_pressed.emit()


func _on_sound_button_pressed() -> void:
	var volume: float = SettingsStore.get_master_volume()
	if volume > 0.0:
		_last_audible_volume = volume
		SettingsStore.set_master_volume(0.0)
	else:
		SettingsStore.set_master_volume(_last_audible_volume)
	_refresh_sound_art()


func _refresh_sound_art() -> void:
	_sound_is_enabled = SettingsStore.get_master_volume() > 0.0
	var icon_art: Texture2D = ClassicSkin.texture("character_528@%d" % (1 if _sound_is_enabled else 2))
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var frame: int = int({"normal": 2, "hover": 3, "pressed": 4, "disabled": 1}[state])
		_set_native_style(_sound_button, state, ClassicSkin.texture("character_523@%d" % frame), Vector2(28, 29), icon_art, Vector2(1, 2))
	_finish_button(_sound_button, Vector2(28, 29))


## Through GraphicsSettings, like F11: the stored display mode, the Settings drop-down and settings.cfg follow the window.
func _on_fullscreen_button_pressed() -> void:
	GraphicsSettings.toggle_fullscreen()
	_refresh_fullscreen_art()


func _refresh_fullscreen_art() -> void:
	var mode: Window.Mode = get_window().mode
	var is_full: bool = mode == Window.MODE_FULLSCREEN or mode == Window.MODE_EXCLUSIVE_FULLSCREEN
	var suffix: String = "deactivateFullscreenClass" if is_full else "activateFullscreenClass"
	var icon_art: Texture2D = ClassicSkin.texture("alternativa.tanks.gui.panel.buttons.MainPanelFullscreenButton_" + suffix)
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var frame: int = int({"normal": 2, "hover": 3, "pressed": 4, "disabled": 1}[state])
		_set_native_style(_fullscreen_button, state, ClassicSkin.texture("character_523@%d" % frame), Vector2(28, 29), icon_art, Vector2(3, 4))
	_finish_button(_fullscreen_button, Vector2(28, 29))

# --- Defensive profile readers ---------------------------------------------------------------

## True at the top rank (Legend): the server sends xpForNextLevel 0 because there is no next rank. A profile with no
## xpForNextLevel key is not the top rank.
func _is_top_rank(profile: Dictionary) -> bool:
	return _read_int(profile, "xpForNextLevel", DEFAULT_XP_FOR_NEXT_LEVEL) <= 0


## (xp, xpForNextLevel) with xpForNextLevel ≥ 1 and xp clamped into 0..xpForNextLevel, so the
## label and the bar always agree; {} yields (0, DEFAULT_XP_FOR_NEXT_LEVEL); the top rank yields (1, 1), a full bar.
func _read_xp_progress(profile: Dictionary) -> Vector2i:
	if _is_top_rank(profile):
		return Vector2i(1, 1)
	var xp_for_next_level: int = maxi(_read_int(profile, "xpForNextLevel", DEFAULT_XP_FOR_NEXT_LEVEL), 1)
	var xp: int = clampi(_read_int(profile, "xp", 0), 0, xp_for_next_level)
	return Vector2i(xp, xp_for_next_level)


func _read_rank_id(profile: Dictionary) -> String:
	var rank_id: String = _read_string(_read_dictionary(profile, "rank"), "id", "").strip_edges().to_lower()
	if rank_id.is_empty():
		return DEFAULT_RANK_ID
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
	if value is StringName:
		return String(value)
	return fallback


## JSON numbers arrive as float; tolerate ints, floats, numeric strings and anything else (null).
func _read_int(source: Dictionary, key: String, fallback: int) -> int:
	var value: Variant = source.get(key)
	match typeof(value):
		TYPE_INT, TYPE_FLOAT:
			return int(value)
		TYPE_STRING:
			var value_text: String = value
			if value_text.is_valid_int():
				return int(value_text)
			return fallback
		_:
			return fallback


# --- Signal handlers -------------------------------------------------------------------------

func _on_event_bus_profile_updated(profile: Dictionary) -> void:
	_render_profile(profile)


func _on_garage_button_pressed() -> void:
	garage_pressed.emit()


func _on_shop_button_pressed() -> void:
	shop_pressed.emit()


func _on_missions_button_pressed() -> void:
	missions_pressed.emit()


func _on_friends_button_pressed() -> void:
	friends_pressed.emit()


func _on_clan_button_pressed() -> void:
	clan_pressed.emit()


func _on_settings_button_pressed() -> void:
	settings_pressed.emit()


func _on_quit_button_pressed() -> void:
	quit_pressed.emit()


func _on_return_button_pressed() -> void:
	return_pressed.emit()
