class_name TankBurnEffect
extends Node3D
## The vulcan's burn on the tank: a column of smoke from the rear deck and the barrel, embers, and the
## flickering light the fire throws on the tank and the ground (docs/WEAPONS_SPEC.md §6.4). The paint's
## own share of the burn — scorching and glowing hot spots — is the tank shaders'
## (scenes/tanks/tank_burn.gdshaderinc); both follow the one eased heat level [PlayerTank] hands to
## [method set_amount].
##
## [b]Owner-directed, not a port.[/b] The reference draws no fire on an overheating vulcan: its only heat
## visual is a colour transform on the hull and turret (TankSkin.as:47-51, :308-336; TankModel.as:1905),
## and the one flame-and-smoke effect it has on a tank at all is the Viking ultimate's `BurningEffect`
## (client-to-original .../ultimate/viking/BurningEffect.as:25-34: two additive 300 cm flames and two
## 500 cm smoke sprites), whose textures are not in the resource tree. The owner asked, 2026-09-22, for
## the tank to "really look like it is burning" and for the catching fire to show. So every count, size,
## speed and colour below is this port's choice; the ART is the reference's own:
##   * smoke — `turret/flamethrower/shoteffects/black/fireball.png`, the charcoal flame skin, 10 cells of
##     100 px (`flamethrower_black_fire`, resourceImages.json:4835), used for its SHAPE only;
##   * embers are a plain soft dot drawn here (no reference art is a dot).
## [b]2026-09-24, owner:[/b] the flame particles (the `DeckFlames` and `GunFlames` emitters, drawn from the
## vulcan's muzzle sheet `turret/vulcan/fire_along.png`) were removed. The smoke, the embers, the light,
## the paint's scorch and glow, the burn damage and the heat and cool timings are unchanged.
##
## Everything is built only when the tank first gets warm and freed once it has cooled and the last
## puff has faded, so the fifteen tanks of a battle that are not burning cost nothing. Emitters simulate
## in world space, so the smoke and the embers trail behind a tank that drives away. Nothing here writes
## a transform per frame (the tank is physics-interpolated; see player_tank.gd `_apply_camera_arm`): the
## anchors are children of the hull and turret roots and only colours, counts and the light's energy are
## written, and only while the heat changes (the light's flicker every frame while there is fire).

## The smoke sheet and its cell (see the class comment).
const SMOKE_SHEET_FILE: String = "turret/flamethrower/shoteffects/black/fireball.png"
const SMOKE_CELL_PX: int = 100
const SMOKE_FPS: float = 30.0

## Where each part of the fire comes in on the eased heat 0..1 (smoothstep from, to). Steam first, then
## soot-dark smoke, the fire light once the paint is well scorched (FLAME_*: the level that drove the
## flame particles until their removal on 2026-09-24, kept for the light), embers at a full fire; on the
## way down the same thresholds make the light go out before the smoke does. ASSUMPTION, owner-directed
## look.
const SMOKE_FROM: float = 0.04
const SMOKE_FULL: float = 0.35
const SOOT_FROM: float = 0.15
const SOOT_FULL: float = 0.60
const FLAME_FROM: float = 0.22
const FLAME_FULL: float = 0.75
const EMBER_FROM: float = 0.45
const EMBER_FULL: float = 0.90

## Particle counts at a full fire, and their lives in seconds. At the "Soft particles" graphics option's
## off setting (the project's low tier, GraphicsSettings.soft_particles_enabled) the counts are halved.
const DECK_SMOKE_COUNT: int = 16
const DECK_SMOKE_LIFE_S: float = 3.4
const GUN_SMOKE_COUNT: int = 8
const GUN_SMOKE_LIFE_S: float = 2.4
const EMBER_COUNT: int = 22
const EMBER_LIFE_S: float = 1.6
const LOW_QUALITY_RATIO: float = 0.5
## The quads, metres: a smoke puff (it grows to about 1.3 x this); an ember is a 1 m quad scaled far down.
const DECK_SMOKE_SIZE_M: float = 2.20
const GUN_SMOKE_SIZE_M: float = 1.30
## The HDR gain on the ember colour: with glow held off (GraphicsSettings) this is what lets a young
## ember reach a yellow-white core under ACES at exposure 1.2.
const EMBER_GAIN: float = 2.2
## The smoke's density: the charcoal sheet's own alpha (mean 0.71 where visible) times this.
const SMOKE_DENSITY: float = 1.5
## The soft-particle fade against the hull and the ground, metres, when the option is on.
const SOFT_FADE_M: float = 0.30

## The light the fire throws: colour (linear), energy at a full fire, range in metres, and where it hangs
## above the hull's top. Its flicker is three sines — a 2.5 Hz swell (the reference flame light's 800 ms
## loop, weapon_lights.gd `flamethrower_m*_shot`), a 6.3 Hz and an 11.7 Hz tremor. ASSUMPTION.
const LIGHT_COLOUR: Color = Color(1.0, 0.46, 0.14)
const LIGHT_ENERGY: float = 0.9
const LIGHT_RANGE_M: float = 7.5
const LIGHT_HEIGHT_M: float = 1.6
const FLICKER_HZ: Vector3 = Vector3(2.5, 6.3, 11.7)
const FLICKER_DEPTH: Vector3 = Vector3(0.20, 0.10, 0.05)

## Where on the hull the deck fire sits, as shares of the hull box: its centre this far in from the rear
## edge (TankParts measures the deck's height there), and its half-extents across and along.
const DECK_FROM_REAR: float = TankParts.HULL_DECK_FROM_REAR
const DECK_HALF_WIDTH: float = 0.28
const DECK_HALF_LENGTH: float = 0.12
## Where on the turret the gun anchor sits: this far along the turret box from its front (-Z).
const GUN_FROM_FRONT: float = 0.38
## How far below the deck and the turret top the two anchors hang, metres. The emitters are offset back
## up from it: the embers start at the deck, their emission box reaching this far into the hull (the
## depth test cuts what is still inside), and the deck smoke 0.2 m above the deck.
const SINK_M: float = 0.12
## Every emitter's visibility box around its anchor: wide and tall, because world-space smoke drifts away
## from a tank that drives on.
const VISIBILITY: AABB = AABB(Vector3(-24.0, -4.0, -24.0), Vector3(48.0, 20.0, 48.0))
## After the heat reaches 0, the emitters are freed once the longest-lived particle can have faded.
const LINGER_S: float = 3.8

## The two shaders the particles draw with (embers additive, smoke lit and alpha-blended).
const FLAME_SHADER: Shader = preload("res://scenes/battle/tank_burn_flame.gdshader")
const SMOKE_SHADER: Shader = preload("res://scenes/battle/tank_burn_smoke.gdshader")

## The 32 x 32 soft dot every ember is, built once.
static var _ember_texture: Texture2D = null

## The two anchors (children of the hull and turret roots, so the gun smoke turns with the turret).
var _deck_anchor: Node3D = null
var _gun_anchor: Node3D = null
## The emitters and the light, while built.
var _deck_smoke: GPUParticles3D = null
var _gun_smoke: GPUParticles3D = null
var _embers: GPUParticles3D = null
var _light: OmniLight3D = null
## True from the end of [method _build_systems] to [method _free_systems]: the fire's pieces exist. Its
## own flag, so a missing smoke sheet can never make [method set_amount] rebuild on every heat change.
var _built: bool = false
## The draw materials whose uniforms follow the heat (the ember material in the first, the smoke's in the
## second).
var _flame_materials: Array[ShaderMaterial] = []
var _smoke_materials: Array[ShaderMaterial] = []
## The heat as last handed in, and the four levels derived from it (x fire — the light, y smoke, z soot,
## w ember).
var _heat: float = 0.0
var _levels: Vector4 = Vector4.ZERO
## Seconds since the heat reached 0 (for [constant LINGER_S]); negative while there is heat.
var _cold_for_s: float = -1.0
## Where the deck fire sits (anchor-local extents) and where the barrel smokes, set in [method bind].
var _deck_extents: Vector3 = Vector3.ZERO
var _gun_smoke_offset: Vector3 = Vector3.ZERO
var _light_position: Vector3 = Vector3.ZERO
## Per-tank phases, so two burning tanks do not flicker in step.
var _phase: Vector3 = Vector3.ZERO
var _time_s: float = 0.0


## A new effect for [param tank], its anchors under the two roots TankModel.build() just filled, placed
## from [param model_info] (TankModel.build's result). Added as a child of the tank; nothing is drawn
## until [method set_amount] is given heat.
static func create(tank: Node3D, hull_root: Node3D, turret_root: Node3D, model_info: Dictionary) -> TankBurnEffect:
	if tank == null or hull_root == null or turret_root == null:
		return null
	var effect: TankBurnEffect = TankBurnEffect.new()
	effect.name = "BurnEffect"
	tank.add_child(effect)
	effect.bind(hull_root, turret_root, model_info)
	return effect


## Measures where the fire goes on this hull and turret and hangs the two anchors there.
func bind(hull_root: Node3D, turret_root: Node3D, model_info: Dictionary) -> void:
	_free_systems()
	_free_anchors()
	var id: int = get_instance_id()
	_phase = Vector3(float(id % 97) * 0.37, float(id % 89) * 0.53, float(id % 83) * 0.71)

	# The parts the tank is DRAWN with: a mounted skin's mesh, not the standard one (TankModel.build reports the skins
	# it drew, "" for the standard part — docs/GARAGE_2017_2019_SPEC.md §4.4, ASSUMPTION A-SK-3).
	var hull_part: TankParts.Part = TankParts.get_part(TankParts.Kind.HULL,
		str(model_info.get("hull_key", "")), int(model_info.get("hull_modification", 0)), str(model_info.get("hull_skin", "")))
	var turret_part: TankParts.Part = TankParts.get_part(TankParts.Kind.TURRET,
		str(model_info.get("turret_key", "")), int(model_info.get("turret_modification", 0)), str(model_info.get("turret_skin", "")))
	var mount: Vector3 = model_info.get("mount", Vector3(0.0, 1.5, 0.0))

	# The deck: the rear of the hull box, at the deck's real height there.
	var hull_box: AABB = hull_part.bounds if hull_part != null else AABB(Vector3(-1.65, 0.0, -2.6), Vector3(3.3, 1.5, 5.2))
	var deck_z: float = hull_box.end.z - DECK_FROM_REAR * hull_box.size.z
	var deck_y: float = _deck_height(hull_part, mount.y)
	_deck_extents = Vector3(DECK_HALF_WIDTH * hull_box.size.x, SINK_M, DECK_HALF_LENGTH * hull_box.size.z)
	_deck_anchor = Node3D.new()
	_deck_anchor.name = "BurnDeckAnchor"
	_deck_anchor.position = Vector3(hull_box.get_center().x, deck_y - SINK_M, deck_z)
	hull_root.add_child(_deck_anchor)
	_light_position = Vector3(0.0, mount.y + LIGHT_HEIGHT_M, (deck_z + mount.z) * 0.5) - _deck_anchor.position

	# The gun: along the top of the turret's front half, where the barrel is.
	var turret_box: AABB = turret_part.bounds if turret_part != null else AABB(Vector3(-0.6, 0.0, -1.8), Vector3(1.2, 0.9, 2.6))
	var gun_z: float = turret_box.position.z + GUN_FROM_FRONT * turret_box.size.z
	_gun_anchor = Node3D.new()
	_gun_anchor.name = "BurnGunAnchor"
	_gun_anchor.position = Vector3(turret_box.get_center().x, turret_box.end.y - SINK_M, gun_z)
	turret_root.add_child(_gun_anchor)
	# The barrel smokes near its muzzle end (the first `muzzle*` marker, 0.4 m back from it).
	var muzzles: Array = model_info.get("muzzles", [])
	var muzzle: Vector3 = muzzles[0] if not muzzles.is_empty() else Vector3(0.0, turret_box.end.y, turret_box.position.z)
	_gun_smoke_offset = muzzle + Vector3(0.0, 0.05, 0.4) - _gun_anchor.position

	# The heat this tank had before a rebuild (a turret swap while burning) comes back on the new anchors.
	var heat: float = _heat
	_heat = 0.0
	set_amount(heat)


## THE per-change call: [param heat] is the eased 0..1 burn level PlayerTank keeps. Builds the fire on
## the first warmth, drives every count, colour and the light from it, and at 0 lets the fire die down
## on its own (the emitters are freed [constant LINGER_S] later).
func set_amount(heat: float) -> void:
	heat = clampf(heat, 0.0, 1.0)
	if is_equal_approx(heat, _heat) and (heat > 0.0 or not _built):
		return
	_heat = heat
	_levels = levels_for(heat)
	if heat > 0.0:
		_cold_for_s = -1.0
		if not _built:
			_build_systems()
	elif _built and _cold_for_s < 0.0:
		_cold_for_s = 0.0
	_apply_levels()
	set_process(_built)


## Puts the fire out at once: no new puff or ember, and the light off. What is already in the air
## finishes on its own. Death and respawn (TankModel.as:768, TankDeathGraphicEffect.as:90).
func clear() -> void:
	_heat = 0.0
	_levels = Vector4.ZERO
	if _built:
		_cold_for_s = maxf(_cold_for_s, 0.0)
	_apply_levels()


## x fire (drives only the light since the flame particles were removed), y smoke, z soot (how dark the
## smoke is), w embers, each 0..1, for a heat of [param heat].
static func levels_for(heat: float) -> Vector4:
	return Vector4(
		smoothstep(FLAME_FROM, FLAME_FULL, heat),
		smoothstep(SMOKE_FROM, SMOKE_FULL, heat),
		smoothstep(SOOT_FROM, SOOT_FULL, heat),
		smoothstep(EMBER_FROM, EMBER_FULL, heat))


## For the checks: the heat, the four levels, whether the fire is built, and its pieces.
func heat() -> float:
	return _heat


func levels() -> Vector4:
	return _levels


func is_built() -> bool:
	return _built


func emitters() -> Array[GPUParticles3D]:
	var out: Array[GPUParticles3D] = []
	for emitter: GPUParticles3D in [_deck_smoke, _gun_smoke, _embers]:
		if emitter != null and is_instance_valid(emitter):
			out.append(emitter)
	return out


func fire_light() -> OmniLight3D:
	return _light if _light != null and is_instance_valid(_light) else null


func _process(delta: float) -> void:
	if not _built:
		set_process(false)
		return
	_time_s += delta
	if _cold_for_s >= 0.0:
		_cold_for_s += delta
		if _cold_for_s >= LINGER_S:
			_free_systems()
			set_process(false)
			return
	if _light != null and is_instance_valid(_light):
		var t: float = _time_s * TAU
		var flicker: float = 1.0 \
			+ FLICKER_DEPTH.x * sin(t * FLICKER_HZ.x + _phase.x) \
			+ FLICKER_DEPTH.y * sin(t * FLICKER_HZ.y + _phase.y) \
			+ FLICKER_DEPTH.z * sin(t * FLICKER_HZ.z + _phase.z)
		_light.light_energy = LIGHT_ENERGY * _levels.x * flicker
		_light.visible = _levels.x > 0.001


func _exit_tree() -> void:
	_free_systems()
	_free_anchors()


# --- Building --------------------------------------------------------------------------------------


func _build_systems() -> void:
	if _deck_anchor == null or not is_instance_valid(_deck_anchor) or _gun_anchor == null or not is_instance_valid(_gun_anchor):
		return
	var ratio: float = 1.0 if GraphicsSettings.soft_particles_enabled() else LOW_QUALITY_RATIO
	var fade: float = SOFT_FADE_M if GraphicsSettings.soft_particles_enabled() else 0.0
	var smoke_sheet: WeaponAssets.Sheet = WeaponAssets.sheet(SMOKE_SHEET_FILE, SMOKE_CELL_PX, SMOKE_CELL_PX, SMOKE_FPS)

	# No flame emitters: the owner had the flame particles removed on 2026-09-24 (docs/WEAPONS_SPEC.md
	# §6.4). The reference draws no fire on an overheating vulcan at all (TankSkin.as:308-336).

	# Smoke: fresh soot, then older and greyer, puffs growing as they rise and drift, a random roll.
	var smoke_ramp: Gradient = _gradient([0.0, 0.07, 0.35, 0.70, 1.0], [
		Color(0.05, 0.045, 0.04, 0.0), Color(0.03, 0.028, 0.026, 0.66), Color(0.045, 0.045, 0.045, 0.55),
		Color(0.08, 0.08, 0.08, 0.30), Color(0.12, 0.12, 0.12, 0.0)])
	var smoke_growth: Curve = _curve([Vector2(0.0, 0.30), Vector2(1.0, 1.0)])
	if smoke_sheet != null:
		var deck_smoke_process: ParticleProcessMaterial = _process_material(_deck_extents * Vector3(0.8, 1.0, 0.8),
			Vector2(1.4, 2.2), 14.0, Vector3(0.3, 0.35, 0.15), 0.35, Vector2(0.9, 1.3), smoke_growth, smoke_ramp,
			Vector2(-180.0, 180.0), Vector2(0.4, 0.7))
		_turbulence(deck_smoke_process)
		_deck_smoke = _emitter("DeckSmoke", _deck_anchor, Vector3(0.0, SINK_M + 0.2, 0.0), _count(DECK_SMOKE_COUNT, ratio),
			DECK_SMOKE_LIFE_S, deck_smoke_process, _quad(DECK_SMOKE_SIZE_M, 0.0), _smoke_material(smoke_sheet, fade), true)
		var gun_smoke_process: ParticleProcessMaterial = _process_material(Vector3(0.12, 0.05, 0.12),
			Vector2(1.0, 1.6), 12.0, Vector3(0.25, 0.3, 0.1), 0.35, Vector2(0.8, 1.2), smoke_growth, smoke_ramp,
			Vector2(-180.0, 180.0), Vector2(0.4, 0.7))
		_turbulence(gun_smoke_process)
		_gun_smoke = _emitter("GunSmoke", _gun_anchor, _gun_smoke_offset, _count(GUN_SMOKE_COUNT, ratio), GUN_SMOKE_LIFE_S,
			gun_smoke_process, _quad(GUN_SMOKE_SIZE_M, 0.0), _smoke_material(smoke_sheet, fade), true)

	# Embers: small bright dots thrown up out of the deck fire, falling back, dimming to red.
	var ember_ramp: Gradient = _gradient([0.0, 0.40, 0.80, 1.0], [
		Color(1.0, 0.85, 0.50, 1.0), Color(1.0, 0.50, 0.12, 1.0), Color(0.70, 0.18, 0.03, 0.70), Color(0.30, 0.05, 0.0, 0.0)])
	var ember_process: ParticleProcessMaterial = _process_material(_deck_extents, Vector2(1.6, 3.2), 35.0,
		Vector3(0.0, -1.4, 0.0), 0.4, Vector2(0.045, 0.09), _curve([Vector2(0.0, 1.0), Vector2(1.0, 0.6)]), ember_ramp,
		Vector2.ZERO, Vector2.ZERO)
	_turbulence(ember_process)
	_embers = _emitter("Embers", _deck_anchor, Vector3(0.0, SINK_M, 0.0), _count(EMBER_COUNT, ratio), EMBER_LIFE_S,
		ember_process, _quad(1.0, 0.0), _ember_material(fade), false)

	# The light.
	_light = OmniLight3D.new()
	_light.name = "FireLight"
	_light.light_color = LIGHT_COLOUR
	_light.omni_range = LIGHT_RANGE_M
	_light.omni_attenuation = 1.2
	_light.shadow_enabled = false
	_light.light_energy = 0.0
	_light.visible = false
	_light.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	_light.position = _light_position
	_deck_anchor.add_child(_light)
	# Not a shot light: it lights from Lighting Medium up and never casts a shadow (it stands inside
	# the fire above the hull, whose own geometry would black it out).
	GraphicsSettings.register_effect_light(_light, false)
	# Built: set_amount builds once per warm-up and _process runs the light and the linger (the flag the
	# deck-flame emitter used to double as).
	_built = true


## One emitter under [param anchor]: world-space, shadowless, on the effect layer, not emitting yet.
static func _emitter(node_name: String, anchor: Node3D, offset: Vector3, count: int, life_s: float,
		motion: ParticleProcessMaterial, quad: QuadMesh, material: ShaderMaterial, depth_sorted: bool) -> GPUParticles3D:
	var emitter: GPUParticles3D = GPUParticles3D.new()
	emitter.name = node_name
	emitter.position = offset
	emitter.amount = maxi(count, 1)
	emitter.lifetime = life_s
	emitter.randomness = 0.35
	emitter.local_coords = false
	emitter.process_material = motion
	emitter.draw_pass_1 = quad
	emitter.material_override = material
	emitter.visibility_aabb = VISIBILITY
	emitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	emitter.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	emitter.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	if depth_sorted:
		emitter.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	emitter.amount_ratio = 0.0
	emitter.emitting = false
	anchor.add_child(emitter)
	return emitter


static func _process_material(extents: Vector3, speed: Vector2, spread_degrees: float, gravity: Vector3,
		damping: float, scale_range: Vector2, growth: Curve, colour: Gradient, angle_degrees: Vector2,
		anim_speed: Vector2) -> ParticleProcessMaterial:
	var motion: ParticleProcessMaterial = ParticleProcessMaterial.new()
	motion.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	motion.emission_box_extents = extents
	motion.direction = Vector3.UP
	motion.spread = spread_degrees
	motion.initial_velocity_min = speed.x
	motion.initial_velocity_max = speed.y
	motion.gravity = gravity
	motion.damping_min = damping
	motion.damping_max = damping
	motion.scale_min = scale_range.x
	motion.scale_max = scale_range.y
	var growth_texture: CurveTexture = CurveTexture.new()
	growth_texture.curve = growth
	motion.scale_curve = growth_texture
	var colour_texture: GradientTexture1D = GradientTexture1D.new()
	colour_texture.gradient = colour
	motion.color_ramp = colour_texture
	motion.angle_min = angle_degrees.x
	motion.angle_max = angle_degrees.y
	motion.anim_speed_min = anim_speed.x
	motion.anim_speed_max = anim_speed.y
	motion.anim_offset_min = 0.0
	motion.anim_offset_max = 1.0
	return motion


static func _turbulence(motion: ParticleProcessMaterial) -> void:
	motion.turbulence_enabled = true
	motion.turbulence_noise_strength = 0.6
	motion.turbulence_noise_scale = 3.0
	motion.turbulence_noise_speed = Vector3(0.0, 0.4, 0.0)
	motion.turbulence_influence_min = 0.06
	motion.turbulence_influence_max = 0.16


## A square quad of [param size_m] metres, its centre raised by [param raise] of its size (the smoke and
## the embers pass 0, so the particle sits at the quad's middle).
static func _quad(size_m: float, raise: float) -> QuadMesh:
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(size_m, size_m)
	quad.center_offset = Vector3(0.0, raise * size_m, 0.0)
	return quad


func _smoke_material(sheet: WeaponAssets.Sheet, fade: float) -> ShaderMaterial:
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = SMOKE_SHADER
	material.set_shader_parameter(&"sprite_texture", sheet.texture)
	material.set_shader_parameter(&"anim_columns", sheet.columns)
	material.set_shader_parameter(&"anim_rows", sheet.rows)
	material.set_shader_parameter(&"fade_distance", fade * 2.0)
	material.set_shader_parameter(&"density", SMOKE_DENSITY)
	_smoke_materials.append(material)
	return material


func _ember_material(fade: float) -> ShaderMaterial:
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = FLAME_SHADER
	material.set_shader_parameter(&"sprite_texture", _ember_dot())
	material.set_shader_parameter(&"anim_columns", 1)
	material.set_shader_parameter(&"anim_rows", 1)
	material.set_shader_parameter(&"fade_distance", fade * 0.5)
	material.set_shader_parameter(&"intensity", EMBER_GAIN)
	_flame_materials.append(material)
	return material


static func _ember_dot() -> Texture2D:
	if _ember_texture == null:
		var gradient: Gradient = _gradient([0.0, 0.35, 1.0], [Color(1, 1, 1, 1), Color(1, 1, 1, 0.8), Color(1, 1, 1, 0)])
		var dot: GradientTexture2D = GradientTexture2D.new()
		dot.gradient = gradient
		dot.fill = GradientTexture2D.FILL_RADIAL
		dot.fill_from = Vector2(0.5, 0.5)
		dot.fill_to = Vector2(0.5, 0.0)
		dot.width = 32
		dot.height = 32
		_ember_texture = dot
	return _ember_texture


static func _gradient(offsets: Array, colours: Array) -> Gradient:
	var gradient: Gradient = Gradient.new()
	gradient.offsets = PackedFloat32Array(offsets)
	gradient.colors = PackedColorArray(colours)
	return gradient


static func _curve(points: Array) -> Curve:
	var curve: Curve = Curve.new()
	for point: Vector2 in points:
		curve.add_point(point)
	return curve


static func _count(full: int, ratio: float) -> int:
	return maxi(int(roundf(float(full) * ratio)), 1)


# --- Levels -------------------------------------------------------------------------------------


func _apply_levels() -> void:
	# The fire level no longer drives any emitter (the flame particles were removed, 2026-09-24); it still
	# switches the light off below FLAME_FROM.
	var flame: float = _levels.x
	_set_rate(_deck_smoke, _levels.y)
	_set_rate(_gun_smoke, _levels.y * lerpf(1.0, 0.6, _levels.z))
	_set_rate(_embers, _levels.w)
	for material: ShaderMaterial in _smoke_materials:
		material.set_shader_parameter(&"soot", _levels.z)
	if _light != null and is_instance_valid(_light) and flame <= 0.001:
		_light.light_energy = 0.0
		_light.visible = false


## [param level] of the emitter's full count leaves it, and emission stops at 0 (what is in the air
## finishes).
static func _set_rate(emitter: GPUParticles3D, level: float) -> void:
	if emitter == null or not is_instance_valid(emitter):
		return
	emitter.amount_ratio = clampf(level, 0.0, 1.0)
	var on: bool = level > 0.001
	if emitter.emitting != on:
		emitter.emitting = on


func _free_systems() -> void:
	for node: Node in [_deck_smoke, _gun_smoke, _embers, _light]:
		if node != null and is_instance_valid(node):
			node.queue_free()
	_deck_smoke = null
	_gun_smoke = null
	_embers = null
	_light = null
	_flame_materials.clear()
	_smoke_materials.clear()
	_cold_for_s = -1.0
	_built = false


func _free_anchors() -> void:
	for anchor: Node3D in [_deck_anchor, _gun_anchor]:
		if anchor != null and is_instance_valid(anchor):
			anchor.queue_free()
	_deck_anchor = null
	_gun_anchor = null


# --- Measuring --------------------------------------------------------------------------------------


## The top of [param part]'s own mesh (the hull without its tracks) at the deck fire, metres: the highest
## triangle straight below three points across the deck. TankParts measured it once, from the mesh arrays,
## when it prepared the part ([member TankParts.Part.deck_top_y]); nothing is read back from the mesh here.
## Falls back to [param fallback] (the turret mount's height) when the part is missing or nothing was hit.
static func _deck_height(part: TankParts.Part, fallback: float) -> float:
	if part == null or not is_finite(part.deck_top_y):
		return fallback
	return part.deck_top_y
