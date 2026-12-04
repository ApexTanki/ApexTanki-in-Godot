extends Node
## RendererGuard — refuses a game process that is not drawing with the renderer the launcher asked for (owner
## request of 2026-10-22: "OpenGL 3.3 Core alongside the existing Vulkan renderer", chosen in the launcher only;
## docs/GRAPHICS_SPEC.md §8).
##
## The launcher starts the game with the engine's own arguments for the renderer the player picked, before `++`, and
## names that pick after it: `--renderer=vulkan` with `--rendering-method mobile --rendering-driver vulkan`, or
## `--renderer=opengl3` with `--rendering-method gl_compatibility --rendering-driver opengl3`. project.godot switches
## every engine fallback off (rendering_device/fallback_to_d3d12, fallback_to_opengl3, gl_compatibility/
## fallback_to_angle), so the engine either starts what it was asked for or stops with its own message. This is the
## second line: it compares what the engine actually started (RenderingServer.get_current_rendering_driver_name() and
## .get_current_rendering_method()) and, for OpenGL, that the context is version 3.3 or later
## (RenderingServer.get_video_adapter_api_version()); the context is a core profile, which is what the engine's
## Windows driver asks WGL for. When anything is off it tells the player in an alert, the launcher's handoff file is
## never read (scenes/main/main.gd asks refused() first, so the launcher is still there) and the process quits with
## EXIT_RENDERER, which the launcher reports with a pointer to its renderer menu. The renderer is never swapped here.
##
## Without the argument — an editor run, a dev tool, run_client.cmd — nothing is checked: whatever renderer was
## started from the command line is the one meant.
##
## Must stay the second autoload in project.godot, right after ReleaseBuild: _init() runs before any other autoload
## exists, so nothing can build a scene on a refused renderer first.

## The user argument the launcher passes after `++`.
const ARGUMENT_PREFIX: String = "--renderer="
## The two values it takes (the launcher's LauncherSettings writes the same two).
const RENDERER_VULKAN: String = "vulkan"
const RENDERER_OPENGL3: String = "opengl3"
## What each value must produce: [driver name, rendering method, what the alert calls it].
const EXPECTED: Dictionary[String, Array] = {
	RENDERER_VULKAN: ["vulkan", "mobile", "Vulkan"],
	RENDERER_OPENGL3: ["opengl3", "gl_compatibility", "OpenGL 3.3 Core"],
}
## The lowest OpenGL version the Compatibility renderer is asked for, major * 100 + minor.
const MIN_GL_VERSION: int = 303
## The exit code of a refused process. The launcher reads it (client/launcher/scenes/loading/loading_screen.gd).
const EXIT_RENDERER: int = 3

var _refused: bool = false


func _init() -> void:
	var requested: String = requested_renderer(OS.get_cmdline_user_args())
	if requested.is_empty():
		return
	if not EXPECTED.has(requested):
		push_warning("RendererGuard: unknown %s'%s'; nothing checked." % [ARGUMENT_PREFIX, requested])
		return
	var problem: String = check(requested, RenderingServer.get_current_rendering_driver_name(),
		RenderingServer.get_current_rendering_method(), RenderingServer.get_video_adapter_api_version())
	if problem.is_empty():
		return
	_refused = true
	push_error("RendererGuard: " + problem.replace("\n", " "))
	OS.alert(problem, TranslationServer.translate("RENDERER_GUARD_TITLE"))


func _ready() -> void:
	if _refused:
		get_tree().quit(EXIT_RENDERER)


## True when this process was refused: it is quitting, and nothing may act on the launcher's handoff.
func refused() -> bool:
	return _refused


## The renderer [param user_args] (OS.get_cmdline_user_args()) ask for, lower-cased; "" when they name none.
static func requested_renderer(user_args: PackedStringArray) -> String:
	for argument: String in user_args:
		if argument.begins_with(ARGUMENT_PREFIX):
			return argument.trim_prefix(ARGUMENT_PREFIX).strip_edges().to_lower()
	return ""


## The message for a process asked for [param requested] that got driver [param driver], method [param method] and
## API version [param api_version]; "" when it is the renderer asked for. Static, so a check can feed it any answer.
static func check(requested: String, driver: String, method: String, api_version: String) -> String:
	var expected: Array = EXPECTED[requested]
	if driver != str(expected[0]) or method != str(expected[1]):
		var got: String = "%s (%s, %s)" % [api_name(driver), driver, method]
		return TranslationServer.translate("RENDERER_GUARD_MISMATCH") % [str(expected[2]), got]
	if requested == RENDERER_OPENGL3 and gl_version(api_version) < MIN_GL_VERSION:
		return TranslationServer.translate("RENDERER_GUARD_GL_VERSION") % api_version
	return ""


## major * 100 + minor of an OpenGL version string ("3.3.0 NVIDIA 591.86", "4.6.0 - Build 31.0.101.5186"); 0 when
## it does not start with one.
static func gl_version(api_version: String) -> int:
	var parts: PackedStringArray = api_version.strip_edges().split(" ", false, 1)
	if parts.is_empty():
		return 0
	var numbers: PackedStringArray = parts[0].split(".")
	if numbers.size() < 2 or not numbers[0].is_valid_int() or not numbers[1].is_valid_int():
		return 0
	return int(numbers[0]) * 100 + int(numbers[1])


## What a player calls the API behind a driver name.
static func api_name(driver: String) -> String:
	if driver.begins_with("opengl3"):
		return "OpenGL"
	if driver == "d3d12":
		return "Direct3D 12"
	if driver == "vulkan":
		return "Vulkan"
	return driver
