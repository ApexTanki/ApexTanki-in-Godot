class_name ElectricShell
extends Node3D
## The electric head a ricochet shell flies with: the `Projectile14 electric` look of the
## "Stylized Projectiles" pack, rebuilt out of that pack's own textures
## (assets/StylizedProjectiles/README.md records where each PNG came from).
##
## The pack ships its projectiles as Unity VFX Graph assets, which are GPU compute graphs with no
## Godot counterpart, so nothing here is a mechanical port of a graph: what IS taken from the pack
## is its art — `Glow01`, `Flash01`, `Lightning01` and `Point01` — and the arrangement the demo
## shows, which is four layers around one point:
##   1. a wide soft halo (`Glow01`), breathing slowly;
##   2. a small hot core (`Flash01`), breathing faster;
##   3. [constant ARC_COUNT] lightning strokes (`Lightning01`, a 5 x 2 flipbook of ten arcs — the
##      grid measured off the atlas, whose ten strokes sit on a 204.8 x 256 px lattice), each one
##      holding a random cell at a random roll for a few tens of milliseconds and then jumping to
##      another. They do not animate through the sheet in order: the demo's arcs snap, and a walked
##      flipbook reads as a loop where a snapped one reads as crackle;
##   4. sparks shed behind the head (`Point01`).
## Every layer is additive and unshaded, like the other effect planes this folder draws
## (docs/WEAPONS_SPEC.md §4.3), and every layer is multiplied by ONE colour — [method set_colour] —
## which is what lets a ricochet modification pick its own.
##
## The timings and the sizes below are this port's, not the pack's: a VFX Graph asset does not hand
## them over, so they were set by eye against the demo. They are all named constants for that
## reason. What is NOT a guess is the flipbook grid, the texture set and the layer arrangement.
##
## The sparks are emitted along a box that reaches [constant SPARK_TRAIL_M] behind the head rather
## than from a point. A ricochet shell flies at 100 m/s (ricochet.cfg:28), so at 60 fps it moves
## about 1.7 m between frames and a point emitter would lay its sparks down in visible clumps, one
## clump per frame; the box spreads each frame's births along the line the shell just flew.

# --- The pack's art ------------------------------------------------------------------------------

const TEXTURE_FOLDER: String = "res://assets/StylizedProjectiles/"
## `Glow01` — the soft halo.
const GLOW_TEXTURE: String = TEXTURE_FOLDER + "glow01.png"
## `Flash01` — the hot core.
const CORE_TEXTURE: String = TEXTURE_FOLDER + "flash01.png"
## `Lightning01` — ten arcs on a 5 x 2 grid.
const ARC_TEXTURE: String = TEXTURE_FOLDER + "lightning01.png"
## `Point01` — one spark.
const SPARK_TEXTURE: String = TEXTURE_FOLDER + "point01.png"
## Columns x rows of [constant ARC_TEXTURE], measured off the atlas.
const ARC_ATLAS: Vector2i = Vector2i(5, 2)

# --- The arrangement (set by eye against the pack's demo) -----------------------------------------

## Each layer's side, as a fraction of the size the caller asks for.
const GLOW_SCALE: float = 1.25
const CORE_SCALE: float = 0.46
const ARC_SCALE: float = 0.50
## How many strokes crackle around the core at once.
const ARC_COUNT: int = 4
## A stroke's side is jittered inside this band every time it jumps.
const ARC_SCALE_JITTER: Vector2 = Vector2(0.72, 1.30)
## How long one stroke holds its cell before it jumps, seconds. Each stroke rolls its own hold
## inside this band, so the [constant ARC_COUNT] of them never snap together.
const ARC_HOLD_S: Vector2 = Vector2(0.030, 0.075)
## How far off the core a stroke may sit, metres — enough to break the symmetry, not enough to
## come loose from the ball.
const ARC_OFFSET_M: float = 0.15
## A stroke starts at the first alpha and decays to the second across its hold.
const ARC_ALPHA: Vector2 = Vector2(1.0, 0.40)
## The halo's and the core's alpha at rest.
const GLOW_ALPHA: float = 0.55
const CORE_ALPHA: float = 1.0
## How far the core is pulled towards white, 0 for the flat colour and 1 for white. The pack's
## projectiles all burn white in the middle and carry their colour in the halo and the arcs around
## it, and additive blending needs that: a saturated red at m3 has nothing left to give above its
## own channel, so a core tinted the whole way reads dimmer than the m0 core rather than hotter.
const CORE_WHITENESS: float = 0.55
## Each breathes by this much of its own size, at this rate.
const GLOW_PULSE: float = 0.07
const GLOW_PULSE_HZ: float = 2.7
const CORE_PULSE: float = 0.13
const CORE_PULSE_HZ: float = 6.5
## The halo turns this slowly, the core the other way and faster, radians per second: without it the
## two soft discs read as one dead sprite.
const GLOW_SPIN_RAD_PER_S: float = 0.45
const CORE_SPIN_RAD_PER_S: float = -1.30

# --- The sparks ------------------------------------------------------------------------------------

const SPARK_COUNT: int = 32
const SPARK_LIFETIME_S: float = 0.28
const SPARK_SIZE_M: float = 0.15
## The emission box reaches this far behind the head — see the class comment.
const SPARK_TRAIL_M: float = 1.10
## How far off the flight line a spark may be born, metres.
const SPARK_SPREAD_M: float = 0.16
## A spark's own drift, metres per second, and how fast it is damped out.
const SPARK_SPEED_MPS: Vector2 = Vector2(0.5, 2.2)
const SPARK_DAMPING: float = 2.5
## Sparks are world-space and the head outruns them, so the node's cull box has to hold the whole
## tail it leaves behind: 100 m/s over [constant SPARK_LIFETIME_S] is 28 m, rounded up.
const SPARK_VISIBILITY_M: float = 32.0

## The four textures, loaded once between them. A missing import leaves a null here and the layer
## it belongs to is simply not built, which is the same contract [WeaponAssets] gives its callers.
static var _textures: Dictionary = {}
## The sparks' shared resources (0.2.1, docs/WEAPONS_SPEC.md §4.3 "Warm-up"): the process material with its scale
## curve and colour ramp, the draw-pass quad and the material BASE are identical for every shell, so they are built
## once and kept with [member _textures] ([method clear_cache]); per shell only the emitter and its own duplicate of
## the base, which carries the tint. Before this every shell built all five and a new particle shader variant with them.
static var _spark_process: ParticleProcessMaterial = null
static var _spark_quad: QuadMesh = null
static var _spark_base: StandardMaterial3D = null
## The proximity fade [member _spark_base] was built with (0 = none): the one input that can differ between shells,
## through the player's soft-particles setting, so a change rebuilds the base instead of serving a stale one.
static var _spark_base_fade_m: float = -1.0
## The planes' material bases, one per texture and proximity fade, and the last shell's own materials (perf fix of
## 2026-10-17, OPTIMIZATION_RESULTS.md). Every shell used to build its plane materials new with the LINEAR filter, and GraphicsSettings' node_added
## hook switched them to the world's sampling the moment the planes entered the tree; a material variant stays compiled
## only while a material that was assigned with it is alive, so with no other shell in the air both variants were compiled
## again for every shell (~20 ms of main thread per ricochet shot in tools/perf_battle; the warm-up's compile went with
## its freed nodes). A base already carries the world's sampling and a shell takes duplicates of it, which the hook leaves
## as they are; the last shell's materials are kept until the next shell is built, so its variants never lapse.
static var _plane_bases: Dictionary = {}
static var _last_shell_materials: Array[Material] = []

var _colour: Color = Color.WHITE
var _alpha: float = 1.0
var _size_m: float = 1.0
var _age_s: float = 0.0

var _glow: MeshInstance3D = null
var _glow_material: StandardMaterial3D = null
var _core: MeshInstance3D = null
var _core_material: StandardMaterial3D = null
var _sparks: GPUParticles3D = null
var _spark_material: StandardMaterial3D = null

## One crackling stroke: its plane, its material, the offset it sits at, the side it is drawn at,
## and how much of its hold is left.
var _arcs: Array[MeshInstance3D] = []
var _arc_materials: Array[StandardMaterial3D] = []
var _arc_offsets: PackedVector3Array = PackedVector3Array()
var _arc_sides: PackedFloat32Array = PackedFloat32Array()
var _arc_rolls: PackedFloat32Array = PackedFloat32Array()
var _arc_left_s: PackedFloat32Array = PackedFloat32Array()
var _arc_hold_s: PackedFloat32Array = PackedFloat32Array()


## Hangs the head under [param parent] — a shell's `ShellVisual` — [param size_metres] across at its
## widest, tinted [param colour], with [param soft_attenuation_m] of proximity fade on every plane
## (0 for none). Returns null when the pack's textures are not importable, so one `!= null` test at
## the call site covers the failure.
static func attach(parent: Node3D, size_metres: float, colour: Color,
		soft_attenuation_m: float) -> ElectricShell:
	if parent == null or size_metres <= 0.0:
		return null
	var glow: Texture2D = texture(GLOW_TEXTURE)
	var core: Texture2D = texture(CORE_TEXTURE)
	if glow == null and core == null:
		return null
	var head: ElectricShell = ElectricShell.new()
	head.name = "ElectricShell"
	head._size_m = size_metres
	head._colour = colour
	# The head is placed from the camera every frame, so it must not also be interpolated between
	# physics ticks (the same reason `ShotSprite` and `TrailQuad` switch it off).
	head.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	parent.add_child(head)
	head._build(soft_attenuation_m)
	head._place()
	return head


## Multiplies the whole head by [param colour]. The ricochet modifications differ by nothing else.
func set_colour(colour: Color) -> void:
	_colour = colour
	_apply_colour()


## Multiplies the whole head's alpha — the ricochet shell's fade over its last metres
## (RicochetShot.as:320-337), applied here exactly as [method ProjectileWeapon.ShotSprite.set_alpha]
## applies it to the ball it replaces.
func set_alpha(alpha: float) -> void:
	_alpha = clampf(alpha, 0.0, 1.0)
	_apply_colour()


func _process(delta: float) -> void:
	_age_s += delta
	for i: int in range(_arcs.size()):
		_arc_left_s[i] -= delta
		if _arc_left_s[i] <= 0.0:
			_reseed_arc(i)
	_place()


# --- Building ------------------------------------------------------------------------------------


func _build(soft_attenuation_m: float) -> void:
	var glow_texture: Texture2D = texture(GLOW_TEXTURE)
	if glow_texture != null:
		_glow_material = _plane_material(glow_texture, soft_attenuation_m)
		_glow = _build_plane("Glow", _size_m * GLOW_SCALE, _glow_material)
	var core_texture: Texture2D = texture(CORE_TEXTURE)
	if core_texture != null:
		_core_material = _plane_material(core_texture, soft_attenuation_m)
		_core = _build_plane("Core", _size_m * CORE_SCALE, _core_material)
	var arc_texture: Texture2D = texture(ARC_TEXTURE)
	if arc_texture != null:
		for i: int in range(ARC_COUNT):
			var material: StandardMaterial3D = _plane_material(arc_texture, soft_attenuation_m)
			# The cell rectangle rides in the UV transform, so the frame's own size is fixed here
			# and only the offset moves when the stroke jumps.
			material.uv1_scale = Vector3(1.0 / float(ARC_ATLAS.x), 1.0 / float(ARC_ATLAS.y), 1.0)
			_arcs.append(_build_plane("Arc%d" % i, _size_m * ARC_SCALE, material))
			_arc_materials.append(material)
			_arc_offsets.append(Vector3.ZERO)
			_arc_sides.append(1.0)
			_arc_rolls.append(0.0)
			_arc_left_s.append(0.0)
			_arc_hold_s.append(ARC_HOLD_S.y)
			_reseed_arc(i)
	_build_sparks(soft_attenuation_m)
	_last_shell_materials.clear()
	for material: Material in [_glow_material, _core_material, _spark_material]:
		if material != null:
			_last_shell_materials.append(material)
	for material: StandardMaterial3D in _arc_materials:
		_last_shell_materials.append(material)
	_apply_colour()


## One camera-facing quad. The render flags are the ones every effect plane in this folder carries
## (`ProjectileWeapon.ShotSprite._build`).
func _build_plane(plane_name: String, side_metres: float, material: StandardMaterial3D) -> MeshInstance3D:
	var plane: MeshInstance3D = MeshInstance3D.new()
	plane.name = plane_name
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(side_metres, side_metres)
	plane.mesh = quad
	plane.material_override = material
	plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	plane.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	plane.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	plane.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(plane)
	return plane


func _build_sparks(soft_attenuation_m: float) -> void:
	var spark_texture: Texture2D = texture(SPARK_TEXTURE)
	if spark_texture == null:
		return
	# This shell's own copy of the shared base, for the tint alone (`_apply_colour` writes its albedo_color): a
	# duplicate shares the base's shader and pipeline, so a new shell costs one material RID and no compile.
	_spark_material = _spark_material_base(spark_texture, soft_attenuation_m).duplicate() as StandardMaterial3D

	_sparks = GPUParticles3D.new()
	_sparks.name = "Sparks"
	_sparks.amount = SPARK_COUNT
	_sparks.lifetime = SPARK_LIFETIME_S
	_sparks.process_material = _spark_process_material()
	_sparks.draw_pass_1 = _spark_quad_mesh()
	_sparks.material_override = _spark_material
	# World space: the head outruns its own sparks, which is the point of them.
	_sparks.local_coords = false
	_sparks.visibility_aabb = AABB(Vector3.ONE * -SPARK_VISIBILITY_M, Vector3.ONE * (SPARK_VISIBILITY_M * 2.0))
	_sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sparks.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_sparks.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	_sparks.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_sparks.emitting = true
	add_child(_sparks)


## The sparks' material base, shared by every shell (see [member _spark_process]): [method _build_material] with the
## particle flags. Rebuilt when the proximity fade asked for differs from the one it was built with.
static func _spark_material_base(spark_texture: Texture2D, soft_attenuation_m: float) -> StandardMaterial3D:
	var fade_m: float = soft_attenuation_m if soft_attenuation_m > 0.0 and GraphicsSettings.soft_particles_enabled() else 0.0
	if _spark_base != null and is_equal_approx(_spark_base_fade_m, fade_m) and _spark_base.albedo_texture == spark_texture:
		GraphicsSettings.apply_texture_sampling(_spark_base)
		return _spark_base
	var base: StandardMaterial3D = _build_material(spark_texture, soft_attenuation_m)
	GraphicsSettings.apply_texture_sampling(base)
	# The particle's own colour has to reach the material for the ramp's fade to be visible, and the
	# quads have to face the camera the way every other plane here does. It is the PARTICLES
	# billboard and not the plain one: the plain mode overwrites the whole model basis with the
	# camera's, which throws away the per-particle scale the ramp and the curve above write.
	base.vertex_color_use_as_albedo = true
	base.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	base.particles_anim_h_frames = 1
	base.particles_anim_v_frames = 1
	base.particles_anim_loop = false
	_spark_base = base
	_spark_base_fade_m = fade_m
	return base


## The sparks' draw-pass quad, shared by every shell.
static func _spark_quad_mesh() -> QuadMesh:
	if _spark_quad == null:
		var quad: QuadMesh = QuadMesh.new()
		quad.size = Vector2(SPARK_SIZE_M, SPARK_SIZE_M)
		_spark_quad = quad
	return _spark_quad


## The sparks' process material with its scale curve and colour ramp, shared by every shell: nothing in it is
## per shell, and one process material is one particle shader.
static func _spark_process_material() -> ParticleProcessMaterial:
	if _spark_process != null:
		return _spark_process
	var particles: ParticleProcessMaterial = ParticleProcessMaterial.new()
	particles.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	# The shell's local +Z runs BACKWARDS along the flight line (`WeaponProjectile._orient`), so a
	# box half as deep as the tail, pushed half a tail back, covers the line just flown.
	particles.emission_box_extents = Vector3(SPARK_SPREAD_M, SPARK_SPREAD_M, SPARK_TRAIL_M * 0.5)
	particles.emission_shape_offset = Vector3(0.0, 0.0, SPARK_TRAIL_M * 0.5)
	particles.direction = Vector3(0.0, 0.0, 1.0)
	particles.spread = 180.0
	particles.initial_velocity_min = SPARK_SPEED_MPS.x
	particles.initial_velocity_max = SPARK_SPEED_MPS.y
	particles.gravity = Vector3.ZERO
	particles.damping_min = SPARK_DAMPING
	particles.damping_max = SPARK_DAMPING
	particles.scale_min = 0.55
	particles.scale_max = 1.25
	var scale_curve: Curve = Curve.new()
	scale_curve.add_point(Vector2(0.0, 1.0))
	scale_curve.add_point(Vector2(1.0, 0.0))
	var scale_texture: CurveTexture = CurveTexture.new()
	scale_texture.curve = scale_curve
	particles.scale_curve = scale_texture
	# A flat white base: the tint is the draw pass's, and the ramp is only the fade (a coloured
	# `color` here would silently win over the ramp).
	particles.color = Color.WHITE
	var ramp: Gradient = Gradient.new()
	ramp.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	ramp.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	var ramp_texture: GradientTexture1D = GradientTexture1D.new()
	ramp_texture.gradient = ramp
	particles.color_ramp = ramp_texture
	_spark_process = particles
	return particles


## Warm-up behind the loading overlay (WeaponWarmup, docs/WEAPONS_SPEC.md §4.3): one head through [method attach] on
## a stand-in ([method EffectMaterial.warm_anchor]), [constant EffectMaterial.WARM_SIZE_M] across, white, with a
## positive soft attenuation so the planes take the proximity-fade material variant the ricochet shell takes — its
## four StandardMaterial3D variants, the shared spark resources and the particle shader, all with the pack's own
## textures. The anchor is what is returned; the caller frees it. Nothing when the pack is not in the project or
## [param field] is not in the tree.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var anchor: Node3D = EffectMaterial.warm_anchor(field, camera)
	var head: ElectricShell = attach(anchor, EffectMaterial.WARM_SIZE_M, Color.WHITE, 1.0)
	if head == null:
		anchor.free()
		return nodes
	nodes.append(anchor)
	return nodes


# --- Per frame -----------------------------------------------------------------------------------


## Every plane is screen-aligned about the head's own point, each with its own roll — the same
## camera-basis trick `ProjectileWeapon.ShotSprite._face` uses, done once for the whole head.
func _place() -> void:
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	var view: Basis = camera.global_basis if camera != null else Basis.IDENTITY
	var centre: Vector3 = global_position
	if _glow != null:
		var breath: float = 1.0 + GLOW_PULSE * sin(_age_s * TAU * GLOW_PULSE_HZ)
		_glow.global_transform = Transform3D(
			view * Basis(Vector3.BACK, _age_s * GLOW_SPIN_RAD_PER_S).scaled(Vector3.ONE * breath),
			centre)
	if _core != null:
		var breath: float = 1.0 + CORE_PULSE * sin(_age_s * TAU * CORE_PULSE_HZ)
		_core.global_transform = Transform3D(
			view * Basis(Vector3.BACK, _age_s * CORE_SPIN_RAD_PER_S).scaled(Vector3.ONE * breath),
			centre)
	for i: int in range(_arcs.size()):
		var roll: Basis = Basis(Vector3.BACK, _arc_rolls[i]).scaled(Vector3.ONE * _arc_sides[i])
		# The offset is a SCREEN offset: it has to survive the camera turning, so it is spent in
		# view space and not in the world.
		_arcs[i].global_transform = Transform3D(view * roll, centre + view * _arc_offsets[i])
		# A stroke dims across its hold, which is what turns three static quads into a crackle.
		var t: float = 1.0 - clampf(_arc_left_s[i] / maxf(_arc_hold_s[i], 0.0001), 0.0, 1.0)
		_arc_materials[i].albedo_color = _tinted(lerpf(ARC_ALPHA.x, ARC_ALPHA.y, t))


## Jumps stroke [param index] to another cell of the atlas, another roll, another size and another
## place beside the core, and starts its hold again.
func _reseed_arc(index: int) -> void:
	var cell: int = randi() % (ARC_ATLAS.x * ARC_ATLAS.y)
	var column: int = cell % ARC_ATLAS.x
	var row: int = cell / ARC_ATLAS.x
	_arc_materials[index].uv1_offset = Vector3(
		float(column) / float(ARC_ATLAS.x), float(row) / float(ARC_ATLAS.y), 0.0)
	_arc_rolls[index] = randf() * TAU
	_arc_sides[index] = randf_range(ARC_SCALE_JITTER.x, ARC_SCALE_JITTER.y)
	var angle: float = randf() * TAU
	var reach: float = randf() * ARC_OFFSET_M * _size_m
	_arc_offsets[index] = Vector3(cos(angle) * reach, sin(angle) * reach, 0.0)
	_arc_hold_s[index] = randf_range(ARC_HOLD_S.x, ARC_HOLD_S.y)
	_arc_left_s[index] = _arc_hold_s[index]


# --- Colour --------------------------------------------------------------------------------------


func _apply_colour() -> void:
	if _glow_material != null:
		_glow_material.albedo_color = _tinted(GLOW_ALPHA)
	if _core_material != null:
		var hot: Color = _tinted(CORE_ALPHA)
		_core_material.albedo_color = Color(
			lerpf(hot.r, 1.0, CORE_WHITENESS),
			lerpf(hot.g, 1.0, CORE_WHITENESS),
			lerpf(hot.b, 1.0, CORE_WHITENESS),
			hot.a)
	if _spark_material != null:
		_spark_material.albedo_color = _tinted(1.0)
	for material: StandardMaterial3D in _arc_materials:
		material.albedo_color = _tinted(material.albedo_color.a)


## The head's colour at [param alpha], with the fade of [method set_alpha] already in it.
func _tinted(alpha: float) -> Color:
	return Color(_colour.r, _colour.g, _colour.b, clampf(alpha, 0.0, 1.0) * _alpha)


# --- Loading -------------------------------------------------------------------------------------


## One of the pack's textures at [param path], loaded once and kept between every shell in the
## battle. Null — and one warning — when the file is not in the project, so one `!= null` test at
## the call site covers the failure and a missing import leaves a layer undrawn instead of breaking
## the shot. [RicochetWeapon] uses it for the tail strip too.
static func texture(path: String) -> Texture2D:
	if _textures.has(path):
		return _textures[path]
	var texture: Texture2D = null
	if ResourceLoader.exists(path):
		texture = ResourceLoader.load(path) as Texture2D
	if texture == null:
		push_warning("ElectricShell: %s is not in the project — that layer is not drawn." % path)
	_textures[path] = texture
	return texture


## Drops the cached textures and the sparks' shared resources (the twin of [method WeaponAssets.clear_cache]) —
## at battle exit, beside `WeaponAssets.clear_cache()`. Correctness never depends on it: the next shell rebuilds them.
static func clear_cache() -> void:
	_textures.clear()
	_spark_process = null
	_spark_quad = null
	_spark_base = null
	_spark_base_fade_m = -1.0
	_plane_bases.clear()
	_last_shell_materials.clear()


## A plane's own material: a duplicate of the shared base for [param texture] and the proximity fade asked for
## ([member _plane_bases]), the base first given the world's current texture sampling.
static func _plane_material(texture: Texture2D, soft_attenuation_m: float) -> StandardMaterial3D:
	var fade_m: float = soft_attenuation_m if soft_attenuation_m > 0.0 and GraphicsSettings.soft_particles_enabled() else 0.0
	var key: String = "%d|%f" % [texture.get_instance_id(), fade_m]
	var base: StandardMaterial3D = _plane_bases.get(key)
	if base == null:
		base = _build_material(texture, soft_attenuation_m)
		_plane_bases[key] = base
	GraphicsSettings.apply_texture_sampling(base)
	return base.duplicate() as StandardMaterial3D


## Unshaded, additive, two-sided, no depth write and no mipmaps — the flags docs/WEAPONS_SPEC.md §4.3
## puts on every effect plane, and no repeat because the arc's cell rectangle rides in the UV
## transform and a repeat would wrap it into the neighbouring cell.
static func _build_material(texture: Texture2D, soft_attenuation_m: float) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_texture = texture
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	material.texture_repeat = false
	if soft_attenuation_m > 0.0 and GraphicsSettings.soft_particles_enabled():
		material.proximity_fade_enabled = true
		material.proximity_fade_distance = soft_attenuation_m
	return material
