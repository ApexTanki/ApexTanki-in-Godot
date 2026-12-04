class_name BattleListPanel
extends PanelContainer

## Lobby centre column: the live battle list with mode filters, single-row
## selection and the "Create" entry point. Talks to the rest of the app only
## through EventBus (and NetClient via CreateBattleDialog).
##
## THE FOUR MODE FILTERS work the way the original's do (ViewBattleList.as:70-73, 208-217): all four start
## OFF (grey), and "all off" means "show every battle". Switching one or more ON narrows the list to
## the battles of exactly those modes; switching them all off again brings every battle back. So the list
## opens showing everything, and a button is a way to narrow it, never a switch that has to be turned on
## before anything appears. (This list used to work the other way round: all four started pressed and a
## pressed button meant "shown".)
##
## Rows are kept sorted with the battles this player's rank may join FIRST, the reference's
## `sortOn(["accessible", "id"], [DESCENDING, DESCENDING])` (ViewBattleList.as:326), and by createdAtUtc
## ascending inside each group (ISO strings compare lexicographically) — the reference's id order is a
## random prefix, so creation order is kept as the tie-breaker (ASSUMPTION, docs/BATTLE_SPEC.md §8.7). A
## snapshot rebuilds every row; an upsert updates the existing row in place or inserts a new one at its
## sorted position; a profile change (the rank) re-sorts and re-colours them all.
##
## The creator's OWN new battle ("battle.created", EventBus.battle_created) is selected and its details
## open, as the reference selects `battleToSelect` (BattleSelectModel.as:367-371, :826; owner request of
## 2026-09-24: TankiVerse parity — it used to stay unselected). If a mode filter hides it, that mode's
## filter is switched on so the selected row is visible (ASSUMPTION: the reference selects it regardless).

const BATTLE_ROW_SCENE: PackedScene = preload("res://scenes/lobby/battle_list/battle_row.tscn")
const MODES: Array[String] = ["DM", "TDM", "CTF", "CP"]
const FILTER_ON_ALPHA: float = 1.0
const FILTER_OFF_ALPHA: float = 1.0

## Battle id -> Battle dictionary (PROTOCOL.md), mirrors the server state.
var _battles: Dictionary[String, Dictionary] = {}
## Battle id -> row node currently inside %Rows.
var _rows: Dictionary[String, BattleRow] = {}
## Mode string ("DM", ...) -> its filter toggle.
var _filters: Dictionary[String, TextureButton] = {}
## Id of the selected battle, "" when nothing is selected.
var _selected_id: String = ""

@onready var _scroll: ScrollContainer = %Scroll
@onready var _rows_box: VBoxContainer = %Rows
@onready var _empty_label: Label = %EmptyLabel
@onready var _dm_filter: TextureButton = %DmFilter
@onready var _tdm_filter: TextureButton = %TdmFilter
@onready var _ctf_filter: TextureButton = %CtfFilter
@onready var _cp_filter: TextureButton = %CpFilter
@onready var _create_button: Button = %CreateButton
@onready var _create_dialog: CreateBattleDialog = %CreateDialog


func _ready() -> void:
	ClassicSkin.apply_window(self, "BATTLE_LIST_HEADER")
	_filters["DM"] = _dm_filter
	_filters["TDM"] = _tdm_filter
	_filters["CTF"] = _ctf_filter
	_filters["CP"] = _cp_filter
	for mode: String in MODES:
		var filter_button: TextureButton = _filters[mode]
		filter_button.toggled.connect(_on_filter_toggled.bind(mode))
		_apply_filter_look(filter_button)

	_create_button.pressed.connect(_on_create_button_pressed)

	EventBus.battles_snapshot_received.connect(_on_event_bus_battles_snapshot_received)
	EventBus.battle_upserted.connect(_on_event_bus_battle_upserted)
	EventBus.battle_removed.connect(_on_event_bus_battle_removed)
	EventBus.battle_selected.connect(_on_event_bus_battle_selected)
	EventBus.battle_created.connect(_on_event_bus_battle_created)
	EventBus.profile_updated.connect(_on_event_bus_profile_updated)

	# A screen switch (lobby → garage → lobby) re-instantiates this panel while the socket
	# stays open, and the server sends battles.snapshot only once per connection. Rebuild
	# from the cache NetClient keeps in AppState. Membership does not implicitly select
	# a row: the details panel opens only for the player's explicit selection.
	if not AppState.battles.is_empty():
		_on_event_bus_battles_snapshot_received(AppState.battles)

	_refresh_visibility()


# --- EventBus handlers -------------------------------------------------------

func _on_event_bus_battles_snapshot_received(battles: Array) -> void:
	_clear_rows()
	_battles.clear()
	for item: Variant in battles:
		if not (item is Dictionary):
			continue
		var battle: Dictionary = item
		var id: String = _read_string(battle, "id")
		if id.is_empty():
			continue
		_battles[id] = battle

	var ordered: Array = _battles.values()
	ordered.sort_custom(_compare_battles)
	for battle: Dictionary in ordered:
		_append_row(battle)

	if not _selected_id.is_empty() and not _battles.has(_selected_id):
		# The selected battle disappeared while we were away (e.g. reconnect):
		# clear the selection everywhere.
		_selected_id = ""
		EventBus.battle_selected.emit({})

	_apply_selection_to_rows()
	_refresh_visibility()


func _on_event_bus_battle_upserted(battle: Dictionary) -> void:
	var id: String = _read_string(battle, "id")
	if id.is_empty():
		return
	_battles[id] = battle

	var row: BattleRow = _rows.get(id)
	if row != null and is_instance_valid(row):
		row.bind(battle)
	else:
		row = _append_row(battle)
		if row == null:
			return
		_rows_box.move_child(row, _insertion_index(battle, row))

	_apply_selection_to_rows()
	_refresh_visibility()


func _on_event_bus_battle_removed(battle_id: String) -> void:
	_battles.erase(battle_id)
	var row: BattleRow = _rows.get(battle_id)
	_rows.erase(battle_id)
	if row != null and is_instance_valid(row):
		_rows_box.remove_child(row)
		row.queue_free()

	if _selected_id == battle_id:
		_selected_id = ""
		EventBus.battle_selected.emit({})

	_refresh_visibility()


func _on_event_bus_battle_selected(battle: Dictionary) -> void:
	# Also receives our own emits; re-applying the same state is harmless and
	# nothing is re-emitted from here.
	_selected_id = _read_string(battle, "id")
	_apply_selection_to_rows()


## Our battle.create succeeded (NetClient has already upserted it, so its row exists): select it and open its details.
func _on_event_bus_battle_created(battle: Dictionary) -> void:
	var id: String = _read_string(battle, "id")
	if id.is_empty() or not _battles.has(id):
		return
	var mode: String = _read_string(battle, "mode").to_upper()
	if not _is_mode_enabled(mode):
		var filter_button: TextureButton = _filters.get(mode)
		if filter_button != null:
			# Emits toggled → _refresh_visibility; the new battle is not selected yet, so nothing is cleared.
			filter_button.button_pressed = true
	_selected_id = id
	_apply_selection_to_rows()
	_scroll_to_selected.call_deferred()
	EventBus.battle_selected.emit(_battles[id])


## The rank decides which battles are open to the player: re-colour every row and re-sort them.
func _on_event_bus_profile_updated(_profile: Dictionary) -> void:
	for id: String in _rows:
		var row: BattleRow = _rows[id]
		if is_instance_valid(row):
			row.bind(_battles.get(id, {}))
	_resort_rows()


# --- UI handlers -------------------------------------------------------------

func _on_battle_row_selected(battle_id: String) -> void:
	var battle: Dictionary = _battles.get(battle_id, {})
	if battle.is_empty():
		return
	_selected_id = battle_id
	_apply_selection_to_rows()
	EventBus.battle_selected.emit(battle)


func _on_filter_toggled(_toggled_on: bool, mode: String) -> void:
	var filter_button: TextureButton = _filters.get(mode)
	if filter_button != null:
		_apply_filter_look(filter_button)
	_refresh_visibility()


func _on_create_button_pressed() -> void:
	_create_dialog.open()


# --- Rows --------------------------------------------------------------------

## Instantiates a row for `battle`, appends it to %Rows and registers it.
## Returns null (after push_error) only if the row scene is misconfigured.
func _append_row(battle: Dictionary) -> BattleRow:
	var id: String = _read_string(battle, "id")
	var row: BattleRow = BATTLE_ROW_SCENE.instantiate() as BattleRow
	if row == null:
		push_error("battle_row.tscn root must have battle_row.gd (BattleRow) attached")
		return null
	_rows[id] = row
	row.selected.connect(_on_battle_row_selected)
	_rows_box.add_child(row)
	row.bind(battle)
	return row


## Child index at which `row` (already a child of %Rows) must sit so that the
## list stays sorted by createdAtUtc ascending.
func _insertion_index(battle: Dictionary, row: BattleRow) -> int:
	var index: int = 0
	for child: Node in _rows_box.get_children():
		if child == row:
			continue
		var other_row: BattleRow = child as BattleRow
		if other_row != null:
			var other: Dictionary = _battles.get(other_row.battle_id, {})
			if _compare_battles(battle, other):
				break
		index += 1
	return index


func _clear_rows() -> void:
	for id: String in _rows:
		var row: BattleRow = _rows[id]
		if is_instance_valid(row):
			_rows_box.remove_child(row)
			row.queue_free()
	_rows.clear()


func _apply_selection_to_rows() -> void:
	for id: String in _rows:
		_rows[id].set_selected(id == _selected_id)


## Applies the mode filters to every row and toggles the empty-state label
## between "no battles" and "no battles match the selected modes".
func _refresh_visibility() -> void:
	var visible_count: int = 0
	for id: String in _rows:
		var battle: Dictionary = _battles.get(id, {})
		var row_visible: bool = _is_mode_enabled(_read_string(battle, "mode"))
		_rows[id].visible = row_visible
		if row_visible:
			visible_count += 1
	# Filtering out the selected row also closes its details; turning that mode
	# back on leaves the browser unselected until another row click.
	if not _selected_id.is_empty():
		var selected_battle: Dictionary = _battles.get(_selected_id, {})
		if not _is_mode_enabled(_read_string(selected_battle, "mode")):
			_selected_id = ""
			EventBus.battle_selected.emit({})

	var show_empty: bool = visible_count == 0
	# %EmptyLabel lives INSIDE ListFrame, on top of the (now hidden) scroll, so the green list area keeps its
	# whole height and the message is centred in it. It used to be a sibling of ListFrame with the same vertical
	# expand, which halved the green area and left the message on the bare window below it.
	_scroll.visible = not show_empty
	_empty_label.visible = show_empty
	# Keys assigned to Label.text are auto-translated exactly like scene text
	# and follow locale changes without a manual refresh.
	_empty_label.text = "BATTLE_LIST_EMPTY" if _rows.is_empty() else "BATTLE_LIST_NO_MATCH"


## True when at least one of the four mode filters is on (`useFilter` in ViewBattleList.as:208).
func _any_filter_active() -> bool:
	for mode: String in MODES:
		if _filters[mode].button_pressed:
			return true
	return false


## Whether a battle of [param mode] is listed under the current filters: every battle while no filter is on,
## otherwise only the modes whose filter is on. A mode none of the four buttons stands for is therefore
## hidden while a filter is on, exactly as the original hides anything its `type` tests do not match.
func _is_mode_enabled(mode: String) -> bool:
	if not _any_filter_active():
		return true
	var filter_button: TextureButton = _filters.get(mode.to_upper())
	return filter_button != null and filter_button.button_pressed


func _apply_filter_look(filter_button: TextureButton) -> void:
	var alpha: float = FILTER_ON_ALPHA if filter_button.button_pressed else FILTER_OFF_ALPHA
	filter_button.modulate = Color(1.0, 1.0, 1.0, alpha)


## Moves every row to its sorted position (after the player's rank changed which battles are open to them).
func _resort_rows() -> void:
	var ordered: Array = _battles.values()
	ordered.sort_custom(_compare_battles)
	var index: int = 0
	for battle: Dictionary in ordered:
		var row: BattleRow = _rows.get(_read_string(battle, "id"))
		if row != null and is_instance_valid(row):
			_rows_box.move_child(row, index)
			index += 1


## Keeps the selected row on screen (the reference's `scrollToSelected`, ViewBattleList.as:397-400).
func _scroll_to_selected() -> void:
	if not is_instance_valid(self) or not is_inside_tree():
		return
	var row: BattleRow = _rows.get(_selected_id)
	if row != null and is_instance_valid(row) and row.visible:
		_scroll.ensure_control_visible(row)


## Sort predicate: battles this player's rank may join first (ViewBattleList.as:326), then createdAtUtc ascending, id as
## a deterministic tie-breaker.
func _compare_battles(a: Dictionary, b: Dictionary) -> bool:
	var open_a: bool = AppState.battle_allows_own_rank(a)
	var open_b: bool = AppState.battle_allows_own_rank(b)
	if open_a != open_b:
		return open_a
	var created_a: String = _read_string(a, "createdAtUtc")
	var created_b: String = _read_string(b, "createdAtUtc")
	if created_a == created_b:
		return _read_string(a, "id") < _read_string(b, "id")
	return created_a < created_b


static func _read_string(data: Dictionary, key: String) -> String:
	var value: Variant = data.get(key)
	if value is String:
		return str(value)
	return ""


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		ClassicSkin.apply_window(self, "BATTLE_LIST_HEADER")

