class_name RankUpPopup
extends Control
## The rank-up notice (docs/UI_SPEC.md "Rank-up popup"): the server's `profile.rank.up` (docs/PROTOCOL.md), which
## NetClient re-emits as [signal EventBus.rank_up_received] after it applied the profile the message carries. Hosted
## once, by main.tscn on its RankUpLayer (CanvasLayer 90: over every screen and the in-battle garage's layer 50, under
## the toasts' 100), so a rank earned in a battle, in the garage or by a promo code shows wherever the player is.
##
## A small classic window — ClassicSkin.window() with the green inner, the look of the garage's ConfirmAlert: the big
## rank icon of the rank reached, RANKUP_TITLE, one RANKUP_TEXT line per rank crossed (they scroll past
## MAX_VISIBLE_LINES), RANKUP_REWARD with the crystal sign when the server credited crystals, and an OK button.
## Messages queue: each closes on OK or after AUTO_CLOSE_SECONDS, and the next one follows at once.
##
## It never takes the keyboard: the root has focus_behavior_recursive DISABLED, so no node of the window (the OK button,
## the scroll bar) can be focused by a click, and the window reads no keys — the tank keeps driving and a battle chat
## being typed keeps its field. Only the window takes the mouse (a click on it must not fire, as on the HUD); while the
## battle holds the mouse captured, the whole popup ignores the mouse (mouse_behavior_recursive DISABLED), so a shot
## fired at the screen's centre is never swallowed by it — it then closes by its timer.
## ASSUMPTION (no original counterpart is ported): the window, its texts and the 8 s auto-close are this port's own.

## How long one rank-up stays up without an OK.
const AUTO_CLOSE_SECONDS: float = 8.0
## The rank lines show at most this many at once; more (a promo code's Recruit → Legend crosses 30) scroll.
const MAX_VISIBLE_LINES: int = 10
## The window fades in over this long (alpha only; nothing moves).
const FADE_SECONDS: float = 0.2
## The reward line's colour: the top bar's indicator green, which its crystal counter wears (TopBar.INDICATOR_COLOR).
const REWARD_COLOR: Color = Color(0.070588, 1.0, 0.0, 1.0)
## The small crystal of the garage's price lines (ConfirmAlert).
const DIAMOND_SYMBOL: String = "assets.Diamond@1"
const RANK_KEY_PREFIX: String = "RANK_"

@onready var _window: PanelContainer = %Window
@onready var _inner: PanelContainer = %Inner
@onready var _rank_icon: TextureRect = %RankIcon
@onready var _title_label: Label = %TitleLabel
@onready var _lines_scroll: ScrollContainer = %LinesScroll
@onready var _lines: VBoxContainer = %Lines
@onready var _reward_row: HBoxContainer = %RewardRow
@onready var _diamond: TextureRect = %Diamond
@onready var _reward_label: Label = %RewardLabel
@onready var _ok_button: Button = %OkButton

## Payloads waiting behind the one on screen, oldest first.
var _queue: Array[Dictionary] = []
## The payload on screen ({} while hidden) and what was read from it.
var _current: Dictionary = {}
var _crossed: Array[Dictionary] = []
var _reward_crystals: int = 0
var _seconds_left: float = 0.0
var _fade: Tween = null


func _ready() -> void:
	visible = false
	set_process(false)
	_window.mouse_filter = Control.MOUSE_FILTER_STOP
	_window.add_theme_stylebox_override("panel", ClassicSkin.window())
	_inner.add_theme_stylebox_override("panel", ClassicSkin.inner_window("green"))
	ClassicSkin.style_default_button(_ok_button)
	_diamond.texture = ClassicSkin.texture(DIAMOND_SYMBOL)
	_reward_label.add_theme_color_override("font_color", REWARD_COLOR)
	_ok_button.pressed.connect(_on_ok_button_pressed)
	EventBus.rank_up_received.connect(_on_event_bus_rank_up_received)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready() and visible:
		_render()


func _process(delta: float) -> void:
	_follow_mouse_capture()
	advance(delta)


# --- Public API (the EventBus handler and tools) ----------------------------------------------------------------------


## Queues one `profile.rank.up` payload; shows it at once when nothing else is up. A payload that names no rank at all
## (no `ranks`, no rankBefore / rankAfter, no player rank) is dropped with a warning.
func show_rank_up(payload: Dictionary) -> void:
	if crossed_ranks(payload).is_empty():
		push_warning("RankUpPopup: a profile.rank.up that names no rank was ignored.")
		return
	_queue.append(payload.duplicate(true))
	if not visible:
		_show_next()


## The OK button's action (tools; the button calls it too): closes this rank-up and shows the next queued one.
func press_ok() -> void:
	if visible:
		_show_next()


## Runs the auto-close clock by [param seconds] (called every frame by _process; tools drive it by hand).
func advance(seconds: float) -> void:
	if not visible:
		return
	_seconds_left -= seconds
	if _seconds_left <= 0.0:
		_show_next()


func is_showing() -> bool:
	return visible


## Lands the fade-in at once (tools: a capture shows the window, not a frame of its entrance).
func finish_transitions() -> void:
	if _fade != null and _fade.is_valid():
		_fade.kill()
	_fade = null
	_window.modulate.a = 1.0


func queued_count() -> int:
	return _queue.size()


## What is on screen (tools): `{ visible, rank_id, icon, title, lines: Array[String], reward_visible, reward_text,
## seconds_left, queued }`.
func state() -> Dictionary:
	var line_texts: Array[String] = []
	for child: Node in _lines.get_children():
		if child is Label:
			line_texts.append((child as Label).text)
	return {
		"visible": visible,
		"rank_id": _final_rank_id(),
		"icon": _rank_icon.texture,
		"title": _title_label.atr(_title_label.text),
		"lines": line_texts,
		"reward_visible": _reward_row.visible,
		"reward_text": _reward_label.text,
		"seconds_left": _seconds_left,
		"queued": _queue.size(),
	}


## The ranks [param payload] crossed, ascending, as `{ id, name }` (name "" when the server sent none): its `ranks`
## list; without one, the ladder between rankBefore and rankAfter (1-based indexes into GarageFormat.RANK_IDS); without
## those either, the rank of its `player`. Every field is read defensively (JSON floats, nulls, missing keys).
static func crossed_ranks(payload: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var ranks_value: Variant = payload.get("ranks", [])
	if ranks_value is Array:
		for entry: Variant in ranks_value as Array:
			if entry is Dictionary:
				var rank: Dictionary = _read_rank(entry as Dictionary)
				if not String(rank["id"]).is_empty():
					result.append(rank)
	if not result.is_empty():
		return result
	var before: int = maxi(_read_int(payload, "rankBefore"), 0)
	var after: int = mini(_read_int(payload, "rankAfter"), GarageFormat.RANK_IDS.size())
	for index: int in range(before + 1, after + 1):
		result.append({"id": GarageFormat.RANK_IDS[index - 1], "name": ""})
	if not result.is_empty():
		return result
	var player_value: Variant = payload.get("player", null)
	if player_value is Dictionary:
		var rank_value: Variant = (player_value as Dictionary).get("rank", null)
		if rank_value is Dictionary:
			var player_rank: Dictionary = _read_rank(rank_value as Dictionary)
			if not String(player_rank["id"]).is_empty():
				result.append(player_rank)
	return result


# --- Showing ----------------------------------------------------------------------------------------------------------


func _show_next() -> void:
	if _queue.is_empty():
		_current = {}
		_crossed = []
		visible = false
		set_process(false)
		return
	_current = _queue.pop_front()
	_crossed = crossed_ranks(_current)
	_reward_crystals = maxi(_read_int(_current, "rewardCrystals"), 0)
	_seconds_left = AUTO_CLOSE_SECONDS
	_render()
	_follow_mouse_capture()
	visible = true
	set_process(true)
	_fade_in()


func _render() -> void:
	_rank_icon.texture = ClassicSkin.rank_texture(_final_rank_id())
	for child: Node in _lines.get_children():
		_lines.remove_child(child)
		child.queue_free()
	for rank: Dictionary in _crossed:
		var line: Label = Label.new()
		line.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		line.text = tr("RANKUP_TEXT").format({"rank": _rank_name(rank)})
		_lines.add_child(line)
	_fit_lines()
	_reward_row.visible = _reward_crystals > 0
	_reward_label.text = tr("RANKUP_REWARD").format({"crystals": GarageFormat.price(_reward_crystals)})


## The list is as tall as its lines, up to MAX_VISIBLE_LINES of them; past that it scrolls (from the top).
func _fit_lines() -> void:
	var count: int = _lines.get_child_count()
	var shown: int = mini(count, MAX_VISIBLE_LINES)
	var line_height: float = (_lines.get_child(0) as Control).get_combined_minimum_size().y if count > 0 else 0.0
	var separation: float = float(_lines.get_theme_constant("separation"))
	_lines_scroll.custom_minimum_size.y = line_height * shown + separation * maxi(shown - 1, 0)
	_lines_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if count > MAX_VISIBLE_LINES \
			else ScrollContainer.SCROLL_MODE_DISABLED
	_lines_scroll.scroll_vertical = 0


## The rank reached: the last one crossed ("" while hidden).
func _final_rank_id() -> String:
	if _crossed.is_empty():
		return ""
	var last: Dictionary = _crossed[_crossed.size() - 1]
	return String(last["id"])


## RANK_<ID> in the current language; the server's own name when that key is missing; the id as a last resort.
func _rank_name(rank: Dictionary) -> String:
	var rank_id: String = rank["id"]
	var key: String = RANK_KEY_PREFIX + rank_id.to_upper()
	var translated: String = tr(key)
	if translated != key:
		return translated
	var server_name: String = String(rank["name"]).strip_edges()
	return server_name if not server_name.is_empty() else rank_id.capitalize()


## The whole popup ignores the mouse while the battle holds it captured (see the class notes).
func _follow_mouse_capture() -> void:
	var captured: bool = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED if captured else Control.MOUSE_BEHAVIOR_INHERITED


func _fade_in() -> void:
	if _fade != null and _fade.is_valid():
		_fade.kill()
	_window.modulate.a = 0.0
	_fade = create_tween()
	_fade.tween_property(_window, "modulate:a", 1.0, FADE_SECONDS)


# --- Defensive readers ------------------------------------------------------------------------------------------------


static func _read_rank(source: Dictionary) -> Dictionary:
	var id_value: Variant = source.get("id", "")
	var name_value: Variant = source.get("name", "")
	return {
		"id": (String(id_value) if id_value is String or id_value is StringName else "").strip_edges().to_lower(),
		"name": String(name_value) if name_value is String or name_value is StringName else "",
	}


## JSON numbers arrive as float; ints, floats and numeric strings are read, anything else is 0.
static func _read_int(source: Dictionary, key: String) -> int:
	var value: Variant = source.get(key, 0)
	match typeof(value):
		TYPE_INT, TYPE_FLOAT:
			return int(value)
		TYPE_STRING:
			var value_text: String = value
			return int(value_text) if value_text.is_valid_int() else 0
		_:
			return 0


# --- Signal handlers --------------------------------------------------------------------------------------------------


func _on_event_bus_rank_up_received(payload: Dictionary) -> void:
	show_rank_up(payload)


func _on_ok_button_pressed() -> void:
	press_ok()
