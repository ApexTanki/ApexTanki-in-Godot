class_name StreamHd
extends Node3D
## The HD look of firebird's flame and freeze's frost: the original Tanki art (`fireball.png`, `snow_flake.png`), drawn as a
## dense stream of real 3D particles on the GPU in place of the original's 20 flat sprites (owner requests of 2026-10-07,
## "make shooting realistic ... 3D realtime shooting without impacting performance", and of 2026-10-14, "use original tanki
## shooting effects but more 3d visual and better effects"). It replaces what [StreamEffects] draws of the sprites
## (docs/WEAPONS_SPEC.md §2.8) and nothing else of the stream: the cone, the hits, the 20-particle ray-tested simulation, the
## lights, the sound, the smoke tunnel and the muzzle plane (the original's `shot.png` / `snow_breeze.png` strip, still drawn)
## all still run on the reference's numbers. [constant REPLACES_SPRITES] is the one switch back.
##
## What is drawn, all of it on the GPU, none of it per-particle on the CPU:
##   * sprites — [GPUParticles3D] instancing one quad. The art is the original's own flipbook at the original's frame rate,
##     coloured by the original's ColorTransform over the flight (white-hot, orange, then soot; freeze keeps its own blue),
##     through the same display-space composite as the original sprites (rendering/effect_colour.gdshaderinc). What is
##     new is how it stands in space: three times the particles at a third of the size, so the stream is a continuous
##     jet and not a row of balls; each sprite lies along the flow on screen and is stretched with it; it fades out
##     where it meets geometry and in the camera's face; the hot end glows and flickers; the frost is lit by its own
##     relief and glints as it turns. Written in [code]SPRITE_BODY[/code].
##   * embers (firebird) — tiny capsules stretched along their velocity, glowing white-yellow and cooling to red, thrown
##     wider than the cone and falling.
##   * ice shards (freeze) — small faceted bipyramids tumbling on all three axes, each facet flat with its own glint.
##
## Without the original's sheet (the data folder is missing, a unit test) the first HD pass's lumped-sphere puffs are drawn
## instead ([code]stream_puff.gdshader[/code]: a 3D noise volume pushes a sphere about and shades it by the eye ray's depth).
##
## The cost is bounded by construction: a fixed particle budget per stream (about 60 sprites and 30 accents), a shared
## mesh and material per kind and sheet, and a distance level of detail that thins a far stream's sprites ([method update]).

## The kind of a stream's look: [member StreamEffects.Look.hd_kind].
const KIND_NONE: int = 0
const KIND_FIRE: int = 1
const KIND_FROST: int = 2

## True: [StreamEffects] draws no flat sprite when it has this layer (the muzzle plane stays: it is the original's art and is
## already a plane in the world). False brings the reference's sprites back under the same effect, drawn beside the layer's own.
const REPLACES_SPRITES: bool = true

## False: no stream gets this layer and every stream draws the reference's flat sprites and plane, as before it existed. Only a
## benchmark sets it (tools/perf_battle.gd --stream-hd=off), for an A/B of what the layer costs; the game never does.
static var enabled: bool = true
## Profiling counters, read by tools/perf_battle.gd: how many times [method StreamEffects._update_hd] ran and the microseconds
## it took in all (the layer's whole per-frame script cost: the pose, one ray, the placement).
static var stat_updates: int = 0
static var stat_usec: int = 0

## Puffs alive at once per stream, at full detail. Firebird's has to be dense near the muzzle, where each is small.
const FIRE_PUFFS: int = 72
const FROST_PUFFS: int = 52
## The accents: embers and ice shards.
const EMBERS: int = 34
const SHARDS: int = 32
## The splash where the stream's axis meets the map: embers thrown off a wall or the ground, ice shards shattering on it.
const SPLASH_EMBERS: int = 16
const SPLASH_SHARDS: int = 12
const SPLASH_LIFETIME_S: float = 0.6

## Puff speed as a share of the look's `particleSpeed`: a stream that breaks up over its length, not a wall. The frost's slowest
## is faster than the flame's (owner request of 2026-10-14: its delivery as fast as the flamethrower's).
const PUFF_SPEED_MIN: float = 0.55
const FROST_SPEED_MIN: float = 0.75
const PUFF_SPEED_MAX: float = 1.0
## Where a puff is born, a sphere around the muzzle, metres.
const MUZZLE_RADIUS_M: float = 0.10
## The final size of a puff in metres across, a random pick between these (the sphere mesh is 1 m; the noise adds about a third).
const FIRE_PUFF_SIZE_M: Vector2 = Vector2(1.7, 3.0)
const FROST_PUFF_SIZE_M: Vector2 = Vector2(1.8, 3.0)
## A flame's buoyancy and a cold cloud's weight, metres per second squared.
const FIRE_RISE: float = 1.8
const FROST_SINK: float = -1.2
## Beyond this distance from the camera a stream's puffs thin, down to [constant FAR_DETAIL] of them at [constant FAR_M].
const NEAR_M: float = 28.0
const FAR_M: float = 85.0
const FAR_DETAIL: float = 0.4
## Metres over which a puff fades where it meets geometry (the player's soft-particles setting turns it off, as for every
## other effect).
const SOFT_DISTANCE_M: float = 1.1
## The noise volume's side in voxels: 32^3 is 32 KB and tiles seamlessly.
const VOLUME_SIDE: int = 32
## Half the cone of both streams, degrees (`coneAngle` 0.3490659 rad = 20 degrees, every modification of both turrets): what
## [method warm] builds the flight materials for.
const WARM_HALF_CONE_DEGREES: float = 10.0

## The sprite body (the original art): the final size of a sprite in metres across, a random pick between these. The original's
## 20 sprites grow from 0.5 m to 4 m (firebird) and 0.75 m to 4.5 m (freeze); three times the sprites are a third of the size.
const FIRE_SPRITE_SIZE_M: Vector2 = Vector2(1.5, 2.7)
const FROST_SPRITE_SIZE_M: Vector2 = Vector2(1.7, 2.9)
## A sprite is born at this share of its final size and has all of it from [constant SPRITE_FULL_AT] of its life on. The
## original grows 0.5 -> 4 m over half the range; a thin root and a gap before the body read as a flame that does not come out
## of the barrel (owner's screenshot of 2026-10-14), so the root is thicker and the body comes sooner.
const SPRITE_START_SHARE: float = 0.40
const SPRITE_FULL_AT: float = 0.35
## A flame's buoyancy and a cold cloud's weight for the sprite body, metres per second squared.
const FIRE_SPRITE_RISE: float = 1.4
const FROST_SPRITE_SINK: float = -0.8
## How much longer a sprite is than it is wide along the flow on screen.
const FIRE_STRETCH: float = 1.5
const FROST_STRETCH: float = 1.12
## What a frost sprite turns over its life, radians (the original: 3 rad/s; the shader scales it per sprite).
const FROST_SPIN_RAD: float = 3.2
## Metres over which a sprite fades where it meets geometry: the original's softAttenuation, 1.40 m.
const SPRITE_SOFT_DISTANCE_M: float = 1.4

## The sprite body's fragment and vertex code, under [EffectMaterial]'s header: unshaded, both faces, no depth write, premultiplied
## output through the original sprites' own display-space composite (`fx_composite`), so the art lands on the screen in the
## colours the reference drew it in, not in ACES's.
const SPRITE_BODY: String = """
uniform sampler2D sheet_texture : filter_linear, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// The sheet's cells: columns, rows.
uniform vec2 grid = vec2(10.0, 1.0);
// Passes over the flipbook in a sprite's life: the sheet's frame rate times the life, over its frames.
uniform float frame_loops = 2.8;
// Metres a sprite fades over where it meets geometry; 0 switches the fade off (the soft-particles setting).
uniform float fade_distance = 1.4;
// How much longer a sprite is along the flow than across it, on screen.
uniform float stretch = 1.5;
// Radians a sprite turns over its life (frost); 0: it lies along the flow (flame).
uniform float spin = 0.0;
// 1: firebird, the original's colour transform over the flight; 0: freeze, its own blue and its relief light.
uniform float flame = 1.0;
// The light the hot end and the glints add, linear.
uniform float glow = 0.55;
// How steep the frost's relief is read from the picture.
uniform float relief = 5.0;

varying float v_age;
varying float v_seed;

void vertex() {
	// INSTANCE_CUSTOM.y is the particle's age as a share of its life (ParticleProcessMaterial).
	v_age = clamp(INSTANCE_CUSTOM.y, 0.0, 1.0);
	v_seed = fract(sin(float(INSTANCE_ID) * 12.9898 + 4.1414) * 43758.5453);
	float size = length(MODEL_MATRIX[0].xyz);
	vec3 centre = MODEL_MATRIX[3].xyz;
	// The way the stream flows past the eye: from the muzzle (the emitter's own origin) to the sprite, in view space.
	vec3 flow = (VIEW_MATRIX * vec4(centre - NODE_POSITION_WORLD, 0.0)).xyz;
	float flow_len = length(flow.xy);
	float side_on = flow_len / max(length(flow), 0.0001);
	float roll = (v_seed * 2.0 - 1.0) * 3.14159265 + v_age * spin * (0.5 + v_seed);
	vec2 own = vec2(cos(roll), sin(roll));
	vec2 along = own;
	if (spin == 0.0 && flow_len > 0.0001) {
		vec2 flowing = flow.xy / flow_len;
		// A flame lies along the flow, a little off it, and never the other way round.
		float jitter = (v_seed - 0.5) * 0.7;
		flowing = vec2(flowing.x * cos(jitter) - flowing.y * sin(jitter), flowing.x * sin(jitter) + flowing.y * cos(jitter));
		if (dot(own, flowing) < 0.0) {
			own = -own;
		}
		along = normalize(mix(own, flowing, smoothstep(0.05, 0.35, side_on)));
	}
	vec2 across = vec2(-along.y, along.x);
	// Looking straight down the stream there is no flow to lie along and no stretch to show.
	float lengthen = mix(1.0, stretch, smoothstep(0.1, 0.5, side_on));
	vec2 corner = VERTEX.xy;
	vec2 offset = (along * corner.x * lengthen + across * corner.y) * size;
	// A camera-facing quad at the particle's place; only the stretch and the roll are its own.
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], vec4(centre, 1.0));
	VERTEX = vec3(offset, 0.0);
}

// The original's ColorTransform over a flame's flight (FlamethrowerSFXModel.colorTarnsforms): `t` is the share of the range
// flown. Multipliers, and offsets in 0..255 display levels. White-hot at the muzzle, orange, then soot, then gone.
void flame_transform(float t, out vec4 mul, out vec3 off) {
	const float T[6] = float[6](0.0, 0.05, 0.10, 0.65, 0.75, 1.0);
	const vec4 M[6] = vec4[6](vec4(1.0, 1.0, 1.0, 1.0), vec4(1.0, 1.0, 1.0, 1.0), vec4(1.0, 1.0, 1.0, 1.0),
		vec4(0.5, 0.3, 0.3, 1.0), vec4(0.0, 0.0, 0.0, 1.0), vec4(0.0, 0.0, 0.0, 0.0));
	const vec3 O[6] = vec3[6](vec3(100.0, 150.0, 100.0), vec3(50.0, 100.0, 60.0), vec3(100.0, 100.0, 40.0),
		vec3(50.0, 80.0, 50.0), vec3(50.0, 50.0, 50.0), vec3(20.0, 20.0, 20.0));
	mul = M[5];
	off = O[5] / 255.0;
	if (t <= 0.0) {
		mul = M[0];
		off = O[0] / 255.0;
		return;
	}
	for (int i = 1; i < 6; i++) {
		if (t <= T[i]) {
			float share = (t - T[i - 1]) / (T[i] - T[i - 1]);
			mul = mix(M[i - 1], M[i], share);
			off = mix(O[i - 1], O[i], share) / 255.0;
			return;
		}
	}
}

void fragment() {
	float frames = grid.x * grid.y;
	float cell = floor(fract(v_seed * 13.0 + v_age * frame_loops) * frames);
	vec2 uv = (vec2(mod(cell, grid.x), floor(cell / grid.x)) + UV) / grid;
	vec4 texel = texture(sheet_texture, uv);
	vec3 rgb = texel.rgb;
	float a = texel.a;
	vec3 extra = vec3(0.0);
	if (flame > 0.5) {
		vec4 mul;
		vec3 off;
		flame_transform(v_age, mul, off);
		rgb = clamp(rgb * mul.rgb + off, 0.0, 1.0);
		a = clamp(a * mul.a, 0.0, 1.0);
		float hot = 1.0 - smoothstep(0.0, 0.5, v_age);
		float flicker = 0.78 + 0.22 * sin(TIME * 31.0 + v_seed * 80.0);
		extra = vec3(1.0, 0.52, 0.14) * glow * hot * flicker * a;
	} else {
		// The picture's soft mist is faint on its own; lifted, the frost reads as a cloud with sparkles in it and not as confetti.
		a = 1.0 - pow(1.0 - a, 1.6);
		a *= 1.0 - smoothstep(0.62, 1.0, v_age);
		// Relief from the picture: the brightness read as a height, a light from the upper left of the picture. The sprite
		// turns, so the light slides over the flakes and they glint.
		vec2 px = 1.6 / vec2(textureSize(sheet_texture, 0));
		vec4 tx = texture(sheet_texture, uv + vec2(px.x, 0.0));
		vec4 ty = texture(sheet_texture, uv + vec2(0.0, px.y));
		float h0 = dot(texel.rgb, vec3(0.3333)) * texel.a;
		float hx = dot(tx.rgb, vec3(0.3333)) * tx.a;
		float hy = dot(ty.rgb, vec3(0.3333)) * ty.a;
		vec3 n = normalize(vec3((h0 - hx) * relief, (h0 - hy) * relief, 1.0));
		float lit = clamp(dot(n, normalize(vec3(-0.45, -0.55, 0.70))), 0.0, 1.0);
		rgb = clamp(rgb * (0.78 + 0.50 * lit), 0.0, 1.0);
		float twinkle = 0.55 + 0.45 * sin(TIME * 15.0 + v_seed * 90.0);
		extra = vec3(0.70, 0.90, 1.00) * glow * pow(lit, 5.0) * smoothstep(0.15, 0.7, h0) * twinkle * a;
	}
	// Soft contact with whatever the sprite is inside of, and a sprite that goes by the camera dissolves.
	float soft = 1.0;
	if (fade_distance > 0.0) {
		float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
		vec4 depth_view = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
		depth_view.xyz /= depth_view.w;
		// A sprite just out of the barrel fades over a fifth of that: the root of the stream stands on the ground it is aimed at.
		float reach = fade_distance * mix(0.2, 1.0, smoothstep(0.0, 0.3, v_age));
		soft = clamp(1.0 - smoothstep(depth_view.z + reach, depth_view.z, VERTEX.z), 0.0, 1.0);
	}
	float envelope = smoothstep(0.0, 0.012, v_age) * soft * smoothstep(0.6, 3.2, -VERTEX.z);
	vec4 fx = fx_composite(rgb, a * envelope, SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb + extra * envelope;
	ALPHA = fx.a;
}
"""

const PUFF_SHADER: Shader = preload("res://scenes/battle/weapons/stream_puff.gdshader")
const EMBER_SHADER: Shader = preload("res://scenes/battle/weapons/stream_ember.gdshader")
const SHARD_SHADER: Shader = preload("res://scenes/battle/weapons/stream_shard.gdshader")

## The one noise volume of the process, built on first use.
static var _volume: ImageTexture3D = null
## Shared meshes and materials: [0] is unused, [KIND_FIRE] and [KIND_FROST] follow.
static var _puff_mesh: SphereMesh = null
static var _ember_mesh: CapsuleMesh = null
static var _shard_mesh: ArrayMesh = null
static var _puff_materials: Array[ShaderMaterial] = [null, null, null]
static var _ember_material: ShaderMaterial = null
static var _shard_material: ShaderMaterial = null
## The sprite body's quad, shader and materials (one per kind, sheet and life: the sheet is what differs).
static var _sprite_mesh: QuadMesh = null
static var _sprite_shader_cache: Shader = null
static var _sprite_materials: Dictionary = {}

var _kind: int = KIND_NONE
var _puffs: GPUParticles3D = null
var _accents: GPUParticles3D = null
var _splash: GPUParticles3D = null
var _impacting: bool = false
var _lifetime_s: float = 1.0
var _full_puffs: int = 0
var _full_accents: int = 0
var _emitting: bool = false
var _detail: float = 1.0
var _finished_ms: int = -1


## The layer under [param parent] for a stream of [param kind], or null for [constant KIND_NONE]. [param reach_m] is the
## stream's range, [param speed_m_s] the look's `particleSpeed` and [param half_cone_rad] the half angle of the cone.
## [param sheet] is the original's flipbook of the stream (`fireball.png`, `snow_flake.png`) the body is drawn from; without
## one the body is the lumped-sphere fallback.
static func open(parent: Node3D, kind: int, reach_m: float, speed_m_s: float, half_cone_rad: float,
		sheet: WeaponAssets.Sheet = null) -> StreamHd:
	if not enabled or parent == null or kind == KIND_NONE or reach_m <= 0.0 or speed_m_s <= 0.0:
		return null
	var hd: StreamHd = StreamHd.new()
	hd.name = "StreamHd"
	hd._kind = kind
	hd._lifetime_s = maxf(reach_m / speed_m_s, 0.4)
	# Independent of the node it hangs from: it is placed in world space every frame.
	hd.top_level = true
	hd.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var fire: bool = kind == KIND_FIRE
	hd._full_puffs = FIRE_PUFFS if fire else FROST_PUFFS
	hd._full_accents = EMBERS if fire else SHARDS
	if sheet != null and sheet.texture != null:
		hd._puffs = hd._make_emitter(hd._full_puffs, hd._lifetime_s, _sprite_mesh_shared(),
			_sprite_material(kind, sheet, hd._lifetime_s), reach_m)
		hd._puffs.process_material = _sprite_process(kind, speed_m_s, half_cone_rad)
	else:
		hd._puffs = hd._make_emitter(hd._full_puffs, hd._lifetime_s, _puff_mesh_shared(), _puff_material(kind), reach_m)
		hd._puffs.process_material = _puff_process(kind, speed_m_s, half_cone_rad)
	hd._puffs.randomness = 0.25
	hd._accents = hd._make_emitter(hd._full_accents, hd._lifetime_s * (0.8 if fire else 1.0),
		_ember_mesh_shared() if fire else _shard_mesh_shared(),
		_ember_material_shared() if fire else _shard_material_shared(), reach_m)
	hd._accents.process_material = _ember_process(speed_m_s, half_cone_rad) if fire else _shard_process(speed_m_s, half_cone_rad)
	if fire:
		hd._accents.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Y_TO_VELOCITY
	hd._accents.randomness = 0.6
	hd._splash = hd._make_emitter(SPLASH_EMBERS if fire else SPLASH_SHARDS, SPLASH_LIFETIME_S,
		_ember_mesh_shared() if fire else _shard_mesh_shared(),
		_ember_material_shared() if fire else _shard_material_shared(), reach_m)
	hd._splash.process_material = _splash_process(kind)
	if fire:
		hd._splash.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Y_TO_VELOCITY
	hd._splash.randomness = 0.6
	parent.add_child(hd)
	hd.add_child(hd._puffs)
	hd.add_child(hd._accents)
	hd.add_child(hd._splash)
	return hd


## Moves the emitters to the muzzle ([param muzzle]: where the stream leaves the barrel, world metres) pointing down
## [param gun], switches them off while [param blocked] (the barrel is in a wall) and thins them with the distance to
## [param camera]. Cheap: two transforms and two cached flags a frame.
func update(muzzle: Vector3, gun: Vector3, blocked: bool, camera: Camera3D) -> void:
	if _puffs == null or not is_instance_valid(_puffs) or _finished_ms >= 0:
		return
	var up: Vector3 = Vector3.UP if absf(gun.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	global_transform = Transform3D(Basis.looking_at(gun, up), muzzle)
	_set_emitting(not blocked)
	if camera != null:
		var distance_m: float = camera.global_position.distance_to(muzzle)
		var detail: float = lerpf(1.0, FAR_DETAIL, clampf((distance_m - NEAR_M) / (FAR_M - NEAR_M), 0.0, 1.0))
		if absf(detail - _detail) >= 0.05:
			_detail = detail
			_puffs.amount_ratio = detail
			_accents.amount_ratio = detail
			_splash.amount_ratio = detail


## Where the stream's axis meets the map: [param point] and the surface's [param normal], world space. The splash is thrown
## off it from here on, while the stream emits. Cheap: one transform and a flag.
func set_impact(point: Vector3, normal: Vector3, gun: Vector3) -> void:
	if _splash == null or not is_instance_valid(_splash) or _finished_ms >= 0:
		return
	var away: Vector3 = normal.normalized()
	if away.dot(gun) > 0.0:
		away = -away
	var up: Vector3 = Vector3.UP if absf(away.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	_splash.global_transform = Transform3D(Basis.looking_at(away, up), point)
	_impacting = true
	_splash.emitting = _emitting


## The axis meets nothing within the stream's reach: no splash is born.
func clear_impact() -> void:
	if not _impacting:
		return
	_impacting = false
	if _splash != null and is_instance_valid(_splash):
		_splash.emitting = false


## The trigger came up: no new puff is born, the ones in flight finish their lives.
func finish() -> void:
	if _finished_ms >= 0:
		return
	_finished_ms = Time.get_ticks_msec()
	_set_emitting(false)


## True once [method finish] was called and the last puff has had time to die: one puff lifetime, which is `range / speed` — the
## very time the original's last sprite lives, so the effect frees exactly when it always did (a margin on top of it pushed freeze
## m3's cleanup past the 1.5 s window in which weapon_check measures the pool's recharge). A puff lives at most that long (the
## lifetime randomness only shortens it) and has faded to nothing by then.
func is_drained() -> bool:
	return _finished_ms >= 0 and Time.get_ticks_msec() - _finished_ms >= int(_lifetime_s * 1000.0)


## Whether the puffs are being born right now.
func is_emitting() -> bool:
	return _emitting


## How many puffs and accents this stream may have alive at full detail.
func budget() -> int:
	return _full_puffs + _full_accents


## The kind of look this layer draws.
func kind() -> int:
	return _kind


func _set_emitting(on: bool) -> void:
	if on == _emitting:
		return
	_emitting = on
	_puffs.emitting = on
	_accents.emitting = on
	_splash.emitting = on and _impacting


func _make_emitter(amount: int, lifetime_s: float, mesh: Mesh, material: Material, reach_m: float) -> GPUParticles3D:
	var emitter: GPUParticles3D = GPUParticles3D.new()
	emitter.amount = amount
	emitter.lifetime = lifetime_s
	emitter.emitting = false
	emitter.local_coords = false
	# View-depth order: lumps of one stream overlap, and the blend needs them far to near.
	emitter.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	emitter.fixed_fps = 0
	emitter.draw_pass_1 = mesh
	emitter.material_override = material
	var reach: float = reach_m + 6.0
	emitter.visibility_aabb = AABB(Vector3(-reach, -reach, -reach), Vector3(reach, reach, reach) * 2.0)
	emitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	emitter.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	emitter.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	emitter.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	return emitter


# --- Process materials -----------------------------------------------------------------------------

## The flight materials already built, one per kind, look speed and cone half angle: nothing in a process material belongs to
## one stream (the lifetime and the range are the emitter's), so every stream of a look shares one. Building one is the whole cost
## of opening a stream — measured 2026-10-07 on a RTX 3070, `ParticleProcessMaterial` plus its gradient and curve textures took
## 5.7 ms for the puffs and 5.3 ms for the embers, 11.5 ms of the 11.6 ms a press cost — so they are built once ([method warm]
## does it behind the loading overlay) and a press only makes the two emitters.
static var _process_materials: Dictionary = {}


static func _process_key(tag: String, kind: int, speed_m_s: float, half_cone_rad: float) -> String:
	return "%s|%d|%.2f|%.4f" % [tag, kind, speed_m_s, half_cone_rad]


static func _puff_process(kind: int, speed_m_s: float, half_cone_rad: float) -> ParticleProcessMaterial:
	var key: String = _process_key("puff", kind, speed_m_s, half_cone_rad)
	if not _process_materials.has(key):
		_process_materials[key] = _make_puff_process(kind, speed_m_s, half_cone_rad)
	return _process_materials[key]


static func _sprite_process(kind: int, speed_m_s: float, half_cone_rad: float) -> ParticleProcessMaterial:
	var key: String = _process_key("sprite", kind, speed_m_s, half_cone_rad)
	if not _process_materials.has(key):
		_process_materials[key] = _make_sprite_process(kind, speed_m_s, half_cone_rad)
	return _process_materials[key]


static func _splash_process(kind: int) -> ParticleProcessMaterial:
	var key: String = _process_key("splash", kind, 0.0, 0.0)
	if not _process_materials.has(key):
		_process_materials[key] = _make_splash_process(kind)
	return _process_materials[key]


static func _ember_process(speed_m_s: float, half_cone_rad: float) -> ParticleProcessMaterial:
	var key: String = _process_key("ember", KIND_FIRE, speed_m_s, half_cone_rad)
	if not _process_materials.has(key):
		_process_materials[key] = _make_ember_process(speed_m_s, half_cone_rad)
	return _process_materials[key]


static func _shard_process(speed_m_s: float, half_cone_rad: float) -> ParticleProcessMaterial:
	var key: String = _process_key("shard", KIND_FROST, speed_m_s, half_cone_rad)
	if not _process_materials.has(key):
		_process_materials[key] = _make_shard_process(speed_m_s, half_cone_rad)
	return _process_materials[key]




## The flight of a puff: out of the muzzle down the cone at the look's speed (a share of it, so the stream thins out
## along its length), buoyant or heavy, swirled by turbulence, growing from a spark to its full size. Its colour carries
## only the opacity envelope; the shader reads the age from the instance data.
static func _make_puff_process(kind: int, speed_m_s: float, half_cone_rad: float) -> ParticleProcessMaterial:
	var fire: bool = kind == KIND_FIRE
	var material: ParticleProcessMaterial = ParticleProcessMaterial.new()
	material.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	material.emission_sphere_radius = MUZZLE_RADIUS_M
	material.direction = Vector3(0.0, 0.0, -1.0)
	material.spread = rad_to_deg(half_cone_rad)
	material.initial_velocity_min = speed_m_s * PUFF_SPEED_MIN
	material.initial_velocity_max = speed_m_s * PUFF_SPEED_MAX
	material.gravity = Vector3(0.0, FIRE_RISE if fire else FROST_SINK, 0.0)
	material.inherit_velocity_ratio = 0.0
	var final_size: Vector2 = FIRE_PUFF_SIZE_M if fire else FROST_PUFF_SIZE_M
	material.scale_min = final_size.x
	material.scale_max = final_size.y
	material.scale_curve = _curve([Vector2(0.0, 0.10), Vector2(0.30, 0.55), Vector2(1.0, 1.0)])
	material.color_ramp = _alpha_ramp([0.0, 0.05, 0.72, 1.0], [0.0, 1.0, 0.85, 0.0])
	material.turbulence_enabled = false
	material.turbulence_noise_strength = 0.12 if fire else 0.2
	material.turbulence_noise_scale = 2.4
	material.turbulence_noise_speed = Vector3(0.0, -1.0 if fire else 0.3, 0.0)
	material.turbulence_influence_min = 0.02
	material.turbulence_influence_max = 0.12
	return material


## The flight of a sprite of the original's art: out of the muzzle down the cone, a share of the look's speed (so the stream
## thins along its length), buoyant or heavy, growing to its size over half its life as the original's did. Its colour and
## frame are the shader's, from the age.
static func _make_sprite_process(kind: int, speed_m_s: float, half_cone_rad: float) -> ParticleProcessMaterial:
	var fire: bool = kind == KIND_FIRE
	var material: ParticleProcessMaterial = ParticleProcessMaterial.new()
	material.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	material.emission_sphere_radius = MUZZLE_RADIUS_M
	material.direction = Vector3(0.0, 0.0, -1.0)
	material.spread = rad_to_deg(half_cone_rad)
	material.initial_velocity_min = speed_m_s * (PUFF_SPEED_MIN if fire else FROST_SPEED_MIN)
	material.initial_velocity_max = speed_m_s * PUFF_SPEED_MAX
	material.gravity = Vector3(0.0, FIRE_SPRITE_RISE if fire else FROST_SPRITE_SINK, 0.0)
	material.inherit_velocity_ratio = 0.0
	var final_size: Vector2 = FIRE_SPRITE_SIZE_M if fire else FROST_SPRITE_SIZE_M
	material.scale_min = final_size.x
	material.scale_max = final_size.y
	material.scale_curve = _curve([Vector2(0.0, SPRITE_START_SHARE), Vector2(SPRITE_FULL_AT, 1.0), Vector2(1.0, 1.0)])
	return material


## What the surface throws back: out of a wide fan around the surface's normal (the emitter's own -Z, [method set_impact]),
## fast at first and then falling. Embers for the flame, tumbling shards for the frost.
static func _make_splash_process(kind: int) -> ParticleProcessMaterial:
	var fire: bool = kind == KIND_FIRE
	var material: ParticleProcessMaterial = ParticleProcessMaterial.new()
	material.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	material.emission_sphere_radius = 0.18
	material.direction = Vector3(0.0, 0.0, -1.0)
	material.spread = 64.0
	material.initial_velocity_min = 2.5
	material.initial_velocity_max = 8.5
	material.gravity = Vector3(0.0, -7.5 if fire else -5.0, 0.0)
	material.damping_min = 0.8
	material.damping_max = 2.2
	material.inherit_velocity_ratio = 0.0
	material.scale_min = 0.9
	material.scale_max = 1.7
	if not fire:
		material.use_rotation_3d = true
		material.rotation_3d_min = Vector3(0.0, 0.0, 0.0)
		material.rotation_3d_max = Vector3(360.0, 360.0, 360.0)
		material.use_rotation_velocity_3d = true
		material.rotation_velocity_3d_min = Vector3(-300.0, -300.0, -300.0)
		material.rotation_velocity_3d_max = Vector3(300.0, 300.0, 300.0)
	material.color_ramp = _alpha_ramp([0.0, 0.05, 0.7, 1.0], [0.0, 1.0, 0.9, 0.0])
	return material


## An ember: fast, out of a wider cone than the stream's, light enough to be thrown back by the air and then fall.
static func _make_ember_process(speed_m_s: float, half_cone_rad: float) -> ParticleProcessMaterial:
	var material: ParticleProcessMaterial = ParticleProcessMaterial.new()
	material.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	material.emission_sphere_radius = MUZZLE_RADIUS_M * 1.4
	material.direction = Vector3(0.0, 0.0, -1.0)
	material.spread = rad_to_deg(half_cone_rad) * 1.8
	material.initial_velocity_min = speed_m_s * 0.30
	material.initial_velocity_max = speed_m_s * 0.75
	material.gravity = Vector3(0.0, -4.5, 0.0)
	material.damping_min = 0.4
	material.damping_max = 1.2
	material.inherit_velocity_ratio = 0.0
	material.scale_min = 0.6
	material.scale_max = 1.5
	material.color_ramp = _alpha_ramp([0.0, 0.04, 0.8, 1.0], [0.0, 1.0, 1.0, 0.0])
	return material


## A shard: slower than the mist, tumbling on all three axes, falling.
static func _make_shard_process(speed_m_s: float, half_cone_rad: float) -> ParticleProcessMaterial:
	var material: ParticleProcessMaterial = ParticleProcessMaterial.new()
	material.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	material.emission_sphere_radius = MUZZLE_RADIUS_M * 2.0
	material.direction = Vector3(0.0, 0.0, -1.0)
	material.spread = rad_to_deg(half_cone_rad) * 1.4
	material.initial_velocity_min = speed_m_s * 0.25
	material.initial_velocity_max = speed_m_s * 0.70
	material.gravity = Vector3(0.0, -3.0, 0.0)
	material.damping_min = 0.2
	material.damping_max = 0.8
	material.inherit_velocity_ratio = 0.0
	material.scale_min = 0.7
	material.scale_max = 1.6
	material.use_rotation_3d = true
	material.rotation_3d_min = Vector3(0.0, 0.0, 0.0)
	material.rotation_3d_max = Vector3(360.0, 360.0, 360.0)
	material.use_rotation_velocity_3d = true
	material.rotation_velocity_3d_min = Vector3(-240.0, -240.0, -240.0)
	material.rotation_velocity_3d_max = Vector3(240.0, 240.0, 240.0)
	material.color_ramp = _alpha_ramp([0.0, 0.05, 0.75, 1.0], [0.0, 1.0, 0.9, 0.0])
	return material


static func _curve(points: Array[Vector2]) -> CurveTexture:
	var curve: Curve = Curve.new()
	for point: Vector2 in points:
		curve.add_point(point)
	var texture: CurveTexture = CurveTexture.new()
	texture.curve = curve
	return texture


## A white ramp whose alpha is [param alphas] at [param offsets]: the opacity envelope over a particle's life.
static func _alpha_ramp(offsets: Array[float], alphas: Array[float]) -> GradientTexture1D:
	var gradient: Gradient = Gradient.new()
	gradient.offsets = PackedFloat32Array(offsets)
	var colours: PackedColorArray = PackedColorArray()
	for alpha: float in alphas:
		colours.append(Color(1.0, 1.0, 1.0, alpha))
	gradient.colors = colours
	var texture: GradientTexture1D = GradientTexture1D.new()
	texture.gradient = gradient
	texture.width = 64
	return texture


# --- Shared meshes, materials and the noise volume -----------------------------------------------------


## The one 3D noise volume: seamless simplex fBm, [constant VOLUME_SIDE] voxels a side, one byte each.
static func noise_volume() -> ImageTexture3D:
	if _volume != null:
		return _volume
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	noise.frequency = 0.05
	noise.seed = 20261007
	var slices: Array[Image] = noise.get_seamless_image_3d(VOLUME_SIDE, VOLUME_SIDE, VOLUME_SIDE, false, 0.1, true)
	var volume: ImageTexture3D = ImageTexture3D.new()
	volume.create(Image.FORMAT_L8, VOLUME_SIDE, VOLUME_SIDE, VOLUME_SIDE, false, slices)
	_volume = volume
	return _volume


static func _puff_mesh_shared() -> SphereMesh:
	if _puff_mesh == null:
		var mesh: SphereMesh = SphereMesh.new()
		mesh.radius = 0.5
		mesh.height = 1.0
		mesh.radial_segments = 22
		mesh.rings = 11
		_puff_mesh = mesh
	return _puff_mesh


static func _sprite_mesh_shared() -> QuadMesh:
	if _sprite_mesh == null:
		var mesh: QuadMesh = QuadMesh.new()
		mesh.size = Vector2.ONE
		_sprite_mesh = mesh
	return _sprite_mesh


static func _sprite_shader() -> Shader:
	if _sprite_shader_cache == null:
		_sprite_shader_cache = EffectMaterial.make_shader(SPRITE_BODY)
	return _sprite_shader_cache


## The sprite material of [param kind] for [param sheet]: the original's art, its cell grid, the passes over it a life makes
## ([param lifetime_s] x the sheet's fps / its frames) and the look's few numbers. The frame's tone mapper and the soft-particles
## setting are written at every open, because they can change between two shots (as [EffectMaterial.configure] is on every
## original sprite).
static func _sprite_material(kind: int, sheet: WeaponAssets.Sheet, lifetime_s: float) -> ShaderMaterial:
	var key: String = "%d|%d|%.2f" % [kind, sheet.texture.get_rid().get_id(), lifetime_s]
	var material: ShaderMaterial = _sprite_materials.get(key)
	if material == null:
		var fire: bool = kind == KIND_FIRE
		material = ShaderMaterial.new()
		material.shader = _sprite_shader()
		material.set_shader_parameter(&"sheet_texture", sheet.texture)
		material.set_shader_parameter(&"grid", Vector2(float(maxi(sheet.columns, 1)), float(maxi(sheet.rows, 1))))
		material.set_shader_parameter(&"frame_loops", maxf(lifetime_s * sheet.fps / maxf(float(sheet.frame_count), 1.0), 0.0))
		material.set_shader_parameter(&"stretch", FIRE_STRETCH if fire else FROST_STRETCH)
		material.set_shader_parameter(&"spin", 0.0 if fire else FROST_SPIN_RAD)
		material.set_shader_parameter(&"flame", 1.0 if fire else 0.0)
		_sprite_materials[key] = material
	EffectMaterial.configure(material, false)
	material.set_shader_parameter(&"fade_distance", SPRITE_SOFT_DISTANCE_M if GraphicsSettings.soft_particles_enabled() else 0.0)
	return material


static func _ember_mesh_shared() -> CapsuleMesh:
	if _ember_mesh == null:
		var mesh: CapsuleMesh = CapsuleMesh.new()
		mesh.radius = 0.016
		mesh.height = 0.17
		mesh.radial_segments = 5
		mesh.rings = 2
		_ember_mesh = mesh
	return _ember_mesh


## A faceted bipyramid, 0.12 m across and 0.38 m long: six vertices, eight triangles.
static func _shard_mesh_shared() -> ArrayMesh:
	if _shard_mesh == null:
		var tool: SurfaceTool = SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		var top: Vector3 = Vector3(0.0, 0.19, 0.0)
		var bottom: Vector3 = Vector3(0.0, -0.19, 0.0)
		var ring: Array[Vector3] = [Vector3(0.06, 0.0, 0.0), Vector3(0.0, 0.0, 0.06), Vector3(-0.06, 0.0, 0.0), Vector3(0.0, 0.0, -0.06)]
		for index: int in 4:
			var a: Vector3 = ring[index]
			var b: Vector3 = ring[(index + 1) % 4]
			for vertex: Vector3 in [top, b, a]:
				tool.add_vertex(vertex)
			for vertex: Vector3 in [bottom, a, b]:
				tool.add_vertex(vertex)
		tool.generate_normals()
		_shard_mesh = tool.commit()
	return _shard_mesh


## The shared flame ([constant KIND_FIRE]) or frost ([constant KIND_FROST]) material. The soft-particles setting is
## written at every open, because it can change between two shots.
static func _puff_material(kind: int) -> ShaderMaterial:
	var material: ShaderMaterial = _puff_materials[kind]
	if material == null:
		material = ShaderMaterial.new()
		material.shader = PUFF_SHADER
		material.set_shader_parameter(&"hd_volume", noise_volume())
		material.set_shader_parameter(&"frost", 1.0 if kind == KIND_FROST else 0.0)
		material.set_shader_parameter(&"lump", 0.5 if kind == KIND_FIRE else 0.38)
		_puff_materials[kind] = material
	material.set_shader_parameter(&"fade_distance", SOFT_DISTANCE_M if GraphicsSettings.soft_particles_enabled() else 0.0005)
	return material


static func _ember_material_shared() -> ShaderMaterial:
	if _ember_material == null:
		_ember_material = ShaderMaterial.new()
		_ember_material.shader = EMBER_SHADER
	return _ember_material


static func _shard_material_shared() -> ShaderMaterial:
	if _shard_material == null:
		_shard_material = ShaderMaterial.new()
		_shard_material.shader = SHARD_SHADER
	return _shard_material


## Warm-up behind the loading overlay: one particle of each of the four draws, so the first shot compiles nothing. The nodes
## are children of [param parent] and die with it. [param spot] is where they stand (in front of the camera).
static func warm(parent: Node3D, spot: Vector3, sheet: WeaponAssets.Sheet = null) -> void:
	for kind: int in [KIND_FIRE, KIND_FROST]:
		# The real weapons' speed and cone (both streams' cone is 20 degrees across, the half of it here), so the flight materials
		# built are the ones every stream of that look will share ([member _process_materials]).
		var speed_m_s: float = StreamEffects.FIREBIRD_PARTICLE_SPEED_M_S if kind == KIND_FIRE else StreamEffects.FREEZE_PARTICLE_SPEED_M_S
		var hd: StreamHd = StreamHd.open(parent, kind, 8.0, speed_m_s, deg_to_rad(WARM_HALF_CONE_DEGREES), sheet)
		if hd == null:
			continue
		hd.global_transform = Transform3D(Basis.IDENTITY, spot)
		for emitter: GPUParticles3D in [hd._puffs, hd._accents, hd._splash]:
			emitter.one_shot = true
			emitter.explosiveness = 1.0
			emitter.amount = 1
			emitter.lifetime = 0.5
			emitter.emitting = true
