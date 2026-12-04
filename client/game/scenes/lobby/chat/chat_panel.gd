extends PanelContainer
## Lobby "COMMUNICATOR" panel: global chat history, live messages and the composer.
## Talks only to EventBus / AppState / NetClient (never to sibling panels).

const MESSAGE_SCENE: PackedScene = preload("res://scenes/lobby/chat/chat_message.tscn")
## Maximum rows kept in the list; the oldest rows are freed first.
const MAX_ROWS: int = 200
## The list auto-scrolls after an append only if the user was this close to the bottom.
const AUTO_SCROLL_THRESHOLD_PX: float = 40.0

## Translation key shown in the header. The lobby and the garage (its left third, owner request of 2026-10-09) both keep
## the default, which is also the key ClassicSkin.apply_window() draws the CHAT tab picture for. A key auto-translates.
@export var header_key: String = "LOBBY_CHAT_HEADER"

@onready var _header: Label = %Header
@onready var _status_label: Label = %StatusLabel
@onready var _scroll: ScrollContainer = %Scroll
@onready var _messages: VBoxContainer = %Messages
@onready var _message_input: LineEdit = %MessageInput
@onready var _send_button: Button = %SendButton


func _ready() -> void:
	ClassicSkin.apply_window(self, header_key)
	if not header_key.strip_edges().is_empty():
		_header.text = header_key
	EventBus.chat_history_received.connect(_on_event_bus_chat_history_received)
	EventBus.chat_message_received.connect(_on_event_bus_chat_message_received)
	EventBus.connection_state_changed.connect(_on_event_bus_connection_state_changed)
	_send_button.pressed.connect(_on_send_button_pressed)
	_message_input.text_submitted.connect(_on_message_input_text_submitted)
	# The lobby may open while the socket is still connecting (or after a drop):
	# reflect the real state immediately instead of waiting for the next change.
	_apply_connection_state(NetClient.connection_state)
	# chat.history arrives once per socket, but this panel is re-created on every
	# LOBBY<->GARAGE switch: render what NetClient already cached in AppState.
	# (On a fresh login the cache is still empty and the history signal fills it.)
	if not AppState.chat_messages.is_empty():
		_on_event_bus_chat_history_received(AppState.chat_messages)


# --- EventBus -----------------------------------------------------------------

func _on_event_bus_chat_history_received(messages: Array) -> void:
	_render_rows(messages)


func _on_event_bus_chat_message_received(message: Dictionary) -> void:
	_append_row(message)


## Replaces the rows with [param messages] (oldest first; only the newest MAX_ROWS are kept).
func _render_rows(messages: Array) -> void:
	_clear_rows()
	var own_id: String = _get_own_player_id()
	# Server sends oldest first; keep only the newest MAX_ROWS.
	var first_index: int = maxi(0, messages.size() - MAX_ROWS)
	for i: int in range(first_index, messages.size()):
		var entry: Variant = messages[i]
		if entry is Dictionary:
			_add_row(entry, own_id)
	# A replaced list always shows its newest messages.
	_scroll_to_bottom()


func _append_row(message: Dictionary) -> void:
	# Measure before the append: the new row changes the scroll range.
	var was_near_bottom: bool = _is_near_bottom()
	_add_row(message, _get_own_player_id())
	_trim_rows()
	if was_near_bottom:
		_scroll_to_bottom()


func _on_event_bus_connection_state_changed(state: int) -> void:
	_apply_connection_state(state)


# --- Composer -----------------------------------------------------------------

func _on_send_button_pressed() -> void:
	_send_current_text()


func _on_message_input_text_submitted(_submitted_text: String) -> void:
	_send_current_text()


func _send_current_text() -> void:
	var trimmed: String = _message_input.text.strip_edges()
	if trimmed.is_empty():
		return
	var sent: bool = NetClient.send_message("chat.send", {"text": trimmed})
	if sent:
		_message_input.clear()
	else:
		EventBus.toast_requested.emit(tr("ERROR_CONNECTION_LOST"))
	# Clicking the button moves focus away; give it back so the user can keep typing.
	if _message_input.editable:
		_message_input.grab_focus()


func _apply_connection_state(state: int) -> void:
	var online: bool = state == NetClient.ConnectionState.CONNECTED
	_status_label.visible = not online
	_message_input.editable = online
	_send_button.disabled = not online


# --- Rows ---------------------------------------------------------------------

func _add_row(message: Dictionary, own_id: String) -> void:
	var row: ChatMessageRow = MESSAGE_SCENE.instantiate() as ChatMessageRow
	if row == null:
		push_error("ChatPanel: chat_message.tscn root is not a ChatMessageRow")
		return
	_messages.add_child(row)
	var sender_id: String = _string_field(message, "playerId")
	var is_own: bool = not own_id.is_empty() and sender_id == own_id
	row.set_message(message, is_own)


func _trim_rows() -> void:
	# remove_child() first so get_child_count() shrinks immediately;
	# queue_free() alone would leave the child counted until end of frame.
	while _messages.get_child_count() > MAX_ROWS:
		var oldest: Node = _messages.get_child(0)
		_messages.remove_child(oldest)
		oldest.queue_free()


func _clear_rows() -> void:
	for child: Node in _messages.get_children():
		_messages.remove_child(child)
		child.queue_free()


# --- Scrolling ----------------------------------------------------------------

func _is_near_bottom() -> bool:
	var bar: VScrollBar = _scroll.get_v_scroll_bar()
	if bar == null:
		return true
	# Scrollable range ends at max_value - page; distance <= 0 means "at the bottom"
	# (also true while the content is shorter than the viewport).
	var distance_to_bottom: float = bar.max_value - bar.page - bar.value
	return distance_to_bottom <= AUTO_SCROLL_THRESHOLD_PX


func _scroll_to_bottom() -> void:
	# Layout (RichTextLabel fit_content + container sort) settles next frame.
	await get_tree().process_frame
	if not is_instance_valid(self) or not is_inside_tree():
		return
	var bar: VScrollBar = _scroll.get_v_scroll_bar()
	if bar == null:
		return
	_scroll.scroll_vertical = int(bar.max_value)


# --- Helpers ------------------------------------------------------------------

func _get_own_player_id() -> String:
	var player: Dictionary = AppState.player
	return _string_field(player, "id")


## Reads a string field defensively: missing key or JSON null both yield "".
static func _string_field(source: Dictionary, key: String) -> String:
	var value: Variant = source.get(key, "")
	if value == null:
		return ""
	return str(value)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		ClassicSkin.apply_window(self, header_key)
