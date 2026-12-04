class_name BonusPickupEffect
extends Node3D
## What a crate does after a tank has driven into it (docs/DROP_ZONES_SPEC.md §3).
##
## `alternativa.tanks.bonuses.BonusPickupAnimation`, unchanged: over two seconds the crate rises,
## keeps turning, flashes white and fades out. Every number below is the original's.
##
##   0.0 s   the crate leaves the bonus and starts climbing at 3.3 m/s, turning at 2.2 rad/s
##   0.3 s   the white flash has reached 204/255 and starts coming back down
##   0.3 s   the crate begins to fade, and the climb and the turn have started slowing
##   2.0 s   alpha and the flash are both nought and the crate is freed
##
## Both the climb and the turn are `speed * remaining / 2 s + speed * 0.1`, so they end at a tenth of
## what they began at rather than at a stop: the crate is still drifting up when it disappears.
##
## This is a node of its own because the original's bonus is destroyed the moment it is picked up —
## `BattleBonus.pickup()` hands the mesh to this animation and calls `destroy()` on itself — and the
## drop zone counts on exactly that: the crate is out of the world and the zone can schedule the next
## one while this is still playing.

## The whole animation, in seconds — `PICKUP_ANIMATION_TIME`.
const DURATION: float = 2.0
## How long the white flash takes to reach its peak — `FLASH_DURATION`.
const FLASH_DURATION: float = 0.3
## …and how long it then takes to fall back to nothing, which is also how long the fade takes.
const ALPHA_DURATION: float = DURATION - FLASH_DURATION
## Peak of the flash, 0..1 — `MAX_ADDITIVE_VALUE` (204) over 255.
const MAX_FLASH: float = 204.0 / 255.0
## Climb at the start of the animation, in metres per second — `UP_SPEED` (300 Tanki units).
const UP_SPEED: float = 3.0
## Turn at the start of the animation, in radians per second — `ANGLE_SPEED`.
const ANGLE_SPEED: float = 2.0

var _crate: BonusCrate = null
## Seconds left, counted down from [constant DURATION] exactly as the original counts milliseconds.
var _remaining: float = DURATION
var _flash: float = 0.0


## Takes [param crate] out of the bonus and plays the pickup on it under [param parent]. The crate
## keeps the pose it had, so the animation starts from wherever the tank caught it — on the ground or
## still under its parachute.
static func start(parent: Node, crate: BonusCrate) -> BonusPickupEffect:
	var effect: BonusPickupEffect = BonusPickupEffect.new()
	effect.name = "BonusPickup"
	effect._crate = crate
	# Driven per rendered frame, so it must not be interpolated between physics ticks as well.
	effect.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	parent.add_child(effect)
	crate.reparent(effect, true)
	crate.set_flash(0.0)
	return effect


func _process(delta: float) -> void:
	if _remaining <= 0.0 or not is_instance_valid(_crate):
		queue_free()
		return
	var share: float = _remaining / DURATION
	# The original adds world +Z and turns about world Z, on top of whatever pose the crate landed
	# in, which is why this is a global move and an outer rotation rather than a local one.
	_crate.global_position += Vector3.UP * ((UP_SPEED * share + UP_SPEED * 0.1) * delta)
	_crate.global_basis = Basis(Vector3.UP, (ANGLE_SPEED * share + ANGLE_SPEED * 0.1) * delta) * _crate.global_basis
	if _remaining > ALPHA_DURATION:
		_flash = minf(_flash + MAX_FLASH / FLASH_DURATION * delta, MAX_FLASH)
	else:
		_flash = maxf(_flash - MAX_FLASH / ALPHA_DURATION * delta, 0.0)
	_crate.set_flash(_flash)
	if _remaining < ALPHA_DURATION:
		_crate.set_alpha(_remaining / ALPHA_DURATION)
	_remaining -= delta


## The crate this effect is carrying — the released parachute's cords still hang from it.
func get_crate() -> BonusCrate:
	return _crate
