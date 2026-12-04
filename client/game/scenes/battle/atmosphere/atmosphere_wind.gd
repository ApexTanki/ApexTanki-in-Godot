class_name AtmosphereWind
extends RefCounted
## The ONE wind of the Halloween atmosphere: ash, snow, flames, smoke, clouds and the sound all read it, so they
## cannot disagree about where the air is going.
##
## It is published as the global shader parameter [constant GLOBAL_NAME] (a vec4: xyz = the horizontal wind in
## m/s, w = the gust 0..1), written once per frame by [method publish]. Every atmosphere shader declares
## `global uniform vec4 atmosphere_wind;` and reads it there, so no material has to be updated one by one. The
## script-side consumers (the existing snow, the cloud scroll, the audio) call [method velocity] / [method gust]
## with the same clock.
##
## The curve is deterministic — a sum of incommensurate sines, no RNG, like WinterBlizzard's gust — so a replay is
## identical and nothing is seeded. The heading wanders a few degrees with the gusts, as a real wind does.

const GLOBAL_NAME: StringName = &"atmosphere_wind"
## How far the heading wanders either side of the mean, degrees, at a full gust.
const HEADING_WANDER_DEG: float = 9.0
## A full gust raises the speed by this fraction of the mean.
const GUST_SPEED_GAIN: float = 1.1

## Whether the global shader parameter has been declared in this process.
static var _declared: bool = false

var _heading_rad: float = 0.0
var _speed: float = 3.0
var _gust_amount: float = 0.5
var _period: float = 9.0
var _clock: float = 0.0
var _current: Vector3 = Vector3.ZERO
var _gust: float = 0.0


func configure(config: AtmosphereConfig) -> void:
	_heading_rad = deg_to_rad(config.wind_heading_deg)
	_speed = config.wind_speed
	_gust_amount = config.wind_gust
	_period = config.wind_gust_period
	_clock = 0.0
	ensure_global()
	_evaluate()


## Declares the global shader parameter if this process has not yet. Idempotent. A shader that uses it must not compile
## before this has run, so the controller calls it before it builds a single material. (RenderingServer's list of globals
## is editor-only, so the declaration is remembered here instead.)
static func ensure_global() -> void:
	if _declared:
		return
	RenderingServer.global_shader_parameter_add(GLOBAL_NAME, RenderingServer.GLOBAL_VAR_TYPE_VEC4, Vector4(0.0, 0.0, 0.0, 0.0))
	_declared = true


## Advances the clock and returns the new wind. Called once a frame by the controller.
func advance(delta: float) -> Vector3:
	_clock += delta
	_evaluate()
	return _current


## Writes the current wind to the global shader parameter.
func publish() -> void:
	RenderingServer.global_shader_parameter_set(GLOBAL_NAME, Vector4(_current.x, _current.y, _current.z, _gust))


## Leaves the parameter calm, for teardown, so the next map does not start in the last one's gale.
static func publish_calm() -> void:
	if _declared:
		RenderingServer.global_shader_parameter_set(GLOBAL_NAME, Vector4(0.0, 0.0, 0.0, 0.0))


## The wind now: horizontal, m/s.
func velocity() -> Vector3:
	return _current


## The gust now, 0..1.
func gust() -> float:
	return _gust


## The horizontal unit direction the wind blows along now.
func direction() -> Vector3:
	var flat: Vector3 = Vector3(_current.x, 0.0, _current.z)
	return flat.normalized() if flat.length_squared() > 0.0001 else Vector3(sin(_heading_rad), 0.0, -cos(_heading_rad))


## Seconds since configure(): the one clock every consumer shares.
func clock() -> float:
	return _clock


func _evaluate() -> void:
	var tau_over_period: float = TAU / maxf(_period, 0.1)
	# Three incommensurate sines, mapped to 0..1, then squared so gusts are shorter and sharper than the lulls.
	var raw: float = 0.5 + 0.5 * (0.55 * sin(_clock * tau_over_period) + 0.30 * sin(_clock * tau_over_period * 2.71 + 1.3)
		+ 0.15 * sin(_clock * tau_over_period * 7.9 + 0.4))
	_gust = pow(clampf(raw, 0.0, 1.0), 1.7) * _gust_amount
	var heading: float = _heading_rad + deg_to_rad(HEADING_WANDER_DEG) * (_gust - _gust_amount * 0.35) \
		+ deg_to_rad(4.0) * sin(_clock * 0.093)
	var speed: float = _speed * (0.8 + GUST_SPEED_GAIN * _gust)
	_current = Vector3(sin(heading), 0.0, -cos(heading)) * speed
