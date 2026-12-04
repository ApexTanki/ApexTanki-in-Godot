class_name SpaceSky
extends CanvasLayer
## The space maps' background (owner request, 2026-09-18): the owner's procedural aurora + starfield
## shader (sky/space_aurora_canvas.gdshader, used verbatim — do not edit that file) painted on a
## full-screen ColorRect and shown BEHIND the 3D world through Environment.BG_CANVAS. It replaces the
## six-face cube skybox the space maps used to show.
##
## The cube skybox is still built and left on Environment.sky, because it is the map's ambient-light
## and reflection source and because GraphicsSettings leaves an Environment that has no Sky alone
## entirely. So the map's lighting is unchanged: only what is DRAWN behind the map changes. This
## shader needs no texture at all — the stars, the curtains and the background gradient are all
## computed in it — so there is nothing to resample from the map's faces and nothing to cache.
##
## A SPACE MAP IS NOW THE ONLY MAP WITH A SKY (2026-09-18: "delete every skybox except space mode's").
## Every other map has Environment.sky cleared and a flat background instead, which is also why
## GraphicsSettings' sky==null branch — once only the garage's flat backdrop — now covers them too.
##
## HOW IT SITS BEHIND THE 3D WORLD. A CanvasLayer always draws in screen space, and inside one
## viewport 2D is drawn OVER 3D, so a plain overlay would cover the map. Environment.BG_CANVAS is the
## one mechanism that puts a canvas behind the 3D scene: the renderer uses every canvas layer whose id
## is <= Environment.background_canvas_max_layer as the 3D background. This node's own layer is
## CANVAS_LAYER — well below the weather overlay's -1 and the HUD's 0, so only the aurora becomes the
## background and everything else still draws on top of the map. It also tags the Environment with
## GraphicsSettings.SPACE_SKY_CANVAS_META so GraphicsSettings.apply_to_environment() — which runs on
## the map's first frame and again on every mid-battle GRAPHICS change — keeps BG_CANVAS instead of
## resetting the background to BG_SKY.
##
## THE SKYBOX SWITCH. With the player's Skybox option off, GraphicsSettings puts the background back
## to its plain colour (BG_COLOR). The aurora must not draw then: on BG_COLOR the canvas layer is no
## longer the background, and its opaque ColorRect would cover the whole map. So the ColorRect's
## visibility follows GraphicsSettings.skybox_enabled(), refreshed on every GraphicsSettings.changed.
##
## Built entirely in code — no .tscn, no imported asset — so the battle scene file is left untouched,
## which matters in a repository with no version control.

## The owner's canvas aurora shader, loaded once per process.
const SHADER_PATH: String = "res://scenes/battle/map/sky/space_aurora_canvas.gdshader"
## This layer's id. Very negative so it sits below the weather overlay (-1) and the HUD (0): with
## Environment.background_canvas_max_layer set to the same value, the aurora is the only canvas layer
## used as the 3D background and everything else draws normally on top of the map.
const CANVAS_LAYER: int = -128
## Runs _process() late — after PlayerTank has re-aimed the battle camera for this frame — so the
## camera pose fed to the shader is this frame's, not the previous one, and the sky never lags a turn.
const PROCESS_PRIORITY: int = 500

## The shader's camera uniforms, written every frame so the sky is a world-fixed skybox the camera
## looks around (see the shader's own comment). camera_basis is the camera's world rotation, the other
## two its lens; together they rebuild each pixel's view ray inside the shader.
const UNIFORM_CAMERA_BASIS: StringName = &"camera_basis"
const UNIFORM_CAMERA_TAN_HALF_FOV: StringName = &"camera_tan_half_fov"
const UNIFORM_CAMERA_ASPECT: StringName = &"camera_aspect"

## The compiled shader, shared by every SpaceSky in the process.
static var _shader: Shader = null

## The Environment this node put BG_CANVAS on, so _exit_tree() can take the tag back off it.
var _environment: Environment = null
var _rect: ColorRect = null
## The aurora's ShaderMaterial, so _process() can write the camera uniforms into it.
var _material: ShaderMaterial = null


## Builds the aurora background for [param environment] and returns it; the caller adds it to the
## battle scene (BattleScreen, tools/map_preview.gd) and frees it when the map changes. Call it after
## MapEnvironment.apply_skybox(), which builds the cube sky this node leaves assigned for ambient and
## whose final GraphicsSettings pass this node's own background overrides.
static func create(environment: Environment) -> SpaceSky:
	var node: SpaceSky = SpaceSky.new()
	node.name = "SpaceSky"
	node.layer = CANVAS_LAYER

	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _aurora_shader()

	var rect: ColorRect = ColorRect.new()
	rect.name = "Aurora"
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The background must never swallow a click meant for the tank or the HUD in front of it.
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.material = material
	node._rect = rect
	node._material = material
	node.process_priority = PROCESS_PRIORITY
	node.add_child(rect)

	node._configure_environment(environment)
	return node


func _ready() -> void:
	_rect.visible = GraphicsSettings.skybox_enabled()
	GraphicsSettings.changed.connect(_on_graphics_settings_changed)


## Writes the current camera pose into the shader every frame, so the sky stays put in the world while
## the camera turns. Nothing to do while the aurora is hidden (skybox off) or before a camera exists.
func _process(_delta: float) -> void:
	if _material == null or _rect == null or not _rect.visible or not is_inside_tree():
		return
	var viewport: Viewport = get_viewport()
	if viewport == null:
		return
	var camera: Camera3D = viewport.get_camera_3d()
	if camera == null or not is_instance_valid(camera):
		return
	var view_size: Vector2 = viewport.get_visible_rect().size
	var aspect: float = view_size.x / maxf(view_size.y, 1.0)
	# Camera3D.fov is the vertical fov with the default KEEP_HEIGHT and the horizontal one with
	# KEEP_WIDTH; the shader's ray is built from the vertical half-angle, so convert the latter.
	var tan_half: float = tan(deg_to_rad(camera.fov) * 0.5)
	if camera.keep_aspect == Camera3D.KEEP_WIDTH:
		tan_half /= maxf(aspect, 0.0001)
	_material.set_shader_parameter(UNIFORM_CAMERA_BASIS, camera.global_transform.basis.orthonormalized())
	_material.set_shader_parameter(UNIFORM_CAMERA_TAN_HALF_FOV, tan_half)
	_material.set_shader_parameter(UNIFORM_CAMERA_ASPECT, aspect)


## Points [param environment] at this canvas as its background and records that on the Environment so
## GraphicsSettings keeps it there. Leaves Environment.sky exactly as apply_skybox() built it (the
## ambient / reflection source).
func _configure_environment(environment: Environment) -> void:
	if environment == null:
		return
	_environment = environment
	environment.set_meta(GraphicsSettings.SPACE_SKY_CANVAS_META, CANVAS_LAYER)
	environment.background_mode = Environment.BG_CANVAS
	environment.background_canvas_max_layer = CANVAS_LAYER


## Skybox on → the aurora is the background and is shown; skybox off → GraphicsSettings has switched
## the Environment to a plain BG_COLOR, so the opaque aurora is hidden to keep it off the map.
func _on_graphics_settings_changed() -> void:
	if _rect != null:
		_rect.visible = GraphicsSettings.skybox_enabled()


## The aurora is this node's to place, not to keep: an Environment that outlives this node must lose
## the tag, so a later GraphicsSettings pass puts its cube-face sky back instead of a BG_CANVAS with no
## canvas behind it. has_meta() guards the remove because remove_meta() errors on an absent key, and
## the Environment may already be gone during teardown (is_instance_valid).
func _exit_tree() -> void:
	if _environment != null and is_instance_valid(_environment) \
			and _environment.has_meta(GraphicsSettings.SPACE_SKY_CANVAS_META):
		_environment.remove_meta(GraphicsSettings.SPACE_SKY_CANVAS_META)


static func _aurora_shader() -> Shader:
	if _shader == null:
		_shader = load(SHADER_PATH) as Shader
	return _shader
