class_name GlFxaa
extends CanvasLayer
## The Anti-aliasing option's FXAA on OpenGL 3.3 Core (rendering/gl/README.md "FXAA"): a full-screen pass of
## rendering/gl/gl_fxaa.gdshader — the Mobile renderer's own FXAA — over its viewport's 3D picture, where Vulkan has
## Viewport.screen_space_aa, which the Compatibility renderer ignores. GlRenderer gives one to the root window and to
## every SubViewport, the viewports ViewportRules gives FXAA to on Vulkan.
##
## WHERE IT SITS. Vulkan's FXAA filters the 3D frame and nothing drawn over it; a canvas layer draws after the 3D world
## in layer order, and its screen texture is the frame as drawn so far. LAYER is above the space maps' aurora, which is
## the 3D background (SpaceSky.CANVAS_LAYER, -128, drawn behind the world through Environment.BG_CANVAS), and below the
## weather overlay (-1) and the HUD (0), so the pass sees the 3D world alone, as Vulkan's does.
##
## It draws only while the option asks for FXAA and its viewport has a 3D camera (a 2D screen has nothing for it to
## filter and would pay for a copy of the screen every frame).

const LAYER: int = -64
const SHADER: Shader = preload("res://rendering/gl/gl_fxaa.gdshader")

var _rect: ColorRect = null


func _init() -> void:
	name = "GlFxaa"
	layer = LAYER
	_rect = ColorRect.new()
	_rect.name = "Pass"
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = SHADER
	_rect.material = material
	add_child(_rect)
	visible = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(_delta: float) -> void:
	var wanted: bool = GraphicsSettings.aa_mode() == GraphicsSettings.AA_MODE_FXAA and get_viewport().get_camera_3d() != null
	if wanted != visible:
		visible = wanted
