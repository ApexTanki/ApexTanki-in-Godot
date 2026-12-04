class_name BattleActionFeed
extends Control
## The battle log at the top right of the screen: a port of client-main
## alternativa/tanks/models/battlefield/gui/statistics/messages/ — BattleMessages.as (placement), BattleMessagesOutput.as
## (at most 10 lines), UserActionOutputLine.as (a text line), UserActionImageLine.as (a kill line with the killer's weapon
## icon) — and of the shared alternativa/tanks/models/battlefield/common/MessageContainer.as (stacking, team colours) and
## MessageLine.as (glow, 30 s life, 1 s fade). StatisticsModel.as:203-204 builds it for every battle; its callers are
## logUserAction / logAction (StatisticsModel.as:355-403): joins and leaves (:249, :268), kills and self-destructs
## (TankModel.as:1058-1080), the CTF and CP action texts (CTFModel.as:209-392, DOMModel.as:195/214), the gold box
## (StatisticsModel.as:375-388) and "has changed equipment" (BattleController.as:1212).
##
## Layout, exactly as Flash computes it (a Sprite's `width` is the width of its children's bounds, measured from the
## left-most child, which here always sits at x = 4):
## - the output is at x = stage width, y = 50 (BattleMessages.as:34-38); every line is right-aligned at
##   `x = -line.width - 10` (BattleMessagesOutput.as:25/40), so its right edge lands at W - 6;
## - a new line goes under the others at `y = container.height + 3` (MessageContainer.pushMessage :66-71, spacing 3);
##   when more than 10 lines exist the oldest goes and the rest move up by its height + 3 (shiftMessages :34-52);
## - a text line: [rank icon at (4, 3)] [name at rank.x + rank.width - 3, team colour] [text at width + 4, white]
##   [rank icon + name of a target] (UserActionOutputLine.as:17-64);
## - a kill line: [rank at (4, 7)] [killer name at y 4] [" " spacer at width + 4] [28 px weapon icon at width - 2]
##   [victim rank at width + 8, y 7] [victim name at y 4] — the icon stands in for the word (UserActionImageLine.as:79-128).
## Labels are Flash TextFields: MyriadPro 12 px regular, 2 px gutter on every side (controls/Label.as:15-30).
##
## Each line lives 30 000 ms, then loses 0.05 alpha every 50 ms for 20 steps and is removed (MessageLine.as:15, :49-85),
## on real time as the reference's setTimeout / Timer are. Each line carries its own GlowFilter(0x000000, 0.8, 4, 4, 3)
## (MessageLine.as:18): one CanvasGroup per line with flash_glow.gdshader, faded as a whole with the line.
##
## Not ported: the name click that copies a nickname to the clipboard and the hover glow (MessageLine.as:86-95,
## UserActionOutputLine.as:65-68) — the battle HUD takes no mouse input in the target (mouse_filter IGNORE), so it can
## never steal a click from the battle. Premium rank art since the premium account port (owner request of 2026-10-25):
## a player whose `premium` is true gets `SmallRankIcon(rank, true)`. Flash's thickness /
## sharpness text tuning for names (thickness 50, UserActionOutputLine.as:23) has no Godot equivalent.
##
## Pure presentation, like BattleMessages: BattleNotifications decides what reaches it, and it is freed with the battle.

## BattleMessagesOutput.as:10.
const MAX_MESSAGES: int = 10
## MessageContainer.as:13.
const MESSAGE_SPACING: float = 3.0
## BattleMessages.as:37 — `output.y = 50`; :36 `output.x = stageWidth`.
const TOP: float = 50.0
## BattleMessagesOutput.as:25 — `line.x = -line.width - 10`.
const RIGHT_MARGIN: float = 10.0
## MessageLine.as:15 — `LIFE_TIME = 30000`, then `new Timer(50, 20)` taking 0.05 alpha per tick (:63-72).
const LIFE_TIME_MS: float = 30000.0
const FADE_TICK_MS: float = 50.0
const FADE_TICKS: int = 20
const FADE_STEP: float = 0.05
## MessageLine.as:18 — GlowFilter(color 0, alpha 0.8, blurX 4, blurY 4, strength 3).
const GLOW_COLOR: Color = Color(0.0, 0.0, 0.0, 0.8)
const GLOW_BLUR: Vector2 = Vector2(4.0, 4.0)
const GLOW_STRENGTH: float = 3.0
const GLOW_SHADER: Shader = preload("res://scenes/battle/hud/flash_glow.gdshader")
## controls/Label.as:15-29: "MyriadPro" (the regular cut, TanksFonts_MyriadProB_MyriadPro — the target's theme font), 12 px,
## white by default, with a 2 px TextField gutter.
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const FONT_SIZE: int = 12
const TEXT_GUTTER: float = 2.0
const TEXT_COLOR: Color = Color8(255, 255, 255)
## MessageContainer.getTeamFontColor (:9-11, :21-32): blue 4691967, red 15741974, anything else (a deathmatch player,
## BattleTeamType.NONE) 0x00FF00.
const NAME_BLUE: Color = Color8(71, 151, 255)
const NAME_RED: Color = Color8(240, 52, 22)
const NAME_NONE: Color = Color8(0, 255, 0)
## forms/ranks/SmallRankIcon.as: DefaultRanksBitmaps.smallRanks[rank - 1], 12 x 12 (ranks 1..31).
const RANK_ICON_SYMBOL: String = "forms.ranks.DefaultRanksBitmaps_bitmapSmallRank%02d"
const RANK_COUNT: int = 31
## UserActionImageLine.as:100-103, :122-125: a premium player's icon `x -= 2; y -= 2` (premium account, 2026-10-25).
const PREMIUM_RANK_SHIFT: Vector2 = Vector2(-2.0, -2.0)
## UserActionImageLine.as:21-75: the embedded weapon icons (28 x 28; terminator 26 x 26), in client/game/assets/legacy.
const WEAPON_ICON_PREFIX: String = "alternativa.tanks.models.battlefield.gui.statistics.messages.UserActionImageLine_"
## UserActionImageLine.createImage (:139-173): the first of these substrings found in the weapon id picks the icon —
## "fre" is freeze, "fire" and "flame" are the flamethrower (the target's firebird), "snowman" draws the hammer. The
## reference embeds striker.png but never selects it (a bug, decision P3): it is selected here, last, as "striker".
const WEAPON_ICON_RULES: Array[Array] = [
	["rail", "rail"], ["smoky", "smoky"], ["isida", "isida"], ["fre", "freeze"], ["shaft", "shaft"],
	["fire", "fire"], ["flame", "fire"], ["rico", "rico"], ["vulcan", "vulcan"], ["thunder", "thunder"],
	["twins", "twins"], ["mine", "mine"], ["hammer", "hammer"], ["snowman", "hammer"], ["terminator", "terminator"],
	["striker", "striker"],
]

## One line of the log: its own CanvasGroup (the MessageLine Sprite with its GlowFilter), the Flash bounds its
## children cover, and its clock.
class FeedLine:
	extends RefCounted
	var group: CanvasGroup
	var y: float = 0.0
	var left: float = INF
	var right: float = -INF
	var top: float = INF
	var bottom: float = -INF
	var age_ms: float = 0.0
	var alpha: float = 1.0
	var is_dead: bool = false
	## The plain texts of the line, in order (names and words), for tools.
	var texts: PackedStringArray = PackedStringArray()
	## The weapon icon's symbol ("" = none), for tools.
	var icon_symbol: String = ""

	## A Flash Sprite's `width`: the span of its children's bounds (0 with no child).
	func width() -> float:
		return 0.0 if right < left else right - left

	## A Flash Sprite's `height`.
	func height() -> float:
		return 0.0 if bottom < top else bottom - top

	func include(rect: Rect2) -> void:
		left = minf(left, rect.position.x)
		right = maxf(right, rect.end.x)
		top = minf(top, rect.position.y)
		bottom = maxf(bottom, rect.end.y)

var _lines: Array[FeedLine] = []
var _glow: ShaderMaterial


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glow = ShaderMaterial.new()
	_glow.shader = GLOW_SHADER
	_glow.set_shader_parameter("glow_color", GLOW_COLOR)
	_glow.set_shader_parameter("blur", GLOW_BLUR)
	_glow.set_shader_parameter("strength", GLOW_STRENGTH)
	resized.connect(_place_all)


func _process(delta: float) -> void:
	if not _lines.is_empty():
		advance(delta * 1000.0)


## A text line — `new UserActionOutputLine(source, action, target)` (UserActionOutputLine.as:17-64). [param source] and
## [param target] are players as `{ "name": String, "rank": int (1..31, 0 = unknown), "team": "red" | "blue" | "",
## "premium": bool (optional) }`,
## or {} for none (the reference's null UserStat).
func add_user_line(source: Dictionary, action_text: String, target: Dictionary = {}) -> void:
	var line: FeedLine = _new_line()
	if not source.is_empty():
		_add_player(line, source, 3.0, 0.0, 4.0)
	var label_x: float = line.width() + 4.0
	_add_label(line, action_text, TEXT_COLOR, Vector2(label_x, 0.0))
	if not target.is_empty():
		_add_player(line, target, 3.0, 0.0, line.width() + 4.0)
	_push(line)


## A kill line — `new UserActionImageLine(killer, weapon, victim)` (UserActionImageLine.as:79-128): the killer, a
## spacer, the weapon icon ([param weapon_id] is the killer's turret, or "mine"), the victim. No word: the icon is the
## verb. An unknown killer ({}) still gets the icon and the victim (the reference would fail on the null UserStat,
## StatisticsModel.as:393; decision P3).
func add_kill_line(killer: Dictionary, weapon_id: String, victim: Dictionary) -> void:
	var line: FeedLine = _new_line()
	if not killer.is_empty():
		_add_player(line, killer, 7.0, 4.0, 4.0)
	_add_label(line, " ", TEXT_COLOR, Vector2(line.width() + 4.0, 0.0))
	var symbol: String = weapon_icon_symbol(weapon_id)
	var icon: Texture2D = ClassicSkin.texture(symbol) if not symbol.is_empty() else null
	if icon != null:
		var image: TextureRect = TextureRect.new()
		image.texture = icon
		image.mouse_filter = Control.MOUSE_FILTER_IGNORE
		image.position = Vector2(line.width() - 2.0, 0.0)
		image.size = icon.get_size()
		line.group.add_child(image)
		line.include(Rect2(image.position, image.size))
		line.icon_symbol = symbol
	if not victim.is_empty():
		_add_player(line, victim, 7.0, 4.0, line.width() + 8.0)
	_push(line)


## MessageLine lifetime for every line, and BattleMessagesOutput.onKillLine for the ones that ended.
func advance(delta_ms: float) -> void:
	for line: FeedLine in _lines:
		line.age_ms += delta_ms
		if line.age_ms >= LIFE_TIME_MS:
			var ticks: int = mini(int(floorf((line.age_ms - LIFE_TIME_MS) / FADE_TICK_MS)), FADE_TICKS)
			line.alpha = maxf(1.0 - FADE_STEP * ticks, 0.0)
			line.group.self_modulate.a = line.alpha
			line.is_dead = ticks >= FADE_TICKS
	# onKillLine (BattleMessagesOutput.as:42-49) shifts the container's FIRST line: the lines age in order, so it is the
	# one that just ended.
	while not _lines.is_empty() and _lines[0].is_dead:
		_shift()


func clear() -> void:
	while not _lines.is_empty():
		_shift()


## Which embedded weapon icon a weapon id draws (UserActionImageLine.createImage :139-173), as a ClassicSkin symbol;
## "" when none matches.
static func weapon_icon_symbol(weapon_id: String) -> String:
	for rule: Array in WEAPON_ICON_RULES:
		if weapon_id.find(str(rule[0])) >= 0:
			return WEAPON_ICON_PREFIX + str(rule[1])
	return ""


static func name_color(team: String) -> Color:
	match team:
		"blue":
			return NAME_BLUE
		"red":
			return NAME_RED
	return NAME_NONE


# --- Read-only accessors (tools) -------------------------------------------------------------------------------------

func get_line_count() -> int:
	return _lines.size()


## The line's plain texts in order, e.g. ["Mirze", "joined"] or ["Mirze", " ", "Nika"] for a kill.
func get_line_texts(index: int) -> PackedStringArray:
	return _lines[index].texts if index >= 0 and index < _lines.size() else PackedStringArray()


## The line's own node (its CanvasGroup), for tools that look at its children.
func get_line_node(index: int) -> CanvasGroup:
	return _lines[index].group if index >= 0 and index < _lines.size() else null


func get_line_icon(index: int) -> String:
	return _lines[index].icon_symbol if index >= 0 and index < _lines.size() else ""


func get_line_alpha(index: int) -> float:
	return _lines[index].alpha if index >= 0 and index < _lines.size() else -1.0


## The line's box on screen: its left edge, its top and the Flash bounds size.
func get_line_rect(index: int) -> Rect2:
	if index < 0 or index >= _lines.size():
		return Rect2()
	var line: FeedLine = _lines[index]
	return Rect2(line.group.position + Vector2(line.left, line.top), Vector2(line.width(), line.height()))


## The colour of the line's [param child]-th Label (names and words, in order), for tools.
func get_line_text_color(index: int, child: int) -> Color:
	if index < 0 or index >= _lines.size():
		return Color.TRANSPARENT
	var labels: Array[Node] = _lines[index].group.find_children("*", "Label", false, false)
	return (labels[child] as Label).get_theme_color("font_color") if child >= 0 and child < labels.size() else Color.TRANSPARENT


# --- Internals -----------------------------------------------------------------------------------------------------

func _new_line() -> FeedLine:
	var line: FeedLine = FeedLine.new()
	line.group = CanvasGroup.new()
	line.group.material = _glow
	add_child(line.group)
	return line


## A player's rank icon and name, the way both line kinds place them: the icon at [param x] (or where the reference
## puts it), [param rank_y] down; the name 3 px into the icon's right edge (`rankIcon.x + rankIcon.width - 3`),
## [param name_y] down, in the team colour.
func _add_player(line: FeedLine, player: Dictionary, rank_y: float, name_y: float, x: float) -> void:
	var name_x: float = x
	var rank: int = int(player.get("rank", 0))
	var rank_icon: Texture2D = null
	# Premium account (owner request of 2026-10-25): `SmallRankIcon(rank, isPremium)`; the name is placed from the
	# icon's own width first, then a premium icon moves 2 px left and 2 px up (UserActionImageLine.as:89-125).
	var premium: bool = ClassicSkin.is_premium(player)
	if rank >= 1:
		rank_icon = ClassicSkin.small_rank_texture(clampi(rank, 1, RANK_COUNT), premium)
	if rank_icon != null:
		var icon: TextureRect = TextureRect.new()
		icon.texture = rank_icon
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.position = Vector2(x, rank_y) + (PREMIUM_RANK_SHIFT if premium else Vector2.ZERO)
		icon.size = rank_icon.get_size()
		line.group.add_child(icon)
		line.include(Rect2(icon.position, icon.size))
		name_x = x + rank_icon.get_width() - 3.0
	_add_label(line, str(player.get("name", "")), name_color(str(player.get("team", ""))), Vector2(name_x, name_y))


## A Flash Label at [param at] (its field's top-left): the field is the text plus the 2 px gutter on every side, and
## the text is drawn inside it.
func _add_label(line: FeedLine, text: String, color: Color, at: Vector2) -> void:
	var label: Label = Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_font_override("font", FONT)
	label.add_theme_font_size_override("font_size", FONT_SIZE)
	label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	label.add_theme_color_override("font_color", color)
	label.text = text
	label.position = at + Vector2(TEXT_GUTTER, TEXT_GUTTER)
	line.group.add_child(label)
	label.reset_size()
	line.include(Rect2(at, field_size(text)))
	line.texts.append(text)


## A Flash TextField's autosized box for one line of 12 px MyriadPro: text width and height plus the 2 px gutter on
## each side.
static func field_size(text: String) -> Vector2:
	var text_size: Vector2 = FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE)
	return Vector2(ceilf(text_size.x) + 2.0 * TEXT_GUTTER, ceilf(FONT.get_height(FONT_SIZE)) + 2.0 * TEXT_GUTTER)


## BattleMessagesOutput.addLine / addLineImage: pushMessage, then the overflow shift, then the right alignment.
func _push(line: FeedLine) -> void:
	# MessageContainer.pushMessage (:66-71): under everything already there, 3 px apart.
	line.y = 0.0 if _lines.is_empty() else float(int(_container_height() + MESSAGE_SPACING))
	_lines.append(line)
	if _lines.size() > MAX_MESSAGES:
		_shift()
	_place(line)


## MessageContainer.shiftMessages (:34-52): the first line goes, the others move up by `int(its height + its y + 3)`.
func _shift() -> void:
	var first: FeedLine = _lines.pop_front()
	var shift: float = float(int(first.height() + first.y + MESSAGE_SPACING))
	first.group.visible = false
	first.group.queue_free()
	for line: FeedLine in _lines:
		line.y -= shift
		_place(line)


## The container's Flash height: from the first line's top to the last line's bottom.
func _container_height() -> float:
	if _lines.is_empty():
		return 0.0
	var top: float = INF
	var bottom: float = -INF
	for line: FeedLine in _lines:
		top = minf(top, line.y + line.top)
		bottom = maxf(bottom, line.y + line.bottom)
	return bottom - top


## The line's Sprite origin at `x = -width - 10` from the stage's right edge and `y` under the output's 50 px. Its children
## keep their own x (the first at 4), so the right edge lands at W - 6 for every line the reference builds.
func _place(line: FeedLine) -> void:
	line.group.position = Vector2(size.x - line.width() - RIGHT_MARGIN, TOP + line.y)


func _place_all() -> void:
	for line: FeedLine in _lines:
		_place(line)
