class_name StreamEffects
extends Node3D

const RscData: GDScript = preload("res://scenes/battle/weapons/stream_rsc.g.gd")
const ASSET_FLAMETHROWER: String = "flamethrower"
const ASSET_FREZEE: String = "frezee"
## Everything a held stream shows and sounds like, from the trigger press to the last particle:
## firebird's flame and freeze's ice (docs/WEAPONS_SPEC.md §2.8). One node per activation, built by
## [StreamWeapon] under the [WeaponField] and freeing itself; the loop that decides who is hit lives in
## the weapon, nothing here does.
##
## The source is the RSC / FlashTanki client (`Desktop\RSC\Client\library.swf`, decompiled with FFDec 26.3.0), not
## TankiVerse: `O/jete/Bawaz.as` is the one graphic effect both weapons run, built with their own constants
## (`O/qef/Sol.as` firebird, `O/dozas/Gozipijoh.as` freeze) and their own art resource ids
## (`data\garage\items\weapons\default\{flamethrower,freeze}.json`), converted by
## `tools/import_rsc_stream.gd` into `res://assets/rsc_stream/`.
##
## Five things live in this one node, all created together when the trigger goes down and removed together when it comes
## up (`O/qef/Vogigy.as:54-91` firebird, `O/dozas/Foc.as:47-92` freeze):
##   * the graphic effect — `O/jete/Bawaz.as`: a manual pool of at most 20 sprites, each its own ray inside the cone, and
##     a muzzle plane welded to the turret. Ported by hand and not with a GPUParticles3D because every particle is killed
##     by a ray test each frame (`Bawaz.as:191`), which a GPU emitter cannot do;
##   * two lights (`OmniStreamLightEffect`) — one welded to the muzzle, one sliding down the stream — see [StreamLight];
##   * one `MobileSound3DEffect` on the turret (`Vogigy.as:67-70`) — a real loop, stopped on release (00_PORT_SPEC A-7).
##
## `kill()` (`Bawaz.as:220-227`) removes the plane at once, stops emission and lets the particles already in flight run out
## — `play()` returns `!dead || numParticles > 0` (`:217`). [method close] is that call: the plane and the sound go now,
## the lights fade over 250 ms, and this node frees itself when the last particle has died, at most `range / speed` later.
##
## Both weapons share this one class because they share every line of the loop; the numbers that differ are a [Look],
## built once per weapon by [method firebird_look] / [method freeze_look], and every literal in those two builders carries
## the source line it came from.
##
## What is DRAWN is RSC's own 20 flat sprites and muzzle plane again (owner request of 2026-10-21: "use original tanki
## online legacy version of shooting animation and effects for weapons freeze and firebird"). The later 3D HD layer,
## [StreamHd], is still in the tree but is not built for a game stream ([method open]); its A/B switch stays for
## `tools/perf_battle.gd --stream-hd` and `tools/stream_hd_bench.gd`.

## The per-weapon presentation numbers, read once by [StreamWeapon] and handed to every
## [StreamEffects] it opens. A data bag, not behaviour: the two builders below fill it.
class Look extends RefCounted:
	## The particle flipbook (`fireball.png` 100 x 100 @ 30, `snow_flake.png` 150 x 150 @ 30).
	var particle_sheet: WeaponAssets.Sheet = null
	## The muzzle plane's strip (`shot.png` 50 x 232 @ 25, `snow_breeze.png` 250 x 150 @ 25).
	var plane_sheet: WeaponAssets.Sheet = null
	## `particleSpeed`, metres per second (the original's centimetres per second / 100).
	var particle_speed_m_s: float = 0.0
	## `maxParticles` — the pool size; emission pauses while this many are in flight.
	var max_particles: int = 0
	## The sprite's side at scale 1, metres.
	var particle_base_size_m: float = 1.0
	## `START_SCALE` at the muzzle and `END_SCALE` half way down the range.
	var particle_start_scale: float = 1.0
	var particle_end_scale: float = 1.0
	## `PARTICLE_ROTATON_SPEED`, radians per second about the view axis; 0 for a sprite that never turns.
	var particle_spin_rad_s: float = 0.0
	## Whether a new particle starts on a random frame of its flipbook.
	var particle_random_start_frame: bool = false
	## The sprite's soft-particle depth fade, metres (`softAttenuation` / 100).
	var particle_soft_attenuation_m: float = 0.0
	## Metres along its own ray a new particle already stands: `newylodip + random × zajacyzy` (`Bawaz.as:254`).
	var particle_spawn_offset_min_m: float = 0.0
	var particle_spawn_offset_m: float = 0.0
	## `PLANE_WIDTH` and `PLANE_LENGTH`, metres.
	var plane_width_m: float = 0.0
	var plane_length_m: float = 0.0
	## The plane's frame rate, frames per second (`plane.update(dt, 25)` on both weapons).
	var plane_fps: float = 0.0
	## True when the strip's U runs ALONG the plane (freeze); false when it runs across it and V runs
	## along (firebird after `setUVsSideways()`).
	var plane_uv_along_length: bool = false
	## The plane's fixed `ColorTransform`: multipliers and 0..255 offsets, RGBA.
	var plane_multiplier: Vector4 = Vector4.ONE
	var plane_offset: Vector4 = Vector4.ZERO
	## The particle gradient, keyed on `distance / range`: empty for a weapon without one.
	var gradient_t: PackedFloat64Array = PackedFloat64Array()
	var gradient_multiplier: Array[Vector4] = []
	var gradient_offset: Array[Vector4] = []
	## The reference's blend for the sprites and the plane — false for blendMode "normal", which both streams are
	## (docs/WEAPONS_SPEC.md §4.3, [EffectMaterial]).
	var additive: bool = false
	## The two light curves: `<asset>_m<N>_muzzle` played once, then `<asset>_m<N>_shot` looped.
	var start_light: Dictionary = {}
	var loop_light: Dictionary = {}
	## Which HD look this weapon draws instead of the flat sprites ([constant StreamHd.KIND_FIRE], [constant StreamHd.KIND_FROST]);
	## [constant StreamHd.KIND_NONE] keeps the reference's sprites and plane (a blank warm-up look, a test look).
	var hd_kind: int = StreamHd.KIND_NONE
	## The loop, already a per-weapon duplicate with its loop flag set; null when the file is missing.
	var loop_sound: AudioStream = null
	## How far into the file the loop starts and restarts, milliseconds: past its silent lead-in (OWNER-DIRECTED smoothing, 2026-10-07).
	var loop_seek_ms: float = 0.0
	## `SOUND_VOLUME`.
	var sound_volume: float = 1.0


## A `StreamLightEffect` (`models/sfx/StreamLightEffect.as:42-143`) on top of [WeaponLight], which
## the latter's class comment reserves for this family: the `_muzzle` curve once as the start
## (`OmniStreamLightEffect.as:17`, `:19`), then the `_shot` flicker looped with a lap length of
## `loopTime + random × loopTime/4 − loopTime/8` re-rolled on every lap (`:21`, `StreamLightEffect.as:74`),
## and [method stop] fading the intensity to nothing over `FADE_TIME = 250` ms before the light is
## dropped (`:45`, `:104-116`). Everything else — the keyframe lerp, the follower, the attenuation
## mapping — is inherited unchanged; only [method _process] and [method stop] are this class's.
class StreamLight extends WeaponLight:
	## `FADE_TIME = 250` milliseconds (StreamLightEffect.as:45).
	const FADE_TIME_MS: float = 250.0
	## `random = loopTime / 4` (OmniStreamLightEffect.as:21): the lap is jittered by ± an eighth.
	const JITTER_DIVISOR: float = 4.0

	## The loop curve, loaded into the inherited keyframe vectors once the start curve is done.
	var _loop_animation: Dictionary = {}
	## `starting` (StreamLightEffect.as:54): still on the start curve.
	var _starting: bool = true
	## `loopTime` (:51): the loop curve's own length, milliseconds.
	var _loop_ms: float = 0.0
	## `currentLoopTime` (:52): this lap's length, jittered.
	var _current_loop_ms: float = 0.0
	## `fading` / `fadeTime` (:58-59).
	var _fading: bool = false
	var _fade_ms: float = 0.0

	## Starts one stream light under [param parent]: [param start_animation] once, then
	## [param loop_animation] until [method stop]. Welded to [param follow] at [param follow_offset]
	## when a follower is given (the muzzle light, `MuzzlePositionProvider`), otherwise standing at
	## [param world_point] until [method WeaponLight.place_at] moves it (the stream light,
	## `CollisionObject3DPositionProvider`). Null when either curve is empty — a skin with no light
	## data has no light, and nothing is pushed (WeaponLights G-4).
	static func start(parent: Node3D, start_animation: Dictionary, loop_animation: Dictionary,
			follow: Node3D, follow_offset: Vector3, world_point: Vector3) -> StreamLight:
		if parent == null or start_animation.is_empty() or loop_animation.is_empty():
			return null
		var light: StreamLight = StreamLight.new()
		light.name = "StreamLight"
		light._load_keyframes(start_animation)
		if light._times.is_empty():
			light.free()
			return null
		light._curve_ms = light._times[light._times.size() - 1]
		light._duration_ms = light._curve_ms
		light._loop_animation = loop_animation
		light._point = world_point
		if is_instance_valid(follow):
			light._follow = follow
			light._had_follow = true
		light._follow_offset = follow_offset
		# The same three settings WeaponLight._spawn makes (weapon_light.gd:224-233): no shadow map on
		# an effect light, the weapon visual layer, and no interpolation on a per-frame driven node.
		light.shadow_enabled = false
		light.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
		light.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		parent.add_child(light)
		# And its fourth (weapon_light.gd:235-236): handed to the Lighting row as a shot light — dark below Medium,
		# budgeted at Medium, shadowed at Ultra. Unregistered, the two lights of every firing vulcan, firebird and
		# freeze (up to 15 m each) would light at every Lighting level, Off included.
		GraphicsSettings.register_effect_light(light, true)
		light._apply_at(0.0)
		light._place()
		return light

	## `StreamLightEffect.stop()` (:132-136): begin the 250 ms fade; the light frees itself at the end
	## of it. Safe to call twice — the second call only restarts the fade clock, as the original's does.
	func stop() -> void:
		_fading = true
		_fade_ms = 0.0

	## `StreamLightEffect.play()` (:76-118), in its order: advance the start curve or the loop, place
	## the light, then apply the fade on top of whatever the curve wrote.
	func _process(delta: float) -> void:
		if _had_follow and not is_instance_valid(_follow):
			# The turret went away under the muzzle light; nothing else would ever free it.
			queue_free()
			return
		var elapsed_ms: float = delta * 1000.0
		_elapsed_ms += elapsed_ms
		# A light the Lighting row holds dark is not written every frame (WeaponLight._writes_this_frame); its
		# clocks, the loop and the fade, run on.
		var writes: bool = _writes_this_frame(delta)
		if _starting:
			# `startAnimation.updateByTime(light, currentTime, startTime)` (:85) — the curve at its own
			# length, so the scale inside _apply_at is 1.
			if writes:
				_apply_at(_elapsed_ms)
			if _elapsed_ms >= _duration_ms:
				_starting = false
				_switch_to_loop()
		else:
			if _elapsed_ms > _current_loop_ms:
				# `currentTime = currentTime % currentLoopTime; startLoop()` (:96-100).
				_elapsed_ms = fmod(_elapsed_ms, _current_loop_ms) if _current_loop_ms > 0.0 else 0.0
				_start_loop()
			# `loopAnimation.updateByTime(light, currentTime, loopTime)` (:101) — against the curve's
			# OWN length, not the jittered lap, so a long lap holds the last keyframe and a short one
			# wraps early.
			if writes:
				_apply_at(_elapsed_ms)
		if writes:
			_place()
		if _fading:
			_fade_ms += elapsed_ms
			if _fade_ms <= FADE_TIME_MS:
				if writes:
					light_energy *= 1.0 - _fade_ms / FADE_TIME_MS
			else:
				light_energy = 0.0
				queue_free()

	## The muzzle light welded to the turret as it is DRAWN, not at its physics pose: [method WeaponLight._place] reads the
	## follower's `global_transform`, which is the last tick's pose, so on a tank that drives or turns the light ran up to
	## one tick (1/60 s) of travel behind the barrel it is meant to sit on, and stepped once a tick, while the sprites and the
	## HD puffs are born from the drawn pose (OWNER-DIRECTED smoothing, 2026-10-07, docs/WEAPONS_SPEC.md §2.8.3).
	func _place() -> void:
		if not is_inside_tree():
			return
		if is_instance_valid(_follow) and _follow.is_inside_tree():
			global_position = _follow.get_global_transform_interpolated() * _follow_offset
			return
		global_position = _point

	## `starting = false; currentTime = 0; startLoop()` (:88-90): the loop curve replaces the start
	## curve in the inherited keyframe vectors.
	func _switch_to_loop() -> void:
		_times = PackedFloat64Array()
		_intensities = PackedFloat64Array()
		_begins = PackedFloat64Array()
		_ends = PackedFloat64Array()
		_colors = PackedColorArray()
		_load_keyframes(_loop_animation)
		if _times.is_empty():
			queue_free()
			return
		_curve_ms = _times[_times.size() - 1]
		_duration_ms = _curve_ms
		_loop_ms = _curve_ms
		_elapsed_ms = 0.0
		_start_loop()

	## `startLoop()` (:72-75): `currentLoopTime = loopTime + random() × random − random / 2` with
	## `random = loopTime / 4` — a lap between 7/8 and 9/8 of the curve.
	func _start_loop() -> void:
		var jitter_ms: float = _loop_ms / JITTER_DIVISOR
		_current_loop_ms = _loop_ms + randf() * jitter_ms - jitter_ms * 0.5


## One flying sprite — the `Particle` inner classes of the two graphic effects
## (`FlamethrowerGraphicEffect.as:314-408`, an `AnimatedSprite3D`; `FreezeGraphicEffect.as:287-384`,
## a `Sprite3D`). A camera-facing quad whose frame, size, tint and roll the owning [StreamEffects]
## writes every frame; it does no work of its own.
class Particle extends MeshInstance3D:
	## Where the sprite is, world metres (`particle.x/y/z`).
	var world_point: Vector3 = Vector3.ZERO
	## `particle.velocity`, world metres per second — the cone direction times the speed, plus the
	## shooter's own velocity.
	var velocity: Vector3 = Vector3.ZERO
	## `particle.distance`, metres flown, counting from the spawn offset.
	var distance_m: float = 0.0
	## The fractional flipbook frame.
	var frame: float = 0.0
	## `particle.rotation`, radians about the view axis (freeze only).
	var roll: float = 0.0
	## The side of the quad this frame, metres.
	var size_m: float = 1.0
	## True until the frame the sprite is born in has placed it (StreamEffects._advance_particle).
	var newborn: bool = false
	## When the sprite last flew, on its stream's own clock, seconds (StreamEffects._simulate_sprites).
	var flown_at_s: float = 0.0
	## The per-sprite material, kept so the per-frame writes need no lookup.
	var _material: ShaderMaterial = null
	## The sheet the frame rectangles come from.
	var _sheet: WeaponAssets.Sheet = null
	var _drawn_frame: int = -1

	## Writes frame [param index]'s UV rectangle.
	func apply_frame(index: int) -> void:
		if _material == null or _sheet == null:
			return
		var clamped_frame: int = clampi(index, 0, _sheet.frame_count - 1)
		if clamped_frame == _drawn_frame:
			return
		_drawn_frame = clamped_frame
		var rect: Rect2 = _sheet.frame_uv(clamped_frame)
		_material.set_shader_parameter(&"frame_uv", Vector4(rect.position.x, rect.position.y, rect.size.x, rect.size.y))

	## Writes the `ColorTransform`: multipliers and 0..255 offsets, RGBA.
	func apply_color(multiplier: Vector4, offset: Vector4) -> void:
		if _material == null:
			return
		_material.set_shader_parameter(&"color_multiplier", multiplier)
		_material.set_shader_parameter(&"color_offset", offset)

	## Faces the camera, rolls about the view axis and scales to [member size_m] — a `Sprite3D`, which
	## is the camera's own basis and not a look-at (the same placement [BillboardSheet] makes).
	func place(camera: Camera3D) -> void:
		if not is_inside_tree():
			return
		var facing: Basis = Basis.IDENTITY
		if camera != null:
			facing = camera.global_basis
		if roll != 0.0:
			# The quad's normal is local +Z; a `Sprite3D.rotation` is a turn about that axis.
			facing = facing * Basis(Vector3.BACK, roll)
		global_transform = Transform3D(Basis(facing.x * size_m, facing.y * size_m, facing.z), world_point)


## The muzzle plane — the `AnimatedPlane` inner classes (`FlamethrowerGraphicEffect.as:410-443`,
## `FreezeGraphicEffect.as:386-418`): `SimplePlane(width, length, 0.5, 0)` — centred across, flush at
## the muzzle, growing forward — with its strip frames cycled at 25 fps and the whole thing rolled
## about the gun axis toward the camera by `SFXUtils.alignObjectPlaneToView`
## (`FlamethrowerGraphicEffect.as:135`, `FreezeGraphicEffect.as:154`). The alignment is [TrailQuad]'s
## and is written the same way here; the material is not TrailQuad's, because a frame rectangle and
## a `ColorTransform` with offsets both need a shader.
##
## FIX, not port (00_PORT_SPEC D-10, §6.7 step 5): `FlamethrowerGraphicEffect.as:134` calls
## `plane.update(dt, 25)` before `var dt` is assigned at `:142`; AS3 hoists the declaration, `dt` is
## `NaN`, `int(NaN)` is 0 and the shipped firebird plane never leaves frame 0. Here it animates —
## exactly as the freeze plane, whose `dt` is computed first (`FreezeGraphicEffect.as:145`), does.
class MuzzlePlane extends MeshInstance3D:
	## Below this squared length the gun and the direction to the camera are parallel and the roll
	## keeps its last solution — the same assumption [TrailQuad] and [MuzzleFlash] make.
	const PARALLEL_EPSILON: float = 0.000001

	## `currFrame` (AnimatedPlane), fractional.
	var frame: float = 0.0
	var _sheet: WeaponAssets.Sheet = null
	var _material: ShaderMaterial = null
	var _width_m: float = 1.0
	var _length_m: float = 1.0
	## The last roll solution, kept for the frame the camera looks straight down the barrel.
	var _face: Vector3 = Vector3.ZERO

	## `update(dt, fps)` (FlamethrowerGraphicEffect.as:433-442): advance, wrap to 0 past the last
	## frame, draw `int(currFrame)`.
	func advance(delta: float, fps: float) -> void:
		if _sheet == null or _sheet.frame_count <= 0:
			return
		frame += delta * fps
		if frame >= float(_sheet.frame_count):
			frame = 0.0
		apply_frame(int(frame))

	## Writes frame [param index]'s UV rectangle.
	func apply_frame(index: int) -> void:
		if _material == null or _sheet == null:
			return
		var rect: Rect2 = _sheet.frame_uv(clampi(index, 0, _sheet.frame_count - 1))
		_material.set_shader_parameter(&"frame_uv", Vector4(rect.position.x, rect.position.y, rect.size.x, rect.size.y))

	## `alignObjectPlaneToView(plane, globalMuzzlePosition, direction, camera.pos)`: local +Y down the
	## gun from [param anchor], local +Z rolled about it toward [param camera], width and length in
	## the scale — the frame TrailQuad._align builds (trail_quad.gd:277-307).
	func align(anchor: Vector3, gun: Vector3, camera: Camera3D) -> void:
		if not is_inside_tree():
			return
		var face: Vector3 = _face
		if camera != null:
			var to_camera: Vector3 = camera.global_position - anchor
			to_camera -= gun * to_camera.dot(gun)
			if to_camera.length_squared() > PARALLEL_EPSILON:
				face = to_camera.normalized()
		face -= gun * face.dot(gun)
		if face.length_squared() <= PARALLEL_EPSILON:
			face = gun.cross(Vector3.UP)
			if face.length_squared() <= PARALLEL_EPSILON:
				face = gun.cross(Vector3.RIGHT)
		face = face.normalized()
		_face = face
		var side: Vector3 = gun.cross(face).normalized()
		global_transform = Transform3D(Basis(side * _width_m, gun * _length_m, face), anchor)


# --- The two looks --------------------------------------------------------------------------------

## The art ships in the project, converted from the RSC tree by `tools/import_rsc_stream.gd` (PROVENANCE.txt beside it):
## the multiframe resources `static/original/<id>/1/image.tara`, colour and alpha combined. RSC cell sizes and frame
## counts are `data\resources\auth.json`'s MultiframeImage entries — its `numFrames` caps the grid, which is why
## firebird's 8 x 8 = 64 cells hold 51 frames.
const RSC_ART_DIR: String = "res://assets/rsc_stream/"
## firebird's `fireTexture` 731304: 1024 x 1024 of 128 x 128 cells, **51 frames** at 30 fps (auth.json).
const FIREBIRD_PARTICLE_FILE: String = "firebird_particle.png"
const FIREBIRD_PARTICLE_FRAME: Vector2i = Vector2i(128, 128)
const FIREBIRD_PARTICLE_FRAMES: int = 51
const FIREBIRD_PARTICLE_FPS: float = 30.0
## firebird's `muzzlePlaneTexture`: 810405 on M0 (and, by the server's own fallback — `BattleTank.kt:397`,
## `visual ?: modifications[0].visual` — M2 and M3) and 810406 on M1 alone. Both are 256 x 256 of 204 x 51 cells,
## 5 frames at 30 fps.
const FIREBIRD_PLANE_FILE: String = "firebird_plane_m0.png"
const FIREBIRD_PLANE_M1_FILE: String = "firebird_plane_m1.png"
const FIREBIRD_PLANE_FRAME: Vector2i = Vector2i(204, 51)
const FIREBIRD_PLANE_FRAMES: int = 5
const FIREBIRD_PLANE_FPS: float = 30.0
## `jugusa = 20` (`Bawaz.as:29`): the pool. `Sol.fezu = 2000` centimetres per second (`Sol.as:18`) = 20.00 m/s.
const FIREBIRD_MAX_PARTICLES: int = 20
const FIREBIRD_PARTICLE_SPEED_M_S: float = 20.0
## `init(…, Sol.lagycewun = 100, Sol.duronirut = 300, Sol.cukefep = 50, Sol.tesiwyjuv = 400, Sol.fubyredak = 90,
## Sol.cigefi = 40)` (`Vogigy.as:65`; `Sol.as:6-16`), in `Bawaz.init`'s parameter order: `_arg_9,10` are the plane's
## `resize(100, 300)` cm; `_arg_11,12` the start and end sprite side, 100 and 300 cm, so the sprite's side goes
## `100 + 2·(300 − 100)·d/range` centimetres — `START_SCALE = 100/400 = 0.5`, `END_SCALE = 300/400 = 0.75`, over a base of
## `Sol.tesiwyjuv = 400` cm = 4.00 m (`resolution = tesiwyjuv / frameWidth`, `Paderonuv.as:34`).
const FIREBIRD_PARTICLE_START_SCALE: float = 100.0 / 400.0
const FIREBIRD_PARTICLE_END_SCALE: float = 300.0 / 400.0
const FIREBIRD_PARTICLE_BASE_SIZE_M: float = 4.00
## `_arg_13 = Sol.fubyredak = 90` cm, `_arg_14 = Sol.cigefi = 40` cm (`Bawaz.as:109-110`; `difymyte` :254): a sprite starts
## `newylodip + random × zajacyzy` metres along its own ray — 0.90 to 1.30 m past the muzzle.
const FIREBIRD_PARTICLE_SPAWN_OFFSET_MIN_M: float = 0.90
const FIREBIRD_PARTICLE_SPAWN_OFFSET_M: float = 0.40
## `softAttenuation = 130` centimetres (`Zowyrazoq.as:28`) = 1.30 m — the same sprite class for both weapons.
const FIREBIRD_PARTICLE_SOFT_ATTENUATION_M: float = 1.30
## `Bawaz.as:202`: `rotation += 3 · dt · ±1`, on the shared code path — the flame turns too.
const FIREBIRD_PARTICLE_SPIN_RAD_S: float = 3.0
## `resize(Sol.lagycewun = 100, Sol.duronirut = 300)` centimetres, the plane's `(width, length)` (`Vogigy.as:65`;
## `Sol.as:8,10`) = 1.00 x 3.00 m.
const FIREBIRD_PLANE_WIDTH_M: float = 1.00
const FIREBIRD_PLANE_LENGTH_M: float = 3.00
## `new ColorTransform(1, 1, 1, 1, 100, 100, 40, 0)` on the plane (FlamethrowerGraphicEffect.as:104):
## multipliers 1, offsets red 100, green 100, blue 40, alpha 0.
const FIREBIRD_PLANE_MULTIPLIER: Vector4 = Vector4(1.0, 1.0, 1.0, 1.0)
const FIREBIRD_PLANE_OFFSET: Vector4 = Vector4(100.0, 100.0, 40.0, 0.0)
## The six-key gradient of `FlamethrowerSFXModel.colorTarnsforms` (FlamethrowerSFXModel.as:51), each
## `ColorTransformStruct(t, rMul, gMul, bMul, aMul, rOff, gOff, bOff, aOff)`
## (ColorTransformStruct.as:16-27), sampled at `t = distance / range` (FlamethrowerGraphicEffect.as:355)
## and lerped field by field between the two neighbouring keys (:385-395). 00_PORT_SPEC §4.3 is the
## same table.
const FIREBIRD_GRADIENT_T: PackedFloat64Array = [0.0, 0.05, 0.1, 0.65, 0.75, 1.0]
const FIREBIRD_GRADIENT_MULTIPLIER: Array[Vector4] = [
	Vector4(1.0, 1.0, 1.0, 1.0),
	Vector4(1.0, 1.0, 1.0, 1.0),
	Vector4(1.0, 1.0, 1.0, 1.0),
	Vector4(0.5, 0.3, 0.3, 1.0),
	Vector4(0.0, 0.0, 0.0, 1.0),
	Vector4(0.0, 0.0, 0.0, 0.0),
]
const FIREBIRD_GRADIENT_OFFSET: Array[Vector4] = [
	Vector4(100.0, 150.0, 100.0, 0.0),
	Vector4(50.0, 100.0, 60.0, 0.0),
	Vector4(100.0, 100.0, 40.0, 0.0),
	Vector4(50.0, 80.0, 50.0, 0.0),
	Vector4(50.0, 50.0, 50.0, 0.0),
	Vector4(20.0, 20.0, 20.0, 0.0),
]
## `shotSoundResource` 842049 (`sound.swf`, the MP3 entire — byte-identical to the `turret/frezee/freeze.mp3` the
## TankiVerse port used), `Sound3D.create(…, Gozipijoh.qojer = 1)` (`Foc.as:88`; `Gozipijoh.as:20`).
const FIREBIRD_SOUND_FILE: String = "firebird.mp3"
const FIREBIRD_SOUND_VOLUME: float = 1.0

## freeze's `particleTextureResource` 44573: 512 x 512 of 128 x 128 cells, **13 frames** at 30 fps (auth.json).
const FREEZE_PARTICLE_FILE: String = "freeze_particle.png"
const FREEZE_PARTICLE_FRAME: Vector2i = Vector2i(128, 128)
const FREEZE_PARTICLE_FRAMES: int = 13
const FREEZE_PARTICLE_FPS: float = 30.0
## freeze's `planeTextureResource` 689821: 1024 x 512 of 256 x 150 cells, **11 frames** at 30 fps (auth.json).
const FREEZE_PLANE_FILE: String = "freeze_plane.png"
const FREEZE_PLANE_FRAME: Vector2i = Vector2i(256, 150)
const FREEZE_PLANE_FRAMES: int = 11
const FREEZE_PLANE_FPS: float = 30.0
## `jugusa = 20` (`Bawaz.as:29`). `init(…, Gozipijoh.fezu = 2000, …)` (`Foc.as:82`; `Gozipijoh.as:18`) — RSC hard-codes
## the frost's speed too, 20.00 m/s.
const FREEZE_MAX_PARTICLES: int = 20
const FREEZE_PARTICLE_SPEED_M_S: float = 20.0
## `init(…, Gozipijoh.lagycewun = 210, Gozipijoh.duronirut = 350, Gozipijoh.cukefep = 75, Gozipijoh.tesiwyjuv = 450,
## Gozipijoh.zihyhi = 90, Gozipijoh.darigotuk = 40)` (`Foc.as:82`; `Gozipijoh.as:6-16`), in `Bawaz.init`'s order:
## `_arg_9,10` the plane's `resize(210, 350)` cm; `_arg_11,12` the sprite's start and end side, 210 and 350 cm, so
## `START_SCALE = 210/450`, `END_SCALE = 350/450` over a base of `tesiwyjuv = 450` cm = 4.50 m
## (`resolution = tesiwyjuv / frameWidth`, `Gek.as:51`).
const FREEZE_PARTICLE_START_SCALE: float = 210.0 / 450.0
const FREEZE_PARTICLE_END_SCALE: float = 350.0 / 450.0
const FREEZE_PARTICLE_BASE_SIZE_M: float = 4.50
## `_arg_13 = Gozipijoh.zihyhi = 90` cm, `_arg_14 = Gozipijoh.darigotuk = 40` cm (`Bawaz.as:109-110`; `difymyte` :254):
## a frost sprite starts 0.90 to 1.30 m along its own ray.
const FREEZE_PARTICLE_SPAWN_OFFSET_MIN_M: float = 0.90
const FREEZE_PARTICLE_SPAWN_OFFSET_M: float = 0.40
## `softAttenuation = 130` centimetres (`Zowyrazoq.as:28`), the shared sprite class: 1.30 m for the frost as well.
const FREEZE_PARTICLE_SOFT_ATTENUATION_M: float = 1.30
## `Bawaz.as:202`: `rotation += 3 · dt · ±1`.
const FREEZE_PARTICLE_SPIN_RAD_S: float = 3.0
## `resize(Gozipijoh.lagycewun = 210, Gozipijoh.duronirut = 350)` centimetres, the plane's `(width, length)`
## (`Foc.as:82`; `Gozipijoh.as:8,6`) = 2.10 x 3.50 m.
const FREEZE_PLANE_WIDTH_M: float = 2.10
const FREEZE_PLANE_LENGTH_M: float = 3.50
## `shotSoundResource` 842049 (the same MP3 as the port's `turret/frezee/freeze.mp3`), volume `Gozipijoh.qojer = 1`
## (`Gozipijoh.as:20`).
const FREEZE_SOUND_FILE: String = "freeze.mp3"
const FREEZE_SOUND_VOLUME: float = 1.0
## OWNER-DIRECTED smoothing of the stream sounds (2026-10-07, docs/WEAPONS_SPEC.md §2.8.3; the reference starts, loops and cuts them as they
## are). The files open with silence — measured at the mixer, 27 ms for firebird's and 134 ms for freeze's, so the sound came 41 and 146 ms
## after the press and the loop dropped out for 48 and 189 ms at every wrap — so the loop starts this far in, both on the press and at
## every wrap (the lead-in is skipped, not trimmed from the file). Values just under the measured silences, so no audible sound is
## skipped. Measured after: first sound 25 and 24 ms after the press, wrap gaps 23 and 59 ms — what is left is the silence at the END
## of each file (21 and 55 ms), which an MP3 loop cannot skip (Godot gives it a start offset and no end point); only a re-cut file would.
const FIREBIRD_SOUND_SEEK_MS: float = 25.0
const FREEZE_SOUND_SEEK_MS: float = 130.0
## The loop fades in over this long on the press and out over this long on the release, instead of starting at full volume and being
## cut at whatever phase the wave is in (a hard cut measured 0.2-2 ms long, a step as large as the loop's own biggest). ASSUMPTIONS.
const SOUND_FADE_IN_S: float = 0.06
const SOUND_FADE_OUT_S: float = 0.15

## How far past the muzzle's own plane the barrel-buried test looks: the firebird's farthest spawn start (1.30 m), so a
## muzzle the flame would start inside is treated as buried.
const SPAWN_OFFSET_MAX_M: float = 1.30
## The second light's reach: `CollisionObject3DPositionProvider.init(turret, muzzle, detector, 1500)`
## (FlamethrowerSFXModel.as:107, FreezeSFXModel.as:126) — 15.00 m — placed at `coeff = 0.5` of the
## distance to the first wall, or of the reach when there is none (CollisionObject3DPositionProvider.as:196,
## :208-211).
const STREAM_LIGHT_REACH_M: float = 15.0
const STREAM_LIGHT_COEFF: float = 0.5
## `MIN_DISTANCE = 20` centimetres and `SMOOTH = 0.2` (CollisionObject3DPositionProvider.as:166-167):
## the light snaps when its target moved 0.20 m or less, and otherwise closes a fifth of the gap per
## frame (:213-221).
const STREAM_LIGHT_SNAP_M: float = 0.20
const STREAM_LIGHT_SMOOTH: float = 0.2
## What the plane's hide test and every particle's death test hit: static geometry only —
## `CollisionGroup.STATIC` in `intersectRayWithStatic` (FlamethrowerGraphicEffect.as:127, :150,
## :242; FreezeGraphicEffect.as:146, :168), which in this project is the map's layer 1
## (docs/WEAPONS_SPEC.md §2.7). Tanks are never in this mask: a particle flies through a tank.
const STATIC_COLLISION_MASK: int = PlayerTank.RAY_COLLISION_MASK
## How often the flat sprites fly and their static rays are cast while the 3D HD look is
## drawn instead of them ([method _draws_sprites] false): no camera shows the sprites then, and a particle that
## dies a step early at a wall changes nothing anyone sees. Each stream cast about 22 rays and moved 20 undrawn
## sprites a frame; with 32 streams open that was a large part of the frame's script time at a few hundred frames
## a second. A frame slower than this does it all every frame, exactly as before, and so does a stream whose
## sprites are drawn.
const HIDDEN_SPRITE_STEP_S: float = 1.0 / 60.0

## The sprite and plane shader body, under [constant EffectMaterial.SHADER_HEADER]: [BillboardSheet]'s frame
## rectangle and proximity fade (billboard_sheet.gd:54-74) plus `flash.geom.ColorTransform` —
## `channel × multiplier + offset`, offsets on the 0..255 scale, clamped, alpha included (00_PORT_SPEC §4.3
## "Shader form") — applied to the RAW texel, the display value, which is where the reference applied it
## (TextureMaterialFragmentShader.as:32-36): on linear values firebird's (50, 50, 50) smoke offset came out near
## 124. The particle's `alpha = colorTransform.alphaMultiplier` (FlamethrowerGraphicEffect.as:383) is the alpha
## multiplier applied once; whether Alternativa's own colorTransform also touched the sprite's alpha
## is inside the closed engine (G-2) and it is applied ONCE here — an **assumption**.
const SHADER_BODY: String = """
uniform sampler2D sheet_texture : filter_linear, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// x, y = the frame's top-left corner in UV; z, w = its width and height in UV.
uniform vec4 frame_uv = vec4(0.0, 0.0, 1.0, 1.0);
// flash.geom.ColorTransform: channel = channel * multiplier + offset / 255, RGBA.
uniform vec4 color_multiplier = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 color_offset = vec4(0.0, 0.0, 0.0, 0.0);
// Metres of proximity fade; 0 switches the fade off (the player's soft-particles setting).
uniform float fade_distance = 0.0;

void fragment() {
	vec4 texel = texture(sheet_texture, frame_uv.xy + UV * frame_uv.zw);
	vec3 display_rgb = clamp(texel.rgb * color_multiplier.rgb + color_offset.rgb / 255.0, 0.0, 1.0);
	float texel_alpha = clamp(texel.a * color_multiplier.a + color_offset.a / 255.0, 0.0, 1.0);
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

## The one compiled shader, shared by every sprite and plane; the blend is the material's (the look's).
static var _shader_cache: Shader = null
## The shared unit sprite quad, built on first use (a constructor call is not a constant expression).
static var _unit_quad: QuadMesh = null
## The two shared unit plane meshes: [0] U across / V along (firebird), [1] U along / V across (freeze).
static var _plane_meshes: Array[ArrayMesh] = [null, null]
## The one ray query every [method _intersect] refills (the pattern of ConeTargetSystem._query: a query object per ray
## was about 23 allocations per open stream per frame — the plane, the new particle, each of up to 20 in flight
## and the stream light). Casts are synchronous and main-thread, so one object is never used twice at once.
static var _ray_query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()

## The look this stream draws with.
var _look: Look = null
## The turret the plane and the muzzle light are welded to, and whose frame every ray starts from.
var _turret: Node3D = null
## The shooter, for its velocity (`shooterData.tank.state.velocity`) and its space state.
var _tank: PlayerTank = null
## The muzzle marker in turret-local metres.
var _muzzle_local: Vector3 = Vector3.ZERO
## `localMuzzlePosition.y` — the barrel length, metres.
var _barrel_length_m: float = 0.0
## `range`, metres: how far a particle flies and the denominator of the gradient's `t`.
var _reach_m: float = 0.0
## `coneHalfAngleTan = tan(0.5 × coneAngle)` (FlamethrowerGraphicEffect.as:84, FreezeGraphicEffect.as:76).
var _cone_half_angle_tan: float = 0.0
## `scalePerDistance = 2 × (END_SCALE − START_SCALE) / range` (:83, :82), per metre.
var _scale_per_metre: float = 0.0
## `emissionDelta = (1000 × range) / (maxParticles × particleSpeed)` (:93, :84), milliseconds — an
## `int` field on the firebird effect (:60), so 58.735 ms becomes 58; the freeze `Number` is 50 exactly.
var _emission_period_ms: int = 0
## `nextEmissionTime` (:61, :58), on the ticks clock.
var _next_emission_ms: int = 0
## `dead` (:59, :61): emission stopped, waiting for the last particle.
var _closing: bool = false
## The particles in flight, at most [member Look.max_particles].
var _particles: Array[Particle] = []
## Reuse the internal sprites and their material RIDs for this activation. Active + idle never
## exceeds the look's existing max_particles; hidden idle children die with the effect. Public
## projectile/effect handles retain their normal lifetime, so old callers cannot touch a new shot.
var _idle_particles: Array[Particle] = []
## The muzzle plane, under the turret; null when its sheet did not load.
var _plane: MuzzlePlane = null
## The two lights; either may be null when the turret has no light data.
var _muzzle_light: StreamLight = null
var _stream_light: StreamLight = null
## `currentDistance` of the stream light's position provider (CollisionObject3DPositionProvider.as:174).
var _stream_light_distance_m: float = 0.0
## The loop's voice; null when the sound did not load.
var _voice: WeaponAudio.Voice = null
## The loop's fade, 0..1: written to the voice's runtime volume every frame ([method _advance_sound]).
var _sound_gain: float = 0.0
## The 3D HD look that is drawn instead of the flat sprites and plane (stream_hd.gd); null for a look without one.
var _hd: StreamHd = null
## The time since the undrawn sprites' static rays were last cast ([constant HIDDEN_SPRITE_STEP_S]).
var _hidden_sprite_delta: float = 0.0
## True in a frame that casts them: the frame that also moves the undrawn sprites' nodes to where they are.
var _places_hidden_sprites: bool = true
## The sprites' clock: the frame time this stream has lived, seconds.
var _sprite_clock_s: float = 0.0


## Firebird's look for modification [param modification]. Every number is cited on its constant above.
static func firebird_look(modification: int) -> Look:
	var look: Look = Look.new()
	look.particle_sheet = WeaponAssets.sheet_of(rsc_texture(FIREBIRD_PARTICLE_FILE),
		FIREBIRD_PARTICLE_FRAME.x, FIREBIRD_PARTICLE_FRAME.y, FIREBIRD_PARTICLE_FPS, FIREBIRD_PARTICLE_FRAMES)
	# `muzzlePlaneTexture`: M1 has its own 810406; the server's `visual ?: modifications[0].visual` gives M2 and M3 M0's
	# (`BattleTank.kt:397`).
	var plane_file: String = FIREBIRD_PLANE_M1_FILE if modification == 1 else FIREBIRD_PLANE_FILE
	look.plane_sheet = WeaponAssets.sheet_of(rsc_texture(plane_file),
		FIREBIRD_PLANE_FRAME.x, FIREBIRD_PLANE_FRAME.y, FIREBIRD_PLANE_FPS, FIREBIRD_PLANE_FRAMES)
	look.particle_speed_m_s = FIREBIRD_PARTICLE_SPEED_M_S
	look.max_particles = FIREBIRD_MAX_PARTICLES
	look.particle_base_size_m = FIREBIRD_PARTICLE_BASE_SIZE_M
	look.particle_start_scale = FIREBIRD_PARTICLE_START_SCALE
	look.particle_end_scale = FIREBIRD_PARTICLE_END_SCALE
	look.particle_spin_rad_s = FIREBIRD_PARTICLE_SPIN_RAD_S
	# `particle.currFrame = Math.random() * numFrames` (`Bawaz.difymyte` → `Zowyrazoq.tepe`, :262 of `Bawaz.as`) is
	# drawn here: `Zowyrazoq` is an `AnimatedSprite3D` and `kiba(int(tepe))` picks that frame (`AnimatedSprite3D.as:53`).
	# RSC only does it for freeze (its `Gozipijoh`-driven path); `difymyte` is shared, so check the source before
	# changing this — the port's earlier reading said firebird always drew frame 0.
	look.particle_random_start_frame = true
	look.particle_soft_attenuation_m = FIREBIRD_PARTICLE_SOFT_ATTENUATION_M
	look.particle_spawn_offset_min_m = FIREBIRD_PARTICLE_SPAWN_OFFSET_MIN_M
	look.particle_spawn_offset_m = FIREBIRD_PARTICLE_SPAWN_OFFSET_M
	look.plane_width_m = FIREBIRD_PLANE_WIDTH_M
	look.plane_length_m = FIREBIRD_PLANE_LENGTH_M
	look.plane_fps = FIREBIRD_PLANE_FPS
	look.plane_uv_along_length = false
	look.plane_multiplier = FIREBIRD_PLANE_MULTIPLIER
	look.plane_offset = FIREBIRD_PLANE_OFFSET
	look.gradient_t = FIREBIRD_GRADIENT_T
	look.gradient_multiplier = FIREBIRD_GRADIENT_MULTIPLIER
	look.gradient_offset = FIREBIRD_GRADIENT_OFFSET
	# `Bawaz` sets no blend on its sprites or its plane, and the PNGs carry a real alpha channel: "normal".
	look.additive = false
	look.hd_kind = StreamHd.KIND_NONE
	_apply_rsc_profile(look, "firebird", modification, FIREBIRD_SOUND_FILE)
	look.loop_seek_ms = FIREBIRD_SOUND_SEEK_MS
	look.sound_volume = FIREBIRD_SOUND_VOLUME
	return look



## Freeze's look for modification [param modification]. No colour transform anywhere: the gradient
## is only ever filled by `FreezeSFXModel.objectLoaded` (FreezeSFXModel.as:156-172), which nothing in
## the shipped client calls, so `colorTransformPoints` stays null, `updateColorTransofrm` returns at
## once (FreezeGraphicEffect.as:327-330) and the plane gets `colorTransform = null` (:109-112). The ice
## look is the textures and the cyan light, and nothing is invented here (00_PORT_SPEC §6.8 step 6).
static func freeze_look(modification: int) -> Look:
	var look: Look = Look.new()
	look.particle_sheet = WeaponAssets.sheet_of(rsc_texture(FREEZE_PARTICLE_FILE),
		FREEZE_PARTICLE_FRAME.x, FREEZE_PARTICLE_FRAME.y, FREEZE_PARTICLE_FPS, FREEZE_PARTICLE_FRAMES)
	look.plane_sheet = WeaponAssets.sheet_of(rsc_texture(FREEZE_PLANE_FILE),
		FREEZE_PLANE_FRAME.x, FREEZE_PLANE_FRAME.y, FREEZE_PLANE_FPS, FREEZE_PLANE_FRAMES)
	look.particle_speed_m_s = FREEZE_PARTICLE_SPEED_M_S
	look.max_particles = FREEZE_MAX_PARTICLES
	look.particle_base_size_m = FREEZE_PARTICLE_BASE_SIZE_M
	look.particle_start_scale = FREEZE_PARTICLE_START_SCALE
	look.particle_end_scale = FREEZE_PARTICLE_END_SCALE
	look.particle_spin_rad_s = FREEZE_PARTICLE_SPIN_RAD_S
	# `particle.currFrame = Math.random() * numParticleFrames` (FreezeGraphicEffect.as:243) IS the
	# frame drawn here: the freeze effect picks `particleMaterials[int(particle.currFrame)]` itself (:180).
	look.particle_random_start_frame = true
	look.particle_soft_attenuation_m = FREEZE_PARTICLE_SOFT_ATTENUATION_M
	look.particle_spawn_offset_min_m = FREEZE_PARTICLE_SPAWN_OFFSET_MIN_M
	look.particle_spawn_offset_m = FREEZE_PARTICLE_SPAWN_OFFSET_M
	look.plane_width_m = FREEZE_PLANE_WIDTH_M
	look.plane_length_m = FREEZE_PLANE_LENGTH_M
	look.plane_fps = FREEZE_PLANE_FPS
	# `setUVs(0,0, 0,1, 1,1, 1,0)` and NO `setUVsSideways()` (FreezeGraphicEffect.as:393-397): U runs
	# along the plane's length, V across it.
	look.plane_uv_along_length = true
	look.plane_multiplier = Vector4.ONE
	look.plane_offset = Vector4.ZERO
	# blendMode "normal": FreezeGraphicEffect sets none (docs/WEAPONS_SPEC.md §4.3; A-6 resolved) — the ice keeps
	# its blue instead of washing to white.
	look.additive = false
	look.hd_kind = StreamHd.KIND_NONE
	_apply_rsc_profile(look, "freeze", modification, FREEZE_SOUND_FILE)
	look.loop_seek_ms = FREEZE_SOUND_SEEK_MS
	look.sound_volume = FREEZE_SOUND_VOLUME
	return look


static func rsc_texture(file_name: String) -> Texture2D:
	var path: String = RSC_ART_DIR + file_name
	if not ResourceLoader.exists(path):
		push_error("StreamEffects: missing RSC atlas " + path)
		return null
	return load(path) as Texture2D


## Complete the RSC visual profile independently of the combat balance row.
static func _apply_rsc_profile(look: Look, weapon: String, modification: int, sound_file: String) -> void:
	var profile: Dictionary = RscData.PROFILES[weapon][clampi(modification, 0, 3)]
	look.particle_speed_m_s = float(profile["particle_speed_m_s"])
	look.plane_uv_along_length = true
	look.gradient_t = PackedFloat64Array()
	look.gradient_multiplier = []
	look.gradient_offset = []
	for point: Dictionary in profile["gradient"]:
		look.gradient_t.append(float(point["t"]))
		look.gradient_multiplier.append(Vector4(point["redMultiplier"], point["greenMultiplier"],
			point["blueMultiplier"], point["alphaMultiplier"]))
		look.gradient_offset.append(Vector4(point["redOffset"], point["greenOffset"],
			point["blueOffset"], point["alphaOffset"]))
	look.start_light = _rsc_light(profile["lighting"]["start"])
	look.loop_light = _rsc_light(profile["lighting"]["loop"])
	var path: String = RSC_ART_DIR + sound_file
	look.loop_sound = _looped(load(path) as AudioStream) if ResourceLoader.exists(path) else null


static func _rsc_light(animation: Dictionary) -> Dictionary:
	var result: Dictionary = animation.duplicate(true)
	for frame: Dictionary in result["keyframes"]:
		var rgb: int = int(frame["color"])
		frame["color"] = Color8((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255)
	return result


## Opens the stream under [param parent] (the [WeaponField]) for [param turret] on [param tank]:
## the plane appears on the turret, the two lights start their 200 ms rise, the loop starts and the
## first particle leaves on the next frame. [param reach_m] is the `.cfg` range in metres and
## [param half_cone_angle] the halved cone angle, radians. Null when nothing can be built.
static func open(parent: Node3D, turret: Node3D, tank: PlayerTank, muzzle_local: Vector3,
		reach_m: float, half_cone_angle: float, look: Look) -> StreamEffects:
	if parent == null or turret == null or tank == null or look == null or reach_m <= 0.0:
		return null
	var effects: StreamEffects = StreamEffects.new()
	effects.name = "StreamEffects"
	effects._look = look
	effects._turret = turret
	effects._tank = tank
	effects._muzzle_local = muzzle_local
	effects._barrel_length_m = absf(muzzle_local.z)
	effects._reach_m = reach_m
	effects._cone_half_angle_tan = tan(half_cone_angle)
	effects._scale_per_metre = 2.0 * (look.particle_end_scale - look.particle_start_scale) / reach_m
	var particles_per_second: float = float(maxi(look.max_particles, 1)) * maxf(look.particle_speed_m_s, 0.001)
	effects._emission_period_ms = maxi(int(1000.0 * reach_m / particles_per_second), 1)
	# `this.time = this.tavec = getTimer()` (`Bawaz.as:115`): the first particle is due at once.
	effects._next_emission_ms = Time.get_ticks_msec()
	# Driven per rendered frame, so it must not also be interpolated between physics ticks.
	effects.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	parent.add_child(effects)
	# RSC's flat sprites and plane are what a game stream draws (owner request of 2026-10-21). The 3D HD layer is not
	# built: its code stays for `perf_battle.gd --stream-hd` and `stream_hd_bench.gd`, which build it themselves.
	effects._build_plane()
	effects._start_lights(parent)
	effects._start_sound(parent)
	return effects


## `kill()`: the plane and the loop stop now, the lights begin their 250 ms fade, no particle is
## born again, and the node frees itself when the last one in flight has died.
func close() -> void:
	if _closing:
		return
	_closing = true
	if _plane != null and is_instance_valid(_plane):
		_plane.queue_free()
	_plane = null
	# The loop is not cut here: [method _advance_sound] fades it out over SOUND_FADE_OUT_S and then stops it.
	if _muzzle_light != null and is_instance_valid(_muzzle_light):
		_muzzle_light.stop()
	if _stream_light != null and is_instance_valid(_stream_light):
		_stream_light.stop()
	if _hd != null and is_instance_valid(_hd):
		_hd.finish()
	if _particles.is_empty() and _hd == null and _voice == null:
		queue_free()


## True once [method close] was called.
func is_closing() -> bool:
	return _closing


## How many sprites are in flight right now.
func particle_count() -> int:
	return _particles.size()


## True while the muzzle plane is drawn — false while the barrel is buried in a wall.
func plane_visible() -> bool:
	return _plane != null and is_instance_valid(_plane) and _plane.visible


## How long the last particle can outlive [method close], milliseconds: `range / particleSpeed`,
## since a particle born at the muzzle dies at `distance > range` (FlamethrowerGraphicEffect.as:150).
func drain_time_ms() -> int:
	if _look == null or _look.particle_speed_m_s <= 0.0:
		return 0
	return int(ceilf(1000.0 * _reach_m / _look.particle_speed_m_s))


## `FlamethrowerGraphicEffect.play` / `FreezeGraphicEffect.play` (:119-176, :137-200), in their order:
## the gun frame, the plane, one emission at most, then every particle.
func _process(delta: float) -> void:
	if _tank == null or not is_instance_valid(_tank) or not is_instance_valid(_turret) \
			or not _turret.is_inside_tree() or not _tank.is_inside_tree():
		_drop_everything()
		return
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	# The pose the turret is DRAWN at: what a particle is born from and what the stream light, the sound and the HD
	# look are placed from (see _simulate_sprites).
	var drawn: Transform3D = _tank.get_turret_transform_interpolated()
	var drawn_gun: Vector3 = -drawn.basis.z.normalized()
	var drawn_origin: Vector3 = drawn * _muzzle_local - drawn_gun * _barrel_length_m
	# The static rays (the plane's hide test, every particle's wall test): every frame while a
	# camera draws the sprites, on their own clock while the HD look is drawn instead (HIDDEN_SPRITE_STEP_S). The
	# sprites and the plane are still moved and placed every frame: stream_checks measures where they stand.
	var tests_static: bool = true
	var wall_span_s: float = delta
	if not _draws_sprites():
		_hidden_sprite_delta += delta
		tests_static = _hidden_sprite_delta >= HIDDEN_SPRITE_STEP_S
		if tests_static:
			_hidden_sprite_delta = 0.0
			# The next test is a whole step away: look that far ahead, so an undrawn particle dies in front of the
			# wall and not inside it.
			wall_span_s = maxf(delta, HIDDEN_SPRITE_STEP_S)
	_places_hidden_sprites = tests_static
	_simulate_sprites(delta, tests_static, wall_span_s, space, camera, drawn, drawn_gun, drawn_origin)

	_place_stream_light(space, drawn_origin, drawn_gun)
	_anchor_voice(drawn.origin)
	_advance_sound(delta)
	_update_hd(space)
	if _closing and _particles.is_empty() and _voice == null \
			and (_hd == null or not is_instance_valid(_hd) or _hd.is_drained()):
		queue_free()


## One frame of the flat sprites and the muzzle plane: the plane, one emission at most, then every particle.
## [param tests_static] false skips the static rays for this
## frame (see _process); a wall test looks [param wall_span_s] seconds of flight ahead.
func _simulate_sprites(delta: float, tests_static: bool, wall_span_s: float, space: PhysicsDirectSpaceState3D,
		camera: Camera3D, drawn: Transform3D, drawn_gun: Vector3, drawn_origin: Vector3) -> void:
	# `calculateParameters()` (:177-191): the turret's forward is the gun, the muzzle is the marker in
	# world space and the barrel origin is the muzzle pulled back by the barrel length.
	var turret_transform: Transform3D = _turret.global_transform
	var gun: Vector3 = -turret_transform.basis.z.normalized()
	var muzzle_world: Vector3 = turret_transform * _muzzle_local
	var origin: Vector3 = muzzle_world - gun * _barrel_length_m

	# :127-136 — the plane is hidden while a static ray of `barrelLength + PLANE_WIDTH` from the barrel
	# origin meets the map; otherwise it animates and is rolled toward the camera.
	if _plane != null and is_instance_valid(_plane):
		if tests_static:
			_plane.visible = not _static_hit(space, origin, gun, _barrel_length_m + _look.plane_width_m)
		if _plane.visible:
			# The plane is the original's own art and is drawn with the HD layer too: its flipbook and its roll toward the camera.
			_plane.advance(delta, _look.plane_fps)
			_plane.align(muzzle_world, gun, camera)

	# :137-141 — at most one new particle per frame, on the emission clock. A particle is born from the
	# pose the turret is DRAWN at: it lives under this node on the field, with interpolation off, so a
	# spawn read off the physics pose stood up to one tick of travel off the drawn barrel (0.062 m at
	# 8 m/s, measured; inside the nozzle in reverse). The original reads the drawn turret skin
	# (FlamethrowerGraphicEffect.as:244-247; the skin is `interpolatePhysicsState(t)`, Tank.as:1072-1093).
	# The plane above is a turret child, so it keeps the physics pose the engine draws it from.
	# The stream light and the sound are placed from the same drawn pose (_process): off the physics pose they stood a tick behind.
	var now_ms: int = Time.get_ticks_msec()
	var born: Particle = null
	if not _closing and _particles.size() < _look.max_particles and now_ms >= _next_emission_ms:
		_next_emission_ms += _emission_period_ms
		born = _try_add_particle(space, drawn_origin, drawn_gun, drawn.basis.x.normalized(), camera)

	# :143-173 — every particle: die at the end of the range or at a wall it would enter this frame,
	# otherwise fly, grow and recolour. Undrawn sprites (the HD look is drawn instead) fly on the static rays'
	# clock, each by the time since it last flew; between two of those frames only a sprite born this frame
	# flies, by this frame, which is what weapon_check measures on it.
	var drawn_sprites: bool = _draws_sprites()
	_sprite_clock_s += delta
	if drawn_sprites or tests_static:
		var index: int = 0
		while index < _particles.size():
			var particle: Particle = _particles[index]
			if particle.distance_m > _reach_m 					or (tests_static and _static_hit_segment(space, particle.world_point, particle.velocity * wall_span_s)):
				_remove_particle(index)
				continue
			_advance_particle(particle, delta if drawn_sprites or particle == born else _sprite_clock_s - particle.flown_at_s, camera)
			particle.flown_at_s = _sprite_clock_s
			index += 1
	elif born != null:
		_advance_particle(born, delta, camera)
		born.flown_at_s = _sprite_clock_s


# --- Particles ----------------------------------------------------------------------------------


## `tryToAddParticle()` (FlamethrowerGraphicEffect.as:218-253) / `addParticle()` (FreezeGraphicEffect.as:234-263):
## a random 0..0.50 m offset along the barrel, no particle at all when a static ray of
## `barrelLength + offset` from the barrel origin meets the map (:242; freeze reads the plane's own
## ray for the same test, :237-240), then the cone direction and the spawn point.
func _try_add_particle(space: PhysicsDirectSpaceState3D, origin: Vector3, gun: Vector3,
		elevation_axis: Vector3, camera: Camera3D) -> Particle:
	if _look.particle_sheet == null:
		return null
	var offset_m: float = _look.particle_spawn_offset_min_m + randf() * _look.particle_spawn_offset_m
	if _static_hit(space, origin, gun, _barrel_length_m + offset_m):
		return null
	# :244-247 / :257-259 — born at the muzzle, lifted on the WORLD up axis.
	var spawn: Vector3 = origin + gun * _barrel_length_m
	# `addParticle` (:265-289 / :241-262): a random roll of the elevation axis about the gun, then
	# `dir = normalize(gun × range + axis × (range × tan(half) × random))` — uniform in radius across
	# the cone, not in area.
	var roll_angle: float = TAU * randf()
	var axis: Vector3 = elevation_axis.rotated(gun, roll_angle)
	var sideways_m: float = _reach_m * _cone_half_angle_tan * randf()
	var direction: Vector3 = (gun * _reach_m + axis * sideways_m).normalized()
	var particle: Particle = _make_particle()
	if particle == null:
		return null
	# :278-282 / :252-255 — the stream inherits the shooter's own motion.
	particle.velocity = direction * _look.particle_speed_m_s + _tank.linear_velocity
	particle.distance_m = offset_m
	particle.world_point = spawn + direction * offset_m
	particle.frame = randf() * float(_look.particle_sheet.frame_count) if _look.particle_random_start_frame else 0.0
	# `particle.rotation = Math.random() * Math.PI * 2` (FreezeGraphicEffect.as:242); firebird's sprite
	# never turns.
	particle.roll = TAU * randf() if _look.particle_spin_rad_s != 0.0 else 0.0
	particle.size_m = _look.particle_start_scale * _look.particle_base_size_m
	particle.newborn = true
	particle.apply_frame(int(particle.frame))
	_apply_gradient(particle)
	if particle.get_parent() == null:
		add_child(particle)
	particle.place(camera)
	particle.show()
	_particles.append(particle)
	return particle


## One frame of one particle (:156-170 / :174-194): move, count the distance, step the flipbook, turn,
## grow toward `END_SCALE` half way down the range, recolour.
func _advance_particle(particle: Particle, delta: float, camera: Camera3D) -> void:
	particle.world_point += particle.velocity * delta
	particle.distance_m += _look.particle_speed_m_s * delta
	if not _draws_sprites():
		# No camera draws the sprite, so the two shader writes it would cost every frame — the flipbook frame and the tint — are
		# skipped (born with them, not updated). Its turn and size stay, and so does where it is: the node itself is moved
		# there in the frame it is born (weapon_check measures a sprite on that frame) and then on the static rays' clock.
		if _look.particle_spin_rad_s != 0.0:
			particle.roll += _look.particle_spin_rad_s * delta
		particle.size_m = minf(_look.particle_start_scale + _scale_per_metre * particle.distance_m,
			_look.particle_end_scale) * _look.particle_base_size_m
		if particle.newborn or _places_hidden_sprites:
			particle.place(camera)
		particle.newborn = false
		return
	particle.newborn = false
	var frame_count: int = _look.particle_sheet.frame_count if _look.particle_sheet != null else 1
	if _look.particle_random_start_frame:
		# FreezeGraphicEffect.as:180-185 — draw `int(currFrame)` first, then advance and wrap to 0.
		particle.apply_frame(int(particle.frame))
		particle.frame += _look.particle_sheet.fps * delta if _look.particle_sheet != null else 0.0
		if particle.frame >= float(frame_count):
			particle.frame = 0.0
	else:
		# AnimatedSprite3D.update (AnimatedSprite3D.as:68-83) — advance, wrap with `%=`, then draw.
		particle.frame += _look.particle_sheet.fps * delta if _look.particle_sheet != null else 0.0
		if particle.frame >= float(frame_count):
			particle.frame = fmod(particle.frame, float(frame_count))
		particle.apply_frame(int(particle.frame))
	if _look.particle_spin_rad_s != 0.0:
		particle.roll += _look.particle_spin_rad_s * delta
	var particle_scale: float = minf(_look.particle_start_scale + _scale_per_metre * particle.distance_m,
		_look.particle_end_scale)
	particle.size_m = particle_scale * _look.particle_base_size_m
	_apply_gradient(particle)
	particle.place(camera)


## `updateColorTransofrm(range, points)` (FlamethrowerGraphicEffect.as:346-384): `t = distance / range`,
## the first key at or below 0, the last at or above 1, and a field-by-field lerp between the two
## neighbouring keys in between. Nothing for a look without a gradient (freeze).
func _apply_gradient(particle: Particle) -> void:
	var count: int = _look.gradient_t.size()
	if count == 0 or _look.gradient_multiplier.size() != count or _look.gradient_offset.size() != count:
		return
	var t: float = particle.distance_m / _reach_m
	if t <= 0.0:
		particle.apply_color(_look.gradient_multiplier[0], _look.gradient_offset[0])
		return
	if t >= 1.0:
		particle.apply_color(_look.gradient_multiplier[count - 1], _look.gradient_offset[count - 1])
		return
	var upper: int = 1
	while upper < count - 1 and _look.gradient_t[upper] < t:
		upper += 1
	var lower: int = upper - 1
	var span: float = _look.gradient_t[upper] - _look.gradient_t[lower]
	var share: float = (t - _look.gradient_t[lower]) / span if span > 0.0 else 0.0
	particle.apply_color(_look.gradient_multiplier[lower].lerp(_look.gradient_multiplier[upper], share),
		_look.gradient_offset[lower].lerp(_look.gradient_offset[upper], share))


## `removeParticle(index)` (:290-298 / :264-272): the last particle takes the freed slot.
func _remove_particle(index: int) -> void:
	var particle: Particle = _particles[index]
	var last: int = _particles.size() - 1
	_particles[index] = _particles[last]
	_particles.remove_at(last)
	if is_instance_valid(particle):
		particle.hide()
		_idle_particles.append(particle)


## Places the 3D HD look at the muzzle as the turret is DRAWN (the pose the sprites are born from, [method _process]) and tells
## it whether the barrel is buried in a wall — the plane's own test, with the first sprite's offset on top: no puff leaves a
## barrel that is inside the map. Nothing once the stream is closing: the puffs in flight finish their lives where they are.
func _update_hd(space: PhysicsDirectSpaceState3D) -> void:
	if _hd == null or not is_instance_valid(_hd) or _closing:
		return
	var started_usec: int = Time.get_ticks_usec()
	var drawn: Transform3D = _tank.get_turret_transform_interpolated()
	var drawn_gun: Vector3 = -drawn.basis.z.normalized()
	var drawn_muzzle: Vector3 = drawn * _muzzle_local
	var buried: bool = _static_hit(space, drawn_muzzle - drawn_gun * _barrel_length_m, drawn_gun, _barrel_length_m + SPAWN_OFFSET_MAX_M)
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	_hd.update(drawn_muzzle, drawn_gun, buried, camera)
	# Where the stream's axis meets the map: the layer throws embers / shards off it. One more ray, none while the barrel is buried.
	var impact: Dictionary = {} if buried else _intersect(space, drawn_muzzle, drawn_gun, _reach_m)
	if impact.is_empty():
		_hd.clear_impact()
	else:
		_hd.set_impact(impact["position"], impact["normal"], drawn_gun)
	StreamHd.stat_updates += 1
	StreamHd.stat_usec += Time.get_ticks_usec() - started_usec


## The visual layer of the flat sprites: the weapon layer, or none at all (no camera draws them) when the 3D HD look replaces
## them. They still exist and still run — the 20-particle simulation, its ray tests and every check read
## them — they are only not drawn. (The muzzle plane is on the weapon layer either way.)
func _sprite_layers() -> int:
	return 0 if not _draws_sprites() else GraphicsSettings.WEAPON_VISUAL_LAYER


## True while the flat sprites are drawn — false when the 3D HD look replaces them, and then the per-frame shader-parameter
## writes nothing reads (a sprite's flipbook frame and tint) are skipped.
func _draws_sprites() -> bool:
	return _hd == null or not StreamHd.REPLACES_SPRITES


## The 3D HD layer of this stream, or null for a look without one.
func hd_layer() -> StreamHd:
	return _hd if _hd != null and is_instance_valid(_hd) else null


## A new sprite with this look's sheet, blend and fade, on the weapon visual layer.
func _make_particle() -> Particle:
	var sheet: WeaponAssets.Sheet = _look.particle_sheet
	if sheet == null or sheet.texture == null:
		return null
	if not _idle_particles.is_empty():
		var reused: Particle = _idle_particles.pop_back()
		# Spawn overwrites position, velocity, distance, frame, roll, size and gradient before
		# showing it. Refresh settings that can change while the trigger is held.
		reused._material.set_shader_parameter(&"fade_distance",
			_look.particle_soft_attenuation_m if GraphicsSettings.soft_particles_enabled() else 0.0)
		EffectMaterial.configure(reused._material, _look.additive)
		return reused
	var particle: Particle = Particle.new()
	particle.name = "StreamParticle"
	particle._sheet = sheet
	particle.mesh = _unit_sprite()
	particle._material = _build_material(sheet.texture, _look.additive, _look.particle_soft_attenuation_m)
	particle.material_override = particle._material
	# `useShadowMap = false`, `useLight = false` (AnimatedSprite3D.as:23-24); no part of a GI bake.
	particle.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particle.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	particle.layers = _sprite_layers()
	particle.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	return particle


# --- The plane ----------------------------------------------------------------------------------


## The muzzle plane under the turret (`container.addChild(this.plane)` is world space in the
## original, but the plane is re-placed from the turret's matrix every frame, :135, so under the
## turret it never lags a frame and dies with it, as [MuzzleFlash] does).
func _build_plane() -> void:
	var sheet: WeaponAssets.Sheet = _look.plane_sheet
	if sheet == null or sheet.texture == null:
		return
	var plane: MuzzlePlane = MuzzlePlane.new()
	plane.name = "StreamPlane"
	plane._sheet = sheet
	plane._width_m = _look.plane_width_m
	plane._length_m = _look.plane_length_m
	plane.mesh = _unit_plane(_look.plane_uv_along_length)
	# `depthMapAlphaThreshold = 2`, `useLight = false`, `useShadowMap = false`
	# (FlamethrowerGraphicEffect.as:101-103; FreezeGraphicEffect.as:93-94). The plane's fade takes the
	# particle's distance: `AnimatedPlane` sets none of its own and the SimplePlane base has none.
	plane._material = _build_material(sheet.texture, _look.additive, _look.particle_soft_attenuation_m)
	plane._material.set_shader_parameter(&"color_multiplier", _look.plane_multiplier)
	plane._material.set_shader_parameter(&"color_offset", _look.plane_offset)
	plane.material_override = plane._material
	plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	plane.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	# The original's own art, a plane in the world: drawn whether or not the HD layer replaces the flat sprites.
	plane.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	plane.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	# `this.plane.currFrame = 0` (:100 / :92).
	plane.frame = 0.0
	plane.apply_frame(0)
	_turret.add_child(plane)
	_plane = plane


# --- Lights -------------------------------------------------------------------------------------


## `createLightEffect` (FlamethrowerSFXModel.as:96-110, FreezeSFXModel.as:110-130): the muzzle light
## welded to the turret at the muzzle marker, the stream light on its own position provider.
##
## FIX, not port (D-10): `FreezeSFXModel.as:53-54` keeps both lights as per-model fields behind an
## `if (this.muzzleLightEffect == null)` (:114, :122), so only the first freezer on screen ever lit
## up. One pair per stream here, for both weapons.
func _start_lights(parent: Node3D) -> void:
	if _look.start_light.is_empty() or _look.loop_light.is_empty():
		return
	_muzzle_light = StreamLight.start(parent, _look.start_light, _look.loop_light, _turret, _muzzle_local,
		Vector3.ZERO)
	var origin: Vector3 = _turret.global_transform * Vector3(_muzzle_local.x, _muzzle_local.y, 0.0)
	_stream_light = StreamLight.start(parent, _look.start_light, _look.loop_light, null, Vector3.ZERO, origin)
	_stream_light_distance_m = 0.0


## `CollisionObject3DPositionProvider.initPosition` (:205-225), every frame: the target is
## `0.5 × reach`, or `0.5 × the distance to the first wall` within the reach; the light snaps when
## the target is within 0.20 m and otherwise closes a fifth of the gap, so it slides out of the
## barrel when the stream opens and back when the tank turns toward a wall.
func _place_stream_light(space: PhysicsDirectSpaceState3D, origin: Vector3, gun: Vector3) -> void:
	if _stream_light == null or not is_instance_valid(_stream_light):
		return
	var target_m: float = STREAM_LIGHT_REACH_M * STREAM_LIGHT_COEFF
	var hit: Dictionary = _intersect(space, origin, gun, STREAM_LIGHT_REACH_M)
	if not hit.is_empty():
		target_m = origin.distance_to(hit["position"]) * STREAM_LIGHT_COEFF
	var gap_m: float = target_m - _stream_light_distance_m
	if absf(gap_m) <= STREAM_LIGHT_SNAP_M:
		_stream_light_distance_m = target_m
	else:
		_stream_light_distance_m += gap_m * STREAM_LIGHT_SMOOTH
	_stream_light.place_at(origin + gun * _stream_light_distance_m)


# --- Sound --------------------------------------------------------------------------------------


## `MobileSound3DEffect.init(null, sound3D, turret, 0, loops)` (FlamethrowerSFXModel.as:93,
## FreezeSFXModel.as:105): the loop on the turret, no delay, volume 1. A real loop (A-7), stopped by its
## owner — [method close] — and kept through a crowded moment, to start again from 0 when it fits: the
## original's own loop counts are 99999 for both streams (client-to-original FlamethrowerEffects.as:31,
## :69; FreezeEffects.as:27, :91), and a `MobileSound3DEffect` with more than one loop stays alive when it is
## disabled (MobileSound3DEffect.as:142-154). (client-main's 4 and 1 would drop freeze for good; A-7 already
## follows the original's count.)
func _start_sound(parent: Node3D) -> void:
	if _look.loop_sound == null:
		return
	# Entered [member Look.loop_seek_ms] in, silent until [method _advance_sound] opens it: the lead-in of the file is skipped
	# on the press and at every wrap, and the loop rises over SOUND_FADE_IN_S instead of starting at full volume.
	var player: AudioStreamPlayer3D = WeaponAudio.play_3d(parent, _look.loop_sound, _turret.global_position,
		_look.sound_volume, 0, int(roundf(_look.loop_seek_ms)), WeaponAudio.NEAR_RADIUS_METRES,
		WeaponAudio.FAR_RADIUS_METRES, WeaponAudio.FAR_DELIMITER, null, true)
	_voice = player as WeaponAudio.Voice
	_sound_gain = 0.0
	if _voice != null:
		_voice.set_runtime_volume(0.0)


## `MobileSound3DEffect.play` reads the followed object's position every frame (`soundPosition =
## object.x/y/z`, MobileSound3DEffect.as:95-97), so a stream on a driving tank stays on the turret — the
## turret as it is drawn. The voice measures and pans from its `_world_point`; its node is BattleAudio's to
## place (battle_audio.gd, the class comment), so only the point is written.
func _anchor_voice(turret_origin: Vector3) -> void:
	if _voice == null or not is_instance_valid(_voice) or not _voice.is_inside_tree():
		return
	_voice._world_point = turret_origin


## The loop's fade (OWNER-DIRECTED smoothing, docs/WEAPONS_SPEC.md §2.8.3): up over SOUND_FADE_IN_S while the trigger is held, down
## over SOUND_FADE_OUT_S once the stream is closing — from wherever the gain had got to — and then the loop is stopped for good.
func _advance_sound(delta: float) -> void:
	if _voice == null:
		return
	if not is_instance_valid(_voice):
		_voice = null
		return
	var fade_s: float = SOUND_FADE_OUT_S if _closing else SOUND_FADE_IN_S
	_sound_gain = move_toward(_sound_gain, 0.0 if _closing else 1.0, delta / fade_s)
	_voice.set_runtime_volume(_sound_gain)
	if _closing and _sound_gain <= 0.0:
		_stop_sound()


## `soundEffect.kill()` (FlamethrowerModel.as:271, FreezeSFXModel.as:153): the loop ends now.
func _stop_sound() -> void:
	if _voice != null and is_instance_valid(_voice):
		_voice.stop()
		_voice.queue_free()
	_voice = null


# --- Teardown -----------------------------------------------------------------------------------


## The turret or the tank is gone: nothing to follow, nothing to fly from. Everything goes now.
func _drop_everything() -> void:
	_closing = true
	if _plane != null and is_instance_valid(_plane):
		_plane.queue_free()
	_plane = null
	_stop_sound()
	# Two tests and not a loop over `[_muzzle_light, _stream_light]`: a light frees itself when its 250 ms
	# fade ends, so by the time the TANK goes (a remote player who leaves just after releasing) either may
	# be a freed instance, and putting one into that array literal for a typed loop variable is an engine
	# error ("Attempted to set an invalid (previously freed?) object instance into a 'TypedArray'").
	if _muzzle_light != null and is_instance_valid(_muzzle_light) and not _muzzle_light.is_queued_for_deletion():
		_muzzle_light.queue_free()
	if _stream_light != null and is_instance_valid(_stream_light) and not _stream_light.is_queued_for_deletion():
		_stream_light.queue_free()
	_muzzle_light = null
	_stream_light = null
	for particle: Particle in _particles:
		if is_instance_valid(particle):
			particle.queue_free()
	_particles.clear()
	if not is_queued_for_deletion():
		queue_free()


# --- Rays ---------------------------------------------------------------------------------------


## `intersectRayWithStatic(from, direction, STATIC, length)`: true when the map lies within
## [param length_m] metres of [param from] along [param direction].
func _static_hit(space: PhysicsDirectSpaceState3D, from: Vector3, direction: Vector3, length_m: float) -> bool:
	return not _intersect(space, from, direction, length_m).is_empty()


## `intersectRayWithStatic(position, velocity, group, dt)` (FlamethrowerGraphicEffect.as:150): the
## ray is the particle's own step this frame, `position → position + velocity × dt`, so a particle
## that would enter the map this frame dies before it does.
func _static_hit_segment(space: PhysicsDirectSpaceState3D, from: Vector3, step: Vector3) -> bool:
	var length_m: float = step.length()
	if length_m <= 0.0:
		return false
	return not _intersect(space, from, step / length_m, length_m).is_empty()


## One `intersect_ray` against the map alone, front faces only.
func _intersect(space: PhysicsDirectSpaceState3D, from: Vector3, direction: Vector3, length_m: float) -> Dictionary:
	if space == null or length_m <= 0.0:
		return {}
	var query: PhysicsRayQueryParameters3D = _ray_query
	query.from = from
	query.to = from + direction * length_m
	query.collision_mask = STATIC_COLLISION_MASK
	query.hit_back_faces = true
	return space.intersect_ray(query)


# --- Shared resources ---------------------------------------------------------------------------


## A duplicate of [param stream] with its loop flag set, or null. [WeaponAssets] hands out one cached
## stream per file with looping OFF and says the caller's `duplicate()` is where a per-use loop flag
## goes (weapon_assets.gd:221-224).
static func _looped(stream: AudioStream) -> AudioStream:
	if stream == null:
		return null
	var copy: AudioStream = stream.duplicate() as AudioStream
	if copy is AudioStreamMP3:
		(copy as AudioStreamMP3).loop = true
	elif copy is AudioStreamWAV:
		(copy as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
	return copy


## The shared [Shader], compiled on first use.
static func _shader() -> Shader:
	if _shader_cache == null:
		_shader_cache = EffectMaterial.make_shader(SHADER_BODY)
	return _shader_cache


## Warm-up behind the loading overlay (WeaponWarmup, docs/WEAPONS_SPEC.md §4.3): one sprite through
## [method _make_particle] and one muzzle plane of each UV layout through [method _build_plane] (firebird's and
## freeze's unit planes), on a [StreamEffects] whose [Look] is blank sheets with both weapons' "normal" blend — the
## sprite shader's pipeline on both meshes. The node's own process is off (it would drop everything for want of a
## tank); it stands at [method EffectMaterial.warm_spot] with a turret stand-in and the caller frees both. Nothing
## when [param field] is not in the tree.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var look: Look = Look.new()
	look.particle_sheet = EffectMaterial.blank_sheet(FIREBIRD_PARTICLE_FPS)
	look.plane_sheet = EffectMaterial.blank_sheet(FIREBIRD_PLANE_FPS)
	look.particle_soft_attenuation_m = FIREBIRD_PARTICLE_SOFT_ATTENUATION_M
	look.plane_width_m = EffectMaterial.WARM_SIZE_M
	look.plane_length_m = EffectMaterial.WARM_SIZE_M
	look.additive = false
	var anchor: Node3D = EffectMaterial.warm_anchor(field, camera)
	var effects: StreamEffects = StreamEffects.new()
	effects.name = "StreamEffectsWarm"
	effects._look = look
	effects._turret = anchor
	effects.set_process(false)
	effects.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	field.add_child(effects)
	var spot: Vector3 = EffectMaterial.warm_spot(camera)
	var particle: Particle = effects._make_particle()
	if particle != null:
		particle.world_point = spot
		particle.size_m = EffectMaterial.WARM_SIZE_M
		effects.add_child(particle)
		particle.apply_frame(0)
		particle.place(camera)
	var gun: Vector3 = -anchor.global_basis.z
	for along_length: bool in [false, true]:
		look.plane_uv_along_length = along_length
		effects._build_plane()
		if effects._plane != null:
			effects._plane.align(spot, gun, camera)
	# The 3D HD look's four draws (flame puff, ember, frost puff, ice shard), as children of the same node.
	StreamHd.warm(effects, spot, look.particle_sheet)
	nodes.append(effects)
	nodes.append(anchor)
	return nodes


## One effect's material: the shared shader, its texture, the look's blend and the frame's tone mapper
## ([method EffectMaterial.configure]), and the proximity fade the player's soft-particles setting asks for — set
## here because `GraphicsSettings.apply_to_particles` skips a [ShaderMaterial] (docs/WEAPONS_SPEC.md §2.8).
static func _build_material(texture: Texture2D, additive: bool, soft_attenuation_m: float) -> ShaderMaterial:
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _shader()
	material.set_shader_parameter(&"sheet_texture", texture)
	EffectMaterial.configure(material, additive)
	material.set_shader_parameter(&"fade_distance",
		soft_attenuation_m if GraphicsSettings.soft_particles_enabled() else 0.0)
	return material


## The shared unit sprite quad: `Sprite3D(100, 100)` at unit size, the side applied in the basis.
static func _unit_sprite() -> QuadMesh:
	if _unit_quad == null:
		var quad: QuadMesh = QuadMesh.new()
		quad.size = Vector2.ONE
		_unit_quad = quad
	return _unit_quad


## The shared unit plane for one UV layout: `SimplePlane(width, length, 0.5, 0)` (SimplePlane.as:22-38)
## at unit size — `x ∈ [−0.5, 0.5]`, `y ∈ [0, 1]`, face normal local +Z — with `setUVs(0,0, 0,1, 1,1, 1,0)`
## applied (:39-49) and, for [param along_length] false, `setUVsSideways()` after it (:50-65), which
## lands on [TrailQuad]'s default layout.
static func _unit_plane(along_length: bool) -> ArrayMesh:
	var slot: int = 1 if along_length else 0
	if _plane_meshes[slot] != null:
		return _plane_meshes[slot]
	var vertices: PackedVector3Array = PackedVector3Array([
		Vector3(-0.5, 0.0, 0.0), # a — left, at the muzzle
		Vector3(0.5, 0.0, 0.0),  # b — right, at the muzzle
		Vector3(0.5, 1.0, 0.0),  # c — right, down the gun
		Vector3(-0.5, 1.0, 0.0), # d — left, down the gun
	])
	var uvs: PackedVector2Array
	if along_length:
		# setUVs(0,0, 0,1, 1,1, 1,0): a (0,0), b (0,1), c (1,1), d (1,0) — U along, V across.
		uvs = PackedVector2Array([
			Vector2(0.0, 0.0), Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(1.0, 0.0),
		])
	else:
		# … then setUVsSideways(): u' = v, v' = 1 − u — a (0,1), b (1,1), c (1,0), d (0,0) — U across,
		# V along with the texture's top at the far end.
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
	_plane_meshes[slot] = plane
	return plane
