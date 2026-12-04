class_name GarageItemStrip
extends PanelContainer
## Garage bottom strip (GARAGE_SPEC "ItemStrip"): the items of the active category as one
## horizontally scrolling row of GarageItemCard tiles, the port of client-main's garage list
## src/forms/garage/PartsList.as (an fl TileList: rowCount 1, rowHeight 130, columnWidth 203, direction
## HORIZONTAL, focusEnabled false, :69-79). Purely presentational: garage.gd feeds it (set_items /
## select / set_enabled) and listens to item_selected. The strip never touches NetClient or the garage
## data in AppState; it only reads the player's rank from AppState.player so unowned cards can show the
## "rank too low" look.
##
## SCROLLING — owner request of 2026-09-24: TankiVerse parity. This reverses the owner's 2026-09-21
## "no second scroll/drag system in the garage" rule (docs/GARAGE_SPEC.md §3). Every number is
## PartsList.as unless it says otherwise:
##   * a left press anywhere on the strip, cards included, stops a running glide (:115). Unless it
##     lands on the scroll bar or up to 3 px above it (ADDITIONAL_SCROLL_AREA_HEIGHT, :47, :116-118) it
##     starts a drag (:119-126)
##   * every move adds |dx| to the travelled way; once the way is past 7 px (MAX_DELTA_FOR_SELECT, :46)
##     the strip follows the mouse 1:1 (:128-140). Moves before that are not applied, the crossing one is
##   * the release sets the glide speed to (x - x of the second-to-last move) / (time since that move),
##     0.1 s when no time passed (:141-155), even when the drag never got past 7 px
##   * the glide, every frame: pos -= speed * dt, then speed *= exp(-1.5 * dt) while |speed| > 20 px/s
##     (MIN_POSIBLE_SPEED, :45) and the position is strictly inside 0 .. max; otherwise it stops at once
##     (:156-173). No rubber band, no easing
##   * the wheel: pos -= delta * 10, * 50 on Linux (:555-558), and it does not stop a glide. ASSUMPTION
##     (the source only has the multiplier): Flash reports delta 3 per notch on Windows, 1 elsewhere
##   * a click reveals the clicked card (list.scrollToSelected(), :546-554 = fl TileList.scrollToIndex);
##     select() and set_items() never scroll (PartsList.select, :312-318). A new list (category switch)
##     starts at 0 with no glide (GarageWindow.removeaItemFromWarehouse makes a new PartsList, :406-413);
##     a re-render of the same list keeps the position (PartsList.update, :244-264)
##   * DRAG GUARD (DECISIONS U3): a release after 7 px or more of travel never selects the card under
##     the mouse. client-main has none; the rule is the original client's
##     (client-to-original .../gui/garagelist/GarageList.as:245-271, `if (sumDragWay < MAX_DELTA_FOR_SELECT)`)
##   * the bar is ClassicScrollBar (scenes/main/classic_scroll_bar.gd): 15 px along the bottom edge
##     (fl BaseScrollPane.as:165-170), shown only when the cards do not fit (scroll policy AUTO)
## The drag is followed through _input (the reference's stage listeners, :124-125). _input never marks an
## event handled, so nothing is taken from other nodes, and the drag survives a re-render that frees the
## pressed card. Leaving the tree or being hidden stops everything (killLists, :200-208).

## Emitted only when the user clicks a card (never from select() / set_items()).
signal item_selected(item_id: String)
## Emitted when the user double-clicks a card, after item_selected for the same card — the original client's
## `ITEM_DOUBLE_CLICK` (`selectItemWithDoubleClick`, client-to-original .../gui/garagelist/GarageList.as:224-242: under the
## same 7 px drag guard as a click, the card is selected and the event dispatched). What it does is the garage's rule
## (RSC's `onGarageItemDoubleClick`): on an owned item Equip, on an item that can be bought the purchase confirmation.
signal item_activated(item_id: String)

const ITEM_CARD_SCENE: PackedScene = preload("res://scenes/garage/item_card.tscn")
## TileList columnWidth (PartsList.as:75): a 200 px card and a 3 px gap. The content is 203 px per card,
## the last gap included (fl TileList.as:104 `contentWidth = columnWidth * ceil(length / rowCount)`).
const COLUMN_WIDTH: float = 203.0
## `horizontalScrollPosition - e.delta * (Linux ? 50 : 10)` (PartsList.as:557). The delta of one notch
## is ClassicScrollBar.wheel_delta_per_notch() (ASSUMPTION: 3 on Windows, so 30 px a notch).
const WHEEL_PIXELS_PER_DELTA: float = 10.0
const LINUX_WHEEL_PIXELS_PER_DELTA: float = 50.0
## MAX_DELTA_FOR_SELECT (PartsList.as:46).
const MAX_DELTA_FOR_SELECT: float = 7.0
## MIN_POSIBLE_SPEED, px/s (PartsList.as:45; the original client's 70 is not ported).
const MIN_POSSIBLE_SPEED: float = 20.0
## `scrollSpeed * Math.exp(-1.5 * dt)` (PartsList.as:166).
const INERTIA_DECAY_PER_SECOND: float = 1.5
## `if (dt == 0) dt = 0.1` (PartsList.as:146-149).
const ZERO_DT_SECONDS: float = 0.1
## ADDITIONAL_SCROLL_AREA_HEIGHT (PartsList.as:47).
const ADDITIONAL_SCROLL_AREA_HEIGHT: float = 3.0
## A list of up to this many cards is built whole, as it always was. A longer one - an admin granting hundreds of folder paints
## (owner request of 2026-10-06) - builds only the cards near the view: a card is a whole scene (about 2 ms), so 600 of them
## were 1.5 s of every render. The cards that are not built are a spacer of their width, so the content is as wide and the
## scroll bar as long as with all of them.
const WINDOW_THRESHOLD: int = 48
## Cards kept built beyond each edge of the view, and how close to an edge of the built range the view may come before the
## range is moved (a move re-binds a few cards, never all of them).
const WINDOW_MARGIN: int = 12
const WINDOW_SLACK: int = 4
## The gap between two cards: %Cards' separation (a spacer is that much shorter than the cards it stands for).
const CARD_GAP: float = 3.0

## Item id -> card currently inside %Cards.
var _card_by_id: Dictionary[String, GarageItemCard] = {}
## Item ids in strip order; compared on rebuild to tell "same list re-rendered" from "new list".
var _item_ids: Array[String] = []
## The GarageItem of each id, parallel to _item_ids; with the state, the rank and the clock below, what a card is bound to.
var _item_rows: Array[Dictionary] = []
var _bound_state: Dictionary = {}
var _bound_rank_id: String = ""
var _bound_now_unix: float = 0.0
## The cards that exist are the items [_built_from, _built_to) of _item_ids; the rest stand as a spacer on either side.
var _built_from: int = 0
var _built_to: int = 0
var _left_spacer: Control = null
var _right_spacer: Control = null
## Id of the selected item, "" when nothing is selected.
var _selected_id: String = ""
var _enabled: bool = true

## The list's horizontalScrollPosition (a Number in fl); %Scroll shows it rounded to whole pixels.
var _scroll_x: float = 0.0
## Stand-in for Flash's getTimer(), in ms: advanced by _process() / advance() while a press or a glide
## is running, so a tool can step it exactly.
var _clock_msec: float = 0.0
## True from a drag-starting press to its release (the reference's stage listeners are attached).
var _press_active: bool = false
## sumDragWay, previousPositionX / currrentPositionX, previousTime / currentTime (PartsList.as:55-60).
var _drag_way: float = 0.0
var _previous_x: float = 0.0
var _current_x: float = 0.0
var _previous_msec: float = 0.0
var _current_msec: float = 0.0
## scrollSpeed (px/s) and whether the ENTER_FRAME glide is attached.
var _speed: float = 0.0
var _gliding: bool = false
## Instance id of the control Godot sent the drag's press to (a card, or %Scroll between cards): its
## release is Godot's to deliver. When that control is gone or hidden by the release (a re-render
## freed the card, the strip was hidden), the release has no receiver and is taken here instead, so a
## garage drag never ends in _unhandled_input behind the garage (DECISIONS U4).
var _press_receiver_id: int = 0
## The strip was hidden mid-press: the next left release is taken (see _press_receiver_id).
var _swallow_release: bool = false
## Id of the card whose second press of a double-click is down ("" otherwise): its release activates the card.
var _double_click_id: String = ""

@onready var _scroll: ScrollContainer = %Scroll
@onready var _cards_margin: MarginContainer = %CardsMargin
@onready var _cards: HBoxContainer = %Cards
@onready var _scroll_bar: ClassicScrollBar = %ScrollBar
## Kits / Special (no items yet): shown instead of the empty scroll area.
@onready var _empty_label: Label = %EmptyLabel


## The text the empty strip shows (a translation key): GARAGE_EMPTY_CATEGORY, or the paint search's "no match".
func set_empty_text(text_key: String) -> void:
	_empty_label.text = text_key


func _ready() -> void:
	# gui_input fires before ScrollContainer's own handler, so accepting an event there replaces
	# Godot's wheel / touch scrolling with the reference's.
	_scroll.gui_input.connect(_on_scroll_gui_input)
	_scroll.resized.connect(_on_scroll_resized)
	_scroll_bar.gui_input.connect(_on_scroll_bar_gui_input)
	_scroll_bar.scroll_requested.connect(_on_scroll_bar_scroll_requested)
	var h_scroll_bar: HScrollBar = _scroll.get_h_scroll_bar()
	h_scroll_bar.changed.connect(_on_h_scroll_bar_changed)
	h_scroll_bar.value_changed.connect(_on_h_scroll_bar_value_changed)
	set_process(false)
	set_process_input(false)
	_left_spacer = _new_spacer()
	_right_spacer = _new_spacer()
	_cards.add_child(_left_spacer)
	_cards.add_child(_right_spacer)
	_sync_scroll()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_EXIT_TREE:
			_stop_all()
			_swallow_release = false
		NOTIFICATION_VISIBILITY_CHANGED:
			if not is_visible_in_tree():
				var was_pressing: bool = _press_active
				_stop_all()
				if was_pressing:
					_swallow_release = true
					set_process_input(true)
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			# ASSUMPTION (Flash has no equivalent): a press cannot outlive the window losing focus; it
			# ends like a release without a glide.
			_end_press()


## Presses on the strip outside the cards, and wheel notches over it (the bar's included: the bar
## does not take the wheel), land here.
func _gui_input(event: InputEvent) -> void:
	if _scroll_by_wheel(event):
		accept_event()
		return
	_track_press(event, self)


## The reference's stage MOUSE_MOVE / MOUSE_UP listeners (PartsList.as:124-125), attached only while
## a drag-starting press is down. Marks nothing handled, except a release that no control is left to
## receive (see _press_receiver_id).
func _input(event: InputEvent) -> void:
	if _swallow_release and _take_orphan_release(event):
		return
	if not _press_active:
		if not _swallow_release:
			set_process_input(false)
		return
	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	if motion != null:
		if (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			# The release never reached this window (ASSUMPTION: Flash would keep dragging until the
			# next click; the port ends the press without a glide instead).
			_end_press()
			return
		_follow_drag(motion.position.x)
		return
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT and not button.pressed:
		_release_drag(button.position.x)


func _process(delta: float) -> void:
	advance(delta)


# --- Public API (GARAGE_SPEC "ItemStrip") ---------------------------------------------------


## Rebuilds the cards from `items` (GarageItem dictionaries) and `state` (GarageState) and marks
## `selected_id` as selected, without scrolling to it (PartsList.select, :312-318). `now_unix` is the
## server-corrected time used for the sale badges. A different list of ids (a category switch) starts
## at the left edge; the same list re-rendered keeps its position. Never emits item_selected.
func set_items(items: Array, state: Dictionary, selected_id: String, now_unix: float) -> void:
	var previous_ids: Array[String] = []
	previous_ids.assign(_item_ids)
	_bound_state = state
	_bound_rank_id = _profile_rank_id()
	_bound_now_unix = now_unix

	# The cards already on the strip are re-bound, in order, to the new list, and only the difference in count is made
	# or freed (perf pass): a card is a whole scene and every render rebuilt all of them - 2 ms a card, 120 ms for the
	# 50 paints, on every garage_updated / profile_updated (a buy, an equip, a container opened; scratchpad pcb_probe
	# garage_render). bind() renders a card entirely from its arguments, and _apply_selection() below sets every card's
	# selection, so a re-bound card is the card a new one would be. A long list only has the cards near the view
	# (_apply_window), which is why the position is settled before the cards are chosen.
	_item_ids.clear()
	_item_rows.clear()
	var seen: Dictionary[String, bool] = {}
	for entry: Variant in items:
		if not (entry is Dictionary):
			continue
		var item: Dictionary = entry
		var id: String = _read_string(item, "id")
		if id.is_empty() or seen.has(id):
			continue
		seen[id] = true
		_item_ids.append(id)
		_item_rows.append(item)

	_selected_id = selected_id
	var is_empty: bool = _item_ids.is_empty()
	_scroll.visible = not is_empty
	_empty_label.visible = is_empty
	if _item_ids != previous_ids:
		# A different list is a new PartsList in the reference (GarageWindow.removeaItemFromWarehouse,
		# :406-413): it starts at the left edge, the old list's glide and press die with it (killLists),
		# and the selected (equipped) card is not scrolled into view (client-main; DECISIONS U3).
		_stop_all()
		_scroll_x = 0.0
	# A re-render of the same list (purchase, equip, locale change) keeps the position (PartsList.update).
	_scroll_x = clampf(_scroll_x, 0.0, max_scroll_position())
	_apply_window(_wanted_range(), true)
	_scroll_to_position(_scroll_x)


## Highlights the card of `item_id` (no card highlighted when unknown). Does not scroll
## (PartsList.select, :312-318). Never emits item_selected.
func select(item_id: String) -> void:
	_selected_id = item_id
	_apply_selection()


## Scrolls the card of [param item_id] into view exactly as fl TileList.scrollToIndex does
## (TileList.as:121-160, horizontal branch): nothing when a column is wider than the view; a card left
## of the view is brought to the left edge, a card right of it to the right edge; a visible card does
## not move the list. Unknown ids do nothing.
func scroll_to(item_id: String) -> void:
	var index: int = _item_ids.find(item_id)
	if index < 0:
		return
	var view: float = _view_width()
	if COLUMN_WIDTH > view:
		return
	var left: float = float(index) * COLUMN_WIDTH
	if left < _scroll_x:
		_scroll_to_position(left)
	elif left > _scroll_x + view - COLUMN_WIDTH:
		_scroll_to_position(left + COLUMN_WIDTH - view)


## Disables every card while a garage request is in flight (selection highlight is kept). Dragging
## and the wheel keep working: the reference never disables its list, only the buttons.
func set_enabled(enabled: bool) -> void:
	_enabled = enabled
	for id: String in _card_by_id:
		_card_by_id[id].set_card_enabled(enabled)


# --- Public API (tools) --------------------------------------------------------------------


## The list's scroll position in pixels (0 .. [method max_scroll_position]).
func scroll_position() -> float:
	return _scroll_x


## contentWidth - availableWidth, at least 0 (fl BaseScrollPane.as:428-431 / TileList.as:104).
func max_scroll_position() -> float:
	return maxf(0.0, _content_width() - _view_width())


## Moves the list to [param new_position] (clamped). tools/ui_shot.gd uses it for --strip-scroll.
func set_scroll_position(new_position: float) -> void:
	_scroll_to_position(new_position)


## The glide's current speed in px/s (0 when it is not gliding).
func glide_speed() -> float:
	return _speed


func is_gliding() -> bool:
	return _gliding


## True from a drag-starting press to its release.
func is_pressing() -> bool:
	return _press_active


## The way the mouse travelled since the last press (sumDragWay).
func drag_way() -> float:
	return _drag_way


func scroll_bar() -> ClassicScrollBar:
	return _scroll_bar


## The card of [param item_id], or null.
func card_of(item_id: String) -> GarageItemCard:
	return _card_by_id.get(item_id)


## The ids of every item on the strip, in strip order (a card exists for the ones near the view only: see
## [method built_card_count]).
func item_ids() -> Array[String]:
	return _item_ids.duplicate()


## How many cards exist right now.
func built_card_count() -> int:
	return _card_by_id.size()


## What a double-click on the card of [param item_id] does (tools): the card is selected, then activated. Nothing for
## an unknown id or while the cards are disabled (a garage request in flight).
func activate(item_id: String) -> void:
	if not _enabled or not _card_by_id.has(item_id):
		return
	_drag_way = 0.0
	_double_click_id = item_id
	_on_item_card_selected(item_id)


## Runs the strip's clock by [param seconds]: _process() calls it every frame while a press or a glide
## is running; a tool calls it to step time exactly. One call is one ENTER_FRAME of the glide.
func advance(seconds: float) -> void:
	_clock_msec += seconds * 1000.0
	if _gliding:
		_glide_step(seconds)
	if not _press_active and not _gliding:
		set_process(false)


# --- Signal handlers -----------------------------------------------------------------------


## ITEM_CLICK -> PartsList.selectItem (:546-554): select, reveal (scrollToSelected), then tell the garage.
## A release that ends a drag of 7 px or more is not a click (DECISIONS U3, original client's
## GarageList.as:245-271): the card's own toggle is undone and nothing is selected.
func _on_item_card_selected(item_id: String) -> void:
	var activated: bool = _double_click_id == item_id
	_double_click_id = ""
	if _drag_way >= MAX_DELTA_FOR_SELECT:
		_apply_selection()
		return
	_selected_id = item_id
	_apply_selection()
	scroll_to(item_id)
	item_selected.emit(item_id)
	if activated:
		item_activated.emit(item_id)


## A press on a card: the card still gets it (nothing is accepted here). The second press of a double-click is
## remembered: the card's own click, on the release, then activates it (see item_activated).
func _on_item_card_gui_input(event: InputEvent, card: GarageItemCard) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT and button.pressed:
		_double_click_id = card.item_id if button.double_click else ""
	_track_press(event, card)


## A press on the bar only stops the glide (it is inside the excluded area); the bar handles the rest.
func _on_scroll_bar_gui_input(event: InputEvent) -> void:
	_track_press(event, _scroll_bar)


func _on_scroll_bar_scroll_requested(new_position: float) -> void:
	_scroll_to_position(new_position)


## Everything that would make Godot's ScrollContainer scroll by itself is taken here: the wheel (the
## reference's step instead), the left press (ASSUMPTION: accepted so the ScrollContainer's own
## touchscreen drag never runs next to the reference drag) and touch / pan gestures (Flash had none).
func _on_scroll_gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button != null:
		if _scroll_by_wheel(event):
			_scroll.accept_event()
		elif button.button_index == MOUSE_BUTTON_LEFT:
			_track_press(event, _scroll)
			_scroll.accept_event()
		return
	if event is InputEventPanGesture or event is InputEventScreenDrag or event is InputEventScreenTouch:
		_scroll.accept_event()


func _on_scroll_resized() -> void:
	# setScrollProperties re-clamps the position to the new range (fl ScrollBar.as:323-335).
	_scroll_to_position(_scroll_x)


## The ScrollContainer's range follows the cards one layout pass late; the position is applied again
## once it has, so a value written before the layout is not lost to the old range's clamp.
func _on_h_scroll_bar_changed() -> void:
	_scroll_to_position(_scroll_x)


## Anything else that moved the ScrollContainer (its own clamp after a layout change) is adopted.
func _on_h_scroll_bar_value_changed(value: float) -> void:
	if absf(value - roundf(_scroll_x)) >= 1.0:
		_scroll_x = clampf(value, 0.0, max_scroll_position())
		_scroll_bar.configure(_scroll_x, _view_width(), max_scroll_position())


# --- Drag and glide (PartsList.as:113-173) ---------------------------------------------------


## onMouseDown1 (PartsList.as:113-127). The same press can reach this from a card and from its
## parents; only the first sighting (the control Godot gave the press, [param receiver]) starts the drag.
func _track_press(event: InputEvent, receiver: Control) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button == null or button.button_index != MOUSE_BUTTON_LEFT or not button.pressed:
		return
	_speed = 0.0
	_gliding = false
	if _press_active:
		return
	var excluded: Rect2 = _scroll_bar.get_global_rect().grow_side(SIDE_TOP, ADDITIONAL_SCROLL_AREA_HEIGHT)
	if excluded.has_point(button.global_position):
		return
	_press_receiver_id = receiver.get_instance_id()
	_press_active = true
	_drag_way = 0.0
	_previous_x = button.global_position.x
	_current_x = _previous_x
	_previous_msec = _clock_msec
	_current_msec = _clock_msec
	set_process_input(true)
	set_process(true)


## onMouseMove1 (PartsList.as:128-140).
func _follow_drag(x: float) -> void:
	_previous_x = _current_x
	_current_x = x
	_previous_msec = _current_msec
	_current_msec = _clock_msec
	var delta_x: float = _current_x - _previous_x
	_drag_way += absf(delta_x)
	if _drag_way > MAX_DELTA_FOR_SELECT:
		_scroll_to_position(_scroll_x - delta_x)


## onMouseUp1 (PartsList.as:141-155): the glide starts on every release, a zero speed ends it on the
## first frame.
func _release_drag(x: float) -> void:
	_press_active = false
	set_process_input(false)
	if not _press_receiver_alive():
		get_viewport().set_input_as_handled()
	var seconds: float = (_clock_msec - _previous_msec) / 1000.0
	if seconds == 0.0:
		seconds = ZERO_DT_SECONDS
	_speed = (x - _previous_x) / seconds
	_gliding = true
	set_process(true)


## onEnterFrame1 (PartsList.as:156-173): move, then decay while fast enough and strictly inside the
## range; otherwise stop at once (reaching either end stops the glide).
func _glide_step(seconds: float) -> void:
	_scroll_to_position(_scroll_x - _speed * seconds)
	if absf(_speed) > MIN_POSSIBLE_SPEED and _scroll_x > 0.0 and _scroll_x < max_scroll_position():
		_speed *= exp(-INERTIA_DECAY_PER_SECOND * seconds)
	else:
		_speed = 0.0
		_gliding = false


## A press that ends without its release (focus lost, button let go outside the window): no glide.
func _end_press() -> void:
	_press_active = false
	set_process_input(false)


## False once the control that took the press has been freed or hidden: Godot then has no one to give
## the release to.
func _press_receiver_alive() -> bool:
	var receiver: Control = instance_from_id(_press_receiver_id) as Control
	return receiver != null and receiver.is_inside_tree() and receiver.is_visible_in_tree()


## While _swallow_release: the next left release is taken; a new left press cancels the wait.
## Returns true when [param event] was taken.
func _take_orphan_release(event: InputEvent) -> bool:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button == null or button.button_index != MOUSE_BUTTON_LEFT:
		return false
	_swallow_release = false
	if not _press_active:
		set_process_input(false)
	if button.pressed:
		return false
	get_viewport().set_input_as_handled()
	return true


## killLists (PartsList.as:200-208): no press, no glide, no listeners.
func _stop_all() -> void:
	_press_active = false
	_gliding = false
	_speed = 0.0
	set_process_input(false)
	set_process(false)


## horizontalScrollPosition = value: clamped to 0 .. max by the list's scroll bar (fl
## ScrollBar.as:189-192), shown by %Scroll and the bar.
func _scroll_to_position(new_position: float) -> void:
	_scroll_x = clampf(new_position, 0.0, max_scroll_position())
	_update_window()
	_sync_scroll()


func _sync_scroll() -> void:
	var shown: int = roundi(_scroll_x)
	if _scroll.scroll_horizontal != shown:
		_scroll.scroll_horizontal = shown
	_scroll_bar.configure(_scroll_x, _view_width(), max_scroll_position())


## The cards' width, 203 px each (the last gap is CardsMargin's 3 px right margin), whether the cards exist or stand as a
## spacer. Computed, not read from the layout, so it is right on the frame the list changes.
func _content_width() -> float:
	return float(_item_ids.size()) * COLUMN_WIDTH


## availableWidth: the list is as wide as the strip (no vertical bar).
func _view_width() -> float:
	return _scroll.size.x


# --- Cards ---------------------------------------------------------------------------------


func _clear_cards() -> void:
	for id: String in _card_by_id:
		var card: GarageItemCard = _card_by_id[id]
		if is_instance_valid(card):
			# remove_child() first so the container forgets the card immediately;
			# queue_free() alone would keep it laid out until the end of the frame.
			_cards.remove_child(card)
			card.queue_free()
	_card_by_id.clear()
	_built_from = 0
	_built_to = 0


## The item indices [x, y) whose cards should exist at the present scroll position: all of them for a list up to
## WINDOW_THRESHOLD, else the cards in view plus WINDOW_MARGIN on either side.
func _wanted_range() -> Vector2i:
	var count: int = _item_ids.size()
	if count <= WINDOW_THRESHOLD:
		return Vector2i(0, count)
	var visible_range: Vector2i = _visible_range()
	return Vector2i(clampi(visible_range.x - WINDOW_MARGIN, 0, count), clampi(visible_range.y + WINDOW_MARGIN, 0, count))


## The item indices [x, y) the view shows at least a pixel of.
func _visible_range() -> Vector2i:
	var first_visible: int = int(floorf(_scroll_x / COLUMN_WIDTH))
	var last_visible: int = int(floorf((_scroll_x + maxf(_view_width(), COLUMN_WIDTH) - 1.0) / COLUMN_WIDTH))
	return Vector2i(first_visible, last_visible + 1)


## Moves the built range when the view has come within WINDOW_SLACK cards of an end of it that is not the end of the list.
func _update_window() -> void:
	var count: int = _item_ids.size()
	if count <= WINDOW_THRESHOLD:
		return
	var visible_range: Vector2i = _visible_range()
	var inside_left: bool = _built_from == 0 or visible_range.x - WINDOW_SLACK >= _built_from
	var inside_right: bool = _built_to == count or visible_range.y + WINDOW_SLACK <= _built_to
	if inside_left and inside_right and _built_to > _built_from:
		return
	_apply_window(_wanted_range(), false)


## Makes the cards of the items [param span] (from, to exclusive) exist, in order between the two spacers, and frees the
## others; a card that stays keeps its place and binding unless [param rebind_all] (the items, the state or the clock changed).
func _apply_window(span: Vector2i, rebind_all: bool) -> void:
	var wanted: Dictionary[String, bool] = {}
	for index: int in range(span.x, span.y):
		wanted[_item_ids[index]] = true
	# The built cards the new range does not want are the pool the new ones are re-bound from.
	var spare: Array[GarageItemCard] = []
	for child: Node in _cards.get_children():
		var existing: GarageItemCard = child as GarageItemCard
		if existing == null or not is_instance_valid(existing) or existing.is_queued_for_deletion():
			continue
		if _card_by_id.get(existing.item_id) != existing or not wanted.has(existing.item_id):
			spare.append(existing)
	for stale_id: String in _card_by_id.keys():
		if not wanted.has(stale_id):
			_card_by_id.erase(stale_id)
	for index: int in range(span.x, span.y):
		var id: String = _item_ids[index]
		var card: GarageItemCard = _card_by_id.get(id)
		var needs_bind: bool = rebind_all
		if card == null:
			if not spare.is_empty():
				card = spare.pop_back()
			else:
				card = _new_card()
				if card == null:
					break
			_card_by_id[id] = card
			needs_bind = true
		if needs_bind:
			card.bind(_item_rows[index], _bound_state, _bound_rank_id, _bound_now_unix)
			card.set_card_enabled(_enabled)
		# After the left spacer, in item order.
		_cards.move_child(card, 1 + index - span.x)
	# The cards the new list does not need leave at once, as _clear_cards() does it.
	for card: GarageItemCard in spare:
		_cards.remove_child(card)
		card.queue_free()
	_built_from = span.x
	_built_to = span.y
	var count: int = _item_ids.size()
	_left_spacer.visible = span.x > 0
	_left_spacer.custom_minimum_size = Vector2(float(span.x) * COLUMN_WIDTH - CARD_GAP, 0.0)
	_right_spacer.visible = span.y < count
	_right_spacer.custom_minimum_size = Vector2(float(count - span.y) * COLUMN_WIDTH - CARD_GAP, 0.0)
	_cards.move_child(_left_spacer, 0)
	_cards.move_child(_right_spacer, _cards.get_child_count() - 1)
	_apply_selection()


func _new_card() -> GarageItemCard:
	var card: GarageItemCard = ITEM_CARD_SCENE.instantiate() as GarageItemCard
	if card == null:
		push_error("GarageItemStrip: item_card.tscn root must have item_card.gd (GarageItemCard) attached")
		return null
	card.selected.connect(_on_item_card_selected)
	card.gui_input.connect(_on_item_card_gui_input.bind(card))
	_cards.add_child(card)
	return card


## A gap standing for the cards that are not built: it takes no input of its own (a press falls to the scroll container).
func _new_spacer() -> Control:
	var spacer: Control = Control.new()
	spacer.name = "Spacer"
	spacer.mouse_filter = Control.MOUSE_FILTER_PASS
	spacer.visible = false
	return spacer


func _apply_selection() -> void:
	for id: String in _card_by_id:
		_card_by_id[id].set_selected(id == _selected_id)


# --- Wheel scrolling -----------------------------------------------------------------------


## scrollList (PartsList.as:555-558): `horizontalScrollPosition -= e.delta * (Linux ? 50 : 10)`; Flash's
## delta is positive for wheel up, so up scrolls left. It does not touch a running glide.
## Returns true for every wheel event (press or release, horizontal wheels included, which do nothing:
## Flash had none), so the caller takes it and it reaches nothing behind the garage (DECISIONS U4).
func _scroll_by_wheel(event: InputEvent) -> bool:
	var mouse_button: InputEventMouseButton = event as InputEventMouseButton
	if mouse_button == null:
		return false
	var notches: float = 0.0
	match mouse_button.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			notches = 1.0
		MOUSE_BUTTON_WHEEL_DOWN:
			notches = -1.0
		MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT:
			return true
		_:
			return false
	if not mouse_button.pressed:
		return true
	# ASSUMPTION: precision devices report fractional factors, scaled the same way (Flash had whole
	# notches only); classic wheels report 1.0 (or 0.0 on some platforms).
	var factor: float = mouse_button.factor if mouse_button.factor > 0.0 else 1.0
	_scroll_to_position(_scroll_x - notches * factor * wheel_pixels_per_notch())
	return true


## Pixels one wheel notch scrolls the strip: Flash's delta (ASSUMPTION: 3 on Windows, 1 elsewhere) times
## the reference's 10 (50 on Linux), PartsList.as:557.
static func wheel_pixels_per_notch() -> float:
	var per_delta: float = LINUX_WHEEL_PIXELS_PER_DELTA if OS.get_name() == "Linux" else WHEEL_PIXELS_PER_DELTA
	return per_delta * ClassicScrollBar.wheel_delta_per_notch()


# --- Helpers -------------------------------------------------------------------------------


## The player's rank id from the cached PlayerProfile ("" when unknown).
func _profile_rank_id() -> String:
	var rank: Variant = AppState.player.get("rank")
	if rank is Dictionary:
		return _read_string(rank, "id")
	return ""


static func _read_string(data: Dictionary, key: String) -> String:
	var value: Variant = data.get(key)
	if value is String:
		return value
	if value is StringName:
		return String(value)
	return ""

