extends Node
## ReleaseBuild — what the installed public build does before anything else runs (client/deploy/README.md).
## Neither of the two steps below happens in the editor or in an ordinary export: each is gated on the
## "arena_public" feature tag, which only the "Windows Alpha" export preset sets. A development run
## (the editor binary) gets one thing instead: its relative [game] folders made absolute
## ([method resolve_dev_folders]).
##
## 1. Settings. Every setting that has an `.arena_public` override in project.godot (the public
##    server's URLs, the data folders inside the data pack, the launcher next to the client) is
##    copied over its base key in memory, never saved. The game reads its settings with
##    ProjectSettings.get_setting(), which ignores feature overrides (only get_setting_with_override()
##    applies them), so without this step the release would keep the developer's own folders and
##    server. "{exe_dir}" in a value becomes the folder of this executable.
## 2. Game data. What the development build reads from the owner's folders (maps, tank models, weapon
##    art, sounds ...) ships as the category packs DATA_PACKS (arena_core.pck ...) next to the executable,
##    AES-256 encrypted with the key compiled into the release engine, and is mounted here under
##    res://gamedata/ (and the 2019 shot effects' pictures at their own res://assets/ paths). _init() runs
##    before any other autoload is constructed, so nothing can look for the data earlier. A missing or
##    unreadable pack stops the game (EXIT_DATA) instead of opening a lobby whose battles cannot load; the
##    launcher then downloads the packs again.
##
## Must stay the FIRST autoload in project.godot.

const FEATURE_PUBLIC: String = "arena_public"
const OVERRIDE_SUFFIX: String = "." + FEATURE_PUBLIC
const EXE_DIR_TOKEN: String = "{exe_dir}"
## The game data's category packs (2026-10-23, CLIENT_OPTIMIZATION_REPORT.md): client/deploy/windows/packer/gamedata.json
## puts every file into exactly one of them, and an update downloads only the packs that changed. Mounted in this order;
## build_release.ps1 refuses a config whose packs are not exactly these.
const DATA_PACKS: PackedStringArray = ["arena_core", "arena_maps", "arena_props", "arena_tanks", "arena_weapons", "arena_cosmetics"]
## Each pack's marker, written by pack_gamedata.gd; read back to prove the mount worked (a pack built with another key
## mounts nothing).
const DATA_PACK_MARKER_FORMAT: String = "res://gamedata/_packs/%s.json"
## The one pack of the releases before the split (1.1.0b), still mounted when the category packs are not there: a Check
## build beside an old pack, and a development pack written with --out.
const LEGACY_DATA_PACK_FILE: String = "arena_data.pck"
const LEGACY_DATA_PACK_MARKER: String = "res://gamedata/pack_info.json"
## The exit code of a process whose game data did not load: the launcher, still waiting with its handoff file, tells it
## from RendererGuard's 3 (scenes/main/main.gd leaves the handoff untouched in both cases).
const EXIT_DATA: int = 4

var _failed: bool = false


func _init() -> void:
	if not OS.has_feature(FEATURE_PUBLIC):
		resolve_dev_folders()
		return
	apply_overrides()
	var problem: String = mount_data_pack()
	if not problem.is_empty():
		_failed = true
		push_error("ReleaseBuild: " + problem)
		# Started by the launcher (a --session-file), which is still waiting: it reads EXIT_DATA, says so and downloads the
		# data again (ClientUpdater.request_repair), so no alert holds the process. Started by hand, the player is told
		# where the repair is.
		var from_launcher: bool = false
		for argument: String in OS.get_cmdline_user_args():
			from_launcher = from_launcher or argument.begins_with("--session-file=")
		if not from_launcher:
			OS.alert("The game data could not be loaded (%s).\nStart LineageTanks from its launcher to repair it." % problem, "LineageTanks")


func _ready() -> void:
	if _failed:
		get_tree().quit(EXIT_DATA)


## True when this public build's data did not load and the process is quitting: the main scene must not take the
## launcher's single-use handoff then.
func failed() -> bool:
	return _failed


## Copies every "<key>.arena_public" setting over "<key>" for this run.
static func apply_overrides() -> void:
	var exe_dir: String = OS.get_executable_path().get_base_dir()
	for property: Dictionary in ProjectSettings.get_property_list():
		var setting_key: String = property.get("name", "")
		if not setting_key.ends_with(OVERRIDE_SUFFIX):
			continue
		var value: Variant = ProjectSettings.get_setting(setting_key)
		if value is String and (value as String).contains(EXE_DIR_TOKEN):
			value = (value as String).replace(EXE_DIR_TOKEN, exe_dir).simplify_path()
		ProjectSettings.set_setting(setting_key.trim_suffix(OVERRIDE_SUFFIX), value)


## Development runs only (the editor binary, never an export): a [game] String that starts with "res://../" names a folder
## beside the project (client/gamedata, client/launcher, server/mapdata) and becomes its absolute path in memory, never
## saved. DirAccess does not leave res://, so the readers cannot take the relative form themselves.
static func resolve_dev_folders() -> void:
	if not OS.has_feature("editor"):
		return
	for property: Dictionary in ProjectSettings.get_property_list():
		var setting_key: String = property.get("name", "")
		if not setting_key.begins_with("game/") or setting_key.ends_with(OVERRIDE_SUFFIX):
			continue
		var value: Variant = ProjectSettings.get_setting(setting_key)
		if value is String and (value as String).begins_with("res://../"):
			ProjectSettings.set_setting(setting_key, ProjectSettings.globalize_path(value).simplify_path())


## Mounts the game data from the executable's folder: every DATA_PACKS pack, or - when the first of them is not there -
## the legacy single arena_data.pck. "" when it worked, else what went wrong (the first problem).
static func mount_data_pack() -> String:
	var folder: String = OS.get_executable_path().get_base_dir()
	if not FileAccess.file_exists(folder.path_join(DATA_PACKS[0] + ".pck")) and FileAccess.file_exists(folder.path_join(LEGACY_DATA_PACK_FILE)):
		return _mount(folder.path_join(LEGACY_DATA_PACK_FILE), LEGACY_DATA_PACK_MARKER)
	for pack_name: String in DATA_PACKS:
		var problem: String = _mount(folder.path_join(pack_name + ".pck"), DATA_PACK_MARKER_FORMAT % pack_name)
		if not problem.is_empty():
			return problem
	return ""


static func _mount(pack: String, marker: String) -> String:
	if not FileAccess.file_exists(pack):
		return "%s is missing" % pack.get_file()
	if not ProjectSettings.load_resource_pack(pack, false):
		return "%s could not be opened" % pack.get_file()
	if not FileAccess.file_exists(marker):
		return "%s is damaged" % pack.get_file()
	return ""
