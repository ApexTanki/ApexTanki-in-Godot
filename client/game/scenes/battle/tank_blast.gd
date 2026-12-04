class_name TankBlast
extends Node3D
## A tank's death blast as RSC draws it (V-12, V-13): `Kyqifav.zazyra` (AS/obfuscation/fafiqu/Kyqifav.as:110-120), played
## by the death effect 110 ms after the kill (Nyf.as:18, :43-45, :74-75), with RSC's own art imported into
## `res://assets/rsc_tank/` (tools/import_rsc_tank.gd): the fireball 450080, the shock wave 644720 and the smoke 839177.
## RSC (x, y, z) is Godot (x, z, −y) and its centimetres are × 0.01 here.
##
##   * SCALE: the hull mesh's bounds diagonal over 6 m (`datono`, :77-85), with no minimum.
##   * FIREBALL (`liqy`, :183-192): one camera-facing sprite 8 m × scale across (`pelogubic`, :42) with a random roll,
##     at the body's position 0.5 m up — the point P the smoke and the light share — and re-placed every frame 2 m
##     from P toward the camera (`StaticObject3DPositionProvider(P, 200)`,
##     AS/obfuscation/rofa/StaticObject3DPositionProvider.as:36-45); its 36 frames at 30 fps once, 1.2 s, the frame
##     drawn being `int(t × 30)` before the clock advances (AS/obfuscation/rofa/Bikuqy.as:55-70); blend normal, soft
##     attenuation 1.30 m (Bikuqy.as:33, its default 130).
##   * SHOCK WAVE (`puj`, :151-181): a static ray from the body straight down 5 m; on a hit `t` metres down, a plane
##     10 m × scale (`jebelepek`, :46), cut by `(5 − t) / 3` once `t` is past 2 m, set 0.1 m over the hit (:164) with
##     its quad 0.1 m along its own normal (`AnimatedPlane` z 10, AS/obfuscation/rofa/AnimatedPlane.as:26, :43) and
##     turned from +Z to the ground's normal (:171-176); 16 frames at 30 fps, `min(int(t × 30), 15)`, for 16 / 30 s
##     (AnimatedPlane.as:66-86); growing by its own size per second (AS/obfuscation/rofa/Jywaca.as:41-75, `_arg_5` 1);
##     unlit, no soft attenuation, both faces, no roll. No hit, no wave.
##   * SMOKE (`nyh`, :194-215): three sprites 4 m × scale (`loqijyfyt`, :44) with random rolls, from P, each thrown at
##     `u = 8 + 2 × rand` m/s (`qug`, `rymivozo`, :50-52) along `(u(1 − 2r₁), 0.5u(1 + r₃), −u(1 − 2r₂))` and slowed at
##     20 m/s² until it stops (`gyko` −2000, :54; AS/obfuscation/rofa/Duqudi.as:37-55); 16 frames at 30 fps once.
##   * LIGHT (`farohuc`, :135-142): `Puqo.jaw` at P (AS/obfuscation/rofa/Puqo.as:15-23), the `tank_explosion` row of
##     [WeaponLights], played by [WeaponLight].
## The kill sound of the same effect (`vomot`, :122-133) is the death effect's (tank_death_effect.gd). Nothing is built
## under --headless (tank_death_effect.gd returns first). The node frees itself when its last piece is done.

const FIREBALL_PATH: String = "res://assets/rsc_tank/fireball.png"
const SHOCK_WAVE_PATH: String = "res://assets/rsc_tank/shock_wave.png"
const SMOKE_PATH: String = "res://assets/rsc_tank/smoke.png"
## The sheets' cells, pixels, and frames (D/resources/auth.json:1568-1603: 450080 w170 h170 n36, 644720 w128 n16, 839177
## w64 n16, each at fps 30).
const FIREBALL_CELL: int = 170
const SHOCK_WAVE_CELL: int = 128
const SMOKE_CELL: int = 64
const FIREBALL_FRAMES: int = 36
const SHOCK_WAVE_FRAMES: int = 16
const SMOKE_FRAMES: int = 16
const FPS: float = 30.0
## `hogehitek = 600` (Kyqifav.as:48): the hull diagonal of scale 1, metres.
const HULL_DIAGONAL_PER_SCALE: float = 6.0
## `pelogubic = 800`, `jebelepek = 1000`, `loqijyfyt = 400` (Kyqifav.as:42-46): the sizes at scale 1, metres.
const FIREBALL_SIZE_M: float = 8.0
const SHOCK_WAVE_SIZE_M: float = 10.0
const SMOKE_SIZE_M: float = 4.0
## `position.z += 50` (Kyqifav.as:185): P over the body's position, metres.
const LIFT_M: float = 0.5
## `voh = 200` (Kyqifav.as:56): how far the fireball stands from P toward the camera, metres.
const CAMERA_PUSH_M: float = 2.0
## The shock wave's ray (`_local_12 = 500`, Kyqifav.as:160) and the height below which it is full size (`_local_6 = 200`,
## :166-170), metres.
const GROUND_RAY_M: float = 5.0
const WAVE_FULL_HEIGHT_M: float = 2.0
## `fawevotoj.position.z += 10` (Kyqifav.as:164) and the plane's own z of 10 (AnimatedPlane.as:26, :43), metres.
const WAVE_GROUND_LIFT_M: float = 0.1
const WAVE_PLANE_OFFSET_M: float = 0.1
## `modaqe = 0.001 × 1` per millisecond (Jywaca.as:46, :73): the wave grows by its own size every second.
const WAVE_GROWTH_PER_SECOND: float = 1.0
## The smoke (Kyqifav.as:50-54, :201-213): three puffs, `qug + rand × rymivozo` = 8..10 m/s, slowed at 20 m/s².
const SMOKE_COUNT: int = 3
const SMOKE_SPEED_MIN: float = 8.0
const SMOKE_SPEED_RANGE: float = 2.0
const SMOKE_DECELERATION: float = 20.0
## The sprites' soft attenuation (Bikuqy.as:33, `_arg_9 = 130`), metres; 0 while the soft-particles setting is off.
const SOFT_ATTENUATION_M: float = 1.30
## The light's row (Kyqifav.as:118, :135-142 → `Puqo.jaw`).
const LIGHT_ID: String = "tank_explosion"
## The scale of a warm-up blast ([method warm]): a few centimetres at the warm spot, since only the compile matters.
const WARM_SCALE: float = 0.02

## The sprite shader's body, under [constant EffectMaterial.SHADER_HEADER]: one whole frame of the sheet at a time (RSC
## steps frames, it never blends them), read bilinearly inside its cell over premultiplied texels (nearest fetches
## clamped to the cell, so a frame never bleeds into its neighbour or reads the colour under zero alpha). A
## camera-facing piece is billboarded in the vertex stage with its own roll and size; a flat piece (the shock wave)
## keeps the node's orientation and lies [code]plane_offset[/code] along its local +Z.
const SHADER_BODY: String = """
uniform sampler2D sheet_texture : filter_nearest, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// x, y = one cell's size in texels; z = cells per row.
uniform vec3 cell_px = vec3(1.0, 1.0, 1.0);
uniform float frame = 0.0;
uniform float size = 1.0;
uniform float roll = 0.0;
uniform float facing_camera = 1.0;
uniform float plane_offset = 0.0;
uniform float fade_distance = 0.0;

vec4 fetch_premultiplied(ivec2 texel, vec2 origin) {
	ivec2 low = ivec2(origin);
	ivec2 high = ivec2(origin + cell_px.xy) - ivec2(1);
	vec4 c = texelFetch(sheet_texture, clamp(texel, low, high), 0);
	return vec4(c.rgb * c.a, c.a);
}

vec4 cell(float index, vec2 uv) {
	vec2 origin = vec2(mod(index, cell_px.z), floor(index / cell_px.z)) * cell_px.xy;
	vec2 p = origin + uv * cell_px.xy - 0.5;
	ivec2 i = ivec2(floor(p));
	vec2 f = fract(p);
	vec4 row0 = mix(fetch_premultiplied(i, origin), fetch_premultiplied(i + ivec2(1, 0), origin), f.x);
	vec4 row1 = mix(fetch_premultiplied(i + ivec2(0, 1), origin), fetch_premultiplied(i + ivec2(1, 1), origin), f.x);
	return mix(row0, row1, f.y);
}

void vertex() {
	float c = cos(roll);
	float s = sin(roll);
	vec2 p = vec2(c * VERTEX.x - s * VERTEX.y, s * VERTEX.x + c * VERTEX.y) * size;
	if (facing_camera > 0.5) {
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	}
	VERTEX = vec3(p, plane_offset);
}

void fragment() {
	vec4 premultiplied = cell(frame, UV);
	float texel_alpha = premultiplied.a;
	vec3 display_rgb = clamp(premultiplied.rgb / max(premultiplied.a, 0.0001), 0.0, 1.0);
	if (fade_distance > 0.0) {
		float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
		vec4 depth_view = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
		depth_view.xyz /= depth_view.w;
		texel_alpha *= clamp(1.0 - smoothstep(depth_view.z + fade_distance, depth_view.z, VERTEX.z), 0.0, 1.0);
	}
	vec4 fx = fx_composite(display_rgb, texel_alpha, SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb;
	ALPHA = fx.a;
}
"""

static var _shader: Shader = null
## The three sheets, cut once: "fireball", "wave", "smoke" -> WeaponAssets.Sheet.
static var _sheets: Dictionary = {}

## One piece of the blast and its clock.
class Piece extends RefCounted:
	var node: MeshInstance3D = null
	var material: ShaderMaterial = null
	## "fireball", "wave" or "smoke".
	var kind: String = ""
	var frames: int = 1
	var life: float = 0.0
	var base_size: float = 1.0
	## Where it starts, world metres; for the fireball, how far it stands from there toward the camera; for the smoke,
	## the way it is thrown and how fast.
	var origin: Vector3 = Vector3.ZERO
	var push: float = 0.0
	var direction: Vector3 = Vector3.ZERO
	var speed: float = 0.0

var _pieces: Array[Piece] = []
var _age: float = 0.0


## The blast of a tank whose body (its centre of mass) is at [param com], for a hull mesh of [param hull_size] and the
## shock wave's [param ground] ray — `{hit, position, normal, distance}`, or `{hit: false}` — with RSC's random rolls and
## smoke throws drawn from [param rng] in RSC's order (the fireball's roll; then per puff its speed, its three
## direction draws and its roll). Pure: the numbers [method launch] draws, `{scale, fireball, wave (on a hit), smoke,
## light}`.
static func plan(com: Vector3, hull_size: Vector3, ground: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var blast_scale: float = hull_size.length() / HULL_DIAGONAL_PER_SCALE
	var lifted: Vector3 = com + Vector3.UP * LIFT_M
	var result: Dictionary = {"scale": blast_scale}
	if bool(ground.get("hit", false)):
		var distance: float = float(ground.get("distance", 0.0))
		var wave_size: float = SHOCK_WAVE_SIZE_M * blast_scale
		if distance > WAVE_FULL_HEIGHT_M:
			wave_size *= (GROUND_RAY_M - distance) / (GROUND_RAY_M - WAVE_FULL_HEIGHT_M)
		result["wave"] = {
			"size": wave_size,
			"position": (ground.get("position", com) as Vector3) + Vector3.UP * WAVE_GROUND_LIFT_M,
			"normal": (ground.get("normal", Vector3.UP) as Vector3).normalized(),
			"plane_offset": WAVE_PLANE_OFFSET_M,
			"frames": SHOCK_WAVE_FRAMES,
			"fps": FPS,
			"life": float(SHOCK_WAVE_FRAMES) / FPS,
			"growth_per_second": WAVE_GROWTH_PER_SECOND,
		}
	result["fireball"] = {
		"size": FIREBALL_SIZE_M * blast_scale,
		"origin": lifted,
		"camera_push": CAMERA_PUSH_M,
		"frames": FIREBALL_FRAMES,
		"fps": FPS,
		"roll": rng.randf() * TAU,
	}
	var smoke: Array[Dictionary] = []
	for _puff: int in SMOKE_COUNT:
		var speed: float = SMOKE_SPEED_MIN + rng.randf() * SMOKE_SPEED_RANGE
		var across: float = speed * (1.0 - 2.0 * rng.randf())
		var along: float = speed * (1.0 - 2.0 * rng.randf())
		var up: float = speed * 0.5 * (1.0 + rng.randf())
		smoke.append({
			"size": SMOKE_SIZE_M * blast_scale,
			"origin": lifted,
			"speed": speed,
			# RSC (x, y, z) → Godot (x, z, −y).
			"velocity": Vector3(across, up, -along),
			"deceleration": SMOKE_DECELERATION,
			"frames": SMOKE_FRAMES,
			"fps": FPS,
			"roll": rng.randf() * TAU,
		})
	result["smoke"] = smoke
	result["light"] = {"id": LIGHT_ID, "origin": lifted}
	return result


## The frame drawn [param seconds] into a sheet of [param frames] played at [param fps]: `int(t × fps)`, held on the
## last (Bikuqy.as:55-70; AnimatedPlane.as:66-74).
static func frame_at(seconds: float, fps: float, frames: int) -> int:
	return clampi(int(seconds * fps), 0, maxi(frames - 1, 0))


## The shock wave's side [param seconds] in, from its side [param base] at the start (Jywaca.as:73).
static func wave_size_at(base: float, seconds: float) -> float:
	return base * (1.0 + WAVE_GROWTH_PER_SECOND * seconds)


## How far a smoke puff thrown at [param speed] and slowed at [param deceleration] has gone [param seconds] in: it
## stops once its speed reaches 0 (Duqudi.as:37-55).
static func smoke_offset_at(speed: float, deceleration: float, seconds: float) -> float:
	var moving: float = minf(maxf(seconds, 0.0), speed / deceleration if deceleration > 0.0 else seconds)
	return speed * moving - 0.5 * deceleration * moving * moving


## Plays [param blast_plan] (from [method plan]) in [param field] and returns the blast, or null when the field is not
## in the tree or the art is missing. The light goes into the field beside it.
static func launch(field: WeaponField, blast_plan: Dictionary) -> TankBlast:
	if field == null or not field.is_inside_tree():
		return null
	var art: Dictionary = _art()
	if art.is_empty():
		return null
	var blast: TankBlast = TankBlast.new()
	blast.name = "TankBlast"
	blast.top_level = true
	blast.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var soft: float = SOFT_ATTENUATION_M if GraphicsSettings.soft_particles_enabled() else 0.0
	var fireball: Dictionary = blast_plan.get("fireball", {})
	if not fireball.is_empty():
		var piece: Piece = blast._piece(art["fireball"], "fireball", fireball, true, soft)
		piece.push = float(fireball.get("camera_push", CAMERA_PUSH_M))
	var wave: Dictionary = blast_plan.get("wave", {})
	if not wave.is_empty():
		var flat: Piece = blast._piece(art["wave"], "wave", wave, false, 0.0)
		flat.origin = wave.get("position", Vector3.ZERO)
		# +Z of the plane onto the ground's normal (Kyqifav.as:171-176), its quad in its own XY plane.
		flat.node.basis = Basis(Quaternion(Vector3.BACK, (wave.get("normal", Vector3.UP) as Vector3).normalized()))
		flat.material.set_shader_parameter(&"plane_offset", float(wave.get("plane_offset", WAVE_PLANE_OFFSET_M)))
		flat.life = float(wave.get("life", flat.life))
	for puff: Dictionary in blast_plan.get("smoke", []):
		var thrown: Piece = blast._piece(art["smoke"], "smoke", puff, true, soft)
		var velocity: Vector3 = puff.get("velocity", Vector3.ZERO)
		thrown.direction = velocity.normalized()
		thrown.speed = velocity.length()
	field.add_effect(blast)
	blast.global_transform = Transform3D.IDENTITY
	var light: Dictionary = blast_plan.get("light", {})
	if not light.is_empty():
		WeaponLight.play(field, WeaponLights.animation(String(light.get("id", LIGHT_ID))), light.get("origin", Vector3.ZERO),
			null, Vector3.ZERO)
	blast._draw(0.0)
	return blast


## One tiny blast at [method EffectMaterial.warm_spot] (with its shock wave and smoke, without the light), for
## WeaponWarmup to draw on a frame behind the loading overlay and free: the sprite shader and its sheets are compiled
## and uploaded there instead of on the first kill.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var spot: Vector3 = EffectMaterial.warm_spot(camera)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	var hull_size: Vector3 = Vector3(0.0, 0.0, HULL_DIAGONAL_PER_SCALE * WARM_SCALE)
	var warm_plan: Dictionary = plan(spot - Vector3.UP * LIFT_M, hull_size,
		{"hit": true, "position": spot, "normal": Vector3.UP, "distance": 0.0}, rng)
	warm_plan.erase("light")
	# At the warm spot, 2 m out, RSC's push toward the camera would put the fireball on the lens.
	(warm_plan["fireball"] as Dictionary)["camera_push"] = 0.0
	var blast: TankBlast = launch(field, warm_plan)
	if blast != null:
		nodes.append(blast)
	return nodes


func _process(delta: float) -> void:
	# Drawn, then the clock advanced (Bikuqy.as:57-58; Jywaca.as:69-70).
	if not _draw(_age):
		queue_free()
		return
	_age += delta


## A quad playing [param sheet] for the piece [param kind] of [param piece_plan] ({size, frames, fps, roll, origin}),
## added to the blast and to [member _pieces].
func _piece(sheet: WeaponAssets.Sheet, kind: String, piece_plan: Dictionary, facing_camera: bool, fade_distance: float) -> Piece:
	var piece: Piece = Piece.new()
	piece.kind = kind
	piece.frames = mini(int(piece_plan.get("frames", sheet.frame_count)), sheet.frame_count)
	piece.life = float(piece.frames) / float(piece_plan.get("fps", FPS))
	piece.base_size = float(piece_plan.get("size", 1.0))
	piece.origin = piece_plan.get("origin", Vector3.ZERO)
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE
	var node: MeshInstance3D = MeshInstance3D.new()
	node.mesh = quad
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	# The quad is sized in the vertex stage (a billboard turns, the wave grows), so the culling box is the largest the
	# piece gets, every way round.
	var reach: float = piece.base_size * (1.0 + WAVE_GROWTH_PER_SECOND * piece.life if kind == "wave" else 1.0)
	node.custom_aabb = AABB(-Vector3.ONE * reach, Vector3.ONE * reach * 2.0)
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _shader_for()
	material.set_shader_parameter(&"sheet_texture", sheet.texture)
	material.set_shader_parameter(&"cell_px", Vector3(float(sheet.frame_size.x), float(sheet.frame_size.y), float(sheet.columns)))
	material.set_shader_parameter(&"facing_camera", 1.0 if facing_camera else 0.0)
	material.set_shader_parameter(&"fade_distance", fade_distance)
	material.set_shader_parameter(&"size", piece.base_size)
	material.set_shader_parameter(&"roll", float(piece_plan.get("roll", 0.0)))
	EffectMaterial.configure(material, false)
	# The pieces overlap: each is blended by the hardware on what is already drawn (the include's fallback). The exact
	# composite blends every layer against the opaque frame alone and tints a stack with the background's complement.
	material.set_shader_parameter(&"fx_exact", 0)
	node.material_override = material
	node.visible = false
	add_child(node)
	piece.node = node
	piece.material = material
	_pieces.append(piece)
	return piece


## Puts every piece where it is [param age] seconds into the blast; false once every piece is done.
func _draw(age: float) -> bool:
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	var alive: bool = false
	for piece: Piece in _pieces:
		if age >= piece.life:
			piece.node.visible = false
			continue
		alive = true
		piece.node.visible = true
		piece.material.set_shader_parameter(&"frame", float(frame_at(age, FPS, piece.frames)))
		match piece.kind:
			"fireball":
				var toward: Vector3 = Vector3.ZERO
				if camera != null:
					toward = (camera.global_position - piece.origin).normalized()
				piece.node.position = piece.origin + toward * piece.push
			"wave":
				piece.node.position = piece.origin
				piece.material.set_shader_parameter(&"size", wave_size_at(piece.base_size, age))
			"smoke":
				piece.node.position = piece.origin + piece.direction * smoke_offset_at(piece.speed, SMOKE_DECELERATION, age)
	return alive


## The three sheets, cut once: {"fireball", "wave", "smoke"}, or {} when any is missing.
static func _art() -> Dictionary:
	if _sheets.has("fireball"):
		return _sheets
	var fireball: WeaponAssets.Sheet = WeaponAssets.sheet_of(load(FIREBALL_PATH) as Texture2D, FIREBALL_CELL, FIREBALL_CELL, FPS)
	var wave: WeaponAssets.Sheet = WeaponAssets.sheet_of(load(SHOCK_WAVE_PATH) as Texture2D, SHOCK_WAVE_CELL, SHOCK_WAVE_CELL, FPS)
	var smoke: WeaponAssets.Sheet = WeaponAssets.sheet_of(load(SMOKE_PATH) as Texture2D, SMOKE_CELL, SMOKE_CELL, FPS)
	if fireball == null or wave == null or smoke == null:
		return {}
	_sheets = {"fireball": fireball, "wave": wave, "smoke": smoke}
	return _sheets


static func _shader_for() -> Shader:
	if _shader == null:
		_shader = EffectMaterial.make_shader(SHADER_BODY)
	return _shader
