class_name StormWeather
extends Node3D
## StormWeather - the rain, the lightning and the sound of a STORM battle.
##
## Only the STORM theme switches this on; every other theme leaves the node idle and
## silent, and BattleScreen is the one place that decides (_apply_storm_weather()).
##
## Three things happen here, and they are deliberately kept in one node because they are
## one weather event:
##
## * THE RAIN follows the camera. The emitter is a flat box parked RAIN_HEIGHT above
##   whatever the player is looking through, and the particles are emitted in WORLD space
##   (local_coords = false) so the drops already in the air keep falling where they were
##   when the camera moves. Emitting in local space would drag the whole downpour
##   sideways with the tank, which reads as the world sliding rather than the camera
##   moving.
##
## * THE LIGHTNING flashes the sun as well as the environment. The pack's own script only
##   raised Environment energy, which brightens the picture but casts nothing; driving the
##   DirectionalLight3D at the same time is what throws the hard, shadow-casting flash
##   across the map that makes a strike read as a strike.
##
## * THE THUNDER arrives LATE, by the distance the strike was struck at divided by the
##   speed of sound. That one line is most of why this reads as weather rather than as an
##   effect: a near strike cracks almost on the flash, a far one rumbles seconds later,
##   and the sample and the volume are picked from the same distance.
##
## The rain and the thunder play on the Weather bus (SettingsStore.WEATHER_BUS_NAME), which is
## what the settings dialog's Weather sound slider turns up and down. The bus is set in _ready() and
## not in the .tscn: the editor has no Weather bus (it is built in code), and a player whose bus does
## not exist reads back 'Master', so an editor save would silently drop a bus written there.
##
## Physics interpolation is off on this subtree: the rain box is written in _process on
## rendered frames, and an interpolated parent would draw it a frame behind
## (docs/FRAME_RATE.md, and the same rule PlayerTank's camera arm follows).

## How far above the camera the emitter box sits. High enough that a drop is already at
## speed by the time it enters frame, low enough not to waste particles overhead.
const RAIN_HEIGHT: float = 13.0
## Half-extents of the emitter box. Wider than the camera can see, so turning on the spot
## never shows an edge where the rain stops.
const RAIN_EXTENTS: Vector3 = Vector3(17.0, 0.5, 17.0)
const RAIN_AMOUNT_FULL: int = 3000
## What the count drops to when the player has turned particles down.
const RAIN_AMOUNT_LOW: int = 800
const RAIN_LIFETIME: float = 1.5

## The splash-back: the same drops, tiny, thrown up off the ground under the camera.
const SPLASH_AMOUNT_FULL: int = 600
const SPLASH_AMOUNT_LOW: int = 150
const SPLASH_LIFETIME: float = 0.42
const SPLASH_EXTENTS: Vector3 = Vector3(7.0, 0.05, 7.0)
## How far down to look for the ground the splashes sit on.
const GROUND_PROBE_DEPTH: float = 60.0

const SPEED_OF_SOUND_MPS: float = 343.0
## A strike is placed somewhere in this range and everything else follows from it: the
## delay before the thunder, which sample plays, how loud it is and how bright the flash.
const STRIKE_DISTANCE_MIN_M: float = 180.0
const STRIKE_DISTANCE_MAX_M: float = 2200.0
const STRIKE_DELAY_MIN_SECONDS: float = 5.0
const STRIKE_DELAY_MAX_SECONDS: float = 17.0

## Added to the sun at the peak of the closest possible strike. Enough to throw a hard shadow
## across the map; not so much that the storm reads as noon for a tenth of a second.
const FLASH_SUN_GAIN: float = 3.1
## Added to the environment at that peak, and deliberately small. Scaling the background up
## just makes the storm sky a brighter version of itself, which reads as the clouds clearing
## rather than as lightning; the sun above is what a strike is actually seen by.
const FLASH_ENV_GAIN: float = 0.55

const RAIN_VOLUME_DB: float = -9.0
## Below this the fade is treated as silence; linear_to_db(0) is -inf.
const MIN_AUDIBLE_LINEAR: float = 0.0001
const SILENT_DB: float = -80.0
const RAIN_FADE_SECONDS: float = 1.6
const THUNDER_NEAR_VOLUME_DB: float = -2.0

## Lightning is a spark, not sunlight: the flash pulls the sun toward this cold white as it
## brightens, which is most of what separates a strike from someone turning the sun up.
const FLASH_COLOR: Color = Color(0.82, 0.88, 1.0)

@onready var _rain: GPUParticles3D = %Rain
## The terrain the drops stop on. follow_camera_enabled keeps it under the player, so a
## drop dies where it lands instead of falling through the map - and nothing falls inside
## a tunnel or under a bridge, because the field takes the topmost surface.
@onready var _ground_field: GPUParticlesCollisionHeightField3D = %Ground
@onready var _splash: GPUParticles3D = %Splash
@onready var _rain_audio: AudioStreamPlayer = %RainAudio
@onready var _thunder_audio: AudioStreamPlayer = %ThunderAudio

@export var thunder_near: AudioStream = null
@export var thunder_mid: AudioStream = null
@export var thunder_far: AudioStream = null

var _environment: Environment = null
var _sun: DirectionalLight3D = null

## The values the theme left behind, captured once. Every flash is applied on top of these
## and restored to them, so a strike can never ratchet the map's own lighting up or down.
var _base_sun_energy: float = 1.0
var _base_sun_color: Color = Color.WHITE
var _base_background_energy: float = 1.0
var _base_ambient_energy: float = 1.0
var _base_captured: bool = false
## The flash level last written (0 = the map's own light), and a GRAPHICS change that arrived while a
## strike was lighting the map, to be taken into the base levels once it has faded.
var _flash_level: float = 0.0
var _recapture_after_flash: bool = false

var _active: bool = false
## Guards the strike loop, which is a coroutine and outlives any single frame.
var _storm_running: bool = false
var _ground_y: float = 0.0
var _ground_probe_left: float = 0.0
var _ground_found: bool = false
## Whether the quality setting allows splashes at all. _follow_camera() then only decides
## whether there is ground under the player to put them on.
var _splash_allowed: bool = false
## Bodies the ground probe must look straight through - the player's own tank, which the
## camera sits directly above and which would otherwise collect every splash on its roof.
var _ground_probe_exclude: Array[RID] = []


func _ready() -> void:
	set_process(false)
	_rain.emitting = false
	_splash.emitting = false
	_rain_audio.bus = SettingsStore.WEATHER_BUS_NAME
	_thunder_audio.bus = SettingsStore.WEATHER_BUS_NAME
	GraphicsSettings.changed.connect(_on_graphics_settings_changed)


## Called once by BattleScreen with the environment the theme has already been applied to.
## Capturing the base levels here rather than at the first strike is what keeps a flash
## that lands mid-load from freezing the map at a wrong brightness.
## [param ground_exclude] is what the splash probe must ignore: the player's own tank, which
## the camera hangs directly above.
func setup(environment: Environment, sun: DirectionalLight3D, ground_exclude: Array[RID] = []) -> void:
	_environment = environment
	_sun = sun
	_ground_probe_exclude = ground_exclude
	_capture_base_levels()


## The whole switch. STORM turns it on, every other theme leaves it off.
func set_storm_active(active: bool) -> void:
	if _active == active:
		return
	_active = active
	set_process(active)

	if not active:
		_rain.emitting = false
		_splash.emitting = false
		_fade_rain_audio(false)
		_restore_base_levels()
		return

	_apply_quality()
	_follow_camera()
	# Pre-warmed, so the first frame of the battle is already raining rather than showing
	# an empty sky that fills in over the next second and a half.
	_rain.preprocess = RAIN_LIFETIME
	_rain.emitting = true
	_splash.emitting = true
	_fade_rain_audio(true)
	if not _storm_running:
		_storm_running = true
		_strike_loop()


func _process(_delta: float) -> void:
	_ground_probe_left -= _delta
	_follow_camera()


# --- rain ------------------------------------------------------------------

## Parks the emitter above the camera and the splashes on the ground beneath it. Only the
## position is copied: rain falls the same way whichever way the player is looking, so
## taking the camera's rotation would tilt the whole downpour with the turret.
func _follow_camera() -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return
	var eye: Vector3 = camera.global_position
	_rain.global_position = eye + Vector3(0.0, RAIN_HEIGHT, 0.0)

	if _splash_allowed and _ground_probe_left <= 0.0:
		_ground_found = _probe_ground(eye)
		_ground_probe_left = 0.10
	if _splash_allowed and _ground_found:
		_splash.visible = true
		_splash.global_position = Vector3(eye.x, _ground_y, eye.z)
	else:
		# Nothing under the camera (over a pit, or the map has not settled yet): better no
		# splashes than a sheet of them hanging in mid-air.
		_splash.visible = false


## One ray straight down from the camera per rendered frame. Cheap, and it keeps the
## splashes on the ground the player is actually over rather than on the tank's own Y,
## which is wrong the moment the camera swings out over a slope.
func _probe_ground(eye: Vector3) -> bool:
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space == null:
		return false
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		eye, eye + Vector3(0.0, -GROUND_PROBE_DEPTH, 0.0))
	query.collide_with_areas = false
	# Not the tanks' weapon-hit volumes (PlayerTank.TANK_HIT_LAYER): the excluded own tank's would catch the splashes.
	query.collision_mask = 0xFFFFFFFF & ~PlayerTank.TANK_HIT_LAYER
	query.exclude = _ground_probe_exclude
	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty():
		return false
	_ground_y = (hit["position"] as Vector3).y + 0.04
	return true


## Particle counts follow the player's own particle setting rather than a storm-specific
## option: someone who turned particles down did so to get frames back, and a downpour is
## the heaviest particle system in the game.
func _apply_quality() -> void:
	var full: bool = GraphicsSettings.soft_particles_enabled()
	# The chromatic rain of the old Particles Ultra level is gone with that level (2026-10-05): the shader's
	# `chromatic_enabled` stays at its default, off.
	_rain.amount = RAIN_AMOUNT_FULL if full else RAIN_AMOUNT_LOW
	_splash.amount = SPLASH_AMOUNT_FULL if full else SPLASH_AMOUNT_LOW
	# Splashes follow the same setting as the rain, not the shader one: they are drawn with
	# the very material the drops are, so a storm that keeps its rain and loses its splashes
	# would be turning half an effect off on a setting that does not govern it.
	_splash_allowed = full
	# The heightfield re-renders the terrain beneath the player as it follows the camera.
	# It is what stops drops at the ground and keeps them out of tunnels, and it is also
	# the most expensive part of the downpour, so it goes with the particle setting.
	_ground_field.visible = full


# --- lightning and thunder --------------------------------------------------

## A GRAPHICS change re-lights the map — Lighting Off hides the sun and raises the ambient
## (GraphicsSettings._apply_ambient_energy()), On gives it back — so the levels a strike returns to are
## taken again, or every later strike would restore the light of the setting before. Deferred: this
## node connects before the battle screen, whose own handler is the one that applies the change to
## the Environment. A change during a strike waits for it to fade (_set_flash()).
func _on_graphics_settings_changed() -> void:
	if _flash_level > 0.0:
		_recapture_after_flash = true
		return
	_capture_base_levels.call_deferred()


func _capture_base_levels() -> void:
	if _environment == null or _sun == null:
		return
	_base_sun_energy = _sun.light_energy
	_base_sun_color = _sun.light_color
	_base_background_energy = _environment.background_energy_multiplier
	_base_ambient_energy = _environment.ambient_light_energy
	_base_captured = true


func _restore_base_levels() -> void:
	if not _base_captured:
		return
	if is_instance_valid(_sun):
		_sun.light_energy = _base_sun_energy
		_sun.light_color = _base_sun_color
	if _environment != null:
		_environment.background_energy_multiplier = _base_background_energy
		_environment.ambient_light_energy = _base_ambient_energy


## Fires one strike at [param distance_m] instead of waiting for the loop to draw its own.
## For the dev tools only (tools/ui_shot.gd --strike): a lightning flash lasts a couple of
## hundredths of a second and arrives on a random timer, so it is otherwise unphotographable.
## Returns once the flash has fully faded.
func strike_now(distance_m: float) -> void:
	if not _active:
		push_warning("StormWeather: strike_now() while the storm is off; ignored.")
		return
	var distance: float = clampf(distance_m, STRIKE_DISTANCE_MIN_M, STRIKE_DISTANCE_MAX_M)
	var nearness: float = 1.0 - clampf(
		(distance - STRIKE_DISTANCE_MIN_M) / (STRIKE_DISTANCE_MAX_M - STRIKE_DISTANCE_MIN_M), 0.0, 1.0)
	_schedule_thunder(distance, nearness)
	await _flash(0.22 + 0.78 * nearness * nearness)
	if not is_instance_valid(self) or not is_inside_tree():
		return


## Holds the flash at its peak so a single frame can be captured of it. Dev tools only;
## the storm's own strikes never sit still like this. Call release_flash() after.
func hold_flash(level: float) -> void:
	_set_flash(clampf(level, 0.0, 1.0))


func release_flash() -> void:
	_restore_base_levels()


## True when the rain is actually up and running. The dev tools assert on it.
func is_raining() -> bool:
	return _active and _rain.emitting


## What the storm is actually doing, for tools/ui_shot.gd --storm-report. A PNG shows the
## rain and a held flash; it can never show whether the rain is audible, whether the
## splashes found ground, or when the thunder is due, and those are most of the storm.
func report_lines() -> PackedStringArray:
	var camera: Camera3D = get_viewport().get_camera_3d()
	var grounded: bool = camera != null and _probe_ground(camera.global_position)
	return PackedStringArray([
		"raining=%s" % is_raining(),
		"drops=%d emitting=%s" % [_rain.amount, _rain.emitting],
		"splashes=%d emitting=%s visible=%s allowed=%s ground=%s" % [_splash.amount,
			_splash.emitting, _splash.visible, _splash_allowed, grounded],
		"ground collider=%s" % _ground_field.visible,
		"rain audio playing=%s volume=%.1f dB bus=%s stream=%s" % [_rain_audio.playing,
			_rain_audio.volume_db, _rain_audio.bus, "yes" if _rain_audio.stream != null else "MISSING"],
		"thunder samples near=%s mid=%s far=%s" % [thunder_near != null, thunder_mid != null,
			thunder_far != null],
		"thunder lag %.1f s at %d m … %.1f s at %d m" % [
			STRIKE_DISTANCE_MIN_M / SPEED_OF_SOUND_MPS, STRIKE_DISTANCE_MIN_M,
			STRIKE_DISTANCE_MAX_M / SPEED_OF_SOUND_MPS, STRIKE_DISTANCE_MAX_M],
	])


## Runs for as long as the storm does. Each pass waits, strikes, and goes round again.
func _strike_loop() -> void:
	while true:
		await get_tree().create_timer(randf_range(STRIKE_DELAY_MIN_SECONDS, STRIKE_DELAY_MAX_SECONDS)).timeout
		if not is_instance_valid(self) or not is_inside_tree():
			return
		if not _active:
			_storm_running = false
			return
		await _strike()
		if not is_instance_valid(self) or not is_inside_tree():
			return


## One strike. The distance is drawn first and everything else is derived from it, which
## is what keeps the flash, the delay, the sample and the volume telling the same story.
func _strike() -> void:
	var distance: float = randf_range(STRIKE_DISTANCE_MIN_M, STRIKE_DISTANCE_MAX_M)
	# 0 at the far end of the range, 1 at the near end.
	var nearness: float = 1.0 - clampf(
		(distance - STRIKE_DISTANCE_MIN_M) / (STRIKE_DISTANCE_MAX_M - STRIKE_DISTANCE_MIN_M), 0.0, 1.0)
	# Inverse-square-ish: a strike twice as far is a good deal more than twice as dim.
	var brightness: float = 0.22 + 0.78 * nearness * nearness

	_schedule_thunder(distance, nearness)
	await _flash(brightness)
	if not is_instance_valid(self) or not is_inside_tree():
		return


## Light travels; sound does not. The thunder is fired on its own timer so the flash is
## never held up waiting for it, and a strike can flash while the previous one is still
## rolling in - which is exactly what a storm sounds like.
func _schedule_thunder(distance: float, nearness: float) -> void:
	var delay: float = distance / SPEED_OF_SOUND_MPS
	var stream: AudioStream = thunder_far
	if distance < 500.0:
		stream = thunder_near
	elif distance < 1200.0:
		stream = thunder_mid
	if stream == null:
		return
	# Distance already shaped the sample choice; this is the trim between them.
	var volume_db: float = THUNDER_NEAR_VOLUME_DB - (1.0 - nearness) * 14.0
	_play_thunder_after(delay, stream, volume_db)


func _play_thunder_after(delay: float, stream: AudioStream, volume_db: float) -> void:
	await get_tree().create_timer(delay).timeout
	if not is_instance_valid(self) or not is_inside_tree() or not _active:
		return
	_thunder_audio.stream = stream
	_thunder_audio.volume_db = volume_db
	_thunder_audio.play()


## Lightning stutters: a strike is one to four bursts a few hundredths apart, then a
## smooth fall back to the map's own light. The sun is driven with the environment so the
## flash casts real shadows instead of just washing the picture out.
func _flash(brightness: float) -> void:
	if not _base_captured:
		return
	var bursts: int = randi_range(1, 4)
	for i: int in bursts:
		var level: float = brightness * randf_range(0.6, 1.0)
		_set_flash(level)
		await get_tree().create_timer(randf_range(0.02, 0.08)).timeout
		if not is_instance_valid(self) or not is_inside_tree() or not _active:
			_restore_base_levels()
			return
		if i < bursts - 1:
			_set_flash(level * randf_range(0.05, 0.25))
			await get_tree().create_timer(randf_range(0.05, 0.15)).timeout
			if not is_instance_valid(self) or not is_inside_tree() or not _active:
				_restore_base_levels()
				return
		else:
			var tween: Tween = create_tween()
			tween.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			tween.tween_method(_set_flash, level, 0.0, randf_range(0.35, 0.9))
			await tween.finished
			if not is_instance_valid(self) or not is_inside_tree():
				return
	_restore_base_levels()


## [param level] is 0 for the map's own light and 1 for the peak of the nearest strike.
func _set_flash(level: float) -> void:
	if not _base_captured:
		return
	if is_instance_valid(_sun):
		_sun.light_energy = _base_sun_energy + level * FLASH_SUN_GAIN
		# Toward the spark's own cold white as it brightens, and all the way back to the
		# map's own sun colour at level 0.
		_sun.light_color = _base_sun_color.lerp(FLASH_COLOR, clampf(level, 0.0, 1.0))
	if _environment != null:
		_environment.background_energy_multiplier = _base_background_energy + level * FLASH_ENV_GAIN
		_environment.ambient_light_energy = _base_ambient_energy + level * FLASH_ENV_GAIN * 0.8
	_flash_level = level
	if level <= 0.0 and _recapture_after_flash:
		# The strike has faded onto the levels from before the change: let GraphicsSettings put the
		# current setting on top of them again, then take those as the base.
		_recapture_after_flash = false
		if _environment != null:
			GraphicsSettings.apply_to_environment(_environment, _sun if is_instance_valid(_sun) else null)
		_capture_base_levels()


# --- rain sound -------------------------------------------------------------

## Faded rather than cut, because a downpour that starts and stops on a frame is the one
## thing that gives an ambience away as a loop.
##
## The fade runs on LINEAR amplitude and is converted to dB at the end, not the other way
## round. Tweening volume_db straight from silence is a fade that is inaudible for most of
## its length and then arrives all at once, because decibels are logarithmic: half way
## through a -80 → -9 dB ramp the sound is still 45 dB down, which is nothing.
func _fade_rain_audio(on: bool) -> void:
	var target: float = db_to_linear(RAIN_VOLUME_DB) if on else 0.0
	var from: float = db_to_linear(_rain_audio.volume_db) if _rain_audio.playing else 0.0
	if on and not _rain_audio.playing:
		_rain_audio.volume_db = SILENT_DB
		_rain_audio.play()
	var tween: Tween = create_tween()
	tween.tween_method(_set_rain_gain, from, target, RAIN_FADE_SECONDS)
	if not on:
		tween.tween_callback(_rain_audio.stop)


func _set_rain_gain(linear_gain: float) -> void:
	_rain_audio.volume_db = linear_to_db(maxf(linear_gain, MIN_AUDIBLE_LINEAR))
