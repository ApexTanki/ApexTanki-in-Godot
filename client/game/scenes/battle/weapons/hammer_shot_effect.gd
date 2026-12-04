class_name HammerShotEffect
extends Node3D
## What one hammer volley looks like, from the TLVK Reload client (`weapon/shotgun/sfx/ShotgunShotEffect.as` and
## `PelletTrail.as`, `AnimatedPlane.as`, `SFXUtils.as`), drawn from art the resource pack ships under
## `turret/hammer/` (docs/WEAPONS_SPEC.md §6.9). One node per volley, hung under the [WeaponField]: it walks one clock
## and frees itself when the last piece is over.
##
## The pieces, with the numbers the original gives them (its units are centimetres; here they are metres):
##   * the muzzle fire — two flipbook planes of 128 × 128 cells, 8 frames at 60 fps (133 ms), both ADD (`:500`, `:509`):
##     `fireAlong` is 2.70 m square standing ALONG the gun axis (it spans 0 → 2.70 m forward and rolls about the axis
##     to face the camera, `alignObjectPlaneToView`), stepped forward 0.945 m on frame 5 and 1.35 m from frame 6 on
##     (`:196-210`); `fireAcross` is 2.70 m square standing ACROSS it, its normal along the axis, 0.27 m + 0.27 m per
##     frame forward (`:213-216`). Each fades with the angle the camera sees it at (`SFXUtils.calculateAlphaForObject`,
##     `:192-193`: `1 − |cos|⁸ / 0.9` along, `1 − (1 − |cos|)⁴ / 0.3` across);
##   * one pellet streak per pellet (`PelletTrail`): a ribbon 3 → 11 cm wide, whose near edge sits 0 → 2 m and far edge
##     4 → 25 m down the pellet's line, travelling 3 → 8 m along it in 0.3 s and fading in and out (`alpha = 1 − 2|½ − t|`,
##     `:221-238`, `:719-731`), ADD. A pellet that struck a wall is a second streak from the wall along the mirror
##     direction, starting 50 ms later (`SHIFT_RICOCHET_TIME`, `:240-256`);
##   * one sparkle where a pellet landed (a wall, or a tank by the first or the mirrored leg): a 6 → 12 cm sprite backed
##     off half its size along the pellet, growing ×1 → ×30 and fading as `1 − x²` with `x = ((t − 0.05) / 0.2)²`, gone at
##     200 ms (`:299-322`, `:733-745`), ADD, with a light of the skin's colour that lasts 800 ms (`hammer_<skin>_sparkle`);
##   * the smoke — a 2.00 m sprite of a 16-frame sheet at 20 fps (looping, `setFrameIndex` is `% numFrames`), from 80 ms to
##     1.38 s: it drifts down the gun axis (1 m + up to 4 m, but never past the nearest WALL a pellet struck — nothing is
##     drawn when that wall is within a metre), lifts 1.5 m, grows ×1 → ×2.5 with the square root of its age, fades as a
##     half sine and turns at −0.3 rad/s (`:258-297`). Normal blend.
##
## What is NOT drawn: the turret's own part animations — the barrel and back recoil, the drum cover, the casings and the
## empty shells (`ShotgunEffects.init`, `ShotgunReloadingAnimationEffect`, `ShotgunEmptyShellAnimation`) — because this
## build's hammer turret is ONE merged mesh with no `barrel`, `turret_bac`, `cover` or `casing_*` parts to move.
##
## Rendering is the project's own: the flipbook planes, the smoke and the sparkles run [BillboardSheet]'s shader and
## material (unshaded, the reference's two blends, the frame's tone mapper, the map's fog, the soft-particle fade) and the
## streaks are [TrailQuad]s, the same strip the railgun and the ricochet tail are drawn with.

## The whole volley's lifetime: the smoke's end, `0.08 + 1.3` s (`checkForRemoveChildren`, `:370`).
const LIFETIME_S: float = 1.38
## `PELLET_LIFE_TIME` (`:52`): one streak's travel and fade.
const PELLET_LIFE_S: float = 0.3
## `SHIFT_RICOCHET_TIME` (`:54`): the mirrored streak starts this long after the first.
const RICOCHET_DELAY_S: float = 0.05
## `FIRE_SIZE` 270 cm (`:36`).
const FIRE_SIZE_M: float = 2.7
## `SPARKLE_LIFE_TIME` (`:60`): the sparkle sprite is removed after it.
const SPARKLE_LIFE_S: float = 0.2
## `SPARKLE_SCALE` (`:64`) and the sprite's own size range (`initSparkle`, `:735`): 6 → 12 cm.
const SPARKLE_SCALE: float = 30.0
const SPARKLE_MIN_SIZE_M: float = 0.06
const SPARKLE_SIZE_RANGE_M: float = 0.06
## The smoke's constants (`:38-50`).
const SMOKE_RESP_DISTANCE_M: float = 1.0
const SMOKE_LIFE_S: float = 1.3
const SMOKE_MOVE_DISTANCE_M: float = 4.0
const SMOKE_LIFT_M: float = 1.5
const SMOKE_SCALE: float = 2.5
const SMOKE_SIZE_M: float = 2.0
const SMOKE_DELAY_S: float = 0.08
const SMOKE_TURN_RAD_PER_S: float = -0.3
## A pellet that struck nothing flies on this far (`MAX_DISTANCE` 5000, `:56`, `:589`).
const FREE_FLIGHT_M: float = 50.0
## Below this squared length the camera looks straight down an axis and the roll has no solution; the plane keeps the
## roll it had. `SFXUtils.alignObjectPlaneToView` has no guard (its `normalize()` of zero gives NaN); this is the same
## **assumption** [TrailQuad] makes.
const PARALLEL_EPSILON: float = 0.000001

## The pieces' blend, as `ShotgunShotEffect` sets it: `blendMode = "add"` on the fire planes, the streaks and the
## sparkles (`:500`, `:509`, `:564`, `:575`); none — "normal" — on the smoke.


## The art of one skin, loaded once per weapon ([method Art.for_skin]). Any piece can be null (a machine without the data
## folder): the effect then draws without it.
class Art extends RefCounted:
	var pellet_trail: Texture2D = null
	var sparkle: Texture2D = null
	var along: WeaponAssets.Sheet = null
	var across: WeaponAssets.Sheet = null
	var smoke: WeaponAssets.Sheet = null
	## The four crater textures of a ricochet that lands on a wall (`explosionMarkMaterials`).
	var marks: Array[Texture2D] = []
	## `hammer_<skin>_shot` — the light at the muzzle, 200 ms — and `hammer_<skin>_sparkle` — the light where a pellet
	## landed, 800 ms — in [WeaponLight]'s own animation shape.
	var shot_light: Dictionary = {}
	var sparkle_light: Dictionary = {}

	## Every file the skin needs, relative to the weapons data folder — for [method WeaponAssets.prefetch_files].
	static func files_of(skin: String) -> PackedStringArray:
		return PackedStringArray([
			"turret/hammer/pellet_trail_%s.png" % skin, "turret/hammer/sparkle_%s.png" % skin,
			"turret/hammer/shot_along_%s.png" % skin, "turret/hammer/shot_across_%s.png" % skin,
			"turret/hammer/smoke.png", "turret/hammer/mark_1.png", "turret/hammer/mark_2.png",
			"turret/hammer/mark_3.png", "turret/hammer/mark_4.png"])

	## The skin's art, each file through [WeaponAssets] (its cache, its one warning per missing path).
	static func for_skin(skin: String, light_color: Color) -> Art:
		var art: Art = Art.new()
		art.pellet_trail = WeaponAssets.texture("turret/hammer/pellet_trail_%s.png" % skin)
		art.sparkle = WeaponAssets.texture("turret/hammer/sparkle_%s.png" % skin)
		# `frame.json` of the pack: 128 × 128 cells, 60 fps (the fire) and 20 fps (the smoke).
		art.along = WeaponAssets.sheet("turret/hammer/shot_along_%s.png" % skin, 128, 128, 60.0)
		art.across = WeaponAssets.sheet("turret/hammer/shot_across_%s.png" % skin, 128, 128, 60.0)
		art.smoke = WeaponAssets.sheet("turret/hammer/smoke.png", 128, 128, 20.0)
		for index: int in range(1, 5):
			var mark: Texture2D = WeaponAssets.texture("turret/hammer/mark_%d.png" % index)
			if mark != null:
				art.marks.append(mark)
		# lights.json: `hammer_<skin>_shot` 200 → 700 cm over 200 ms, `hammer_<skin>_sparkle` 10 → 100 cm over 800 ms,
		# both intensity 1 → 0 and one colour — the skin's.
		art.shot_light = _light(light_color, 200.0, 700.0, 200)
		art.sparkle_light = _light(light_color, 10.0, 100.0, 800)
		return art

	## A two-keyframe light in [WeaponLight]'s shape (what [method WeaponLights.animation] hands out for a table row):
	## full at the start, dark and a hair wide at the end. [param begin_cm] and [param end_cm] are the json's centimetres.
	static func _light(color: Color, begin_cm: float, end_cm: float, duration_ms: int) -> Dictionary:
		var first: Dictionary = {"time_ms": 0, "intensity": 1.0, "attenuation_begin": begin_cm * 0.01,
			"attenuation_end": end_cm * 0.01, "color": color}
		var last: Dictionary = {"time_ms": duration_ms, "intensity": 0.0, "attenuation_begin": 0.01,
			"attenuation_end": 0.02, "color": color}
		return {"duration_ms": duration_ms, "keyframes": [first, last], "intensity_from": 1.0, "intensity_to": 0.0,
			"attenuation_begin_from": first["attenuation_begin"], "attenuation_begin_to": last["attenuation_begin"],
			"attenuation_end_from": first["attenuation_end"], "attenuation_end_to": last["attenuation_end"],
			"color": color}


## One pellet as the weapon resolved it, the part the picture needs. All points are world metres.
class Pellet extends RefCounted:
	## The first leg, from the muzzle: the unit direction of the streak (muzzle → hit, or the pellet's own line when it
	## met nothing) and the length of line available to it — 0 when the hit lies behind the muzzle (a pellet that met
	## something inside the barrel's length draws no streak, `getMaxPelletDistancesAndCorrectMaxSmokeDistance`).
	var direction: Vector3 = Vector3.FORWARD
	var length_m: float = 0.0
	## True when something was struck: a sparkle is drawn at [member sparkle_at].
	var has_sparkle: bool = false
	var sparkle_at: Vector3 = Vector3.ZERO
	var sparkle_direction: Vector3 = Vector3.FORWARD
	## The mirrored leg, drawn when the first leg struck a wall: from [member b_origin] along [member b_direction] for
	## [member b_length_m].
	var has_ricochet: bool = false
	var b_origin: Vector3 = Vector3.ZERO
	var b_direction: Vector3 = Vector3.FORWARD
	var b_length_m: float = 0.0


## One volley: the muzzle, the gun axis the fire and the smoke follow (`muzzleDirection`, which is the GUN's axis and not
## the auto-aimed one the pellets fan about), the pellets and how far the smoke may drift.
class Volley extends RefCounted:
	var muzzle: Vector3 = Vector3.ZERO
	var gun: Vector3 = Vector3.FORWARD
	var pellets: Array[Pellet] = []
	## `maxSmokeDistance` (`:106`, `:705`): the nearest wall a pellet's FIRST leg struck, metres from the muzzle; 50 m
	## when none did.
	var smoke_limit_m: float = FREE_FLIGHT_M


var _art: Art = null
var _volley: Volley = null
var _time: float = 0.0

var _along: MeshInstance3D = null
var _across: MeshInstance3D = null
var _smoke: MeshInstance3D = null
var _along_material: ShaderMaterial = null
var _across_material: ShaderMaterial = null
var _smoke_material: ShaderMaterial = null
var _sparkle_material: ShaderMaterial = null
## The smoke's roll about the view axis at its birth, radians (`rotation = random × 2π`, `:523`); it turns from there.
var _smoke_roll: float = 0.0

## Per pellet, parallel to the volley's [member Volley.pellets]: its first-leg streak, its mirrored streak (null when it
## did not bounce), the random numbers that shape each (`initPelletTrail`) and its sparkle sprite (null when it struck
## nothing).
var _streaks_a: Array[TrailQuad] = []
var _streaks_b: Array[TrailQuad] = []
var _shape_a: Array[PackedFloat64Array] = []
var _shape_b: Array[PackedFloat64Array] = []
var _sparkles: Array[MeshInstance3D] = []
var _sparkle_sizes: PackedFloat64Array = PackedFloat64Array()
var _sparkle_count: int = 0


## Plays [param volley] under [param parent] and returns the node, or null when nothing at all could be drawn.
static func play(parent: Node3D, volley: Volley, art: Art) -> HammerShotEffect:
	if parent == null or volley == null or art == null:
		return null
	var effect: HammerShotEffect = HammerShotEffect.new()
	effect.name = "HammerShotEffect"
	effect._art = art
	effect._volley = volley
	# Driven per rendered frame, so it must not also be interpolated between physics ticks.
	effect.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	parent.add_child(effect)
	effect._build()
	effect._update()
	return effect


## Seconds this effect has been alive — for the dev checks.
func age_s() -> float:
	return _time


## How many pellet streaks of the first leg and of the mirrored leg are alive — for the dev checks.
func streak_counts() -> Vector2i:
	var first: int = 0
	var second: int = 0
	for streak: TrailQuad in _streaks_a:
		if streak != null and is_instance_valid(streak):
			first += 1
	for streak: TrailQuad in _streaks_b:
		if streak != null and is_instance_valid(streak):
			second += 1
	return Vector2i(first, second)


## How many sparkle sprites this volley drew — for the dev checks.
func sparkle_count() -> int:
	return _sparkle_count


func _process(delta: float) -> void:
	_time += delta
	_update()
	if _time > LIFETIME_S:
		queue_free()


## Builds every piece, hidden; [method _update] shows what the clock says.
func _build() -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	if _art.along != null:
		_along_material = BillboardSheet._build_material(_art.along.texture, true, Color(0.0, 0.0, 0.0, 0.0))
		_along = _plane(_along_material, Vector2(FIRE_SIZE_M, FIRE_SIZE_M), Vector3(0.0, FIRE_SIZE_M * 0.5, 0.0))
	if _art.across != null:
		_across_material = BillboardSheet._build_material(_art.across.texture, true, Color(0.0, 0.0, 0.0, 0.0))
		_across = _plane(_across_material, Vector2(FIRE_SIZE_M, FIRE_SIZE_M), Vector3.ZERO)
	if _art.smoke != null:
		_smoke_material = BillboardSheet._build_material(_art.smoke.texture, false, Color(0.0, 0.0, 0.0, 0.0))
		_smoke = _plane(_smoke_material, Vector2(SMOKE_SIZE_M, SMOKE_SIZE_M), Vector3.ZERO)
		_smoke_roll = rng.randf() * TAU
	if _art.sparkle != null:
		_sparkle_material = BillboardSheet._build_material(_art.sparkle, true, Color(0.0, 0.0, 0.0, 0.0))
		# `Sprite3D` sets no `softAttenuation` (`initSparkle`, `:733-745`): a flare lies ON the wall it marks, and the soft-particle
		# fade [BillboardSheet] gives its own quads would take it back to nothing there.
		_sparkle_material.set_shader_parameter(&"fade_distance", 0.0)
	for pellet: Pellet in _volley.pellets:
		_streaks_a.append(_make_streak(pellet.direction, pellet.length_m, _volley.muzzle, rng, _shape_a))
		if pellet.has_ricochet:
			_streaks_b.append(_make_streak(pellet.b_direction, pellet.b_length_m, pellet.b_origin, rng, _shape_b))
		else:
			_streaks_b.append(null)
			_shape_b.append(PackedFloat64Array())
		var sprite: MeshInstance3D = null
		var size: float = SPARKLE_MIN_SIZE_M + rng.randf() * SPARKLE_SIZE_RANGE_M
		if pellet.has_sparkle and _sparkle_material != null:
			sprite = _plane(_sparkle_material, Vector2.ONE, Vector3.ZERO)
			# `initSparkle`: backed off by half its size along the pellet, a random roll.
			sprite.global_position = pellet.sparkle_at - pellet.sparkle_direction * (size * 0.5)
			sprite.set_meta(&"roll", rng.randf() * TAU)
			_sparkle_count += 1
		_sparkles.append(sprite)
		_sparkle_sizes.append(size)


## One flat piece: a quad of [param size] standing [param centre_offset] off its own origin, effect-layered and unlit.
func _plane(material: ShaderMaterial, size: Vector2, centre_offset: Vector3) -> MeshInstance3D:
	var quad: QuadMesh = QuadMesh.new()
	quad.size = size
	quad.center_offset = centre_offset
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.mesh = quad
	instance.material_override = material
	# `useShadowMap = false` / `useLight = false` on every effect plane, and a quarter second of it is no part of a GI bake.
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	instance.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	instance.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	instance.visible = false
	add_child(instance)
	return instance


## One pellet streak and the numbers `initPelletTrail` (`:719-731`) draws for it, appended to [param shapes] as
## `[width_m, start_m, end_m, travel_m, length_m]`. Null — and a zero shape — when the pellet has no line to draw on.
func _make_streak(direction: Vector3, length_m: float, origin: Vector3, rng: RandomNumberGenerator,
		shapes: Array[PackedFloat64Array]) -> TrailQuad:
	if _art.pellet_trail == null or length_m <= 0.0:
		shapes.append(PackedFloat64Array())
		return null
	var width: float = (3.0 + rng.randf() * 8.0) * 0.01
	var start: float = minf(rng.randf() * 2.0, length_m)
	var far: float = minf(4.0 + rng.randf() * 21.0, length_m)
	var travel: float = 3.0 + rng.randf() * 5.0
	if travel + far > length_m:
		travel = maxf(0.0, length_m - far)
	shapes.append(PackedFloat64Array([width, start, far, travel, length_m]))
	var streak: TrailQuad = TrailQuad.between(self, origin + direction * start, origin + direction * maxf(far, start + TrailQuad.MIN_LENGTH_M),
		width, _art.pellet_trail, true, 0)
	if streak == null:
		return null
	# `ShotTrail`'s texture runs once over the whole ribbon (`PelletTrail`'s UVs, `:30-33`): one tile.
	streak.set_uv_tiles(1.0)
	streak.set_tint(Color(1.0, 1.0, 1.0, 0.0))
	streak.hide()
	return streak


## Everything the clock decides, once a frame.
func _update() -> void:
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	var camera_position: Vector3 = camera.global_position if camera != null else _volley.muzzle - _volley.gun * 10.0
	_update_fire(camera_position)
	_update_streaks()
	_update_sparkles(camera)
	_update_smoke(camera)


## The two muzzle planes (`playFire`, `:189-217`).
func _update_fire(camera_position: Vector3) -> void:
	var gun: Vector3 = _volley.gun
	if _along != null:
		var fps: float = _art.along.fps
		var frame: int = int(_time * fps)
		var visible_now: bool = _time <= float(_art.along.frame_count) / fps
		_along.visible = visible_now
		if visible_now:
			var origin: Vector3 = _volley.muzzle
			# Frame 5 stands 35 % of a plane down the axis, from frame 6 on 50 % (`:196-209`).
			if frame == 5:
				origin += gun * (FIRE_SIZE_M * 0.35)
			elif frame >= 6:
				origin += gun * (FIRE_SIZE_M * 0.5)
			_along.global_transform = Transform3D(_axial_basis(gun, camera_position, origin), origin)
			_set_frame(_along_material, _art.along, mini(frame, _art.along.frame_count - 1))
			_set_alpha(_along_material, _fire_alpha(origin, camera_position, gun, false, 8.0, 0.9))
	if _across != null:
		var fps_across: float = _art.across.fps
		var frame_across: int = int(_time * fps_across)
		var visible_across: bool = _time <= float(_art.across.frame_count) / fps_across
		_across.visible = visible_across
		if visible_across:
			# `x = muzzle + dir × (0.1 × 270 + frame × 0.1 × 270)` (`:213-216`); the plane's normal is the gun axis
			# (`rotationX` / `rotationZ`, `:510-512`). The sheet is round, so its roll is the world's up.
			var at: Vector3 = _volley.muzzle + gun * (0.1 * FIRE_SIZE_M + float(frame_across) * 0.1 * FIRE_SIZE_M)
			_across.global_transform = Transform3D(_facing_basis(gun), at)
			_set_frame(_across_material, _art.across, mini(frame_across, _art.across.frame_count - 1))
			_set_alpha(_across_material, _fire_alpha(at, camera_position, gun, true, 4.0, 0.3))


## The pellet streaks (`playPelletTrail` `:219-256`).
func _update_streaks() -> void:
	var first_t: float = _time / PELLET_LIFE_S
	var second_t: float = (_time - RICOCHET_DELAY_S) / PELLET_LIFE_S
	for index: int in range(_volley.pellets.size()):
		var pellet: Pellet = _volley.pellets[index]
		var streak: TrailQuad = _streaks_a[index]
		if streak != null and is_instance_valid(streak):
			if first_t > 1.0:
				streak.queue_free()
				_streaks_a[index] = null
			else:
				_place_streak(streak, _shape_a[index], _volley.muzzle, pellet.direction, first_t)
		var mirrored: TrailQuad = _streaks_b[index]
		if mirrored != null and is_instance_valid(mirrored):
			if second_t > 1.0:
				mirrored.queue_free()
				_streaks_b[index] = null
			elif second_t >= 0.0:
				_place_streak(mirrored, _shape_b[index], pellet.b_origin, pellet.b_direction, second_t)


## One streak at progress [param t] (0 → 1): its two edges slid [param t] × travel down the line, faded in and out.
func _place_streak(streak: TrailQuad, shape: PackedFloat64Array, origin: Vector3, direction: Vector3, t: float) -> void:
	if shape.size() < 5:
		return
	var shift: float = shape[3] * t
	var near: float = shape[1] + shift
	var far: float = maxf(shape[2] + shift, near + TrailQuad.MIN_LENGTH_M)
	streak.set_endpoints(origin + direction * near, origin + direction * far)
	# `param1.alpha = 1 − 2·|0.5 − t|` (`playPellet`, `:234`) — the random alpha `init` was given is overwritten.
	streak.set_tint(Color(1.0, 1.0, 1.0, 1.0 - 2.0 * absf(0.5 - t)))
	streak.show()


## The sparkles (`playSparkle`, `:299-322`).
func _update_sparkles(camera: Camera3D) -> void:
	var x: float = (_time - RICOCHET_DELAY_S) / SPARKLE_LIFE_S
	x *= x
	var scale_now: float = 1.0 + (SPARKLE_SCALE - 1.0) * x
	if _sparkle_material != null:
		_set_alpha(_sparkle_material, 1.0 - x)
		_set_frame_rect(_sparkle_material, Rect2(0.0, 0.0, 1.0, 1.0))
	var alive: bool = _time <= SPARKLE_LIFE_S
	for index: int in range(_sparkles.size()):
		var sprite: MeshInstance3D = _sparkles[index]
		if sprite == null:
			continue
		sprite.visible = alive
		if not alive:
			continue
		var size: float = _sparkle_sizes[index] * scale_now
		sprite.global_transform = Transform3D(_sprite_basis(camera, float(sprite.get_meta(&"roll", 0.0)), size), sprite.global_position)


## The smoke (`playSmoke`, `:258-297`).
func _update_smoke(camera: Camera3D) -> void:
	if _smoke == null:
		return
	if _time <= SMOKE_DELAY_S or _time > SMOKE_DELAY_S + SMOKE_LIFE_S:
		_smoke.visible = false
		return
	var age: float = _time - SMOKE_DELAY_S
	var swell: float = sqrt(age / SMOKE_LIFE_S)
	var limit: float = _volley.smoke_limit_m
	if limit <= SMOKE_RESP_DISTANCE_M:
		# `maxSmokeDistance ≤ 100 cm`: a wall is within a metre of the muzzle and the smoke is never drawn.
		_smoke.visible = false
		return
	_smoke.visible = true
	var drift: float = SMOKE_RESP_DISTANCE_M + minf(limit - SMOKE_RESP_DISTANCE_M, SMOKE_MOVE_DISTANCE_M) * swell
	var at: Vector3 = _volley.muzzle + _volley.gun * drift + Vector3.UP * (SMOKE_LIFT_M * swell)
	# `rotation −= 0.3 × dt` from the smoke's first frame, closed: its start angle plus −0.3 rad per second of age.
	var roll: float = _smoke_roll + SMOKE_TURN_RAD_PER_S * age
	var size: float = SMOKE_SIZE_M * (1.0 + (SMOKE_SCALE - 1.0) * swell)
	_smoke.global_transform = Transform3D(_sprite_basis(camera, roll, size / SMOKE_SIZE_M), at)
	# `setFrameIndex(int(time × fps))` is `% numFrames`: the sheet loops.
	_set_frame(_smoke_material, _art.smoke, int(_time * _art.smoke.fps) % maxi(_art.smoke.frame_count, 1))
	_set_alpha(_smoke_material, sin(age * PI / SMOKE_LIFE_S))


## `SFXUtils.alignObjectPlaneToView` (`SFXUtils.as:30-75`): local +Y along [param axis], local +Z rolled about it until it
## faces [param camera_position], local +X completing a right-handed frame — [TrailQuad]'s own frame.
static func _axial_basis(axis: Vector3, camera_position: Vector3, origin: Vector3) -> Basis:
	var face: Vector3 = camera_position - origin
	face -= axis * face.dot(axis)
	if face.length_squared() <= PARALLEL_EPSILON:
		face = axis.cross(Vector3.UP)
		if face.length_squared() <= PARALLEL_EPSILON:
			face = axis.cross(Vector3.RIGHT)
	face = face.normalized()
	return Basis(axis.cross(face).normalized(), axis, face)


## A frame whose +Z — the quad's face — is [param normal], with the world's up as far as it can be its +Y.
static func _facing_basis(normal: Vector3) -> Basis:
	var up: Vector3 = Vector3.UP
	if absf(normal.dot(up)) > 0.999:
		up = Vector3.FORWARD
	var side: Vector3 = up.cross(normal).normalized()
	return Basis(side, normal.cross(side).normalized(), normal)


## A screen-aligned frame: the camera's own basis rolled [param roll] radians about its view axis and scaled by
## [param size] across — `Sprite3D`'s billboard plus its `rotation`. Without a camera (a headless tool) the world's axes.
static func _sprite_basis(camera: Camera3D, roll: float, size: float) -> Basis:
	var view: Basis = camera.global_basis if camera != null else Basis.IDENTITY
	var rolled: Basis = Basis(view.z, roll) * view
	return Basis(rolled.x * size, rolled.y * size, rolled.z)


## `SFXUtils.calculateAlphaForObject` (`SFXUtils.as:79-95`): `1 − pow(|cos|, power) / divisor`, with `1 − |cos|` for a
## plane seen across, never below 0.
static func _fire_alpha(at: Vector3, camera_position: Vector3, axis: Vector3, across: bool, power: float, divisor: float) -> float:
	var to_camera: Vector3 = camera_position - at
	if to_camera.length_squared() <= PARALLEL_EPSILON:
		return 1.0
	var cosine: float = absf(to_camera.normalized().dot(axis))
	if across:
		cosine = 1.0 - cosine
	return maxf(1.0 - pow(cosine, power) / divisor, 0.0)


static func _set_frame(material: ShaderMaterial, sheet: WeaponAssets.Sheet, index: int) -> void:
	_set_frame_rect(material, sheet.frame_uv(index))


static func _set_frame_rect(material: ShaderMaterial, rect: Rect2) -> void:
	if material != null:
		material.set_shader_parameter(&"frame_uv", Vector4(rect.position.x, rect.position.y, rect.size.x, rect.size.y))


static func _set_alpha(material: ShaderMaterial, alpha: float) -> void:
	if material != null:
		material.set_shader_parameter(&"alpha", clampf(alpha, 0.0, 1.0))
