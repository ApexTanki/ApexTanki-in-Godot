class_name BonusParachuteRelease
extends Node3D
## The canopy letting go of a crate (docs/DROP_ZONES_SPEC.md §3).
##
## `alternativa.tanks.bonuses.ParachuteDetachAnimation`, unchanged: over one second the canopy fades
## out while it keeps sinking at half the crate's fall speed, spreads by a quarter across and
## flattens by a third down — a canopy settling onto the ground rather than one switched off. The
## cords fade with it and keep their grip on the crate the whole way, so a crate taken in mid-air
## drags its ropes up with it.
##
## It runs as a node of its own for the same reason the pickup does: in the original the bonus is
## already gone by the time this plays, both when it landed and when a tank took it out of the air.

## Seconds the fade takes — `ALPHA_SPEED` of 0.001 per millisecond.
const FADE_SECONDS: float = 1.0
## How much the canopy widens per second — `XY_SCALE_SPEED` (1/4000 per millisecond).
const SPREAD_PER_SECOND: float = 0.25
## …and how much it flattens — `Z_SCALE_SPEED` (1/3000 per millisecond).
const FLATTEN_PER_SECOND: float = 1.0 / 3.0

var _parachute: BonusParachute = null
var _cords: BonusCords = null
## The crate the cords still hang from; freed independently, hence the validity check every frame.
var _crate: BonusCrate = null
## How fast the canopy keeps sinking, in metres per second — the original passes half the fall speed.
var _sink_speed: float = 0.0


## Plays the release under [param parent]. [param crate] may be null, and the cords then simply stop
## being redrawn — which is what happens when the crate itself has already been freed.
static func start(parent: Node, parachute: BonusParachute, cords: BonusCords, crate: BonusCrate,
		sink_speed: float) -> BonusParachuteRelease:
	var release: BonusParachuteRelease = BonusParachuteRelease.new()
	release.name = "ParachuteRelease"
	release._parachute = parachute
	release._cords = cords
	release._crate = crate
	release._sink_speed = sink_speed
	release.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	parent.add_child(release)
	parachute.reparent(release, true)
	if cords != null:
		cords.reparent(release, true)
	return release


func _process(delta: float) -> void:
	if not is_instance_valid(_parachute):
		queue_free()
		return
	var alpha: float = _parachute.get_alpha() - delta / FADE_SECONDS
	if alpha <= 0.0:
		queue_free()
		return
	_parachute.set_alpha(alpha)
	_parachute.global_position -= Vector3.UP * (_sink_speed * delta)
	_parachute.add_scale_xy(SPREAD_PER_SECOND * delta)
	_parachute.add_scale_z(-FLATTEN_PER_SECOND * delta)
	if _cords == null or not is_instance_valid(_cords):
		return
	_cords.set_alpha(alpha)
	if is_instance_valid(_crate):
		_cords.rebuild(_crate.rigid_transform(), _parachute.rigid_transform(), _crate.cord_apex_height())
