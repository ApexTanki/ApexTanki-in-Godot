class_name SupplyColumn
extends Node3D
## A supply's activation on a tank, as the original client shows it (owner request of 2026-11-05: "read frame by frame this
## video ... it shows visual activation effects on the player's tank model ... make it the same"): a column of coloured
## light rises out of the tank's turret, streaked with thin vertical lines that drift upwards and fading out towards its
## top; a soft glow sits on the turret and a few sparkles climb inside the column. It takes about a third of a second to
## grow, holds, and is gone in a little under a second. Repair kit, double armour, double damage and nitro each have their own
## colour; the mine and the gold box show nothing on the tank (their slot flashes, nothing else).
##
## It replaces the old whole-tank tint (PlayerTank.play_supply_highlight, owner request of 2026-10-14), which the recording does
## not have: the tank itself keeps its own colours.
##
## A child of the tank it plays on, but the column and the sparkles are top-level and placed from the tank's position every frame,
## so the tank's turning never tilts them; the effect frees itself after [constant DURATION_SECONDS].

## The colour of each effect's light, sRGB (the recording: a saturated green, amber, red-orange and yellow).
const COLORS: Dictionary[String, Color] = {
	"repair_kit": Color(0.28, 1.0, 0.16),
	"double_armor": Color(1.0, 0.68, 0.18),
	"double_damage": Color(1.0, 0.26, 0.10),
	"nitro": Color(1.0, 0.92, 0.08),
}
## How long the column takes to rise to its full height, how long it stays whole, and when it is gone: seconds.
const GROW_SECONDS: float = 0.30
const HOLD_UNTIL_SECONDS: float = 0.60
const DURATION_SECONDS: float = 0.95
## How fast the light comes in at the start, seconds.
const FADE_IN_SECONDS: float = 0.10
## The column: a ring of this radius, this tall, standing on the turret ([constant BASE_HEIGHT_METERS] above the tank's origin).
const RADIUS_METERS: float = 0.6
const HEIGHT_METERS: float = 2.2
const BASE_HEIGHT_METERS: float = 0.6
const SEGMENTS: int = 28
const RINGS: int = 14
## How bright the whole column is at its strongest (additive alpha).
const INTENSITY: float = 1.0
## The streaks' texture is repeated this many times round the column and drifts up by this much of its height a second.
const STREAK_REPEATS: float = 2.0
const STREAK_DRIFT_PER_SECOND: float = 1.4
## The glow on the turret.
const GLOW_SIZE_METERS: float = 1.43
const GLOW_HEIGHT_METERS: float = 0.28
## The sparkles climbing in the column.
const SPARKLE_COUNT: int = 18
const SPARKLE_SIZE_METERS: Vector2 = Vector2(0.066, 0.12)
const SPARKLE_LIFETIME_SECONDS: Vector2 = Vector2(0.45, 0.80)
const SPARKLE_START_WINDOW_SECONDS: float = 0.32
const SPARKLE_RISE_METERS_PER_SECOND: Vector2 = Vector2(1.9, 3.3)

static var _streak_texture: ImageTexture = null
static var _dot_texture: ImageTexture = null

var _age: float = 0.0
var _color: Color = Color.WHITE
var _column: MeshInstance3D = null
var _column_material: StandardMaterial3D = null
var _glow: MeshInstance3D = null
var _glow_material: StandardMaterial3D = null
var _sparkles: Array[Dictionary] = []


## Plays the activation of [param effect_id] (repair_kit, double_armor, double_damage or nitro) on [param tank] (a Node3D that is
## in the tree) and returns it; null for any other id. [param with_sound] false is for the tools.
static func play(tank: Node3D, effect_id: String, with_sound: bool = true) -> SupplyColumn:
	if tank == null or not tank.is_inside_tree() or not COLORS.has(effect_id):
		return null
	var effect: SupplyColumn = SupplyColumn.new()
	effect.name = "SupplyColumn"
	effect._color = COLORS[effect_id]
	# Driven per rendered frame from the tank's own pose.
	effect.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	tank.add_child(effect)
	if with_sound:
		SupplySounds.play_activation(tank, effect_id)
	return effect


## Takes every column off [param tank] at once (the overdrive's own opening is the show).
static func cut(tank: Node3D) -> void:
	if tank == null:
		return
	for child: Node in tank.get_children():
		if child is SupplyColumn:
			child.queue_free()


func get_color() -> Color:
	return _color


## The light's strength at [param age] seconds, 0..1: in over [constant FADE_IN_SECONDS], whole until [constant HOLD_UNTIL_SECONDS],
## then out by [constant DURATION_SECONDS].
static func strength(age: float) -> float:
	if age <= 0.0 or age >= DURATION_SECONDS:
		return 0.0
	var rise: float = clampf(age / FADE_IN_SECONDS, 0.0, 1.0)
	var fall: float = 1.0 - smoothstep(HOLD_UNTIL_SECONDS, DURATION_SECONDS, age)
	return rise * fall


## How much of its height the column has at [param age] seconds, 0..1 (it shoots up and eases off): the first frames of the
## recording show it already a good way up.
static func height_share(age: float) -> float:
	var t: float = clampf(age / GROW_SECONDS, 0.0, 1.0)
	return 0.18 + 0.82 * (1.0 - (1.0 - t) * (1.0 - t))


func _ready() -> void:
	_build_column()
	_build_glow()
	_build_sparkles()
	_apply()


func _process(delta: float) -> void:
	_age += delta
	if _age >= DURATION_SECONDS:
		queue_free()
		return
	_apply()


## Jumps the clock to [param age] seconds and draws that frame, for the tools' stills.
func seek(age: float) -> void:
	_age = clampf(age, 0.0, DURATION_SECONDS - 0.001)
	_apply()


func get_age() -> float:
	return _age


func sparkle_count() -> int:
	return _sparkles.size()


# --- Building ---------------------------------------------------------------------------------------------------------


func _build_column() -> void:
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()
	for ring: int in range(RINGS + 1):
		var t: float = float(ring) / float(RINGS)
		# Brightest at the turret, fading out towards the top (the recording: still bright half way up, gone at the top).
		var fade: float = pow(1.0 - t, 1.25)
		for segment: int in range(SEGMENTS + 1):
			var angle: float = TAU * float(segment) / float(SEGMENTS)
			vertices.append(Vector3(cos(angle) * RADIUS_METERS, t * HEIGHT_METERS, sin(angle) * RADIUS_METERS))
			normals.append(Vector3(cos(angle), 0.0, sin(angle)))
			uvs.append(Vector2(STREAK_REPEATS * float(segment) / float(SEGMENTS), 1.0 - t))
			colors.append(Color(1.0, 1.0, 1.0, fade))
	for ring: int in range(RINGS):
		for segment: int in range(SEGMENTS):
			var a: int = ring * (SEGMENTS + 1) + segment
			var b: int = a + 1
			var c: int = a + SEGMENTS + 1
			var d: int = c + 1
			indices.append_array(PackedInt32Array([a, c, b, b, c, d]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_column_material = _additive_material(_streaks())
	_column_material.vertex_color_use_as_albedo = true
	_column = MeshInstance3D.new()
	_column.name = "Column"
	_column.mesh = mesh
	_column.material_override = _column_material
	_column.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_column.top_level = true
	add_child(_column)


func _build_glow() -> void:
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE * GLOW_SIZE_METERS
	_glow_material = _additive_material(_dot())
	_glow_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_glow_material.billboard_keep_scale = true
	_glow = MeshInstance3D.new()
	_glow.name = "Glow"
	_glow.mesh = quad
	_glow.material_override = _glow_material
	_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_glow.top_level = true
	add_child(_glow)


func _build_sparkles() -> void:
	var random: RandomNumberGenerator = RandomNumberGenerator.new()
	random.randomize()
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE
	for index: int in SPARKLE_COUNT:
		var material: StandardMaterial3D = _additive_material(_dot())
		material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		material.billboard_keep_scale = true
		var node: MeshInstance3D = MeshInstance3D.new()
		node.name = "Sparkle"
		node.mesh = quad
		node.material_override = material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.top_level = true
		node.visible = false
		add_child(node)
		var spot: Vector2 = Vector2.from_angle(random.randf() * TAU) * sqrt(random.randf()) * RADIUS_METERS * 0.8
		_sparkles.append({
			"node": node,
			"material": material,
			"start": random.randf() * SPARKLE_START_WINDOW_SECONDS,
			"life": random.randf_range(SPARKLE_LIFETIME_SECONDS.x, SPARKLE_LIFETIME_SECONDS.y),
			"spot": spot,
			"rise": random.randf_range(SPARKLE_RISE_METERS_PER_SECOND.x, SPARKLE_RISE_METERS_PER_SECOND.y),
			"size": random.randf_range(SPARKLE_SIZE_METERS.x, SPARKLE_SIZE_METERS.y),
		})


## An unshaded, additive material that neither writes depth nor takes fog, drawn from both sides.
func _additive_material(texture: Texture2D) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.disable_fog = true
	material.albedo_texture = texture
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	material.texture_repeat = true
	return material


# --- Per frame --------------------------------------------------------------------------------------------------------


func _apply() -> void:
	var tank: Node3D = get_parent() as Node3D
	var origin: Vector3 = tank.global_position if tank != null else global_position
	var level: float = strength(_age) * INTENSITY
	var base: Vector3 = origin + Vector3.UP * BASE_HEIGHT_METERS
	_column.global_position = base
	_column.scale = Vector3(1.0, height_share(_age), 1.0)
	_column.visible = level > 0.0
	_column_material.albedo_color = Color(_color.r, _color.g, _color.b, level)
	_column_material.uv1_offset = Vector3(0.0, -_age * STREAK_DRIFT_PER_SECOND, 0.0)
	_glow.global_position = base + Vector3.UP * GLOW_HEIGHT_METERS
	_glow.visible = level > 0.0
	_glow_material.albedo_color = Color(_color.r, _color.g, _color.b, level * 0.9)
	for sparkle: Dictionary in _sparkles:
		_apply_sparkle(sparkle, base)


func _apply_sparkle(sparkle: Dictionary, base: Vector3) -> void:
	var node: MeshInstance3D = sparkle["node"]
	var local: float = (_age - float(sparkle["start"])) / float(sparkle["life"])
	if local <= 0.0 or local >= 1.0:
		node.visible = false
		return
	var spot: Vector2 = sparkle["spot"]
	var rise: float = float(sparkle["rise"]) * local * float(sparkle["life"])
	node.visible = true
	node.global_position = base + Vector3(spot.x, 0.3 + rise, spot.y)
	node.scale = Vector3.ONE * float(sparkle["size"]) * (1.0 + 0.4 * local)
	# Quick in, long soft out, with a flicker.
	var alpha: float = smoothstep(0.0, 0.12, local) * (1.0 - local) * (0.75 + 0.25 * sin(_age * 40.0 + float(sparkle["start"]) * 17.0))
	(sparkle["material"] as StandardMaterial3D).albedo_color = Color(minf(_color.r + 0.35, 1.0), minf(_color.g + 0.35, 1.0),
		minf(_color.b + 0.35, 1.0), alpha)


# --- Textures (built once, no files) -----------------------------------------------------------------------------------


## The column's streaks: thin vertical lines of different strength, each wavering up and down, tiling both ways. White colour,
## the strength in alpha.
static func _streaks() -> ImageTexture:
	if _streak_texture != null:
		return _streak_texture
	const WIDTH: int = 128
	const HEIGHT: int = 256
	const COLUMN_WIDTH: int = 4
	var random: RandomNumberGenerator = RandomNumberGenerator.new()
	random.seed = 20261105
	var columns: int = WIDTH / COLUMN_WIDTH
	var strengths: PackedFloat32Array = PackedFloat32Array()
	var phases: PackedFloat32Array = PackedFloat32Array()
	var cycles: PackedInt32Array = PackedInt32Array()
	for column: int in columns:
		strengths.append(0.45 + 0.55 * pow(random.randf(), 1.4))
		phases.append(random.randf() * TAU)
		cycles.append(random.randi_range(2, 5))
	var image: Image = Image.create(WIDTH, HEIGHT, false, Image.FORMAT_RGBA8)
	for x: int in WIDTH:
		var column: int = x / COLUMN_WIDTH
		# A soft edge to each line: brightest in the middle of its 4 pixels.
		var across: float = 1.0 - absf((float(x % COLUMN_WIDTH) + 0.5) / float(COLUMN_WIDTH) * 2.0 - 1.0) * 0.5
		for y: int in HEIGHT:
			var wave: float = 0.62 + 0.38 * sin(float(y) / float(HEIGHT) * TAU * float(cycles[column]) + phases[column])
			var value: float = clampf(strengths[column] * wave * across, 0.0, 1.0)
			image.set_pixel(x, y, Color(1.0, 1.0, 1.0, value))
	image.generate_mipmaps()
	_streak_texture = ImageTexture.create_from_image(image)
	return _streak_texture


## A soft round dot with a bright core, white colour, the strength in alpha.
static func _dot() -> ImageTexture:
	if _dot_texture != null:
		return _dot_texture
	const SIZE: int = 64
	var image: Image = Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var centre: float = float(SIZE - 1) * 0.5
	for x: int in SIZE:
		for y: int in SIZE:
			var distance: float = Vector2(float(x) - centre, float(y) - centre).length() / centre
			var value: float = clampf(1.0 - distance, 0.0, 1.0)
			image.set_pixel(x, y, Color(1.0, 1.0, 1.0, pow(value, 2.2)))
	image.generate_mipmaps()
	_dot_texture = ImageTexture.create_from_image(image)
	return _dot_texture
