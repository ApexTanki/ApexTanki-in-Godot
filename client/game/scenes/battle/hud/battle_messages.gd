class_name BattleMessages
extends Control
## The battle's centre message lines: a port of client-main
## alternativa/tanks/models/battlefield/BattlefieldMessages.as (the component, its Message class and the two states),
## built by BattlefieldModel.as:649 as `new BattlefieldMessages(3, 18, 18)` — at most three lines of 18 px bold text,
## one under the other 18 px apart, the newest at the bottom, the oldest dropped when a fourth arrives — and placed at
## x = stage width / 2, y = 40 (BattlefieldModel.as:568-575). The owner's screenshot of 2026-09-24 ("Mirze has taken our
## flag", yellow, dark glow, centred under the top panel) is this component.
##
## Lines are plain text: no icon, no background, the colour of the event, and one black glow over the whole container
## (flash_glow.gdshader on the CanvasGroup), so a line's glow fades with the line exactly as in Flash. Each line runs
## the reference's five states on REAL time — fade in 100 ms, hold 2 000 ms, fade to 0.6 in 300 ms, hold 5 000 ms, fade
## out 300 ms — decision N2 (client-main advanced them by frame processing time x 10, BattlefieldModel.as:1493/1510,
## a clock that depends on CPU load; recorded as a deviation in docs/BATTLE_HUD_SPEC.md).
##
## Text is resolved when a line is added, as the reference does; a line lives 7.7 s at most, so a locale switch leaves
## the visible lines as they are and the next line is in the new language (CONVENTIONS rule 8 has nothing to refresh:
## this node holds no key of its own).
##
## Pure presentation: no EventBus connection, no timer or tween that could outlive it. It is a child of the battle's
## %Hud, hidden with it (loading, dialogs), and freed with the battle screen — the reference removes it and nulls it in
## BattlefieldModel.objectUnloaded (:751-753). BattleNotifications decides what reaches it.

## BattlefieldModel.as:649 — `BattlefieldMessages(maxMessages = 3, fontSize = 18, verticalInterval = 18)`.
const MAX_MESSAGES: int = 3
const FONT_SIZE: int = 18
const VERTICAL_INTERVAL: float = 18.0
## BattlefieldModel.as:573 — `messages.y = 40`. Decision N3 keeps the reference's gap between the top panel and the first
## line: the reference panel (MainPanel.as:47, y = 3) is drawn over stage rows 3..28 in the owner's screenshot, and the
## target's TopBar art covers exactly the same rows 3..28 at native pixels (measured in the 1600x900 battle render), so
## the 11 px gap from the panel's bottom edge (29) to the container (40) gives the same y = 40 here.
const TOP: float = 40.0
## Flash TextField's 2 px gutter on every side: `label.x = -0.5 * label.width` (BattlefieldMessages.as:42) centres the
## text itself, and the text sits 2 px below the field's top — baseline 40 + 2 + ascent 16 = 58, the baseline measured in
## the owner's screenshot.
const TEXT_GUTTER: float = 2.0
## The bold Myriad Pro cut the reference embeds (TanksFonts_Arabic_MyriadPro, the font Flash resolves `bold = true` to;
## the glyph offsets of the owner's screenshot match this cut, not the regular one — research note notifications.md
## §1.2). `label.size = 18; label.bold = true` (BattlefieldMessages.as:128-129).
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadProArabic.ttf")
const GLOW_SHADER: Shader = preload("res://scenes/battle/hud/flash_glow.gdshader")
## GlowFilter(0x000000, 1, 6, 6) with Flash's default strength 2 (BattlefieldMessages.as:29).
const GLOW_COLOR: Color = Color(0.0, 0.0, 0.0, 1.0)
const GLOW_BLUR: Vector2 = Vector2(6.0, 6.0)
const GLOW_STRENGTH: float = 2.0

## Message's constants (BattlefieldMessages.as:114-118), in milliseconds.
const FLASH_MS: float = 100.0
const LIFE_TIME1_MS: float = 2000.0
const FADE_MS: float = 300.0
const LIFE_TIME2_MS: float = 5000.0
const DIM_ALPHA: float = 0.6

## The reference colours (client-main CTFModel.as:68-71, DOMModel.as:196/215, BattleController.as:1001).
const POSITIVE: Color = Color8(0, 255, 0) ## 0x00FF00: good news for the viewer's team.
const NEGATIVE: Color = Color8(255, 255, 0) ## 0xFFFF00: bad news for the viewer's team.
const TEAM_BLUE: Color = Color8(71, 151, 255) ## 0x4797FF (4691967).
const TEAM_RED: Color = Color8(240, 52, 22) ## 0xF03416 (15741974).
const ORANGE: Color = Color8(255, 165, 0) ## 0xFFA500 (16753920): gold box lines.

## The five states of one line (Message:127): [kind, duration ms, alpha from, alpha to]; a NORMAL state holds.
const _ALPHA: int = 0
const _NORMAL: int = 1
const STATES: Array[Array] = [
	[_ALPHA, FLASH_MS, 0.0, 1.0],
	[_NORMAL, LIFE_TIME1_MS, 1.0, 1.0],
	[_ALPHA, FADE_MS, 1.0, DIM_ALPHA],
	[_NORMAL, LIFE_TIME2_MS, DIM_ALPHA, DIM_ALPHA],
	[_ALPHA, FADE_MS, DIM_ALPHA, 0.0],
]

## One line on screen: the reference's Message.
class Line:
	extends RefCounted
	var label: Label
	var state: int = 0
	var time_left: float = 0.0
	var is_dead: bool = false

	## Message.update (BattlefieldMessages.as:139-157) with StateAlpha / StateNormal (:169-237) folded in: a state
	## reports "over" on the update AFTER its time ran out, and the next state starts there without the leftover.
	func update(delta_ms: float) -> void:
		if is_dead:
			return
		var spec: Array = STATES[state]
		if time_left <= 0.0:
			state += 1
			if state == STATES.size():
				is_dead = true
			else:
				start_state()
			return
		time_left -= delta_ms
		if int(spec[0]) == _ALPHA:
			time_left = maxf(time_left, 0.0)
			var from: float = spec[2]
			var to: float = spec[3]
			label.modulate.a = to - (to - from) * time_left / float(spec[1])

	## State.init(): an alpha state starts at its first alpha, and every state starts with its whole duration.
	func start_state() -> void:
		var spec: Array = STATES[state]
		time_left = float(spec[1])
		if int(spec[0]) == _ALPHA:
			label.modulate.a = float(spec[2])

var _group: CanvasGroup
var _lines: Array[Line] = []
## Labels of lines that ended, reused by the next line (the reference pools its Message objects, :81-102). They stay
## children of the group, hidden, so they are freed with it.
var _pool: Array[Label] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_group = CanvasGroup.new()
	_group.name = "Glow"
	var glow: ShaderMaterial = ShaderMaterial.new()
	glow.shader = GLOW_SHADER
	glow.set_shader_parameter("glow_color", GLOW_COLOR)
	glow.set_shader_parameter("blur", GLOW_BLUR)
	glow.set_shader_parameter("strength", GLOW_STRENGTH)
	_group.material = glow
	add_child(_group)
	resized.connect(_place)
	_place()
	set_process(not _lines.is_empty())


func _process(delta: float) -> void:
	if not _lines.is_empty():
		advance(delta * 1000.0)


## BattlefieldMessages.addMessage (:32-45): a full stack loses its oldest line first; the new one goes to the bottom,
## centred on the container's x.
func add_message(color: Color, text: String) -> void:
	if text.is_empty():
		return
	if _lines.size() == MAX_MESSAGES:
		_remove_line(0)
	var line: Line = Line.new()
	line.label = _take_label()
	line.label.text = text
	line.label.add_theme_color_override("font_color", color)
	line.label.reset_size()
	var width: float = FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
	line.label.position = Vector2(-roundf(width * 0.5), VERTICAL_INTERVAL * _lines.size() + TEXT_GUTTER)
	line.start_state()
	_lines.append(line)
	set_process(true)


## BattlefieldMessages.update (:47-65): a dead line is removed (the lines under it move up), the others advance.
func advance(delta_ms: float) -> void:
	var index: int = 0
	while index < _lines.size():
		var line: Line = _lines[index]
		if line.is_dead:
			_remove_line(index)
			continue
		line.update(delta_ms)
		index += 1
	if _lines.is_empty():
		set_process(false)


## Every line gone at once. The reference never clears (not on respawn, not on a round restart); tools use it.
func clear() -> void:
	while not _lines.is_empty():
		_remove_line(0)
	set_process(false)


# --- Read-only accessors (tools/battle_messages_check.gd) ------------------------------------------------------------

func get_line_texts() -> PackedStringArray:
	var texts: PackedStringArray = PackedStringArray()
	for line: Line in _lines:
		texts.append(line.label.text)
	return texts


func get_line_count() -> int:
	return _lines.size()


func get_line_label(index: int) -> Label:
	return _lines[index].label if index >= 0 and index < _lines.size() else null


func get_line_alpha(index: int) -> float:
	return _lines[index].label.modulate.a if index >= 0 and index < _lines.size() else -1.0


func get_line_color(index: int) -> Color:
	var label: Label = get_line_label(index)
	return label.get_theme_color("font_color") if label != null else Color.TRANSPARENT


## Where the container sits on screen: the stage's horizontal centre, TOP pixels down.
func get_origin() -> Vector2:
	return _group.position if _group != null else Vector2.ZERO


# --- What a synchronized event says (BattleNotifications calls these) ------------------------------------------------

## The line one objective event shows, `{ "color": Color, "text": String }`, or {} for "no line". [param own_team] is
## the viewer's team ("red" | "blue"), [param player_name] the actor's name ("" = unknown). The target's events carry
## the reference's facts (docs/OBJECTIVE_MODES.md): `team` is the flag's team, except `flag_captured`, where it is the
## scoring team, and the capturing / losing team for the two point kinds.
##
## CTF (client-main CTFModel.as:188-397, texts initMessages :634-648): the line is the actor's name + " " + the viewer's
## perspective text — POSITIVE when the news is good for the viewer's team, NEGATIVE otherwise — and it is skipped when
## the actor is unknown (`carrierData != null` :205, :257, :316, :369). An automatic return names nobody. The viewer
## always has a tank in the target (the reference's spectator branch, :211-231, is not ported: there is no spectator).
## CP (DOMModel.as:193-230): "Blue captured the point A" in the capturing team's colour, "Blue lost control of the point
## A" in the OTHER team's colour, the same for every viewer. Round start and end: nothing — the reference shows no centre
## line for either (decision N6).
static func objective_line(event: Dictionary, own_team: String, player_name: String) -> Dictionary:
	var kind: String = str(event.get("kind", ""))
	var team: String = str(event.get("team", "")).to_lower()
	match kind:
		"point_captured", "point_lost":
			if team not in ["red", "blue"]:
				return {}
			var point: String = str(event.get("pointId", ""))
			var key: String = "BATTLE_MSG_CP_%s_%s" % ["CAPTURED" if kind == "point_captured" else "LOST", team.to_upper()]
			var color: Color = TEAM_BLUE if team == "blue" else TEAM_RED
			if kind == "point_lost":
				color = TEAM_RED if team == "blue" else TEAM_BLUE
			return {"color": color, "text": TranslationServer.translate(key).format({"point": point})}
		"flag_taken", "flag_dropped", "flag_returned", "flag_captured":
			var own: String = own_team.to_lower()
			if own not in ["red", "blue"] or team not in ["red", "blue"]:
				return {}
			var ours: bool = team == own
			if kind == "flag_returned" and str(event.get("playerId", "")).is_empty():
				return {"color": POSITIVE if ours else NEGATIVE,
					"text": TranslationServer.translate("BATTLE_MSG_CTF_OUR_FLAG_RETURNED" if ours
						else "BATTLE_MSG_CTF_ENEMY_FLAG_RETURNED")}
			if player_name.is_empty():
				return {}
			var perspective: Dictionary = flag_perspective(kind, ours)
			return {"color": perspective["color"], "text": player_name + " " + TranslationServer.translate(perspective["key"])}
	return {}


## The CTF text key and colour for one flag event from the viewer's side: `getFlagMessage(action, positive)`
## (CTFModel.as:655-659) over the four message pairs of initMessages (:639-642). [param ours] is "the event's team is
## the viewer's team" — the flag's team, or for `flag_captured` the scoring team. Shared with the action feed, which
## prints the same text after the actor's name.
static func flag_perspective(kind: String, ours: bool) -> Dictionary:
	match kind:
		"flag_taken":
			# Positive when the flag is the ENEMY's: somebody of ours took it (:203).
			return {"key": "BATTLE_MSG_CTF_GOT_ENEMY_FLAG", "color": POSITIVE} if not ours \
				else {"key": "BATTLE_MSG_CTF_GOT_OUR_FLAG", "color": NEGATIVE}
		"flag_dropped":
			return {"key": "BATTLE_MSG_CTF_LOST_OUR_FLAG", "color": POSITIVE} if ours \
				else {"key": "BATTLE_MSG_CTF_LOST_ENEMY_FLAG", "color": NEGATIVE}
		"flag_returned":
			return {"key": "BATTLE_MSG_CTF_RETURNED_OUR_FLAG", "color": POSITIVE} if ours \
				else {"key": "BATTLE_MSG_CTF_RETURNED_ENEMY_FLAG", "color": NEGATIVE}
		"flag_captured":
			return {"key": "BATTLE_MSG_CTF_CAPTURED_ENEMY_FLAG", "color": POSITIVE} if ours \
				else {"key": "BATTLE_MSG_CTF_CAPTURED_OUR_FLAG", "color": NEGATIVE}
	return {}


## The centre line of one `battle.notice` (docs/PROTOCOL.md), or {} when the kind has none:
## - `gold_soon`: "Gold box will be dropped soon", orange (BattleController.as:999-1004);
## - `gold_taken`: "<name> has taken the gold box", orange (StatisticsModel.as:383-388);
## - `gold_dropped`: "<name> dropped gold box", orange (StatisticsModel.as:375-381);
## - `equipment_changed`: none — the reference writes it to the battle log only (BattleController.as:1212);
## - `container_soon`: "Container will be dropped soon", orange, with the gold siren (owner request of 2026-10-14);
## - `container_taken`: "<name> has taken the container", orange, as `gold_taken` (owner request of 2026-10-14).
## A named kind with no name shows nothing.
static func notice_line(kind: String, player_name: String) -> Dictionary:
	match kind:
		"gold_soon":
			return {"color": ORANGE, "text": TranslationServer.translate("BATTLE_MSG_GOLD_SOON")}
		"gold_taken", "gold_dropped":
			if player_name.is_empty():
				return {}
			var key: String = "BATTLE_MSG_GOLD_TAKEN" if kind == "gold_taken" else "BATTLE_MSG_GOLD_DROPPED"
			return {"color": ORANGE, "text": player_name + " " + TranslationServer.translate(key)}
		"container_soon":
			return {"color": ORANGE, "text": TranslationServer.translate("BATTLE_MSG_CONTAINER_SOON")}
		"container_taken":
			if player_name.is_empty():
				return {}
			return {"color": ORANGE, "text": player_name + " " + TranslationServer.translate("BATTLE_MSG_CONTAINER_TAKEN")}
	return {}


# --- Internals -----------------------------------------------------------------------------------------------------

func _place() -> void:
	if _group != null:
		_group.position = Vector2(roundf(size.x * 0.5), TOP)


## BattlefieldMessages.removeMessage (:67-79): the line's label goes back to the pool and every later line moves up one
## interval at once, with no animation.
func _remove_line(index: int) -> void:
	var line: Line = _lines[index]
	line.label.visible = false
	_pool.append(line.label)
	_lines.remove_at(index)
	for later: int in range(index, _lines.size()):
		_lines[later].label.position.y -= VERTICAL_INTERVAL


func _take_label() -> Label:
	var label: Label
	if _pool.is_empty():
		label = Label.new()
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		label.add_theme_font_override("font", FONT)
		label.add_theme_font_size_override("font_size", FONT_SIZE)
		label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		_group.add_child(label)
	else:
		label = _pool.pop_back()
		label.visible = true
		# The newest line is drawn last, over the older ones, as addChild puts it on top in Flash.
		_group.move_child(label, -1)
	label.modulate = Color(1.0, 1.0, 1.0, 0.0)
	return label
