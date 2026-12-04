class_name BattleChatOutput
extends Control
## The battle chat's list of lines (docs/CHAT_COMMANDS_SPEC.md §6.3-§6.4; owner request of 2026-09-24: the battle chat
## copies the DECOMPILED ORIGINAL client). Ported from, with these abbreviations:
## - ORIG = TankiVerse-main/client-to-original/AS3 Scripts (game-2e133057ccf50e6661089d4554d4a476.swf)/alternativa/tanks/
##   models/battle: gui/chat/BattleChatOutput.as (the buffer, the minimised and maximised modes), gui/chat/BattleChatLine.as
##   and gui/chat/BattleChatSystemLine.as (the two line kinds), battlefield/common/MessageContainer.as (stacking),
##   battlefield/common/MessageLine.as (the glow, the 30 s life, the fade and its stop / start), ctf/MessageColor.as;
## - ENT = the FFDec export of the original's entrance SWF (client-to-original/entrance-f31373160d6f9965ac36629d9b58f245.swf):
##   forms/userlabel/UserLabel.as and ChatUserLabel.as (the name label), controls/Label.as (the fields), filters/Filters.as.
##
## A user line (BattleChatLine.as:29-77, the non-spectator branch :47-54): the rank icon centred in a 20 x 18 box at the
## line's (0, 0), then "<username>:" in the team colour at x 18, then the message plus "\n" (BattleChatModel.as:89),
## word-wrapped, beside the name when the names are at most 150 px wide, otherwise under it at y 15. The text colour marks
## a team line; there is no "[TEAM]" prefix (MessageColor.getTextColor :40-58). A system line is one wrapped field of
## 295 px in 0x80FF80 (BattleChatSystemLine.as:16-31).
##
## Lines stack 3 px apart (MessageContainer.as :13, pushBack :56-60). The buffer keeps the last 100 lines; minimised (the
## chat closed) up to 6 are shown, maximised (open) up to 100 (BattleChatOutput.as:21-22, :157-172). The fade state
## machine of MessageLine / BattleChatOutput is ported literally, quirks included (§6.4, ASSUMPTION A41): each timer keeps
## its own remaining time and [method advance] fires them in time order. Two points are not verbatim (A41): overlapping
## Flash kill Timers on one line collapse into one restarted timer, and alpha is a float, not Flash's 1/256 steps.
##
## Every line is its own CanvasGroup with flash_glow.gdshader, Filters.SHADOW_FILTER = GlowFilter(0, 0.8, 4, 4, 3)
## (ENT filters/Filters.as:8; MessageLine.as:29 and the name label's UserLabel.as:140), as BattleActionFeed's lines are.
## A Flash field is a Label drawn 2 px inside its TextField box (the gutter, ENT controls/Label.as:18-28).
##
## The output must be inside the tree when lines are added: a wrapped field's height comes from Label.get_line_count(),
## which Godot answers only for a label in the tree.
##
## Not ported (docs/CHAT_COMMANDS_SPEC.md A26): spectator lines, the late-name re-alignment (ChatUpdateEvent →
## alignChatUserLabel, BattleChatOutput.as:36-59 — the name is in the payload), BattleChatLine's `set width` override
## (:97-115, never called on the chat's path), the clan tag, the resistance icon, the friend and group colours, the hover
## glow and the name click. Nor Flash's text weight: a user line's text sets antiAliasType ADVANCED, thickness 150 and
## sharpness 200 (ORIG gui/chat/BattleChatLine.as:56-58), which have no Godot equivalent, so it renders in plain
## MyriadPro 12 and a little thinner than the original (A51; BattleActionFeed notes the same gap). The name and the
## system line keep the Label defaults in the original too.

## ORIG gui/chat/BattleChatOutput.as:20 (LINE_WIDTH); BattleChatLine.as:26 (`_width = 300`).
const LINE_WIDTH: int = 300
## BattleChatSystemLine.as:28-31 — `output.width = int(width) - 5`, built with LINE_WIDTH (BattleChatOutput.as:64).
const SYSTEM_LINE_WIDTH: int = 295
## BattleChatOutput.as:21-22.
const MAX_MESSAGES: int = 100
const MIN_MESSAGES: int = 5
## MessageContainer.as:13 — `messageSpacing = 3`.
const MESSAGE_SPACING: int = 3
## MessageLine.as:19 — `LIFE_TIME = 30000`; :71 `new Timer(50, 20)`; :81 `alpha - 0.05`.
const LIFE_TIME_MS: float = 30000.0
const FADE_TICK_MS: float = 50.0
const FADE_TICKS: int = 20
const FADE_STEP: float = 0.05
## ctf/MessageColor.as:21, :42-45 — getTextColor gives WHITE 0xDDDDDD (14540253) to every all-channel line.
const TEXT_COLOR_ALL: Color = Color8(0xDD, 0xDD, 0xDD)
## MessageColor.as:52-55 — a team line in its SENDER's team colour: blue 10013694, red 16685208.
const TEXT_COLOR_TEAM_BLUE: Color = Color8(0x98, 0xCB, 0xFE)
const TEXT_COLOR_TEAM_RED: Color = Color8(0xFE, 0x98, 0x98)
## MessageColor.as:18, :57 — DEFAULT 0x00FF00 for a team line with no team. Never shown: the server forces teamOnly
## false in DM (docs/CHAT_COMMANDS_SPEC.md §4.3).
const TEXT_COLOR_TEAM_NONE: Color = Color8(0x00, 0xFF, 0x00)
## BattleChatSystemLine.as:18 — 8454016.
const SYSTEM_COLOR: Color = Color8(0x80, 0xFF, 0x80)
## ENT forms/userlabel/UserLabel.as:58-60, :202-213 — RANK_ICON_CONT_WIDTH x RANK_ICON_CONT_HEIGHT, the transparent box
## the small rank icon is centred in (alignRankIcon :392-396); it counts in the line's size.
const RANK_BOX: Vector2 = Vector2(20.0, 18.0)
## BattleChatLine.as:86-89: a premium sender's icon `x -= 4; y -= 2` (premium account, owner request of 2026-10-25).
const PREMIUM_RANK_SHIFT: Vector2 = Vector2(-4.0, -2.0)
## UserLabel.as:192 — `_uidLabel.x = RANK_ICON_CONT_WIDTH - 2 + getAdditionalIconsWidth()`; the extra width is 0 without
## the chat-moderator icon (ChatUserLabel.as:52, :68-71), which is not built.
const NAME_FIELD_X: int = 18
## UserLabel.setAdditionalText(":") (BattleChatLine.as:51; UserLabel.as:318-319, :339-347): the colon, no space.
const NAME_SUFFIX: String = ":"
## BattleChatLine.as:64 — `_namesWidth > _width / 2`.
const NAMES_SPLIT: int = 150
## BattleChatLine.as:66-68 — wide names: the text goes under them at (0, 15), `_width - 5` wide.
const TEXT_BELOW_Y: int = 15
const TEXT_BELOW_INSET: int = 5
## BattleChatLine.as:72-74 — otherwise beside them at `namesWidth + 3`, `_width - namesWidth - 8` wide.
const TEXT_BESIDE_GAP: int = 3
const TEXT_BESIDE_INSET: int = 8
## ORIG gui/chat/BattleChatModel.as:89 — addUserMessageWithMessageLabel passes `message + "\n"` (one extra line of
## height, ported verbatim: ASSUMPTION A33).
const USER_TEXT_SUFFIX: String = "\n"
## Field keys of [method get_line_fields].
const FIELD_RANK_BOX: String = "rank_box"
const FIELD_RANK_ICON: String = "rank_icon"
const FIELD_NAME: String = "name"
const FIELD_TEXT: String = "text"
const FIELD_SYSTEM: String = "system"

## One line: the MessageLine Sprite (its CanvasGroup with the glow), the data it was built from (kept for the language
## re-render), the Flash boxes of its children and the MessageLine state of §6.4.
class ChatLine:
	extends RefCounted
	var group: CanvasGroup
	var is_system: bool = false
	# A user line: the battle.chat.message fields it shows.
	var username: String = ""
	var rank: int = 1
	var team: String = ""
	var team_only: bool = false
	var message: String = ""
	# A system line: the battle.chat.system code and the server's text.
	var code: String = ""
	var fallback: String = ""
	## The word-wrapped label: the message, or the system text.
	var body: Label
	## Whether [member body]'s field height is up to date (it can be measured only in the tree).
	var measured: bool = false
	## The Flash boxes of the children in the line's own coordinates, by FIELD_* key.
	var fields: Dictionary[String, Rect2] = {}
	## MessageContainer y.
	var y: float = 0.0
	## In the container (on screen) / still held by the buffer.
	var shown: bool = false
	var buffered: bool = false
	# MessageLine.as state (docs/CHAT_COMMANDS_SPEC.md §6.4).
	## The ADDED_TO_STAGE listener (:31, :55-58): each show while armed starts one more 30 s timeout.
	var armed: bool = true
	## The remaining ms of every pending setTimeout (never cancelled in Flash).
	var runouts: Array[float] = []
	## `stop` and `runOut` (:23-24).
	var stopped: bool = false
	var run_out: bool = false
	## The kill Timer(50, 20): -1 for none, else the ticks done; [member fade_next_ms] is the time to its next tick.
	var fade_ticks: int = -1
	var fade_next_ms: float = 0.0
	## `_alive` (:21).
	var live: bool = true
	var alpha: float = 1.0
	## The output's KILL_ME listener, removed after its first run (BattleChatOutput.killLine :148-155).
	var kill_listener: bool = true

	## The Flash Sprite's bounds: the union of its children's boxes.
	func bounds() -> Rect2:
		var result: Rect2 = Rect2()
		var first: bool = true
		for key: String in fields:
			result = fields[key] if first else result.merge(fields[key])
			first = false
		return result

	## The Flash Sprite's `height`.
	func height() -> float:
		return bounds().size.y

## The container's children in order (the lines on screen).
var _shown: Array[ChatLine] = []
## BattleChatOutput.buffer: the last MAX_MESSAGES lines, oldest first.
var _buffer: Array[ChatLine] = []
## BattleChatOutput.minimizedMode.
var _minimized: bool = true
var _glow: ShaderMaterial


func _init() -> void:
	_glow = ShaderMaterial.new()
	_glow.shader = BattleActionFeed.GLOW_SHADER
	_glow.set_shader_parameter("glow_color", BattleActionFeed.GLOW_COLOR)
	_glow.set_shader_parameter("blur", BattleActionFeed.GLOW_BLUR)
	_glow.set_shader_parameter("strength", BattleActionFeed.GLOW_STRENGTH)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(delta: float) -> void:
	if not _buffer.is_empty() or not _shown.is_empty():
		advance(delta * 1000.0)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_refresh_texts()
	elif what == NOTIFICATION_PREDELETE:
		# Lines the buffer holds off screen are outside the tree, so they are not freed with the output.
		for line: ChatLine in _buffer:
			if not line.shown and is_instance_valid(line.group):
				line.group.free()


## `addLine` (BattleChatOutput.as:29-37) for one battle.chat.message [param payload]: `{ username, rank, team ("red" |
## "blue" | "none"), teamOnly, text }` (docs/CHAT_COMMANDS_SPEC.md §4.3). Shifts first if the mode's limit is reached.
func add_user_line(payload: Dictionary) -> void:
	_remove_first_if_needed()
	var line: ChatLine = _new_line()
	line.username = str(payload.get("username", ""))
	line.rank = int(payload.get("rank", 1))
	line.team = str(payload.get("team", ""))
	line.team_only = bool(payload.get("teamOnly", false))
	line.message = str(payload.get("text", ""))
	# UserLabel.createRankIcon (:202-213): the transparent 20 x 18 box at (0, 0), the small icon centred in it (:392-396).
	line.fields[FIELD_RANK_BOX] = Rect2(Vector2.ZERO, RANK_BOX)
	# Premium account (owner request of 2026-10-25): the sender's `premium: true` takes `SmallRankIcon(rank, premium)`,
	# placed 4 px left and 2 px up of the plain icon's place (BattleChatLine.as:24-26, :86-89).
	var premium: bool = ClassicSkin.is_premium(payload)
	var rank_index: int = clampi(line.rank, 1, BattleActionFeed.RANK_COUNT)
	var rank_texture: Texture2D = ClassicSkin.small_rank_texture(rank_index, premium)
	if rank_texture != null:
		var icon: TextureRect = TextureRect.new()
		icon.name = "RankIcon"
		icon.texture = rank_texture
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var icon_size: Vector2 = rank_texture.get_size()
		var plain_size: Vector2 = icon_size
		if premium:
			var plain: Texture2D = ClassicSkin.small_rank_texture(rank_index)
			plain_size = plain.get_size() if plain != null else icon_size
		icon.position = Vector2((int(RANK_BOX.x) - int(plain_size.x)) >> 1, (int(RANK_BOX.y) - int(plain_size.y)) >> 1)
		if premium:
			icon.position += PREMIUM_RANK_SHIFT
		icon.size = icon_size
		line.group.add_child(icon)
		line.fields[FIELD_RANK_ICON] = Rect2(icon.position, icon_size)
	# The name field at x 18 (UserLabel.as:189-195); `namesWidth` is the name label's Sprite width, from the box's 0 to the
	# field's right edge, truncated as the original adds it into an int (BattleChatLine.as:33, :53, :63).
	var name_text: String = line.username + NAME_SUFFIX
	var name_field: Rect2 = Rect2(Vector2(NAME_FIELD_X, 0.0), BattleActionFeed.field_size(name_text))
	var name_label: Label = _new_label(line, "NameLabel", BattleActionFeed.name_color(line.team), name_field.position)
	name_label.text = name_text
	name_label.reset_size()
	line.fields[FIELD_NAME] = name_field
	var names_width: int = int(name_field.end.x)
	var text_origin: Vector2 = Vector2(names_width + TEXT_BESIDE_GAP, 0.0)
	var text_width: int = LINE_WIDTH - names_width - TEXT_BESIDE_INSET
	if names_width > NAMES_SPLIT:
		text_origin = Vector2(0.0, TEXT_BELOW_Y)
		text_width = LINE_WIDTH - TEXT_BELOW_INSET
	# `output.color = MessageColor.getTextColor(team, teamOnly, spectator)` (BattleChatLine.as:55).
	line.body = _new_label(line, "TextLabel", text_color(line.team, line.team_only), text_origin)
	_wrap_label(line.body, text_width, line.message + USER_TEXT_SUFFIX)
	line.fields[FIELD_TEXT] = Rect2(text_origin, Vector2(text_width, 0.0))
	_add_to_buffer(line)
	_push_back(line)


## `addSystemMessage` (BattleChatOutput.as:61-68) for one battle.chat.system reply: the shown text is
## `ChatSystemText.text_for(code, fallback, true)` (docs/CHAT_COMMANDS_SPEC.md §3.6). Tools seed a free text with
## `add_system_line("", "<text>")`. The text gets no "\n" (BattleChatModel.as:98-102).
func add_system_line(code: String, fallback: String) -> void:
	_remove_first_if_needed()
	var line: ChatLine = _new_line()
	line.is_system = true
	line.code = code
	line.fallback = fallback
	line.body = _new_label(line, "SystemLabel", SYSTEM_COLOR, Vector2.ZERO)
	_wrap_label(line.body, SYSTEM_LINE_WIDTH, ChatSystemText.text_for(code, fallback, true))
	line.fields[FIELD_SYSTEM] = Rect2(Vector2.ZERO, Vector2(SYSTEM_LINE_WIDTH, 0.0))
	_add_to_buffer(line)
	_push_back(line)


## `removeFirstMessage` (BattleChatOutput.as:70-79 over MessageContainer.as:22-40): the oldest shown line leaves, the
## rest move up by `int(its height + its y + 3)`, and the output itself moves DOWN by the same amount (`this.y += shift`),
## so the remaining lines keep their place on screen. The buffer is untouched.
func shift() -> void:
	if _shown.is_empty():
		return
	var first: ChatLine = _shown.pop_front()
	var amount: float = float(int(first.height() + first.y + MESSAGE_SPACING))
	first.shown = false
	remove_child(first.group)
	for line: ChatLine in _shown:
		line.y -= amount
		_place(line)
	position.y += amount
	_release_if_orphan(first)


## `maximize` (BattleChatOutput.as:81-106): stops every shown line (killStop), then puts the buffered lines that are not
## shown back on top, the oldest first. The re-inserted lines are NOT stopped by this call.
func maximize() -> void:
	_minimized = false
	var missing: int = _buffer.size() - _shown.size()
	for line: ChatLine in _shown:
		_kill_stop(line)
	for index: int in range(missing - 1, -1, -1):
		var line: ChatLine = _buffer[index]
		# Unreachable while the shown lines are the buffer's tail, which every operation here keeps; Flash's addChildAt
		# would just move such a line (its try / catch, :97-103).
		if line.shown:
			continue
		_push_front(line)


## `minimize` (BattleChatOutput.as:108-135): keeps at most MIN_MESSAGES lines, then walks them: a dead line shifts the
## OLDEST line and steps back, a live one restarts its fade (killStart).
func minimize() -> void:
	_minimized = true
	for _step: int in range(_shown.size() - MIN_MESSAGES):
		shift()
	var index: int = 0
	while index < _shown.size():
		var line: ChatLine = _shown[index]
		if not line.live:
			shift()
			index -= 1
		else:
			_kill_start(line)
		index += 1


## `clear` (BattleChatOutput.as:137-146): empties the buffer and the output (tools only).
func clear() -> void:
	for line: ChatLine in _shown:
		line.shown = false
		remove_child(line.group)
		line.group.queue_free()
	for line: ChatLine in _buffer:
		if is_instance_valid(line.group) and not line.group.is_queued_for_deletion():
			line.group.queue_free()
	_shown.clear()
	_buffer.clear()


## Runs every line's MessageLine clock for [param delta_ms]: each pending timeout and kill-timer tick that falls due
## fires in time order (a timeout first on a tie), with the same effects as Flash's setTimeout and Timer events.
## [method _process] calls it with the frame time; tools call it by hand.
func advance(delta_ms: float) -> void:
	var left: float = delta_ms
	while true:
		var due_line: ChatLine = null
		var due_ms: float = INF
		var due_runout: int = -1
		for line: ChatLine in _timed_lines():
			for index: int in range(line.runouts.size()):
				var remaining: float = line.runouts[index]
				if remaining < due_ms or (remaining == due_ms and due_runout < 0):
					due_line = line
					due_ms = remaining
					due_runout = index
			if line.fade_ticks >= 0 and line.fade_next_ms < due_ms:
				due_line = line
				due_ms = line.fade_next_ms
				due_runout = -1
		if due_line == null or due_ms > left:
			_elapse(left)
			return
		var step_ms: float = maxf(due_ms, 0.0)
		_elapse(step_ms)
		left -= step_ms
		if due_runout >= 0:
			due_line.runouts.remove_at(due_runout)
			_time_run_out(due_line)
		else:
			_kill_tick(due_line)


## The text colour of a user line (MessageColor.getTextColor, ctf/MessageColor.as:40-58, not a spectator).
static func text_color(team: String, team_only: bool) -> Color:
	if not team_only:
		return TEXT_COLOR_ALL
	match team:
		"blue":
			return TEXT_COLOR_TEAM_BLUE
		"red":
			return TEXT_COLOR_TEAM_RED
	return TEXT_COLOR_TEAM_NONE


## The Flash container's `height`: from the top of the first shown line to the bottom of the last.
func get_container_height() -> float:
	if _shown.is_empty():
		return 0.0
	var top: float = INF
	var bottom: float = -INF
	for line: ChatLine in _shown:
		var box: Rect2 = line.bounds()
		top = minf(top, line.y + box.position.y)
		bottom = maxf(bottom, line.y + box.end.y)
	return bottom - top


# --- Read-only accessors (tools) -------------------------------------------------------------------------------------

## The number of lines on screen.
func get_line_count() -> int:
	return _shown.size()


## The shown line's plain texts: `["<username>:", "<message>"]` (the message as sent, without the ported "\n") or
## `["<system text>"]`.
func get_line_texts(index: int) -> PackedStringArray:
	if not _has_line(index):
		return PackedStringArray()
	var line: ChatLine = _shown[index]
	if line.is_system:
		return PackedStringArray([line.body.text])
	return PackedStringArray([line.username + NAME_SUFFIX, line.message])


func get_line_alpha(index: int) -> float:
	return _shown[index].alpha if _has_line(index) else -1.0


## The shown line's Flash box in the coordinates of this output's parent (the BattleChat, i.e. the HUD stage).
func get_line_rect(index: int) -> Rect2:
	if not _has_line(index):
		return Rect2()
	var line: ChatLine = _shown[index]
	var box: Rect2 = line.bounds()
	return Rect2(position + Vector2(box.position.x, line.y + box.position.y), box.size)


## The shown line's child boxes in the line's own coordinates, by FIELD_* key: rank_box, rank_icon, name and text for a
## user line; system for a system line.
func get_line_fields(index: int) -> Dictionary[String, Rect2]:
	if not _has_line(index):
		return {}
	return _shown[index].fields.duplicate()


## The colour of the shown line's [param child]-th Label (a user line: 0 the name, 1 the text; a system line: 0).
func get_line_text_color(index: int, child: int) -> Color:
	if not _has_line(index):
		return Color.TRANSPARENT
	var labels: Array[Node] = _shown[index].group.find_children("*", "Label", false, false)
	if child < 0 or child >= labels.size():
		return Color.TRANSPARENT
	return (labels[child] as Label).get_theme_color("font_color")


func is_line_live(index: int) -> bool:
	return _has_line(index) and _shown[index].live


func is_line_stopped(index: int) -> bool:
	return _has_line(index) and _shown[index].stopped


func get_buffer_size() -> int:
	return _buffer.size()


func is_minimized() -> bool:
	return _minimized


# --- Internals -----------------------------------------------------------------------------------------------------

func _has_line(index: int) -> bool:
	return index >= 0 and index < _shown.size()


func _new_line() -> ChatLine:
	var line: ChatLine = ChatLine.new()
	line.group = CanvasGroup.new()
	line.group.name = "ChatLine"
	line.group.material = _glow
	return line


## A Flash Label (ENT controls/Label.as): MyriadPro 12, its field's top-left at [param field_origin], drawn 2 px inside.
## Translated in code, never by the engine (the name and the message are data).
func _new_label(line: ChatLine, node_name: String, color: Color, field_origin: Vector2) -> Label:
	var label: Label = Label.new()
	label.name = node_name
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_font_override("font", BattleActionFeed.FONT)
	label.add_theme_font_size_override("font_size", BattleActionFeed.FONT_SIZE)
	label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	label.add_theme_color_override("font_color", color)
	# Godot's default is 3 px; Flash stacks lines at ascent + descent.
	label.add_theme_constant_override("line_spacing", 0)
	label.position = field_origin + Vector2(BattleActionFeed.TEXT_GUTTER, BattleActionFeed.TEXT_GUTTER)
	line.group.add_child(label)
	return label


## A word-wrapped field [param field_width] px wide (multiline + wordWrap, BattleChatLine.as:59-60,
## BattleChatSystemLine.as:19-20): the label is the field minus the gutters, then the text is set.
func _wrap_label(label: Label, field_width: int, shown_text: String) -> void:
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size = Vector2(float(field_width) - 2.0 * BattleActionFeed.TEXT_GUTTER, 0.0)
	label.text = shown_text


## The wrapped field's autosized height: `line_count × ceil(font height) + 4` (a trailing "\n" counts as a line, as a
## Flash TextField's autosize is assumed to count it, A33). Needs the line in the tree.
func _measure(line: ChatLine) -> void:
	var key: String = FIELD_SYSTEM if line.is_system else FIELD_TEXT
	var field: Rect2 = line.fields[key]
	field.size.y = float(line.body.get_line_count()) * ceilf(BattleActionFeed.FONT.get_height(BattleActionFeed.FONT_SIZE)) \
			+ 2.0 * BattleActionFeed.TEXT_GUTTER
	line.fields[key] = field
	line.measured = true


## `addToBuffer` (BattleChatOutput.as:165-172).
func _add_to_buffer(line: ChatLine) -> void:
	_buffer.append(line)
	line.buffered = true
	if _buffer.size() > MAX_MESSAGES:
		var dropped: ChatLine = _buffer.pop_front()
		dropped.buffered = false
		_release_if_orphan(dropped)


## `removeFirsLineIfNeeded` (BattleChatOutput.as:157-163): minimised with more than 5 shown (so up to 6 show, A34), or
## maximised with 100.
func _remove_first_if_needed() -> void:
	if (_minimized and _shown.size() > MIN_MESSAGES) or (not _minimized and _shown.size() >= MAX_MESSAGES):
		shift()


## `pushBack` (MessageContainer.as:56-60): under the others at `int(container height + 3)`, the first at 0.
func _push_back(line: ChatLine) -> void:
	line.y = 0.0 if _shown.is_empty() else float(int(get_container_height() + MESSAGE_SPACING))
	_shown.append(line)
	line.shown = true
	add_child(line.group)
	if not line.measured:
		_measure(line)
	_place(line)
	_on_shown(line)


## `pushFront` (MessageContainer.as:42-54): at y 0 and alpha 1 on top; the others move down by `int(its height + 3)`.
func _push_front(line: ChatLine) -> void:
	line.y = 0.0
	_set_alpha(line, 1.0)
	_shown.insert(0, line)
	line.shown = true
	add_child(line.group)
	move_child(line.group, 0)
	if not line.measured:
		_measure(line)
	_place(line)
	var push: float = float(int(line.height() + MESSAGE_SPACING))
	for index: int in range(1, _shown.size()):
		_shown[index].y += push
		_place(_shown[index])
	_on_shown(line)


func _place(line: ChatLine) -> void:
	line.group.position = Vector2(0.0, line.y)


## A line that neither the container nor the buffer holds any more is gone for good.
func _release_if_orphan(line: ChatLine) -> void:
	if not line.shown and not line.buffered and is_instance_valid(line.group):
		line.group.queue_free()


## Every line whose clock can still matter: the buffer and whatever is shown.
func _timed_lines() -> Array[ChatLine]:
	var lines: Array[ChatLine] = _buffer.duplicate()
	for line: ChatLine in _shown:
		if not line.buffered:
			lines.append(line)
	return lines


func _elapse(ms: float) -> void:
	if ms <= 0.0:
		return
	for line: ChatLine in _timed_lines():
		for index: int in range(line.runouts.size()):
			line.runouts[index] -= ms
		if line.fade_ticks >= 0:
			line.fade_next_ms -= ms


func _set_alpha(line: ChatLine, value: float) -> void:
	line.alpha = value
	line.group.self_modulate.a = value


## MessageLine ADDED_TO_STAGE → `setTimeout(timeRunOut, LIFE_TIME)` while the listener is on (:31, :55-58).
func _on_shown(line: ChatLine) -> void:
	if line.armed:
		line.runouts.append(LIFE_TIME_MS)


## MessageLine.timeRunOut (:60-67).
func _time_run_out(line: ChatLine) -> void:
	line.run_out = true
	if not line.stopped:
		_kill_self(line)


## MessageLine.killSelf (:69-75): a new Timer(50, 20); a running one is restarted (A41).
func _kill_self(line: ChatLine) -> void:
	line.fade_ticks = 0
	line.fade_next_ms = FADE_TICK_MS


## MessageLine.onKillTimer (:77-88) and, after the 20th tick, onKillComplete (:90-95) with the output's killLine
## (BattleChatOutput.as:148-155): minimised, a line still shown shifts the OLDEST line.
func _kill_tick(line: ChatLine) -> void:
	if line.stopped:
		line.fade_ticks = -1
		_set_alpha(line, 1.0)
		return
	# snappedf keeps twenty 0.05 steps from drifting off 0 in float.
	_set_alpha(line, snappedf(maxf(line.alpha - FADE_STEP, 0.0), 0.0001))
	line.fade_ticks += 1
	if line.fade_ticks < FADE_TICKS:
		line.fade_next_ms += FADE_TICK_MS
		return
	line.fade_ticks = -1
	line.live = false
	line.armed = false
	if line.kill_listener:
		line.kill_listener = false
		if _minimized and line.shown:
			shift()


## MessageLine.killStop (:34-39).
func _kill_stop(line: ChatLine) -> void:
	_set_alpha(line, 1.0)
	line.armed = false
	line.stopped = true


## MessageLine.killStart (:41-48).
func _kill_start(line: ChatLine) -> void:
	line.stopped = false
	if line.run_out:
		_kill_self(line)


## Language change (CONVENTIONS rule 8): every system line's text is re-read from ChatSystemText, in place, keeping its
## §6.4 state; then the shown lines are stacked again from y 0. User lines hold no translated text.
func _refresh_texts() -> void:
	var changed: bool = false
	for line: ChatLine in _timed_lines():
		if not line.is_system:
			continue
		line.body.text = ChatSystemText.text_for(line.code, line.fallback, true)
		line.measured = false
		changed = true
		if line.shown:
			_measure(line)
	if not changed:
		return
	var restacked: Array[ChatLine] = _shown.duplicate()
	_shown.clear()
	for line: ChatLine in restacked:
		line.y = 0.0 if _shown.is_empty() else float(int(get_container_height() + MESSAGE_SPACING))
		_shown.append(line)
		_place(line)
