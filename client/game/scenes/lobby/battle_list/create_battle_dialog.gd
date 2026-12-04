class_name CreateBattleDialog
extends Window

## "Create battle" panel: the reference create form (client-main/src/forms/battlelist/CreateBattleForm.as), control for
## control, over the right third of the lobby (docs/UI_SPEC.md "CreateBattleDialog", docs/BATTLE_SPEC.md §8.8).
##
## FULL PARITY — owner request of 2026-09-24: TankiVerse parity. This REVERSES the owner's brief of 2026-09-21 ("the
## map-creating panel must be the same as in these photos, but I do NOT want the content below the map preview to be
## what is in the photos; I want it more simplified"), which had cut everything below the preview down to the mode row
## and one player stepper because the server had no field for the rest. The server now stores and enforces every
## setting (docs/PROTOCOL.md → battle.create), so the whole reference form is back. Kept from the owner's earlier
## decisions: the six-item theme picker (below), the red primary button's label "Create" — not the reference's "Start",
## because the server does not put the creator into the battle; the lobby SELECTS the new battle for them instead, as
## the reference does (BattleSelectModel.as:367-371, :826) — and the three-column lobby.
##
##   TOP (as before): "Name:" + the editable name (y 11, 25 characters, :374-376), pre-filled "<map> <MODE>" plus
##     " <format>" for any format but "Without Format" (setAutoName, :578-600) and re-filled on every map, theme, mode or
##     format change UNTIL the player types into it; "Map:" + the map combo and "Theme:" + the theme combo on one row
##     (y 46, :472-476, :851-853); the preview at (11, 81) (:433-434).
##   BELOW, the reference stack (onResize, :834-948; H = the frame's height, W its width):
##     - the preview is H - 465 high (`info.height`), a centred crop of the picture (BattleInfo's scrollRect) — less in CTF,
##       whose fourth settings row needs more than the reference's room (SETTINGS_ROOM) and takes it from the preview;
##     - the rank range slider at y H - 379 ([ClassicRankRange], SelectRank), starting at [rank - 2, rank + 2] (:219-229)
##       inside the map's range (:677-689);
##     - the mode buttons at y H - 344: a mode the map lacks is HIDDEN and the row re-flows, each button
##       int(previewW / visibleCount - 2.5) wide, 5 px apart (:693-700, :863-898);
##     - three steppers at y H - 264 (their captions 18 px above) ([ClassicNumStepper], NumStepper): the players —
##       "Max players" 2..map maximum in DM, "Max team size" 1..map maximum / 2 in team modes, reset to the maximum on
##       every map or mode change (:747-833) —, the time limit in minutes (0..999, default 15, :419-422) and the
##       mode's limit: Destroy limit (DM, TDM), Flag limit (CTF), Score in steps of 10 (CP) (:406-430);
##     - THE SETTINGS SECTION from `payCheck.y` = H - 219 (:910-911) down to the bottom row — see "MAP SETTINGS" below;
##     - bottom row at H - 42: Private battle on the left (:944-945), Create on the right (:947-948). Cancel is not in
##       the reference (its list button toggles the form) and sits left of Create — ASSUMPTION, BATTLE_SPEC.md §8.7.
##   BEHAVIOUR: the formats XP/BP, XP and BP turn Rearm (equipment change) Off and lock it, the others turn it back On
##   (:648-673); Create is enabled only with a time limit or the mode's limit, or with Supplies Off (PRO, :546-558); the
##   map list leaves out maps whose maximum rank is below the player's and LOCKS (greyed, the required rank's icon, not
##   selectable, listed last) maps whose minimum is above it (:131-154, controls/ComboListRenderer.as:42-55).
##   Reference quirks not copied (BATTLE_SPEC.md §8.7): the format combo overwriting a typed name (:653-671), the Start
##   button enabled by any name whatever the limits (:559-577), and a map without TDM forcing the mode (:701-719).
##
## MAP SETTINGS — owner request of 2026-09-24: "rewrite the settings section … use dropdowns to select settings", and, on
## 2026-10-10, "exactly this style": a [BattleSettingsPanel] (%SettingsPanel) in the original game's look — a bevelled panel of
## two columns of icon check boxes with the Format combo on top of the right one, and two tree groups whose check boxes hang
## off a line under their parent: Bonus boxes (repair kit, double armor, double damage, double speed) and Features
## (flashbang, overdrive). Untick every child and the parent switches itself Off; the rows and what each sends are
## [BattleSettingsTable]'s (Rearm, Bonus boxes, Supplies, Goldboxes, Protection, Flashbang, Overdrive, Autobalance,
## Friendly fire, Domination mode), then the Format combo, which has gameplay (the loadout restriction, Parkour's supplies)
## and so stays. A mode shows only the rows it offers (TDM, CTF and CP: Autobalance and Friendly fire; CTF: Domination mode
## as well); a hidden row keeps its state for when its mode comes back, but build_request() sends the row's per-mode "outside"
## value instead, never that state. Flashbang and Domination mode have no gameplay yet (Protection has since the protection
## modules of 2026-10-25, and starts On): their captions are grey
## with " *", a tooltip says so, and the %InactiveNote under the panel reads "* Not functional yet". Private battle stays the
## reference check box on the bottom row.
##
## HISTORY OF THE PICKERS, kept because the reasons still hold. REBUILT 2026-09-18, BY OWNER DECISION, over three
## passes the same day, and given back its night choice on 2026-09-20. The original dialog had ONE drop-down that mixed
## the themes the chosen map happened to ship with (SUMMER / WINTER / SUMMER_NIGHT / SPACE) with three "mood presets"
## bolted onto the same list, so a map offered a different set of looks from the map next to it. That was replaced by a
## season plus a separate WEATHER picker; the owner then asked for the weather picker to go, for STORM to become a fourth
## THEME, and for night to be a toggle; on the third pass they asked for the NIGHT TOGGLE to go as well. What ships:
##
##   %MapOption     one item per MAP (grouped by mapKey), localized name, sorted by that name.
##   %ThemeOption   SUMMER, AUTUMN, WINTER, STORM, then NIGHT and WINTER NIGHT — six items for a map that ships a
##                  winter variant, four (no WINTER, no WINTER NIGHT) for one that does not (2026-10-13)
##                  — never a theme the selected map cannot show.
##
## so "sandbox / autumn" is what a created battle is, and the battle list prints it as "Sandbox Autumn".
##
## NIGHT IS BACK, AS TWO EXTRA ITEMS RATHER THAN A SEPARATE CONTROL (owner's decision, 2026-09-20).
## The third pass had left everything behind the toggle standing on purpose — the server's `night`
## field on the create request and on the battle (`CreateBattleRequest.Night` / `Battle.Night` /
## `BattleDto.Night`), the battle list's moon badge, `AppState.battle_night`, `MapEnvironment`'s night
## branch with `theme_allows_night()` (STORM still refuses night) and `ui_shot --night` — precisely
## so that putting the choice back would be a few lines, and this is those lines. Rather than
## resurrecting a second control, the two combinations the owner actually wants are two more entries
## in the SAME drop-down: `THEME_ITEM_NIGHT` decodes to (theme SUMMER, night true) and
## `THEME_ITEM_WINTER_NIGHT` to (theme WINTER, night true) — see [method _selected_theme] and
## [method _selected_night]. A full theme × night matrix (an "Autumn Night", for instance) was not
## asked for and is not offered; `_entry_for_selection()` would resolve one correctly if it ever is,
## since its `night` parameter always did the right thing — only the picker was missing.
##
## WHICH MAP FILE A THEME LOADS. The catalog ships a map as one entry per variant, and those variants
## are real: a winter entry has its own snow-textured geometry and its own preview. So the choice
## picks the entry rather than only a tint — WINTER takes the map's winter entry, everything else its
## summer entry — and MapEnvironment's THEME_TABLE puts the theme's light and colour on top of
## whatever entry that was (AUTUMN and STORM have no geometry of their own anywhere, so they are light
## over the summer map). A map with only one variant, such as a space-only map, resolves to that one
## whatever is picked; see _entry_for_selection(). Nothing in the UI names a catalog theme any more —
## it is an internal detail of which file to load.
##
## Maps come from the shared AppState.map_catalog (BATTLE_SPEC.md §3); when it is still empty the
## dialog fetches it through NetClient.fetch_maps() and stores it with AppState.set_map_catalog().
## Confirming sends `battle.create` with the resolved entry's id, the mode, the player limit, the theme,
## the night flag, the NAME and every battle setting, which the server keeps on the battle and publishes to
## everyone (PROTOCOL.md → Battle) — that is what lets every player's battle list print the same row.

## A map that names no player limit (the server's catalog always does).
const FALLBACK_MAX_PLAYERS: int = 16

## The time stepper's default, in minutes: `minutes.value = 15` (CreateBattleForm.as:422). The form sends minutes × 60.
const DEFAULT_TIME_MINUTES: int = 15
## Every limit stepper runs 0..999 (CreateBattleForm.as:420-428).
const LIMIT_MAX: int = 999
## The points stepper steps by 10: `new NumStepper(10)` (CreateBattleForm.as:59).
const POINTS_STEP: int = 10
## The rank slider's own bounds: `minValue = 1; maxValue = 31` (CreateBattleForm.as:437-438).
const RANK_MIN: int = 1
const RANK_MAX: int = 31

## The format combo's five items in the reference's order, type 0..4 (CreateBattleForm.as:478-503), each with the wire
## code the server reads (PROTOCOL.md → battle.create `format`). The reference labels are English literals in every
## language (no locale key; neither locale/ru/Text.as nor the decompiled original names a format), so the Russian
## "Без формата" and "Паркур" in strings.csv are ASSUMPTIONS; XP/BP, XP and BP stay as they are. _refresh_setting_texts
## translates the items with the rest of the grid.
const FORMAT_ITEMS: Array[Dictionary] = BattleSettingsTable.FORMAT_ITEMS
const FORMAT_NONE: String = "NONE"
## The formats that force Equipment change (Rearm) off (CreateBattleForm.as:648-673, LobbyManager.java:608-610).
const RESTRICTED_FORMATS: Array[String] = ["XP_BP", "XP", "BP"]
## The settings grid's Format cell: its id beside BattleSettingsTable's row ids (select_setting / open_setting_dropdown)
## and its caption.
const FORMAT_ID: String = "format"
const FORMAT_CAPTION_KEY: String = "CREATE_FORMAT"
## The row that restricted formats lock Off (BattleSettingsTable "rearm" = equipmentChange).
const REARM_ID: String = "rearm"
## The row whose Off enables Create whatever the limits (Supplies Off = PRO, calculatePayment :546-558).
const SUPPLIES_ID: String = "supplies"

## The longest battle name the dialog lets the player type: the original's `nameGame.maxChars`
## (CreateBattleForm.as:376). The server cuts a longer one to the same 25 (PROTOCOL.md → battle.create),
## so this is the limit the player is SHOWN, not the only place it is enforced.
const NAME_MAX_LENGTH: int = 25

## The four game modes in the order of their buttons, and the one selected first: the original starts on
## Deathmatch (`typeGame = "DM"`, CreateBattleForm.as:96).
const MODE_CODES: Array[String] = ["DM", "TDM", "CTF", "CP"]
const DEFAULT_MODE: String = "DM"

## Catalog entry themes, which are no longer shown anywhere: they only say which map FILE a choice
## loads. WINTER is the one a choice asks for by name; SUMMER is the fallback; SUMMER_NIGHT is what a
## night choice prefers, resolved by _entry_for_selection().
const ENTRY_THEME_WINTER: String = "WINTER"
const ENTRY_THEME_NIGHT: String = "SUMMER_NIGHT"
const ENTRY_THEME_SUMMER: String = "SUMMER"
## The one entry of a Halloween map that is not its winter file: chosen by the
## HALLOWEEN item, never by a night or a winter choice.
const ENTRY_THEME_HALLOWEEN: String = "HALLOWEEN"

## The two extra %ThemeOption entries beyond MapEnvironment.THEMES: a night preset on the summer
## look and one on the winter look. Their metadata strings reuse ENTRY_THEME_NIGHT's and
## ENTRY_THEME_WINTER's own spelling on purpose — a night choice and a "night" catalog preference
## mean almost the same thing — but are kept as separate constants so a reader is never made to
## wonder whether changing one changes the other. Decoded by _selected_theme() / _selected_night();
## selectable from a tool through select_map()'s `theme` parameter, same as the base four.
const THEME_ITEM_NIGHT: String = "SUMMER_NIGHT"
const THEME_ITEM_WINTER_NIGHT: String = "WINTER_NIGHT"

# --- Geometry, in pixels inside the frame (the window is one third of the stage wide, see _layout_original) ------
## The header art strip that the window skin draws above the frame; the Frame node starts this far down.
const FRAME_TOP: float = 25.0
## Every control starts at x = 11 and ends 11 from the right edge (CreateBattleForm.as:433, :947).
const MARGIN: float = 11.0
## nameGame.y (CreateBattleForm.as:374) and mapsCombo.y / themeCombo.y (:472, :475).
const NAME_Y: float = 11.0
const COMBO_Y: float = 46.0
## Where the preview starts: `info.x = 11; info.y = 81` (CreateBattleForm.as:433-434).
const PREVIEW_Y: float = 81.0
## Where the fields start, right of the "Name:" / "Map:" labels. The photos put the name input at x 58 and the map combo at
## x 59; the original derives it from the label width + 10 (:373, :473), which is 48 + 10 for its English labels.
const FIELD_X: float = 58.0
## Gap between a right-aligned label and the field it names (panel 1.png: "Name:" ends at x 51, its field starts at 58).
const LABEL_GAP: float = 7.0
## Width of the "Theme:" label that sits left of the theme combo (panel 1.png: x 332..370, combo at 377).
const THEME_LABEL_WIDTH: float = 52.0
## Height of the input and of both combos: the SWF strip art is 30 px high and is never scaled (ClassicStyleBox).
const ROW_HEIGHT: float = 30.0
## Thickness of the preview's dark border (panel 1.png shows about 4 px above and below the picture).
const PREVIEW_BORDER: float = 4.0
## The shortest the reference's own rule lets the preview become: H - 465 at its smallest frame (530 - 465 = 65). CTF's
## extra settings row comes out of it (SETTINGS_ROOM).
const PREVIEW_MIN_HEIGHT: float = 65.0
## `info.height = mainBackground.height - 465` (CreateBattleForm.as:860).
const PREVIEW_HEIGHT_FROM_BOTTOM: float = 465.0
## `selectRang.y = info.height + 86` (CreateBattleForm.as:861): 5 px under the preview, which starts at y 81.
const RANK_GAP: float = 5.0
## `dmCheck.y = selectRang.y + 35` (:864).
const MODES_BELOW_RANK: float = 35.0
## `players.y = dmCheck.y + 80` (:899-900) — the stepper's own origin; its caption is 18 px above it.
const STEPPERS_BELOW_MODES: float = 80.0
## `payCheck.y = players.y + 45` (:910-911): where the settings section starts, H - 219.
const PAY_BELOW_STEPPERS: float = 45.0
## A TankCheckBox frame is 27 x 28 (Private battle).
const CHECK_HEIGHT: float = 28.0
## The settings panel (MAP SETTINGS in the class doc) spans the preview's width, and the "* Not functional yet" note sits 2 px
## under it, in the captions' type. Its height is what its tallest column needs: the two tree groups make the left column
## nine rows in the team modes and seven in Deathmatch, more than the 177 px the reference stack leaves between H - 219 and the
## bottom row (SETTINGS_ROOM), and _layout_original() takes the difference from the preview, which is the only elastic part.
const SETTINGS_V_GAP: int = 6
const INACTIVE_NOTE_GAP: float = 2.0
## Space between two mode buttons (CreateBattleForm.as: `ctfCheck.x = tdmCheck.width + tdmCheck.x + 5`).
const MODE_GAP: float = 5.0
## `dmCheck.width = int(info.width / countEnable - 2.5)` (:878).
const MODE_WIDTH_TRIM: float = 2.5
## The mode buttons use the BigButton skin, whose SWF art is 50 px high (assets.button.bigbutton_*); the photos' are 45.
const MODE_HEIGHT: float = 50.0
## Private, Cancel and Create sit on the bottom row, `mainBackground.height - 42` (CreateBattleForm.as:944-948).
const BOTTOM_ROW_HEIGHT: float = 42.0
## The buttons on that row: 95 x 30, Cancel 10 px left of Create.
const BUTTON_SIZE: Vector2 = Vector2(95.0, 30.0)
const CANCEL_GAP: float = 10.0
## The room the reference stack leaves the settings section: from `payCheck.y` (H - 219) down to the bottom row (H - 42), 177 px
## at every window size (465 - 81 - 5 - 35 - 80 - 45 - 42). A section that needs more — and SETTINGS_V_GAP of air above the bottom
## row, ASSUMPTION: the grid's own row gap — takes the difference from the preview's height.
const SETTINGS_ROOM: float = PREVIEW_HEIGHT_FROM_BOTTOM - PREVIEW_Y - RANK_GAP - MODES_BELOW_RANK - STEPPERS_BELOW_MODES \
		- PAY_BELOW_STEPPERS - BOTTOM_ROW_HEIGHT

var _is_loading: bool = false
## mapKey (the entry id when an entry has no mapKey) -> Array of MapInfo Dictionaries, catalog order.
var _map_groups: Dictionary = {}
## The pressed mode button's code ("DM" ...), "" while the selected map offers no mode at all.
var _mode: String = DEFAULT_MODE
## True once the player has typed into the name field: from then on the map / mode do not overwrite it. The original
## calls the opposite state `autoname` (CreateBattleForm.as:64).
var _name_by_hand: bool = false
## Mode code -> its button, in MODE_CODES order.
var _mode_buttons: Dictionary[String, Button] = {}
## The selected format's wire code (FORMAT_ITEMS), "NONE" until the combo says otherwise.
var _format: String = FORMAT_NONE
## The Format combo, which lives on top of the settings panel's right column.
var _format_option: OptionButton = null

@onready var _battle_name: LineEdit = %BattleName
@onready var _map_option: OptionButton = %MapOption
@onready var _theme_option: OptionButton = %ThemeOption
@onready var _rank_range: ClassicRankRange = %RankRange
@onready var _players: ClassicNumStepper = %PlayersStepper
@onready var _minutes: ClassicNumStepper = %TimeStepper
@onready var _kills: ClassicNumStepper = %KillsStepper
@onready var _flags: ClassicNumStepper = %FlagsStepper
@onready var _points: ClassicNumStepper = %PointsStepper
@onready var _settings_panel: BattleSettingsPanel = %SettingsPanel
@onready var _inactive_note: Label = %InactiveNote
@onready var _private_check: ClassicTankCheckBox = %PrivateCheck


func _ready() -> void:
	_map_option.item_selected.connect(_on_map_option_item_selected)
	_theme_option.item_selected.connect(_on_theme_option_item_selected)
	_battle_name.text_changed.connect(_on_battle_name_text_changed)
	_battle_name.focus_exited.connect(_on_battle_name_focus_exited)
	_battle_name.text_submitted.connect(_on_battle_name_text_submitted)
	%CreateAction.pressed.connect(_on_confirmed)
	%CancelAction.pressed.connect(hide)
	close_requested.connect(hide)
	get_parent().get_viewport().size_changed.connect(_layout_original)
	EventBus.map_catalog_updated.connect(_on_event_bus_map_catalog_updated)
	_battle_name.max_length = NAME_MAX_LENGTH
	# The combos keep the width the layout gives them (the reference's TankCombo is sized by the form, :851-853); a long or
	# icon-carrying item — a locked map's rank icon — must not grow one into its neighbour. The Format combo, in the settings
	# panel, is made the same way.
	for option: OptionButton in [_map_option, _theme_option]:
		option.fit_to_longest_item = false
		option.clip_text = true
	_setup_settings()
	# The picture frame is the details panel's own preview frame — the window's bevel with no fill, the picture
	# is the fill — but with a border thick enough to read as one, as in the photos.
	var preview_border: ClassicStyleBox = ClassicSkin.window(true)
	preview_border.center_texture = null
	preview_border.set_content_margin_all(PREVIEW_BORDER)
	%PreviewFrame.add_theme_stylebox_override("panel", preview_border)
	_setup_mode_buttons()
	_populate_themes()
	_refresh_texts()
	_populate_maps()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_refresh_texts()
		# Map names are localized and sorted by that name: rebuild, keeping map + season + mode.
		_populate_maps()
		# The settings captions and the note change height and width with the language.
		_layout_original()


## Opens the dialog centred. When the shared catalog is empty it is fetched first;
## if that fails (or yields no maps) a toast is shown and the dialog stays closed.
func open() -> void:
	if _is_loading:
		return
	# Already up (the list's own Create button is still clickable beside the form): a second call must not
	# throw away a name the player has typed.
	if visible:
		return
	if _map_option.item_count == 0:
		if AppState.map_catalog.is_empty():
			_is_loading = true
			var result: Dictionary = await NetClient.fetch_maps()
			if not is_instance_valid(self) or not is_inside_tree():
				return
			_is_loading = false
			if not bool(result.get("ok", false)):
				EventBus.toast_requested.emit(tr("ERROR_GENERIC"))
				return
			var data: Variant = result.get("data")
			if data is Array:
				# Emits map_catalog_updated, which repopulates the option buttons.
				AppState.set_map_catalog(data as Array)
		if _map_option.item_count == 0:
			_populate_maps()
		if _map_option.item_count == 0:
			EventBus.toast_requested.emit(tr("ERROR_GENERIC"))
			return
	# The player's rank decides which maps are listed and locked and where the rank range starts, as the reference's
	# `currentRang` setter does on every opening (CreateBattleForm.as:219-229): re-list the maps, then [rank-2, rank+2]
	# inside the selected map's range. Every other setting keeps what the player chose last time (the reference reuses
	# one form object); the players stepper is reset with the map, as the reference's is.
	_populate_maps()
	_reset_rank_range()
	# The reference resets the players stepper to the selected map's maximum on every opening (`set maps`, :169).
	_apply_mode()
	# Every opening starts from the automatic name for what is selected, not from whatever an earlier,
	# cancelled opening was typed over.
	_name_by_hand = false
	_refresh_auto_name()
	_refresh_validation()
	_layout_original()
	show()


## Selects the map [param map_key] and, when [param theme] names one of MapEnvironment.THEMES or one
## of the two night items ([constant THEME_ITEM_NIGHT] / [constant THEME_ITEM_WINTER_NIGHT]), that
## item. False when the map is not listed, or is listed LOCKED for the player's rank (a locked map cannot be picked,
## ComboListRenderer.as:42-55). Used by tools (ui_shot.gd) and checks; the dialog itself never calls it.
func select_map(map_key: String, theme: String = "") -> bool:
	for i: int in _map_option.item_count:
		if str(_map_option.get_item_metadata(i)) != map_key:
			continue
		if _map_option.is_item_disabled(i):
			return false
		_map_option.select(i)
		_populate_themes()
		_select_theme_item(theme)
		_apply_map(_selected_map(), true)
		return true
	return false


## Presses the mode button of [param mode_code] ("DM", "TDM", "CTF" or "CP", any case). False — and nothing changes —
## when the code is not one of the four or the selected map does not offer it (its button is hidden). What a click on
## that button does, and what tools and checks call. Like the reference's triggerTypeGame (CreateBattleForm.as:747-833)
## it resets the players stepper and shows the mode's limit stepper and team options.
func select_mode(mode_code: String) -> bool:
	var wanted: String = mode_code.strip_edges().to_upper()
	var button: Button = _mode_buttons.get(wanted)
	if button == null or not button.visible:
		return false
	_mode = wanted
	_show_mode_selection()
	_apply_mode()
	_refresh_auto_name()
	_refresh_validation()
	return true


## Selects the format whose wire code is [param code] ("NONE", "XP_BP", "XP", "BP", "PARKOUR"), as picking it in the
## combo does. False for anything else. Used by tools and checks.
func select_format(code: String) -> bool:
	var wanted: String = code.strip_edges().to_upper()
	for index: int in _format_option.item_count:
		if str(_format_option.get_item_metadata(index)) == wanted:
			_format_option.select(index)
			_on_format_option_item_selected(index)
			return true
	return false


## Whether Create is enabled right now (the reference's calculatePayment, CreateBattleForm.as:546-558).
func can_create() -> bool:
	return not (%CreateAction as Button).disabled


## Sets the setting [param id] (a BattleSettingsTable row id: "rearm", "bonus_boxes", "supplies", "gold_boxes", "protection",
## "flashbang", "overdrive", "autobalance", "friendly_fire", "domination") to [param value] (true = On), as clicking its
## check box does — "bonus_boxes" is the Bonus boxes parent, and "flashbang" / "overdrive" are boxes of the Features
## group (turning one On under an Off group switches the group On). False — and nothing changes — for an unknown id or a locked
## switch (Rearm under a restricted format). The setting need not be offered by the current mode: like a hidden row, it keeps the
## choice for when its mode comes back. Used by tools and checks.
func select_setting(id: String, value: bool) -> bool:
	if id == FORMAT_ID or BattleSettingsTable.row(id).is_empty():
		return false
	return _settings_panel.select(id, value)


## What the setting [param id] says now (true = On, for "gold_boxes" too: Goldboxes On), whether or not the current mode offers
## it. A Features row counts only while the group is On, Bonus boxes only while at least one crate is ticked. False for an
## unknown id.
func setting_value(id: String) -> bool:
	return _settings_panel.value(id)


## Whether the current mode offers the setting [param id] (its box is shown). The Format combo and the Features group are always
## offered.
func is_setting_offered(id: String) -> bool:
	return _settings_panel.is_offered(id)


## Whether the switch of the setting [param id] is locked (Rearm under a restricted format).
func is_setting_locked(id: String) -> bool:
	return _settings_panel.is_locked(id)


## The check box of the setting [param id], or of a crate (BattleSettingsTable.BONUS_KINDS' id); null for an unknown id. For
## checks.
func setting_check(id: String) -> ClassicTankCheckBox:
	return _settings_panel.check(id)


## The Format combo for FORMAT_ID, null for any other id (the other settings are check boxes now). For checks.
func setting_option(id: String) -> OptionButton:
	return _format_option if id == FORMAT_ID else null


## Opens the list of the Format combo (FORMAT_ID) — what a click on it does; tools/ui_shot.gd --dialog-open photographs it.
## False for any other id or a combo that is not on screen.
func open_setting_dropdown(id: String) -> bool:
	var option: OptionButton = setting_option(id)
	if option == null or not option.is_visible_in_tree():
		return false
	option.show_popup()
	return true


## Ticks or unticks the crate [param kind_id] of Bonus boxes (BattleSettingsTable.BONUS_KINDS' `id`: "bonus_repair_kit",
## "bonus_double_armor", "bonus_double_damage", "bonus_double_speed"), as clicking its box does: unticking the last one switches
## Bonus boxes Off. False for an unknown id. Used by tools and checks.
func select_bonus_kind(kind_id: String, value: bool) -> bool:
	return _settings_panel.select_bonus_kind(kind_id, value)


## Whether the crate [param kind_id] counts now: Bonus boxes On and its box ticked.
func bonus_kind_value(kind_id: String) -> bool:
	return _settings_panel.bonus_kind_value(kind_id)


## Switches the Features group as clicking its parent does (both off is "Features Off").
func set_features_on(value: bool) -> void:
	_settings_panel.set_features_on(value)


## Whether the Features group is On: Flashbang or Overdrive is ticked.
func features_on() -> bool:
	return _settings_panel.features_on()


## Selects the %ThemeOption item [param theme] names: one of MapEnvironment.THEMES, or
## [constant THEME_ITEM_NIGHT] / [constant THEME_ITEM_WINTER_NIGHT] for the two night presets. Any
## other spelling (including "") leaves the current selection alone, the same as _select_metadata().
func _select_theme_item(theme: String) -> void:
	var wanted: String = theme.strip_edges().to_upper()
	if wanted == THEME_ITEM_NIGHT or wanted == THEME_ITEM_WINTER_NIGHT:
		_select_metadata(_theme_option, wanted)
		return
	_select_metadata(_theme_option, MapEnvironment.normalize_theme(wanted))


func _on_map_option_item_selected(_index: int) -> void:
	# A new map resets the players stepper and pulls the rank range inside its bounds (onChange,
	# CreateBattleForm.as:674-742) — and brings its own themes: winter only where the map has one.
	_populate_themes()
	_apply_map(_selected_map(), true)


func _on_theme_option_item_selected(_index: int) -> void:
	# The theme can change WHICH catalog entry is loaded (winter has its own geometry), so the
	# preview, the mode buttons and the player limit are all re-read from the new entry.
	_apply_map(_selected_map(), false)


func _on_event_bus_map_catalog_updated(_maps: Array) -> void:
	_populate_maps()


## LineEdit emits text_changed for what the PLAYER does to the field (typing, pasting, deleting) and never for text set
## from code, so this is exactly "edited by hand": the automatic name stops following the map and the mode.
func _on_battle_name_text_changed(_new_text: String) -> void:
	_name_by_hand = true


## Leaving the field EMPTY hands the name back to the automatic one, as the original does when its field loses focus
## with nothing in it (CreateBattleForm.as:614-620).
func _on_battle_name_focus_exited() -> void:
	if _battle_name.text.strip_edges().is_empty():
		_name_by_hand = false
		_refresh_auto_name()


func _on_battle_name_text_submitted(_submitted: String) -> void:
	_on_confirmed()


func _on_mode_button_pressed(mode_code: String) -> void:
	# A ButtonGroup keeps the pressed one pressed when it is clicked again; select_mode() re-asserts that
	# and does the rest.
	select_mode(mode_code)


func _on_confirmed() -> void:
	# Enter in the name field reaches here too; it must obey the same rule as the button.
	if not can_create():
		return
	var payload: Dictionary = build_request()
	if payload.is_empty():
		EventBus.toast_requested.emit(tr("ERROR_GENERIC"))
		return
	if not NetClient.send_message("battle.create", payload):
		EventBus.toast_requested.emit(tr("ERROR_CONNECTION_LOST"))
	else:
		hide()


## The `battle.create` payload for what is selected now, or {} when there is nothing to create (no map, or a map that
## offers no mode). Every field the server reads (docs/PROTOCOL.md → battle.create). Public so a check can read the
## request without a socket.
##
## `maxPlayers` is the TOTAL: the stepper's value in DM, twice the team size in team modes (the reference sends the
## team size itself, BattleSelectModel.as:845-904; this wire always carried the total). `timeLimitSeconds` is the
## stepper's minutes × 60 (`get time()`, CreateBattleForm.as:286-289). `scoreLimit` is the mode's own limit stepper.
## MAP SETTINGS: every BattleSettingsTable row is always sent under its wire key (equipmentChange, bonuses, proBattle,
## goldDropZones, protection, flashbang, overdrive, autoBalance, friendlyFire, dominationMode) — the check box's value
## when the mode offers the row, the row's "outside" value when it does not (BattleSettingsTable.wire_value), so a choice made
## under another mode is never sent — and `bonusKinds`, the crates that are ticked while Bonus boxes is On (empty otherwise).
## `bonuses` is the Bonus boxes switch whatever Supplies says (the reference sent its inverse, `inventory`, only for PRO,
## BattleSelectModel.as:826-842). The server normalises all of it again.
func build_request() -> Dictionary:
	var map_info: Dictionary = _selected_map()
	var map_id: String = _read_string(map_info, "id")
	var mode_code: String = _selected_mode()
	if map_id.is_empty() or mode_code.is_empty():
		return {}
	var team: bool = mode_code != "DM"
	# The theme travels with the battle, unlike the client-only mood preset it replaces: the server
	# keeps it and publishes it to every player (PROTOCOL.md → Battle), which is what lets the battle
	# list print the same caption for everyone. `night` travels with it again as of 2026-09-20 — see
	# the class doc's "NIGHT IS BACK" note; the server still forces it false for STORM regardless of
	# what is sent (Battle.cs:30), so there is nothing to guard here. The NAME travels with them and the server
	# cleans it once more (trim, collapse, cut to 25), so nothing here has to be trusted by the other players.
	var request: Dictionary = {
		"mapId": map_id,
		"mode": mode_code,
		"maxPlayers": _players.value * 2 if team else _players.value,
		"theme": _selected_theme(),
		"night": _selected_night(),
		"name": _name_for_request(),
		"timeLimitSeconds": _minutes.value * 60,
		"scoreLimit": _limit_stepper().value,
		"minRank": _rank_range.min_rank,
		"maxRank": _rank_range.max_rank,
		"privateBattle": _private_check.button_pressed,
		"format": _format,
	}
	request.merge(_settings_panel.request_fields(mode_code))
	return request


func _refresh_texts() -> void:
	title = tr("CREATE_TITLE")
	ClassicSkin.apply_window(%Frame, "BATTLE_CREATE")
	_settings_panel.refresh_texts()
	_inactive_note.text = tr(BattleSettingsTable.INACTIVE_NOTE_KEY)


## The four buttons share one ButtonGroup, so exactly one is pressed at any time. They start with Deathmatch pressed
## (the scene sets it, and _mode says the same).
func _setup_mode_buttons() -> void:
	var group: ButtonGroup = ButtonGroup.new()
	_mode_buttons["DM"] = %DmButton as Button
	_mode_buttons["TDM"] = %TdmButton as Button
	_mode_buttons["CTF"] = %CtfButton as Button
	_mode_buttons["CP"] = %CpButton as Button
	for mode_code: String in MODE_CODES:
		var button: Button = _mode_buttons[mode_code]
		button.button_group = group
		button.pressed.connect(_on_mode_button_pressed.bind(mode_code))
		# BigButton defines normal / hover / pressed / disabled but not the hovered-and-pressed state, which would
		# fall through to the engine's default look: the pressed one stays the pressed one under the mouse.
		button.add_theme_stylebox_override("hover_pressed", button.get_theme_stylebox("pressed"))
	_show_mode_selection()


## The settings below the mode row, set once to the reference form's initial state (ConfigUI, CreateBattleForm.as:
## 379-510): time 15 minutes, every limit 0..999 at 0 (the points one in steps of 10), Private unticked, format "Without
## Format"; every box of the settings panel on its BattleSettingsTable default. They keep whatever the player sets
## afterwards, across openings, as the reference's single form object does.
func _setup_settings() -> void:
	_minutes.min_value = 0
	_minutes.max_value = LIMIT_MAX
	_minutes.value = DEFAULT_TIME_MINUTES
	for limit: ClassicNumStepper in [_kills, _flags, _points]:
		limit.min_value = 0
		limit.max_value = LIMIT_MAX
		limit.value = 0
	_points.step = POINTS_STEP
	_private_check.set_pressed_no_signal(false)
	_format_option = _settings_panel.format_option()
	_format = FORMAT_NONE
	_settings_panel.changed.connect(_on_settings_panel_changed)
	for stepper: ClassicNumStepper in [_players, _minutes, _kills, _flags, _points]:
		stepper.number_changed.connect(_on_setting_value_changed)
	_format_option.item_selected.connect(_on_format_option_item_selected)
	_inactive_note.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_inactive_note.add_theme_color_override(&"font_color", BattleSettingsPanel.INACTIVE_INK)


## What the mode decides (triggerTypeGame, CreateBattleForm.as:747-833): the players stepper's caption, range and value
## — "Max players" 2..maxP = maxP in DM, "Max team size" 1..maxP/2 = maxP/2 in team modes, reset on every call — which
## limit stepper shows, and which rows the settings panel shows (BattleSettingsTable: every row in every mode but Autobalance
## and Friendly fire, which the team modes add, and Domination mode, which CTF adds). A hidden row keeps its state for
## when its mode comes back; build_request() does not read it meanwhile.
func _apply_mode() -> void:
	var max_players: int = _map_max_players(_selected_map())
	var team: bool = _mode != "DM"
	@warning_ignore("integer_division")
	var team_size: int = maxi(max_players / 2, 1)
	if team:
		_players.caption = "CREATE_MAX_TEAM_SIZE"
		_players.max_value = team_size
		_players.min_value = 1
		_players.set_value_no_signal(team_size)
	else:
		_players.caption = "CREATE_MAX_PLAYERS"
		_players.max_value = max_players
		_players.min_value = 2
		_players.set_value_no_signal(max_players)
	_kills.visible = _mode == "DM" or _mode == "TDM"
	_flags.visible = _mode == "CTF"
	_points.visible = _mode == "CP"
	_settings_panel.set_mode(_mode)
	_inactive_note.visible = _settings_panel.any_inactive_offered()
	_layout_original()


## The limit stepper the current mode shows (the one `scoreLimit` is read from).
func _limit_stepper() -> ClassicNumStepper:
	match _mode:
		"CTF":
			return _flags
		"CP":
			return _points
		_:
			return _kills


## Create's rule (calculatePayment, CreateBattleForm.as:546-558): with PRO — Supplies Off — it is always enabled;
## otherwise the battle needs a time limit or the mode's limit — DM and TDM a destroy limit, CTF a flag limit, CP a points
## limit. The name is never the blocker here: an empty field sends the automatic name. No map or no mode disables it too.
func _refresh_validation() -> void:
	var allowed: bool = false
	if not _read_string(_selected_map(), "id").is_empty() and not _selected_mode().is_empty():
		allowed = not setting_value(SUPPLIES_ID) or _minutes.value > 0 or _limit_stepper().value > 0
	(%CreateAction as Button).disabled = not allowed


## [rank - 2, rank + 2] for the player's rank, inside the selected map's range (CreateBattleForm.as:219-229, :677-689).
func _reset_rank_range() -> void:
	var map_info: Dictionary = _selected_map()
	_rank_range.reset_for_rank(AppState.own_rank(), _map_min_rank(map_info), _map_max_rank(map_info))


func _on_setting_value_changed(_new_value: int) -> void:
	_refresh_validation()


## A box of the settings panel changed. Supplies decides Create's rule (Supplies Off = PRO enables it whatever the limits);
## every other row is only read by build_request(). Bonus boxes and Supplies are independent now — the reference's
## `inventoryCheck.checked = !payCheck.checked` (onPayCheckClick, CreateBattleForm.as:534-545) is not copied, because the
## owner's table lists them as two settings of their own. A tree group opening or folding changes the panel's height, which the
## preview gives and takes back, so the layout runs again.
func _on_settings_panel_changed(id: String) -> void:
	if id == SUPPLIES_ID:
		_refresh_validation()
	_layout_original()


## onModeChange (CreateBattleForm.as:648-673): XP/BP, XP and BP untick and hide Equipment change; here Rearm is set Off
## and locked (the box's disabled look, so the player sees why it cannot be changed) instead of hidden, which would re-flow
## the column under the pointer. "Without Format" and Parkour set it back On and unlock it. The automatic name gains the
## format.
func _on_format_option_item_selected(index: int) -> void:
	var code: Variant = _format_option.get_item_metadata(index)
	_format = str(code) if code is String else FORMAT_NONE
	var restricted: bool = RESTRICTED_FORMATS.has(_format)
	_settings_panel.set_locked(REARM_ID, false)
	var _selected: bool = _settings_panel.select(REARM_ID, not restricted)
	_settings_panel.set_locked(REARM_ID, restricted)
	_refresh_auto_name()
	_layout_original()


## The theme items of the selected map, rebuilt whenever the map changes. OptionButton items are auto-translated
## like scene text, so the caption's translation key is the item text and the encoded choice is the metadata. The
## base themes come first, in MapEnvironment.THEMES' own order; [constant THEME_ITEM_NIGHT] and
## [constant THEME_ITEM_WINTER_NIGHT] are appended after them.
##
## WINTER and WINTER NIGHT are offered only for a map that ships a winter variant (owner, 2026-10-13: "if a map
## does not have winter textures inside it, it should not have winter and winter night theme support"): winter is
## a map file of its own, with snow on the ground, and a map without one has nothing to show for the name — see
## [method map_offers_winter]. The choice the player had is kept when the new map still offers it; otherwise it
## goes back to the default.
func _populate_themes() -> void:
	var previous: String = _metadata_of(_theme_option)
	var entries: Array = _entries_of(_selected_map_key())
	var winter: bool = map_offers_winter(entries)
	var winter_only: bool = map_is_winter_only(entries)
	_theme_option.clear()
	_theme_option.disabled = false
	if map_is_night_only(entries):
		# A night-only map (map-settings night="always", the Christmas map) has one look and nothing to pick: the combo
		# shows it, greyed out, and the server makes every battle on it a night one whatever is sent.
		var key: String = THEME_ITEM_WINTER_NIGHT if winter else THEME_ITEM_NIGHT
		_theme_option.add_item("MAP_THEME_WINTER_NIGHT" if winter else "MAP_THEME_NIGHT", 0)
		_theme_option.set_item_metadata(0, key)
		_theme_option.select(0)
		_theme_option.disabled = true
		return
	if map_offers_halloween(entries):
		_populate_halloween_themes(winter, previous)
		return
	for theme: String in MapEnvironment.THEMES:
		if theme == MapEnvironment.THEME_WINTER and not winter:
			continue
		# A winter-only map (its summer file is not shipped) has winter looks only: the other themes would be a summer
		# sky over snow.
		if winter_only and theme != MapEnvironment.THEME_WINTER:
			continue
		var index: int = _theme_option.item_count
		_theme_option.add_item(str(MapPreviews.THEME_KEYS.get(theme, theme)), index)
		_theme_option.set_item_metadata(index, theme)
	for item: Dictionary in [
			{"key": THEME_ITEM_NIGHT, "label": "MAP_THEME_NIGHT"},
			{"key": THEME_ITEM_WINTER_NIGHT, "label": "MAP_THEME_WINTER_NIGHT"}]:
		if str(item["key"]) == THEME_ITEM_WINTER_NIGHT and not winter:
			continue
		if str(item["key"]) == THEME_ITEM_NIGHT and winter_only:
			continue
		var index: int = _theme_option.item_count
		_theme_option.add_item(str(item["label"]), index)
		_theme_option.set_item_metadata(index, str(item["key"]))
	_select_metadata(_theme_option, MapEnvironment.THEME_WINTER if winter_only else MapEnvironment.DEFAULT_THEME)
	_select_metadata(_theme_option, previous)


## The theme items of an authored Halloween map: its own HALLOWEEN look and its NIGHT (owner request of 2026-10-15: an
## ordinary map with the original Halloween skybox, a ground mist and — on the night only — falling ash; no winter night).
## The night item is the ordinary one: the server keeps the HALLOWEEN theme and the night flag, the client puts the night
## light over the Halloween visual and lets the ash fall. The day presets (summer, autumn, storm, winter) are not lights
## over a Halloween map and are not offered. [param winter] is unused (the map ships no winter file); it stays for callers.
func _populate_halloween_themes(_winter: bool, previous: String) -> void:
	_theme_option.add_item(str(MapPreviews.THEME_KEYS.get(MapEnvironment.THEME_HALLOWEEN, "MAP_THEME_HALLOWEEN")), 0)
	_theme_option.set_item_metadata(0, MapEnvironment.THEME_HALLOWEEN)
	_theme_option.add_item("MAP_THEME_NIGHT", 1)
	_theme_option.set_item_metadata(1, THEME_ITEM_NIGHT)
	_theme_option.select(0)
	_select_metadata(_theme_option, previous)


## Whether a map — its catalog [param entries] — is an authored Halloween map: one of its entries has the HALLOWEEN
## theme (BattleService creates a battle on that entry with the HALLOWEEN look whatever the request says).
static func map_offers_halloween(entries: Array) -> bool:
	for entry: Variant in entries:
		if entry is Dictionary and _entry_theme(entry as Dictionary) == ENTRY_THEME_HALLOWEEN:
			return true
	return false


## Whether a map — its catalog [param entries] — is played by night only (MapInfoDto.nightOnly, `<map-settings night="always">`).
static func map_is_night_only(entries: Array) -> bool:
	for entry: Variant in entries:
		if entry is Dictionary and bool((entry as Dictionary).get("nightOnly", false)):
			return true
	return false


## Whether a map — its catalog [param entries], one per variant — can be played in WINTER (and so in WINTER NIGHT):
## it ships a winter variant. THE ONE PLACE THE CLIENT DECIDES IT; the server refuses the theme on the same test
## (BattleService: a WINTER battle on an entry that is not the map's winter variant is created as SUMMER).
static func map_offers_winter(entries: Array) -> bool:
	for entry: Variant in entries:
		if entry is Dictionary and _entry_theme(entry as Dictionary) == ENTRY_THEME_WINTER:
			return true
	return false


## Whether a map — its catalog [param entries] — ships winter variants and nothing else (Sandal, Canyon, Bobruisk, Cross):
## then every look it offers is a winter look. The server creates any request on it as WINTER
## (MapCatalog.IsWinterOnly).
static func map_is_winter_only(entries: Array) -> bool:
	var seen: bool = false
	for entry: Variant in entries:
		if not (entry is Dictionary):
			continue
		if _entry_theme(entry as Dictionary) != ENTRY_THEME_WINTER:
			return false
		seen = true
	return seen


## Groups AppState.map_catalog by mapKey and rebuilds the map list for the player's rank (the reference's `set maps`,
## CreateBattleForm.as:119-154):
##   - a map whose maximum rank is below the player's is left out (`if (_currentRang <= item.maxRank)`);
##   - a map whose minimum rank is above the player's is LOCKED: `rang = currentRang >= minRank ? 0 : minRank`, drawn
##     disabled with that rank's small icon and not selectable (ComboListRenderer.as:42-55, TankCombo.as:95-103);
##   - sorted by `["rang", "gameName"]`: every map the player may pick first, by localized name (case-insensitive,
##     catalog order on ties), then the locked ones by the rank they need.
## The selected map is kept when it is still listed and not locked; otherwise the first map is selected, which is
## never a locked one while any map is open to the player. A map whose entry changed gets its players reset.
func _populate_maps() -> void:
	var previous_key: String = _selected_map_key()
	var previous_id: String = _read_string(_selected_map(), "id")
	_rebuild_groups()

	var own_rank: int = AppState.own_rank()
	var rows: Array[Dictionary] = []
	for map_key: Variant in _map_groups.keys():
		var entries: Array = _map_groups[map_key]
		var first: Dictionary = entries[0] as Dictionary
		if own_rank > _map_max_rank(first):
			continue
		var min_rank: int = _map_min_rank(first)
		rows.append({
			"key": str(map_key),
			"label": _map_item_label(first),
			"order": rows.size(),
			"rang": 0 if own_rank >= min_rank else min_rank,
		})
	rows.sort_custom(_compare_map_rows)

	_map_option.clear()
	var selected_index: int = -1
	for row: Dictionary in rows:
		var index: int = _map_option.item_count
		var locked_rank: int = int(row["rang"])
		_map_option.add_item(str(row["label"]), index)
		_map_option.set_item_metadata(index, str(row["key"]))
		if locked_rank > 0:
			_map_option.set_item_disabled(index, true)
			_map_option.set_item_icon(index, ClassicSkin.texture(
					"forms.ranks.DefaultRanksBitmaps_bitmapSmallRank%02d" % clampi(locked_rank, RANK_MIN, RANK_MAX)))
		elif selected_index < 0 or str(row["key"]) == previous_key:
			selected_index = index
	if _map_option.item_count == 0 or selected_index < 0:
		# Nothing the player may pick: no mode, nothing to create.
		_map_option.select(-1)
		%Preview.texture = null
		_set_available_modes([])
		_refresh_validation()
		return
	_map_option.select(selected_index)
	_populate_themes()
	var kept: bool = not previous_id.is_empty() and _read_string(_selected_map(), "id") == previous_id
	_apply_map(_selected_map(), not kept)


func _rebuild_groups() -> void:
	_map_groups = {}
	for entry: Variant in AppState.map_catalog:
		if not (entry is Dictionary):
			continue
		var map_info: Dictionary = entry
		var map_id: String = _read_string(map_info, "id")
		if map_id.is_empty():
			continue
		var map_key: String = _read_string(map_info, "mapKey")
		if map_key.is_empty():
			map_key = map_id
		if not _map_groups.has(map_key):
			_map_groups[map_key] = []
		(_map_groups[map_key] as Array).append(map_info)


## Open maps first, then the locked ones by the rank they need (`sortOn(["rang", "gameName"], [NUMERIC, null])`); inside
## each, a stable case-insensitive order by label (catalog order breaks ties).
static func _compare_map_rows(a: Dictionary, b: Dictionary) -> bool:
	if int(a.get("rang", 0)) != int(b.get("rang", 0)):
		return int(a.get("rang", 0)) < int(b.get("rang", 0))
	var compared: int = str(a["label"]).nocasecmp_to(str(b["label"]))
	if compared != 0:
		return compared < 0
	return int(a["order"]) < int(b["order"])


## Re-reads everything that depends on the resolved catalog entry: the preview, which mode buttons are shown (and
## therefore which one is pressed), the rank slider's bounds, the automatic name and the players stepper.
## [param reset] is a change of MAP (onChange, CreateBattleForm.as:674-742): the players stepper goes back to the map's
## maximum and the rank range is pulled inside the new map's range. Otherwise (a theme picking another variant of the
## same map, a language change) the players value is only clamped to the new bounds — as long as the mode stays: a
## variant that lacks the chosen mode switches it (usually to Deathmatch), and a mode change always resets the stepper
## to the new mode's default (triggerTypeGame, CreateBattleForm.as:747-833), so a team size is never carried into the
## Deathmatch "Max players" stepper.
func _apply_map(map_info: Dictionary, reset: bool) -> void:
	# The picture of the selected look (theme + night) of the entry that look loads; the store's own picture of the
	# entry when the look has none.
	%Preview.texture = MapPreviews.get_look_texture(map_info, _selected_theme(), _selected_night())
	var offered: Array[String] = []
	var modes: Variant = map_info.get("modes")
	if modes is Array:
		for raw_mode: Variant in modes:
			if raw_mode is String and not str(raw_mode).strip_edges().is_empty():
				offered.append(str(raw_mode).strip_edges().to_upper())
	var kept_players: int = _players.value
	var kept_mode: String = _mode
	_set_available_modes(offered)
	if not reset and _mode == kept_mode:
		_players.set_value_no_signal(kept_players)
	_rank_range.set_bounds(_map_min_rank(map_info), _map_max_rank(map_info))
	_refresh_validation()


## Shows the buttons of the modes in [param offered] and HIDES the rest, so the row re-flows (the reference hides a mode
## the map lacks, CreateBattleForm.as:693-700, and lays the visible ones out, :863-898), then keeps the previously chosen
## mode when the new map still offers it and otherwise falls to Deathmatch or the first offered one in button order — a
## deliberate simplification of the reference's own fallbacks, which can force Team Deathmatch from Control Points
## (:701-719; BATTLE_SPEC.md §8.7). With nothing offered no mode is selected, so nothing can be created.
func _set_available_modes(offered: Array[String]) -> void:
	for mode_code: String in MODE_CODES:
		var button: Button = _mode_buttons.get(mode_code)
		if button != null:
			button.visible = offered.has(mode_code)
			button.disabled = not offered.has(mode_code)
	if _mode.is_empty() or not offered.has(_mode):
		_mode = DEFAULT_MODE if offered.has(DEFAULT_MODE) else ""
		if _mode.is_empty():
			for mode_code: String in MODE_CODES:
				if offered.has(mode_code):
					_mode = mode_code
					break
	_show_mode_selection()
	_apply_mode()
	_refresh_auto_name()


## Presses the button of [member _mode] and releases the others, without emitting anything.
func _show_mode_selection() -> void:
	for mode_code: String in MODE_CODES:
		var button: Button = _mode_buttons.get(mode_code)
		if button != null:
			button.set_pressed_no_signal(mode_code == _mode)


## "<map name> <mode code>" — the name the original pre-fills (setAutoName, CreateBattleForm.as:578-600: the selected map's
## name, a space and `typeGame`, "Monte Carlo DM") — followed by " <format>" for any format but "Without Format"
## ("Garadoki TDM XP/BP", "... Parkour", :583-590, :655-671). The map name is the one the Map drop-down shows, in the UI
## language; the server builds "<map> <MODE>" from the English name when it is sent no name at all. Cut to
## NAME_MAX_LENGTH.
func _auto_name() -> String:
	var map_name: String = ""
	if _map_option.selected >= 0 and _map_option.selected < _map_option.item_count:
		map_name = _map_option.get_item_text(_map_option.selected)
	var mode_code: String = _selected_mode()
	var automatic: String = map_name if mode_code.is_empty() else (mode_code if map_name.is_empty() else map_name + " " + mode_code)
	if _format != FORMAT_NONE and _format_option != null and _format_option.selected >= 0:
		# The item text is already translated (_refresh_setting_texts).
		automatic += " " + _format_option.get_item_text(_format_option.selected)
	return automatic.strip_edges().left(NAME_MAX_LENGTH)


## Puts the automatic name into the field unless the player has taken it over.
func _refresh_auto_name() -> void:
	# _battle_name is null only before this node is ready, when there is no field to fill yet.
	if _name_by_hand or _battle_name == null:
		return
	_battle_name.text = _auto_name()


## What goes on the wire as `name`: what the field holds, trimmed, or the automatic name when it holds nothing.
func _name_for_request() -> String:
	var typed: String = _battle_name.text.strip_edges()
	if typed.is_empty():
		typed = _auto_name()
	return typed.left(NAME_MAX_LENGTH)


func _map_item_label(map_info: Dictionary) -> String:
	var label: String = MapPreviews.display_name(map_info)
	return label if not label.is_empty() else _read_string(map_info, "id")


func _entries_of(map_key: String) -> Array:
	var entries: Variant = _map_groups.get(map_key)
	if entries is Array:
		return entries
	return []


func _selected_map_key() -> String:
	return _metadata_of(_map_option)


## The base MapEnvironment theme of whatever %ThemeOption item is selected: [constant
## THEME_ITEM_NIGHT] decodes to SUMMER and [constant THEME_ITEM_WINTER_NIGHT] to WINTER, and the
## four ordinary items decode to themselves.
func _selected_theme() -> String:
	var raw: String = _metadata_of(_theme_option)
	if raw == THEME_ITEM_NIGHT:
		return MapEnvironment.THEME_SUMMER
	if raw == THEME_ITEM_WINTER_NIGHT:
		return MapEnvironment.THEME_WINTER
	return MapEnvironment.normalize_theme(raw)


## Whether the selected %ThemeOption item is one of the two night presets.
func _selected_night() -> bool:
	var raw: String = _metadata_of(_theme_option)
	return raw == THEME_ITEM_NIGHT or raw == THEME_ITEM_WINTER_NIGHT


## The pressed mode button's code, "" when the selected map offers no mode.
func _selected_mode() -> String:
	return _mode


## The catalog entry the map + theme selection resolves to ({} when no map is selected).
func _selected_map() -> Dictionary:
	return _entry_for_selection(_entries_of(_selected_map_key()), _selected_theme(), _selected_night())


## Which of a map's catalog entries a theme + night choice loads, in priority order.
##
## WINTER wants the map's own winter variant, because that variant is a different map file with snow
## on the ground rather than a tint over the summer one. NIGHT (on a non-winter theme) wants the map's
## SUMMER_NIGHT variant, which eight maps ship and which is a real night-lit map file rather than the
## night preset over a daylight one — MapEnvironment folds the two into a single darkening, so taking
## the variant here costs nothing and gains the map's own night art. Everything else wants the summer
## variant: there is no autumn and no storm map file anywhere in the data, so those two are light over
## the summer map.
##
## Winter beats night when both are asked for, because no map ships a winter-night file and a winter
## map at night is winter geometry with the night preset on it — losing the snow to gain the night
## lighting would be the wrong trade. Anything the map does not offer falls back to its first entry,
## which is what makes a space-only map (madness, madness_old, platform, silence_moon) play its space
## map whatever is picked, and what keeps a summer-only map working.
static func _entry_for_selection(entries: Array, theme: String, night: bool) -> Dictionary:
	if entries.is_empty():
		return {}
	var wanted: String = ENTRY_THEME_SUMMER
	if theme == MapEnvironment.THEME_HALLOWEEN:
		wanted = ENTRY_THEME_HALLOWEEN
	elif theme == MapEnvironment.THEME_WINTER:
		wanted = ENTRY_THEME_WINTER
	elif night:
		wanted = ENTRY_THEME_NIGHT
	for entry: Variant in entries:
		if entry is Dictionary and _entry_theme(entry as Dictionary) == wanted:
			return entry as Dictionary
	# The night variant is the one request a map often cannot serve (8 maps of 81 have one), so it
	# falls back to the summer entry before falling back to "whatever is first".
	if wanted == ENTRY_THEME_NIGHT:
		for entry: Variant in entries:
			if entry is Dictionary and _entry_theme(entry as Dictionary) == ENTRY_THEME_SUMMER:
				return entry as Dictionary
	return entries[0] as Dictionary


static func _entry_theme(map_info: Dictionary) -> String:
	return _read_string(map_info, "theme").strip_edges().to_upper()


## Selects the item of [param option] whose metadata is [param value]; leaves the selection alone
## when no item carries it.
static func _select_metadata(option: OptionButton, value: String) -> void:
	for i: int in option.item_count:
		if str(option.get_item_metadata(i)) == value:
			option.select(i)
			return


## The selected item's String metadata, or "" when nothing is selected.
static func _metadata_of(option: OptionButton) -> String:
	var index: int = option.selected
	if index < 0 or index >= option.item_count:
		return ""
	var metadata: Variant = option.get_item_metadata(index)
	return str(metadata) if metadata is String else ""


static func _read_string(data: Dictionary, key: String) -> String:
	var value: Variant = data.get(key)
	if value is String:
		return str(value)
	return ""


static func _read_int(data: Dictionary, key: String) -> int:
	var value: Variant = data.get(key)
	if value is int or value is float:
		return int(value)
	return 0


## The map's player limit (at least 2), or [constant FALLBACK_MAX_PLAYERS] when the entry names none.
static func _map_max_players(map_info: Dictionary) -> int:
	var max_players: int = _read_int(map_info, "maxPlayers")
	return maxi(max_players if max_players > 0 else FALLBACK_MAX_PLAYERS, 2)


## The map's minimum rank index, at least 1 (`item.minRank < 1 ? 1 : item.minRank`, CreateBattleForm.as:678).
static func _map_min_rank(map_info: Dictionary) -> int:
	return maxi(_read_int(map_info, "minRank"), RANK_MIN)


## The map's maximum rank index, at most 31 (`item.maxRank > 31 ? 31 : item.maxRank`, :679); an entry that names none
## is open to every rank.
static func _map_max_rank(map_info: Dictionary) -> int:
	var max_rank: int = _read_int(map_info, "maxRank")
	return RANK_MAX if max_rank <= 0 else mini(max_rank, RANK_MAX)


## Places the window over the stage's right third and every control inside it. All of it is one function of the stage size
## and runs on open() and whenever the viewport is resized, so nothing here depends on the window being a fixed size.
##
## The window is the reference form's own rectangle: `mainBackground.width = minWidth / 3`, `height = max(stageHeight - 60, 530)`
## at (2 * width, 60) (CreateBattleForm.as:841-845). This project's stage begins 35 px lower than the original's because the
## header strip drawn above the panel (25 px) is part of the window here, hence the 35 and the 555.
func _layout_original() -> void:
	var stage: Vector2 = get_parent().get_viewport().get_visible_rect().size
	var third: int = floori(stage.x / 3.0)
	size = Vector2i(third, maxi(int(stage.y) - 35, 555))
	position = Vector2i(int(stage.x) - third, 35)
	var panel_width: float = float(third)
	var body_height: float = float(size.y) - FRAME_TOP
	var inner_width: float = panel_width - 2.0 * MARGIN

	# Name, and the Map / Theme row: labels right-aligned against the fields they name (panel 1.png).
	var label_width: float = FIELD_X - LABEL_GAP - MARGIN
	_place(%NameLabel, Vector2(MARGIN, NAME_Y), Vector2(label_width, ROW_HEIGHT))
	_place(_battle_name, Vector2(FIELD_X, NAME_Y), Vector2(panel_width - FIELD_X - MARGIN, ROW_HEIGHT))
	_place(%MapLabel, Vector2(MARGIN, COMBO_Y), Vector2(label_width, ROW_HEIGHT))
	# The map combo runs to the middle of the panel and the theme combo starts there, both offset by the field column
	# (CreateBattleForm.as:851-853); the theme combo then runs on to the right margin so its edge lines up with the rest.
	var half: float = floorf(panel_width * 0.5)
	_place(_map_option, Vector2(FIELD_X, COMBO_Y), Vector2(half - FIELD_X - MARGIN, ROW_HEIGHT))
	var theme_x: float = half + FIELD_X
	_place(%ThemeLabel, Vector2(theme_x - LABEL_GAP - THEME_LABEL_WIDTH, COMBO_Y), Vector2(THEME_LABEL_WIDTH, ROW_HEIGHT))
	_place(_theme_option, Vector2(theme_x, COMBO_Y), Vector2(panel_width - theme_x - MARGIN, ROW_HEIGHT))

	# The settings block is sized FIRST, because it is the one part of the stack whose height depends on the mode and on the
	# two tree groups: the panel is as high as its taller column needs (the left one: Rearm, Bonus boxes with its four
	# crates, Supplies, and in the team modes Autobalance and Friendly fire), the "* Not functional yet" note under it. What it
	# needs beyond SETTINGS_ROOM (plus the air above the bottom row) comes out of the preview.
	var panel_height: float = _settings_panel.get_combined_minimum_size().y
	var note_height: float = _inactive_note.get_combined_minimum_size().y
	var settings_height: float = panel_height + (INACTIVE_NOTE_GAP + note_height if _inactive_note.visible else 0.0)
	var settings_overflow: float = ceilf(maxf(settings_height + float(SETTINGS_V_GAP) - SETTINGS_ROOM, 0.0))

	# The reference stack, measured from the frame's height (onResize, CreateBattleForm.as:859-948). The frame is never
	# lower than 530 (the window's 555 minus the header strip), so the reference's preview is never lower than 65; the
	# preview, the only elastic part of the stack, then gives up the settings block's overflow.
	var preview_height: float = maxf(floorf(body_height - PREVIEW_HEIGHT_FROM_BOTTOM), PREVIEW_MIN_HEIGHT) - settings_overflow
	_place(%PreviewFrame, Vector2(MARGIN, PREVIEW_Y), Vector2(inner_width, preview_height))
	var rank_y: float = PREVIEW_Y + preview_height + RANK_GAP
	_place(_rank_range, Vector2(MARGIN, rank_y), Vector2(inner_width, ClassicRankRange.HEIGHT))
	_rank_range.queue_redraw()

	# The mode buttons the map offers, each int(previewW / count - 2.5) wide and 5 px apart (:863-898); the others are
	# hidden and take no room.
	var mode_y: float = rank_y + MODES_BELOW_RANK
	var shown_modes: Array[String] = []
	for mode_code: String in MODE_CODES:
		if _mode_buttons[mode_code].visible:
			shown_modes.append(mode_code)
	var mode_width: float = floorf(inner_width / float(maxi(shown_modes.size(), 1)) - MODE_WIDTH_TRIM)
	var mode_x: float = MARGIN
	for mode_code: String in shown_modes:
		_place(_mode_buttons[mode_code], Vector2(mode_x, mode_y), Vector2(mode_width, MODE_HEIGHT))
		mode_x += mode_width + MODE_GAP

	# The three steppers: `numSpace = int((W - 3 * 95) / 4)` and x = numSpace, 95 + 2 * numSpace, 190 + 3 * numSpace
	# (:901-906). Each ClassicNumStepper holds its caption in its top 18 px, so it starts 18 px above the reference origin.
	var stepper_origin_y: float = mode_y + STEPPERS_BELOW_MODES
	var stepper_y: float = stepper_origin_y - ClassicNumStepper.TOP
	var stepper_width: float = ClassicNumStepper.WIDTH
	var number_space: float = floorf((panel_width - 3.0 * stepper_width) / 4.0)
	var stepper_size: Vector2 = Vector2(stepper_width, ClassicNumStepper.HEIGHT)
	_place(_players, Vector2(number_space, stepper_y), stepper_size)
	_place(_minutes, Vector2(floorf(stepper_width + number_space * 2.0), stepper_y), stepper_size)
	for limit: ClassicNumStepper in [_kills, _flags, _points]:
		_place(limit, Vector2(floorf(stepper_width * 2.0 + number_space * 3.0), stepper_y), stepper_size)

	# The settings panel from `payCheck.y = players.y + 45` (:910-911), where the reference's check box column began (H - 219,
	# or that much higher when the preview gave up the block's overflow), the "* Not functional yet" note under it.
	var pay_y: float = stepper_origin_y + PAY_BELOW_STEPPERS
	_place(_settings_panel, Vector2(MARGIN, pay_y), Vector2(inner_width, panel_height))
	_place(_inactive_note, Vector2(MARGIN, pay_y + panel_height + INACTIVE_NOTE_GAP), Vector2(inner_width, note_height))

	# The bottom row, `mainBackground.height - 42` (:944-948): Private on the left, Create on the right and Cancel left of it.
	var bottom_y: float = body_height - BOTTOM_ROW_HEIGHT
	var create_x: float = panel_width - MARGIN - BUTTON_SIZE.x
	var cancel_x: float = create_x - CANCEL_GAP - BUTTON_SIZE.x
	_place(%CreateAction, Vector2(create_x, bottom_y), BUTTON_SIZE)
	_place(%CancelAction, Vector2(cancel_x, bottom_y), BUTTON_SIZE)
	_place_check(_private_check, Vector2(MARGIN, bottom_y), cancel_x - CANCEL_GAP - MARGIN)


## Places a check box at [param top_left], as wide as its box and caption but at most [param max_width].
static func _place_check(check: ClassicTankCheckBox, top_left: Vector2, max_width: float) -> void:
	_place(check, top_left, Vector2(minf(ceilf(check.natural_width()), maxf(max_width, ClassicTankCheckBox.BOX_SIZE)), CHECK_HEIGHT))


static func _place(control: Control, top_left: Vector2, extent: Vector2) -> void:
	control.position = top_left
	control.size = extent
