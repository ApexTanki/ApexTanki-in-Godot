extends Node
## InputBindings — the action table of docs/CONTROLS_SPEC.md §2 and the only owner of the InputMap.
##
## Everything the game reads as input is an action in [constant ACTIONS]: the four driving actions,
## the three turret actions, the two camera actions, fire / scoreboard / flag drop / self-destruct,
## and the supply slots. Nothing in the game may
## test a key code of its own — the whole point of the table is that the player can move any of these
## onto another key from the Settings dialog's CONTROLS page and the game follows without a restart.
##
## Storage. The player's own bindings live in SettingsStore's `[controls]` section of
## user://settings.cfg, one key per action id, value = the space-separated token list below. The
## autoload runs before the first screen, so the InputMap is already the player's by the time
## anything can be pressed. A settings file written by an older build is read defensively:
##   * an action the file does not mention        -> its default (nothing is written)
##   * ... whose default key an action the file does mention holds -> that key is left out for this run, unbound
##     when nothing is left (nothing is written; docs/CHAT_COMMANDS_SPEC.md §6.5, A42: a newly added action never
##     shares a key the player already moved another action onto, and gets it back once the player frees it)
##   * an action whose value is not a String      -> its default
##   * a value that decodes to no event at all    -> its default
##   * an empty value                             -> deliberately unbound (a conflict took it away)
##   * a key for an action this build no longer has -> erased once, on load (prune_bindings)
##
## Keys are stored and compared as PHYSICAL key codes (`InputEventKey.physical_keycode`, with
## `keycode` left at 0), so a player on AZERTY or ЙЦУКЕН keeps the same physical positions; the
## label the CONTROLS page shows is that physical key's own name (OS.get_keycode_string), which is
## what the row's binding means and what stays true whatever layout is active. Mouse buttons are
## stored as button indices and are only offered on the actions of [constant MOUSE_ACTIONS] — Fire alone,
## whose shipped default *is* the left button.
##
## Token encoding (readable on purpose, so user://settings.cfg stays inspectable):
##     "key:87"        physical key code 87 = W
##     "mouse:1"       MOUSE_BUTTON_LEFT
##     "key:32 key:16777217"   several events for one action, in order
##
## Dev tools call use_tool_defaults() exactly like they call GraphicsSettings.use_tool_defaults():
## the process runs on the shipped table and stops persisting, so no check or capture can rewrite
## the player's own bindings.
##
## Mouse control (docs/CONTROLS_SPEC.md §3; owner request: "add mouse control from TankiVerse in the
## settings"). The four options of the CONTROLS page's mouse panel — TankiVerse client-main
## gui/settings/tabs/control/ControlSettingsTab.as:50-80 — live here too, so the battle
## ([BattleMouseControl], [PlayerTank]) and the page read one owner, and the dev tools' tool mode
## covers them: after use_tool_defaults() mouse control is off (the tools' own default, TOOL_MOUSE_CONTROL —
## not the shipped one, which is on) and nothing is written.
## They are stored in SettingsStore's own [mouse] section, not in [controls] (whose unknown keys
## prune_bindings() erases), and Reset to defaults leaves them alone, as the reference's "Restore
## default buttons" restores the key bindings only (KeyBindingsPanel.as:51-57).

## Emitted after the table changed and the InputMap was rewritten (a rebind, a conflict that took a
## binding away, or a reset). The CONTROLS page re-reads every row from it.
signal changed
## Emitted after one of the four mouse options or the driving option ([method inverse_back_driving]) changed (or all of
## them, on a reload or tool mode).
signal mouse_settings_changed

# --- Action ids --------------------------------------------------------------------------------
# One StringName per action; these are the names in the InputMap, in project.godot's [input]
# section and in user://settings.cfg, so an action is spelled in exactly one place.

const ACTION_MOVE_FORWARD: StringName = &"move_forward"
const ACTION_MOVE_BACK: StringName = &"move_back"
const ACTION_TURN_LEFT: StringName = &"turn_left"
const ACTION_TURN_RIGHT: StringName = &"turn_right"
const ACTION_TURRET_LEFT: StringName = &"turret_left"
const ACTION_TURRET_RIGHT: StringName = &"turret_right"
const ACTION_TURRET_CENTER: StringName = &"turret_center"
const ACTION_CAMERA_UP: StringName = &"camera_up"
const ACTION_CAMERA_DOWN: StringName = &"camera_down"
const ACTION_OVERDRIVE: StringName = &"battle_overdrive"
const ACTION_FIRE: StringName = &"battle_fire"
const ACTION_SCOREBOARD: StringName = &"battle_scoreboard"
const ACTION_DROP_FLAG: StringName = &"battle_drop_flag"
# No pause action: the battle's pause menu was removed on the owner's instruction (2026-09-23; the
# original has none). A `battle_pause` key left in an older user://settings.cfg is pruned on load
# (reload_from_store → SettingsStore.prune_bindings), like any action this build dropped — a
# `battle_smoke_grenade` key (the smoke grenade was removed on 2026-10-15) goes the same way.
const ACTION_SELF_DESTRUCT: StringName = &"battle_self_destruct"
## Opens the in-battle garage (docs/BATTLE_LIFECYCLE.md "Garage in battle"; owner request of 2026-09-24: TankiVerse
## parity). The reference opens it on G (keyCode 71, client-main PanelModel.as:424-429), so the action ships on G like
## the reference; the player can rebind it on the CONTROLS page, and the top bar's GARAGE button opens it as well.
const ACTION_OPEN_GARAGE: StringName = &"battle_open_garage"
## Opens the battle chat (docs/CHAT_COMMANDS_SPEC.md §6.5; owner request of 2026-09-24: the chat of the decompiled
## original). The original opens it on Enter pressed on the stage (client-to-original BattleChatModel.as:104-114,
## `Keyboard.ENTER`), and Flash reports keyCode 13 for both Enter keys, so the action ships on Enter and Kp Enter (A22).
## The original has no chat entry among its key bindings (entrance GameActionEnum.as:10-62); it is a rebindable action
## here by docs/CONTROLS_SPEC.md's house rule of no hard-coded keys. Inside the open input, Enter, Esc and Tab are the
## LineEdit's own UI actions, not this one.
const ACTION_BATTLE_CHAT: StringName = &"battle_chat"
const ACTION_SUPPLY_1: StringName = &"supply_1"
const ACTION_SUPPLY_2: StringName = &"supply_2"
const ACTION_SUPPLY_3: StringName = &"supply_3"
const ACTION_SUPPLY_4: StringName = &"supply_4"
const ACTION_SUPPLY_5: StringName = &"supply_5"
## The Gold Box supply's slot 6 (goldbox port, owner request of 2026-09-24: TankiVerse parity, DECISIONS X3): the
## reference's `DROP_GOLD_BOX = [NUMBER_6, NUMPAD_6]` (client-main KeysBindingServiceImpl.as:156; the slot's key code 54,
## InventoryModel.as:441-455).
## Supplies rebuild (owner request of 2026-09-24: TankiVerse parity, SUPPLIES_DESIGN D17): every supply slot ships on its
## digit AND its numpad digit, the reference's defaults `USE_FIRS_AID = [NUMBER_1, NUMPAD_1]` … `DROP_GOLD_BOX = [NUMBER_6,
## NUMPAD_6]` (KeysBindingServiceImpl.as:151-156; the panel itself listens to both, InventoryModel.as:441-455). This
## replaces the earlier ASSUMPTION of the digits alone; the slot corner still prints the first key (the digit).
const ACTION_SUPPLY_6: StringName = &"supply_6"

## The six supply slots in slot order (BATTLE_HUD_SPEC §2: repair kit, double armour, double damage, nitro, mine and the
## Gold Box on 1–6). The battle screen walks this list instead of a key array.
const SUPPLY_ACTIONS: Array[StringName] = [
	ACTION_SUPPLY_1, ACTION_SUPPLY_2, ACTION_SUPPLY_3, ACTION_SUPPLY_4, ACTION_SUPPLY_5, ACTION_SUPPLY_6,
]

# --- Groups ------------------------------------------------------------------------------------
# The CONTROLS page draws the table in this order, one caption per group.

const GROUP_MOVEMENT: String = "movement"
const GROUP_TURRET: String = "turret"
const GROUP_CAMERA: String = "camera"
const GROUP_BATTLE: String = "battle"
const GROUP_SUPPLIES: String = "supplies"

## Group id -> its translation key, in page order.
const GROUPS: Array[Dictionary] = [
	{"id": GROUP_MOVEMENT, "label": "SETTINGS_CONTROLS_GROUP_MOVEMENT"},
	{"id": GROUP_TURRET, "label": "SETTINGS_CONTROLS_GROUP_TURRET"},
	{"id": GROUP_CAMERA, "label": "SETTINGS_CONTROLS_GROUP_CAMERA"},
	{"id": GROUP_BATTLE, "label": "SETTINGS_CONTROLS_GROUP_BATTLE"},
	{"id": GROUP_SUPPLIES, "label": "SETTINGS_CONTROLS_GROUP_SUPPLIES"},
]

# --- The table (docs/CONTROLS_SPEC.md §2) ------------------------------------------------------

## Every rebindable action, in the order the CONTROLS page lists it. "keys" are PHYSICAL key codes
## and "buttons" mouse button indices; both together are the shipped default of that action, and
## Reset to defaults puts exactly these back. "label" is the translation key of the row's name.
const ACTIONS: Array[Dictionary] = [
	{"id": ACTION_MOVE_FORWARD, "group": GROUP_MOVEMENT, "label": "SETTINGS_CONTROLS_FORWARD",
		"keys": [KEY_W, KEY_UP], "buttons": []},
	{"id": ACTION_MOVE_BACK, "group": GROUP_MOVEMENT, "label": "SETTINGS_CONTROLS_BACK",
		"keys": [KEY_S, KEY_DOWN], "buttons": []},
	{"id": ACTION_TURN_LEFT, "group": GROUP_MOVEMENT, "label": "SETTINGS_CONTROLS_TURN_LEFT",
		"keys": [KEY_A, KEY_LEFT], "buttons": []},
	{"id": ACTION_TURN_RIGHT, "group": GROUP_MOVEMENT, "label": "SETTINGS_CONTROLS_TURN_RIGHT",
		"keys": [KEY_D, KEY_RIGHT], "buttons": []},
	{"id": ACTION_TURRET_LEFT, "group": GROUP_TURRET, "label": "SETTINGS_CONTROLS_TURRET_LEFT",
		"keys": [KEY_Z], "buttons": []},
	{"id": ACTION_TURRET_RIGHT, "group": GROUP_TURRET, "label": "SETTINGS_CONTROLS_TURRET_RIGHT",
		"keys": [KEY_X], "buttons": []},
	{"id": ACTION_TURRET_CENTER, "group": GROUP_TURRET, "label": "SETTINGS_CONTROLS_TURRET_CENTER",
		"keys": [KEY_C], "buttons": []},
	{"id": ACTION_CAMERA_UP, "group": GROUP_CAMERA, "label": "SETTINGS_CONTROLS_CAMERA_UP",
		"keys": [KEY_Q], "buttons": []},
	{"id": ACTION_CAMERA_DOWN, "group": GROUP_CAMERA, "label": "SETTINGS_CONTROLS_CAMERA_DOWN",
		"keys": [KEY_E], "buttons": []},
	{"id": ACTION_FIRE, "group": GROUP_BATTLE, "label": "SETTINGS_CONTROLS_FIRE",
		"keys": [KEY_SPACE], "buttons": [MOUSE_BUTTON_LEFT]},
	{"id": ACTION_SCOREBOARD, "group": GROUP_BATTLE, "label": "SETTINGS_CONTROLS_SCOREBOARD",
		"keys": [KEY_TAB], "buttons": []},
	{"id": ACTION_DROP_FLAG, "group": GROUP_BATTLE, "label": "OBJECTIVE_DROP_FLAG",
		"keys": [KEY_F], "buttons": []},
	{"id": ACTION_SELF_DESTRUCT, "group": GROUP_BATTLE, "label": "SETTINGS_CONTROLS_SELF_DESTRUCT",
		"keys": [KEY_DELETE], "buttons": []},
	# Overdrive (docs/HOTFIX_0_2_3.md): inside the battle group, so the CONTROLS page prints one "Battle" caption. Shift since
	# 2026-11-05 (RSC's GameActionEnum.ULTIMATE, the key its logo names); it was R, which the spectator's camera uses.
	{"id": ACTION_OVERDRIVE, "group": GROUP_BATTLE, "label": "CONTROL_OVERDRIVE", "keys": [KEY_SHIFT], "buttons": []},
	# Garage in battle: G (see ACTION_OPEN_GARAGE).
	{"id": ACTION_OPEN_GARAGE, "group": GROUP_BATTLE, "label": "SETTINGS_CONTROLS_OPEN_GARAGE",
		"keys": [KEY_G], "buttons": []},
	# Battle chat: both Enter keys (CHAT_COMMANDS_SPEC §6.5, see ACTION_BATTLE_CHAT). Its row name is authored (A32).
	{"id": ACTION_BATTLE_CHAT, "group": GROUP_BATTLE, "label": "SETTINGS_CONTROLS_BATTLE_CHAT",
		"keys": [KEY_ENTER, KEY_KP_ENTER], "buttons": []},
	{"id": ACTION_SUPPLY_1, "group": GROUP_SUPPLIES, "label": "SETTINGS_CONTROLS_SUPPLY_REPAIR_KIT",
		"keys": [KEY_1, KEY_KP_1], "buttons": []},
	{"id": ACTION_SUPPLY_2, "group": GROUP_SUPPLIES, "label": "SETTINGS_CONTROLS_SUPPLY_DOUBLE_ARMOR",
		"keys": [KEY_2, KEY_KP_2], "buttons": []},
	{"id": ACTION_SUPPLY_3, "group": GROUP_SUPPLIES, "label": "SETTINGS_CONTROLS_SUPPLY_DOUBLE_DAMAGE",
		"keys": [KEY_3, KEY_KP_3], "buttons": []},
	{"id": ACTION_SUPPLY_4, "group": GROUP_SUPPLIES, "label": "SETTINGS_CONTROLS_SUPPLY_DOUBLE_SPEED",
		"keys": [KEY_4, KEY_KP_4], "buttons": []},
	# Slot 5 is the mine (the catalog's fifth supply, as the reference's `USE_MINE`, KeyBindingsPanel.as:88); its row was
	# labelled "Gold box" before the gold box had a slot of its own (goldbox port).
	{"id": ACTION_SUPPLY_5, "group": GROUP_SUPPLIES, "label": "SETTINGS_CONTROLS_SUPPLY_MINE",
		"keys": [KEY_5, KEY_KP_5], "buttons": []},
	# The reference hides this row from its settings (KeyBindingsPanel.as:89, commented out); this game lists every
	# action on its CONTROLS page, so it is listed (ASSUMPTION, docs/CONTROLS_SPEC.md §2).
	{"id": ACTION_SUPPLY_6, "group": GROUP_SUPPLIES, "label": "SETTINGS_CONTROLS_SUPPLY_GOLD_BOX",
		"keys": [KEY_6, KEY_KP_6], "buttons": []},
]

## The actions a mouse button may be bound to. Fire is the one the original client put on the left
## button. It reads its button as an [code]_unhandled_input[/code] latch, so a click the HUD takes never
## fires; a driving or supply action on a mouse button would swallow the clicks the HUD and the
## menus need.
const MOUSE_ACTIONS: Array[StringName] = [ACTION_FIRE]

## InputMap deadzone of every action. They are all digital (keys and mouse buttons), so any value
## below 1 behaves identically; Godot's own default for a new action is what is used.
const ACTION_DEADZONE: float = 0.5

## Token prefixes of the stored encoding (see the header). Lower case on purpose: the settings file
## is meant to be readable, and nothing here is a translation key.
const TOKEN_KEY_PREFIX: String = "key:"
const TOKEN_MOUSE_PREFIX: String = "mouse:"
const TOKEN_SEPARATOR: String = " "
## What joins several events of one action in the CONTROLS page ("W / Up").
const BINDING_SEPARATOR: String = " / "

## Translation keys this script builds strings from (the mouse button names and the empty binding).
const LABEL_UNBOUND: String = "SETTINGS_CONTROLS_UNBOUND"
const LABEL_MOUSE_LEFT: String = "SETTINGS_CONTROLS_MOUSE_LEFT"
const LABEL_MOUSE_RIGHT: String = "SETTINGS_CONTROLS_MOUSE_RIGHT"
const LABEL_MOUSE_MIDDLE: String = "SETTINGS_CONTROLS_MOUSE_MIDDLE"
const LABEL_MOUSE_BUTTON_FORMAT: String = "SETTINGS_CONTROLS_MOUSE_BUTTON_FORMAT"

## The mouse look sensitivity's range: `MIN_SENSITIVITY_MOUSE = 1`, `MAX_SENSITIVITY_MOUSE = 20`
## (ControlSettingsTab.as:24-26). The reference slider is continuous (controls/Slider.as:56-70) but
## its value is used as an int (`FollowCameraController.setMouseSensitivity(value:int)`, :85), so the
## effective values are the whole numbers 1..20 and the page's slider steps by 1.
const MOUSE_SENSITIVITY_MIN: int = 1
const MOUSE_SENSITIVITY_MAX: int = 20
## Mouse control ships ON — the OWNER's decision of 2026-09-26 (RailArena 0.2.1: "mouse control does not
## enable in battle"), which is also the original's own default: its settings service reads
## `getBoolean(SettingEnum.MOUSE_CONTROL, true)` (client-main alternativa/tanks/service/settings/
## SettingsService.as:229-232). TankiVerse's page never read that service: its checkbox reads
## `storage.data["mouseEnabled"] == "true"` (ControlSettingsTab.as:54), which nothing set before the
## player ticked it, so mouse control started OFF there — the default 0.2.0 shipped. No migration: the
## key is stored only when the player toggles the checkbox, so an untouched settings file simply reads
## the new default. The dev tools keep an explicit OFF ([constant TOOL_MOUSE_CONTROL]).
const DEFAULT_MOUSE_CONTROL: bool = true
## What use_tool_defaults() puts mouse control on: OFF, so no check or capture that clicks the battle view
## captures the mouse unless it switches the option on itself (the tools' own default, not the shipped one).
const TOOL_MOUSE_CONTROL: bool = false
## The slider reads `data["mouseSens"]`, which the first login sets to 10 (UserModel.as:236). (The
## original's own default is 8, SettingsService.as:21, :234-237; TankiVerse's page does not read it.)
const DEFAULT_MOUSE_SENSITIVITY: int = 10
## "Mouse turn vertical inversion" and "Mouse view vertical for shaft aim" start unticked
## (ControlSettingsTab.as:56-57).
const DEFAULT_MOUSE_Y_INVERSE: bool = false
const DEFAULT_MOUSE_Y_INVERSE_SHAFT_AIM: bool = false
## RSC's `inverseBackDriving` (docs/RSC_PORT_SPEC.md §8.1 O-C6): while the tank reverses, left and right steer are
## mirrored (`AS/obfuscation/garud/Rocuva.as:31,105-116`; `AS/obfuscation/zuhelo/Havyra.as:306-314,324-328`). Off by
## default (ASSUMPTION A-21).
const DEFAULT_INVERSE_BACK_DRIVING: bool = false

## Action id -> the events it is bound to right now, in order. The InputMap is a mirror of this.
var _events: Dictionary[StringName, Array] = {}
## The four mouse options in force (see the header's "Mouse control"), read from SettingsStore by
## reload_from_store() and written through by their setters.
var _mouse_control: bool = DEFAULT_MOUSE_CONTROL
var _mouse_sensitivity: int = DEFAULT_MOUSE_SENSITIVITY
var _mouse_y_inverse: bool = DEFAULT_MOUSE_Y_INVERSE
var _mouse_y_inverse_shaft_aim: bool = DEFAULT_MOUSE_Y_INVERSE_SHAFT_AIM
## The driving option in force ([constant DEFAULT_INVERSE_BACK_DRIVING]), read and written like the mouse options.
var _inverse_back_driving: bool = DEFAULT_INVERSE_BACK_DRIVING
## False after use_tool_defaults(): the process keeps rebinding in memory but never writes
## user://settings.cfg (dev tools, exactly like GraphicsSettings).
var _persists: bool = true


func _ready() -> void:
	reload_from_store()


# --- Loading and applying -----------------------------------------------------------------------


## Re-reads every action from SettingsStore and rewrites the InputMap: what _ready() does, and what
## a "did the binding survive a restart?" check calls without starting a second process.
func reload_from_store() -> void:
	_events.clear()
	var known: PackedStringArray = PackedStringArray()
	var unmentioned: Array[StringName] = []
	for entry: Dictionary in ACTIONS:
		var action: StringName = entry["id"]
		known.append(String(action))
		_events[action] = _stored_events(entry)
		if not SettingsStore.has_binding(String(action)):
			unmentioned.append(action)
	_drop_defaults_held_by_stored(unmentioned)
	# A [controls] key for an action this build no longer has is erased once, here, so an older
	# settings file neither errors nor carries a dead binding around for ever.
	SettingsStore.prune_bindings(known)
	apply_to_input_map()
	changed.emit()
	_load_mouse_settings()


## The four mouse options from SettingsStore's [mouse] section, each falling back to its default.
func _load_mouse_settings() -> void:
	_mouse_control = SettingsStore.get_mouse_flag(SettingsStore.KEY_MOUSE_CONTROL, DEFAULT_MOUSE_CONTROL)
	_mouse_sensitivity = SettingsStore.get_mouse_sensitivity(DEFAULT_MOUSE_SENSITIVITY,
		MOUSE_SENSITIVITY_MIN, MOUSE_SENSITIVITY_MAX)
	_mouse_y_inverse = SettingsStore.get_mouse_flag(SettingsStore.KEY_MOUSE_Y_INVERSE, DEFAULT_MOUSE_Y_INVERSE)
	_mouse_y_inverse_shaft_aim = SettingsStore.get_mouse_flag(SettingsStore.KEY_MOUSE_Y_INVERSE_SHAFT_AIM,
		DEFAULT_MOUSE_Y_INVERSE_SHAFT_AIM)
	_inverse_back_driving = SettingsStore.get_driving_flag(SettingsStore.KEY_INVERSE_BACK_DRIVING,
		DEFAULT_INVERSE_BACK_DRIVING)
	mouse_settings_changed.emit()


## The events of [param entry] as the settings file has them, falling back to the shipped default
## for everything the file does not answer for (see the "Storage" paragraph in the header).
func _stored_events(entry: Dictionary) -> Array:
	var action: StringName = entry["id"]
	if not SettingsStore.has_binding(String(action)):
		return default_events(action)
	var raw: String = SettingsStore.get_binding(String(action))
	if raw.strip_edges().is_empty():
		# Deliberately unbound: a conflict took this action's binding away and the player left it so.
		return []
	var decoded: Array = decode_binding(raw)
	if decoded.is_empty():
		# Unreadable value (an older build's format, a hand-edit): the default, and nothing written.
		push_warning("InputBindings: '%s' has an unreadable binding '%s'; using the default." % [action, raw])
		return default_events(action)
	return decoded


## The saved-binding load rule of docs/CHAT_COMMANDS_SPEC.md §6.5 (A42; not from the reference): every action in
## [param unmentioned] (the settings file has no key for it, so it stands on its default) drops each default event that
## an action the file DOES mention is bound to, compared by [method encode_event]. It keeps CONTROLS_SPEC §2's "two
## actions never share a binding" when a later build adds an action whose default the player already moved another
## action onto (battle_fire on Enter would otherwise share it with battle_chat). An action left with nothing is unbound
## for this run. Nothing is written, so the default comes back on the next load once the player frees that key.
func _drop_defaults_held_by_stored(unmentioned: Array[StringName]) -> void:
	var held: Dictionary[String, bool] = {}
	for action: StringName in _events:
		if unmentioned.has(action):
			continue
		for event: InputEvent in _events[action]:
			held[encode_event(event)] = true
	if held.is_empty():
		return
	for action: StringName in unmentioned:
		var kept: Array = []
		for event: InputEvent in _events[action]:
			if not held.has(encode_event(event)):
				kept.append(event)
		_events[action] = kept


## Writes the whole table into the InputMap, replacing whatever project.godot's [input] section or
## an earlier call put there. Actions are created when missing, so the game also runs against a
## project.godot that does not list them.
func apply_to_input_map() -> void:
	for entry: Dictionary in ACTIONS:
		var action: StringName = entry["id"]
		if not InputMap.has_action(action):
			InputMap.add_action(action, ACTION_DEADZONE)
		InputMap.action_erase_events(action)
		var list: Array = _events.get(action, [])
		for event: InputEvent in list:
			InputMap.action_add_event(action, event)


# --- Reading the table --------------------------------------------------------------------------


## The events [param action] is bound to right now; fresh copies, so a caller cannot reach into the
## table. An empty array means the action has no binding.
func get_events(action: StringName) -> Array[InputEvent]:
	var result: Array[InputEvent] = []
	var list: Array = _events.get(action, [])
	for event: InputEvent in list:
		var copy: InputEvent = duplicate_event(event)
		if copy != null:
			result.append(copy)
	return result


## The shipped default of [param action] (Reset to defaults puts exactly these back).
func default_events(action: StringName) -> Array:
	var entry: Dictionary = find_action(action)
	if entry.is_empty():
		return []
	var result: Array = []
	for code: int in entry["keys"]:
		result.append(make_key_event(code))
	for button_index: int in entry["buttons"]:
		result.append(make_mouse_event(button_index))
	return result


## The table row of [param action]; {} for an unknown id.
func find_action(action: StringName) -> Dictionary:
	for entry: Dictionary in ACTIONS:
		if entry["id"] == action:
			return entry
	return {}


## Translation key of [param action]'s name; "" for an unknown id.
func action_label(action: StringName) -> String:
	var entry: Dictionary = find_action(action)
	if entry.is_empty():
		return ""
	return entry["label"]


## Translation key of the caption of [param group_id]; "" for an unknown group.
func group_label(group_id: String) -> String:
	for group: Dictionary in GROUPS:
		if group["id"] == group_id:
			return group["label"]
	return ""


## True when a mouse button may be bound to [param action] (see MOUSE_ACTIONS).
func allows_mouse(action: StringName) -> bool:
	return MOUSE_ACTIONS.has(action)


## What the CONTROLS page prints in [param action]'s binding column: "W / Up", "Left mouse / Space",
## or the translated "not bound" when a conflict took the binding away.
func get_binding_text(action: StringName) -> String:
	var list: Array = _events.get(action, [])
	if list.is_empty():
		return tr(LABEL_UNBOUND)
	var parts: PackedStringArray = PackedStringArray()
	for event: InputEvent in list:
		parts.append(event_text(event))
	return BINDING_SEPARATOR.join(parts)


## The display name of one event: the physical key's own name (so it reads the same whatever
## keyboard layout is active, which is what a physical binding means), or the mouse button's name.
func event_text(event: InputEvent) -> String:
	var key_event: InputEventKey = event as InputEventKey
	if key_event != null:
		var text: String = OS.get_keycode_string(key_event.physical_keycode)
		if text.is_empty():
			return tr(LABEL_UNBOUND)
		return text
	var button_event: InputEventMouseButton = event as InputEventMouseButton
	if button_event != null:
		var button_index: int = int(button_event.button_index)
		if button_index == MOUSE_BUTTON_LEFT:
			return tr(LABEL_MOUSE_LEFT)
		if button_index == MOUSE_BUTTON_RIGHT:
			return tr(LABEL_MOUSE_RIGHT)
		if button_index == MOUSE_BUTTON_MIDDLE:
			return tr(LABEL_MOUSE_MIDDLE)
		return tr(LABEL_MOUSE_BUTTON_FORMAT).format({"index": button_index})
	return tr(LABEL_UNBOUND)


## True while [param action] still stands on its shipped default.
func is_default(action: StringName) -> bool:
	return encode_binding(_events.get(action, [])) == encode_binding(default_events(action))


# --- Changing the table -------------------------------------------------------------------------


## Binds [param event] to [param action] as the CONTROLS page does it: the event becomes the
## action's only binding, and any OTHER action that held it loses it — two actions can never share
## a binding (CONTROLS_SPEC §2). Returns
##   { "changed": bool, "displaced": StringName }
## where "displaced" names the action the binding was taken from ("" when there was none), which is
## what the page says out loud instead of silently ending up with a duplicate.
func set_binding(action: StringName, event: InputEvent) -> Dictionary:
	var result: Dictionary = {"changed": false, "displaced": StringName()}
	if not _events.has(action):
		push_warning("InputBindings: unknown action '%s'." % action)
		return result
	var encoded: String = encode_event(event)
	if encoded.is_empty():
		return result
	if not allows_mouse(action) and encoded.begins_with(TOKEN_MOUSE_PREFIX):
		push_warning("InputBindings: '%s' does not take a mouse button." % action)
		return result
	var displaced: StringName = StringName()
	for other: StringName in _events:
		if other == action:
			continue
		var kept: Array = []
		for existing: InputEvent in _events[other]:
			if encode_event(existing) == encoded:
				displaced = other
			else:
				kept.append(existing)
		if kept.size() != _events[other].size():
			_events[other] = kept
			_persist(other)
	_events[action] = [decode_event(encoded)]
	_persist(action)
	apply_to_input_map()
	result["changed"] = true
	result["displaced"] = displaced
	changed.emit()
	return result


## Puts the whole table back on its shipped defaults and forgets the player's [controls] section —
## the Reset to defaults button.
func reset_to_defaults() -> void:
	if _persists:
		SettingsStore.clear_bindings()
	for entry: Dictionary in ACTIONS:
		_events[entry["id"]] = default_events(entry["id"])
	apply_to_input_map()
	changed.emit()


func _persist(action: StringName) -> void:
	if not _persists:
		return
	SettingsStore.set_binding(String(action), encode_binding(_events.get(action, [])))


# --- Mouse control (docs/CONTROLS_SPEC.md §3) ----------------------------------------------------


## "Mouse controls" (ControlSettingsTab.as:54): whether a click into the battle view may capture the
## mouse (the original's `settingsService.mouseControl` in `canLockMouse`, BattleInputServiceImpl.as:499-502).
func mouse_control_enabled() -> bool:
	return _mouse_control


func set_mouse_control_enabled(enabled: bool) -> void:
	if enabled == _mouse_control:
		return
	_mouse_control = enabled
	if _persists:
		SettingsStore.set_mouse_flag(SettingsStore.KEY_MOUSE_CONTROL, enabled)
	mouse_settings_changed.emit()


## "Mouse look sensitivity:" (ControlSettingsTab.as:61-80), a whole number in
## MOUSE_SENSITIVITY_MIN..MOUSE_SENSITIVITY_MAX; the turret's yaw moves `dx × this × 0.0001` rad per
## pixel (LocalTurretController.as:27, :128). Read on every mouse move, as the original's
## settingsService is, so a change reaches a running battle at once.
func mouse_sensitivity() -> int:
	return _mouse_sensitivity


## Sets the sensitivity (clamped to the range). [param persist] false keeps it in memory only — what
## the page's slider sends while it is being dragged, writing the file once on the drag's end (the
## volume slider's pattern).
func set_mouse_sensitivity(value: int, persist: bool = true) -> void:
	var clamped: int = clampi(value, MOUSE_SENSITIVITY_MIN, MOUSE_SENSITIVITY_MAX)
	var moved: bool = clamped != _mouse_sensitivity
	_mouse_sensitivity = clamped
	if persist and _persists:
		SettingsStore.set_mouse_sensitivity(clamped)
	if moved:
		mouse_settings_changed.emit()


## "Mouse turn vertical inversion" (ControlSettingsTab.as:56): flips the mouse's vertical camera
## movement and its wheel (the original's `getMouseMoveMultiplier`, FollowCameraController.as:474-477).
func mouse_y_inverse() -> bool:
	return _mouse_y_inverse


func set_mouse_y_inverse(enabled: bool) -> void:
	if enabled == _mouse_y_inverse:
		return
	_mouse_y_inverse = enabled
	if _persists:
		SettingsStore.set_mouse_flag(SettingsStore.KEY_MOUSE_Y_INVERSE, enabled)
	mouse_settings_changed.emit()


## "Mouse view vertical for shaft aim" (ControlSettingsTab.as:57): flips the mouse's vertical axis
## in Shaft's sniper mode (the original's `mouseYInverseShaftAim`, LocalShaftController.as:264).
func mouse_y_inverse_shaft_aim() -> bool:
	return _mouse_y_inverse_shaft_aim


func set_mouse_y_inverse_shaft_aim(enabled: bool) -> void:
	if enabled == _mouse_y_inverse_shaft_aim:
		return
	_mouse_y_inverse_shaft_aim = enabled
	if _persists:
		SettingsStore.set_mouse_flag(SettingsStore.KEY_MOUSE_Y_INVERSE_SHAFT_AIM, enabled)
	mouse_settings_changed.emit()


## RSC's "inverse back driving" (docs/RSC_PORT_SPEC.md §8.1 O-C6): while the keyboard-driven tank reverses, its steering
## is mirrored ([method PlayerTank._apply_steering]). Stored in SettingsStore's [driving] section and switched by the
## settings dialog's CONTROLS box "Inverse turn controls while moving back" (CH-51; RSC's `Biretihap.as:44`), which
## [signal mouse_settings_changed] keeps in step.
func inverse_back_driving() -> bool:
	return _inverse_back_driving


func set_inverse_back_driving(enabled: bool) -> void:
	if enabled == _inverse_back_driving:
		return
	_inverse_back_driving = enabled
	if _persists:
		SettingsStore.set_driving_flag(SettingsStore.KEY_INVERSE_BACK_DRIVING, enabled)
	mouse_settings_changed.emit()


# --- Polling (what the game asks instead of testing a key code) ---------------------------------


## True while any key or mouse button bound to [param action] is physically down. This is the raw
## device state, not the InputMap's action state, so a key-up the window never received (alt-tab,
## the OS taking focus mid-press) can never leave a held action stuck — which is what the battle
## screen's hold-Tab scoreboard and the tank's fire latch rely on.
func is_action_held(action: StringName) -> bool:
	return is_action_key_held(action) or is_action_mouse_held(action)


## The keyboard half of [method is_action_held].
func is_action_key_held(action: StringName) -> bool:
	var list: Array = _events.get(action, [])
	for event: InputEvent in list:
		var key_event: InputEventKey = event as InputEventKey
		if key_event != null and Input.is_physical_key_pressed(key_event.physical_keycode):
			return true
	return false


## The mouse half of [method is_action_held].
func is_action_mouse_held(action: StringName) -> bool:
	var list: Array = _events.get(action, [])
	for event: InputEvent in list:
		var button_event: InputEventMouseButton = event as InputEventMouseButton
		if button_event != null and Input.is_mouse_button_pressed(button_event.button_index):
			return true
	return false


# --- Event helpers ------------------------------------------------------------------------------


## A physical-key event for [param physical_keycode]: `keycode` stays 0 so Godot matches the key's
## POSITION and not the character the active layout prints on it.
static func make_key_event(physical_keycode: int) -> InputEventKey:
	var event: InputEventKey = InputEventKey.new()
	event.physical_keycode = physical_keycode
	event.keycode = KEY_NONE
	event.key_label = KEY_NONE
	return event


static func make_mouse_event(button_index: int) -> InputEventMouseButton:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = button_index
	return event


## A fresh event equal to [param event]; null for anything that is neither a key nor a mouse button.
static func duplicate_event(event: InputEvent) -> InputEvent:
	var key_event: InputEventKey = event as InputEventKey
	if key_event != null:
		return make_key_event(int(key_event.physical_keycode))
	var button_event: InputEventMouseButton = event as InputEventMouseButton
	if button_event != null:
		return make_mouse_event(int(button_event.button_index))
	return null


## One event as its settings-file token ("key:87" / "mouse:1"); "" for anything else.
static func encode_event(event: InputEvent) -> String:
	var key_event: InputEventKey = event as InputEventKey
	if key_event != null and int(key_event.physical_keycode) != 0:
		return TOKEN_KEY_PREFIX + str(int(key_event.physical_keycode))
	var button_event: InputEventMouseButton = event as InputEventMouseButton
	if button_event != null and int(button_event.button_index) != 0:
		return TOKEN_MOUSE_PREFIX + str(int(button_event.button_index))
	return ""


## One token back into an event; null when it is not a token this build understands.
static func decode_event(token: String) -> InputEvent:
	var text: String = token.strip_edges()
	if text.begins_with(TOKEN_KEY_PREFIX):
		var key_text: String = text.substr(TOKEN_KEY_PREFIX.length())
		if not key_text.is_valid_int():
			return null
		var physical_keycode: int = int(key_text)
		if physical_keycode == 0:
			return null
		return make_key_event(physical_keycode)
	if text.begins_with(TOKEN_MOUSE_PREFIX):
		var button_text: String = text.substr(TOKEN_MOUSE_PREFIX.length())
		if not button_text.is_valid_int():
			return null
		var button_index: int = int(button_text)
		if button_index <= 0:
			return null
		return make_mouse_event(button_index)
	return null


## A whole binding as it is stored; "" for an action with no binding at all.
static func encode_binding(events: Array) -> String:
	var tokens: PackedStringArray = PackedStringArray()
	for event: InputEvent in events:
		var token: String = encode_event(event)
		if not token.is_empty():
			tokens.append(token)
	return TOKEN_SEPARATOR.join(tokens)


## A stored binding back into events; the tokens this build cannot read are dropped, so a value
## that yields nothing tells the loader to fall back to the default.
static func decode_binding(encoded: String) -> Array:
	var events: Array = []
	for token: String in encoded.split(TOKEN_SEPARATOR, false):
		var event: InputEvent = decode_event(token)
		if event != null:
			events.append(event)
	return events


# --- Dev tools ----------------------------------------------------------------------------------


## Puts the process on the shipped table and stops persisting, exactly as
## GraphicsSettings.use_tool_defaults() does for the GRAPHICS page: a check or a capture that
## rebinds something must never rewrite the player's own user://settings.cfg. The mouse options go
## back to their defaults too — mouse control to the tools' OFF ([constant TOOL_MOUSE_CONTROL], not the
## shipped ON), so a tool never captures the mouse unless it switches mouse control on itself.
func use_tool_defaults() -> void:
	_persists = false
	for entry: Dictionary in ACTIONS:
		_events[entry["id"]] = default_events(entry["id"])
	apply_to_input_map()
	changed.emit()
	_mouse_control = TOOL_MOUSE_CONTROL
	_mouse_sensitivity = DEFAULT_MOUSE_SENSITIVITY
	_mouse_y_inverse = DEFAULT_MOUSE_Y_INVERSE
	_mouse_y_inverse_shaft_aim = DEFAULT_MOUSE_Y_INVERSE_SHAFT_AIM
	_inverse_back_driving = DEFAULT_INVERSE_BACK_DRIVING
	mouse_settings_changed.emit()


func persists_changes() -> bool:
	return _persists
