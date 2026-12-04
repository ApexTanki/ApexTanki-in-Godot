class_name SnowSurface
extends RefCounted
## The snow battles' one config block, gate helpers and per-battle registry (snow surface design notes).
##
## A battle is on snow when its MAP says so ([method MapData.surface]): winter and winter night by theme, or any map with
## `<map-settings surface="snow">`, so more maps join by data alone. Snow does three things, all client side: it softens
## the drive of a simulated tank ([constant PHYSICS], applied through `PlayerTank.set_surface_profile`), it stamps two
## fading track marks per tank (TrackMarks, gone [constant TRACK_LIFETIME] seconds after they were stamped) and it gives
## the track dust a snow look (TankDust). A map that is not snow builds nothing and its drive is arithmetically unchanged.

const SURFACE_SNOW: StringName = &"snow"
const SURFACE_NONE: StringName = &"none"

## The battle's look of the snow: what the dust and the marks are tinted by. Night only recolours, it changes no physics.
const ATMOSPHERE_NONE: StringName = &""
const ATMOSPHERE_SNOW_DAY: StringName = &"snow_day"
const ATMOSPHERE_SNOW_NIGHT: StringName = &"snow_night"

## The physics of snow, every value a multiplier of what RSC's drive already uses (1.0 = today). Starting values, tuned by
## feel; the design's anti-goals bind (no icy tank, no later answer to input), and tools/snow_surface_check.gd asserts a band.
##   lateral_grip   `LATERAL_GRIP` in `_apply_lateral_grip`: the sideways bleed, so a turn at speed keeps some of the old heading
##   acceleration   the throttle's `_acceleration`
##   brake          `_reverse_acceleration` when the throttle is against the motion
##   rolling_drag   extra deceleration while coasting, a fraction of the hull's own `_acceleration` (top speed is untouched)
##   steering       `_turn_acceleration`: 1.0, input responsiveness is left alone on purpose
const PHYSICS: Dictionary = {
	"lateral_grip": 0.60,
	"acceleration": 0.85,
	"brake": 0.80,
	"rolling_drag": 0.08,
	"steering": 1.00,
}

## Seconds a track mark lives: its alpha is exactly 0 at this age (TrackMarks.age_alpha, track_marks.gdshader).
const TRACK_LIFETIME: float = 10.0

## The colour a full-strength track mark mixes the ground toward (sRGB; TrackMarks sends the linear value to the shader): a
## blue-grey, cooler and dimmer at night. Each stays BELOW the snow's brightness at its time of day, so a mark can only
## darken what it lies on and never glows. The design's `#5b6b84` for the night is brighter than the winter night's snow
## (rgb 39, 53, 92 near the camera, MapEnvironment "WINTER NIGHT") and would glow there, so the night tint is darker: linear
## (0.007, 0.012, 0.030) against the snow's (0.020, 0.036, 0.107) and its deepest shade's (0.014, 0.017, 0.042).
const MARK_TINTS: Dictionary = {
	ATMOSPHERE_SNOW_DAY: Color("#8ea2b8"),
	ATMOSPHERE_SNOW_NIGHT: Color("#141c30"),
}

## The one empty dictionary the per-step lookups answer with: a `{}` literal would allocate a new one on every call, and
## [method atmosphere_for] and [method dust_look_for] run for every tank on every physics step.
const NOTHING: Dictionary = {}

## The snow look of TankDust (RSC's track dust), per atmosphere: [method TankDust.plan_puffs] and the dust shader read it, and
## a battle on no snow reads `{}`, which is exactly RSC's dust. Every number is a multiplier or a delta of what RSC's puff
## already does:
##   tint, tint_mix the powder colour (linear) the puff moves `tint_mix` of the way to (RSC's sprite is a tan cloud, so a
##                  multiplier would leave it tan): near white by day, cooler and dimmer at night
##   alpha_scale    on the puff's alpha: the night's dust is 0.75 of the day's
##   life_s         seconds the 15 frames play over (RSC's 0.5): a longer, calmer puff
##   up_scale       the puff's initial rise, a fraction of RSC's; side_scale the same for its outward push
##   gravity        m/s² pulling a puff down as it ages (RSC's puffs have none)
##   size_floor     the size and the emission density at rest, rising to RSC's at FULL_INTENSITY_SPEED: a slow tank kicks
##                  up less than a fast one
##   fade_in_s      seconds a puff takes to fade in; fade_out_from the fraction of its life it starts to fade out at
const DUST_LOOKS: Dictionary = {
	ATMOSPHERE_SNOW_DAY: {
		"tint": Color(0.95, 0.97, 1.0),
		"tint_mix": 0.85,
		"alpha_scale": 1.0,
		"life_s": 0.7,
		"up_scale": 0.6,
		"side_scale": 0.6,
		"gravity": 0.6,
		"size_floor": 0.6,
		"fade_in_s": 0.08,
		"fade_out_from": 0.45,
	},
	ATMOSPHERE_SNOW_NIGHT: {
		"tint": Color(0.72, 0.80, 0.95),
		"tint_mix": 0.85,
		"alpha_scale": 0.75,
		"life_s": 0.7,
		"up_scale": 0.6,
		"side_scale": 0.6,
		"gravity": 0.6,
		"size_floor": 0.6,
		"fade_in_s": 0.08,
		"fade_out_from": 0.45,
	},
}

## One battle's atmosphere per SceneTree (its instance id -> {"atmosphere": StringName}), like TankDust's settings: the dev
## tools build several trees in one process. It goes when the node that stored it leaves ([method configure_for]).
static var _atmospheres: Dictionary = {}


## The physics profile of [param map_data]'s battle: [constant PHYSICS] on snow, `{}` (plain) for a null or a plain map.
static func physics_profile_for(map_data: MapData) -> Dictionary:
	if map_data == null or map_data.surface() != SURFACE_SNOW:
		return {}
	return PHYSICS


## Stores [param node]'s battle atmosphere from its map ([param map_data] may be null) and whether the battle is at
## [param night]: snow_day or snow_night on a snow map, none otherwise. The battle screen calls it as the map loads, and
## before TankDust.configure_for. The entry stays until [param node] leaves the tree (or another call replaces it): every
## call connects its own one-shot `tree_exiting` eraser, and only the one whose entry is still stored erases.
static func configure_for(node: Node, map_data: MapData, night: bool) -> void:
	if node == null or not node.is_inside_tree():
		return
	var atmosphere: StringName = ATMOSPHERE_NONE
	if map_data != null and map_data.surface() == SURFACE_SNOW:
		atmosphere = ATMOSPHERE_SNOW_NIGHT if night else ATMOSPHERE_SNOW_DAY
	var key: int = node.get_tree().get_instance_id()
	var entry: Dictionary = {"atmosphere": atmosphere}
	_atmospheres[key] = entry
	node.tree_exiting.connect(func() -> void:
		if is_same(_atmospheres.get(key), entry):
			_atmospheres.erase(key), CONNECT_ONE_SHOT)


## The dust look of [param node]'s battle ([constant DUST_LOOKS] by its atmosphere): `{}` off snow, which is RSC's dust.
static func dust_look_for(node: Node) -> Dictionary:
	return DUST_LOOKS.get(atmosphere_for(node), NOTHING) as Dictionary


## The atmosphere of [param node]'s battle: what [method configure_for] stored, [constant ATMOSPHERE_NONE] when it was
## never called, when [param node] is null or not in a tree, or when the map is not snow.
static func atmosphere_for(node: Node) -> StringName:
	if node == null or not node.is_inside_tree():
		return ATMOSPHERE_NONE
	var entry: Dictionary = _atmospheres.get(node.get_tree().get_instance_id(), NOTHING) as Dictionary
	return entry.get("atmosphere", ATMOSPHERE_NONE) as StringName
