class_name BattleChat
extends Control
## The battle chat (docs/CHAT_COMMANDS_SPEC.md §6; owner request of 2026-09-24: chat commands, typed in a new battle chat
## that copies the DECOMPILED ORIGINAL client). Ported from, with these abbreviations:
## - ORIG = TankiVerse-main/client-to-original/AS3 Scripts (game-2e133057ccf50e6661089d4554d4a476.swf)/alternativa/tanks/
##   models/battle: gui/chat/BattleChat.as (open, close, the channel, the keys, onResize), gui/chat/BattleChatModel.as (the
##   Enter that opens, the send), gui/chat/ChatLocker.as (a modal dialog closes the chat);
## - ENT = the FFDec export of the original's entrance SWF (client-to-original/entrance-f31373160d6f9965ac36629d9b58f245.swf):
##   controls/chat/BattleChatInput.as (the input: a coloured 3-slice and a channel label), controls/chat/ChatInputType.as,
##   controls/chat/MessageColor.as, forms/ColorConstants.as, controls/Label.as.
##
## Built in code under %Hud by BattleScreen (§6.1): the input box first, as the original adds inputControl before the
## output (BattleChat.as:228-242), then the BattleChatOutput. The chat takes no mouse input (mouse_filter IGNORE) and
## consumes no mouse event; while open the input keeps the keyboard focus (onFocusOut, BattleChat.as:394-404).
##
## Keys (§6.5): BattleScreen opens the chat on the `battle_chat` action (Enter, BattleChatModel.as:104-114). Inside the
## open input: Enter sends and closes, Esc closes without sending (AlertUtils.isCancelKey; the original's "not in
## fullscreen" term is dropped, A46), Tab toggles TEAM / ALL (changeChannel :199-203 on Tab :358-361) and never moves the
## focus. They act on the key press where the original acts on KEY_UP (A21). There is no sent-message history
## (onInputKeyUp :336-363 handles Enter, Esc and Tab only).
##
## Channel (§6.5): `_team_only` starts true once per BattleChat, i.e. once per battle screen (setBattleObject :158-162,
## A49), and only Tab changes it, so the last choice holds for the rest of the battle. The input shows TEAM in the
## player's team colour, or ALL in grey, and always ALL in DM (setInputTeam :164-197). The raw flag is what is sent
## (:346), even in DM, where the server forces it false (§4.3).
##
## Not ported (A26): spectators (the YELLOW input, CHAT_LABEL_SPECTATORS, the spectator list), the client-side /block and
## /unblock (such a text goes to the server like any command), the 'show chat' setting (the output is always shown, the
## original's default, A23), the refocus on a fullscreen change (A46) and the inventory-width clamp of the input (A48).
## Nor Flash's text weight: the channel label and the input text set antiAliasType ADVANCED, thickness 150 and
## sharpness 200 (ENT BattleChatInput.as:111-113, :130-133), which have no Godot equivalent, so both render in plain
## MyriadPro 12 and a little thinner than the original (A51).

## The player sent a non-blank line (before it is sent; offline too): the original's BattleChatEvent.SEND_MESSAGE.
signal message_submitted(text: String, team_only: bool)
## The input opened (the original locks the battle input for CHAT here, BattleChat.as:152-153).
signal opened
## The input closed (the original unlocks the battle input here, BattleChat.as:221-222).
signal closed

## ORIG BattleChat.as:231 — `inputControl.x = 10`.
const INPUT_X: float = 10.0
## BattleChat.as:309, :315 — `inputControl.width = int(0.25 * stageWidth)`.
const INPUT_WIDTH_FRACTION: float = 0.25
## ENT BattleChatInput.as:202, :209, :216 — every slice is drawn 30 px high.
const INPUT_HEIGHT: float = 30.0
## BattleChat.as:316 — `inputControl.y = stageHeight - inputControl.height - 130` (A20).
const INPUT_BOTTOM_OFFSET: float = 130.0
## BattleChat.as:234 — `input.maxChars = 299`.
const INPUT_MAX_CHARS: int = 299
## BattleChatInput.as:196-220 — 5 px left and right slices, the centre `width - 10` from x 5.
const INPUT_SLICE_EDGE: float = 5.0
## BattleChatInput.as:108-109 — the channel label's field origin.
const CHANNEL_LABEL_POS: Vector2 = Vector2(3.0, 7.0)
## BattleChatInput.as:137-138 — the text field's y and height.
const FIELD_Y: float = 7.0
const FIELD_HEIGHT: float = 20.0
## BattleChatInput.as:136, :260 — `textField.x = channelLabel.width + 6`.
const FIELD_GAP: float = 6.0
## BattleChatInput.as:261 — `textField.width = _width - channelLabel.width - 9`.
const FIELD_RIGHT_INSET: float = 9.0
## BattleChat.as:241 — `output.x = 10`.
const OUTPUT_X: float = 10.0
## BattleChat.as:317 — `output.y = inputControl.y - output.height - 10`.
const OUTPUT_GAP: float = 10.0
## BattleChat.as:318-326 — the oldest line goes while the output would start above y 50.
const OUTPUT_MIN_Y: float = 50.0
## ClassicSkin symbol of one input slice (the art in client/game/assets/legacy, §6.1).
const SLICE_SYMBOL: String = "controls.chat.BattleChatInput_bitmap%s"
## ChatInputType (ENT controls/chat/ChatInputType.as), as [method get_input_type] names them.
const INPUT_TYPE_BLUE: String = "blue"
const INPUT_TYPE_RED: String = "red"
const INPUT_TYPE_STANDARD: String = "standard"
## BattleChatInput.setInputType (:222-255): the left, centre and right slices of each type.
const INPUT_SLICES: Dictionary = {
	INPUT_TYPE_BLUE: ["BL", "BC", "BR"],
	INPUT_TYPE_RED: ["RL", "RC", "RR"],
	INPUT_TYPE_STANDARD: ["NL", "NC", "NR"],
}
## setInputType's channel-label colours: ColorConstants.USER_TITLE_BLUE / _RED (:230, :237; ENT forms/ColorConstants.as:
## 36-38, the same values as BattleActionFeed's names) and MessageColor.WHITE (:244).
const LABEL_COLOR_BLUE: Color = BattleActionFeed.NAME_BLUE
const LABEL_COLOR_RED: Color = BattleActionFeed.NAME_RED
const LABEL_COLOR_STANDARD: Color = Color8(0xDD, 0xDD, 0xDD)
## setInputType's text colours: ENT controls/chat/MessageColor.as:6 BLUE 10013694, :8 RED 16685208, :12 WHITE 14540253
## (:231, :238, :245). The caret takes the same colour (ASSUMPTION A47).
const FIELD_COLOR_BLUE: Color = Color8(0x98, 0xCB, 0xFE)
const FIELD_COLOR_RED: Color = Color8(0xFE, 0x98, 0x98)
const FIELD_COLOR_STANDARD: Color = Color8(0xDD, 0xDD, 0xDD)
## BattleScreen's team ids, and "none" for DM or an unknown team (the original's BattleTeam.NONE).
const TEAM_RED: String = "red"
const TEAM_BLUE: String = "blue"
const TEAM_NONE: String = "none"
## docs/CHAT_COMMANDS_SPEC.md §4.1 — client → server, one battle chat line or command.
const SEND_TYPE: String = "battle.chat.send"

## The input (BattleChatInput): never `_input`, which would shadow Node._input.
var _input_box: Control
var _slice_left: TextureRect
var _slice_center: TextureRect
var _slice_right: TextureRect
var _channel_label: Label
var _field: LineEdit
var _output: BattleChatOutput
## `_chatOpened`.
var _open: bool = false
## `_teamOnly`: true from the start of the battle screen, toggled by Tab only (§6.5, A49).
var _team_only: bool = true
## `_team`, read at every open: "red", "blue" or "none".
var _team: String = TEAM_NONE
## The ChatInputType the input shows now.
var _input_type: String = INPUT_TYPE_STANDARD
var _network_enabled: bool = false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_input()
	_output = BattleChatOutput.new()
	_output.name = "Output"
	_output.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_output.position = Vector2(OUTPUT_X, 0.0)
	add_child(_output)
	_field.text_submitted.connect(_on_field_text_submitted)
	_field.gui_input.connect(_on_field_gui_input)
	_field.focus_exited.connect(_on_field_focus_exited)
	visibility_changed.connect(_on_visibility_changed)
	# The original re-lays out on the stage's RESIZE (BattleChat.as:290-295). ASSUMPTION (design §6.2 names the viewport's
	# size_changed): this Control is the full-rect HUD stage, so its own `resized` is that event with the new W x H
	# already applied, whatever order the engine resizes the ancestors in.
	resized.connect(_on_resized)
	# onAddedToStage (:290-295): the input starts hidden, then one onResize.
	_input_box.visible = false
	_apply_input_type()
	relayout()


func _notification(what: int) -> void:
	# CONVENTIONS rule 8: deferred, so the relayout runs after the output has re-stacked its re-rendered system lines,
	# whichever node the engine notifies first; while open it re-applies the channel label and moves the field (§6.3).
	if what == NOTIFICATION_TRANSLATION_CHANGED and _output != null:
		relayout.call_deferred()


## [param network_enabled] false (offline_preview): nothing is connected or sent; tools seed lines through
## [method add_user_line] and [method add_system_line]. True: the battle.chat.* lines of this client's battle arrive
## through EventBus and a sent line goes to the server (§6.7).
func setup(network_enabled: bool) -> void:
	_network_enabled = network_enabled
	if not network_enabled:
		return
	if not EventBus.battle_chat_message.is_connected(_on_event_bus_battle_chat_message):
		EventBus.battle_chat_message.connect(_on_event_bus_battle_chat_message)
	if not EventBus.battle_chat_system.is_connected(_on_event_bus_battle_chat_system):
		EventBus.battle_chat_system.connect(_on_event_bus_battle_chat_system)


## `openChat` (BattleChat.as:134-156) for the player's [param team] ("red", "blue", or "none" in DM or when unknown).
## A no-op while open, and while the chat is hidden with the HUD: the original's `_locked`, which ChatLocker sets while a
## modal dialog is up (ChatLocker.as:35-44; ASSUMPTION: the hidden HUD is the port's lock).
func open_chat(team: String) -> void:
	if _open or not is_visible_in_tree():
		return
	_team = team
	_open = true
	_field.text = ""
	_input_box.visible = true
	_field.grab_focus()
	# `stage.focus = input` (:150). From Godot 4.4 a focused LineEdit starts editing only when no ui_up / ui_down /
	# ui_left / ui_right is held, and the arrows are default drive keys: edit() makes typing work while driving (§6.5).
	_field.edit()
	relayout()
	opened.emit()


## `closeChat` (BattleChat.as:205-224): hides the input, releases its focus, minimises the output and lays out again.
func close_chat() -> void:
	if not _open:
		return
	# First: hiding the focused field emits focus_exited inside the `visible = false` below, and a hidden HUD emits
	# visibility_changed; both call close_chat() again, which this makes a no-op (the original removes its FOCUS_OUT
	# listener first for the same reason, :214).
	_open = false
	_input_box.visible = false
	if _field.has_focus():
		_field.release_focus()
	_output.minimize()
	relayout()
	closed.emit()


func is_open() -> bool:
	return _open


func is_team_only() -> bool:
	return _team_only


## `addUserMessage` (BattleChat.as:108-121) for one battle.chat.message payload, then onResize.
func add_user_line(payload: Dictionary) -> void:
	_output.add_user_line(payload)
	relayout()


## `addSystemMessage` (BattleChat.as:123-127) for one reply ([param code], and the server's [param fallback] text),
## then onResize.
func add_system_line(code: String, fallback: String) -> void:
	_output.add_system_line(code, fallback)
	relayout()


## Runs the lines' clocks by hand (tools); the output's own _process runs them on real time.
func advance(delta_ms: float) -> void:
	_output.advance(delta_ms)


## `onResize` (BattleChat.as:302-334), in its order: maximise first while open (which freezes the lines on screen,
## §6.4), place the input, then the output above it, shifting the oldest line off while it would start above y 50, and
## while open re-apply the input type, which places the label and the field for the new width.
func relayout() -> void:
	if _open:
		_output.maximize()
	var input_width: float = float(int(INPUT_WIDTH_FRACTION * size.x))
	_input_box.position = Vector2(INPUT_X, size.y - INPUT_HEIGHT - INPUT_BOTTOM_OFFSET)
	_input_box.size = Vector2(input_width, INPUT_HEIGHT)
	_place_slices(input_width)
	var output_y: float = _input_box.position.y - _output.get_container_height() - OUTPUT_GAP
	# ASSUMPTION: the line count guard is the port's; with no line left (a stage under 220 px high, e.g. a headless
	# 64 x 64 window) the original's loop would never end.
	while output_y < OUTPUT_MIN_Y and _output.get_line_count() > 0:
		_output.shift()
		output_y = _input_box.position.y - _output.get_container_height() - OUTPUT_GAP
	_output.position = Vector2(OUTPUT_X, output_y)
	if _open:
		_apply_input_type()


# --- Read-only accessors (tools) -------------------------------------------------------------------------------------

func get_output() -> BattleChatOutput:
	return _output


func get_field() -> LineEdit:
	return _field


## The input's box (BattleChatInput) in this Control's coordinates, i.e. on the HUD stage.
func get_input_rect() -> Rect2:
	return Rect2(_input_box.position, _input_box.size)


func get_channel_label() -> Label:
	return _channel_label


## The ChatInputType shown: "blue", "red" or "standard".
func get_input_type() -> String:
	return _input_type


## The left, centre and right slice textures the input draws now.
func get_input_slice_textures() -> Array[Texture2D]:
	var textures: Array[Texture2D] = [_slice_left.texture, _slice_center.texture, _slice_right.texture]
	return textures


# --- Signal handlers -----------------------------------------------------------------------------------------------

## Enter or Kp Enter in the field (onInputKeyUp :340-352). The LineEdit accepts the press, so it never reaches
## BattleScreen's _unhandled_input to open the chat again (the original zeroes the keyCode, :350).
func _on_field_text_submitted(new_text: String) -> void:
	# `input.text != ""` (:342); a blank line is not sent either (ASSUMPTION A45: the server would only answer
	# message_empty).
	if new_text.strip_edges() != "":
		message_submitted.emit(new_text, _team_only)
		_send(new_text)
	close_chat()


## Esc and Tab in the field (onInputKeyUp :353-361). The signal runs before the LineEdit's own handling, so
## accept_event() here wins. Nothing else is special: Up and Down do what a LineEdit does (no history).
func _on_field_gui_input(event: InputEvent) -> void:
	if not _open:
		return
	if event.is_action_pressed(&"ui_cancel"):
		_field.accept_event()
		close_chat()
		return
	if event.is_action(&"ui_focus_next") or event.is_action(&"ui_focus_prev"):
		# Tab never leaves the input (tabEnabled / tabChildren false, BattleChat.as:229-230, BattleChatInput.as:128,
		# :141-142), and one event toggles once even when Shift+Tab matches both actions.
		_field.accept_event()
		if event.is_pressed() and not event.is_echo():
			_team_only = not _team_only
			_apply_input_type()


## onFocusOut (:394-404): while the input is shown the focus comes back; otherwise the chat closes.
func _on_field_focus_exited() -> void:
	if _open and _input_box.is_visible_in_tree():
		_refocus.call_deferred()
	else:
		close_chat()


## A hidden HUD (a dialog, loading, the error state) closes the chat: the original's ChatLocker (ChatLocker.as:35-44).
func _on_visibility_changed() -> void:
	if not is_visible_in_tree() and _open:
		close_chat()


func _on_resized() -> void:
	if _output != null:
		relayout()


func _on_event_bus_battle_chat_message(payload: Dictionary) -> void:
	add_user_line(payload)


func _on_event_bus_battle_chat_system(payload: Dictionary) -> void:
	add_system_line(str(payload.get("code", "")), str(payload.get("text", "")))


# --- Internals -----------------------------------------------------------------------------------------------------

## BattleChatInput's children (ENT controls/chat/BattleChatInput.as:96-143): the three background slices, the channel
## label, the text field.
func _build_input() -> void:
	_input_box = Control.new()
	_input_box.name = "Input"
	_input_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_input_box)
	_slice_left = _new_slice("Left")
	_slice_center = _new_slice("Center")
	_slice_right = _new_slice("Right")
	_channel_label = Label.new()
	_channel_label.name = "ChannelLabel"
	_channel_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_channel_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_channel_label.add_theme_font_override("font", BattleActionFeed.FONT)
	_channel_label.add_theme_font_size_override("font_size", BattleActionFeed.FONT_SIZE)
	_channel_label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_channel_label.add_theme_constant_override("line_spacing", 0)
	_channel_label.position = CHANNEL_LABEL_POS + Vector2(BattleActionFeed.TEXT_GUTTER, BattleActionFeed.TEXT_GUTTER)
	_input_box.add_child(_channel_label)
	# The input TextField (:120-138): TanksFontService.getTextFormat(12) (:72), no border or background of its own.
	_field = LineEdit.new()
	_field.name = "Field"
	_field.max_length = INPUT_MAX_CHARS
	_field.add_theme_font_override("font", BattleActionFeed.FONT)
	_field.add_theme_font_size_override("font_size", BattleActionFeed.FONT_SIZE)
	for style_name: String in ["normal", "focus", "read_only"]:
		var box: StyleBoxEmpty = StyleBoxEmpty.new()
		# The Flash TextField's 2 px gutter (ASSUMPTION A47: the text may sit 1 px lower than Flash's in the 20 px field).
		box.set_content_margin_all(BattleActionFeed.TEXT_GUTTER)
		_field.add_theme_stylebox_override(style_name, box)
	# Tab stays in the field (see _on_field_gui_input); these keep any other focus walk on it too.
	_field.focus_next = NodePath(".")
	_field.focus_previous = NodePath(".")
	# A Flash input TextField has no Godot developer menu (emoji picker, control characters, untranslated items): the
	# right-click menu is off, as on the project's other small LineEdit (classic_num_stepper.gd). Its caret blinks, which
	# a LineEdit's does not by default (ASSUMPTION A47: Godot's blink interval, not measured against Flash's).
	_field.context_menu_enabled = false
	_field.caret_blink = true
	_input_box.add_child(_field)


func _new_slice(node_name: String) -> TextureRect:
	var slice: TextureRect = TextureRect.new()
	slice.name = node_name
	slice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slice.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	# beginBitmapFill repeats the bitmap (BattleChatInput.draw :196-220): the 1 px centre is tiled.
	slice.stretch_mode = TextureRect.STRETCH_TILE
	_input_box.add_child(slice)
	return slice


## BattleChatInput.draw (:196-220) for an input [param width] px wide.
func _place_slices(width: float) -> void:
	_slice_left.position = Vector2.ZERO
	_slice_left.size = Vector2(INPUT_SLICE_EDGE, INPUT_HEIGHT)
	_slice_center.position = Vector2(INPUT_SLICE_EDGE, 0.0)
	_slice_center.size = Vector2(maxf(width - 2.0 * INPUT_SLICE_EDGE, 0.0), INPUT_HEIGHT)
	_slice_right.position = Vector2(width - INPUT_SLICE_EDGE, 0.0)
	_slice_right.size = Vector2(INPUT_SLICE_EDGE, INPUT_HEIGHT)


## `setInputTeam` (BattleChat.as:164-197) → BattleChatInput.setInputType (:222-255) and setChannelText (:257-262): TEAM in
## the player's team colours while `_team_only` in a team battle (the original's `_teamOnly && _team != NONE`, BLUE for
## blue and RED otherwise), else the STANDART grey ALL input.
func _apply_input_type() -> void:
	var kind: String = INPUT_TYPE_STANDARD
	if _team_only and _team == TEAM_BLUE:
		kind = INPUT_TYPE_BLUE
	elif _team_only and _team == TEAM_RED:
		kind = INPUT_TYPE_RED
	_input_type = kind
	var slices: Array = INPUT_SLICES[kind]
	_slice_left.texture = ClassicSkin.texture(SLICE_SYMBOL % str(slices[0]))
	_slice_center.texture = ClassicSkin.texture(SLICE_SYMBOL % str(slices[1]))
	_slice_right.texture = ClassicSkin.texture(SLICE_SYMBOL % str(slices[2]))
	var label_color: Color = LABEL_COLOR_STANDARD
	var field_color: Color = FIELD_COLOR_STANDARD
	match kind:
		INPUT_TYPE_BLUE:
			label_color = LABEL_COLOR_BLUE
			field_color = FIELD_COLOR_BLUE
		INPUT_TYPE_RED:
			label_color = LABEL_COLOR_RED
			field_color = FIELD_COLOR_RED
	# `channelLabel.text = param1 + ":"` (:259) with TanksLocale TEXT_CHAT_LABEL_TEAM / _ALL (strings.csv, §6.10).
	var channel_text: String = tr("CHAT_LABEL_ALL") if kind == INPUT_TYPE_STANDARD else tr("CHAT_LABEL_TEAM")
	_channel_label.text = channel_text + ":"
	_channel_label.add_theme_color_override("font_color", label_color)
	_channel_label.reset_size()
	_field.add_theme_color_override("font_color", field_color)
	_field.add_theme_color_override("caret_color", field_color)
	# :260-261 — the field follows the label's autosized width (a controls.Label, ENT controls/Label.as:26).
	var label_width: float = BattleActionFeed.field_size(_channel_label.text).x
	_field.position = Vector2(label_width + FIELD_GAP, FIELD_Y)
	_field.size = Vector2(_input_box.size.x - label_width - FIELD_RIGHT_INSET, FIELD_HEIGHT)


## `stage.focus = this.input` (:398), one frame after the focus left, while the input is still shown.
func _refocus() -> void:
	if not _open or not _input_box.is_visible_in_tree() or _field.has_focus():
		return
	_field.grab_focus()
	_field.edit()


## `server.sendMessage(message, teamOnly)` (BattleChatModel.as:116-119) with the raw flag (§6.7).
func _send(message: String) -> void:
	if not _network_enabled:
		return
	if not NetClient.send_message(SEND_TYPE, {"text": message, "team": _team_only}):
		EventBus.toast_requested.emit(tr("ERROR_CONNECTION_LOST"))
