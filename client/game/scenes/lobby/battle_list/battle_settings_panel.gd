class_name BattleSettingsPanel
extends PanelContainer
## The create form's settings section, in the style of the original game's own form (owner request of 2026-10-10: a bevelled
## panel of two columns of icon check boxes, sub-items hanging off a tree line, the format combo on top of the right column) —
## the successor of the drop-down grid the owner asked for on 2026-09-24. It is built from [BattleSettingsTable] and knows
## nothing of the dialog around it:
##
##   left column     Rearm · Bonus boxes (repair kit, double armor, double damage, double speed) · Supplies · Autobalance ·
##                   Friendly fire
##   right column    the Format combo · Goldboxes · Features (flashbang, overdrive) · Protection · Domination mode
##
## A row the selected mode does not offer is hidden (BattleSettingsTable.applies) but keeps its state, and request_fields() sends
## its "outside" value rather than that state, so a choice made under another mode never reaches the wire. Rearm is the one
## switch the format can lock (set_locked). The two groups are [BattleSettingsGroup]s: Bonus boxes' parent IS the `bonuses` row,
## Features' parent has no wire field of its own (it is the two flags).

## A setting changed — by a click on its box or by [method select] / [method select_bonus_kind]. [param id] is its row id (a
## crate kind's id for a crate box).
signal changed(id: String)

## Inside the bevel, the gap between the two columns and between two rows.
const PANEL_MARGIN: int = 8
const COLUMN_GAP: int = 16
const ROW_GAP: int = 4
## The Format combo is as high as the form's other combos (ROW_HEIGHT of the dialog).
const FORMAT_HEIGHT: float = 30.0
## The note under the panel and the tooltip of a row with no gameplay yet.
const INACTIVE_INK: Color = Color(0.55, 0.57, 0.6, 1.0)

## The format combo's id in [BattleSettingsTable.LEFT_COLUMN] / RIGHT_COLUMN, and the one in tools' hands.
const FORMAT_ID: String = BattleSettingsTable.FORMAT_ID

## Row id (and crate-kind id) → its check box, and group id → its group.
var _checks: Dictionary[String, ClassicTankCheckBox] = {}
var _groups: Dictionary[String, BattleSettingsGroup] = {}
## Row id → the control that stands in a column for it (the check box, or its group), for hiding by mode.
var _blocks: Dictionary[String, Control] = {}
var _format_option: OptionButton = null
var _left: VBoxContainer = null
var _right: VBoxContainer = null
var _mode: String = BattleSettingsTable.MODE_DM


func _ready() -> void:
	var frame: ClassicStyleBox = ClassicSkin.window(true)
	frame.center_texture = null
	frame.set_content_margin_all(PANEL_MARGIN)
	add_theme_stylebox_override("panel", frame)
	var columns: HBoxContainer = HBoxContainer.new()
	columns.name = "Columns"
	columns.add_theme_constant_override(&"separation", COLUMN_GAP)
	add_child(columns)
	_left = _make_column(columns)
	columns.add_child(_make_divider())
	_right = _make_column(columns)
	_build_column(_left, BattleSettingsTable.LEFT_COLUMN)
	_build_column(_right, BattleSettingsTable.RIGHT_COLUMN)
	refresh_texts()
	set_mode(_mode)


# --- Reading and writing the settings -------------------------------------------------------------------------------------


## What the setting [param id] says now: a row id of BattleSettingsTable. A switch's own state; a Features row counts only while
## its group is On; Bonus boxes is its group's parent. False for an unknown id. The mode is not asked: a hidden row keeps its state.
func value(id: String) -> bool:
	if id == BattleSettingsTable.GROUP_BONUS_BOXES:
		return _groups[id].is_on()
	if _groups.has(BattleSettingsTable.GROUP_FEATURES) and BattleSettingsTable.ids_in_group(BattleSettingsTable.GROUP_FEATURES).has(id):
		return _groups[BattleSettingsTable.GROUP_FEATURES].child_value(id)
	var check: ClassicTankCheckBox = _checks.get(id)
	return check != null and check.button_pressed


## Sets the setting [param id] as a click would. False — and nothing changes — for an unknown id or a locked switch.
func select(id: String, wanted: bool) -> bool:
	if id == BattleSettingsTable.GROUP_BONUS_BOXES:
		_groups[id].set_on(wanted)
		return true
	var features: BattleSettingsGroup = _groups.get(BattleSettingsTable.GROUP_FEATURES)
	if features != null and BattleSettingsTable.ids_in_group(BattleSettingsTable.GROUP_FEATURES).has(id):
		return features.set_child(id, wanted)
	var check: ClassicTankCheckBox = _checks.get(id)
	if check == null or check.disabled or BattleSettingsTable.row(id).is_empty():
		return false
	check.set_pressed_no_signal(wanted)
	changed.emit(id)
	return true


## The Features group's parent: whether the group is On (any of its two counts). It has no row of its own.
func features_on() -> bool:
	return _groups[BattleSettingsTable.GROUP_FEATURES].is_on()


## Switches the Features group as a click on its parent would.
func set_features_on(wanted: bool) -> void:
	_groups[BattleSettingsTable.GROUP_FEATURES].set_on(wanted)


## Whether the crate [param kind_id] (BattleSettingsTable.BONUS_KINDS' `id`) counts: Bonus boxes On and its box ticked.
func bonus_kind_value(kind_id: String) -> bool:
	return _groups[BattleSettingsTable.GROUP_BONUS_BOXES].child_value(kind_id)


## Ticks or unticks the crate [param kind_id] as a click on its box does. False for an unknown id.
func select_bonus_kind(kind_id: String, wanted: bool) -> bool:
	return _groups[BattleSettingsTable.GROUP_BONUS_BOXES].set_child(kind_id, wanted)


## The crates that count, as the server names them (BonusKinds), in the form's order — empty with Bonus boxes Off.
func bonus_kinds() -> Array[String]:
	var result: Array[String] = []
	var group: BattleSettingsGroup = _groups[BattleSettingsTable.GROUP_BONUS_BOXES]
	for entry: Dictionary in BattleSettingsTable.BONUS_KINDS:
		if group.child_value(str(entry["id"])):
			result.append(str(entry["kind"]))
	return result


## Locks or unlocks the switch [param id] (the format locks Rearm Off). A locked switch refuses [method select].
func set_locked(id: String, locked: bool) -> void:
	var check: ClassicTankCheckBox = _checks.get(id)
	if check != null:
		check.disabled = locked


func is_locked(id: String) -> bool:
	var check: ClassicTankCheckBox = _checks.get(id)
	return check != null and check.disabled


## The check box of a row or of a crate (null for an unknown id and for FORMAT_ID); for checks and tools.
func check(id: String) -> ClassicTankCheckBox:
	return _checks.get(id)


## The group [param group_id] (BattleSettingsTable.GROUP_BONUS_BOXES / GROUP_FEATURES), null for an unknown one.
func group(group_id: String) -> BattleSettingsGroup:
	return _groups.get(group_id)


func format_option() -> OptionButton:
	return _format_option


## What `battle.create` carries for the rows: every BattleSettingsTable row under its wire key — the row's state when the mode
## offers it, its "outside" value when it does not (BattleSettingsTable.wire_value) — and the crate kinds that count, the list
## being empty when the `bonuses` it goes with is false.
func request_fields(mode: String) -> Dictionary:
	var fields: Dictionary = {}
	for entry: Dictionary in BattleSettingsTable.ROWS:
		fields[str(entry["key"])] = BattleSettingsTable.wire_value(entry, value(str(entry["id"])), mode)
	fields[BattleSettingsTable.BONUS_KINDS_KEY] = bonus_kinds() if bool(fields["bonuses"]) else []
	return fields


# --- Mode and texts -------------------------------------------------------------------------------------------------------


## Shows the rows [param mode] offers and hides the others (their state stays).
func set_mode(mode: String) -> void:
	_mode = mode
	for entry: Dictionary in BattleSettingsTable.ROWS:
		var id: String = str(entry["id"])
		var block: Control = _blocks.get(id)
		if block != null:
			block.visible = BattleSettingsTable.applies(entry, mode)


## Whether the selected mode offers the setting [param id]; the Format combo and the Features group are always offered.
func is_offered(id: String) -> bool:
	if id == FORMAT_ID or id == BattleSettingsTable.GROUP_FEATURES:
		return true
	var entry: Dictionary = BattleSettingsTable.row(id)
	if entry.is_empty():
		for kind: Dictionary in BattleSettingsTable.BONUS_KINDS:
			if str(kind["id"]) == id:
				return true
		return false
	return BattleSettingsTable.applies(entry, _mode)


## Whether a row with no gameplay yet is on screen: the dialog shows its "* Not functional yet" note then.
func any_inactive_offered() -> bool:
	for entry: Dictionary in BattleSettingsTable.ROWS:
		if not BattleSettingsTable.is_functional(entry) and BattleSettingsTable.applies(entry, _mode):
			return true
	return false


## Every caption in the current language (a row with no gameplay yet gets BattleSettingsTable.INACTIVE_MARK, a grey ink and the
## hint as its tooltip), the crates', the Features parent's and the format's items.
func refresh_texts() -> void:
	if _format_option == null:
		return
	for entry: Dictionary in BattleSettingsTable.ROWS:
		var check_box: ClassicTankCheckBox = _checks[str(entry["id"])]
		var functional: bool = BattleSettingsTable.is_functional(entry)
		check_box.text = tr(str(entry["label"])) + ("" if functional else BattleSettingsTable.INACTIVE_MARK)
		check_box.ink = Color.WHITE if functional else INACTIVE_INK
		check_box.tooltip_text = "" if functional else tr(BattleSettingsTable.INACTIVE_HINT_KEY)
	for kind: Dictionary in BattleSettingsTable.BONUS_KINDS:
		_checks[str(kind["id"])].text = tr(str(kind["label"]))
	(_groups[BattleSettingsTable.GROUP_FEATURES].parent_check() as ClassicTankCheckBox).text = tr(BattleSettingsTable.FEATURES_LABEL_KEY)
	for index: int in _format_option.item_count:
		_format_option.set_item_text(index, tr(str(BattleSettingsTable.FORMAT_ITEMS[index]["label"])))
	for group_node: BattleSettingsGroup in _groups.values():
		group_node.refresh()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		refresh_texts()


# --- Building --------------------------------------------------------------------------------------------------------------


func _make_column(columns: HBoxContainer) -> VBoxContainer:
	var column: VBoxContainer = VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override(&"separation", ROW_GAP)
	columns.add_child(column)
	return column


## A two-pixel line between the columns, dark with a light edge, like the bevels around it.
func _make_divider() -> Control:
	var divider: Control = Control.new()
	divider.name = "Divider"
	divider.custom_minimum_size = Vector2(2.0, 0.0)
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	divider.draw.connect(_draw_divider.bind(divider))
	return divider


func _draw_divider(divider: Control) -> void:
	divider.draw_rect(Rect2(0.0, 0.0, 1.0, divider.size.y), Color(0.0, 0.0, 0.0, 0.6))
	divider.draw_rect(Rect2(1.0, 0.0, 1.0, divider.size.y), Color(1.0, 1.0, 1.0, 0.14))


func _build_column(column: VBoxContainer, ids: Array[String]) -> void:
	for id: String in ids:
		if id == BattleSettingsTable.FORMAT_ID:
			_format_option = _make_format_option()
			column.add_child(_format_option)
		elif id == BattleSettingsTable.GROUP_FEATURES:
			column.add_child(_make_features_group())
		elif id == BattleSettingsTable.GROUP_BONUS_BOXES:
			column.add_child(_make_bonus_group())
		else:
			var entry: Dictionary = BattleSettingsTable.row(id)
			var check_box: ClassicTankCheckBox = _make_row_check(entry)
			column.add_child(check_box)
			_blocks[id] = check_box


func _make_row_check(entry: Dictionary) -> ClassicTankCheckBox:
	var check_box: ClassicTankCheckBox = ClassicTankCheckBox.new()
	var id: String = str(entry["id"])
	check_box.name = id.to_pascal_case() + "Check"
	check_box.check_type = int(entry.get("icon", ClassicTankCheckBox.TYPE_CHECK_SIGN))
	check_box.toggle_mode = true
	check_box.clip_text = true
	check_box.custom_minimum_size = Vector2(0.0, BattleSettingsGroup.ROW_HEIGHT)
	check_box.set_pressed_no_signal(bool(entry["default"]))
	check_box.toggled.connect(_on_row_toggled.bind(id))
	_checks[id] = check_box
	return check_box


func _make_bonus_group() -> BattleSettingsGroup:
	var entry: Dictionary = BattleSettingsTable.row(BattleSettingsTable.GROUP_BONUS_BOXES)
	var group_node: BattleSettingsGroup = BattleSettingsGroup.new()
	group_node.name = "BonusBoxesGroup"
	var parent_check: ClassicTankCheckBox = group_node.setup(str(entry["label"]), int(entry["icon"]))
	_checks[BattleSettingsTable.GROUP_BONUS_BOXES] = parent_check
	for kind: Dictionary in BattleSettingsTable.BONUS_KINDS:
		_checks[str(kind["id"])] = group_node.add_child_check(str(kind["id"]), str(kind["label"]), int(kind["icon"]))
	group_node.changed.connect(_on_group_changed.bind(BattleSettingsTable.GROUP_BONUS_BOXES))
	_groups[BattleSettingsTable.GROUP_BONUS_BOXES] = group_node
	_blocks[BattleSettingsTable.GROUP_BONUS_BOXES] = group_node
	return group_node


func _make_features_group() -> BattleSettingsGroup:
	var group_node: BattleSettingsGroup = BattleSettingsGroup.new()
	group_node.name = "FeaturesGroup"
	group_node.setup(BattleSettingsTable.FEATURES_LABEL_KEY, BattleSettingsTable.FEATURES_ICON)
	for id: String in BattleSettingsTable.ids_in_group(BattleSettingsTable.GROUP_FEATURES):
		var entry: Dictionary = BattleSettingsTable.row(id)
		_checks[id] = group_node.add_child_check(id, str(entry["label"]), int(entry["icon"]))
	group_node.changed.connect(_on_group_changed.bind(BattleSettingsTable.GROUP_FEATURES))
	_groups[BattleSettingsTable.GROUP_FEATURES] = group_node
	return group_node


func _make_format_option() -> OptionButton:
	var option: OptionButton = OptionButton.new()
	option.name = "FormatOption"
	option.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	option.fit_to_longest_item = false
	option.clip_text = true
	option.custom_minimum_size = Vector2(0.0, FORMAT_HEIGHT)
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for index: int in BattleSettingsTable.FORMAT_ITEMS.size():
		option.add_item(str(BattleSettingsTable.FORMAT_ITEMS[index]["label"]), index)
		option.set_item_metadata(index, str(BattleSettingsTable.FORMAT_ITEMS[index]["code"]))
	option.select(0)
	return option


func _on_row_toggled(_pressed: bool, id: String) -> void:
	changed.emit(id)


## A group changed: its parent's own row id for Bonus boxes, the group's id for Features (tools and the dialog's Create rule read
## the rows through value(), so the id only says what to look at).
func _on_group_changed(group_id: String) -> void:
	changed.emit(group_id)
