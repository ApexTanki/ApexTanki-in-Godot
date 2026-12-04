class_name BonusBox
extends Node3D
## One bonus crate falling into a drop zone, animated exactly as the original Flash client animates
## it (docs/DROP_ZONES_SPEC.md §3).
##
## Every number and every stage below is read out of `library.swf`, from the package
## `alternativa.tanks.bonuses`: BattleBonus, FallController, LandingController, SpawnAnimation,
## GroundSpawnRenderer, SpawnFlashRenderer, RemovalAnimation, ParachuteDetachAnimation and
## BonusConst. The classes this file drives — [BonusCrate], [BonusParachute], [BonusCords],
## [BonusPickupEffect], [BonusParachuteRelease], [BonusLightFade] — are the same split the original
## uses, for the same reason: the animations that outlive the bonus have to be objects of their own.
##
## [b]The rig is a pendulum, not a box with a parachute glued on top.[/b] The original hangs
## everything off one invisible pivot that comes straight down over the release point:
##
##     pivot            falls at FALL_SPEED, never moves sideways
##       |  0.5 m       PARACHUTE_OFFSET
##     canopy           its own origin is the rim the cords reach
##       :  4.0 m
##     crate            BONUS_OFFSET (4.5 m) below the pivot
##
## The whole arm is tilted by `angleX` and spun by `angleZ`, so the crate swings under the canopy
## through an arc 4.5 m long while the canopy itself barely moves — which is what makes the fall read
## as a parachute and not as a lift. The swing is `0.1 * sin(t - fallTime)` radians: phased on the
## landing rather than on the launch, so the crate is upright at the exact moment it touches down.
##
## The stages, in the order one crate goes through them:
##
##   spawn (in the air)  canopy, cords and crate appear at the region and fade up over 1 s, and the
##                       pickup trigger is live from the first frame — a bonus can be taken in mid-air
##   fall                [constant FALL_SPEED] down, [constant ANGULAR_SPEED_Z] spin, the swing above
##   touch down          the canopy is released: it sinks, spreads, flattens and fades over 1 s
##   landing             only on a slope: the crate rolls onto the floor's normal at 2.5 rad/s
##   resting             a landed crate stands still — the original does NOT keep turning it
##   warning             from 7 s left, crate and glow breathe once a second
##   removal             the last 3 s of the lifetime dissolve the crate away from the top down
##   pickup              handed to [BonusPickupEffect]: 2 s of rising, turning, flashing and fading
##
## The last two are NOT the original's, which blinks itself out instead; [constant BLINK_SECONDS]
## says what they are and why. The lifetime the clock counts is not the original's either — see
## [constant BonusAssets.SUPPLY_LIFETIME_SECONDS].
##
## spawn (under a ceiling) is the original's other opening: when something is directly above the
## region there is no room for a canopy, so the crate grows out of the ground over 0.2 s and a white
## flash runs over it for 0.5 s before it can be picked up.
##
## [b]The node's own origin is the crate's footprint[/b] — the centre of its bottom face — so
## `global_position.y` is the floor a landed crate stands on, and its basis is the crate's own
## orientation. The crate, the light and the pickup box are children at +[constant
## BonusCrate.HALF_SIZE] on that basis, i.e. at the crate's centre, which is where the model's origin
## is and what every one of the original's rotations turns about. The canopy and the cords are
## [member Node3D.top_level]: they hang from the pivot, not from the crate, and must not inherit its
## tilt.
##
## Everything runs in [method _process], per rendered frame, which is where the original's `render()`
## runs; the subtree therefore opts out of physics interpolation, which would otherwise try to smooth
## transforms that are already written every frame.

## A tank drove into the crate. The field applies the effect; the box frees itself.
signal taken(bonus_type: String)
## The lifetime ran out with nobody on it, and the crate has finished fading away.
signal expired(bonus_type: String)
## The local tank drove into a SERVER-DRIVEN crate ([method set_server_driven]; the gold box, docs/DROP_ZONES_SPEC.md
## "Gold box"). Nothing is decided here: the reference client sends `attempt_to_take_bonus` and waits for the server's
## `take_bonus_by` (client-main BattlefieldModel.as:486-505, :456-480), so the crate stays until [method collect] and its
## trigger stays shut until [method rearm_pickup].
signal touched(bonus_id: String)

# --- The original's constants (Tanki units are centimetres; these are metres) ----------------------

## Half the crate's side — `BonusConst.BONUS_HALF_SIZE` (75).
const HALF_SIZE: float = BonusCrate.HALF_SIZE
## Canopy below the swing's pivot — `BonusConst.PARACHUTE_OFFSET_Z` (50).
const PARACHUTE_OFFSET: float = 0.5
## Crate below the swing's pivot — `BonusConst.BONUS_OFFSET_Z` (450).
const BONUS_OFFSET: float = 4.5
## Descent, metres per second. The original's server passes 150 Tanki units per second to
## `Bonus.spawn()` (BattlefieldModel), and that one number is why a gold box takes its time coming
## down and can be shot at and driven to on the way.
const FALL_SPEED: float = 1.5
## Spin about the vertical, radians per second — `BonusConst.ANGULAR_SPEED_Z`. It runs while the
## crate falls and stops when it lands, exactly as the original's does.
const ANGULAR_SPEED_Z: float = 0.1
## Amplitude of the swing under the canopy, radians — `FallController.MAX_ANGLE_X`.
const SWING_ANGLE: float = 0.1
## ...and its frequency, radians per second — `FallController.ANGLE_X_FREQ`.
const SWING_FREQUENCY: float = 1.0
## Each bonus starts its spin ten degrees further round than the one before, so a map full of them
## does not have every crate facing the same way — `BattleBonus.getStartingAngleZ()`.
const START_ANGLE_STEP: float = deg_to_rad(10.0)
## How fast a crate rolls onto a sloped floor once it has touched down, radians per second —
## `LandingController.ANGULAR_SPEED`.
const LANDING_ANGULAR_SPEED: float = 2.5
## Above this cosine a floor counts as flat and no landing roll is played — `BonusConst.COS_ONE_DEGREE`.
const FLAT_SURFACE_COS: float = 0.99984769515639127
## How long the crate, the canopy and the cords take to fade in at the release —
## `SpawnAnimation.ALPHA_SPEED` of 0.001 per millisecond.
const SPAWN_FADE_SECONDS: float = 1.0
## How long a crate that appears on the ground takes to grow to full size —
## `GroundSpawnRenderer.SCALE_SPEED` of 0.005 per millisecond.
const GROUND_SPAWN_SECONDS: float = 0.2
## The white flash over a crate that appeared on the ground — `SpawnFlashRenderer`'s own key frames,
## in seconds and in additive units over 255.
const SPAWN_FLASH_TIMES: Array[float] = [
	0.0, 0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.35, 0.4, 0.45, 0.5]
const SPAWN_FLASH_VALUES: Array[float] = [
	0.0, 130.05, 255.0, 201.45, 140.25, 104.55, 66.3, 40.8, 25.5, 10.2, 0.0]
## [b]The removal is not the original's.[/b] `RemovalAnimation` blinks the crate over the last 10.4 s
## of its lifetime (`REMOVAL_WARNING_THRESHOLD`) with a `Blinker(500, 22, 12, 0.5, 1, 10)` — a hard
## on/off that closes from 500 ms apart to 22 ms, so it ends as a flicker — and then fades and shrinks
## it away in a second. At the owner's request this project plays two stages of its own instead, over
## the last 7 s:
##
##     7 s left   the crate starts breathing: one slow, smooth pulse a second, crate and glow
##                together, so a player across the map can see the box is on its way out
##     3 s left   the pulse hands over to the dissolve of the `VOiD1 Gaming - Free Dissolve Shader
##                for Unity URP` graph the owner supplied, which eats the crate from the top down
##                and reaches nothing exactly as the lifetime runs out
##
## There is no fade and no shrink at the end: the dissolve is the disappearance. The crate stays
## takeable through both stages, which is the original's rule for a blinking crate — the bonus is
## live until the clock reaches zero, however little of it is left to see.
const BLINK_SECONDS: float = 7.0
## The dissolve's share of that window. 3 s is also the package's own sweep — its "Dissolve Animation
## Default Voronoi" clip takes the cutoff height from 6 to -5 in three seconds.
const DISSOLVE_SECONDS: float = 3.0
## One pulse, in seconds. The pulse window is [constant BLINK_SECONDS] − [constant DISSOLVE_SECONDS]
## = 4 s, an exact multiple of this, so the breathing both begins and ends at full opacity and hands
## over to the dissolve without a step.
const BLINK_PERIOD: float = 1.0
## How far down the pulse dips. The original's Blinker bottoms out at the same 0.5-ish, but slams
## there and back up to 45 times a second by the end; this is one cosine, so the crate breathes
## rather than flickers.
const BLINK_MIN_ALPHA: float = 0.45
## How fast the released canopy keeps sinking — the original passes half the fall speed to
## `ParachuteDetachAnimation`.
const RELEASE_SINK_SPEED: float = FALL_SPEED * 0.5

## The tank's collision layer (player_tank.tscn: collision_layer = 2). The pickup area watches that
## layer and lives on none of its own, so nothing in the map can ever notice it.
const TANK_COLLISION_LAYER: int = 2
## The map's collision layer, for the ray that checks a sloped landing.
const MAP_COLLISION_LAYER: int = 1
## How far that ray looks, in metres — the original's `BIG_VALUE`, cut to something a map can hold.
const GROUND_PROBE_DEPTH: float = 1000.0

enum State {
	## Under the canopy, on the way down.
	FALLING,
	## Down, rolling onto a sloped floor.
	LANDING,
	## Standing on the floor.
	RESTING,
}

var _bonus_type: String = ""
var _state: int = State.RESTING
var _is_finished: bool = false

## Where the crate was released, in world metres — the pivot comes straight down over this.
var _release: Vector3 = Vector3.ZERO
## The floor the zone's ray found under the region.
var _ground_point: Vector3 = Vector3.ZERO
var _ground_normal: Vector3 = Vector3.UP
## Where the crate's bottom face comes to rest. The same as [member _ground_point] on a flat floor;
## on a slope it is the original's corrected contact point (see [method _find_landing_point]).
var _landing_point: Vector3 = Vector3.ZERO

## Seconds since the release.
var _time: float = 0.0
## How long the fall takes, which is also the phase the swing is built around.
var _fall_time: float = 0.0
var _pivot_y: float = 0.0
var _min_pivot_y: float = 0.0
var _angle_x: float = 0.0
var _angle_z: float = 0.0
var _start_angle_z: float = 0.0

## The roll onto a sloped floor: what is left of it, the axis it turns about, the arm from the
## contact point to the crate's centre, and the crate's orientation while it turns.
var _landing_angle_left: float = 0.0
var _landing_axis: Vector3 = Vector3.UP
var _landing_arm: Vector3 = Vector3.ZERO
var _landing_basis: Basis = Basis.IDENTITY

## The fade-in over the first second; NAN once it is done.
var _spawn_fade: float = NAN
## The grow-out-of-the-ground, 0..1, and the flash that follows it; NAN when neither is running.
var _ground_spawn: float = NAN
var _spawn_flash: float = NAN

var _lifetime: float = 0.0
## Seconds of lifetime left. It runs from the RELEASE, not from the landing, because the original's
## `BattleBonus.spawn()` starts the removal clock before the crate has left the region.
var _life_left: float = NAN
## True once the lifetime has run out: the crate can no longer be picked up and its glow is fading.
var _is_removing: bool = false
## True once the slow pulse has handed over to the dissolve.
var _is_dissolving: bool = false

var _crate: BonusCrate = null
var _parachute: BonusParachute = null
var _cords: BonusCords = null
## The crate's glow is two layers (RenderConstants "THE BONUS CRATES' GLOW IS TWO LAYERS"): this fake patch of light on the
## floor, which every crate has and which never depends on a budget, and a real light from the [BonusLightPool] when the
## crate is among those nearest the local tank. The crate owns the fake one and tells the pool what the real one should show.
var _glow: BonusGlowQuad = null
var _glow_color: Color = Color.WHITE
var _glow_range: float = BonusAssets.DEFAULT_LIGHT_RANGE_METERS
## The glow's full energy (BonusAssets.light_energy): what the pool's light shows when nothing is dimming it.
var _glow_energy: float = 1.0
## How much of the glow the crate's own animation leaves, 0..1: the warning pulse and the dissolve take it down with the
## crate and the next [method place_landed] puts it back.
var _glow_factor: float = 1.0
## The floor point the quad lies on (set when the crate is released or put down) and its height, which the glow's reach
## is measured from. A crate not yet released has no glow to show.
var _glow_floor_y: float = 0.0
var _glow_anchored: bool = false
## The Lighting row lets the fake glow show (RenderConstants.BONUS_GLOW_LEVELS).
var _glow_enabled: bool = true
var _area: Area3D = null
var _is_trigger_enabled: bool = false
## The server's id of this crate when the server owns it ([method set_server_driven]); "" for a crate this client
## drops and takes on its own (the four supply kinds, X4).
var _server_bonus_id: String = ""


## Builds a crate of [param bonus_type]. [param spawn_index] is the original's bonus number, which is
## all its starting spin is made of — ten degrees per bonus. Returns null when the kind has no art.
static func create(bonus_type: String, spawn_index: int = 0) -> BonusBox:
	var crate: BonusCrate = BonusCrate.create(bonus_type)
	if crate == null:
		push_warning("BonusBox: no crate model for '%s'" % bonus_type)
		return null
	var box: BonusBox = BonusBox.new()
	box.name = "Bonus_" + bonus_type.validate_node_name()
	box._bonus_type = bonus_type
	box._lifetime = BonusAssets.lifetime_seconds(bonus_type)
	box._start_angle_z = START_ANGLE_STEP * float(spawn_index)
	# Written every rendered frame; interpolating it between physics ticks would fight that.
	box.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF

	box._crate = crate
	crate.position = Vector3(0.0, HALF_SIZE, 0.0)
	box.add_child(crate)

	# The glow: the fake patch on the floor, here, and the real light, which the BonusLightPool lends this crate while it is
	# among the ones nearest the tank (it asks through the get_glow_*() getters below). The GRAPHICS page's Lighting row alone
	# decides both (the original's deferred lighting off): GraphicsSettings.BONUS_GLOW_LEVELS and BONUS_LIGHT_POOL_SIZES.
	# Neither is an effect light, so neither is budgeted, masked or reordered by GraphicsSettings.
	box._glow_color = BonusAssets.light_color(bonus_type)
	box._glow_energy = BonusAssets.light_energy(bonus_type)
	box._glow_range = BonusAssets.light_range(bonus_type)
	box._glow = BonusGlowQuad.create(box._glow_color, box._glow_range)
	box._glow_enabled = GraphicsSettings.BONUS_GLOW_LEVELS[GraphicsSettings.lighting_level()]
	box.add_child(box._glow)

	# The original's trigger is a 1.5 m cube on the crate's own transform and nothing more: no margin,
	# no reach — a tank has to drive into the box itself (`BonusTrigger`).
	box._area = Area3D.new()
	box._area.name = "Pickup"
	box._area.collision_layer = 0
	box._area.collision_mask = 0
	box._area.monitoring = false
	box._area.monitorable = false
	box._area.position = Vector3(0.0, HALF_SIZE, 0.0)
	var shape: CollisionShape3D = CollisionShape3D.new()
	shape.name = "Shape"
	var pickup: BoxShape3D = BoxShape3D.new()
	pickup.size = Vector3(HALF_SIZE, HALF_SIZE, HALF_SIZE) * 2.0
	shape.shape = pickup
	box._area.add_child(shape)
	box.add_child(box._area)
	return box


func _enter_tree() -> void:
	# A candidate for a real light from the pool's next assignment on (no pool, no real light: the fake glow remains).
	BonusLightPool.register_crate(self)


func _exit_tree() -> void:
	BonusLightPool.unregister_crate(self)


func _ready() -> void:
	_area.body_entered.connect(_on_area_body_entered)
	GraphicsSettings.changed.connect(_on_graphics_settings_changed)
	_on_graphics_settings_changed()


# --- Starting a bonus -----------------------------------------------------------------------------


## Releases the crate over [param from_position] onto the floor at [param ground_height], with
## [param ground_normal] the floor's own normal. [param with_parachute] false is the original's
## "there is a ceiling over this region": the crate then grows out of the ground instead of falling.
func begin_fall(from_position: Vector3, ground_height: float, with_parachute: bool,
		ground_normal: Vector3 = Vector3.UP) -> void:
	_ground_normal = ground_normal.normalized() if ground_normal.length_squared() > 0.0 else Vector3.UP
	_ground_point = Vector3(from_position.x, ground_height, from_position.z)
	_release = Vector3(from_position.x, maxf(from_position.y, ground_height), from_position.z)
	_landing_point = _find_landing_point()
	# The fake glow lies where the crate will stand from now on: a falling crate's light only reaches the floor in its
	# last few metres, which _update_glow() follows.
	_anchor_glow(_landing_point)
	# The removal clock starts here, with the crate still up in the region: `BattleBonus.spawn()`
	# calls initRemovalAnimation() before anything has fallen.
	_life_left = _lifetime
	_time = 0.0
	_angle_z = _start_angle_z

	if not with_parachute:
		_spawn_on_ground()
		return
	_fall_time = (_release.y - _landing_point.y - HALF_SIZE) / FALL_SPEED
	if _fall_time <= 0.0:
		# Nothing to fall: the original puts the crate down where it would have landed and leaves it.
		_place_resting(_landing_point)
		_enable_trigger()
		return
	_state = State.FALLING
	_pivot_y = _release.y + BONUS_OFFSET
	_min_pivot_y = _landing_point.y + HALF_SIZE + BONUS_OFFSET
	_angle_x = SWING_ANGLE * sin(SWING_FREQUENCY * -_fall_time)
	_attach_parachute()
	# The original's SpawnAnimation: crate, canopy and cords all come up from nothing together.
	_spawn_fade = 0.0
	_set_rig_alpha(0.0)
	_apply_fall_pose()
	# Live from the first frame — a bonus can be taken out of the air in the original too.
	_enable_trigger()


## Puts the crate straight on the ground with no fall and no opening animation at all — what the dev
## tools ask for when they want a landed box, including one that was already on its way down.
func place_landed(at_position: Vector3, ground_height: float, ground_normal: Vector3 = Vector3.UP) -> void:
	_ground_normal = ground_normal.normalized() if ground_normal.length_squared() > 0.0 else Vector3.UP
	_ground_point = Vector3(at_position.x, ground_height, at_position.z)
	_release = _ground_point
	_landing_point = _ground_point
	_life_left = _lifetime
	_time = 0.0
	_angle_z = _start_angle_z
	# Whatever opening was running is over: the crate is simply standing there, at full size and fully
	# opaque, and its canopy is gone without a release animation.
	_spawn_fade = NAN
	_ground_spawn = NAN
	_spawn_flash = NAN
	_crate.set_uniform_scale(1.0)
	_crate.set_alpha(1.0)
	_crate.set_flash(0.0)
	# The lifetime was just wound back, so a crate that had started breathing or coming apart is whole
	# again and its glow is back at full strength.
	_crate.set_dissolve(0.0)
	_is_dissolving = false
	_glow_factor = 1.0
	_discard_parachute()
	_place_resting(_landing_point)
	_anchor_glow(_landing_point)
	_enable_trigger()


## The original's `initOnGround` plus `GroundSpawnRenderer`: no room for a canopy, so the crate grows
## out of the floor and a white flash runs over it before it can be taken. It stands on the raw point
## the ray found, not on the slid contact point a falling crate aims at — `initOnGround` takes P and
## `initAirborne` takes P1, and only the second one is slid.
func _spawn_on_ground() -> void:
	_place_resting(_ground_point)
	_anchor_glow(_ground_point)
	_ground_spawn = 0.0
	_crate.set_uniform_scale(0.0)
	_crate.set_alpha(0.0)


func _place_resting(at_point: Vector3) -> void:
	_state = State.RESTING
	var tilt: Basis = _ground_tilt()
	_place_crate(at_point + tilt * (Vector3.UP * HALF_SIZE), tilt * Basis(Vector3.UP, _angle_z))


## The rotation that takes the world's up onto the floor's normal — the original's
## `Matrix3.fromAxisAngle(Z_AXIS x normal, acos(normal.z))`. Identity on a flat floor.
func _ground_tilt() -> Basis:
	if _ground_normal.y >= FLAT_SURFACE_COS:
		return Basis.IDENTITY
	var axis: Vector3 = Vector3.UP.cross(_ground_normal)
	if axis.length_squared() <= 0.0:
		return Basis.IDENTITY
	return Basis(axis.normalized(), acos(clampf(_ground_normal.y, -1.0, 1.0)))


## Where the crate's bottom face comes to rest. On a flat floor that is simply the point the ray hit;
## on a slope the original slides the target sideways by `HALF_SIZE / normal.z` along the slope so the
## crate sits flush on it rather than half inside it, and then checks with one more ray down that the
## slide did not push it out over a step (`BattleBonus.initAirborne`).
func _find_landing_point() -> Vector3:
	if _ground_normal.y >= FLAT_SURFACE_COS:
		return _ground_point
	var across: Vector3 = _ground_normal.cross(Vector3.UP)
	if across.length_squared() <= 0.0:
		return _ground_point
	across = across.normalized()
	var down_slope: Vector3 = _ground_normal.cross(across)
	var level: Vector3 = Vector3.UP.cross(across)
	var point: Vector3 = _ground_point - down_slope * (HALF_SIZE / _ground_normal.y)
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state if is_inside_tree() else null
	if space == null:
		return point
	var from: Vector3 = _release - level * HALF_SIZE
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		from, from + Vector3.DOWN * GROUND_PROBE_DEPTH, MAP_COLLISION_LAYER)
	query.hit_back_faces = true
	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty():
		return point
	var hit_y: float = Vector3(hit["position"]).y
	if _ground_point.y < hit_y and hit_y < point.y:
		point += down_slope * (HALF_SIZE / _ground_normal.y * (point.y - hit_y) / (point.y - _ground_point.y))
	return point


func _attach_parachute() -> void:
	_parachute = BonusParachute.create()
	if _parachute == null:
		return
	_parachute.top_level = true
	add_child(_parachute)
	_cords = BonusCords.create()
	if _cords != null:
		add_child(_cords)


# --- Per frame ------------------------------------------------------------------------------------


func _process(delta: float) -> void:
	match _state:
		State.FALLING:
			_step_fall(delta)
		State.LANDING:
			_step_landing(delta)
	_step_spawn_animation(delta)
	_step_lifetime(delta)
	_update_glow()


## `FallController.runBeforePhysicsUpdate`: the pivot comes down at a constant speed, the arm swings
## about it and the whole thing keeps turning, until the pivot reaches the height that puts the crate
## on the floor.
func _step_fall(delta: float) -> void:
	_time += delta
	_pivot_y -= FALL_SPEED * delta
	_angle_x = SWING_ANGLE * sin(SWING_FREQUENCY * (_time - _fall_time))
	_angle_z += ANGULAR_SPEED_Z * delta
	if _pivot_y <= _min_pivot_y:
		_pivot_y = _min_pivot_y
		# The swing is phased so this is already nought; the original sets it anyway, and so does this.
		_angle_x = 0.0
		_apply_fall_pose()
		_touch_ground()
		return
	_apply_fall_pose()


## Where the crate and the canopy are for the current pivot height and the current two angles.
func _apply_fall_pose() -> void:
	var swing: Basis = TankiSpace.to_godot_basis(Vector3(_angle_x, 0.0, _angle_z))
	var hang: Vector3 = swing * Vector3.DOWN
	var pivot: Vector3 = Vector3(_release.x, _pivot_y, _release.z)
	_place_crate(pivot + hang * BONUS_OFFSET, swing)
	if _parachute == null or not is_instance_valid(_parachute):
		return
	_parachute.global_transform = Transform3D(swing, pivot + hang * PARACHUTE_OFFSET)
	if _cords != null and is_instance_valid(_cords):
		_cords.rebuild(_crate.rigid_transform(), _parachute.rigid_transform(), _crate.cord_apex_height())


## `LandingController`: the crate rolls about the point it touched down on until its own floor is the
## ground's, at a fixed angular speed.
func _step_landing(delta: float) -> void:
	var step: float = minf(LANDING_ANGULAR_SPEED * delta, _landing_angle_left)
	_landing_angle_left -= step
	var turn: Basis = Basis(_landing_axis, step)
	_landing_arm = turn * _landing_arm
	_landing_basis = (turn * _landing_basis).orthonormalized()
	_place_crate(_landing_point + _landing_arm, _landing_basis)
	if _landing_angle_left <= 0.0:
		_state = State.RESTING


## Down. The canopy is let go of here whether the floor is flat or not, which is what leaves it
## sinking past a crate that is still rolling onto a slope.
func _touch_ground() -> void:
	_release_parachute()
	if _ground_normal.y >= FLAT_SURFACE_COS:
		_state = State.RESTING
		return
	var axis: Vector3 = Vector3.UP.cross(_ground_normal)
	if axis.length_squared() <= 0.0:
		_state = State.RESTING
		return
	_landing_axis = axis.normalized()
	_landing_angle_left = acos(clampf(_ground_normal.y, -1.0, 1.0))
	_landing_arm = _crate.global_position - _landing_point
	_landing_basis = global_basis.orthonormalized()
	_state = State.LANDING


## `SpawnAnimation`, `GroundSpawnRenderer` and `SpawnFlashRenderer`, which never overlap: a crate
## either fades in under a canopy or grows out of the ground and flashes.
func _step_spawn_animation(delta: float) -> void:
	if not is_nan(_spawn_fade):
		_spawn_fade = minf(_spawn_fade + delta / SPAWN_FADE_SECONDS, 1.0)
		_set_rig_alpha(_spawn_fade)
		if _spawn_fade >= 1.0:
			_spawn_fade = NAN
		return
	if not is_nan(_ground_spawn):
		_ground_spawn = minf(_ground_spawn + delta / GROUND_SPAWN_SECONDS, 1.0)
		_crate.set_uniform_scale(_ground_spawn)
		_crate.set_alpha(_ground_spawn)
		if _ground_spawn >= 1.0:
			_ground_spawn = NAN
			_spawn_flash = 0.0
		return
	if is_nan(_spawn_flash):
		return
	_spawn_flash += delta
	if _spawn_flash >= SPAWN_FLASH_TIMES[SPAWN_FLASH_TIMES.size() - 1]:
		_spawn_flash = NAN
		_crate.set_flash(0.0)
		# Only now: the original enables the trigger at the end of the flash, so a crate that appeared
		# under a tank's tracks is not swallowed before the player has seen it.
		_enable_trigger()
		return
	_crate.set_flash(_sample_spawn_flash(_spawn_flash) / 255.0)


## The key-framed flash of `SpawnFlashRenderer`, linear between frames.
static func _sample_spawn_flash(at_time: float) -> float:
	for frame: int in SPAWN_FLASH_TIMES.size() - 1:
		var from: float = SPAWN_FLASH_TIMES[frame]
		var to: float = SPAWN_FLASH_TIMES[frame + 1]
		if at_time > to:
			continue
		var share: float = 0.0 if to <= from else (at_time - from) / (to - from)
		return lerpf(SPAWN_FLASH_VALUES[frame], SPAWN_FLASH_VALUES[frame + 1], share)
	return 0.0


## The clock, the slow pulse over the last [constant BLINK_SECONDS] of it and the dissolve over the
## last [constant DISSOLVE_SECONDS], which together stand in for the original's blink. Only a tank
## taking the bonus interrupts them.
func _step_lifetime(delta: float) -> void:
	if _is_finished or is_nan(_life_left):
		return
	_life_left -= delta
	if _life_left > BLINK_SECONDS:
		return
	if _life_left > DISSOLVE_SECONDS:
		_step_blink()
		return
	if not _is_dissolving:
		_is_dissolving = true
		# The pulse is phased to land on full opacity, but a frame boundary almost never falls exactly
		# on the handover, so the crate is put back to solid before the dissolve takes over the look.
		_crate.set_alpha(1.0)
	var progress: float = clampf(1.0 - _life_left / DISSOLVE_SECONDS, 0.0, 1.0)
	_crate.set_dissolve(progress)
	# The glow goes out with the crate rather than after it: a box that is three quarters gone must not
	# still be lighting the ground around it at full strength (the fake patch and the pool's light both follow this factor).
	_glow_factor = 1.0 - progress
	if _life_left > 0.0:
		return
	# Nothing is left to see, so there is nothing to play out: the original's `remove()` closes the
	# trigger and hands the glow to its own fade, and then the bonus is gone.
	_begin_removal()
	_finish(false)


## The warning before the dissolve: one cosine a second, taking the crate and its glow down to
## [constant BLINK_MIN_ALPHA] and back. Phased on the START of the window rather than on the frame
## clock, so every crate on the map breathes to its own lifetime instead of to a shared TIME — and so
## the pulse is at full opacity on both the first frame and the last.
func _step_blink() -> void:
	var pulse: float = 0.5 - 0.5 * cos(TAU * (BLINK_SECONDS - _life_left) / BLINK_PERIOD)
	var level: float = lerpf(1.0, BLINK_MIN_ALPHA, pulse)
	_crate.set_alpha(level)
	# The coloured patch the bonus lays on the ground breathes with it; that is most of what makes the
	# warning readable from across a map, where the crate itself is a few pixels.
	_glow_factor = level


## The lifetime is up: the crate can no longer be taken and what is left of the glow starts going out.
## That is the original's `remove()` — the bonus is gone, its animation is not.
func _begin_removal() -> void:
	_is_removing = true
	_life_left = 0.0
	_disable_trigger()
	_fade_glow()


# --- State ----------------------------------------------------------------------------------------


func get_bonus_type() -> String:
	return _bonus_type


func is_landed() -> bool:
	return _state != State.FALLING


func has_parachute() -> bool:
	return _parachute != null and is_instance_valid(_parachute)


## Seconds of lifetime left. Unlike the crate's own state this runs from the release, so a crate that
## is still in the air already has less than its full lifetime.
func get_life_left() -> float:
	return _life_left


## Local extents of the crate model in metres — a 1.5 m cube, which is also the pickup box.
func get_crate_bounds() -> AABB:
	return _crate.mesh.get_aabb() if _crate != null and is_instance_valid(_crate) else AABB()


## Takes the bonus without a tank touching it — the battle screen uses it when the map is unloaded,
## and the tools use it to prove the effect without driving.
func collect() -> void:
	_finish(true)


## Makes this crate the server's (the gold box, DECISIONS X2): a touch by the local tank emits [signal touched] with
## [param bonus_id] instead of taking it, and its lifetime is the server's [param lifetime_seconds] (9 997.75 s:
## BonusesScheduler.java:21) instead of the data file's. Call it right after the release ([method begin_fall]), before
## [method fast_forward].
func set_server_driven(bonus_id: String, lifetime_seconds: float) -> void:
	_server_bonus_id = bonus_id
	if lifetime_seconds > 0.0:
		_lifetime = lifetime_seconds
		if not is_nan(_life_left):
			_life_left = lifetime_seconds


func is_server_driven() -> bool:
	return not _server_bonus_id.is_empty()


func get_server_bonus_id() -> String:
	return _server_bonus_id


## Opens the trigger of a server-driven crate again after its take was refused or went unanswered. The area's monitoring
## was switched off by the touch, so switching it back on reports a tank that is still inside it once more.
func rearm_pickup() -> void:
	if _is_finished or _is_removing or _server_bonus_id.is_empty():
		return
	# A crate still growing out of the ground opens its trigger itself at the end of the flash.
	if not is_nan(_ground_spawn) or not is_nan(_spawn_flash):
		return
	_enable_trigger()


## Plays [param age_seconds] of the crate's life at once — a player who joins after the drop sees the crate where it
## is for everybody else (the server's `ageMs`), where the reference re-drops it from the top (`ParaBonus` ignores its
## `instant` flag, ParaBonus.as:172 — a quirk this port does not copy). A crate whose fall is over is put down with no
## canopy release and no landing roll, as [method place_landed] does.
func fast_forward(age_seconds: float) -> void:
	if age_seconds <= 0.0 or _is_finished:
		return
	if _state == State.FALLING:
		if age_seconds >= _fall_time:
			# Where the fall's spin left it (it stops turning on the ground, FallController / LandingController).
			_angle_z = _start_angle_z + ANGULAR_SPEED_Z * _fall_time
			_discard_parachute()
			_place_resting(_landing_point)
		else:
			_step_fall(age_seconds)
	if not is_nan(_spawn_fade):
		_spawn_fade = minf(_spawn_fade + age_seconds / SPAWN_FADE_SECONDS, 1.0)
		_set_rig_alpha(_spawn_fade)
		if _spawn_fade >= 1.0:
			_spawn_fade = NAN
	elif not is_nan(_ground_spawn) and age_seconds >= GROUND_SPAWN_SECONDS + SPAWN_FLASH_TIMES[SPAWN_FLASH_TIMES.size() - 1]:
		# Grown and flashed already: whole, and takeable.
		_ground_spawn = NAN
		_spawn_flash = NAN
		_crate.set_uniform_scale(1.0)
		_crate.set_alpha(1.0)
		_crate.set_flash(0.0)
		_enable_trigger()
	if not is_nan(_life_left):
		_life_left = maxf(_life_left - age_seconds, 0.001)


## The server says the crate's lifetime is over (`remove_bonus`, BonusesScheduler.java:33-43): it goes the way a crate
## whose own clock ran out goes. A crate already dissolving on this client's clock simply finishes.
func expire_now() -> void:
	if _is_finished:
		return
	_begin_removal()
	_finish(false)


## Takes the crate away at once with no animation — the round finished (the reference client destroys every bonus at
## `battleFinish`, BattlefieldModel.as:519-540). [signal expired] still fires, so its zone hides its icon.
func remove_now() -> void:
	if _is_finished:
		return
	_is_finished = true
	set_process(false)
	_disable_trigger()
	_discard_parachute()
	# The round is over: the patch goes with the crate. Its pool light, if it has one, is let go of when the crate
	# leaves the tree and goes out at the ramp rate (BonusLightPool), so nothing pops.
	if _glow != null and is_instance_valid(_glow):
		_glow.queue_free()
		_glow = null
	expired.emit(_bonus_type)
	queue_free()


## Freezes or resumes the crate — a top-bar dialog over the battle (BattleScreen._set_dialog_open). The
## effects it has already handed to the
## zone (a released canopy, a pickup) run themselves out; they are two seconds at most.
func set_running(running: bool) -> void:
	set_process(running)


# --- Internals ------------------------------------------------------------------------------------


## Puts the node where the crate's bottom face is and turns it the way the crate is turned, so the
## crate, the light and the pickup box — all at +HALF_SIZE on this basis — land on the crate's centre.
func _place_crate(centre: Vector3, orientation: Basis) -> void:
	global_transform = Transform3D(orientation, centre - orientation.y.normalized() * HALF_SIZE)


func _set_rig_alpha(alpha: float) -> void:
	_crate.set_alpha(alpha)
	if _parachute != null and is_instance_valid(_parachute):
		_parachute.set_alpha(alpha)
	if _cords != null and is_instance_valid(_cords):
		_cords.set_alpha(alpha)


## Hands the canopy and its cords to [BonusParachuteRelease], which owns them from here on. The crate
## goes with them so the ropes keep their grip on it — including on a crate that is rising away
## inside a [BonusPickupEffect].
func _release_parachute() -> void:
	if _parachute == null or not is_instance_valid(_parachute):
		_parachute = null
		_cords = null
		return
	var host: Node = get_parent()
	if host == null:
		_parachute.queue_free()
		if _cords != null and is_instance_valid(_cords):
			_cords.queue_free()
	else:
		BonusParachuteRelease.start(host, _parachute, _cords, _crate, RELEASE_SINK_SPEED)
	_parachute = null
	_cords = null


## Throws the canopy away without an animation — only [method place_landed] does this, because a
## crate teleported onto the ground never had a canopy over the place it now stands.
func _discard_parachute() -> void:
	if _parachute != null and is_instance_valid(_parachute):
		_parachute.queue_free()
	if _cords != null and is_instance_valid(_cords):
		_cords.queue_free()
	_parachute = null
	_cords = null


## The crate is going (taken, or its time is up): its glow does not stop, it goes down the original's curve
## ([BonusLightFade]). The crate's slot in the pool, if it holds one, keeps the energy it shows and goes down the same
## curve from there; a crate that holds none fades only the fake patch. No light is made here, so the touch is never the
## moment a light first appears.
func _fade_glow() -> void:
	if _glow == null or not is_instance_valid(_glow):
		return
	var _had_light: bool = BonusLightPool.hand_to_fade(self)
	var host: Node = get_parent()
	if host != null:
		BonusLightFade.start(host, _glow)
	else:
		_glow.queue_free()
	_glow = null


## Lays the fake glow on the floor at [param floor_point], turned to the floor's normal.
func _anchor_glow(floor_point: Vector3) -> void:
	if _glow == null or not is_instance_valid(_glow) or not is_inside_tree():
		return
	_glow.place(floor_point, _ground_tilt())
	_glow_floor_y = floor_point.y
	_glow_anchored = true
	_update_glow()


## How much of the fake glow shows now: nothing while the crate is still up out of its light's reach, then it comes in over
## the last [member _glow_range] metres of the fall — where a real light of this range would begin to reach the floor — times
## the crate's own animation (the warning pulse and the dissolve). Whether the pool holds a real light on this crate changes
## none of it: that light reaches only the tanks and the crates (RenderConstants.BONUS_LIGHT_CULL_MASK), never the floor, so
## the patch is the floor's whole glow for every crate, lit or not, and a light ramping in or out moves nothing on the ground.
func _update_glow() -> void:
	if _glow == null or not is_instance_valid(_glow):
		return
	if not _glow_enabled or not _glow_anchored:
		_glow.set_glow(0.0)
		return
	var above_floor: float = maxf(get_glow_position().y - _glow_floor_y - HALF_SIZE, 0.0)
	var reach: float = clampf(1.0 - above_floor / _glow_range, 0.0, 1.0)
	_glow.set_glow(reach * reach * (3.0 - 2.0 * reach) * _glow_factor)


func _on_graphics_settings_changed() -> void:
	_glow_enabled = GraphicsSettings.BONUS_GLOW_LEVELS[GraphicsSettings.lighting_level()]
	_update_glow()


# --- What the BonusLightPool asks (RenderConstants "THE BONUS CRATES' GLOW IS TWO LAYERS") ----------------


## True while a real light on this crate would light something: the crate has been released or put down, is not finished
## or going, and is within its light's range of the floor (a crate still high under its canopy would light only air).
func is_glow_live() -> bool:
	if not _glow_anchored or _is_finished or _is_removing or not is_inside_tree():
		return false
	return get_glow_position().y - _glow_floor_y < _glow_range


## Where the light would sit: the crate's centre, as the old per-crate light did.
func get_glow_position() -> Vector3:
	return global_transform * Vector3(0.0, HALF_SIZE, 0.0)


## The energy a real light on this crate shows right now: its full energy times the animation's factor.
func get_glow_energy() -> float:
	return _glow_energy * _glow_factor


## The crate's full glow energy (BonusAssets.light_energy): what a pool light shows at a glow factor of 1.
func get_glow_full_energy() -> float:
	return _glow_energy


## The light's colour (BonusAssets.light_color) and range (BonusAssets.light_range, metres).
func get_glow_color() -> Color:
	return _glow_color


func get_glow_range() -> float:
	return _glow_range


## The fake patch on the floor (null once it has been handed to the pickup's fade, or when the round took the crate away).
func get_glow_quad() -> BonusGlowQuad:
	return _glow if _glow != null and is_instance_valid(_glow) else null


func _enable_trigger() -> void:
	if _is_trigger_enabled or _is_finished:
		return
	_is_trigger_enabled = true
	_area.collision_mask = TANK_COLLISION_LAYER
	_area.monitoring = true


func _disable_trigger() -> void:
	_is_trigger_enabled = false
	_area.collision_mask = 0
	# Deferred because the one caller that matters is _finish() reached from body_entered, and Godot
	# refuses to flip `monitoring` while the area is emitting.
	_area.set_deferred(&"monitoring", false)


func _finish(was_taken: bool) -> void:
	if _is_finished:
		return
	_is_finished = true
	set_process(false)
	_disable_trigger()
	var host: Node = get_parent()
	if was_taken:
		# `BattleBonus.pickup()`, in its own order: the canopy is let go of first, then the crate is
		# handed to the pickup animation, then the bonus destroys itself.
		_release_parachute()
		if host != null and _crate != null and is_instance_valid(_crate):
			BonusPickupEffect.start(host, _crate)
			_crate = null
		_fade_glow()
		taken.emit(_bonus_type)
	else:
		_release_parachute()
		expired.emit(_bonus_type)
	queue_free()


## Tanks are the only things on the mask, and since another player's tank moves (`battle.tank.state`,
## docs/BATTLE_SPEC.md §4.7) they are not all OURS: a crate is picked up here, on this client, by the
## local tank alone, because the effect it applies (a supply boost, the gold box's payout) is this
## player's.
## A [RemoteTank] driving through a crate would otherwise take it and hand its effect to the local
## player. Beyond that, the guard is against a second overlap on the frame the box is already freeing
## itself.
##
## A server-driven crate (the gold box) is not taken here: the touch is reported ([signal touched]) and the trigger shut
## until the server answers — the reference client does the same, removing the crate from the tank's collision group
## so it asks once (`considerCollision`, ParaBonus.as:403-445) — and only the server's `battle.bonus.taken` takes it.
func _on_area_body_entered(body: Node3D) -> void:
	if _is_finished or _is_removing:
		return
	if body is RemoteTank:
		return
	if not _server_bonus_id.is_empty():
		_disable_trigger()
		touched.emit(_server_bonus_id)
		return
	_finish(true)
