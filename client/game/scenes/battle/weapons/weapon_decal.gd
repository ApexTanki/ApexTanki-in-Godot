class_name WeaponDecal
extends Decal
## A crater on the map: a projected texture with the original's first-in-first-out lifetime — only
## the ten newest survive, the eleventh starts a twenty-second fade, and its removal takes another
## two seconds (docs/WEAPONS_SPEC.md §4.4). Smoky drops a 2.50 m one at every map hit
## (`SmokyModel.as:139`).
##
## Ported from `models/battlefield/BattleView3D` (`:37-38`, `:130-146`, `:158-167`) and
## `models/battlefield/decals/DecalFactory` (`:17`, `:33-60`). What the two do between them:
##   * a new decal goes on a queue, and when the queue passes `MAX_TEMPORARY_DECALS = 10` the
##     **oldest** is handed to `FadingDecalsRenderer`, which writes `alpha = 1 − elapsed / 20000`
##     every frame (`decals/FadingDecalsRenderer.as:36-44`);
##   * once those 20 000 ms are spent, `removeDecal` tweens alpha to 0 over **2 s** and only then
##     disposes of the node (`BattleView3D.as:158-166`);
##   * the projection box is `radius × radius` across and **300 cm** deep, with an 85° angle limit
##     (`DecalFactory.as:59`).
##
## Two pieces of `DecalFactory` are deliberately not in here. The five probe rays it averages a
## surface normal from — centre plus ±50 cm on the right and up axes, cast from the shooter's barrel
## origin with length `|delta| + 200 cm` (`:37-55`) — belong to whoever knows where the shot came
## from, so [method drop] takes the finished normal. And the decal is parented to the field rather
## than to the map, because a Godot [Decal] projects onto whatever its `cull_mask` allows wherever it
## stands; it does not have to be a child of the thing it paints.
##
## Lifecycle copies [BonusPickupEffect]: a static factory, physics interpolation off, all motion in
## [method _process], `queue_free()` on itself. A fresh decal does not process at all — it only
## starts once the queue pushes it out.

## `BattleView3D.MAX_TEMPORARY_DECALS` (:37): how many craters are kept at full strength.
const MAX_TEMPORARY_DECALS: int = 10
## `BattleView3D.DECAL_FADING_TIME_MS` (:38): the linear alpha ramp the eleventh-oldest starts.
const DECAL_FADING_TIME_MS: float = 20000.0
## `new GTween(decal, 2, {alpha: 0})` (BattleView3D.as:160) — the removal tween, in milliseconds.
const DECAL_REMOVAL_MS: float = 2000.0
## `DecalFactory.createDecal` passes a projection depth of **300 cm** (`:59`), so the box is 3.00 m
## tall. Godot projects down the box's local −Y, which is why this is the Y of [member Decal.size]
## while the radius fills X and Z.
const PROJECTION_DEPTH_METRES: float = 3.0
## `DecalFactory.ANGLE_LIMIT = 85°` (`:17`) expressed as Godot's [member Decal.normal_fade], which
## thresholds the surface dot remapped into 0..1 rather than the angle itself — so the limit is
## `cos(85°) × 0.5 + 0.5`. The threshold is the source's; that Godot's own curve between the
## threshold and 1 is a smoothstep is an **assumption** about the engine, not something the
## ActionScript answers.
const ANGLE_LIMIT_NORMAL_FADE: float = 0.5435778713738291
## Every one of Godot's twenty render layers, the value `GraphicsSettings.DROP_ZONE_DECAL_CULL_MASK`
## subtracts from (graphics_settings.gd:402).
const ALL_VISUAL_LAYERS: int = 0xFFFFF
## Below this a surface normal is unusable and the crater is dropped flat against world up.
const MIN_NORMAL_LENGTH: float = 0.000001
## When the seed axis is this nearly parallel to the surface normal, the cross product that builds
## the crater's frame is ill conditioned and a second seed is used instead. The source has no such
## number — `DecalFactory` hands the engine a normal and lets the closed SWC build the frame — so
## this is an **assumption**, chosen only to be far enough from 1 to keep the arithmetic stable.
const PARALLEL_LIMIT: float = 0.99

## The queue of `BattleView3D.temporaryDecals` (:41), as weak references so a decal freed by anything
## else — a battle ending, [method WeaponField.clear_effects] — cannot be pulled back out of it and
## told to start fading. Oldest first.
static var _fifo: Array[WeakRef] = []

## Which part of the lifetime the decal is in: -1 while it is one of the ten kept, then 0 during the
## 20 000 ms ramp, then 1 during the 2 000 ms removal.
var _phase: int = -1
## Milliseconds spent in the current phase.
var _elapsed_ms: float = 0.0
## The alpha the removal tween starts from. It is not 1: the ramp before it has already taken the
## decal to nothing, and the original starts its tween from wherever the ramp left off
## (BattleView3D.as:160).
var _removal_from_alpha: float = 0.0


## Paints a crater of [param radius_metres] at [param world_point] under [param parent], facing
## [param surface_normal], and returns it. [param random_rotation] is the original's
## `RotationState`: true for the default `USE_RANDOM_ROTATION`, false for the `WITHOUT_ROTATION` that
## only hammer asks for (docs/WEAPONS_SPEC.md §4.4).
static func drop(parent: Node3D, world_point: Vector3, surface_normal: Vector3,
		radius_metres: float, decal_texture: Texture2D, random_rotation: bool) -> WeaponDecal:
	if parent == null or decal_texture == null or radius_metres <= 0.0:
		return null
	# The GRAPHICS page's "Shot marks" box: off, a shot leaves nothing on what it hits.
	if not GraphicsSettings.shot_marks_enabled():
		return null
	var decal: WeaponDecal = WeaponDecal.new()
	decal.name = "WeaponDecal"
	decal.texture_albedo = decal_texture
	# Godot projects along the box's local −Y, so the radius fills the two axes across the surface
	# and the 300 cm projection depth fills the one through it.
	decal.size = Vector3(radius_metres * 2.0, PROJECTION_DEPTH_METRES, radius_metres * 2.0)
	decal.cull_mask = surface_cull_mask()
	decal.normal_fade = ANGLE_LIMIT_NORMAL_FADE
	# `layers` is the crater's own render layer, which keeps it out of the UPDATE_ONCE reflection
	# probe's single bake (graphics_settings.gd:410) — a crater baked into the map's reflections
	# would still be there after it has faded away.
	decal.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	# Driven per rendered frame once it starts fading, so it must not also be interpolated between
	# physics ticks.
	decal.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	# A crater that is still one of the ten kept has nothing to do every frame.
	decal.set_process(false)
	parent.add_child(decal)
	decal.global_transform = _surface_frame(world_point, surface_normal, random_rotation)
	_push(decal)
	return decal


## How many craters are kept before the oldest starts to fade — `MAX_TEMPORARY_DECALS`.
static func max_decals() -> int:
	return MAX_TEMPORARY_DECALS


## What a crater may be painted on: everything except the three layers that stand on the map rather
## than being it. The original only ever probes `CollisionGroup.STATIC` (`DecalFactory.as:50`), so a
## tank, a bonus crate or an explosion sprite in the way must not catch the paint — which is the same
## exclusion, for the same reason, that `GraphicsSettings.DROP_ZONE_DECAL_CULL_MASK` makes
## (graphics_settings.gd:394-402). A function and not a `const`, because an autoload's constants are
## not compile-time constants for another script.
static func surface_cull_mask() -> int:
	return ALL_VISUAL_LAYERS & ~(GraphicsSettings.PLAYER_TANK_VISUAL_LAYER
		| GraphicsSettings.BONUS_VISUAL_LAYER | GraphicsSettings.WEAPON_VISUAL_LAYER)


## How many craters are in the queue right now, at most [method max_decals]. The weapon check reads
## it to prove a long burst does not leave the map buried (docs/WEAPONS_SPEC.md §7).
static func live_count() -> int:
	_prune()
	return _fifo.size()


func _process(delta: float) -> void:
	_elapsed_ms += delta * 1000.0
	if _phase == 0:
		# `decal.alpha = 1 - elapsed / fadeTime` (FadingDecalsRenderer.as:40).
		modulate.a = clampf(1.0 - _elapsed_ms / DECAL_FADING_TIME_MS, 0.0, 1.0)
		if _elapsed_ms > DECAL_FADING_TIME_MS:
			# `removeDecal` only runs once the ramp is past its time (:33-36), and it tweens from
			# whatever alpha the ramp finished on — which is nought. Two seconds of an invisible
			# decal, exactly as shipped; kept so the node count over a battle matches the original's.
			_phase = 1
			_elapsed_ms = 0.0
			_removal_from_alpha = modulate.a
		return
	if _phase == 1:
		var share: float = clampf(_elapsed_ms / DECAL_REMOVAL_MS, 0.0, 1.0)
		modulate.a = lerpf(_removal_from_alpha, 0.0, share)
		if _elapsed_ms >= DECAL_REMOVAL_MS:
			queue_free()


## Starts the 20 000 ms ramp — the original handing a popped decal to `FadingDecalsRenderer`
## (BattleView3D.as:138).
func _start_fading() -> void:
	if _phase >= 0:
		return
	_phase = 0
	_elapsed_ms = 0.0
	set_process(true)


## The crater's world frame: local +Y along the surface normal, so Godot's projection runs down −Y
## into the surface, turned about that normal by the original's rotation rule
## (`DecalFactory.getRotation`, `:67-76` — `Math.random() * 2π`, or 0 for `WITHOUT_ROTATION`).
static func _surface_frame(world_point: Vector3, surface_normal: Vector3,
		random_rotation: bool) -> Transform3D:
	var up: Vector3 = surface_normal
	if up.length() <= MIN_NORMAL_LENGTH:
		up = Vector3.UP
	up = up.normalized()
	# Any axis that is not the normal will do to seed the frame. The original's own zero is just as
	# arbitrary — `WITHOUT_ROTATION` returns 0 (DecalFactory.as:71-72) measured from whatever frame
	# the engine built round the normal — so there is nothing here to match, only a well-conditioned
	# cross product to get.
	var reference: Vector3 = Vector3.FORWARD
	if absf(up.dot(reference)) > PARALLEL_LIMIT:
		reference = Vector3.RIGHT
	var x_axis: Vector3 = reference.cross(up).normalized()
	var z_axis: Vector3 = x_axis.cross(up).normalized()
	var frame: Basis = Basis(x_axis, up, z_axis)
	if random_rotation:
		frame = Basis(up, randf() * TAU) * frame
	return Transform3D(frame, world_point)


## Queues [param decal] and pushes the oldest out when the queue passes ten
## (BattleView3D.as:135-139).
static func _push(decal: WeaponDecal) -> void:
	_prune()
	_fifo.append(weakref(decal))
	while _fifo.size() > MAX_TEMPORARY_DECALS:
		var reference: WeakRef = _fifo.pop_front()
		var oldest: WeaponDecal = reference.get_ref() as WeaponDecal
		if oldest != null:
			oldest._start_fading()


## Drops the references whose decals have already gone — a battle ending, a dev tool clearing the
## field. Without this the queue would count freed nodes against the ten that are still on the map.
static func _prune() -> void:
	var live: Array[WeakRef] = []
	for reference: WeakRef in _fifo:
		var decal: WeaponDecal = reference.get_ref() as WeaponDecal
		if decal != null and is_instance_valid(decal) and not decal.is_queued_for_deletion():
			live.append(reference)
	_fifo = live
