class_name AutumnLeaves
extends Node3D
## AutumnLeaves — the leaf fall and the wind of an AUTUMN battle.
##
## Only the AUTUMN theme switches this on; every other theme leaves the node idle, and BattleScreen
## is the one place that decides (`_apply_autumn_leaves()`). It is the third weather system in this
## folder and deliberately the smallest: [StormWeather] has to drive the sun and the thunder clock,
## [WinterBlizzard] has to raise fog, and this one only has to put leaves in the air.
##
## [b]The fall covers the WHOLE MAP and does not follow anybody[/b] (owner's instruction,
## 2026-09-20, correcting the first build of this node). The first version parked a small emitter
## box above the camera, the way [StormWeather] parks its rain — which is right for rain, because
## rain is a wall you stand inside and there is no vantage point from which you can see it end. Leaves
## are not: they are sparse enough to count, so a box that travels with the player is visible AS a
## box, leaves exist only where the player happens to be, and anyone looking across the map sees
## clear sky over the far half of it. So the emitter is sized to the map's own collision bounds
## ([method MapData.ground_bounds]) and parked at their centre, once, at [method setup]. Nothing in
## this node runs per frame.
##
## The cost of that is a much larger particle budget, and it is paid the honest way: the count is
## [constant LEAVES_PER_SQUARE_METRE] of ground times the map's actual area, capped at
## [constant MAX_LEAVES_TOTAL] and cut by [constant LEAF_COUNT_SCALE] (the owner's -45 %), rather than a
## fixed number that would silently mean a different density on every map. Measured, it is a tenth of a
## millisecond a frame — see that constant.
##
## [b]The leaves are the owner's shader[/b] (`assets/shaders/autumn_leaves.gdshader`, supplied
## 2026-09-20), which does the whole of a leaf's motion on the GPU: the speed it settles at, the
## flutter along its own facing, the wind, a slow vortex about the emitter and the three axes of
## tumble that make a leaf read as a leaf rather than as a falling sprite. Nothing in this script
## computes any of that. The three changes made to that shader are documented in the shader itself.
##
## [b]Three emitters, not one.[/b] A GPUParticles3D draws every one of its draw passes for EVERY
## particle, so passes cannot give a leaf a choice of shape — three meshes on one emitter would put
## three leaves on top of each other on each particle. One emitter per leaf, each with its own
## texture, its own colour and its own settling speed, is what gives a maple, an oak and a birch leaf
## in the same wind. Splitting the budget three ways costs two extra draw calls and nothing else.
##
## [b]A tall emit band, not a ceiling.[/b] The box is [constant FALL_BAND_M] deep and sits ON the
## map's floor rather than above its roof. A leaf only falls about thirteen metres in its life, so an
## emitter parked above the tallest building would spend most of that life still above everything and
## the band players are actually in would be empty. Spawning through the whole column instead puts
## leaves at every height at once rather than only at the top.
##
## [b]The wind is also a sound[/b], and it is not here: AUTUMN is the one theme [MapAmbience] gives a
## `wind.wav` layer to. This node is the picture of that wind; that node is the sound of it. They
## share no state — the shader's gust runs off `TIME` and the sound loops on its own — because a
## gust that had to agree with a 24-second loop would be a lot of machinery for something no player
## can hear the seam of.

## Leaves per square metre of map floor, counting ALL the emitters together — the one number that
## decides how heavy the fall looks. Held fixed so a bigger map gets more leaves rather than thinner
## ones, which is the whole point of sizing this to the map instead of to the player.
##
## Measured cost of the fall it buys, `tools/gfx_bench.tscn ++ --configs=all-on --theme=AUTUMN`
## against the same run without a theme, 1920×1080 on the owner's machine: 36 000 leaves cost
## 0.37 ms a frame (4.28 → 4.65 ms mean) and six draw calls. It is the widest particle system in the
## game and one of the cheapest, because a leaf does nothing but read its own transform.
const LEAVES_PER_SQUARE_METRE: float = 0.70
## The ceiling on the whole fall, whatever a very large map's area works out to, and the floor under
## it for a map with no collision geometry to measure.
const MAX_LEAVES_TOTAL: int = 60000
const MIN_LEAVES_TOTAL: int = 600
## [b]The owner's request, 2026-10-04[/b]: *"Reduce the falling snowflakes and autumn leaves
## particles by 45%."* The whole computed count — all the emitters together — is multiplied by this, so
## the full-quality fall is 55 % of what it was (Garadoki: 48 138 leaves became 26 475). It is applied
## to the clamped total in [method setup], so the ceiling and the floor above shrink with it and the cut
## is the same 45 % on a small map and a huge one. [constant LOW_QUALITY_RATIO] thins what this leaves.
## Only the NUMBER changes: the box the leaves fall through is still the whole map, and their size,
## speed and look are untouched — the fall is sparser, not smaller.
## [constant WinterBlizzard.SNOW_COUNT_SCALE] is its twin.
const LEAF_COUNT_SCALE: float = 0.55
## How deep the emit band is, metres: leaves are spawned anywhere in this column above the map's
## floor, which is what puts them at every height from the first frame.
const FALL_BAND_M: float = 22.0
## How far above the lowest collision geometry the band starts. A little up, so leaves are not born
## inside the ground on the flattest maps.
const BAND_BASE_M: float = 0.5
## What a map with no collision geometry falls back to, metres square. Only the check tools and a
## broken map ever see it.
const FALLBACK_SPAN_M: float = 120.0
## Added to the emit box on every side to get the culling box, metres. The wind carries a leaf a long
## way past the edge of the map over its twelve seconds, and a leaf culled while still on screen pops.
const VISIBILITY_MARGIN_M: float = 40.0
## What each emitter's computed count is multiplied by when the player has turned particles down.
## Not zero: leaves are most of what makes an autumn map autumn, and the fall is still the cheapest
## of the three weather systems.
const LOW_QUALITY_RATIO: float = 0.35

@onready var _emitters: Array[GPUParticles3D] = [%Maple, %Oak, %Birch]

## The map box [method setup] was given, and the per-emitter count derived from its area.
var _bounds: AABB = AABB()
var _leaves_per_emitter: int = 0
var _active: bool = false


func _ready() -> void:
	# Nothing here runs per frame: the emitters are placed once, in setup().
	set_process(false)
	for emitter: GPUParticles3D in _emitters:
		emitter.emitting = false
	GraphicsSettings.changed.connect(_on_graphics_settings_changed)


## A Particles change made while the leaves are falling reaches them at once, not at the next battle.
func _on_graphics_settings_changed() -> void:
	if _active:
		_apply_quality()


## Called once by BattleScreen with the box the map's collision geometry stands in
## ([method MapData.ground_bounds]). Sizes the emit band to it, parks the emitters at its centre and
## works out how many leaves that area is worth. An empty [param bounds] — a map that carries no
## collision geometry — falls back to [constant FALLBACK_SPAN_M] about the origin.
func setup(bounds: AABB) -> void:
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
	var total: int = clampi(int(round(area * LEAVES_PER_SQUARE_METRE)), MIN_LEAVES_TOTAL, MAX_LEAVES_TOTAL)
	total = int(round(float(total) * LEAF_COUNT_SCALE))
	_leaves_per_emitter = maxi(1, int(round(float(total) / float(maxi(1, _emitters.size())))))

	# The band sits ON the floor and reaches FALL_BAND_M up; the node is placed at its middle,
	# because the shader's box emitter is centred on the emitter's own origin.
	var band_centre: Vector3 = Vector3(centre.x, floor_y + BAND_BASE_M + FALL_BAND_M * 0.5, centre.y)
	var cull: AABB = AABB(
		Vector3(-span.x * 0.5 - VISIBILITY_MARGIN_M, -FALL_BAND_M, -span.y * 0.5 - VISIBILITY_MARGIN_M),
		Vector3(span.x + VISIBILITY_MARGIN_M * 2.0, FALL_BAND_M * 2.0, span.y + VISIBILITY_MARGIN_M * 2.0))
	for emitter: GPUParticles3D in _emitters:
		emitter.global_position = band_centre
		emitter.visibility_aabb = cull
		var material: ShaderMaterial = emitter.process_material as ShaderMaterial
		if material != null:
			material.set_shader_parameter("box_emit_size", Vector3(span.x, FALL_BAND_M, span.y))
	_apply_quality()


## The whole switch. AUTUMN turns it on, every other theme leaves it off.
func set_autumn_active(active: bool) -> void:
	if _active == active:
		return
	_active = active
	if not active:
		# The leaves already in the air are left to finish their fall rather than blinked out; a
		# theme only changes between battles, so nobody ever sees this happen.
		for emitter: GPUParticles3D in _emitters:
			emitter.emitting = false
		return
	_apply_quality()
	for emitter: GPUParticles3D in _emitters:
		# Pre-warmed by a whole lifetime, so the first frame of the battle is already at the full
		# count. Without this an emitter only reaches it after `lifetime` seconds — it spawns
		# `amount / lifetime` leaves a second — and over a map this wide that ramp reads as no
		# weather at all for the first ten seconds rather than as weather arriving.
		emitter.preprocess = emitter.lifetime
		emitter.emitting = true


## Whether leaves are falling right now, for the tools.
func is_falling() -> bool:
	return _active


## What this node is actually doing, for `tools/ui_shot.gd --leaves-report`: a PNG shows leaves but
## not the map box behind them, the density that box bought, or whether an emitter seeded at all.
func report_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	lines.append("active=%s, map bounds %.0f x %.0f m at (%.1f, %.1f), floor y %.1f, band %.0f m" % [
		_active, _bounds.size.x, _bounds.size.z,
		_bounds.position.x + _bounds.size.x * 0.5, _bounds.position.z + _bounds.size.z * 0.5,
		_bounds.position.y, FALL_BAND_M])
	lines.append("density %.3f leaves/m^2 x %.2f over %.0f m^2 -> %d in all, %d per emitter (cap %d)" % [
		LEAVES_PER_SQUARE_METRE, LEAF_COUNT_SCALE, _bounds.size.x * _bounds.size.z,
		_leaves_per_emitter * _emitters.size(), _leaves_per_emitter, roundi(float(MAX_LEAVES_TOTAL) * LEAF_COUNT_SCALE)])
	for emitter: GPUParticles3D in _emitters:
		var material: ShaderMaterial = emitter.process_material as ShaderMaterial
		var colour: Variant = material.get_shader_parameter("color") if material != null else null
		var box: Variant = material.get_shader_parameter("box_emit_size") if material != null else null
		lines.append("%s: %d leaves, emitting=%s, lifetime %.1f s, colour %s, box %s, at %s" % [
			emitter.name, roundi(float(emitter.amount) * emitter.amount_ratio), emitter.emitting, emitter.lifetime,
			(colour as Color).to_html(false) if colour is Color else "default",
			box if box != null else "default", emitter.global_position])
	return lines


## Counts follow the player's own particle setting rather than an autumn-specific option, the rule
## [StormWeather] and [WinterBlizzard] both follow: someone who turned particles down did so to get
## frames back, and this is now the widest particle system in the game.
##
## Every emitter always holds its full count and Low thins it with amount_ratio, which GPUParticles3D
## applies without restarting the system: assigning a different amount would reseed the whole fall, and
## this also runs when the Particles level changes in the middle of a battle.
func _apply_quality() -> void:
	if _leaves_per_emitter <= 0:
		return
	var full: bool = GraphicsSettings.soft_particles_enabled()
	for emitter: GPUParticles3D in _emitters:
		emitter.amount = _leaves_per_emitter
		emitter.amount_ratio = 1.0 if full else LOW_QUALITY_RATIO
