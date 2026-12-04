class_name TankDust
extends Node3D
## RSC's track dust (AS/alternativa/tanks/battle/Dust.as): one per battle (`BattleScene3D.as:155-159`), with the map's
## settings (`BattleController.as:1999`: `Waqi(dustAlpha, dustDensity, dustFarDistance, dustNearDistance, 110001,
## dustSize)`, read here from `MapData.visual` by [method configure_for]). RSC (x, y, z) is Godot (x, z, −y) and its
## centimetres are × 0.01 here.
##
##   * DRIVING (`update`, :86-101): every ACTIVE tank — alive, not a phantom (:95; [method PlayerTank._dust_allowed]) —
##     raises `cinizyz(tank, 100 cm/s, dustDensity)` every rendered frame while the dust and the soft particles are on
##     (:90). Here it is every 60 Hz track step ([method PlayerTank._advance_tracks], ASSUMPTION A-V1-2), and only with
##     Particles at Medium or better ([method GraphicsSettings.soft_particles_enabled], RSC's `softTransparency`;
##     RSC's own "dust" checkbox is not ported, ASSUMPTION A-V1-8).
##   * FIRING (`Tank.fufyvi(n = 7)`, AS/alternativa/tanks/battle/objects/tank/Tank.as:438-447): a shot makes
##     `cinizyz(tank, 0, 0.9)` [constant SHOT_PUFF_CALLS] times — called from every local and remote shot of the six
##     turrets that have it ([method PlayerTank._on_weapon_shot_fired]).
##   * ONE `cinizyz` ([method plan_puffs], Dust.as:103-142): the threshold drops to 5 cm/s while the treads run against
##     each other; the left track first, its side bias `hull × (−100, 0, 0)` cm/s, then the right with `(+100, 0, 0)`;
##     each wheel ray of the track faster than the threshold emits under the density, its intensity 1 past 500 cm/s and
##     `0.3 + speed / 712` below, at its origin ± 50 cm per axis, with the bias's world-up component set to 100 cm/s and
##     every axis then jittered ± 20 cm/s — the jitter adding up over that track's puffs, as RSC jitters its one vector.
##   * ONE PUFF (`pifukit`, :144-158): `dustSize × scale × (1 + rand)` across, alpha `dustAlpha × intensity`, a random
##     roll; drawn by tank_dust.gdshader (the motion, the growth, the frames, the distance and depth fades).
##
## The puffs are instances of one [MultiMeshInstance3D] ring of [constant POOL_SIZE] (RSC pools them without a bound,
## ASSUMPTION A-V1-4: the oldest is overwritten). The node hangs under the scene root BESIDE the [WeaponField] (its
## puffs are no weapon effect), on [constant GraphicsSettings.WEAPON_VISUAL_LAYER]. Nothing is built or planned under
## --headless (the bots' worker draws nothing) — except for the dev tools, which ask with [method seed_for_tools].
##
## On a SNOW battle (winter, winter night: [SnowSurface]) the same puffs get the snow look of [constant SnowSurface.DUST_LOOKS]
## — fewer and smaller at low speed, a lower and calmer rise, a light gravity, a longer life with a soft fade-in and
## fade-out, near white by day and cooler and dimmer at night. An empty look (every other map) is RSC's dust, number for number.

## RSC's `fufyvi` calls per shot (Tank.as:438-447): 7 for smoky (AS/alternativa/tanks/models/weapon/smoky/Fiwyge.as:127,
## Tujepeku.as:92), thunder (AS/obfuscation/jihadufef/Masevyfe.as:140, Ciwenukic.as:82), railgun
## (AS/obfuscation/zoniseg/Gyly.as:164, Fupufigu.as:92, :151), ricochet (AS/obfuscation/fatik/Docokesy.as:164,
## Cykulez.as:57) and shaft (AS/alternativa/tanks/models/weapon/shaft/Hora.as:660, Dilewa.as:126); 1 for twins
## (`fufyvi(1)`, AS/obfuscation/venu/Duq.as:148, Jyk.as:59). Firebird, freeze and isida raise none; hammer, vulcan and
## striker are not RSC's and raise none either.
const SHOT_PUFF_CALLS: Dictionary = {"smoky": 7, "thunder": 7, "railgun": 7, "ricochet": 7, "shaft": 7, "twins": 1}
## `fufyvi` → `cinizyz(this, 0, 0.9)` (Tank.as:444): a shot's speed threshold (m/s) and density.
const SHOT_THRESHOLD: float = 0.0
const SHOT_DENSITY: float = 0.9
## `update` → `cinizyz(tank, 100, micubew)` (Dust.as:97): the drive's threshold, m/s; its density is the map's.
const DRIVE_THRESHOLD: float = 1.0
## `_arg_2 = 5` while `left.speed × right.speed < 0` (Dust.as:108-111), m/s.
const SPIN_THRESHOLD: float = 0.05
## `bias = (100, 0, 0)` (Dust.as:26) and `_arg_3.z = 100` (:136), m/s.
const SIDE_SPEED: float = 1.0
const UP_SPEED: float = 1.0
## `hireno(_arg_3, 20)` and `hireno(zylane, 50)` (Dust.as:59-64, :135-137), m/s and m.
const VELOCITY_JITTER: float = 0.2
const POSITION_JITTER: float = 0.5
## The intensity (Dust.as:133): 1 past 500 cm/s, else `0.3 + speed / 712` (speed in cm/s).
const FULL_INTENSITY_SPEED: float = 5.0
const INTENSITY_BASE: float = 0.3
const INTENSITY_SPEED_CM: float = 712.0
## `zowibyro = 1` (Dust.as:24, :154): a puff is `dustSize × scale × (1 + zowibyro × rand)` across.
const SIZE_SPREAD: float = 1.0
## `Kahaciw.init(..., 0.01)` (Dust.as:152; Kahaciw.as:46-48): +0.01 of the size per rendered frame, × 60 fps.
const GROWTH_PER_SECOND: float = 0.6
## `Kekebeky.init(..., 130, ...)` (Dust.as:155), metres.
const SOFT_ATTENUATION_M: float = 1.30
## The dust particle 110001 (K/client/UserSocket.kt:883 `dustParticle = 110001`; D/resources/auth.json:360-371 w32 h32
## numFrames 17 fps 30 over a 480 × 32 strip: 15 cells, `min(cells, numFrames)` = 15 frames,
## AS/alternativa/tanks/utils/GraphicsUtils.as:85-103), imported by tools/import_rsc_tank.gd; played once (`pof = 1`,
## Kekebeky.as:52, :68-76): 0.5 s.
const SHEET_PATH: String = "res://assets/rsc_tank/dust.png"
const CELL_PX: int = 32
const FRAMES: int = 15
const FPS: float = 30.0
const LIFE: float = float(FRAMES) / FPS
const SHADER_PATH: String = "res://scenes/battle/tank_dust.gdshader"
## The ring's puffs (ASSUMPTION A-V1-4): at 60 Hz a full field of tanks driving fast stays well under it.
const POOL_SIZE: int = 1024
## `Dust.gema`: `wilurip() / 600` (Dust.as:76-79) — the hull's reach of scale 1, metres.
const HULL_REACH_PER_SCALE: float = 6.0
## Every RSC map's dust block (D/maps/arena/summer-day.json:20-25, the 95 summer files alike; winter
## D/maps/2042/winter-day.json:20-25 differs only in dustAlpha 0.9) — MapThemeDefaults.VISUALS — in metres: the
## settings of a battle no map configured.
const SUMMER_SETTINGS: Dictionary = {"alpha": 0.75, "density": 0.15, "far_m": 70.0, "near_m": 50.0, "size_m": 2.0}
## Tanki units (cm) per metre, for the map's distances and size.
const UNITS_PER_METRE: float = 100.0
## The ring's culling box: every puff of a battle map, world metres.
const CULL_BOX: AABB = AABB(Vector3(-2000.0, -500.0, -2000.0), Vector3(4000.0, 1000.0, 4000.0))
const GROUP: StringName = &"tank_dust"
const NODE_NAME: StringName = &"TankDust"

## One dust node per SceneTree (its instance id → TankDust), like WeaponField's: the dev tools build several trees in one
## process. The settings are kept per tree too, so a tree configured before its node exists (or under --headless) keeps
## them. Neither outlives its owner: a dust node that leaves the tree takes its entry with it ([method _exit_tree]), and
## the settings go when the node that stored them leaves (the battle screen, [method configure_for]) — nothing of a left
## battle stays here.
static var _nodes: Dictionary = {}
static var _settings: Dictionary = {}
static var _rng: RandomNumberGenerator = null
## Dev tools only ([method seed_for_tools]): plan the puffs even with no node to draw them (under --headless) and keep
## the last plan for [method last_plan_for_tools].
static var _tools_recording: bool = false
static var _last_plan: Array[Dictionary] = []

var _multimesh: MultiMesh = null
var _material: ShaderMaterial = null
## The next instance of the ring to write, and how many were ever written (the drawn count until the ring is full).
var _next: int = 0
var _written: int = 0
## The node's clock, seconds: what a puff's birth is stamped with and what the shader ages it by.
var _clock: float = 0.0


## The dust of [param node]'s battle: the one a previous call made (or one already in the tree), or a fresh one added
## to the scene root (deferred, as [method WeaponField.for_node] adds its field). Null under --headless and when
## [param node] is not in a tree.
static func for_node(node: Node) -> TankDust:
	if node == null or not node.is_inside_tree() or DisplayServer.get_name() == "headless":
		return null
	var tree: SceneTree = node.get_tree()
	var key: int = tree.get_instance_id()
	var cached: Variant = _nodes.get(key, null)
	if is_instance_valid(cached):
		return cached as TankDust
	for member: Node in tree.get_nodes_in_group(GROUP):
		var found: TankDust = member as TankDust
		if found != null and not found.is_queued_for_deletion():
			_nodes[key] = found
			return found
	var dust: TankDust = _build(POOL_SIZE)
	dust.add_to_group(GROUP)
	dust._apply_settings(_settings.get(key, SUMMER_SETTINGS) as Dictionary)
	dust._apply_look(SnowSurface.dust_look_for(node))
	var host: Node = tree.current_scene if tree.current_scene != null else tree.root
	host.add_child.call_deferred(dust)
	_nodes[key] = dust
	return dust


## The map's dust settings for [param node]'s battle, from its `MapData.visual` block [param visual] (the dust keys,
## Tanki units; a missing key keeps the summer value). The battle screen calls it as the map loads; the settings stay
## until [param node] leaves the tree (or another call replaces them). Every call connects its own one-shot
## `tree_exiting` eraser, and only the one whose dictionary is still stored erases: a screen that calls it again (a map
## reload) carries the earlier, now inert, connections until it leaves.
static func configure_for(node: Node, visual: Dictionary) -> void:
	if node == null or not node.is_inside_tree():
		return
	var settings: Dictionary = settings_from(visual)
	var key: int = node.get_tree().get_instance_id()
	_settings[key] = settings
	node.tree_exiting.connect(func() -> void:
		if is_same(_settings.get(key), settings):
			_settings.erase(key), CONNECT_ONE_SHOT)
	var dust: TankDust = for_node(node)
	if dust != null:
		dust._apply_settings(settings)
		dust._apply_look(SnowSurface.dust_look_for(node))


## The settings [method plan_puffs] reads, metres, from a map's visual block (`dustAlpha`, `dustDensity`,
## `dustFarDistance`, `dustNearDistance`, `dustSize`).
static func settings_from(visual: Dictionary) -> Dictionary:
	return {
		"alpha": float(visual.get("dustAlpha", SUMMER_SETTINGS["alpha"])),
		"density": float(visual.get("dustDensity", SUMMER_SETTINGS["density"])),
		"far_m": float(visual.get("dustFarDistance", float(SUMMER_SETTINGS["far_m"]) * UNITS_PER_METRE)) / UNITS_PER_METRE,
		"near_m": float(visual.get("dustNearDistance", float(SUMMER_SETTINGS["near_m"]) * UNITS_PER_METRE)) / UNITS_PER_METRE,
		"size_m": float(visual.get("dustSize", float(SUMMER_SETTINGS["size_m"]) * UNITS_PER_METRE)) / UNITS_PER_METRE,
	}


## The settings of [param node]'s battle: what [method configure_for] stored, summer otherwise.
static func settings_for(node: Node) -> Dictionary:
	if node == null or not node.is_inside_tree():
		return SUMMER_SETTINGS
	return _settings.get(node.get_tree().get_instance_id(), SUMMER_SETTINGS) as Dictionary


## A hull's dust scale (`Dust.gema`, Dust.as:76-79): `wilurip() / 600`, with `refib = |(hx, hy, H/2)| + |H/2 − hz|` and
## `H = 2hz − (25 − 10) cm` (Tank.as:501-507, :751-756; AS/alternativa/tanks/battle/objects/tank/Cuqubyci.as:90-98;
## hx, hy, hz the half extents), the 15 cm being [constant PlayerTank.TRACK_CLEARANCE]; [param hull_size] is
## [method PlayerTank.get_hull_size] (width, height, length).
static func dust_scale(hull_size: Vector3) -> float:
	var clearance: float = PlayerTank.TRACK_CLEARANCE
	var half_height: float = hull_size.y * 0.5 - clearance * 0.5
	var reach: float = Vector3(hull_size.x * 0.5, hull_size.z * 0.5, half_height).length() + clearance * 0.5
	return reach / HULL_REACH_PER_SCALE


## RSC's `cinizyz` (Dust.as:103-142) over one tank's wheel rays — [param grounded], [param speeds] (m/s over what each
## stands on) and world [param origins], left track first ([constant PlayerTank.WHEELS_PER_TRACK] each) — for a hull of
## [param hull_basis] whose treads run at [param track_speeds] (x left, y right), with the speed [param threshold]
## (m/s), the [param density], the tank's [param tank_scale] ([method dust_scale]) and the battle's [param settings]. The
## random draws come from [param rng] in RSC's order: per ray faster than the threshold the density test, then on a
## puff three position jitters, three velocity jitters, the size and the roll. Pure: the puffs, each
## `{ray, position, velocity, size, roll, alpha, life, frames, fps}`.
static func plan_puffs(grounded: PackedByteArray, speeds: PackedFloat32Array, origins: PackedVector3Array, hull_basis: Basis,
		track_speeds: Vector2, threshold: float, density: float, tank_scale: float, settings: Dictionary,
		rng: RandomNumberGenerator, look: Dictionary = {}) -> Array[Dictionary]:
	var puffs: Array[Dictionary] = []
	var rays: int = mini(mini(grounded.size(), speeds.size()), origins.size())
	if track_speeds.x * track_speeds.y < 0.0:
		threshold = SPIN_THRESHOLD
	var alpha: float = float(settings.get("alpha", SUMMER_SETTINGS["alpha"]))
	var size_m: float = float(settings.get("size_m", SUMMER_SETTINGS["size_m"]))
	# The snow look ([constant SnowSurface.DUST_LOOKS]); every default below is the RSC puff, so an empty look plans exactly
	# what this planned before it had one (the random draws stay in RSC's order whatever the look).
	var alpha_scale: float = float(look.get("alpha_scale", 1.0))
	var up_speed: float = UP_SPEED * float(look.get("up_scale", 1.0))
	var side_speed: float = SIDE_SPEED * float(look.get("side_scale", 1.0))
	var size_floor: float = float(look.get("size_floor", 1.0))
	var life: float = float(look.get("life_s", LIFE))
	var fps: float = float(FRAMES) / life
	for side: int in [-1, 1]:
		var first: int = 0 if side < 0 else PlayerTank.WHEELS_PER_TRACK
		var bias: Vector3 = hull_basis * Vector3(side_speed * float(side), 0.0, 0.0)
		for index: int in range(first, mini(first + PlayerTank.WHEELS_PER_TRACK, rays)):
			# `Tezy.speed` is 0 for a ray off the ground (Halibukyd.as:96-104).
			var speed: float = speeds[index] if grounded[index] != 0 else 0.0
			# On snow a slow tank kicks up less: the density and the size follow the speed from `size_floor` up to RSC's own.
			var speed_factor: float = 1.0
			if not look.is_empty():
				speed_factor = lerpf(size_floor, 1.0, clampf(speed / FULL_INTENSITY_SPEED, 0.0, 1.0))
			if not (speed > threshold and rng.randf() < density * speed_factor):
				continue
			var intensity: float = 1.0 if speed > FULL_INTENSITY_SPEED \
				else INTENSITY_BASE + speed * UNITS_PER_METRE / INTENSITY_SPEED_CM
			var puff_position: Vector3 = origins[index] + _jitter(rng, POSITION_JITTER)
			bias.y = up_speed
			bias += _jitter(rng, VELOCITY_JITTER)
			var puff_size: float = size_m * tank_scale * (1.0 + SIZE_SPREAD * rng.randf()) * speed_factor
			puffs.append({
				"ray": index,
				"position": puff_position,
				"velocity": bias,
				"size": puff_size,
				"roll": rng.randf() * TAU,
				"alpha": alpha * intensity * alpha_scale,
				"life": life,
				"frames": FRAMES,
				"fps": fps,
			})
	return puffs


## A shot's dust (`Tank.fufyvi`): [param calls] times [method plan_puffs] at the shot's threshold and density over
## [param tank]'s rays as its last track step left them; none with Particles below Medium.
static func emit_shot(tank: PlayerTank, calls: int) -> void:
	var dust: TankDust = for_node(tank)
	if dust == null and not _tools_recording:
		return
	var puffs: Array[Dictionary] = []
	if calls > 0 and GraphicsSettings.soft_particles_enabled():
		var settings: Dictionary = settings_for(tank)
		var rng: RandomNumberGenerator = _random()
		for _call: int in calls:
			puffs.append_array(_plan_for(tank, SHOT_THRESHOLD, SHOT_DENSITY, settings, rng))
	_emit(dust, puffs)


## One track step's driving dust (`Dust.update`): only for an ACTIVE tank ([method PlayerTank._dust_allowed]) with
## Particles at Medium or better, at the drive's threshold and the map's density.
static func emit_drive(tank: PlayerTank) -> void:
	var dust: TankDust = for_node(tank)
	if dust == null and not _tools_recording:
		return
	var puffs: Array[Dictionary] = []
	if GraphicsSettings.soft_particles_enabled() and tank._dust_allowed():
		var settings: Dictionary = settings_for(tank)
		puffs = _plan_for(tank, DRIVE_THRESHOLD, float(settings.get("density", SUMMER_SETTINGS["density"])), settings, _random())
	_emit(dust, puffs)


## One tiny puff at [method EffectMaterial.warm_spot] on a ring of its own, for WeaponWarmup to draw on a frame behind
## the loading overlay and free: the dust shader and its sheet are compiled and uploaded there instead of on the
## battle's first metre of driving.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var dust: TankDust = _build(1)
	if dust == null:
		return nodes
	field.add_effect(dust)
	dust.global_transform = Transform3D(Basis.IDENTITY, EffectMaterial.warm_spot(camera))
	var puff: Array[Dictionary] = [{"position": Vector3.ZERO, "velocity": Vector3.ZERO, "size": EffectMaterial.WARM_SIZE_M,
		"roll": 0.0, "alpha": 1.0}]
	dust._write(puff)
	nodes.append(dust)
	return nodes


## Dev tools only: the puffs' random draws from [param rng_seed] on, and every plan kept for
## [method last_plan_for_tools] — under --headless too, where nothing is drawn.
static func seed_for_tools(rng_seed: int) -> void:
	_random().seed = rng_seed
	_tools_recording = true


## Dev tools only: the puffs the last [method emit_shot] / [method emit_drive] planned.
static func last_plan_for_tools() -> Array[Dictionary]:
	return _last_plan


func _process(delta: float) -> void:
	_clock += delta
	_material.set_shader_parameter(&"now_s", _clock)


## The ring of [param pool_size] puffs on the dust shader, or null when the sheet or the shader is missing.
static func _build(pool_size: int) -> TankDust:
	var sheet: Texture2D = load(SHEET_PATH) as Texture2D
	var shader: Shader = load(SHADER_PATH) as Shader
	if sheet == null or shader == null:
		return null
	var dust: TankDust = TankDust.new()
	dust.name = NODE_NAME
	dust.top_level = true
	dust.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE
	var multimesh: MultiMesh = MultiMesh.new()
	# The format first: a MultiMesh takes no format change once it holds instances.
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = quad
	multimesh.instance_count = pool_size
	multimesh.visible_instance_count = 0
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter(&"sheet_texture", sheet)
	material.set_shader_parameter(&"frames", float(FRAMES))
	material.set_shader_parameter(&"cells", float(maxi(sheet.get_width() / CELL_PX, 1)))
	material.set_shader_parameter(&"fps", FPS)
	material.set_shader_parameter(&"growth_per_second", GROWTH_PER_SECOND)
	material.set_shader_parameter(&"fade_distance", SOFT_ATTENUATION_M)
	var instance: MultiMeshInstance3D = MultiMeshInstance3D.new()
	instance.name = "Puffs"
	instance.multimesh = multimesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	instance.custom_aabb = CULL_BOX
	instance.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	dust.add_child(instance)
	dust._multimesh = multimesh
	dust._material = material
	dust._apply_settings(SUMMER_SETTINGS)
	dust._apply_look({})
	return dust


## The node's entry of [member _nodes] goes with it: a tree whose dust left builds or finds a new one.
func _exit_tree() -> void:
	for key: Variant in _nodes.keys():
		if _nodes[key] == self:
			_nodes.erase(key)


## The map's near and far distances on the shader.
func _apply_settings(settings: Dictionary) -> void:
	_material.set_shader_parameter(&"near_m", float(settings.get("near_m", SUMMER_SETTINGS["near_m"])))
	_material.set_shader_parameter(&"far_m", float(settings.get("far_m", SUMMER_SETTINGS["far_m"])))


## The snow look ([constant SnowSurface.DUST_LOOKS], `{}` for RSC's dust) on the shader: the powder colour the puff moves
## toward (`tint`, by `tint_mix`), how long its 15 frames play (`fps`), the light gravity that pulls it down and the fade-in
## and fade-out of its alpha. The defaults are what the shader did before it had them, so an empty look is RSC's dust again.
func _apply_look(look: Dictionary) -> void:
	var tint: Color = look.get("tint", Color(1.0, 1.0, 1.0)) as Color
	_material.set_shader_parameter(&"tint", Vector3(tint.r, tint.g, tint.b))
	_material.set_shader_parameter(&"tint_mix", float(look.get("tint_mix", 0.0)))
	_material.set_shader_parameter(&"fps", float(FRAMES) / float(look.get("life_s", LIFE)))
	_material.set_shader_parameter(&"gravity", float(look.get("gravity", 0.0)))
	_material.set_shader_parameter(&"fade_in_s", float(look.get("fade_in_s", 0.0)))
	_material.set_shader_parameter(&"fade_out_from", float(look.get("fade_out_from", 1.0)))


## [param puffs] into the ring, born now: the origin where each starts, the first basis column its velocity, the custom
## data (birth, size, roll, alpha).
func _write(puffs: Array[Dictionary]) -> void:
	for puff: Dictionary in puffs:
		var velocity: Vector3 = puff.get("velocity", Vector3.ZERO)
		_multimesh.set_instance_transform(_next, Transform3D(Basis(velocity, Vector3.ZERO, Vector3.ZERO),
			puff.get("position", Vector3.ZERO)))
		_multimesh.set_instance_custom_data(_next, Color(_clock, float(puff.get("size", 0.0)), float(puff.get("roll", 0.0)),
			float(puff.get("alpha", 0.0))))
		_next = (_next + 1) % _multimesh.instance_count
		_written += 1
	_multimesh.visible_instance_count = -1 if _written >= _multimesh.instance_count else _written


## [method plan_puffs] over [param tank]'s rays, treads, hull and scale.
static func _plan_for(tank: PlayerTank, threshold: float, density: float, settings: Dictionary,
		rng: RandomNumberGenerator) -> Array[Dictionary]:
	return plan_puffs(tank.get_tread_grounded(), tank.get_tread_ray_speeds(), tank.get_tread_origins(), tank.global_basis,
		tank.get_track_speeds(), threshold, density, tank.get_dust_scale(), settings, rng, SnowSurface.dust_look_for(tank))


## Keeps [param puffs] as the last plan and writes them into [param dust], when there is one to draw them.
static func _emit(dust: TankDust, puffs: Array[Dictionary]) -> void:
	_last_plan = puffs
	if dust != null and not puffs.is_empty():
		dust._write(puffs)


## RSC's `hireno` (Dust.as:59-64): each of RSC's x, y, z moved by up to ± [param reach], drawn in that order and
## returned as Godot (x, z, −y).
static func _jitter(rng: RandomNumberGenerator, reach: float) -> Vector3:
	var x: float = (rng.randf() - 0.5) * 2.0 * reach
	var y: float = (rng.randf() - 0.5) * 2.0 * reach
	var z: float = (rng.randf() - 0.5) * 2.0 * reach
	return Vector3(x, z, -y)


static func _random() -> RandomNumberGenerator:
	if _rng == null:
		_rng = RandomNumberGenerator.new()
		_rng.randomize()
	return _rng
