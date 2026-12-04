class_name TrailQuad
extends MeshInstance3D
## The beam plane every line-shaped weapon effect is drawn with (docs/WEAPONS_SPEC.md §2.8): a quad
## whose local +Y runs from one world point to another and which then ROLLS about that axis, every
## rendered frame, until its face (local +Z) points at the camera. The railgun's two beam layers
## (`sfx/shoot/railgun/ShotTrail.as`), both shaft trails (`sfx/shoot/shaft/Trail1.as`, `Trail2.as`),
## the isida beam (`Shaft`, `sfx/healing/HealingGunGraphicEffect.as:377-426`), the ricochet tail
## (`TailTrail`, `weapon/ricochet/RicochetShot.as:442-454`), the vulcan tracer
## (`weapon/machinegun/sfx/Tracer.as`) and the firebird / freeze muzzle planes (`AnimatedPlane`,
## `sfx/flame/FlamethrowerGraphicEffect.as:410-423`) are all this one shape.
##
## The port of `SFXUtils.alignObjectPlaneToView` (`sfx/SFXUtils.as:30-75`). The original builds the
## frame in two rotations — +Y onto the direction (:35-50), then a spin about the direction until the
## plane's +Z meets `camera − position` with its along-axis component removed (:51-67) — and writes
## the result out as Euler angles (:68-71). The frame those two rotations produce is written here
## directly: `fwd` is +Y, the projected camera direction is +Z and +X follows from the two
## (`fwd × z`), the same right-handed basis [MuzzleFlash] builds for the flash. Neither
## `BILLBOARD_ENABLED` nor `BILLBOARD_FIXED_Y` can stand in: the axis that stays locked is the beam,
## not world up.
##
## Geometry and UVs follow `ShotTrail.init` (`ShotTrail.as:36-69`): the quad is centred across its
## width, flush at `from_point` and reaching to `to_point`; U runs 0 → 1 across the width (:41-50)
## and V runs along the beam — `tiles` at the near end, 0 at the far end (:77-80) — so the texture's
## top sits at the far end and the strip repeats back towards the shooter. One tile is the texture
## at its own aspect, `bottomV = length / (width × texture.height / texture.width)` (:61), unless the
## caller fixes a count ([method set_uv_tiles] — isida's `Shaft` stretches exactly one, `:35`) or a
## tile length ([method set_uv_tile_length] — vulcan's `segment = 4 × 30 × texH / texW`,
## `Tracer.as:54`). [method set_uv_sideways] turns the UVs a quarter turn for the one strip authored
## across rather than along, ricochet's 512 × 32 `ricochet_shot_trail.png` (`TailTrail`,
## `RicochetShot.as:448`). Scrolling is the material's `uv_offset` along the beam, in tiles, which
## is exactly `ShotTrail.update`'s `v += distanceV × t` (:74-81) and `Tracer.update`'s
## `offset / segment` (`Tracer.as:59-68`).
##
## The mesh is a shared unit quad; the width and the length live in the node's basis scale, so a
## beam that changes length every frame (isida, the tracer) costs one transform write and no mesh
## rebuild.
##
## Lifecycle copies [MuzzleFlash]: a static factory, physics interpolation off because the motion is
## per rendered frame, everything in [method _process], `queue_free()` on itself when `life_ms` runs
## out — or never, for a `life_ms <= 0` beam that lives until [method stop]. The counter is tested
## BEFORE it is advanced, as `BeamEffect.play` (`BeamEffect.as:53-72`) and `TrailEffect1.play`
## (`TrailEffect1.as:39-46`) both do, so the quad is still drawn on the frame its time runs out.

## Below this squared length the beam and the direction to the camera are parallel, the roll has no
## solution and the quad keeps the roll it had. `SFXUtils.alignObjectPlaneToView` has no guard here
## at all — its `axis2` (:61-64) normalises a zero vector and the Euler angles come out NaN — so the
## size of this threshold is an **assumption**, the same one [MuzzleFlash] makes (muzzle_flash.gd:34):
## small enough that only a genuinely degenerate frame trips it.
const PARALLEL_EPSILON: float = 0.000001
## The shortest beam that is drawn, metres. `Trail1.length` (`Trail1.as:59-62`), `Trail2.length`
## (`Trail2.as:59-62`) and isida's `Shaft.length` (`HealingGunGraphicEffect.as:420-422`) all clamp
## `if (value < 10) value = 10` — 10 cm — and `updateShaft` (:239-241) falls back to the same 10 when
## the lock target is closer than the end offset. It also keeps the basis invertible when a caller
## passes the same point twice.
const MIN_LENGTH_M: float = 0.10
## `ShotTrail`'s soft-particle depth fade, `softAttenuation = 80` centimetres (`ShotTrail.as:30`),
## in metres — applied through Godot's proximity fade when the player's soft-particles setting is on,
## the way [BillboardSheet] does with its own 1.30 m. The other five trail classes set no value and
## take the closed engine's default (gap G-2), so using the railgun's for all of them is an
## **assumption**.
const SOFT_ATTENUATION_METRES: float = 0.80

## The two shared unit quads: [0] with V along the beam (`ShotTrail`), [1] with U along the beam
## (`TailTrail`). Built on first use — a `static var` rather than a `const`, because an ArrayMesh is a
## constructor call and not a constant expression.
static var _unit_meshes: Array[ArrayMesh] = [null, null]

## The near end of the beam, world metres — `ShotTrail`'s `y = 0` edge, where the texture's V is
## `tiles + scroll`.
var _from: Vector3 = Vector3.ZERO
## The far end, world metres — the `y = length` edge, V = `scroll`.
var _to: Vector3 = Vector3.ZERO
## The width drawn this frame, metres. `BeamEffect` animates it through `scaleX` (`BeamEffect.as:61`).
var _width_m: float = 1.0
## The width the quad was BUILT with, metres — the `boundMaxXAxis` of `ShotTrail.init`, which is what
## `bottomV` (:61) is derived from once; the animated width never re-derives it.
var _base_width_m: float = 1.0
## `texture.height / texture.width` of the strip (`ShotTrail.as:61`): how long one natural tile is,
## in widths.
var _texture_aspect: float = 1.0
## Milliseconds left, fractional because Godot counts a frame in seconds. Ignored when
## [member _until_stopped] is set.
var _remaining_ms: float = 0.0
## True for a `life_ms <= 0` beam: it lives until [method stop].
var _until_stopped: bool = false
## The per-quad material, kept so the UV writes need no lookup.
var _material: ShaderMaterial = null
## A fixed tile count along the beam, or 0 for the aspect rule / [member _tile_length_m].
var _tiles: float = 0.0
## A fixed tile length along the beam in metres, or 0 for the aspect rule.
var _tile_length_m: float = 0.0
## True when U runs along the beam instead of V.
var _sideways: bool = false
## The texture coordinate at the far end, in tiles — `distanceV × t` of `ShotTrail.update` (:76).
var _scroll: float = 0.0
## Optional automatic scroll for a classic rail's strip; zero keeps manually driven stream/tracer UVs.
var uv_speed: float = 0.0
## The last direction the beam had, kept so two identical endpoints do not collapse the basis.
var _axis: Vector3 = Vector3.FORWARD
## The last roll solution (local +Z), kept for the frame the camera looks straight down the beam.
var _face: Vector3 = Vector3.ZERO
## Endpoints change through set_endpoints; camera roll does not change the beam's length.
var _length_m: float = MIN_LENGTH_M


## Draws a beam from [param from_point] to [param to_point] (world metres) under [param parent] and
## returns the node, or null when there is nothing to draw it with. [param width_metres] is the span
## across the beam, [param texture] the whole strip (repeat is switched on, `RailgunSFXModel.as:84`,
## `Tracer.as:44`), [param additive] picks the blend mode — vulcan's tracer is `BlendMode.ADD`
## (`Tracer.as:35`), the others `"normal"` (ShotTrail, Trail1/2, TailTrail set none), the reference's two blends
## ([EffectMaterial]) — and [param life_ms] is how long it lives; `<= 0` means until
## [method stop].
##
## Mipmaps: none, always. `MachineGunSFXData.as:92-93` sets `mipMapping = NONE` on the tracer and
## [WeaponAssets] builds every weapon texture without them (weapon_assets.gd:283-289), so the filter
## is plain linear and there is no parameter to take.
static func between(parent: Node3D, from_point: Vector3, to_point: Vector3, width_metres: float,
		texture: Texture2D, additive: bool, life_ms: int) -> TrailQuad:
	if parent == null or texture == null:
		return null
	var quad: TrailQuad = TrailQuad.new()
	quad.name = "TrailQuad"
	quad._width_m = width_metres
	quad._base_width_m = width_metres
	var texture_width: int = texture.get_width()
	var texture_height: int = texture.get_height()
	quad._texture_aspect = float(texture_height) / float(texture_width) if texture_width > 0 and texture_height > 0 else 1.0
	quad._remaining_ms = float(life_ms)
	quad._until_stopped = life_ms <= 0
	quad.mesh = _unit_mesh(false)
	quad._material = _build_material(texture, additive)
	quad.material_override = quad._material
	# `useShadowMap = false` and `useLight = false` on every one of these planes (ShotTrail.as:33-34,
	# Trail1.as:32-33, Tracer.as:36-39); a beam is no part of a GI bake either.
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	quad.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	quad.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	# Driven per rendered frame, so it must not also be interpolated between physics ticks.
	quad.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	quad._from = from_point
	quad._to = to_point
	quad._remember_axis()
	quad._apply_uv()
	parent.add_child(quad)
	quad._align()
	return quad


## Moves the beam: [param from_point] is the near end, [param to_point] the far end, world metres.
## The tile count follows the new length under the aspect and tile-length rules; a fixed count does
## not. Re-aligned at once so a caller that moves the beam after the frame's `_process` still sees it
## in place.
func set_endpoints(from_point: Vector3, to_point: Vector3) -> void:
	_from = from_point
	_to = to_point
	_remember_axis()
	_apply_uv()
	_align()


## The drawn width, metres — `BeamEffect`'s `scaleX = begin + (end − begin) × √t`
## (`BeamEffect.as:60-61`). Only the drawn width: the UV tile the aspect rule derives keeps the width
## the quad was built with, as `ShotTrail` keeps its `bottomV`.
func set_width(width_metres: float) -> void:
	_width_m = width_metres
	_align()


## The texture coordinate at the FAR end of the beam, in tiles: `ShotTrail.update`'s
## `a.v = d.v = distanceV × t` (:77, :80), with the near end `tiles` further along. The railgun
## scrolls `distanceV × √t`, `distanceV = moveDistance / width` (:62); the vulcan tracer scrolls
## `1 + offset / segment − length / segment` (`Tracer.as:64-67`). Repeat is on, so whole tiles are
## free.
func set_uv_scroll(offset: float) -> void:
	_scroll = offset
	_apply_uv()


## Fixes how many tiles of the texture run along the beam, whatever its length: 1 for isida's
## `Shaft` (`a.v = b.v = 1` at the near end, `HealingGunGraphicEffect.as:411`, 0 at the far end
## `:390-391`) and for ricochet's `TailTrail` (`RicochetShot.as:448`); 0.5 for shaft's `Trail2`,
## whose V runs 0.5 → 1 (`Trail2.as:23-26`). `<= 0` returns to the aspect rule.
func set_uv_tiles(tiles: float) -> void:
	_tiles = tiles
	_apply_uv()


## Fixes how long one tile is along the beam, metres, so the count follows the length: vulcan's
## `segment = 4 × 30 × texture.height / texture.width` centimetres (`Tracer.as:54`) — 38.40 m for
## the 32 × 1024 tracer — with `tiles = length / segment` (:66). `<= 0` returns to the aspect rule;
## a fixed count from [method set_uv_tiles] takes precedence.
func set_uv_tile_length(metres: float) -> void:
	_tile_length_m = metres
	_apply_uv()


## Turns the UVs a quarter turn so U runs along the beam (0 at the near end, 1 at the far end) and V
## across it (1 at −X, 0 at +X): `TailTrail`'s `setUVs(1,1, 1,0, 0,0, 0,1)` on a plane anchored at
## its `y = 0` edge (`RicochetShot.as:447-448`, `SimplePlane.as:18-31`). Tiles and scroll then apply
## to U. The firebird / freeze `AnimatedPlane` looks sideways too but is not: its `setUVsSideways`
## (`models/sfx/SimplePlane.as:50-63`) turns the quarter-turned UVs straight back, and it lands on
## the default layout.
func set_uv_sideways(sideways: bool) -> void:
	if _sideways == sideways:
		return
	_sideways = sideways
	mesh = _unit_mesh(sideways)
	_apply_uv()


## Multiplies the strip by [param color], alpha included: `trail.alpha = 1 − 2t` and
## `trail1.alpha = 1 − t` (`BeamEffect.as:62`, `:69`), `TrailEffect1`'s `alpha −= alphaSpeed × dt`
## (`TrailEffect1.as:44`), and the `ColorTransform` tints the stream planes carry.
func set_tint(color: Color) -> void:
	if _material != null:
		_material.set_shader_parameter(&"tint", color)


## Ends the beam now: it stops processing, disappears this frame and is freed at the end of it —
## `queue_free()` rather than `free()`, because a caller's own `_process` is the usual place to call
## this from and freeing a node the tree may still be iterating is not safe. `BeamEffect.kill`
## (`BeamEffect.as:90-93`) and `TrailEffect1.kill` (`TrailEffect1.as:58-61`) do the same by pushing
## the counter past its end.
func stop() -> void:
	set_process(false)
	hide()
	queue_free()


## How much of the beam is left, milliseconds; 0 for a beam that lives until [method stop].
func remaining_ms() -> int:
	if _until_stopped:
		return 0
	return maxi(int(roundf(_remaining_ms)), 0)


func _process(delta: float) -> void:
	if uv_speed != 0.0:
		set_uv_scroll(_scroll + uv_speed * delta)
	if not _until_stopped:
		# Tested BEFORE it is subtracted (BeamEffect.as:53, TrailEffect1.as:39), so the beam is still
		# drawn on the frame its time runs out and dies on the next one.
		if _remaining_ms < 0.0:
			queue_free()
			return
		_remaining_ms -= delta * 1000.0
	_align()


## Keeps the last usable beam direction, so a zero-length beam keeps pointing where it did.
func _remember_axis() -> void:
	var span: Vector3 = _to - _from
	_length_m = maxf(span.length(), MIN_LENGTH_M)
	if span.length_squared() > PARALLEL_EPSILON:
		_axis = span.normalized()


## `uv_scale` / `uv_offset` along the beam: the tile count under whichever rule is in force and
## the scroll at the far end.
func _apply_uv() -> void:
	if _material == null:
		return
	var length_m: float = _length_m
	var tiles: float = 1.0
	if _tiles > 0.0:
		tiles = _tiles
	elif _tile_length_m > 0.0:
		tiles = length_m / _tile_length_m
	else:
		# ShotTrail.as:61 — one tile is the texture at its own aspect, `width × height / width` of the
		# texture long, measured with the width the quad was built with.
		var natural_tile_m: float = _base_width_m * _texture_aspect
		tiles = length_m / natural_tile_m if natural_tile_m > 0.0 else 1.0
	if _sideways:
		_material.set_shader_parameter(&"uv_scale", Vector2(tiles, 1.0))
		_material.set_shader_parameter(&"uv_offset", Vector2(_scroll, 0.0))
	else:
		_material.set_shader_parameter(&"uv_scale", Vector2(1.0, tiles))
		_material.set_shader_parameter(&"uv_offset", Vector2(0.0, _scroll))


## The whole of `alignObjectPlaneToView` (SFXUtils.as:30-75), rebuilt every frame: local +Y along
## the beam, local +Z rolled about it towards the camera, the width and the length in the scale.
func _align() -> void:
	if not is_inside_tree():
		return
	var fwd: Vector3 = _axis
	var length_m: float = _length_m
	var face: Vector3 = _face
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera != null:
		# `targetAxisZ = camera − position`, with its component along the beam removed, is where the
		# face must point (SFXUtils.as:51-58). The original measures from the anchor point; this
		# measures from the MIDPOINT (the binding plan's choice), so a 200 m railgun beam's roll is
		# off by the same small amount at both ends instead of exact at the muzzle and wrong far out.
		var to_camera: Vector3 = camera.global_position - (_from + fwd * (length_m * 0.5))
		to_camera -= fwd * to_camera.dot(fwd)
		if to_camera.length_squared() > PARALLEL_EPSILON:
			face = to_camera.normalized()
	# No camera (a headless tool), or the camera looking straight down the beam: keep the last roll,
	# re-squared against a beam that may have turned since; with no last roll at all, any
	# perpendicular will do — nobody is looking.
	face -= fwd * face.dot(fwd)
	if face.length_squared() <= PARALLEL_EPSILON:
		face = fwd.cross(Vector3.UP)
		if face.length_squared() <= PARALLEL_EPSILON:
			face = fwd.cross(Vector3.RIGHT)
	face = face.normalized()
	_face = face
	# Local +Y is the beam, local +Z the face; local +X follows so the basis stays right-handed — the
	# frame docs/WEAPONS_SPEC.md §2.8 writes for this class. The width and the length ride in the
	# column lengths: the unit quad is 1 wide and 1 long.
	var side: Vector3 = fwd.cross(face).normalized()
	global_transform = Transform3D(Basis(side * _width_m, fwd * length_m, face), _from)


## The shared unit quad for one UV layout, built on first use: `x ∈ [−0.5, 0.5]`, `y ∈ [0, 1]`,
## face normal along local +Z — `ShotTrail`'s four vertices (`ShotTrail.as:23-26`, `:39-50`) at unit
## size. Which way the two triangles wind does not matter: the material culls nothing, because the
## plane is rolled to face the camera and both sides are seen over a turret's travel.
static func _unit_mesh(sideways: bool) -> ArrayMesh:
	var slot: int = 1 if sideways else 0
	if _unit_meshes[slot] != null:
		return _unit_meshes[slot]
	var vertices: PackedVector3Array = PackedVector3Array([
		Vector3(-0.5, 0.0, 0.0), # a — left, near end
		Vector3(0.5, 0.0, 0.0),  # b — right, near end
		Vector3(0.5, 1.0, 0.0),  # c — right, far end
		Vector3(-0.5, 1.0, 0.0), # d — left, far end
	])
	var uvs: PackedVector2Array
	if sideways:
		# TailTrail (RicochetShot.as:448): U 0 at the anchor → 1 at the far end, V 1 at −X → 0 at +X.
		uvs = PackedVector2Array([
			Vector2(0.0, 1.0), Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0),
		])
	else:
		# ShotTrail (ShotTrail.as:41-50, :77-80): U 0 at −X → 1 at +X, V 1 at the near end → 0 at the
		# far end; the material's uv_scale turns that 1 into the tile count.
		uvs = PackedVector2Array([
			Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(1.0, 0.0), Vector2(0.0, 0.0),
		])
	var indices: PackedInt32Array = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var surface: Array = []
	surface.resize(Mesh.ARRAY_MAX)
	surface[Mesh.ARRAY_VERTEX] = vertices
	surface[Mesh.ARRAY_TEX_UV] = uvs
	surface[Mesh.ARRAY_INDEX] = indices
	var plane: ArrayMesh = ArrayMesh.new()
	plane.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	_unit_meshes[slot] = plane
	return plane


## The strip shader's body, under [constant EffectMaterial.SHADER_HEADER]: the raw texel (the display value the
## reference blended, effect_colour.gdshaderinc) at `UV × uv_scale + uv_offset` — [method _apply_uv]'s tiles and
## scroll — times [member tint] in display space, which is where the reference applied `alpha` and a
## ColorTransform multiplier (TextureMaterialFragmentShader.as:32-40), then [BillboardSheet]'s proximity fade and
## the composite.
const SHADER_BODY: String = """
uniform sampler2D strip : filter_linear, repeat_enable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform vec4 tint = vec4(1.0);
// Metres of proximity fade; 0 switches the fade off (the player's soft-particles setting).
uniform float fade_distance = 0.0;

void fragment() {
	vec4 texel = texture(strip, UV * uv_scale + uv_offset);
	float texel_alpha = texel.a * tint.a;
	if (fade_distance > 0.0) {
		float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
		vec4 depth_view = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
		depth_view.xyz /= depth_view.w;
		texel_alpha *= clamp(1.0 - smoothstep(depth_view.z + fade_distance, depth_view.z, VERTEX.z), 0.0, 1.0);
	}
	vec4 fx = fx_composite(texel.rgb * tint.rgb, texel_alpha, SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb;
	ALPHA = fx.a;
}
"""

## The one compiled strip [Shader], shared by every beam of both blends (the blend is the material's).
static var _shader: Shader = null


## The beam's material. Unshaded because every one of these planes is `useLight = false`
## (ShotTrail.as:34, Trail1.as:33, Tracer.as:36); depth write off and cull disabled because every
## effect plane is (docs/WEAPONS_SPEC.md §4.3); repeat on along the beam (RailgunSFXModel.as:84,
## MachineGunSFXData.as:93, Tracer.as:44); linear filtering with no mipmaps (MachineGunSFXData.as:92,
## and WeaponAssets builds none); the reference's blend — [param additive] only for vulcan's tracer,
## `BlendMode.ADD` (Tracer.as:35) — and the frame's tone mapper ([method EffectMaterial.configure]).
static func _build_material(texture: Texture2D, additive: bool) -> ShaderMaterial:
	if _shader == null:
		_shader = EffectMaterial.make_shader(SHADER_BODY)
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _shader
	material.set_shader_parameter(&"strip", texture)
	EffectMaterial.configure(material, additive)
	material.set_shader_parameter(&"fade_distance",
		SOFT_ATTENUATION_METRES if GraphicsSettings.soft_particles_enabled() else 0.0)
	return material


## Warm-up behind the loading overlay (WeaponWarmup, docs/WEAPONS_SPEC.md §4.3): one beam of each blend through
## [method between] — the strip shader's two pipelines, the "normal" one on the sideways unit quad too (ricochet's
## tail) — [constant EffectMaterial.WARM_SIZE_M] wide and long, across the view at [method EffectMaterial.warm_spot],
## living until the caller frees them. Nothing when [param field] is not in the tree.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var texture: Texture2D = EffectMaterial.blank_texture()
	var spot: Vector3 = EffectMaterial.warm_spot(camera)
	var far_point: Vector3 = spot + camera.global_basis.x * EffectMaterial.WARM_SIZE_M
	var plain: TrailQuad = between(field, spot, far_point, EffectMaterial.WARM_SIZE_M, texture, false, 0)
	if plain != null:
		nodes.append(plain)
	var sideways: TrailQuad = between(field, spot, far_point, EffectMaterial.WARM_SIZE_M, texture, false, 0)
	if sideways != null:
		sideways.set_uv_sideways(true)
		nodes.append(sideways)
	var additive: TrailQuad = between(field, spot, far_point, EffectMaterial.WARM_SIZE_M, texture, true, 0)
	if additive != null:
		nodes.append(additive)
	return nodes
