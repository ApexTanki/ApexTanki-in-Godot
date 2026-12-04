class_name DamageIndicatorEffect
extends Control
## One floating damage number — the original's `DamageIndicatorEffect` (client-to-original
## alternativa/tanks/sfx/damageindicator/DamageIndicatorEffect.as; the same effect is client-main
## alternativa/tanks/models/battlefield/effects/DamageUpEffect.as). A 60 x 20 bitmap of the number, drawn in MyriadPro 16
## with the shadow filter, hangs on a Sprite3D that has `perspectiveScale = false` (constant pixel size) and
## `depthTest = false` (drawn over everything, :44-49, :113-117). Here the same thing is a Control of the battle's HUD
## layer that [BattleDamageIndicators] projects from the world point every frame — a screen-space overlay is exactly a
## sprite with no perspective scale and no depth test.
##
## [b]Motion[/b] (`play`, :68-90, the constants :26-30 in centimetres, here in metres at 0.01): the number starts at its
## origin and rises. For the first POP_HEIGHT_M it climbs at POP_SPEED_M_S (a quick pop), then at REST_SPEED_M_S. While it
## is under REST_HEIGHT_M it is opaque; above that it fades linearly to nothing at MAX_HEIGHT_M, and the first step with a
## negative alpha ends it. Each effect draws two random numbers in [-0.5, 0.5] (`init`, :109-110) and leans sideways by
## height × each of them (:70-71), so a stream of hits does not stack in one column. The position is set from the height
## BEFORE the step (:70-75), as here.
##
## [b]Look[/b]: the Label of the HUD (client-main controls/Label.as — MyriadPro, 2 px TextField gutter) at size 16
## (:50) with `Filters.SHADOW_FILTERS` = `GlowFilter(0, 0.8, 4, 4, 3)` (client-main filters/Filters.as:7-9), drawn into a
## 60 x 20 bitmap (:113) whose centre is the anchor (a Sprite3D's default origin is 0.5, 0.5). The shadow is the project's
## Flash glow ([code]flash_glow.gdshader[/code], the shader of the user titles and the battle log).
## The text is left in the box and not re-centred, as the original's `BitmapData.draw(label)` leaves it. The bitmap's own
## clip (a shadow that would leave the 60 x 20 box) is not reproduced: the digits sit well inside it.

## `POP_HEIGHT` 100, `REST_HEIGHT` 250, `MAX_HEIGHT` 300 cm (DamageIndicatorEffect.as:26-28).
const POP_HEIGHT_M: float = 1.0
const REST_HEIGHT_M: float = 2.5
const MAX_HEIGHT_M: float = 3.0
## `POP_SPEED` 1000, `REST_SPEED` 100 cm/s (:29-30).
const POP_SPEED_M_S: float = 10.0
const REST_SPEED_M_S: float = 1.0
## `new BitmapData(60, 20, true, 0)` (:113) — the sprite's size on screen, in pixels.
const BOX_SIZE: Vector2 = Vector2(60.0, 20.0)
## The label: controls/Label.as (MyriadPro, the 2 px TextField gutter) at `label.size = 16` (:50).
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const FONT_SIZE: int = 16
const TEXT_GUTTER: float = 2.0
## `GlowFilter(0, 0.8, 4, 4, 3)` (client-main filters/Filters.as:7) through the project's Flash glow shader.
const GLOW_SHADER: Shader = preload("res://scenes/battle/hud/flash_glow.gdshader")
const GLOW_COLOR: Color = Color(0.0, 0.0, 0.0, 0.8)
const GLOW_BLUR: Vector2 = Vector2(4.0, 4.0)
const GLOW_STRENGTH: float = 3.0
## The shared glow material: every number has the same filter, so one resource serves all of them.
static var _glow_material: ShaderMaterial = null

## The number shown, "123".
var text: String = ""
## The text colour, 0xRRGGBB (`label.color = _arg_2`, :112).
var color_rgb: int = 0xFFFFFF
## Where the number starts, world metres (the effect's `origin`, :36, :106).
var origin: Vector3 = Vector3.ZERO
## Where `play` last put the sprite: [member origin] lifted by [member height] and leaned by [member lean] (:70-72).
var world_position: Vector3 = Vector3.ZERO
## The height over the origin, metres (`z`, :35).
var height: float = 0.0
## Milliseconds since [method start] (`time`, :34).
var age_ms: float = 0.0
## The sprite's alpha, 0..1 (:78-87).
var alpha: float = 0.0
## `variationX` / `variationY` (:38-39): the sideways lean per metre of height, each in [-0.5, 0.5].
var lean: Vector2 = Vector2.ZERO
## True while the number is on screen: between [method start] and the end of its life or [method kill].
var is_playing: bool = false

var _label: Label = null
var _glow_group: CanvasGroup = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size = BOX_SIZE
	visible = false
	if _glow_material == null:
		_glow_material = ShaderMaterial.new()
		_glow_material.shader = GLOW_SHADER
		_glow_material.set_shader_parameter("glow_color", GLOW_COLOR)
		_glow_material.set_shader_parameter("blur", GLOW_BLUR)
		_glow_material.set_shader_parameter("strength", GLOW_STRENGTH)
	_glow_group = CanvasGroup.new()
	_glow_group.material = _glow_material
	add_child(_glow_group)
	_label = Label.new()
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_label.add_theme_font_override("font", FONT)
	_label.add_theme_font_size_override("font_size", FONT_SIZE)
	_label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_label.position = Vector2(TEXT_GUTTER, TEXT_GUTTER)
	_glow_group.add_child(_label)


## `DamageIndicatorEffect.init` (:104-119): the number [param value] in [param rgb] starting at [param p_origin], world metres.
## [param p_lean] is the two random draws of `init` (:109-110) — each in [-0.5, 0.5]; left out (NAN) it takes two fresh
## ones, a tool that wants a fixed picture passes its own.
func start(p_origin: Vector3, rgb: int, value: int, p_lean: Vector2 = Vector2(NAN, NAN)) -> void:
	origin = p_origin
	world_position = p_origin
	color_rgb = rgb
	text = str(value)
	age_ms = 0.0
	height = 0.0
	alpha = 1.0
	lean = p_lean if p_lean.is_finite() else Vector2(randf() - 0.5, randf() - 0.5)
	_label.text = text
	_label.add_theme_color_override("font_color", rgb_color(rgb))
	_label.reset_size()
	modulate.a = alpha
	is_playing = true
	# Hidden until the first [method place]: a number must never flash at the top-left corner of the screen.
	visible = false


## `DamageIndicatorEffect.play(delta, camera)` (:68-90): one frame of [param delta_ms] milliseconds. Returns false when the
## number is gone (alpha below zero), true while it lives.
func play(delta_ms: float) -> bool:
	world_position = origin + Vector3(height * lean.x, height, height * lean.y)
	age_ms += delta_ms
	var speed: float = POP_SPEED_M_S if height < POP_HEIGHT_M else REST_SPEED_M_S
	height += speed * delta_ms * 0.001
	if height < REST_HEIGHT_M:
		alpha = 1.0
	else:
		alpha = (MAX_HEIGHT_M - height) / (MAX_HEIGHT_M - REST_HEIGHT_M)
		if alpha < 0.0:
			alpha = 0.0
			modulate.a = alpha
			return false
	modulate.a = alpha
	return true


## `kill()` (:99-101): the effect is dropped from the scene at once (alpha 0).
func kill() -> void:
	alpha = 0.0
	modulate.a = 0.0
	is_playing = false
	visible = false


## Puts the box on screen: its centre on the projection of [member world_position] (Sprite3D origin 0.5, 0.5, no
## perspective scale), to whole pixels like the user titles. Hidden while the point is behind the camera or there is none.
func place(camera: Camera3D) -> void:
	if camera == null or not is_playing or camera.is_position_behind(world_position):
		visible = false
		return
	visible = alpha > 0.0
	position = (camera.unproject_position(world_position) - BOX_SIZE * 0.5).round()


## The seconds a number lives from a standing start with no frame granularity: the pop (POP_HEIGHT_M at POP_SPEED_M_S) plus
## the rest of the climb to MAX_HEIGHT_M at REST_SPEED_M_S — 0.1 + 2.0 = 2.1 s from the constants of the original.
static func lifetime_seconds() -> float:
	return POP_HEIGHT_M / POP_SPEED_M_S + (MAX_HEIGHT_M - POP_HEIGHT_M) / REST_SPEED_M_S


## A 0xRRGGBB integer as an opaque Color.
static func rgb_color(rgb: int) -> Color:
	return Color.hex(((rgb & 0xFFFFFF) << 8) | 0xFF)
