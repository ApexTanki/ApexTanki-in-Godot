class_name BonusGlowQuad
extends MeshInstance3D
## The fake half of a bonus crate's glow: a flat, additive, unshaded patch of coloured light on the floor under the crate
## ([code]bonus_glow.gdshader[/code]), which costs no lighting and no light slot. Every crate has one, from the frame it is
## released until the frame it goes, and it never depends on a budget: it is what makes a crate readable from across the
## map, and it is ALL the glow the floor gets — the real lights (BonusLightPool) light the tanks and the crates only. See
## RenderConstants "THE BONUS CRATES' GLOW IS TWO LAYERS" for why the glow is two layers.
##
## One mesh and one material are shared by every quad of the battle; the tint, the strength and the reach are instance
## uniforms ([method GeometryInstance3D.set_instance_shader_parameter]), so a crate never copies a material and a glow that
## breathes, dissolves or fades after a pickup writes one vec4 a frame.
##
## It sits on the FLOOR, not on the crate: a falling crate's light only reaches the floor in its last 5 m, which is what
## [method BonusBox.get_glow_height] tells the strength to follow, and the quad stays where the crate will land. It is
## [member Node3D.top_level], so the crate's swing and tilt never move it, and on BONUS_VISUAL_LAYER, the crate's own layer: a
## drop zone's icon decal leaves that layer alone (GraphicsSettings.DROP_ZONE_DECAL_CULL_MASK), so the icon is never
## painted over the glow, and it casts no shadow.

const SHADER: Shader = preload("res://scenes/battle/bonuses/bonus_glow.gdshader")
## Metres above the floor point: enough that the quad is not z-fought away by the floor it lies on.
const LIFT: float = 0.04
## What the additive increment is under the crate at strength 1, in linear light per unit of the light's colour.
## **assumption**, FITTED by pixel to a real 5 m, energy 2 omni light on the Mobile renderer (RTX 3070, 2026-11-06):
##   * the SHAPE is right: over mid-grey (albedo 0.6) ground the fake / real ratio is constant, 0.21-0.24, from 0.9 to 4.2 m at a
##     peak of 0.5 (tools/bonus_light_gpu_check.gd --calibrate), which is a fit of 2.19 for that ground;
##   * the GAIN depends on the floor, because a real light adds albedo x its light and this patch adds the same on every
##     floor, and it is not linear in this number (the blend lands on encoded values: about gain^2.2). Measured on Garadoki's
##     night asphalt (tools/bonus_check.gd --night --light-shots: the same view with the pool's light, with the patch alone and
##     with neither; linear light a metre and a half left / right of a crate): the real light adds 0.0175 / 0.0164, the patch
##     adds 0.0087 / 0.0086 at 0.5 and 0.0410 / 0.0401 at 1.0, so about 0.7 matches the light on that road: at 0.7 the patch
##     alone adds 0.0186 / 0.0182 against the light's 0.0175 / 0.0164 there, and the same at 3 m (0.0277 against 0.0278).
## 0.7 is the deliberate pick, the match for the darkest common ground (dimmer than the real light on mid-grey, which
## calibrates at 2.2): a patch too faint reads as a crate with no glow, but one fitted to mid-grey reads as a coloured disc
## on dark ground and, much more, in daylight, where the original's light (and the pool's) is barely visible
## ("crate glows in its own colour at night without washing out its faces in daylight", BonusAssets.LIGHT_ENERGY_SCALE).
## It is the one number to turn if the patches should be stronger. Since 2026-11-07 the pool's lights reach only the tanks and the
## crates (RenderConstants.BONUS_LIGHT_CULL_MASK), so this patch is the floor's whole glow for every crate, at every moment,
## whether or not the crate holds a real light.
const PEAK_ENERGY: float = 0.7
## A change smaller than this in the strength is not written to the renderer.
const STRENGTH_EPSILON: float = 0.002

static var _shared_mesh: PlaneMesh = null
static var _shared_material: ShaderMaterial = null

var _tint: Color = Color.WHITE
var _reach: float = 5.0
var _strength: float = -1.0


## A quad tinted [param light_color] (an sRGB colour, BonusAssets.light_color) that reaches [param reach_m] metres
## (BonusAssets.light_range). Invisible until [method place] and [method set_glow].
static func create(light_color: Color, reach_m: float) -> BonusGlowQuad:
	if _shared_mesh == null:
		_shared_mesh = PlaneMesh.new()
		_shared_mesh.size = Vector2.ONE
	if _shared_material == null:
		_shared_material = ShaderMaterial.new()
		_shared_material.shader = SHADER
	var quad: BonusGlowQuad = BonusGlowQuad.new()
	quad.name = "GlowQuad"
	quad.mesh = _shared_mesh
	quad.material_override = _shared_material
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	quad.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	quad.layers = GraphicsSettings.BONUS_VISUAL_LAYER
	quad.top_level = true
	# Written when it is placed, not every frame: nothing to interpolate.
	quad.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	quad._tint = light_color.srgb_to_linear()
	quad._reach = maxf(reach_m, 0.01)
	quad.visible = false
	return quad


## Lays the quad on the floor at [param floor_point], turned to [param floor_basis] (whose Y is the floor's normal).
## The quad must be in the tree.
func place(floor_point: Vector3, floor_basis: Basis) -> void:
	var turned: Basis = floor_basis.orthonormalized()
	global_transform = Transform3D(turned.scaled_local(Vector3(_reach * 2.0, 1.0, _reach * 2.0)), floor_point + turned.y * LIFT)
	set_instance_shader_parameter(&"reach_m", _reach)
	# Forces the next set_glow() to write.
	_strength = -1.0


## Sets how much of the glow shows, 0..1 ([param strength] 0 hides the quad: nothing is drawn, not even a blank blend).
func set_glow(strength: float) -> void:
	var clamped: float = clampf(strength, 0.0, 1.0)
	if absf(clamped - _strength) < STRENGTH_EPSILON and not (clamped == 0.0 and _strength != 0.0):
		return
	_strength = clamped
	visible = clamped > 0.0
	if clamped > 0.0:
		set_instance_shader_parameter(&"glow", Color(_tint.r * PEAK_ENERGY, _tint.g * PEAK_ENERGY, _tint.b * PEAK_ENERGY, clamped))


## The strength last written, 0..1 (-1 before the first [method set_glow]).
func get_glow() -> float:
	return _strength
