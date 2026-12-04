class_name ChatMessageRow
extends PanelContainer
## One row of the lobby chat, rendered as bbcode:
## "[color=muted]HH:MM[/color] [b][color=name]username[/color][/b]: text".
## User-provided content is escaped ("[" -> "[lb]") before it reaches the bbcode parser.
## A system row (the dict NetClient builds from "chat.system", `system: true`) is the reply to this client's own chat
## command (docs/CHAT_COMMANDS_SPEC.md §6.8): one green text, no name, no tooltip — the reference's ChatOutputLine in
## system mode, name "" and colour 8454016 (TankiVerse client-main controls/chat/ChatOutputLine.as:62-90; Lobby.as:153,
## :235-243, where a system line without "yellow" takes greenColor).

## 8454016 = 0x80FF80, the reference lobby's system-line colour (Lobby.as:153 greenColor).
const SYSTEM_COLOR: String = "#80ff80"
const TIME_COLOR: String = "#8194ac"
const OWN_NAME_COLOR: String = "#59ff32"
const OTHER_NAME_COLOR: String = "#59ff32"
const FALLBACK_TIME: String = "--:--"
## "YYYY-MM-DDTHH:MM:SS" is exactly 19 characters; anything after that
## (fractional seconds, "Z") is dropped before parsing.
const ISO_CORE_LENGTH: int = 19

var _message: Dictionary = {}
var _is_own: bool = false

@onready var _body: RichTextLabel = %Body


func _ready() -> void:
	# set_message() may have been called before this node entered the tree.
	if not _message.is_empty():
		_render()


## Binds a ChatMessage dictionary (PROTOCOL.md) to this row.
## `is_own` colours the sender name with the accent colour.
func set_message(message: Dictionary, is_own: bool) -> void:
	_message = message
	_is_own = is_own
	_render()


func _notification(what: int) -> void:
	# A system row's text is a translation of its code (CONVENTIONS rule 8); a user row re-renders unchanged.
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_render()


func _render() -> void:
	if _body == null:
		return
	if _message.get("system", false) == true:
		var code: String = _string_of(_message.get("code", ""))
		var fallback: String = _string_of(_message.get("text", ""))
		_body.tooltip_text = ""
		_body.text = "[color=%s]%s[/color]" % [SYSTEM_COLOR, escape_bbcode(ChatSystemText.text_for(code, fallback, false))]
		return
	_body.tooltip_text = format_time(_string_of(_message.get("sentAtUtc", "")))
	var username: String = escape_bbcode(_string_of(_message.get("username", "")))
	var body_text: String = escape_bbcode(_string_of(_message.get("text", "")))
	var name_color: String = OWN_NAME_COLOR if _is_own else OTHER_NAME_COLOR
	_body.text = "[color=%s]%s:[/color] %s" % [name_color, username, body_text]


## Escapes user content so it can never open a bbcode tag.
static func escape_bbcode(raw: String) -> String:
	return raw.replace("[", "[lb]")


## Converts an ISO-8601 UTC timestamp (e.g. "2026-09-12T16:48:50.6543210Z")
## into a local "HH:MM" string. Returns "--:--" for anything unparsable.
static func format_time(iso_utc: String) -> String:
	if iso_utc.length() < ISO_CORE_LENGTH:
		return FALLBACK_TIME
	var core: String = iso_utc.substr(0, ISO_CORE_LENGTH)
	var separator_ok: bool = core[10] == "T" or core[10] == " "
	if core[4] != "-" or core[7] != "-" or not separator_ok or core[13] != ":" or core[16] != ":":
		return FALLBACK_TIME
	var unix_utc: int = Time.get_unix_time_from_datetime_string(core)
	var time_zone: Dictionary = Time.get_time_zone_from_system()
	var bias_minutes: int = int(time_zone.get("bias", 0))
	var local_time: Dictionary = Time.get_datetime_dict_from_unix_time(unix_utc + bias_minutes * 60)
	var hour: int = int(local_time.get("hour", 0))
	var minute: int = int(local_time.get("minute", 0))
	return "%02d:%02d" % [hour, minute]


## JSON null must render as "" rather than the literal "<null>".
static func _string_of(value: Variant) -> String:
	if value == null:
		return ""
	return str(value)
