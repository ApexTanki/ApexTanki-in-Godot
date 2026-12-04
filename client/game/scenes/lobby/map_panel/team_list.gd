class_name TeamList
extends PanelContainer
## Original TeamListRenderer: native 20px rows over the colored TankWindowInner.
## Empty available slots are shown explicitly, as in the source client.

const TEAM_RED: String = "red"
const TEAM_BLUE: String = "blue"
const TEAM_DM: String = "dm"
const OWN_PLAYER_PREFIX: String = "★ "
const EMPTY_NAME: String = "—"
const ROW_HEIGHT: int = 20

## "red", "blue" or "dm": team title, or a neutral green player roster for free-for-all.
## Set from map_panel.tscn on each instance; re-applies live if changed after _ready().
@export var team: String = TEAM_RED:
	set(value):
		team = value
		if is_node_ready():
			_apply_team_style()
			_refresh_texts()

@onready var _title_label: Label = %TitleLabel
@onready var _names: ItemList = %Names

var _players: Array = []
var _capacity: int = 0
var _own_player_id: String = ""
var _row_skin: ClassicStyleBox
var _height_icon: ImageTexture


func _ready() -> void:
	# Selection is meaningless here: no focus, non-selectable rows, nothing selected after fill.
	_names.focus_mode = Control.FOCUS_NONE
	var transparent_icon: Image = Image.create(1, ROW_HEIGHT, false, Image.FORMAT_RGBA8)
	transparent_icon.fill(Color.TRANSPARENT)
	_height_icon = ImageTexture.create_from_image(transparent_icon)
	var clear: StyleBoxEmpty = StyleBoxEmpty.new()
	clear.content_margin_left = 10
	clear.content_margin_right = 4
	_names.add_theme_stylebox_override("panel", clear)
	for style: String in ["focus", "selected", "selected_focus", "cursor", "cursor_unfocused", "hovered"]:
		_names.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	_names.get_v_scroll_bar().value_changed.connect(_on_scroll_changed)
	resized.connect(queue_redraw)
	_apply_team_style()
	_render_names()
	_refresh_texts()


func _notification(what: int) -> void:
	# TRANSLATION_CHANGED is also delivered on ENTER_TREE, before @onready vars exist.
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_render_names()
		_refresh_texts()


## Replaces the roster.
## players: Array of PlayerRef dictionaries ({"id": String, "username": String}).
## capacity: slots in this team (battle.maxPlayers / 2), or the entire DM battle.
## own_player_id: this player's id ("" if unknown); the matching row is prefixed with "★ ".
func set_players(players: Array, capacity: int, own_player_id: String) -> void:
	_players = players.duplicate()
	_capacity = maxi(capacity, 0)
	_own_player_id = own_player_id
	if is_node_ready():
		_render_names()
		_refresh_texts()


func _render_names() -> void:
	_names.clear()
	for entry: Variant in _players:
		var display_name: String = EMPTY_NAME
		var is_own: bool = false
		if entry is Dictionary:
			var player: Dictionary = entry
			var player_id: String = _as_string(player.get("id", ""))
			display_name = _as_string(player.get("username", ""))
			if display_name.is_empty():
				display_name = player_id
			if display_name.is_empty():
				display_name = EMPTY_NAME
			is_own = not _own_player_id.is_empty() and player_id == _own_player_id
		if is_own:
			display_name = OWN_PLAYER_PREFIX + display_name
		# Third argument: selectable = false, so clicks never highlight a row.
		_names.add_item(display_name, _height_icon, false)
	for _empty_slot: int in range(_players.size(), _capacity):
		var index: int = _names.add_item(tr("MAP_SLOT_EMPTY"), _height_icon, false)
		_names.set_item_custom_fg_color(index, Color(1, 1, 1, 0.5))
	_names.deselect_all()
	queue_redraw()


func _refresh_texts() -> void:
	_title_label.text = "%s (%d/%d)" % [tr(_title_key()), _players.size(), _capacity]


func _title_key() -> String:
	if team == TEAM_DM:
		return "MAP_PLAYERS"
	return "MAP_TEAM_BLUE" if team == TEAM_BLUE else "MAP_TEAM_RED"


func _apply_team_style() -> void:
	_title_label.add_theme_color_override("font_color", Color.WHITE)
	var color_name: String = "green" if team == TEAM_DM else team
	var roster_style: ClassicStyleBox = ClassicSkin.inner_window(color_name)
	roster_style.set_content_margin_all(4)
	add_theme_stylebox_override("panel", roster_style)
	var row_state: String = "normal_UP"
	if team == TEAM_RED:
		row_state = "RED"
	elif team == TEAM_BLUE:
		row_state = "BLUE"
	_row_skin = ClassicSkin.strip("assets.cellrenderer.battlelist.cell_", row_state, 5)
	queue_redraw()


func _on_scroll_changed(_value: float) -> void:
	queue_redraw()


func _draw() -> void:
	if not is_node_ready() or _row_skin == null:
		return
	var scroll_offset: float = _names.get_v_scroll_bar().value
	var visible_width: float = maxf(0, size.x - 8)
	if _names.get_v_scroll_bar().visible:
		visible_width -= _names.get_v_scroll_bar().size.x
	for index: int in range(_names.item_count):
		var row_y: float = 4 + index * ROW_HEIGHT - scroll_offset
		if row_y + ROW_HEIGHT <= 4 or row_y >= size.y - 4:
			continue
		draw_style_box(_row_skin, Rect2(4, row_y, visible_width, ROW_HEIGHT))


static func _as_string(value: Variant) -> String:
	if value is String:
		var text_value: String = value
		return text_value
	return ""
