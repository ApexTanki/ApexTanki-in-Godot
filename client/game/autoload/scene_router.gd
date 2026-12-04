extends Node
## SceneRouter — screen state machine with an enforced transition table.
## main.gd registers the container once; screens call go_to_*() and never
## instantiate each other.

## A screen change is about to build the next screen: emitted before that screen enters the tree, with the screen being
## left (research perf.md C7). The leaving screen releases the shared asset caches it filled here. It is freed only at the
## end of the frame, AFTER the next screen's _ready, so a release in its _exit_tree would clear what the next screen had
## just filled.
signal screen_leaving(screen: int)

## leave_to_launcher() is handing the player back, with its reason ("" for none). Emitted before the launcher is
## started; the dev tools (tools/version_gate_check.tscn) read it.
signal launcher_requested(reason: String)

enum Screen { NONE, MAIN_MENU, LOADING, AUTH, LOBBY, GARAGE, BATTLE }

const SCREEN_PATHS: Dictionary = {
	Screen.MAIN_MENU: "res://scenes/main_menu/main_menu.tscn",
	Screen.LOADING: "res://scenes/loading/loading_screen.tscn",
	Screen.AUTH: "res://scenes/auth/auth_screen.tscn",
	Screen.LOBBY: "res://scenes/lobby/lobby.tscn",
	Screen.GARAGE: "res://scenes/garage/garage.tscn",
	Screen.BATTLE: "res://scenes/battle/battle.tscn",
}

## Resources the loading screen must load (threaded) before AUTH is shown. BATTLE is not
## preloaded: the battle screen loads its map itself (BATTLE_SPEC §4.1).
const PRELOAD_PATHS: Array[String] = [
	SCREEN_PATHS[Screen.AUTH],
	SCREEN_PATHS[Screen.LOBBY],
	SCREEN_PATHS[Screen.GARAGE],
]

## from → allowed targets (ARCHITECTURE.md "Allowed transitions" + GARAGE_SPEC.md §2 +
## BATTLE_SPEC.md §4.1).
##
## NONE → LOADING and LOADING → LOBBY are the launcher handoff: started with a session
## the client skips the menu and the auth screen entirely and loads straight into the
## lobby. The older NONE → MAIN_MENU → LOADING → AUTH path is still here because the
## client stays runnable on its own from the editor.
const _ALLOWED_TRANSITIONS: Dictionary = {
	Screen.NONE: [Screen.MAIN_MENU, Screen.LOADING],
	Screen.MAIN_MENU: [Screen.LOADING],
	Screen.LOADING: [Screen.AUTH, Screen.LOBBY, Screen.MAIN_MENU],
	Screen.AUTH: [Screen.LOBBY, Screen.MAIN_MENU],
	Screen.LOBBY: [Screen.AUTH, Screen.GARAGE, Screen.BATTLE],
	Screen.GARAGE: [Screen.LOBBY, Screen.AUTH],
	Screen.BATTLE: [Screen.LOBBY, Screen.GARAGE, Screen.AUTH],
}

const SETTING_LAUNCHER_EXECUTABLE: String = "game/launcher/executable_path"
const SETTING_LAUNCHER_PROJECT: String = "game/launcher/project_path"

## Reasons leave_to_launcher() passes on as "++ --<reason>" (client/launcher/scenes/launcher/launcher.gd):
## the player logged out in the game - the launcher then forgets the account and ends the session on the server
## instead of coming back signed in - or the server refused this client as outdated (close 4426), and the launcher
## comes up showing UPDATE.
const LEAVE_LOGOUT: String = "logout"
const LEAVE_UPDATE: String = "update-required"

## Screen value currently shown.
var current_screen: int = Screen.NONE

## Where the loading screen goes when it finishes. LOBBY for a launcher handoff, AUTH
## for the standalone editor flow. go_to_loading() sets it.
var loading_target: int = Screen.AUTH

## True when main.gd was handed a session by the launcher. The client then has no way to
## re-authenticate on its own, so losing the session means going back to the launcher
## rather than to a login form that is not there.
var started_from_launcher: bool = false

var _container: Node = null
var _current_node: Node = null


## Called once by main.gd with %ScreenContainer.
func register_container(container: Node) -> void:
	_container = container


## True once main.gd registered a live container (dev tools that instantiate screens directly
## have none, so they must not route).
func has_container() -> bool:
	return _container != null and is_instance_valid(_container)


func go_to_main_menu() -> void:
	_transition_to(Screen.MAIN_MENU)


## [param target] is where the loading screen goes once every preload is in: LOBBY when
## the launcher handed over a session, AUTH for the standalone editor flow.
func go_to_loading(target: int = Screen.AUTH) -> void:
	loading_target = target
	_transition_to(Screen.LOADING)


## Login and registration live in the launcher alone, so the client cannot recover from
## a lost session by itself: it starts the launcher again and closes.
##
## Falls back to the client's own auth screen only when there is no launcher configured
## and this is an editor run, which is what keeps the client debuggable standalone.
## [param reason] is LEAVE_LOGOUT, LEAVE_UPDATE or "" (the session was lost: the launcher
## renews a remembered one without asking for the password).
func leave_to_launcher(reason: String = "") -> void:
	launcher_requested.emit(reason)
	var executable: String = str(ProjectSettings.get_setting(SETTING_LAUNCHER_EXECUTABLE, "")).strip_edges()
	var arguments: PackedStringArray = PackedStringArray()
	if executable.is_empty() and OS.has_feature("editor"):
		var project_path: String = str(ProjectSettings.get_setting(SETTING_LAUNCHER_PROJECT, "")).strip_edges()
		if not project_path.is_empty():
			executable = OS.get_executable_path()
			arguments = PackedStringArray(["--path", project_path])
	if not reason.is_empty():
		arguments.append_array(PackedStringArray(["++", "--" + reason]))

	if executable.is_empty() or not FileAccess.file_exists(executable):
		if OS.has_feature("editor"):
			push_warning("SceneRouter: no launcher configured; falling back to the client's own auth screen.")
			go_to_auth()
			return
		push_error("SceneRouter: no launcher configured and no auth screen to fall back to; quitting.")
		get_tree().quit()
		return

	if OS.create_process(executable, arguments) <= 0:
		push_error("SceneRouter: could not start the launcher at %s" % executable)
		if OS.has_feature("editor"):
			go_to_auth()
			return
	get_tree().quit()


func go_to_auth() -> void:
	_transition_to(Screen.AUTH)


func go_to_lobby() -> void:
	_transition_to(Screen.LOBBY)


func go_to_garage() -> void:
	_transition_to(Screen.GARAGE)


func go_to_battle() -> void:
	_transition_to(Screen.BATTLE)


func _transition_to(target: int) -> void:
	if not _is_transition_allowed(current_screen, target):
		push_warning("SceneRouter: transition %s → %s is not allowed; ignored." % [_screen_name(current_screen), _screen_name(target)])
		return
	if _container == null or not is_instance_valid(_container):
		push_error("SceneRouter: no container registered; call register_container() from main.gd first.")
		return
	var path_value: Variant = SCREEN_PATHS.get(target, "")
	if typeof(path_value) != TYPE_STRING or str(path_value).is_empty():
		push_error("SceneRouter: no scene path for screen %s." % _screen_name(target))
		return
	var scene_path: String = path_value
	var packed: PackedScene = _load_packed_scene(scene_path)
	if packed == null:
		push_error("SceneRouter: failed to load %s." % scene_path)
		return
	var instance: Node = packed.instantiate()
	if instance == null:
		push_error("SceneRouter: failed to instantiate %s." % scene_path)
		return

	screen_leaving.emit(current_screen)
	var previous: Node = _current_node
	_current_node = instance
	current_screen = target
	_container.add_child(instance)
	if previous != null and is_instance_valid(previous):
		previous.queue_free()


func _is_transition_allowed(from_screen: int, to_screen: int) -> bool:
	var allowed_value: Variant = _ALLOWED_TRANSITIONS.get(from_screen, [])
	if typeof(allowed_value) != TYPE_ARRAY:
		return false
	var allowed: Array = allowed_value
	return allowed.has(to_screen)


## Uses the threaded result when the loading screen finished it, else a blocking load().
func _load_packed_scene(scene_path: String) -> PackedScene:
	var resource: Resource = null
	var thread_status: ResourceLoader.ThreadLoadStatus = ResourceLoader.load_threaded_get_status(scene_path)
	if thread_status == ResourceLoader.THREAD_LOAD_LOADED:
		resource = ResourceLoader.load_threaded_get(scene_path)
	elif ResourceLoader.exists(scene_path):
		resource = load(scene_path)
	if resource is PackedScene:
		return resource as PackedScene
	return null


func _screen_name(screen: int) -> String:
	var key: Variant = Screen.find_key(screen)
	if typeof(key) == TYPE_STRING:
		return key
	return str(screen)
