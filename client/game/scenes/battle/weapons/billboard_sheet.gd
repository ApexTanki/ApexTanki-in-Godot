class_name BillboardSheet
extends MeshInstance3D
## A screen-aligned flipbook: one quad that walks a sprite sheet once at the sheet's own rate, is
## pushed toward the camera every frame, and frees itself on the last frame
## (docs/WEAPONS_SPEC.md §2.8). Smoky's explosion is the caller that defines it — 3.50 m square,
## 1.35 m toward the camera, 25 frames of 102 × 102 at 30 fps (SmokySFXModel.as:42-43, :81-82, :124).
##
## Two ActionScript objects live in this one node:
##   * `sfx/AnimatedSpriteEffectNew.play` (:46-61) walks `currentFrame += delta_ms * fps / 1000`,
##     draws `int(currentFrame)` **before** advancing — so frame 0 is always seen — and dies on the
##     frame the counter passes the frame count, which makes the sprite exactly `frames / fps` long;
##   * `sfx/StaticObject3DPositionProvider.updateObjectPosition` (:32-41) re-places it at
##     `point + offset × normalize(camera − point)` **every** frame, not once. The offset is a shove
##     out of the wall the shot went off against, and the camera it is measured from keeps moving.
##
## The frame rectangle is Alternativa's own grid cutter (`utils/GraphicsUtils.as:64-100`): row-major,
## left to right then top to bottom, any remainder on the right or bottom edge never sampled. It is
## handed to the shader as a UV rect instead of being sliced into separate textures, because a
## mipmapped slice bleeds one frame into the next (docs/WEAPONS_SPEC.md §4.3) — and a ShaderMaterial
## is why this node sets its own proximity fade: [method GraphicsSettings.apply_to_particles] skips
## anything that is not a [BaseMaterial3D] (graphics_settings.gd:829-831), and this is not a particle
## emitter either.
##
## Lifecycle copies [BonusPickupEffect]: a static factory, physics interpolation off because the
## motion is per rendered frame, everything in [method _process], `queue_free()` on itself. There is
## deliberately no object pool — the original's leaks (most effects never call `storeInPool()` in
## `destroy()`, recon 04 §3.3) and one quad per shot does not need one.
##
## What it needs from a `WeaponAssets.Sheet`: `texture`, `frame_size`, `frame_count` and `fps` —
## the same four values `WeaponAssets.sheet()` is called with. The grid (columns, rows, frame count)
## is derived here from the texture size and the frame size rather than read back off the sheet, so
## this file and the cutter above cannot drift apart. The four reads are the last four functions in
## the file and nothing else touches a sheet.

## Alternativa's soft-particle depth fade for this effect class, in world centimetres:
## `AnimatedSpriteEffectNew.init`'s `param9 = 130` default (sfx/AnimatedSpriteEffectNew.as:27), which
## `initSprite` writes to `sprite.softAttenuation` (:85). Godot's equivalent is proximity fade, whose
## distance is in metres, hence the × 0.01 every Tanki length carries. The project's own
## `GraphicsSettings.SOFT_PARTICLE_FADE_METERS` is not used: that figure is for particle emitters,
## and this sprite brought its own.
const SOFT_ATTENUATION_METRES: float = 1.30
## A floor under the sheet's rate, so a malformed 0 fps cannot divide by nothing in
## [method duration_ms] or leave the sprite frozen on frame 0 forever. The source has no such guard —
## every `TextureAnimation.fps` it writes is a positive literal — so the value is an **assumption**,
## small enough that no real sheet can reach it.
const MIN_FPS: float = 0.001

## RECOLOURS an effect sprite's own art onto a chosen hue while keeping its brightness — the one
## thing a plain `albedo_color` multiply cannot do: a gold flash times a red tint is a muddy dark
## red, but the flash's LUMINANCE carried onto the tint's hue is a red flash. Owner-directed, first
## used for ricochet (2026-09-21: "the muzzle and the hit are still in their own colours, not the
## bullet's"): the original draws one set of PNGs per modification and has no tint at all
## (RicochetShot.as:151,156 set `colorTransform = null`), and this build's shell colour ladder is a
## choice of its own (RicochetWeapon.SHELL_COLOUR_M0..3), so the muzzle flash, the bounce flash and
## the hit have to be brought onto it. `tint_amount` 0 leaves the art untouched, which is every
## other weapon.
##
## The tint is normalised so its brightest channel is 1 — brightness comes from the art, never from
## the tint — and the hottest pixels are pulled toward white, the same way [ElectricShell] pulls the
## shell's own core (its CORE_WHITENESS 0.55), so the flash keeps a white-hot middle.
const TINT_FUNCTION: String = """
uniform vec4 tint_colour : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float tint_amount = 0.0;

vec3 recolour(vec3 rgb) {
	if (tint_amount <= 0.0) {
		return rgb;
	}
	float luma = dot(rgb, vec3(0.299, 0.587, 0.114));
	vec3 hue = tint_colour.rgb / max(max(tint_colour.r, tint_colour.g), max(tint_colour.b, 0.001));
	vec3 painted = hue * luma * 1.15;
	painted = mix(painted, vec3(1.0), smoothstep(0.72, 1.0, luma) * 0.55);
	return mix(rgb, painted, tint_amount);
}
"""

## The quad's shader body, under [constant EffectMaterial.SHADER_HEADER]: unshaded and depth-write off because the
## original's plane is `useLight = false` with `MaterialType.EFFECT` (docs/WEAPONS_SPEC.md §4.3); cull disabled
## because a screen-aligned sprite has no back; the frame rect is a uniform so one texture serves every frame. The
## texel is sampled RAW — the display value the reference blended (effect_colour.gdshaderinc) — and only the owner's
## recolour, when there is one, runs on linear values as it always did. The proximity-fade block is Godot's own
## reconstruction of view-space depth out of DEPTH_TEXTURE — the same arithmetic [BaseMaterial3D] generates when
## `proximity_fade_enabled` is set, written out here because that generator only ever runs for a BaseMaterial3D.
const SHADER_BODY: String = TINT_FUNCTION + """
uniform sampler2D sheet_texture : filter_linear, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// x, y = the frame's top-left corner in UV; z, w = its width and height in UV.
uniform vec4 frame_uv = vec4(0.0, 0.0, 1.0, 1.0);
// Metres of proximity fade; 0 switches the fade off (the player's soft-particles setting).
uniform float fade_distance = 0.0;
// `Object3D.alpha` — ProjectileWeapon.ShotSprite's fades; 1 for a sheet.
uniform float alpha = 1.0;

void fragment() {
	vec4 texel = texture(sheet_texture, frame_uv.xy + UV * frame_uv.zw);
	vec3 display_rgb = tint_amount > 0.0 ? fx_linear_to_srgb(recolour(fx_srgb_to_linear(texel.rgb))) : texel.rgb;
	float texel_alpha = texel.a * alpha;
	if (fade_distance > 0.0) {
		float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
		vec4 depth_view = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
		depth_view.xyz /= depth_view.w;
		texel_alpha *= clamp(1.0 - smoothstep(depth_view.z + fade_distance, depth_view.z, VERTEX.z), 0.0, 1.0);
	}
	vec4 fx = fx_composite(display_rgb, texel_alpha, SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb;
	ALPHA = fx.a;
}
"""

## The one compiled [Shader], shared by every sprite of both blends — the blend is the material's `fx_blend`
## ([method EffectMaterial.configure]). Only the material in front of it is per-effect, because only the frame
## rect and the blend differ between two sprites.
static var _shader_cache: Shader = null

## Frames across the sheet. The rows are not kept: once the count is known, an index only needs the
## column stride to become a row and a column again.
var _columns: int = 1
## `numColumns * numRows` — `numFrames` of GraphicsUtils.as:70.
var _frame_count: int = 1
## One frame's size in UV. It is `1 / columns` by `1 / rows` only when the sheet divides exactly,
## which several of them do not: 128 × 32 cut 30 × 32 leaves 8 px on the right that is never sampled.
var _frame_uv_size: Vector2 = Vector2.ONE
## `AnimatedSpriteEffectNew.currentFrame` (:16) — fractional, advanced by `delta × fps`.
var _frame: float = 0.0
## `TextureAnimation.fps`, frames per second.
var _fps: float = 30.0
## Where the effect happened, world metres. The node itself never sits here: it sits
## [member _offset_to_camera] metres in front of it.
var _point: Vector3 = Vector3.ZERO
## `StaticObject3DPositionProvider.offsetToCamera` in metres (the original's centimetres × 0.01).
var _offset_to_camera: float = 0.0
## The per-effect material, kept so [method _process] can write the frame rect without a lookup.
var _material: ShaderMaterial = null
## The flipbook runs at its own rate; high refresh displays often draw the same cell several times.
var _drawn_frame: int = -1


## Plays [param sheet] once at [param world_point] under [param parent] and returns the node, or null
## when the sheet has nothing to draw. [param size_metres] is the quad's side — the sprite is square
## for every weapon that uses this — [param offset_to_camera_metres] the push applied toward the
## active camera every frame, and [param additive] picks the reference's blend: false for blendMode "normal"
## (every AnimatedSpriteEffectNew sheet, AnimatedSpriteEffectNew.as:28), true for any other mode, which the
## reference drew as ADD ([EffectMaterial]). [param tint] recolours the art onto that hue (see
## [constant TINT_FUNCTION]); an alpha of 0 — the default — draws the art as it is.
static func play(parent: Node3D, sheet: WeaponAssets.Sheet, world_point: Vector3,
		size_metres: float, offset_to_camera_metres: float, additive: bool,
		tint: Color = Color(0.0, 0.0, 0.0, 0.0)) -> BillboardSheet:
	if parent == null or sheet == null:
		return null
	var texture: Texture2D = _sheet_texture(sheet)
	if texture == null:
		push_warning("BillboardSheet: sheet has no texture; nothing played.")
		return null
	var texture_width: int = texture.get_width()
	var texture_height: int = texture.get_height()
	if texture_width <= 0 or texture_height <= 0:
		push_warning("BillboardSheet: sheet texture is empty; nothing played.")
		return null
	# `GraphicsUtils.getUVFramesFromTexture` (:64-100): the frame rectangle is clamped to the texture,
	# the counts are integer divisions, and whatever is left over on the right or bottom edge is never
	# sampled.
	var cell_width: int = clampi(_sheet_frame_width(sheet), 1, texture_width)
	var cell_height: int = clampi(_sheet_frame_height(sheet), 1, texture_height)

	var effect: BillboardSheet = BillboardSheet.new()
	effect.name = "BillboardSheet"
	effect._columns = maxi(texture_width / cell_width, 1)
	effect._frame_count = effect._columns * maxi(texture_height / cell_height, 1)
	effect._frame_uv_size = Vector2(float(cell_width) / float(texture_width),
		float(cell_height) / float(texture_height))
	effect._fps = maxf(_sheet_fps(sheet), MIN_FPS)
	effect._point = world_point
	effect._offset_to_camera = offset_to_camera_metres

	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(size_metres, size_metres)
	effect.mesh = quad
	effect._material = _build_material(texture, additive, tint)
	effect.material_override = effect._material
	# `useShadowMap = false` / `useLight = false` on every effect plane (SFXUtils.as:82-85), and a
	# sprite that lives under a second is no part of a GI bake either.
	effect.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	effect.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	effect.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	# Driven per rendered frame, so it must not also be interpolated between physics ticks.
	effect.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	parent.add_child(effect)
	effect._apply_frame(0)
	effect._place()
	return effect


## [method play] for a sprite that is not square and not centred on its point — the reference's plain
## `sfx/AnimatedSpriteEffect.init(width, height, …, offsetToCamera, fps, loop, originX, originY)`
## (AnimatedSpriteEffect.as:33-44), first used by the mine explosions (docs/MINES_SPEC.md; supplies port, owner request
## of 2026-09-24: TankiVerse parity). [param size_metres] is width × height; [param origin] is the Sprite3D origin as a
## fraction of it, x from the left and y from the TOP (the flag's `originY = 1` stands on its bottom edge), so the point
## sits at that spot of the quad; [param soft_attenuation_metres] is the effect's own soft-particle fade (that class
## writes 140 cm, `sprite.softAttenuation = 140`, :43, where AnimatedSpriteEffectNew writes 130). Same frame walk, same
## camera push, same lifetime as [method play].
static func play_sprite(parent: Node3D, sheet: WeaponAssets.Sheet, world_point: Vector3, size_metres: Vector2,
		origin: Vector2, offset_to_camera_metres: float, additive: bool, soft_attenuation_metres: float) -> BillboardSheet:
	var effect: BillboardSheet = play(parent, sheet, world_point, 1.0, offset_to_camera_metres, additive)
	if effect == null:
		return null
	var quad: QuadMesh = effect.mesh as QuadMesh
	quad.size = size_metres
	# The quad's centre moves off the point so the point lands on the origin: right by (0.5 − ox)·w and up by
	# (oy − 0.5)·h in the quad's own (screen-aligned) plane.
	quad.center_offset = Vector3((0.5 - origin.x) * size_metres.x, (origin.y - 0.5) * size_metres.y, 0.0)
	effect._material.set_shader_parameter(&"fade_distance",
		soft_attenuation_metres if GraphicsSettings.soft_particles_enabled() else 0.0)
	return effect


## How many frames the sheet was cut into — `columns × rows` of the grid cutter.
func frame_count() -> int:
	return _frame_count


## How long the whole sprite lasts, milliseconds: `frames / fps`. 25 frames at 30 fps is 833.33 ms,
## which is smoky's explosion (docs/WEAPONS_SPEC.md §4.3).
func duration_ms() -> int:
	return int(roundf(1000.0 * float(_frame_count) / _fps))


func _process(delta: float) -> void:
	# The original draws int(currentFrame) first and advances afterwards, so frame 0 is always shown
	# even on a sheet whose rate would otherwise step straight past it
	# (AnimatedSpriteEffectNew.as:48-49).
	_apply_frame(clampi(int(_frame), 0, _frame_count - 1))
	_place()
	_frame += delta * _fps
	# `loopsCount` is 1 for `init()` (:34), so the first pass over the end is the last one
	# (AnimatedSpriteEffectNew.as:51-57).
	if _frame >= float(_frame_count):
		queue_free()


## Writes frame [param index]'s UV rectangle into the material. Row-major: left to right, then top
## to bottom (GraphicsUtils.as:80-96).
func _apply_frame(index: int) -> void:
	if _material == null or index == _drawn_frame:
		return
	_drawn_frame = index
	var column: int = index % _columns
	var row: int = index / _columns
	_material.set_shader_parameter(&"frame_uv", Vector4(
		float(column) * _frame_uv_size.x, float(row) * _frame_uv_size.y,
		_frame_uv_size.x, _frame_uv_size.y))


## The push toward the camera and the screen alignment, both re-done every frame — the first because
## `StaticObject3DPositionProvider` does it every frame (:32-41), the second because an
## `AnimatedSprite3D` is a screen-aligned sprite, which is the camera's own basis and not a look-at.
func _place() -> void:
	if not is_inside_tree():
		return
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		global_position = _point
		return
	var to_camera: Vector3 = camera.global_position - _point
	var pushed: Vector3 = _point
	if to_camera.length_squared() > 0.0:
		pushed = _point + to_camera.normalized() * _offset_to_camera
	# The quad's own normal is local +Z and a camera looks down its own −Z, so copying the camera's
	# basis turns the quad's face back toward it. There is no roll to add: every caller passes the
	# sprite's `rotation` as 0 (SmokySFXModel.as:124).
	global_transform = Transform3D(camera.global_basis, pushed)


## The shared [Shader], compiled on first use.
static func _shader() -> Shader:
	if _shader_cache == null:
		_shader_cache = EffectMaterial.make_shader(SHADER_BODY)
	return _shader_cache


## Warm-up behind the loading overlay (WeaponWarmup, docs/WEAPONS_SPEC.md §4.3): one sheet of each blend through
## [method play] — the shader's two pipelines — on a blank one-frame sheet, [constant EffectMaterial.WARM_SIZE_M]
## square at [method EffectMaterial.warm_spot]. The sheet's 0.1 fps keeps the quads alive for the caller's frames;
## the caller frees them. Nothing when [param field] is not in the tree.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var sheet: WeaponAssets.Sheet = EffectMaterial.blank_sheet(0.1)
	var spot: Vector3 = EffectMaterial.warm_spot(camera)
	for additive: bool in [false, true]:
		var effect: BillboardSheet = play(field, sheet, spot, EffectMaterial.WARM_SIZE_M, 0.0, additive)
		if effect != null:
			nodes.append(effect)
	return nodes


## One effect's material: the shared shader, this sheet's texture, the reference's blend and the frame's tone
## mapper ([method EffectMaterial.configure]), the recolour if one was asked for, and the proximity fade the
## player's soft-particles setting asks for.
static func _build_material(texture: Texture2D, additive: bool, tint: Color) -> ShaderMaterial:
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _shader()
	material.set_shader_parameter(&"sheet_texture", texture)
	EffectMaterial.configure(material, additive)
	if tint.a > 0.0:
		material.set_shader_parameter(&"tint_colour", Color(tint.r, tint.g, tint.b, 1.0))
		material.set_shader_parameter(&"tint_amount", tint.a)
	material.set_shader_parameter(&"fade_distance",
		SOFT_ATTENUATION_METRES if GraphicsSettings.soft_particles_enabled() else 0.0)
	return material


# --- What this node reads off a WeaponAssets.Sheet ---------------------------------------------
#
# Four accessors, and nothing else in the file touches a sheet — so these four field names are the
# whole of the contract between this file and weapon_assets.gd.


static func _sheet_texture(sheet: WeaponAssets.Sheet) -> Texture2D:
	return sheet.texture


static func _sheet_fps(sheet: WeaponAssets.Sheet) -> float:
	return sheet.fps


static func _sheet_frame_width(sheet: WeaponAssets.Sheet) -> int:
	return sheet.frame_size.x


static func _sheet_frame_height(sheet: WeaponAssets.Sheet) -> int:
	return sheet.frame_size.y
