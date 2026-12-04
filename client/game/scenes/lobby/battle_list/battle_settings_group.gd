class_name BattleSettingsGroup
extends Control
## One parent switch with check boxes of its own hanging off a tree line — the screenshot's "Bonus boxes" with its
## "By precise timer", here with the four supply crates, and "Features" with Flashbang and Overdrive (owner request of
## 2026-10-10). The parent and every child are [ClassicTankCheckBox]es (the reference form's own 27 px box); the children are
## indented under the parent and joined to a line down its left side, and show only while the parent is On — the "drop-down" of
## the request. Laid out by hand, one row each, so the line can be drawn from the same numbers.
##
## THE RULE, the same for both groups: any child may be unticked; when the LAST one is, the parent switches itself Off (and the
## list folds). The parent switched On again with every child unticked ticks them all, so it never turns On empty; with some
## ticked it keeps them. A child is [method child_value] true only while the parent is On and its box ticked — that is what the
## wire carries, and "parent Off" and "every child Off" are therefore the same state to everything that reads the group.

## Emitted when the parent's state or any child's changed, from the player's click or from a call of [method set_on] /
## [method set_child] alike.
signal changed

## One row, and the air between two (the box is 27 px, the form's CHECK_HEIGHT 28).
const ROW_HEIGHT: float = 28.0
const ROW_GAP: float = 4.0
## Where the children's boxes start, and the tree line's x (a few pixels inside the parent's box, as in the reference screenshot).
const CHILD_INDENT: float = 14.0
const LINE_X: float = 3.0
const LINE_COLOR: Color = Color(0.0, 0.0, 0.0, 0.65)
const LINE_HIGHLIGHT: Color = Color(1.0, 1.0, 1.0, 0.14)

var _parent_check: ClassicTankCheckBox = null
var _children: Dictionary[String, ClassicTankCheckBox] = {}
## The children's ids in the order they were added.
var _order: Array[String] = []
## Set while this class writes a box itself, so the toggled handlers know the click was not the player's.
var _writing: bool = false


## Makes the parent switch. [param text_key] is its caption (a translation key), [param icon] its pictogram (a
## ClassicTankCheckBox check_type).
func setup(text_key: String, icon: int) -> ClassicTankCheckBox:
	_parent_check = _make_check(text_key, icon)
	_parent_check.set_pressed_no_signal(true)
	_parent_check.toggled.connect(_on_parent_toggled)
	return _parent_check


## Adds a child check box, ticked, under the parent. [param child_id] is what [method child_value] and [method set_child] take.
func add_child_check(child_id: String, text_key: String, icon: int) -> ClassicTankCheckBox:
	var check: ClassicTankCheckBox = _make_check(text_key, icon)
	check.set_pressed_no_signal(true)
	check.toggled.connect(_on_child_toggled.bind(child_id))
	_children[child_id] = check
	_order.append(child_id)
	_relayout()
	return check


func parent_check() -> ClassicTankCheckBox:
	return _parent_check


## The child check box [param child_id], null for an unknown id.
func child_check(child_id: String) -> ClassicTankCheckBox:
	return _children.get(child_id)


func child_ids() -> Array[String]:
	return _order.duplicate()


## Whether the parent is On (the list is open).
func is_on() -> bool:
	return _parent_check != null and _parent_check.button_pressed


## Whether [param child_id] counts: the parent is On and its box is ticked. False for an unknown id.
func child_value(child_id: String) -> bool:
	var check: ClassicTankCheckBox = _children.get(child_id)
	return check != null and is_on() and check.button_pressed


## The ids of the children that count, in the order they were added.
func ticked_ids() -> Array[String]:
	var result: Array[String] = []
	for child_id: String in _order:
		if child_value(child_id):
			result.append(child_id)
	return result


## Switches the parent as a click on it would (see the class doc), and emits [signal changed] when anything changed.
func set_on(value: bool) -> void:
	if _parent_check == null or _parent_check.disabled:
		return
	_write_parent(value)


## Ticks or unticks [param child_id] as a click on it would: unticking the last one switches the parent Off, and ticking one
## under an Off parent switches it On. False — and nothing changes — for an unknown id or a locked box.
func set_child(child_id: String, value: bool) -> bool:
	var check: ClassicTankCheckBox = _children.get(child_id)
	if check == null or check.disabled:
		return false
	_write_child(child_id, value)
	return true


## What the group needs: the widest of the parent and the indented children, one row per visible box.
func _get_minimum_size() -> Vector2:
	if _parent_check == null:
		return Vector2.ZERO
	var width: float = ceilf(_parent_check.natural_width())
	var rows: int = 1
	if is_on():
		for child_id: String in _order:
			width = maxf(width, CHILD_INDENT + ceilf((_children[child_id] as ClassicTankCheckBox).natural_width()))
			rows += 1
	return Vector2(width, float(rows) * ROW_HEIGHT + float(rows - 1) * ROW_GAP)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED or what == NOTIFICATION_TRANSLATION_CHANGED:
		_relayout()


func _draw() -> void:
	if not is_on() or _order.is_empty():
		return
	# The line runs down from the parent's box to the middle of the last child, with a tick to every child's box.
	var last_mid: float = _child_top(_order.size() - 1) + ROW_HEIGHT * 0.5
	var line_top: float = ROW_HEIGHT - 6.0
	draw_line(Vector2(LINE_X, line_top), Vector2(LINE_X, last_mid), LINE_COLOR, 1.0)
	draw_line(Vector2(LINE_X + 1.0, line_top), Vector2(LINE_X + 1.0, last_mid), LINE_HIGHLIGHT, 1.0)
	for index: int in _order.size():
		var mid: float = _child_top(index) + ROW_HEIGHT * 0.5
		draw_line(Vector2(LINE_X, mid), Vector2(CHILD_INDENT, mid), LINE_COLOR, 1.0)
		draw_line(Vector2(LINE_X + 1.0, mid + 1.0), Vector2(CHILD_INDENT, mid + 1.0), LINE_HIGHLIGHT, 1.0)


func _make_check(text_key: String, icon: int) -> ClassicTankCheckBox:
	var check: ClassicTankCheckBox = ClassicTankCheckBox.new()
	check.text = text_key
	check.check_type = icon
	# toggle_mode first: set_pressed_no_signal() does nothing on a button that is not a toggle yet (the box's own _ready sets
	# it, and that runs only once the group is in the tree). clip_text so the caption's width is drawn by the box, not asked of
	# the layout.
	check.toggle_mode = true
	check.clip_text = true
	add_child(check)
	return check


## Re-measures the group after a caption changed (a language switch, or the panel writing the translated texts).
func refresh() -> void:
	_relayout()


func _child_top(index: int) -> float:
	return float(index + 1) * (ROW_HEIGHT + ROW_GAP)


## Puts every box where the class doc says and tells the parent container what the group now needs.
func _relayout() -> void:
	if _parent_check == null:
		return
	_parent_check.position = Vector2.ZERO
	_parent_check.size = Vector2(maxf(size.x, 0.0), ROW_HEIGHT)
	var open: bool = is_on()
	for index: int in _order.size():
		var check: ClassicTankCheckBox = _children[_order[index]]
		check.visible = open
		check.position = Vector2(CHILD_INDENT, _child_top(index))
		check.size = Vector2(maxf(size.x - CHILD_INDENT, 0.0), ROW_HEIGHT)
	update_minimum_size()
	queue_redraw()


func _on_parent_toggled(pressed: bool) -> void:
	if _writing:
		return
	_apply_parent(pressed)


func _on_child_toggled(_pressed: bool, _child_id: String) -> void:
	if _writing:
		return
	_apply_children()


## Brings the group to the parent state [param value]: turning On with nothing ticked ticks everything.
func _write_parent(value: bool) -> void:
	_writing = true
	_parent_check.set_pressed_no_signal(value)
	_writing = false
	_apply_parent(value)


func _write_child(child_id: String, value: bool) -> void:
	_writing = true
	(_children[child_id] as ClassicTankCheckBox).set_pressed_no_signal(value)
	if value and not is_on():
		_parent_check.set_pressed_no_signal(true)
	_writing = false
	_apply_children()


func _apply_parent(pressed: bool) -> void:
	if pressed and not _any_child_ticked():
		_writing = true
		for child_id: String in _order:
			(_children[child_id] as ClassicTankCheckBox).set_pressed_no_signal(true)
		_writing = false
	_relayout()
	changed.emit()


## A child changed: with none left ticked the parent switches itself Off.
func _apply_children() -> void:
	if is_on() and not _any_child_ticked():
		_writing = true
		_parent_check.set_pressed_no_signal(false)
		_writing = false
	_relayout()
	changed.emit()


func _any_child_ticked() -> bool:
	for child_id: String in _order:
		if (_children[child_id] as ClassicTankCheckBox).button_pressed:
			return true
	return false
