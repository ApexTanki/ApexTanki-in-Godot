extends ColorRect
## AnimatedBackground - owns the aurora shader on the loading screen's backdrop.
##
## The shader animates itself from TIME, so this script does two things only: it keeps
## the shader's aspect uniform honest (the ribbons and the dot matrix are drawn in
## aspect-corrected space, so they would smear without it) and it lowers the frame rate
## while the window sits unfocused - a full-screen shader has no business burning a GPU
## on a window nobody is looking at.
##
## It never writes Engine.max_fps itself: GraphicsSettings is its only writer, and the
## player's FPS mode governs this screen like every other. The unfocused throttle is a
## temporary ceiling under that cap (GraphicsSettings.set_background_fps_limit()), set on
## focus-out or at once when the screen opens in an unfocused window, and lifted again on
## focus-in and when the screen leaves the tree, so a loading screen closed while unfocused
## can never leave the game at idle_fps. GraphicsSettings holds a ceiling of its own while the
## application is unfocused, apart from this one, so a screen that leaves in an unfocused window
## hands it back to that ceiling and never to the full cap.

const UNIFORM_ASPECT: StringName = &"aspect"

## Frame-rate ceiling while the window does not have focus, frames per second. The
## backdrop keeps moving, just slowly.
@export_range(1, 60, 1) var idle_fps: int = 10

var _shader_material: ShaderMaterial = null


func _ready() -> void:
	_shader_material = material as ShaderMaterial
	if _shader_material == null:
		push_warning("AnimatedBackground: no ShaderMaterial assigned; the backdrop will not animate.")
	resized.connect(_on_resized)
	_on_resized()
	# A screen that opens while the window is already unfocused (the player alt-tabbed during the
	# transition) gets no focus-out of its own, so it starts throttled; the next focus-in lifts it.
	# DisplayServer reports focus under --headless, so a headless tool is never throttled.
	if not DisplayServer.window_is_focused():
		GraphicsSettings.set_background_fps_limit(idle_fps)


func _exit_tree() -> void:
	GraphicsSettings.set_background_fps_limit(0)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_IN:
			GraphicsSettings.set_background_fps_limit(0)
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			GraphicsSettings.set_background_fps_limit(idle_fps)


func _on_resized() -> void:
	if _shader_material == null or size.y <= 0.0:
		return
	_shader_material.set_shader_parameter(UNIFORM_ASPECT, size.x / size.y)
