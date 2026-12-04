class_name WeaponLight
extends OmniLight3D
## One effect's light: an [OmniLight3D] that plays a single `sfx_data.json` animation and frees itself
## (docs/WEAPONS_SPEC.md §2.8, §3.3-§3.4). Smoky fires two of them per shot — a 250 ms muzzle flash
## 0.9 → 0 and a 900 ms explosion 1 → 0 (SmokySFXModel.as:131-152); a stream weapon holds one looping
## at the muzzle for as long as the trigger is (FlamethrowerSFXModel.as:96-110).
##
## The port of `models/sfx/AnimatedLightEffect` (`:35-92`) over `models/sfx/LightAnimation`, plus
## whichever position provider the caller used:
##   * `MuzzlePositionProvider` (`models/sfx/MuzzlePositionProvider.as:33-40`) re-derives the light's
##     place from the turret's matrix every frame, so a muzzle light follows a turning turret — that
##     is [param follow] and [param follow_offset] here;
##   * `StaticObject3DPositionProvider` leaves it where the shot landed — that is [param world_point];
##   * `CollisionObject3DPositionProvider` (FlamethrowerSFXModel.as:105-107) re-derives a point down
##     the stream every frame — that is [method place_at], called by whoever owns the light.
##
## Playback is `LightAnimation` exactly (`:60-88`, `:115-132`): the current time becomes a fractional
## keyframe index, and intensity, both attenuation radii and the colour are lerped between the two
## neighbouring keyframes — colour per channel in 0..1 space and truncated back to 8 bits, as
## `lerpColor` does (`:46-58`). A `"keyframes"` list is played when the animation carries one and the
## flat `_from` / `_to` keys are a two-keyframe curve when it does not, so the two paths are one path.
##
## Three ways to start one, which are the three ways the original does (`AnimatedLightEffect.init`,
## `initFromTime` and the `looped` flag, `:35-49`):
##   * [method play] — once, for the curve's own length (`init`, `:37`: `getLiveTime()`);
##   * [method play_over] — once, the curve time-warped onto a lifetime the caller picks
##     (`initFromTime`; the railgun's charge light plays its 600 ms `_muzzle` curve over the 1200 ms
##     charge, RailgunSFXModel.as:122);
##   * [method play_loop] — repeated until [method stop] (`looped`, `:70-73`; isida's beam lights,
##     HealingGunGraphicEffect.as:275). A stream weapon's own light class, `StreamLightEffect`, adds a
##     start curve before the loop, a ±loopTime/8 jitter on every lap and a 250 ms fade on stop
##     (`:15`, `:42-45`, `:74-86`); that is the stream family's to layer on top of this.
##
## One light per shot, not one per weapon. The original keeps a single light per *model class*, which
## is why the whole battle shares one freeze light (FreezeSFXModel.as:53-54) and every railgun of a
## skin shares one charge light (RailgunSFXModel.as:115-118). Those are two of the four bugs
## per-tank ownership fixes for free (docs/WEAPONS_SPEC.md §2.1).
##
## `AnimatedLightEffect` also dims the light past `0.75 × DEFAULT_MAX_DISTANCE` (`:16`, `:48`,
## `:83-88`). `DEFAULT_MAX_DISTANCE` is 99 999 centimetres, so the fade begins at 750 m and the light
## vanishes at 1000 m — further than any map is wide. It is not ported: reproducing it would cost a
## distance test per frame for an effect that can never reach it.

## The keys [method play] reads out of an animation [Dictionary]. The table that fills them is
## `WeaponLights`; the shape is `sfx_data.json`'s own keyframe fields (`models/sfx/LightAnimation.as`
## :13-18) converted to metres and [Color], as the full `"keyframes"` list and, beside it, flattened
## to the first and last frame for the callers written before the list existed.
const KEY_DURATION_MS: StringName = &"duration_ms"
const KEY_KEYFRAMES: StringName = &"keyframes"
const KEY_INTENSITY_FROM: StringName = &"intensity_from"
const KEY_INTENSITY_TO: StringName = &"intensity_to"
const KEY_ATTENUATION_BEGIN_FROM: StringName = &"attenuation_begin_from"
const KEY_ATTENUATION_BEGIN_TO: StringName = &"attenuation_begin_to"
const KEY_ATTENUATION_END_FROM: StringName = &"attenuation_end_from"
const KEY_ATTENUATION_END_TO: StringName = &"attenuation_end_to"
const KEY_COLOR: StringName = &"color"
## The keys of one entry of `"keyframes"` — `LightAnimation`'s five vectors (`:13-18`), one entry
## per keyframe instead of one vector per field.
const KEY_TIME_MS: StringName = &"time_ms"
const KEY_INTENSITY: StringName = &"intensity"
const KEY_ATTENUATION_BEGIN: StringName = &"attenuation_begin"
const KEY_ATTENUATION_END: StringName = &"attenuation_end"

## Below this a one-shot animation has no length to interpolate over and the light is dropped at
## once. One millisecond, because every duration in `sfx_data.json` is an integer count of them. A
## looping light is exempt: a single-keyframe row (twins' `_shot`) has a length of 0 and is meant to
## be held.
const MIN_DURATION_MS: int = 1
## An [member OmniLight3D.omni_range] can never be zero or the light is not drawn at all; a keyframe
## whose `attenuationEnd` collapses to nothing (smoky's muzzle ends at 0.02 m) still has to draw. One
## centimetre is an **assumption**: the source has no floor, because Alternativa's light is defined
## by its two radii and not by a range.
const MIN_RANGE_METRES: float = 0.01
## Guard rails on the derived [member OmniLight3D.omni_attenuation] exponent, so a degenerate pair of
## attenuation radii cannot produce 0 — a light with no falloff at all — or a number large enough to
## collapse the light to a point. Both bounds are an **assumption**; nothing real comes near either,
## since smoky's widest pair maps to 0.76 and its narrowest to 0.50.
const MIN_ATTENUATION: float = 0.1
const MAX_ATTENUATION: float = 8.0
## `0xFF`, the scale `lerpColor` takes each channel through (LightAnimation.as:48-56): channel ÷ 255
## into 0..1, lerp, × 255 and truncate to an int.
const CHANNEL_MAX: float = 255.0
## Passed as the lifetime by [method play] and [method play_loop] to mean "the curve's own length" —
## `AnimatedLightEffect.init`'s `getLiveTime()` (:37). Any negative would do; no source number.
const OWN_LENGTH_MS: int = -1
## How often a light the Lighting row holds dark is still written, milliseconds ([method _writes_this_frame]); it was
## also the interval of the far-light culling, which was removed on 2026-11-05.
const DARK_WRITE_INTERVAL_MS: float = 200.0

## Milliseconds elapsed — `AnimatedLightEffect.currentTime` (:21).
var _elapsed_ms: float = 0.0
## `AnimatedLightEffect.timeToLive` (:22): the curve's own length for [method play], the caller's for
## [method play_over], and the lap length for [method play_loop].
var _duration_ms: float = 0.0
## `LightAnimation.getLiveTime()` (:183-186) — the last keyframe's time. Equal to [member _duration_ms]
## unless [method play_over] stretched the curve, in which case `_curve_ms / _duration_ms` is the
## time scale `updateByTime` applies (:153-158).
var _curve_ms: float = 0.0
## `AnimatedLightEffect.looped` (:23): wrap at the end instead of dying.
var _looping: bool = false
## `LightAnimation`'s five parallel vectors (:13-18), one entry per keyframe. Times in milliseconds,
## radii in metres (the table has already divided the centimetres by 100).
var _times: PackedFloat64Array = PackedFloat64Array()
var _intensities: PackedFloat64Array = PackedFloat64Array()
var _begins: PackedFloat64Array = PackedFloat64Array()
var _ends: PackedFloat64Array = PackedFloat64Array()
var _colors: PackedColorArray = PackedColorArray()
## Where the light stands when nothing is followed, world metres.
var _point: Vector3 = Vector3.ZERO
## The node the light is welded to, or null. A muzzle light follows the turret.
var _follow: Node3D = null
## The offset from [member _follow], in that node's own space — the muzzle marker for a muzzle light.
var _follow_offset: Vector3 = Vector3.ZERO
## True once a follower was given, so a looping light can tell "never had one" from "lost it".
var _had_follow: bool = false
## Milliseconds since a dark light was last written ([constant DARK_WRITE_INTERVAL_MS]).
var _dark_ms: float = 0.0


## Plays one animation once under [param parent] and returns the node, or null when the dictionary
## has no usable duration. [param follow] welds the light to a node — it then stands at
## `follow.global_transform * follow_offset` every frame, which is what `MuzzlePositionProvider` does
## with the turret's matrix — and null leaves it at [param world_point]. The light lives exactly the
## curve's length, `AnimatedLightEffect.init` (:35-38), and frees itself.
static func play(parent: Node3D, animation: Dictionary, world_point: Vector3, follow: Node3D,
		follow_offset: Vector3) -> WeaponLight:
	return _spawn(parent, animation, OWN_LENGTH_MS, false, world_point, follow, follow_offset)


## [method play] with the curve time-warped onto [param lifetime_ms] instead of its own length —
## `AnimatedLightEffect.initFromTime` (:39-49) driving `LightAnimation.updateByTime` with a
## `timeToLive` of its own (:151-159). A 600 ms curve asked to last 1200 ms plays every keyframe at
## twice its time; the railgun's charge light is that call (RailgunSFXModel.as:113-125). Null for a
## lifetime under [constant MIN_DURATION_MS].
static func play_over(parent: Node3D, animation: Dictionary, lifetime_ms: int, world_point: Vector3,
		follow: Node3D, follow_offset: Vector3) -> WeaponLight:
	return _spawn(parent, animation, lifetime_ms, false, world_point, follow, follow_offset)


## Plays the curve again and again until [method stop] — `AnimatedLightEffect` with `looped` set
## (:45, :68-73): the clock wraps with `currentTime % timeToLive` at the end of each lap. Built for
## the stream weapons' five-keyframe `_shot` flicker and isida's `_loop` / `_beam` pulses; a
## single-keyframe row (a length of 0) is held as it is, which is what the original's `x % 0` came
## to. The light rides [param follow] at [param follow_offset]; with no follower the offset is the
## world point itself, and [method place_at] moves it later. Never frees itself while its follower
## lives — the caller that started it stops it — but does stop on its own if the follower is freed
## from under it, because nothing else would.
static func play_loop(parent: Node3D, animation: Dictionary, follow: Node3D,
		follow_offset: Vector3) -> WeaponLight:
	return _spawn(parent, animation, OWN_LENGTH_MS, true, follow_offset, follow, follow_offset)


## Ends the light now — a looping one because the trigger was released, a one-shot before its time
## (`AnimatedLightEffect.kill`, :101-104, which is what the railgun does to a charge light when the
## shot goes off, RailgunSFXModel.as:115-118). Safe to call twice.
func stop() -> void:
	set_process(false)
	if not is_queued_for_deletion():
		queue_free()


## Moves the light to [param world_point] and drops its follower, if it had one — the per-frame
## repositioning `CollisionObject3DPositionProvider.updateObjectPosition` does for the stream's
## second light (FlamethrowerSFXModel.as:105-107: half way down the stream, clipped to the first
## wall within 1500 cm = 15 m). The caller computes the point; this only takes it.
func place_at(world_point: Vector3) -> void:
	_follow = null
	_point = world_point
	_place()


## How long the animation runs, milliseconds — the lifetime, which for [method play] is the caller's
## `duration_ms` and `LightAnimation.getLiveTime()` (:183-186) on the other side, and for
## [method play_loop] the length of one lap.
func duration_ms() -> int:
	return int(roundf(_duration_ms))


func _process(delta: float) -> void:
	if _looping and _had_follow and not is_instance_valid(_follow):
		stop()
		return
	# The order is `AnimatedLightEffect.play` (:65-78): write the state for the current time, place
	# the light, THEN advance the clock and decide whether it lives.
	if _writes_this_frame(delta):
		_apply_at(_elapsed_ms)
		_place()
	_elapsed_ms += delta * 1000.0
	if _elapsed_ms > _duration_ms:
		if _looping:
			# `currentTime = currentTime % timeToLive` (:72). A lap of 0 ms is a held frame.
			_elapsed_ms = fmod(_elapsed_ms, _duration_ms) if _duration_ms > 0.0 else 0.0
		else:
			# `alive = false` (:76): the frame written above is the last one drawn.
			stop()


## Whether this frame writes the light's state. A lit light is written every frame. A light the Lighting row holds
## dark (GraphicsSettings.register_effect_light(): over the budget, or too far away, its cull mask is 0) lights
## nothing, yet every write to its range or its place makes the renderer pair it again with every mesh around it;
## with a few dozen shots in the air that was script and culling time spent on lights nobody sees. A dark light
## is therefore written only every [constant DARK_WRITE_INTERVAL_MS], which keeps it where the far-light culling
## expects to find it, and again every frame from the frame it is lit. Its clock runs on either way.
func _writes_this_frame(delta: float) -> bool:
	if light_cull_mask != 0:
		_dark_ms = 0.0
		return true
	_dark_ms += delta * 1000.0
	if _dark_ms < DARK_WRITE_INTERVAL_MS:
		return false
	_dark_ms = 0.0
	return true


# --- Construction ------------------------------------------------------------------------------


## The one constructor behind the three `play*` entry points. [param lifetime_ms] negative means the
## curve's own length. Null, with a warning, when the animation is empty or a one-shot has no time to
## play over.
static func _spawn(parent: Node3D, animation: Dictionary, lifetime_ms: int, looping: bool,
		world_point: Vector3, follow: Node3D, follow_offset: Vector3) -> WeaponLight:
	if parent == null or animation.is_empty():
		return null

	var light: WeaponLight = WeaponLight.new()
	light.name = "WeaponLight"
	light._load_keyframes(animation)
	if light._times.is_empty():
		push_warning("WeaponLight: animation carries no keyframes and no duration; nothing played.")
		light.free()
		return null
	light._curve_ms = light._times[light._times.size() - 1]
	light._duration_ms = float(lifetime_ms) if lifetime_ms >= 0 else light._curve_ms
	light._looping = looping
	if not looping and light._duration_ms < float(MIN_DURATION_MS):
		# A one-shot with nothing to play over. A single-keyframe row is meant for `play_loop`.
		push_warning("WeaponLight: one-shot animation has no duration; nothing played.")
		light.free()
		return null
	light._point = world_point
	if is_instance_valid(follow):
		light._follow = follow
		light._had_follow = true
	light._follow_offset = follow_offset

	# No shadow map on any effect light (SFXUtils.as:85 sets `useShadowMap = false` on the sprites
	# and `AnimatedLightEffect` never turns one on) — until the GRAPHICS page's Lighting Ultra, which
	# GraphicsSettings.register_effect_light() below owns, like whether the light lights at all.
	light.shadow_enabled = false
	# `layers` is the LIGHT's own render layer, the one every weapon effect draws on.
	# `light_cull_mask` — what the light illuminates — is deliberately left at every layer, or the
	# flash would not light the tank that fired it.
	light.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	# Driven per rendered frame, so it must not also be interpolated between physics ticks.
	light.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	parent.add_child(light)
	# A shot light: switched off below Lighting Medium, budgeted at Medium, shadowed at Ultra.
	GraphicsSettings.register_effect_light(light, true)
	light._apply_at(0.0)
	light._place()
	return light


## Fills the five keyframe vectors from [param animation]: from its `"keyframes"` list when it has
## one, otherwise from the flat `_from` / `_to` keys as a two-keyframe curve over `duration_ms` — the
## same shape, so [method _apply_at] never needs to know which it got. A malformed entry is skipped
## rather than guessed at; a malformed colour is white, a fallback and not a number from anywhere.
func _load_keyframes(animation: Dictionary) -> void:
	var listed: Variant = animation.get(KEY_KEYFRAMES)
	if listed is Array:
		for entry: Variant in listed:
			if not (entry is Dictionary):
				continue
			var frame: Dictionary = entry
			_push_keyframe(float(frame.get(KEY_TIME_MS, 0)), float(frame.get(KEY_INTENSITY, 0.0)),
				float(frame.get(KEY_ATTENUATION_BEGIN, 0.0)),
				float(frame.get(KEY_ATTENUATION_END, MIN_RANGE_METRES)), _color_of(frame.get(KEY_COLOR)))
	if not _times.is_empty():
		return
	var duration: int = int(animation.get(KEY_DURATION_MS, 0))
	if duration < MIN_DURATION_MS and not animation.has(KEY_INTENSITY_FROM):
		return
	var flat_colour: Color = _color_of(animation.get(KEY_COLOR))
	_push_keyframe(0.0, float(animation.get(KEY_INTENSITY_FROM, 0.0)),
		float(animation.get(KEY_ATTENUATION_BEGIN_FROM, 0.0)),
		float(animation.get(KEY_ATTENUATION_END_FROM, MIN_RANGE_METRES)), flat_colour)
	_push_keyframe(float(duration), float(animation.get(KEY_INTENSITY_TO, 0.0)),
		float(animation.get(KEY_ATTENUATION_BEGIN_TO, 0.0)),
		float(animation.get(KEY_ATTENUATION_END_TO, MIN_RANGE_METRES)), flat_colour)


## Appends one keyframe to the five vectors — `LightAnimation`'s constructor loop (:31-40), one
## record at a time.
func _push_keyframe(time_ms: float, intensity: float, begin_metres: float, end_metres: float,
		colour: Color) -> void:
	_times.append(time_ms)
	_intensities.append(intensity)
	_begins.append(begin_metres)
	_ends.append(end_metres)
	_colors.append(colour)


## A [Color] out of an animation field, or white when the field is not one. `lerpColor`
## interpolates per channel in 0..1 space (LightAnimation.as:46-58), so the table hands over a
## [Color] and not the source's packed 0xRRGGBB.
static func _color_of(value: Variant) -> Color:
	if typeof(value) == TYPE_COLOR:
		return value
	return Color.WHITE


# --- Playback ----------------------------------------------------------------------------------


## Writes the light's state for [param time_ms] milliseconds into the animation —
## `LightAnimation.updateByTime` (:151-160): the clock is scaled by `time[last] / timeToLive` when
## the caller gave a lifetime of its own, turned into a fractional keyframe index, and the two
## neighbouring keyframes are lerped.
func _apply_at(time_ms: float) -> void:
	if _times.is_empty():
		# Only reachable on a node built without `_spawn`; there is nothing to play.
		return
	var scale: float = 1.0
	if _duration_ms > 0.0:
		scale = _curve_ms / _duration_ms
	_apply_frame(_frame_at(time_ms * scale))


## `LightAnimation.getFrameByTime` (:60-88): the fractional index of [param time_ms] among the
## keyframes — `i + (t - time[i]) / (time[i + 1] - time[i])` inside the interval that holds it, the
## last index once the time is past the last keyframe, and 0 when no interval matched.
func _frame_at(time_ms: float) -> float:
	var count: int = _times.size()
	if count == 0:
		return 0.0
	if time_ms < _times[count - 1]:
		for i: int in range(count - 1):
			var start: float = _times[i]
			var finish: float = _times[i + 1]
			if time_ms >= start and time_ms < finish:
				return float(i) + (time_ms - start) / (finish - start)
		return 0.0
	return float(count - 1)


## `LightAnimation.updateOmniLight` (:115-132): floor and ceiling of [param frame] pick the two
## keyframes, both clamped to the last one (`limitFrame`, :93-96), and the fraction between them
## lerps every field.
func _apply_frame(frame: float) -> void:
	var from_index: int = _limit_frame(int(floorf(frame)))
	var to_index: int = _limit_frame(int(ceilf(frame)))
	var share: float = frame - float(from_index)
	light_energy = lerpf(_intensities[from_index], _intensities[to_index], share)
	light_color = _lerp_color(_colors[from_index], _colors[to_index], share)
	var attenuation_begin: float = lerpf(_begins[from_index], _begins[to_index], share)
	var attenuation_end: float = lerpf(_ends[from_index], _ends[to_index], share)
	omni_range = maxf(attenuation_end, MIN_RANGE_METRES)
	omni_attenuation = _attenuation_exponent(attenuation_begin, omni_range)


## `LightAnimation.limitFrame` (:93-96): an index past the end is the last keyframe. The floor of a
## non-negative frame is never below 0, so the lower clamp only guards a caller's arithmetic.
func _limit_frame(index: int) -> int:
	return clampi(index, 0, _times.size() - 1)


## `LightAnimation.lerpColor` (:46-58), channel by channel: each 8-bit channel ÷ 255 into 0..1,
## `a + (b − a) × share`, × 255 and truncated to an int — the source assigns the product to an `int`,
## which truncates, so a channel half way between two keyframes lands one step below where rounding
## would put it (a keyframe's own colour survives the round trip exactly: `(c ÷ 255) × 255` is `c`
## again for every `c` in 0..255 in double precision). The same arithmetic in the same order gives
## the same 8-bit result.
static func _lerp_color(from: Color, to: Color, share: float) -> Color:
	return Color8(_lerp_channel(from.r8, to.r8, share), _lerp_channel(from.g8, to.g8, share),
		_lerp_channel(from.b8, to.b8, share))


static func _lerp_channel(from8: int, to8: int, share: float) -> int:
	return int(lerpf(float(from8) / CHANNEL_MAX, float(to8) / CHANNEL_MAX, share) * CHANNEL_MAX)


## Where the light is this frame. Welded to [member _follow] it is the follower's own transform
## applied to the offset — `turretMatrix.transformVector(localPosition, globalPosition)`
## (MuzzlePositionProvider.as:35-39) — and otherwise the fixed world point.
func _place() -> void:
	if not is_inside_tree():
		return
	if is_instance_valid(_follow) and _follow.is_inside_tree():
		global_position = _follow.global_transform * _follow_offset
		return
	global_position = _point


## Alternativa's `attenuationBegin` / `attenuationEnd` pair mapped onto Godot's single
## [member OmniLight3D.omni_attenuation] exponent.
##
## **This is a semantic equivalence, not verified parity.** Alternativa's engine ships as a closed
## SWC, so its exact falloff between the two radii cannot be read — only its documented shape, which
## is full brightness out to `attenuationBegin` and nothing left at `attenuationEnd`
## (docs/WEAPONS_SPEC.md §3.4). Godot has no hold radius at all: its omni light falls as
## `(1 − d / range)^attenuation`, so an exact hold is impossible whatever exponent is chosen.
##
## The exponent picked here is the one that puts Godot's half-brightness distance where
## Alternativa's is — the midpoint of `[begin, end]`, since the original's ramp between the two
## radii is linear:
##
##     (1 − half / end)^a = 0.5,  half = (begin + end) / 2
##     a = ln(0.5) / ln((end − begin) / (2 × end))
##
## With `begin = 0` that is exactly 1.0, Godot's own linear falloff, which is the right answer when
## there is no hold radius to honour. Smoky's muzzle light (1.00 → 5.00 m) maps to 0.76: flatter than
## linear, so the light holds out further, which is what a hold radius means.
static func _attenuation_exponent(begin_metres: float, end_metres: float) -> float:
	if end_metres <= 0.0:
		return 1.0
	var hold: float = clampf(begin_metres / end_metres, 0.0, 1.0)
	var base: float = (1.0 - hold) * 0.5
	if base <= 0.0 or base >= 1.0:
		return 1.0
	return clampf(log(0.5) / log(base), MIN_ATTENUATION, MAX_ATTENUATION)
