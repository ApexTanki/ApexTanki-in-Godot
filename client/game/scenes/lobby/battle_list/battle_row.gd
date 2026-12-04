class_name BattleRow
extends Button
## Native 20 px ViewBattleList row with the original counter MovieClip frames.
##
## WHAT A ROW SAYS — LEFT: the battle's NAME, RIGHT: its MAP, exactly as the original list prints them
## (ViewBattleList.as:448-461 draws `gamename` on the left and the right-aligned `nmap` on the right;
## BattleSelectModel.as:362 feeds them `battle.name` and the map's name). The name is what the host
## typed into the create form, or "<map> <MODE>" when they typed nothing (PROTOCOL.md → Battle.name);
## the map is the map's localized name and the battle's THEME — "Sandbox Autumn" — the same caption the map
## panel prints, followed by a moon badge when the battle is in night mode and nothing when it is not.
## The theme and the night flag come from the battle record the server publishes (PROTOCOL.md → Battle.theme /
## .night), not from the map catalog, so every player sees the same row for the same battle.
##
## A record with NO name (a server that predates the field) keeps the row it always had: the map caption on
## the left and the mode on the right, so nothing is ever blank and the map is never printed twice.
##
## BATTLE SETTINGS (owner request of 2026-09-24: TankiVerse parity, docs/BATTLE_SPEC.md §8.8), from the reference row
## renderer `myIcon` (ViewBattleList.as:419-470):
##   - a battle whose rank range does not hold this player's rank is drawn GREY — ink 0xB1B1B1, 0x585858 when selected —
##     instead of green 0x59FF32 / the selected dark green (`tf.color`, :447, :457; accessibility from
##     BattleSelectModel.as:360-362);
##   - a "No-supplies" (PRO) battle carries the `PaydIcon` left of its name, frame 1 / 2 selected / 3 grey / 4 grey
##     selected (:434-443; the reference feeds `battle.paid` to that slot, BattleSelectModel.as:362).

## `tf.color` of the reference row (ViewBattleList.as:447, :457): green `5898034` (0x59FF32) for a battle the player may
## join, 0xB1B1B1 for one outside their rank; selected, `TankWindowInner.GREEN` (the target's 0x0c220d) and 0x585858.
const INK_OPEN: Color = Color(0.349, 1.0, 0.196, 1.0)
const INK_OPEN_SELECTED: Color = Color(0.047, 0.133, 0.051, 1.0)
const INK_CLOSED: Color = Color(0.694, 0.694, 0.694, 1.0)
const INK_CLOSED_SELECTED: Color = Color(0.345, 0.345, 0.345, 1.0)
## Where the PaydIcon (10 x 10) sits: 10 px left of the name, as the reference's icon at x -2 sits before its text at
## x 8, and 4 px down (its y 3 against the text's y -1).
const PRO_ICON_POSITION: Vector2 = Vector2(6.0, 4.0)

signal selected(battle_id: String)

var battle_id: String = ""
var _battle: Dictionary = {}
var _counter_art: Array[Texture2D] = []
## Whether this player's rank lets them into the battle (AppState.battle_allows_own_rank).
var _accessible: bool = true

@onready var _name_label: Label = %NameLabel
@onready var _map_name_label: Label = %MapNameLabel
@onready var _night_icon: TextureRect = %NightIcon
@onready var _players_label: Label = %PlayersLabel
@onready var _red_count: Label = %RedCount
@onready var _blue_count: Label = %BlueCount
@onready var _dm_count: Label = %DmCount


func _ready() -> void:
	pressed.connect(_on_pressed)
	EventBus.map_catalog_updated.connect(_on_map_catalog_updated)
	%ModeIcon.hide()
	if not _battle.is_empty():
		_render()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_render()


func bind(battle: Dictionary) -> void:
	_battle = battle
	battle_id = str(battle.get("id", ""))
	if is_node_ready():
		_render()


func set_selected(value: bool) -> void:
	set_pressed_no_signal(value)
	if is_node_ready():
		_update_color()


func _on_pressed() -> void:
	set_pressed_no_signal(true)
	_update_color()
	selected.emit(battle_id)


func _on_map_catalog_updated(_maps: Array) -> void:
	_render()


func _render() -> void:
	var mode: String = str(_battle.get("mode", "")).to_upper()
	var night: bool = bool(_battle.get("night", false))
	var map_info: Dictionary = AppState.find_map(str(_battle.get("mapId", "")))
	# "Sandbox Autumn". A battle the catalog has no entry for still shows the map name the server sent, and
	# a battle with no theme (an older record, or a tool) shows just the map's name.
	var map_caption: String = MapPreviews.battle_map_caption(_battle, map_info)
	var battle_name: String = MapPreviews.battle_name(_battle)
	if battle_name.is_empty():
		# No name on the record: the row this list always drew, map on the left and the mode on the right.
		_name_label.text = map_caption
		_map_name_label.text = tr("MODE_" + mode) if not mode.is_empty() else ""
	else:
		_name_label.text = battle_name
		_map_name_label.text = map_caption
	# The badge is the whole of how night mode shows here: no badge means a daytime battle, and a badge
	# whose .svg is not imported yet leaves the slot empty rather than erroring.
	var night_texture: Texture2D = MapPreviews.night_icon() if night else null
	_night_icon.texture = night_texture
	_night_icon.visible = night_texture != null
	var red: int = _count_players("red")
	var blue: int = _count_players("blue")
	var capacity: int = int(_battle.get("maxPlayers", 0))
	var dm: bool = mode == "DM"
	_red_count.visible = not dm
	_blue_count.visible = not dm
	_dm_count.visible = dm
	_red_count.text = str(red)
	_blue_count.text = str(blue)
	_blue_count.offset_left = 27
	_blue_count.offset_right = 52
	_dm_count.offset_right = 52
	_dm_count.text = str(red + blue)
	_players_label.text = "%d/%d" % [red + blue, capacity]
	_counter_art.clear()
	if dm:
		_counter_art.append(ClassicSkin.texture("assets.cellrenderer.battlelist.Abris@%d" % (2 if red + blue < capacity else 1)))
	else:
		var side_capacity: int = maxi(floori(capacity * 0.5), 1)
		_counter_art.append(ClassicSkin.texture("assets.cellrenderer.battlelist.Abris@%d" % (5 if red < side_capacity else 3)))
		_counter_art.append(ClassicSkin.texture("assets.cellrenderer.battlelist.Abris@%d" % (6 if blue < side_capacity else 4)))
	tooltip_text = tr("MODE_" + mode) + " · " + _players_label.text
	if night:
		tooltip_text += " · " + tr("MAP_NIGHT_MODE")
	_accessible = AppState.battle_allows_own_rank(_battle)
	_update_color()
	queue_redraw()


func _update_color() -> void:
	var ink: Color
	if _accessible:
		ink = INK_OPEN_SELECTED if button_pressed else INK_OPEN
	else:
		ink = INK_CLOSED_SELECTED if button_pressed else INK_CLOSED
	_name_label.add_theme_color_override("font_color", ink)
	_map_name_label.add_theme_color_override("font_color", ink)
	queue_redraw()


## Whether the row is drawn as open to this player's rank (read by checks).
func is_accessible() -> bool:
	return _accessible


func _draw() -> void:
	if bool(_battle.get("proBattle", false)):
		var frame: int = (2 if button_pressed else 1) if _accessible else (4 if button_pressed else 3)
		var pro_icon: Texture2D = ClassicSkin.texture("assets.cellrenderer.battlelist.PaydIcon@%d" % frame)
		if pro_icon != null:
			draw_texture(pro_icon, PRO_ICON_POSITION)
	var counter_x: float = floorf(size.x * 0.55)
	for index: int in range(_counter_art.size()):
		var art: Texture2D = _counter_art[index]
		if art != null:
			# FFDec exports a common 53x14 canvas; team frames occupy its left27/26 pixels.
			draw_texture(art, Vector2(counter_x + index * 27, 3))


func _count_players(key: String) -> int:
	var members: Variant = _battle.get(key, [])
	return members.size() if members is Array else 0
