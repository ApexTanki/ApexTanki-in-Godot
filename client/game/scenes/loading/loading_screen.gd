extends Control
## Loading screen. Starts a threaded load of every path in SceneRouter.PRELOAD_PATHS behind the original game's
## loading window (LoaderWindow: a tip picture and the green bar; here over the launcher's battle painting instead of
## the window's own riveted background, so the handover from the launcher looks continuous), keeps the screen up for
## at least MIN_DISPLAY_SECONDS and then hands over to SceneRouter.loading_target exactly once. Any failed or invalid
## load shows LOADING_FAILED and a Back button.
##
## The bar does not show the load's progress, as the original's never did (DishonestProgressBar): it creeps while the
## resources load, and when they are in, LoaderWindow runs it to the end and only then does the screen hand over.
##
## The completed threaded requests are deliberately NOT collected here: SceneRouter picks
## them up with ResourceLoader.load_threaded_get() when it switches screens
## (ARCHITECTURE.md, SceneRouter).

const MIN_DISPLAY_SECONDS: float = 0.6
const DANGER_COLOR: Color = Color(0.937, 0.267, 0.267, 1.0)

@onready var _loader: LoaderWindow = %Loader
@onready var _status_label: Label = %StatusLabel
@onready var _back_button: Button = %BackButton

var _paths: Array[String] = []
var _elapsed: float = 0.0
## Set once we either transitioned or failed; blocks every further poll/transition.
var _finished: bool = false
var _failed: bool = false
## Translation key of the status line, so a locale change re-renders whatever is showing.
var _status_key: String = "LOADING_FAILED"


func _ready() -> void:
	_back_button.pressed.connect(_on_back_button_pressed)
	_refresh_texts()

	# Bound for the lobby with no session: an exported client started on its own rather
	# than by the launcher. There is no login form here to offer, so say where the door is.
	if SceneRouter.loading_target == SceneRouter.Screen.LOBBY and not AppState.is_authenticated():
		_fail("LOADING_LAUNCHER_REQUIRED")
		return

	_loader.show_loader()
	_start_loading()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_refresh_texts()


func _process(delta: float) -> void:
	if _finished:
		return
	_elapsed += delta

	var all_loaded: bool = true
	for resource_path: String in _paths:
		var status: int = ResourceLoader.load_threaded_get_status(resource_path)
		if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			all_loaded = false
		elif status != ResourceLoader.THREAD_LOAD_LOADED:
			# THREAD_LOAD_FAILED or THREAD_LOAD_INVALID_RESOURCE.
			push_warning("LoadingScreen: threaded load of '%s' failed (status %d)." % [resource_path, status])
			_fail("LOADING_FAILED")
			return

	if all_loaded and _elapsed >= MIN_DISPLAY_SECONDS:
		_complete()


## Collects the paths to preload (deduplicated, empty entries skipped) and starts one
## threaded request per path. A request that cannot even be started counts as a failure.
func _start_loading() -> void:
	_paths.clear()
	var bound_for_lobby: bool = SceneRouter.loading_target == SceneRouter.Screen.LOBBY
	var auth_path: String = str(SceneRouter.SCREEN_PATHS.get(SceneRouter.Screen.AUTH, ""))
	for path: String in SceneRouter.PRELOAD_PATHS:
		if path.is_empty() or _paths.has(path):
			continue
		# On the launcher handoff the auth screen is dead weight: the client never shows it.
		if bound_for_lobby and path == auth_path:
			continue
		_paths.append(path)

	for resource_path: String in _paths:
		var error: int = ResourceLoader.load_threaded_request(resource_path, "", true)
		if error != OK:
			push_warning("LoadingScreen: load_threaded_request('%s') returned error %d." % [resource_path, error])
			_fail("LOADING_FAILED")
			return


## Everything is in: the loading window runs its bar to the end (LoaderWindow.hide_loader) and the screen hands over
## when the window has gone. Guarded so it runs once.
func _complete() -> void:
	if _finished:
		return
	_finished = true
	set_process(false)
	_loader.finished.connect(_hand_over, CONNECT_ONE_SHOT)
	_loader.hide_loader()


## Hands over to whichever screen SceneRouter was pointed at: the lobby after a launcher
## handoff, the auth screen on a standalone editor run.
func _hand_over() -> void:
	if SceneRouter.loading_target == SceneRouter.Screen.LOBBY:
		SceneRouter.go_to_lobby()
	else:
		SceneRouter.go_to_auth()
	if SceneRouter.current_screen == SceneRouter.Screen.LOADING:
		# The router could not load/instantiate the next screen (it logged the error):
		# show the failure state instead of leaving the player on a finished bar.
		_finished = false
		_fail("LOADING_FAILED")


## Failure state: the loading window goes, the status text in danger colour and the Back button visible and focused.
func _fail(status_key: String) -> void:
	if _finished:
		return
	_finished = true
	_failed = true
	_status_key = status_key
	set_process(false)
	_loader.cancel()
	_status_label.add_theme_color_override("font_color", DANGER_COLOR)
	_status_label.visible = true
	_refresh_texts()
	_back_button.disabled = false
	_back_button.visible = true
	_back_button.grab_focus()


## Re-applies the code-built text (called on NOTIFICATION_TRANSLATION_CHANGED too).
## Safe before the @onready variables are assigned.
func _refresh_texts() -> void:
	if _status_label == null:
		return
	_status_label.text = tr(_status_key)
	_back_button.text = tr("COMMON_BACK")


## Back goes wherever the player came from: the launcher when it started this process (or
## was meant to), the client's own menu on a standalone editor run.
func _on_back_button_pressed() -> void:
	if _back_button.disabled:
		return
	_back_button.disabled = true
	if SceneRouter.started_from_launcher or SceneRouter.loading_target == SceneRouter.Screen.LOBBY:
		SceneRouter.leave_to_launcher()
		return
	SceneRouter.go_to_main_menu()
	if SceneRouter.current_screen == SceneRouter.Screen.LOADING:
		# The router refused the transition (it logs a warning); keep Back usable.
		_back_button.disabled = false
