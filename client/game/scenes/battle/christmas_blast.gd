class_name ChristmasBlast
extends Node3D
## A tank's death blast in the Christmas edition (owner request of 2026-11-05): RSC's fireball blast ([TankBlast]) is
## switched off (tank_death_effect.gd [code]USE_CHRISTMAS_BLAST[/code]) and this one plays instead, built from the
## "VFX Library – Christmas edition" art (Desktop/VFX_library_Christmas_edition; the meshes and masks used are in
## `res://assets/christmas_blast/`, PROVENANCE.txt). The library ships no effect of its own; this one follows its
## example screens — icy cyan light, an ice shell, crystals out of a frozen crack, candy canes and presents thrown out,
## snowflakes. Scale and the point P are TankBlast's (the hull diagonal over 6 m; the body's position 0.5 m up).
##
##   * FLASH: a camera-facing starburst at P, 1.5 m toward the camera, additive, 0.35 → 1 of 7 m × scale in 0.4 s, fading.
##   * DOME: the library's globe as a frosted ice shell on the ground, 0.15 → 1 of 5.5 m × scale in 0.25 s, gone by 0.9 s.
##   * FROST: a snowflake 9 m × scale frozen onto the ground, held to 0.8 s, gone by 1.7 s.
##   * RING: a splash ring on the ground, additive, 0.35 → 1 of 12 m × scale in 0.6 s.
##   * CRACK: a glowing crack on the ground, 6.5 m × scale, additive, held to 0.5 s, gone by 1.8 s.
##   * CRYSTALS: eight ice shards out of the ground round the tank, tilted outward, grown in 0.14 s, sunk by 1.7 s.
##   * GIFTS: three candy canes and two presents thrown out of P, spinning, landing on the ground and shrinking away.
##   * SNOW: ten snowflakes and five sparkles drifting up and out of P.
##   * SMOKE: four frosty puffs thrown out like RSC's smoke, growing and fading.
##   * LIGHT: RSC's `tank_explosion` row ([WeaponLights]) in icy cyan.
## The ground pieces (dome, frost, ring, crack, crystals) need the death effect's ray to have hit the ground. Nothing
## is built under --headless (tank_death_effect.gd returns first). The node frees itself when its last piece is done.

const ART_FOLDER: String = "res://assets/christmas_blast/"
## The masks (one grey channel) and the two painted textures.
const TEXTURES: PackedStringArray = ["burst", "snowflake", "snowflake_small", "sparkle", "ring", "crack", "smoke",
	"flow", "candy_cane", "present"]
const MESHES: PackedStringArray = ["globe", "crystal_1", "crystal_2", "crystal_3", "crystal_4", "candy_cane", "present"]

## Sizes at scale 1, metres.
const FLASH_SIZE_M: float = 7.0
const DOME_DIAMETER_M: float = 5.5
const FROST_SIZE_M: float = 9.0
const RING_SIZE_M: float = 12.0
const CRACK_SIZE_M: float = 6.5
const SMOKE_SIZE_M: float = 5.5
const CANE_SCALE: float = 1.1
const PRESENT_SCALE: float = 1.3
## Lives, seconds.
const FLASH_LIFE: float = 0.4
const DOME_LIFE: float = 0.9
const FROST_LIFE: float = 1.7
const RING_LIFE: float = 0.6
const CRACK_LIFE: float = 1.8
const CRYSTAL_LIFE: float = 1.7
const SMOKE_LIFE: float = 1.6
## How far the flash stands from P toward the camera, so the hull does not cut it.
const FLASH_PUSH_M: float = 1.5
## The ground pieces' lift along the ground normal, metres (TankBlast's wave stands 0.2 m over the hit).
const GROUND_LIFT_M: float = 0.12
const CRYSTAL_COUNT: int = 8
const CANE_COUNT: int = 3
const PRESENT_COUNT: int = 2
const SNOW_COUNT: int = 10
const SPARKLE_COUNT: int = 5
const SMOKE_COUNT: int = 4
## How fast the snowflakes and sparkles turn back down, m/s².
const SNOW_GRAVITY: float = 5.0
## The gifts' flight: gravity, m/s², and how long they lie on the ground before they shrink away, seconds.
const GIFT_GRAVITY: float = 18.0
const GIFT_REST_S: float = 0.35
const GIFT_SHRINK_S: float = 0.3
## Colours, display values.
const ICE: Color = Color(0.55, 0.93, 1.0)
const ICE_DEEP: Color = Color(0.22, 0.68, 0.82)
const ICE_RIM: Color = Color(0.88, 1.0, 1.0)
const SMOKE_TINT: Color = Color(0.66, 0.82, 0.87)
## The light: RSC's tank_explosion curve, recoloured.
const LIGHT_COLOUR: Color = Color(0.5, 0.9, 1.0)
## The scale of a warm-up blast ([method warm]).
const WARM_SCALE: float = 0.02

## A mask on a quad: camera-facing (facing_camera 1) or lying in the node's XY plane [code]plane_offset[/code] along
## its +Z (the ground pieces). [code]atlas[/code] picks one cell of a sheet (the smoke's 2 × 2).
const SPRITE_BODY: String = """
uniform sampler2D mask_texture : filter_linear_mipmap, repeat_disable;
uniform vec3 tint = vec3(1.0);
uniform float opacity = 1.0;
uniform float size = 1.0;
uniform float roll = 0.0;
uniform float facing_camera = 1.0;
uniform float plane_offset = 0.0;
// x, y = cells across and down; z = the cell drawn.
uniform vec3 atlas = vec3(1.0, 1.0, 0.0);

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
	vec2 cell = vec2(mod(atlas.z, atlas.x), floor(atlas.z / atlas.x));
	float mask = texture(mask_texture, (cell + UV) / atlas.xy).r;
	vec4 fx = fx_composite(tint, clamp(mask * opacity, 0.0, 1.0), SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb;
	ALPHA = fx.a;
}
"""

## Frosted ice on a mesh (the dome, the crystals): see-through face-on, bright at the rim, a flow pattern drifting in it.
const ICE_BODY: String = """
uniform sampler2D flow_texture : filter_linear_mipmap, repeat_enable;
uniform vec3 deep = vec3(0.22, 0.68, 0.82);
uniform vec3 rim = vec3(0.88, 1.0, 1.0);
uniform float opacity = 1.0;
uniform float flow_scroll = 0.0;

void fragment() {
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float fresnel = pow(1.0 - facing, 2.0);
	float flow = texture(flow_texture, UV * 2.0 + vec2(flow_scroll, flow_scroll * 0.6)).r;
	vec3 colour = mix(deep, rim, clamp(fresnel + flow * 0.35, 0.0, 1.0));
	float alpha = clamp((0.1 + 0.7 * fresnel + 0.2 * flow) * opacity, 0.0, 1.0);
	vec4 fx = fx_composite(colour, alpha, SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb;
	ALPHA = fx.a;
}
"""

static var _sprite_shader: Shader = null
static var _ice_shader: Shader = null
## name -> Texture2D / Mesh, loaded once.
static var _textures: Dictionary = {}
static var _meshes: Dictionary = {}
## One lit material per painted gift, shared by every blast.
static var _gift_materials: Dictionary = {}

## One piece of the blast and its clock.
class Piece extends RefCounted:
	var node: MeshInstance3D = null
	var material: ShaderMaterial = null
	var kind: String = ""
	var delay: float = 0.0
	var life: float = 1.0
	var size: float = 1.0
	var origin: Vector3 = Vector3.ZERO
	var velocity: Vector3 = Vector3.ZERO
	var roll: float = 0.0
	var roll_speed: float = 0.0
	var basis: Basis = Basis.IDENTITY
	var spin_axis: Vector3 = Vector3.UP
	var spin_speed: float = 0.0
	## A gift's landing time, seconds (INF when it never lands).
	var landing: float = INF
	## A smoke puff's cell of the 2 × 2 sheet.
	var cell: int = 0

var _pieces: Array[Piece] = []
var _age: float = 0.0


## The blast of a tank whose body (its centre of mass) is at [param com], for a hull mesh of [param hull_size] and the
## death effect's ground [param ground] ray — `{hit, position, normal, distance}`, or `{hit: false}` — every random
## number drawn from [param rng]. Pure: `{scale, pieces: [{kind, ...}], light}`.
static func plan(com: Vector3, hull_size: Vector3, ground: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var blast_scale: float = hull_size.length() / TankBlast.HULL_DIAGONAL_PER_SCALE
	var p: Vector3 = com + Vector3.UP * TankBlast.LIFT_M
	var pieces: Array[Dictionary] = []
	pieces.append({"kind": "flash", "origin": p, "size": FLASH_SIZE_M * blast_scale, "life": FLASH_LIFE,
		"roll": rng.randf() * TAU})
	var on_ground: bool = bool(ground.get("hit", false))
	var ground_y: float = -INF
	if on_ground:
		var point: Vector3 = ground.get("position", com)
		var normal: Vector3 = (ground.get("normal", Vector3.UP) as Vector3).normalized()
		ground_y = point.y
		var flat: Basis = Basis(Quaternion(Vector3.BACK, normal))
		pieces.append({"kind": "dome", "origin": point, "size": DOME_DIAMETER_M * blast_scale, "life": DOME_LIFE})
		pieces.append({"kind": "frost", "origin": point, "basis": flat, "size": FROST_SIZE_M * blast_scale,
			"life": FROST_LIFE, "roll": rng.randf() * TAU})
		pieces.append({"kind": "ring", "origin": point, "basis": flat, "size": RING_SIZE_M * blast_scale,
			"life": RING_LIFE, "roll": rng.randf() * TAU})
		pieces.append({"kind": "crack", "origin": point, "basis": flat, "size": CRACK_SIZE_M * blast_scale,
			"life": CRACK_LIFE, "roll": rng.randf() * TAU})
		var up: Basis = Basis(Quaternion(Vector3.UP, normal))
		for index: int in CRYSTAL_COUNT:
			var angle: float = TAU * (float(index) + rng.randf() * 0.6) / float(CRYSTAL_COUNT)
			var radius: float = (1.2 + rng.randf() * 1.0) * blast_scale
			var outward: Vector3 = Vector3(cos(angle), 0.0, sin(angle))
			var tilt: float = deg_to_rad(25.0 + rng.randf() * 25.0)
			# Its own turn, then leaning outward, then onto the ground's normal.
			var lean: Basis = Basis(outward.cross(Vector3.UP).normalized(), -tilt) * Basis(Vector3.UP, rng.randf() * TAU)
			pieces.append({"kind": "crystal", "mesh": "crystal_%d" % (1 + index % 4),
				"origin": point + up * (outward * radius), "basis": up * lean,
				"size": (0.8 + rng.randf() * 0.6) * blast_scale, "life": CRYSTAL_LIFE, "delay": float(index) * 0.02})
	for index: int in CANE_COUNT + PRESENT_COUNT:
		var cane: bool = index < CANE_COUNT
		var angle: float = rng.randf() * TAU
		var across: float = 4.0 + rng.randf() * 4.0
		var velocity: Vector3 = Vector3(cos(angle) * across, 6.0 + rng.randf() * 3.0, sin(angle) * across)
		var gift: Dictionary = {"kind": "gift", "mesh": "candy_cane" if cane else "present", "origin": p,
			"velocity": velocity, "size": (CANE_SCALE if cane else PRESENT_SCALE) * blast_scale,
			"basis": Basis(Vector3(rng.randf() - 0.5, rng.randf() - 0.5, rng.randf() - 0.5).normalized(), rng.randf() * TAU),
			"spin_axis": Vector3(rng.randf() - 0.5, rng.randf() - 0.5, rng.randf() - 0.5).normalized(),
			"spin_speed": 6.0 + rng.randf() * 6.0}
		var landing: float = INF
		if on_ground and p.y > ground_y:
			landing = (velocity.y + sqrt(velocity.y * velocity.y + 2.0 * GIFT_GRAVITY * (p.y - ground_y))) / GIFT_GRAVITY
		gift["landing"] = landing
		gift["life"] = (landing if is_finite(landing) else 1.0) + GIFT_REST_S + GIFT_SHRINK_S
		pieces.append(gift)
	for index: int in SNOW_COUNT + SPARKLE_COUNT:
		var sparkle: bool = index >= SNOW_COUNT
		var angle: float = rng.randf() * TAU
		var across: float = (1.5 + rng.randf() * 2.5) * (1.6 if sparkle else 1.0)
		pieces.append({"kind": "sparkle" if sparkle else "snow", "origin": p,
			"velocity": Vector3(cos(angle) * across, 2.0 + rng.randf() * 3.0, sin(angle) * across),
			"size": (0.25 if sparkle else 0.35 + rng.randf() * 0.35) * maxf(blast_scale, 0.5),
			"life": 1.6 + rng.randf() * 0.6, "roll": rng.randf() * TAU, "roll_speed": (rng.randf() - 0.5) * 4.0})
	for index: int in SMOKE_COUNT:
		var angle: float = rng.randf() * TAU
		var speed: float = 4.0 + rng.randf() * 2.0
		pieces.append({"kind": "smoke", "origin": p, "size": SMOKE_SIZE_M * blast_scale, "life": SMOKE_LIFE,
			"velocity": Vector3(cos(angle), 0.4 + rng.randf() * 0.4, sin(angle)).normalized() * speed,
			"cell": rng.randi_range(0, 3), "roll": rng.randf() * TAU, "roll_speed": (rng.randf() - 0.5) * 0.8})
	return {"scale": blast_scale, "pieces": pieces, "light": {"origin": p}}


## Plays [param blast_plan] (from [method plan]) in [param field]; null when the field is not in the tree or the art is
## missing. The light goes into the field beside it.
static func launch(field: WeaponField, blast_plan: Dictionary) -> ChristmasBlast:
	if field == null or not field.is_inside_tree() or not _load_art():
		return null
	var blast: ChristmasBlast = ChristmasBlast.new()
	blast.name = "ChristmasBlast"
	blast.top_level = true
	blast.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	for piece_plan: Dictionary in blast_plan.get("pieces", []):
		blast._piece(piece_plan)
	field.add_effect(blast)
	blast.global_transform = Transform3D.IDENTITY
	var light: Dictionary = blast_plan.get("light", {})
	if not light.is_empty():
		var animation: Dictionary = light_animation()
		if not animation.is_empty():
			WeaponLight.play(field, animation, light.get("origin", Vector3.ZERO), null, Vector3.ZERO)
	blast._draw(0.0)
	return blast


## RSC's tank_explosion light curve in [constant LIGHT_COLOUR].
static func light_animation() -> Dictionary:
	var animation: Dictionary = WeaponLights.animation(TankBlast.LIGHT_ID).duplicate(true)
	if animation.is_empty():
		return animation
	animation["color"] = LIGHT_COLOUR
	for keyframe: Variant in animation.get("keyframes", []):
		if keyframe is Dictionary:
			(keyframe as Dictionary)["color"] = LIGHT_COLOUR
	return animation


## One tiny blast at [method EffectMaterial.warm_spot] (every piece, without the light), for WeaponWarmup to draw on a
## frame behind the loading overlay and free: both shaders and the gifts' material compile there, not on the first kill.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var spot: Vector3 = EffectMaterial.warm_spot(camera)
	var hull_size: Vector3 = Vector3(0.0, 0.0, TankBlast.HULL_DIAGONAL_PER_SCALE * WARM_SCALE)
	var warm_plan: Dictionary = plan(spot - Vector3.UP * TankBlast.LIFT_M, hull_size,
		{"hit": true, "position": spot, "normal": Vector3.UP, "distance": 0.0}, RandomNumberGenerator.new())
	warm_plan.erase("light")
	for piece_plan: Dictionary in warm_plan["pieces"]:
		# At the warm spot, 2 m out, the flash's push toward the camera would put it on the lens.
		if piece_plan["kind"] == "flash":
			piece_plan["origin"] = spot - (camera.global_position - spot).normalized() * FLASH_PUSH_M
	var blast: ChristmasBlast = launch(field, warm_plan)
	if blast != null:
		nodes.append(blast)
	return nodes


## Every file the blast draws, for the death effect's prefetch and warm.
static func art_paths() -> PackedStringArray:
	var paths: PackedStringArray = []
	for texture: String in TEXTURES:
		paths.append(ART_FOLDER + texture + ".png")
	for mesh: String in MESHES:
		paths.append(ART_FOLDER + mesh + ".obj")
	return paths


func _process(delta: float) -> void:
	if not _draw(_age):
		queue_free()
		return
	_age += delta


## A node for [param piece_plan], added to the blast and to [member _pieces].
func _piece(piece_plan: Dictionary) -> void:
	var piece: Piece = Piece.new()
	piece.kind = String(piece_plan.get("kind", ""))
	piece.delay = float(piece_plan.get("delay", 0.0))
	piece.life = float(piece_plan.get("life", 1.0))
	piece.size = float(piece_plan.get("size", 1.0))
	piece.origin = piece_plan.get("origin", Vector3.ZERO)
	piece.velocity = piece_plan.get("velocity", Vector3.ZERO)
	piece.roll = float(piece_plan.get("roll", 0.0))
	piece.roll_speed = float(piece_plan.get("roll_speed", 0.0))
	piece.basis = piece_plan.get("basis", Basis.IDENTITY)
	piece.spin_axis = piece_plan.get("spin_axis", Vector3.UP)
	piece.spin_speed = float(piece_plan.get("spin_speed", 0.0))
	piece.landing = float(piece_plan.get("landing", INF))
	piece.cell = int(piece_plan.get("cell", 0))
	var node: MeshInstance3D = MeshInstance3D.new()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	match piece.kind:
		"dome", "crystal":
			node.mesh = _meshes["globe" if piece.kind == "dome" else String(piece_plan.get("mesh", "crystal_1"))]
			piece.material = _material(_ice_shader_for(), false)
			piece.material.set_shader_parameter(&"flow_texture", _textures["flow"])
			piece.material.set_shader_parameter(&"deep", ICE_DEEP)
			piece.material.set_shader_parameter(&"rim", ICE_RIM)
			node.material_override = piece.material
			if piece.kind == "dome":
				# The globe's width onto the dome's diameter.
				piece.size /= maxf(node.mesh.get_aabb().size.x, 0.01)
		"gift":
			var gift: String = String(piece_plan.get("mesh", "present"))
			node.mesh = _meshes[gift]
			node.material_override = _gift_material(gift)
		_:
			var quad: QuadMesh = QuadMesh.new()
			quad.size = Vector2.ONE
			node.mesh = quad
			# The quad is sized and turned in the vertex stage, so the culling box is the largest it gets, every way round.
			var reach: float = piece.size
			node.custom_aabb = AABB(-Vector3.ONE * reach, Vector3.ONE * reach * 2.0)
			piece.material = _sprite(piece)
			node.material_override = piece.material
	node.visible = false
	add_child(node)
	piece.node = node
	_pieces.append(piece)


## The sprite material of a quad piece.
static func _sprite(piece: Piece) -> ShaderMaterial:
	var additive: bool = piece.kind in ["flash", "ring", "crack", "sparkle"]
	var material: ShaderMaterial = _material(_sprite_shader_for(), additive)
	var mask: String = {"flash": "burst", "frost": "snowflake", "ring": "ring", "crack": "crack",
		"snow": "snowflake_small", "sparkle": "sparkle", "smoke": "smoke"}.get(piece.kind, "sparkle")
	material.set_shader_parameter(&"mask_texture", _textures[mask])
	var flat: bool = piece.kind in ["frost", "ring", "crack"]
	material.set_shader_parameter(&"facing_camera", 0.0 if flat else 1.0)
	material.set_shader_parameter(&"plane_offset", GROUND_LIFT_M if flat else 0.0)
	material.set_shader_parameter(&"tint", SMOKE_TINT if piece.kind == "smoke" else ICE)
	material.set_shader_parameter(&"roll", piece.roll)
	material.set_shader_parameter(&"size", piece.size)
	if piece.kind == "smoke":
		material.set_shader_parameter(&"atlas", Vector3(2.0, 2.0, float(piece.cell)))
	return material


static func _material(shader: Shader, additive: bool) -> ShaderMaterial:
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	EffectMaterial.configure(material, additive)
	# The pieces overlap: each is blended by the hardware on what is already drawn (as TankBlast's are).
	material.set_shader_parameter(&"fx_exact", 0)
	return material


## Puts every piece where it is [param age] seconds into the blast; false once every piece is done.
func _draw(age: float) -> bool:
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	var alive: bool = false
	for piece: Piece in _pieces:
		var t: float = age - piece.delay
		if t >= piece.life:
			piece.node.visible = false
			continue
		alive = true
		piece.node.visible = t >= 0.0
		if t < 0.0:
			# Waiting its turn where it will grow, not at the world's origin (the warm-up frames every visual).
			piece.node.position = piece.origin
			continue
		var u: float = t / piece.life
		match piece.kind:
			"flash":
				var toward: Vector3 = Vector3.ZERO
				if camera != null:
					toward = (camera.global_position - piece.origin).normalized()
				piece.node.position = piece.origin + toward * FLASH_PUSH_M
				piece.material.set_shader_parameter(&"size", piece.size * (0.35 + 0.65 * _ease_out(u)))
				piece.material.set_shader_parameter(&"opacity", minf(1.6 * pow(1.0 - u, 1.5), 1.0))
				piece.material.set_shader_parameter(&"tint", Color.WHITE.lerp(ICE, u))
			"dome":
				var grow: float = _ease_out(minf(t / 0.25, 1.0))
				piece.node.transform = Transform3D(Basis.from_scale(Vector3.ONE * piece.size * (0.15 + 0.85 * grow)), piece.origin)
				piece.material.set_shader_parameter(&"opacity", 0.7 * (1.0 - clampf((t - 0.15) / (piece.life - 0.15), 0.0, 1.0)))
				piece.material.set_shader_parameter(&"flow_scroll", t * 0.4)
			"frost", "ring", "crack":
				piece.node.transform = Transform3D(piece.basis, piece.origin)
				var size: float = piece.size
				var opacity: float = 1.0
				if piece.kind == "frost":
					size *= 0.3 + 0.7 * _ease_out(minf(t / 0.25, 1.0))
					opacity = 0.85 * (1.0 - clampf((t - 0.8) / (piece.life - 0.8), 0.0, 1.0))
				elif piece.kind == "ring":
					size *= 0.35 + 0.65 * _ease_out(u)
					opacity = (1.0 - u) * (1.0 - u)
				else:
					opacity = minf(t / 0.06, 1.0) * (1.0 - clampf((t - 0.5) / (piece.life - 0.5), 0.0, 1.0))
				piece.material.set_shader_parameter(&"size", size)
				piece.material.set_shader_parameter(&"opacity", opacity)
			"crystal":
				var grow: float = _ease_out(minf(t / 0.14, 1.0))
				var sink: float = clampf((t - 0.95) / (piece.life - 0.95), 0.0, 1.0)
				var width: float = maxf(piece.size * grow * (1.0 - 0.3 * sink), 0.001)
				var height: float = maxf(piece.size * grow * (1.0 - 0.7 * sink), 0.001)
				piece.node.transform = Transform3D(piece.basis * Basis.from_scale(Vector3(width, height, width)), piece.origin)
				piece.material.set_shader_parameter(&"opacity", 1.0 - sink)
				piece.material.set_shader_parameter(&"flow_scroll", t * 0.3)
			"gift":
				var flight: float = minf(t, piece.landing)
				var at: Vector3 = piece.origin + piece.velocity * flight + Vector3.DOWN * 0.5 * GIFT_GRAVITY * flight * flight
				var shrink: float = 1.0 - clampf((t - (piece.life - GIFT_SHRINK_S)) / GIFT_SHRINK_S, 0.0, 1.0)
				var turned: Basis = Basis(piece.spin_axis, piece.spin_speed * flight) * piece.basis
				piece.node.transform = Transform3D(turned.scaled(Vector3.ONE * piece.size * maxf(shrink, 0.001)), at)
			"snow", "sparkle":
				# Thrown out and slowed, then drifting down like snow.
				var across: Vector3 = Vector3(piece.velocity.x, 0.0, piece.velocity.z)
				var spread: float = TankBlast.smoke_offset_at(across.length(), 3.0, t)
				var rise: float = piece.velocity.y * t - 0.5 * SNOW_GRAVITY * t * t
				piece.node.position = piece.origin + across.normalized() * spread + Vector3.UP * rise
				piece.material.set_shader_parameter(&"roll", piece.roll + piece.roll_speed * t)
				piece.material.set_shader_parameter(&"opacity",
					minf(t / 0.1, 1.0) * (1.0 - clampf((t - (piece.life - 0.6)) / 0.6, 0.0, 1.0)))
			"smoke":
				var speed: float = piece.velocity.length()
				piece.node.position = piece.origin + piece.velocity.normalized() * TankBlast.smoke_offset_at(speed, 8.0, t)
				piece.material.set_shader_parameter(&"size", piece.size * (0.55 + 0.45 * _ease_out(u)))
				piece.material.set_shader_parameter(&"roll", piece.roll + piece.roll_speed * t)
				piece.material.set_shader_parameter(&"opacity", 0.55 * minf(t / 0.12, 1.0) * pow(1.0 - u, 1.3))
	return alive


static func _ease_out(x: float) -> float:
	var left: float = 1.0 - clampf(x, 0.0, 1.0)
	return 1.0 - left * left * left


## Loads the art once; false when any of it is missing.
static func _load_art() -> bool:
	if not _meshes.is_empty():
		return true
	var textures: Dictionary = {}
	for texture: String in TEXTURES:
		var loaded: Texture2D = load(ART_FOLDER + texture + ".png") as Texture2D
		if loaded == null:
			return false
		textures[texture] = loaded
	var meshes: Dictionary = {}
	for mesh: String in MESHES:
		var loaded: Mesh = load(ART_FOLDER + mesh + ".obj") as Mesh
		if loaded == null:
			return false
		meshes[mesh] = loaded
	_textures = textures
	_meshes = meshes
	return true


## A painted gift lit by the scene, its paint also glowing a little so it reads at night.
static func _gift_material(gift: String) -> StandardMaterial3D:
	if _gift_materials.has(gift):
		return _gift_materials[gift]
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_texture = _textures[gift]
	material.roughness = 0.55
	material.emission_enabled = true
	material.emission_texture = _textures[gift]
	material.emission_energy_multiplier = 0.35
	_gift_materials[gift] = material
	return material


static func _sprite_shader_for() -> Shader:
	if _sprite_shader == null:
		_sprite_shader = EffectMaterial.make_shader(SPRITE_BODY)
	return _sprite_shader


static func _ice_shader_for() -> Shader:
	if _ice_shader == null:
		_ice_shader = EffectMaterial.make_shader(ICE_BODY)
	return _ice_shader
