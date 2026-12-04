extends Control
## Main — root scene. Hosts the current screen (via SceneRouter), owns the toast
## layer and performs the clean shutdown on window close.

const TOAST_DURATION_SECONDS: float = 3.0
const ERROR_KEY_PREFIX: String = "ERROR_"
const ERROR_KEY_GENERIC: String = "ERROR_GENERIC"
## Written by the launcher, named on this process's command line after ++.
const SESSION_ARGUMENT_PREFIX: String = "--session-file="
## The most queued toasts that wait (EventBus.toast_queued); newer ones beyond it are dropped.
## ASSUMPTION (PROJECT_POLICY): a small FIFO; no source names its size.
const TOAST_QUEUE_LIMIT: int = 8

@onready var _ui_fx: UiFx = %UiFx
@onready var _screen_container: Control = %ScreenContainer
@onready var _toast_label: Label = %ToastLabel

## Incremented per toast; a timer only hides the label if it is still the latest toast.
var _toast_generation: int = 0
## EventBus.toast_queued texts waiting for the label, oldest first. A burst of queued toasts is shown one after another
## instead of each replacing the last; toast_requested keeps its replace-at-once behaviour.
var _toast_queue: Array[String] = []


func _ready() -> void:
	get_window().min_size = GraphicsSettings.window_min_size()
	_toast_label.visible = false
	# Screens fade in as they are added to the container (UiFx).
	_ui_fx.screen_container = _screen_container
	SceneRouter.register_container(_screen_container)
	EventBus.toast_requested.connect(_on_event_bus_toast_requested)
	EventBus.server_error.connect(_on_event_bus_server_error)
	EventBus.toast_queued.connect(_on_event_bus_toast_queued)
	_start()


## The launcher owns the account. It authenticates, writes a single-use handoff file and
## starts this process with `++ --session-file=<path>`. With a session in hand the client
## skips the menu and the auth screen and loads straight into the lobby - there is no
## login form here any more.
##
## With no session: an editor run falls back to the old standalone flow, which is what
## keeps the client debuggable on its own, while an exported build goes to the loading
## screen, which says to start from the launcher.
func _start() -> void:
	# A process on the wrong renderer (RendererGuard) or without its game data (ReleaseBuild) is quitting: the launcher,
	# still waiting, keeps the handoff.
	if RendererGuard.refused() or ReleaseBuild.failed():
		return
	var session: Dictionary = _consume_handoff()
	if not session.is_empty():
		SceneRouter.started_from_launcher = true
		AppState.set_session(str(session["accessToken"]), session["player"])
		NetClient.connect_realtime()
		SceneRouter.go_to_loading(SceneRouter.Screen.LOBBY)
		return
	if OS.has_feature("editor"):
		SceneRouter.go_to_main_menu()
		return
	SceneRouter.go_to_loading(SceneRouter.Screen.LOBBY)


## Reads the handoff file named on the command line and deletes it straight away: it is
## single use, and a file holding a live token has no business outliving the launch.
## Returns {} when there is no usable session to take.
func _consume_handoff() -> Dictionary:
	var path: String = ""
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with(SESSION_ARGUMENT_PREFIX):
			path = argument.substr(SESSION_ARGUMENT_PREFIX.length())
			break
	if path.is_empty():
		return {}

	var text: String = ""
	if FileAccess.file_exists(path):
		var file: FileAccess = FileAccess.open(path, FileAccess.READ)
		if file == null:
			push_warning("Main: could not read the handoff file at %s (error %d)." % [path, FileAccess.get_open_error()])
		else:
			text = file.get_as_text()
			file.close()
		DirAccess.remove_absolute(path)
	else:
		push_warning("Main: the handoff file named on the command line is not there: %s" % path)

	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		push_warning("Main: the handoff file did not contain a JSON object.")
		return {}
	var handoff: Dictionary = parsed
	var token: String = str(handoff.get("accessToken", ""))
	var player_value: Variant = handoff.get("player", {})
	if token.is_empty() or not (player_value is Dictionary):
		push_warning("Main: the handoff file had no usable session in it.")
		return {}
	return {"accessToken": token, "player": player_value}


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		NetClient.disconnect_realtime()
		get_tree().quit()


func _on_event_bus_toast_requested(toast_text: String) -> void:
	_show_toast(toast_text)


## A queued toast shows at once when the label is free, else after the ones before it (FIFO).
func _on_event_bus_toast_queued(toast_text: String) -> void:
	if not _toast_label.visible:
		_show_toast(toast_text)
	elif _toast_queue.size() < TOAST_QUEUE_LIMIT:
		_toast_queue.append(toast_text)


## Server errors become toasts: ERROR_<CODE_UPPER> when translated, else ERROR_GENERIC.
func _on_event_bus_server_error(code: String, _message: String) -> void:
	var translated: String = tr(ERROR_KEY_GENERIC)
	if not code.is_empty():
		var key: String = ERROR_KEY_PREFIX + code.to_upper()
		var candidate: String = tr(key)
		if candidate != key:
			translated = candidate
	_show_toast(translated)


func _show_toast(toast_text: String) -> void:
	_toast_generation += 1
	var generation: int = _toast_generation
	_toast_label.text = toast_text
	_toast_label.visible = true
	await get_tree().create_timer(TOAST_DURATION_SECONDS).timeout
	if not is_instance_valid(self) or not is_inside_tree():
		return
	if generation != _toast_generation:
		return
	_toast_label.visible = false
	if not _toast_queue.is_empty():
		_show_toast(_toast_queue.pop_front())
