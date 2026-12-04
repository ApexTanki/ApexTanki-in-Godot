class_name WinterBlizzard
extends Node3D
## A cinematic blizzard for the WINTER NIGHT look (docs/BATTLE_WEATHER_SPEC.md §2).
##
## [b]Owner content, not a port.[/b] There is no blizzard, no snowfall and no weather particle of
## any kind in the Tanki reference on this machine — winter is a texture set and a colour grade, the
## same as autumn's or storm's, and nothing in `alternativa.tanks` ever spawns a particle system for
## it. This is new, requested directly by the owner (2026-09-20) after they pointed at a Unity VFX
## asset ("Snow VFX" by Luke Peek) whose top-tier preset is named "Cinematic Blizzard" — the name
## this file's doc comments borrow because it says exactly what was asked for. The asset itself
## cannot be used (Unity `ParticleSystem`s and shaders do not exist in Godot); what follows is this
## project's own build of the same idea.
##
## [b]Only WINTER NIGHT switches it on.[/b] Not plain WINTER — a daylight snow map already reads as
## winter from its own geometry and colour grade, and a blizzard in broad daylight looks like static
## on the screen rather than weather. `BattleScreen._apply_winter_blizzard()` is the only caller,
## gated on `battle_theme() == MapEnvironment.THEME_WINTER and battle_night()` — precisely the
## combination the "Winter Night" entry [CreateBattleDialog] added to the theme picker on the same
## day produces, so this is the payoff of that entry.
##
## [b]THE STORM COVERS THE WHOLE MAP AND FOLLOWS NOBODY[/b] (owner's instruction, 2026-09-20,
## correcting the first three builds of this node — the same correction they had already made to
## [AutumnLeaves], in the same words: *"it renders around the player rather than over the whole
## map"*). The first version parked every layer on the camera, the way [StormWeather] parks its
## rain. That is right for rain and wrong for this, and the reason is the one the leaf fall's own
## header gives: rain is a wall you stand inside, with no vantage point from which you can see it
## end, while snow is sparse enough to count — so a travelling box is visible AS a box, and anyone
## looking across the map sees clear sky over the far half of it.
##
## So the two layers that ARE the storm are sized to the map's own collision bounds
## ([method MapData.ground_bounds]), parked at their centre once in [method setup], and never moved
## again. Their count comes from the map's AREA ([constant FLAKES_PER_SQUARE_METRE]), not from a
## fixed number, so a bigger map gets more snow rather than thinner snow.
##
## [b]THREE LAYERS, because depth is most of what "cinematic" means here.[/b] A single field of
## identical flakes reads as confetti however many of them there are; what a real blizzard has is
## strata that move at different speeds and sizes:
##
##   [member _snow]  MAP-WIDE. The field — the storm itself, a wind-driven flurry through a
##                   [constant SNOW_BAND_M] band standing on the map floor, its flakes stretched
##                   along their own travel
##                   ([constant GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY]) so
##                   wind-blown snow smears the way it does in life.
##   [member _drift] MAP-WIDE. The low fast sheets — near-horizontal snow driven at 7-15 m/s through
##                   a shallower band low in the air. This is the layer that says "blizzard" rather
##                   than "snowfall".
##   [member _near]  ON THE CAMERA, and the only one. A dozen big, slow, soft flakes right at the
##                   lens, plain Z-billboarded so they stay round: the film trick of a few
##                   out-of-focus near-lens flakes drifting past while the storm goes on behind
##                   them. It is a LENS effect, in the same family as a lens flare — it has no
##                   position on the map to be wrong about, and at a dozen particles there is no box
##                   for anyone to see.
##
## [b]What going map-wide cost, stated plainly:[/b] [member _drift] used to be ground SPINDRIFT,
## placed on whatever surface a downward raycast found under the camera. That cannot be map-wide —
## one ray answers for one point, and a thin sheet parked at the map's lowest collision geometry
## would be eleven metres underground on Garadoki, whose collision floor sits at y −6 while its
## drivable surface is around y +6. Rather than keep one camera-following layer after the owner
## rejected exactly that, the layer was rebuilt as low fast sheets in a band of their own. The ray
## probe, its depth constant and the tank-exclusion list it needed are gone with it.
##
## All three share `assets/shaders/snow_particles.gdshader`; what separates them is its uniforms.
##
## [b]The storm breathes.[/b] [method _gust_at] is three incommensurate sines — no RNG, so a replay
## is identical and nothing has to be seeded — and every frame its value drives the process shader's
## wind speed and flutter, the draw shader's own `gust` uniform (flakes thicken and brighten a
## little in a gust) and a little extra fog. A blizzard that blows at one constant rate is the other
## half of why particles read as an effect rather than as weather. This, and the whiteout, are the
## only reasons the node still has a [method _process] at all.
##
## [b]The whiteout[/b] raises `Environment.fog_density` and pulls `fog_light_color` toward a cold
## pale blue, captured and restored the way [StormWeather] captures and restores the sun before a
## flash. Two differences from a strike: it is a steady state eased in over
## [constant WHITEOUT_FADE_SECONDS] rather than a burst, and it has a FLOOR
## ([constant WHITEOUT_MIN_DENSITY]) as well as a multiplier, because a clear-sky winter map can
## author so little fog that a multiplier alone leaves the blizzard with no depth haze at all.
##
## [b]What this deliberately does NOT do[/b], both of them things [StormWeather] does:
##
##   * [b]no particle collision.[/b] Rain needs a heightfield so its splashes land on the real
##     ground and stay out of tunnels. Snow here is atmosphere: the field fades out over its own
##     long lifetime, and the shader's soft-particle fade is what keeps flakes from cutting hard
##     edges into geometry — far cheaper than a second follow-camera heightfield next to the
##     storm's, and a heightfield could not follow a map-wide emitter anyway.
##   * [b]no lightning, no thunder, no audio of its own.[/b] A blizzard has no bolt to time a sound
##     to, and the owner's own `winter.mp3` bed (docs/BATTLE_AUDIO_SPEC.md) already carries what a
##     winter night should sound like.

# --- the map-wide layers --------------------------------------------------------------------------

## Flakes per square metre of map floor, counting the field and the sheets together — the one number
## that decides how heavy the storm looks, and the only honest way to say "less snow".
##
## [b]Set by the owner's correction, 2026-09-20[/b]: *"far too much snow falls from the sky, and the
## same problem autumn had — it renders around the player rather than over the whole map."* Both
## halves are this constant and [method setup]. What was here before was a fixed 34000 flakes inside
## a 26 × 16 × 26 m box parked on the camera: 3.1 flakes per cubic metre, all of them in the
## player's face, and a map that was clear weather twenty-six metres away. A density per square
## metre of MAP instead means a bigger map gets more snow rather than thinner snow, which is the
## whole point of sizing to the map — the same argument [AutumnLeaves] states for its leaves, and
## this is deliberately the same shape of code so the two can be read against each other.
##
## Measured: Garadoki's winter map is 310 × 218 m, 67316 m² of floor. At 1.5 that is 100 974 flakes
## between the two layers over a [constant SNOW_BAND_M] band, which [constant SNOW_COUNT_SCALE]
## brings to 55 536 — 0.026 per cubic metre, about a hundred and twenty times thinner than the
## camera box it replaces. [AutumnLeaves] runs about 26 500 leaves on the same map for comparison,
## and that fall measured 0.37 ms a frame at 36 000.
const FLAKES_PER_SQUARE_METRE: float = 1.5
## [b]The owner's request, 2026-10-04[/b]: *"Reduce the falling snowflakes and autumn leaves
## particles by 45%."* Every count this node works out — the field, the sheets and the lens flakes — is
## multiplied by this, so the full-quality count is 55 % of what it was. It is applied to the clamped
## total in [method _place_map_layers], so [constant MAX_FLAKES_TOTAL] and [constant MIN_FLAKES_TOTAL]
## shrink with it and the cut is the same 45 % on a small map and a huge one. [constant
## LOW_QUALITY_RATIO] thins what this leaves, so Low is still 22 % of the new full count. Only the
## NUMBER changes: the band the flakes fall through is still the whole map, and their size, speed and
## look are untouched — the storm is sparser, not smaller. [constant AutumnLeaves.LEAF_COUNT_SCALE]
## is its twin.
##
## [b]Halved again for the CPU-balanced optimization pass (2026-10-05)[/b]: 0.55 -> 0.275, so the full
## count is 27.5 % of the original (Garadoki: 55 754 -> 27 877 flakes, the lens layer 3 -> 2). Same
## rule, same place; the two map-wide layers stay GPUParticles3D, and the lens layer is CPUParticles3D
## (see [member _near]).
const SNOW_COUNT_SCALE: float = 0.275
## The ceiling on the two map-wide layers together, whatever a very large map works out to, and the
## floor under them for a map with no collision geometry to measure.
const MAX_FLAKES_TOTAL: int = 130000
const MIN_FLAKES_TOTAL: int = 400
## How much of that total goes to the low fast sheets rather than to the field.
const SHEET_SHARE: float = 0.22

## How deep the field's emit band is and how far above the lowest collision geometry it starts,
## metres — [AutumnLeaves]'s [code]FALL_BAND_M[/code] / [code]BAND_BASE_M[/code] by another name and
## for the same reason. A flake falls [constant SNOW_LIFETIME] × 1.9 m/s ≈ 12 m in its life, so a
## band taller than that keeps every height inside it populated: flakes leaving the bottom are
## replaced uniformly through the column, and the steady state is even from the ground to the top.
const SNOW_BAND_M: float = 32.0
const BAND_BASE_M: float = 0.5
## The sheets get a shallower band, low in the air, because that is what tells them apart from the
## field: fast, near-horizontal snow in the first stretch above the ground. It is NOT the
## ground-hugging spindrift this layer used to be — see the class comment for why that could not
## survive going map-wide.
const SHEET_BAND_M: float = 24.0

## What a map with no collision geometry falls back to, metres square. Only the dev check and a
## broken map ever see it.
const FALLBACK_SPAN_M: float = 120.0
## Added to the emit box on every side to get the culling box, metres. The wind carries a flake
## tens of metres over its life, and a flake culled while still on screen pops.
const VISIBILITY_MARGIN_M: float = 40.0
## What the counts are multiplied by when the player has turned particles down. Lower than
## [AutumnLeaves]'s 0.35 because a snow quad costs more than a leaf quad — it reads the depth
## buffer for its soft-particle fade and the leaves do not.
const LOW_QUALITY_RATIO: float = 0.22

const SNOW_LIFETIME: float = 6.5
const SHEET_LIFETIME: float = 2.4

# --- the foreground, the one layer that is still on the camera -------------------------------------

## Few, big, slow, right around the camera — a handful of near-lens flakes read as depth precisely
## because there are only a few of them.
##
## [b]This layer alone still follows the camera, and that is not the thing the owner rejected.[/b]
## It is a LENS effect, in the same family as a lens flare: twelve out-of-focus blobs inside a 3 m
## box, with no position on the map to be wrong about. Nobody can see it as a travelling box,
## because at twelve particles there is no box to see — what the owner saw was the FIELD stopping
## thirteen metres away, and the field is map-wide now.
##
## Kept small deliberately, and tuned against a measurement: the first pass used 3-6x scale at full
## opacity, which filled a quarter of the frame from 2 m away and read as glowing orbs rather than
## as out-of-focus snow. Scale, count and alpha were all cut together (see winter_blizzard.tscn),
## and the count came down again with the rest of the storm on 2026-09-20.
const NEAR_HEIGHT: float = 4.0
const NEAR_EXTENTS: Vector3 = Vector3(3.4, 1.8, 3.4)
const NEAR_AMOUNT_FULL: int = 6
const NEAR_AMOUNT_LOW: int = 3
const NEAR_LIFETIME: float = 9.0

# --- the gust -------------------------------------------------------------------------------------

## Three periods that share no common multiple, so the storm never audibly or visibly loops.
const GUST_PERIOD_LONG: float = 13.7
const GUST_PERIOD_MID: float = 7.3
const GUST_PERIOD_SHORT: float = 3.1
## How far the gust scales the wind and the flutter is NOT here: those gains live in
## winter_blizzard.tscn as `gust_wind_gain` / `gust_flutter_gain`, beside the wind and flutter
## numbers they scale, and `snow_process.gdshader` applies them. This node only says how far through
## a gust the storm currently is.

# --- the whiteout ---------------------------------------------------------------------------------

## The map's own `fog_density` is scaled by this AND held at no less than the floor below, because a
## clear-sky winter map can author so little fog (measured: 0.054 on Garadoki) that a multiplier
## alone leaves a blizzard with no depth haze at all.
##
## [b]Both numbers were raised to match the photograph the owner supplied (2026-09-20)[/b] of the
## look they want a winter night to have: in it, buildings a couple of hundred metres off are barely
## silhouettes, and the frame gets BRIGHTER with distance as everything washes toward the fog
## colour. Sampled from that image: near ground rgb(39, 53, 92), mid distance rgb(47, 63, 107), far
## haze rgb(59, 79, 132). The floor is now a little ABOVE STORM's own measured 0.139 — a blizzard
## is the one look in the game allowed to close the map in further than the storm does.
const WHITEOUT_DENSITY_SCALE: float = 3.2
const WHITEOUT_MIN_DENSITY: float = 0.165
## Added on top of that at the peak of a gust.
const WHITEOUT_GUST_DENSITY: float = 0.035
## [b]The fog is not pulled pale.[/b] The first two passes pulled it toward a near-white
## `Color(0.84, 0.90, 1.0)`, which is a DAYTIME whiteout: in the owner's photograph the haze is a
## deep blue, and that is what `MapEnvironment.NIGHT_FOG_COLOR` — `Color(0.26, 0.33, 0.52)` — is
## already almost exactly (the photo's far haze samples to 0.231, 0.310, 0.518). Since this system
## only ever runs at night, the night preset has already put the right colour on the fog, and all
## the blizzard has to add is the small lift in scattering that snow-filled air gives it.
const WHITEOUT_TINT: Color = Color(0.30, 0.38, 0.58)
const WHITEOUT_TINT_BLEND: float = 0.35
const WHITEOUT_FADE_SECONDS: float = 1.8
## Below this the whiteout has finished fading out and [method _process] can stop.
const WHITEOUT_SETTLED: float = 0.001

@onready var _snow: GPUParticles3D = %Snow
## The lens layer is the one CPUParticles3D here: two to three particles on the camera cost nothing to
## simulate on the CPU, and it keeps the GPU's particle process pass for the map-wide layers only. It has
## no process shader, so no wind-gust or flutter (invisible at this count): `snow_particles.gdshader`
## billboards it through its `cpu_particles` switch, because CPUParticles3D has no `transform_align`.
@onready var _near: CPUParticles3D = %Near
@onready var _drift: GPUParticles3D = %Drift

var _environment: Environment = null
var _sun: DirectionalLight3D = null
## The map box [method setup] was given, and the counts its area bought. Read by the dev report.
var _bounds: AABB = AABB()
var _snow_count: int = 0
var _sheet_count: int = 0

var _active: bool = false
## Seconds the blizzard has been running, which is the only input [method _gust_at] takes.
var _elapsed: float = 0.0
## The map's own fog, captured once so any number of activations restores to the same baseline
## rather than drifting after repeated toggles (a dev tool flips this a lot).
var _base_fog_density: float = 0.0
var _base_fog_color: Color = Color.WHITE
var _base_captured: bool = false
## 0 = the map's own fog, 1 = full whiteout. Tweened rather than written straight onto the
## Environment, because the gust has to modulate it every frame on top of wherever the fade is.
var _whiteout_level: float = 0.0
var _whiteout_tween: Tween = null

## True from [method set_blizzard_active](true) until the FOREGROUND layer has been started.
##
## It used to gate all three layers, because all three were parked on the camera and
## `_apply_winter_blizzard()` runs BEFORE `PlayerTank.spawn_at()` makes the battle camera current
## (`player_tank.gd:819`) — pre-warming against no camera seeded the whole field at the World root's
## origin, and since `preprocess` bakes each particle's position ONCE the field then took its own
## full lifetime to recover. Measured at the time: a capture 0.5 s after a naive activation showed
## no snow at all.
##
## The two map-wide layers no longer have that exposure: [method setup] parks them over the map
## before anything is emitted, so they pre-warm in the right place with no camera in the tree at
## all, exactly as [AutumnLeaves] does. Only the foreground layer, which genuinely has nowhere to be
## until there is an eye to be in front of, still waits.
var _pending_start: bool = false

## The two map-wide layers' process materials, fetched once. Each is a [ShaderMaterial] over
## `snow_process.gdshader` rather than a [ParticleProcessMaterial] — see that shader's header for
## why (in one line: a `ParticleProcessMaterial`'s gravity is an ACCELERATION its turbulence can
## cancel, and that is what left the snow hanging in the air). The gust writes one uniform to each
## per frame; everything it scales is done inside the shader. The lens layer is a CPUParticles3D and
## has none.
var _snow_process: ShaderMaterial = null
var _drift_process: ShaderMaterial = null
## Set by the Halloween atmosphere (set_external_wind): the gust the storm breathes with, taken from the one shared wind
## so the snow, the ash and the flames lean together; negative means this node uses its own gust curve.
var _external_gust: float = -1.0
## Scales the storm's particle counts from outside (set_density_scale); 1 is the storm as it was authored.
var _density_scale: float = 1.0


func _ready() -> void:
	set_process(false)
	_snow.emitting = false
	_near.emitting = false
	_drift.emitting = false
	_snow_process = _snow.process_material as ShaderMaterial
	_drift_process = _drift.process_material as ShaderMaterial
	# The foreground box is written from NEAR_EXTENTS rather than left to the .tscn's own
	# `emission_box_extents`, so the constant and the scene cannot drift apart — they had, silently,
	# between the process-shader rewrite and the pass that noticed. (CPUParticles3D takes half-extents.)
	# The two map-wide layers get theirs from the map instead, in setup().
	_near.emission_box_extents = NEAR_EXTENTS
	GraphicsSettings.changed.connect(_on_graphics_settings_changed)


## The Halloween atmosphere's shared wind (docs/HALLOWEEN_ATMOSPHERE.md): [param direction] is the horizontal unit
## vector the wind blows along, which the snow drifts along on both its map-wide layers (a slight downdraft is kept),
## and [param gust] 0..1 replaces this node's own gust curve, so a gust that bends the flames also drives the snow.
## A negative [param gust] gives the gust back to the node.
func set_external_wind(direction: Vector3, gust: float) -> void:
	_external_gust = gust
	if direction.length_squared() < 0.0001:
		return
	var heading: Vector3 = Vector3(direction.x, -0.12, direction.z).normalized()
	for material: ShaderMaterial in [_snow_process, _drift_process]:
		if material != null:
			material.set_shader_parameter(&"wind_direction", heading)


## 0..1.5 multiplier on the storm's particle counts, applied through the emitters' amount_ratio (so it never
## reseeds the storm). 1 is the storm as authored.
func set_density_scale(value: float) -> void:
	_density_scale = clampf(value, 0.0, 1.5)
	if _active:
		_apply_quality()


## A Particles change made while the blizzard is up reaches its layers at once, not at the next battle.
func _on_graphics_settings_changed() -> void:
	if _active:
		_apply_quality()


## `box_emit_size` is the FULL size the shader samples across, not half-extents.
func _set_emit_size(material: ShaderMaterial, size: Vector3) -> void:
	if material != null:
		material.set_shader_parameter(&"box_emit_size", size)


## Called once by BattleScreen with the environment the theme has already been applied to (exactly
## as [method StormWeather.setup] is) and with the box the map's collision geometry stands in
## ([method MapData.ground_bounds], exactly as [method AutumnLeaves.setup] takes it).
##
## [b]This is where the storm stops following the player.[/b] The two map-wide layers are sized to
## [param bounds], parked at its centre and never moved again; the count each gets is
## [constant FLAKES_PER_SQUARE_METRE] x the map's area x [constant SNOW_COUNT_SCALE], split by
## [constant SHEET_SHARE]. An empty [param bounds] — a map with no collision geometry, which in
## practice means the dev check — falls back to [constant FALLBACK_SPAN_M] about the origin.
func setup(environment: Environment, sun: DirectionalLight3D, bounds: AABB = AABB()) -> void:
	_environment = environment
	_sun = sun
	_capture_base_fog()
	_place_map_layers(bounds)


## Sizes, places and counts the field and the sheets from the map's own bounds. Deliberately the
## same shape as [method AutumnLeaves.setup]'s body, so the two can be read against each other.
func _place_map_layers(bounds: AABB) -> void:
	_bounds = bounds
	var span: Vector2 = Vector2(bounds.size.x, bounds.size.z)
	var floor_y: float = bounds.position.y
	var centre: Vector2 = Vector2(bounds.position.x + bounds.size.x * 0.5,
		bounds.position.z + bounds.size.z * 0.5)
	if span.x <= 1.0 or span.y <= 1.0:
		span = Vector2(FALLBACK_SPAN_M, FALLBACK_SPAN_M)
		centre = Vector2.ZERO
		floor_y = 0.0

	var area: float = span.x * span.y
	var total: int = clampi(int(round(area * FLAKES_PER_SQUARE_METRE)),
		MIN_FLAKES_TOTAL, MAX_FLAKES_TOTAL)
	total = int(round(float(total) * SNOW_COUNT_SCALE))
	_sheet_count = maxi(1, int(round(float(total) * SHEET_SHARE)))
	_snow_count = maxi(1, total - _sheet_count)

	# Each band sits ON the map floor and reaches its own depth up; the node goes at the band's
	# MIDDLE, because the process shader's box emitter is centred on the emitter's own origin.
	_snow.global_position = Vector3(centre.x, floor_y + BAND_BASE_M + SNOW_BAND_M * 0.5, centre.y)
	_drift.global_position = Vector3(centre.x, floor_y + BAND_BASE_M + SHEET_BAND_M * 0.5, centre.y)
	_set_emit_size(_snow_process, Vector3(span.x, SNOW_BAND_M, span.y))
	_set_emit_size(_drift_process, Vector3(span.x, SHEET_BAND_M, span.y))
	_snow.visibility_aabb = _cull_box(span, SNOW_BAND_M)
	_drift.visibility_aabb = _cull_box(span, SHEET_BAND_M)
	_apply_quality()


## The culling box for a map-wide layer, in the emitter's own LOCAL space (hence centred on zero).
## Generous on every side by [constant VISIBILITY_MARGIN_M]: the wind carries a flake well past the
## edge of the map over its life, and a flake culled while still on screen pops.
func _cull_box(span: Vector2, band: float) -> AABB:
	return AABB(
		Vector3(-span.x * 0.5 - VISIBILITY_MARGIN_M, -band, -span.y * 0.5 - VISIBILITY_MARGIN_M),
		Vector3(span.x + VISIBILITY_MARGIN_M * 2.0, band * 2.0, span.y + VISIBILITY_MARGIN_M * 2.0))


## The whole switch. WINTER NIGHT turns it on; every other look leaves it off.
func set_blizzard_active(active: bool) -> void:
	if _active == active:
		return
	_active = active

	if not active:
		_pending_start = false
		_snow.emitting = false
		_near.emitting = false
		_drift.emitting = false
		# _process stays on until the whiteout has faded back out; it turns itself off then.
		_fade_whiteout(0.0)
		return

	set_process(true)
	_elapsed = 0.0
	_apply_quality()
	_start_map_layers()
	# The foreground layer is the only one that needs an eye to be in front of. If a camera already
	# happens to be current (a dev tool that made one current up front, say) there is no reason to
	# wait a frame for it.
	if _follow_near_camera():
		_start_near()
	else:
		_pending_start = true


func _process(delta: float) -> void:
	# The only thing left that tracks the camera is the twelve-flake lens layer; the storm itself was
	# placed once, over the map, in setup(). What keeps this node processing at all is the gust and
	# the whiteout below, which have to be written every frame.
	var found_camera: bool = _follow_near_camera()
	if _pending_start and found_camera:
		_pending_start = false
		_start_near()
	if _active:
		_elapsed += delta
		_apply_gust(_external_gust if _external_gust >= 0.0 else _gust_at(_elapsed))
	_write_whiteout()
	# Everything has stopped and the fog is back where the map left it: nothing to do until the next
	# activation, and there is no reason to keep writing a gust nobody is looking at.
	#
	# The level is SNAPPED to zero and written once more first, and that is not tidiness. This test
	# fires on the first frame the fade is within WHITEOUT_SETTLED of the bottom, which is usually
	# not the frame it reaches zero; without the snap the last value ever written is
	# lerpf(base, full, 0.0009), and the map keeps a sliver of the blizzard's fog for the rest of the
	# process. Caught by blizzard_check's restore assertion, which reads the fog back and compares it
	# to the map's own: with the whiteout floor at 0.11 the residue hid under is_equal_approx, and
	# raising it for the owner's photograph (WHITEOUT_MIN_DENSITY) made it visible.
	if not _active and _whiteout_level <= WHITEOUT_SETTLED:
		_whiteout_level = 0.0
		_write_whiteout()
		set_process(false)


## The pre-warm and switch-on for the two MAP-WIDE layers. No camera is consulted and none is
## needed: [method setup] has already parked both over the map, so the pre-warm seeds them in the
## place they will stay. Pre-warming by a whole lifetime is not optional here for the same reason
## [AutumnLeaves] gives — an emitter spawns `amount / lifetime` particles a second, so without it a
## map-wide field takes its full lifetime to reach its count, and over a map this wide that ramp
## reads as no weather at all rather than as weather arriving.
func _start_map_layers() -> void:
	_snow.preprocess = SNOW_LIFETIME
	_drift.preprocess = SHEET_LIFETIME
	_snow.emitting = true
	_drift.emitting = true
	_fade_whiteout(1.0)


## The same for the foreground layer, run only once a real camera position has been copied onto it
## by [method _follow_near_camera] — see [member _pending_start].
func _start_near() -> void:
	_near.preprocess = NEAR_LIFETIME
	_near.emitting = true


## Parks the foreground layer on the camera. Only the position is copied, the same reasoning
## [method StormWeather._follow_camera] gives: snow falls the same way whichever way the turret is
## pointed, so taking the camera's rotation would tilt it. Returns whether a camera was found at
## all, which is what [member _pending_start] waits on.
func _follow_near_camera() -> bool:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return false
	_near.global_position = camera.global_position + Vector3(0.0, NEAR_HEIGHT, 0.0)
	return true


## Particle counts follow the player's own particle setting, the same rule [StormWeather] follows
## and for the same reason: someone who turned particles down did so to get frames back, and three
## GPU particle layers at once is not the moment to ignore that. Unlike the version before this one,
## nothing is switched off entirely — with the storm spread over the whole map there is no layer
## left that is both expensive and expendable, so every layer is simply thinned by
## [constant LOW_QUALITY_RATIO].
##
## The two map-wide layers always hold their full count and Low thins them with amount_ratio, which
## GPUParticles3D applies without restarting the system: assigning a different amount would reseed the
## whole field, and this also runs when the Particles level changes in the middle of a battle.
func _apply_quality() -> void:
	var full: bool = GraphicsSettings.soft_particles_enabled()
	var ratio: float = (1.0 if full else LOW_QUALITY_RATIO) * clampf(_density_scale, 0.001, 1.0)
	_snow.amount = maxi(1, _snow_count)
	_snow.amount_ratio = ratio
	_drift.amount = maxi(1, _sheet_count)
	_drift.amount_ratio = ratio
	# The lens flakes are cut with the rest of the storm (SNOW_COUNT_SCALE: 6 become 2); Low keeps its own
	# NEAR_AMOUNT_LOW : NEAR_AMOUNT_FULL ratio of that. CPUParticles3D has no amount_ratio, so the count
	# itself changes — and only when it differs, because assigning `amount` restarts the system.
	var near_full: int = maxi(1, roundi(float(NEAR_AMOUNT_FULL) * SNOW_COUNT_SCALE))
	var near_amount: int = near_full if full else maxi(1, roundi(float(near_full) * float(NEAR_AMOUNT_LOW) / float(NEAR_AMOUNT_FULL)))
	if _near.amount != near_amount:
		_near.amount = near_amount


# --- the gust -------------------------------------------------------------------------------------


## The storm's own breathing, in 0..1. Three sines whose periods share no common multiple, summed
## and normalised — deterministic, so two clients of the same battle see the same storm and a dev
## capture of it is reproducible, which an RNG would take away for nothing.
static func _gust_at(seconds: float) -> float:
	var wave: float = (
		0.55 * sin(TAU * seconds / GUST_PERIOD_LONG)
		+ 0.30 * sin(TAU * seconds / GUST_PERIOD_MID + 1.7)
		+ 0.15 * sin(TAU * seconds / GUST_PERIOD_SHORT + 0.4))
	return clampf(0.5 + 0.5 * wave, 0.0, 1.0)


## Writes [param gust] into everything it drives: one uniform on each layer's PROCESS material,
## where `snow_process.gdshader` scales the wind and the flutter by its own `gust_*_gain` uniforms,
## and one on each layer's DRAW material, where the flakes thicken and brighten a little.
##
## Two uniforms per layer rather than six properties: the gains live in the .tscn beside the values
## they scale, so the shape of a gust is authored in one place and this only says how far through
## one the storm currently is.
func _apply_gust(gust: float) -> void:
	for material: ShaderMaterial in [_snow_process, _drift_process]:
		if material != null:
			material.set_shader_parameter(&"gust", gust)
	_set_draw_gust(_snow.draw_pass_1, gust)
	_set_draw_gust(_near.mesh, gust)
	_set_draw_gust(_drift.draw_pass_1, gust)


func _set_draw_gust(mesh: Mesh, gust: float) -> void:
	if mesh == null:
		return
	var material: ShaderMaterial = mesh.surface_get_material(0) as ShaderMaterial
	if material != null:
		material.set_shader_parameter(&"gust", gust)


# --- the whiteout ---------------------------------------------------------------------------------


func _capture_base_fog() -> void:
	if _environment == null:
		return
	_base_fog_density = _environment.fog_density
	_base_fog_color = _environment.fog_light_color
	_base_captured = true


## Eases [member _whiteout_level] toward [param target]. A tween rather than a snap because the
## blizzard turning on is the same moment the map finishes loading; starting at full whiteout would
## hide the load itself.
func _fade_whiteout(target: float) -> void:
	if _whiteout_tween != null and _whiteout_tween.is_valid():
		_whiteout_tween.kill()
	if not _base_captured:
		_whiteout_level = target
		return
	_whiteout_tween = create_tween()
	_whiteout_tween.tween_property(self, "_whiteout_level", target, WHITEOUT_FADE_SECONDS)


## The Environment write, every frame, from the faded level and the current gust together. Both
## inputs move independently, which is why this is one place rather than two tweens fighting over
## the same two properties.
func _write_whiteout() -> void:
	if not _base_captured or _environment == null:
		return
	var full_density: float = maxf(_base_fog_density * WHITEOUT_DENSITY_SCALE, WHITEOUT_MIN_DENSITY)
	full_density += WHITEOUT_GUST_DENSITY * _gust_at(_elapsed) if _active else 0.0
	_environment.fog_density = lerpf(_base_fog_density, full_density, _whiteout_level)
	_environment.fog_light_color = _base_fog_color.lerp(
		_base_fog_color.lerp(WHITEOUT_TINT, WHITEOUT_TINT_BLEND), _whiteout_level)


## True while the storm is actually up and running. Dev tools assert on it.
func is_snowing() -> bool:
	return _active and _snow.emitting


## What the blizzard is actually doing, for tools/ui_shot.gd --blizzard-report — a PNG shows the
## snow but not the quality tier it picked, where the map-wide layers were parked, where in its gust
## the storm is, or the fog it is sitting behind, and those are most of what makes it cinematic
## rather than "some dots".
##
## The bounds, the area and the density are printed for the same reason [AutumnLeaves.report_lines]
## prints them: "the snow follows the player" is invisible in a screenshot taken from one spot, and
## the only way to see from a capture that the storm covers the map is to read back the box it was
## actually given.
func report_lines() -> PackedStringArray:
	var span: Vector2 = Vector2(_bounds.size.x, _bounds.size.z)
	var area: float = span.x * span.y
	return PackedStringArray([
		"snowing=%s" % is_snowing(),
		"map bounds %.0f x %.0f m, floor y %.1f, area %.0f m^2" % [span.x, span.y,
			_bounds.position.y, area],
		"density %.3f flakes/m^2 x %.2f -> field %d + sheets %d (cap %d)" % [FLAKES_PER_SQUARE_METRE,
			SNOW_COUNT_SCALE, _snow_count, _sheet_count, roundi(float(MAX_FLAKES_TOTAL) * SNOW_COUNT_SCALE)],
		"field flakes=%d of %d emitting=%s band %.0f m at %s" % [roundi(float(_snow.amount) * _snow.amount_ratio),
			_snow.amount, _snow.emitting, SNOW_BAND_M, _snow.global_position],
		"sheets=%d of %d emitting=%s band %.0f m at %s" % [roundi(float(_drift.amount) * _drift.amount_ratio),
			_drift.amount, _drift.emitting, SHEET_BAND_M, _drift.global_position],
		"near flakes=%d emitting=%s (the one layer on the camera, CPUParticles3D)" % [
			_near.amount, _near.emitting],
		"gust=%.2f at %.1f s (periods %.1f / %.1f / %.1f s)" % [_gust_at(_elapsed), _elapsed,
			GUST_PERIOD_LONG, GUST_PERIOD_MID, GUST_PERIOD_SHORT],
		"fog density=%.3f (base %.3f, whiteout level %.2f)" % [
			_environment.fog_density if _environment != null else -1.0, _base_fog_density,
			_whiteout_level],
	])
