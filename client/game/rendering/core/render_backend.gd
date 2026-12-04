class_name RenderBackend
extends RefCounted
## RenderBackend — static, cached answers about the renderer this process runs on: the rendering
## method the engine started with, and whether there is a screen and a RenderingDevice at all. The one
## place that reads the engine's renderer name, so no other script spells a comparison of its own. The
## renderer is chosen when the process starts and cannot change while it runs, so every answer is
## resolved once (_resolve()) and then only read.
##
## THE RENDERER (docs/GRAPHICS_SPEC.md §8 "Renderer")
## The game renders with Godot's Mobile renderer on Vulkan by default (the owner's decision of 2026-10-09:
## "only mobile vulkan"; before that it was Forward+ on Vulkan). Since 2026-10-22 (owner request: "OpenGL 3.3
## Core alongside the existing Vulkan renderer") the launcher can start it on the Compatibility renderer
## instead, which on Windows is a desktop OpenGL 3.3 Core context: the launcher passes the engine's own
## --rendering-method / --rendering-driver arguments, and RendererGuard refuses a process that did not get the
## renderer it was asked for. project.godot turns the engine's fallback chain off for both
## (rendering_device/fallback_to_d3d12, fallback_to_opengl3 and gl_compatibility/fallback_to_angle false), so a
## machine without a usable driver gets an error instead of another renderer. Everything the OpenGL renderer
## draws differently, and what the game does about it, is rendering/gl/README.md. What the Mobile renderer
## is, read from the engine's source (Godot 4.7.2), and what the game does about it:
##   * It never merges identical meshes into one draw, so a map's props are batched when it loads
##     (StaticWorld).
##   * A mesh is lit by at most 8 omni lights and wears at most 8 decals; a light whose cull mask is 0
##     is not counted, which is how GraphicsSettings.register_effect_light() holds a light dark.
##   * The scene is drawn into a 10-bit buffer (an HDR one would turn the HUD's blending linear).
##   * It does not hand its colour buffer to a compute pass, so the colour grade is the Environment's
##     colour-correction table and not a CompositorEffect (ColorGrade).
##
## UNDER --headless the engine runs its dummy renderer: nothing is drawn and there is no
## RenderingDevice. is_headless() and has_rendering_device() say so; method() still names the rendering
## method the process was started with. What changes in a 32-bit process (SettingsStore.is_x86_32()):
##   * the directional shadow atlas is capped at RenderConstants.SHADOW_ATLAS_CAP (4096²), which no
##     level exceeds any more: the cap is a no-op kept for the tools that read
##     GraphicsSettings.shadow_atlas_size() (ShadowRules.atlas_size());
##   * the first-run defaults are lower (SettingsStore "PLATFORM DEFAULTS").
## Everything else — every level of every row — is the same on both architectures.

## RenderingServer.get_current_rendering_method() of the renderer the game ships on.
const METHOD_MOBILE: String = "mobile"
## RenderingServer.get_current_rendering_method() of the OpenGL 3.3 Core renderer the launcher can choose.
const METHOD_COMPATIBILITY: String = "gl_compatibility"
## DisplayServer.get_name() of a --headless process: no window, no screen.
const HEADLESS_DISPLAY_NAME: String = "headless"

## The answers, read from the engine once by _resolve().
static var _resolved: bool = false
static var _method: String = ""
static var _headless: bool = false
static var _has_rendering_device: bool = false


## The rendering method this process started with (RenderingServer.get_current_rendering_method()):
## METHOD_MOBILE, or METHOD_COMPATIBILITY when the launcher started the game on OpenGL 3.3 Core.
static func method() -> String:
	_resolve()
	return _method


## True when this process draws with the Compatibility renderer — desktop OpenGL 3.3 Core — and so needs the
## rendering/gl/ parts that make it draw the Vulkan picture. False under --headless: the dummy renderer draws
## nothing. Shaders do not ask this: they test `CURRENT_RENDERER == RENDERER_COMPATIBILITY` in their own
## preprocessor, which the engine defines from the same rendering method.
static func is_compatibility() -> bool:
	_resolve()
	return _method == METHOD_COMPATIBILITY and not _headless


## True in a --headless process: there is no window and no screen (so no refresh rate to fit a cap to
## and no presentation mode to ask for), and the dummy renderer draws nothing.
static func is_headless() -> bool:
	_resolve()
	return _headless


## True while a RenderingDevice exists: with a window. False under --headless, whose dummy renderer has
## none. What a tool that measures GPU time or reads a frame back needs.
static func has_rendering_device() -> bool:
	_resolve()
	return _has_rendering_device


static func _resolve() -> void:
	if _resolved:
		return
	_method = RenderingServer.get_current_rendering_method()
	_headless = DisplayServer.get_name() == HEADLESS_DISPLAY_NAME
	_has_rendering_device = RenderingServer.get_rendering_device() != null
	_resolved = true
