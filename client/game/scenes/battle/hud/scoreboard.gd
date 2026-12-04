class_name BattleScoreboard
extends Control
## The hold-Tab overlay (docs/BATTLE_HUD_SPEC.md §2 "Hold Tab").
##
## A dark rounded panel over the dimmed battle, a title bar with the map name and the mode ("Arena ·
## Summer · Deathmatch (DM)"), and the tables: **one** in deathmatch, **two side by side** in a team
## battle — red on the left, blue on the right, each with its own team-coloured caption, team score
## and header. Every table is sorted by Destroyed, the local player's row is marked, and the first
## column is the real ping the server measured for that player.
##
## It exists only inside the battle screen and is shown only while Tab is held — [BattleScreen] owns
## that key, because the overlay must never take input away from driving and must never stay up when
## the window loses focus. There is no Exit button on it for the same reason (§2).
##
## The roster is the battle this screen was opened for, as `AppState` caches it (PROTOCOL.md
## "Battle": `red` / `blue` of `PlayerRef`s, each carrying `pingMs`). Nothing is polled:
## [method render_battle] is called when the overlay opens and again on every `battle.upserted`
## while it is open.

const MODE_DM: String = "DM"
const TEAM_RED: String = "red"
const TEAM_BLUE: String = "blue"

## Minimum width of the panel with one table (deathmatch) and with two side by side. Both fit at
## 1280×720, which is the smallest supported window (docs/UI_SPEC.md).
const PANEL_WIDTH_SINGLE: int = 416
const PANEL_WIDTH_TEAMS: int = 466

@onready var _panel: PanelContainer = %Panel
@onready var _title_label: Label = %TitleLabel
@onready var _red_table: BattleScoreboardTable = %RedTable
@onready var _blue_table: BattleScoreboardTable = %BlueTable


func _ready() -> void:
	visible = false
	%NamePlate.add_theme_stylebox_override("panel", BattleResultStyle.make("BG", "GRAY", 4))
	_panel.item_rect_changed.connect(_place_nameplate)
	_red_table.set_team(TEAM_RED)
	_blue_table.set_team(TEAM_BLUE)
	_place_nameplate()


func _place_nameplate() -> void:
	%NamePlate.position = _panel.position - Vector2(0, 30)
	%NamePlate.size = Vector2(_panel.size.x, 25)


## Fills the tables from [param battle]. In deathmatch the two rosters are merged into the first
## table and the second one is hidden, which is the "one table in deathmatch" of the spec.
## [param title] is already translated (the map label the battle screen shows).
func render_battle(battle: Dictionary, mode: String, own_player_id: String, title: String) -> void:
	_title_label.text = title
	var red: Array = _read_array(battle, TEAM_RED)
	var blue: Array = _read_array(battle, TEAM_BLUE)
	if mode.strip_edges().to_upper() == MODE_DM:
		var everyone: Array = []
		everyone.append_array(red)
		everyone.append_array(blue)
		_red_table.set_team(BattleScoreboardTable.TEAM_ALL)
		_red_table.set_team_score(-1)
		_red_table.set_players(everyone, own_player_id)
		_blue_table.visible = false
		_panel.custom_minimum_size.x = PANEL_WIDTH_SINGLE
		return
	_red_table.set_team(TEAM_RED)
	_red_table.set_team_score(_read_score(battle, "redScore"))
	_red_table.set_players(red, own_player_id)
	_blue_table.set_team(TEAM_BLUE)
	_blue_table.set_team_score(_read_score(battle, "blueScore"))
	_blue_table.set_players(blue, own_player_id)
	_blue_table.visible = true
	_panel.custom_minimum_size.x = PANEL_WIDTH_TEAMS


## A team score the battle screen stamped on [param source] (`redScore` / `blueScore` of `battle.round.state`: TDM
## kills, CTF captures, CP points — objectives fix pass), or -1 when it carries none, which leaves the table on its own
## kills sum.
static func _read_score(source: Dictionary, key: String) -> int:
	var value: Variant = source.get(key)
	if value is int or value is float:
		return maxi(int(value), 0)
	return -1


static func _read_array(source: Dictionary, key: String) -> Array:
	var value: Variant = source.get(key)
	if value is Array:
		return value as Array
	return []

