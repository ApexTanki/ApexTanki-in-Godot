class_name OverdriveSparkles
extends Node3D
## The overdrive's activation, as the RSC client plays it (owner request of 2026-11-05: "the same activation effect as RSC,
## delete the old system"): `alternativa.tanks.models.effects.ultimate.SparkleSphereEffect`, started by
## `UltimateEffectModel.showUltimateUsed`, read from the decompiled library.swf.
##
## 42 camera-facing sparkles (RSC's `SparkleEffect`: a 512 x 512 Sprite3D, additive blend, soft attenuation 100) sit at the
## vertices of an icosphere round the hull. They fly OUT from the hull to 7 m over 0.333 s, their alpha rising with the
## radius (t^0.25) and their size growing from 1x to 1.5x, then fly back IN over 1 s (t^0.3) and fade, so for 1.333 s a
## glowing sphere of lights opens round the tank and closes again. Nothing else is drawn: no dome, no rings, no light.
## The colour the server sends in RSC is "10013694", eight characters where the colour parser wants six, so it parses to
## no tint at all: the sparkles are the picture's own blue (assets/overdrive/sparkle.png).
##
## The sound is RSC's resource 1500011, byte for byte the same file as assets/sfx/overdrive/overdrive.mp3: played whole,
## positional on the tank, from the moment the sparkles start.
##
## A child of the tank it plays on; the sparkles themselves are top-level (placed in the world each frame, the tank's
## rotation never turns them), and the whole thing frees itself after [constant DURATION_SECONDS].

## SparkleSphereEffect.increaseTime and the decrease time of an effect that is not a "consumer".
const OPEN_SECONDS: float = 0.333
const CLOSE_SECONDS: float = 1.0
## `radius` of the effect (700 units of 1 cm) and the sprite's own 512 units, metres.
const RADIUS_METERS: float = 7.0
const SPARKLE_SIZE_METERS: float = 5.12
## `addScale`: a sparkle is 1x at the hull and 1.5x at the full radius.
const ADD_SCALE: float = 0.5
## Where the sphere is centred above the tank's origin: RSC adds 100 units to the hull mesh's z.
const CENTRE_HEIGHT_METERS: float = 1.0
## The curves' exponents (Math.pow(t, 0.25) going out, Math.pow(t, 0.3) coming back).
const OPEN_EXPONENT: float = 0.25
const CLOSE_EXPONENT: float = 0.3
## Sprite3D.softAttenuation = 100 units: a sparkle fades out within a metre of a surface it touches.
const SOFT_FADE_METERS: float = 1.0
const DURATION_SECONDS: float = OPEN_SECONDS + CLOSE_SECONDS
const SPARKLE_TEXTURE: Texture2D = preload("res://assets/overdrive/sparkle.png")
const SOUND: String = "res://assets/sfx/overdrive/overdrive.mp3"

static var _directions: PackedVector3Array = PackedVector3Array()

var _age: float = 0.0
var _sparkles: Array[MeshInstance3D] = []
var _materials: Array[StandardMaterial3D] = []


## Plays the activation on [param tank] (a Node3D that is in the tree) and returns it. [param with_sound] false is for the
## tools, which have no use for the voices.
static func play(tank: Node3D, with_sound: bool = true) -> OverdriveSparkles:
	if tank == null or not tank.is_inside_tree():
		return null
	var effect: OverdriveSparkles = OverdriveSparkles.new()
	effect.name = "OverdriveSparkles"
	# Driven per rendered frame from the tank's own pose.
	effect.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	tank.add_child(effect)
	if with_sound:
		effect._play_sounds(tank)
	return effect


## The unit directions the sparkles fly along: the vertices of an icosphere of frequency 2 (RSC: GeoSphere(100, 2), its
## duplicate vertices folded), 42 of them: the 12 corners first (the first straight up, the twelfth straight down), then the
## 30 edge midpoints.
static func directions() -> PackedVector3Array:
	if not _directions.is_empty():
		return _directions
	var corners: PackedVector3Array = PackedVector3Array([Vector3.UP])
	var ring_height: float = 0.4472136
	var ring_radius: float = 0.8944272
	for index: int in 5:
		var angle: float = TAU * float(index) / 5.0
		corners.append(Vector3(cos(angle) * ring_radius, ring_height, sin(angle) * ring_radius))
	for index: int in 5:
		var angle: float = PI * float(index * 2 + 1) / 5.0
		corners.append(Vector3(cos(angle) * ring_radius, -ring_height, sin(angle) * ring_radius))
	corners.append(Vector3.DOWN)
	var result: PackedVector3Array = corners.duplicate()
	# The midpoint of every edge: the pairs of corners as near each other as neighbours are (an edge is about 1.0515).
	for first: int in corners.size():
		for second: int in range(first + 1, corners.size()):
			if corners[first].distance_to(corners[second]) < 1.1:
				result.append(((corners[first] + corners[second]) * 0.5).normalized())
	_directions = result
	return _directions


## How far out the sparkles are at [param age] seconds, 0..1, which is also their alpha: t^0.25 over 0.333 s, then
## t^0.3 running backwards over 1 s; 0 once the effect is over (SparkleSphereEffect.play).
static func sparkle_value(age: float) -> float:
	if age <= 0.0 or age >= DURATION_SECONDS:
		return 0.0
	if age <= OPEN_SECONDS:
		return pow(age / OPEN_SECONDS, OPEN_EXPONENT)
	return pow(1.0 - (age - OPEN_SECONDS) / CLOSE_SECONDS, CLOSE_EXPONENT)


## How big a sparkle is at [param age] seconds, as a multiple of its own size: 1 + value * ADD_SCALE.
static func sparkle_scale(age: float) -> float:
	return 1.0 + sparkle_value(age) * ADD_SCALE


func _ready() -> void:
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE * SPARKLE_SIZE_METERS
	for direction: Vector3 in directions():
		var material: StandardMaterial3D = StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		material.billboard_keep_scale = true
		material.albedo_texture = SPARKLE_TEXTURE
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		material.proximity_fade_enabled = true
		material.proximity_fade_distance = SOFT_FADE_METERS
		var sparkle: MeshInstance3D = MeshInstance3D.new()
		sparkle.name = "Sparkle"
		sparkle.mesh = quad
		sparkle.material_override = material
		sparkle.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sparkle.top_level = true
		sparkle.visible = false
		add_child(sparkle)
		_sparkles.append(sparkle)
		_materials.append(material)
	_apply()


func _process(delta: float) -> void:
	_age += delta
	if _age >= DURATION_SECONDS:
		queue_free()
		return
	_apply()


## Jumps the clock to [param age] seconds and draws that frame, for the tools' stills. The effect still frees itself when
## its clock runs out, so a tool that holds a frame also stops [method Node.set_process].
func seek(age: float) -> void:
	_age = clampf(age, 0.0, DURATION_SECONDS - 0.001)
	_apply()


func sparkle_count() -> int:
	return _sparkles.size()


func _apply() -> void:
	var value: float = sparkle_value(_age)
	var centre: Vector3 = global_position + Vector3.UP * CENTRE_HEIGHT_METERS
	var scale_now: float = sparkle_scale(_age)
	var all_directions: PackedVector3Array = directions()
	for index: int in _sparkles.size():
		var sparkle: MeshInstance3D = _sparkles[index]
		sparkle.visible = value > 0.0
		if value <= 0.0:
			continue
		sparkle.global_position = centre + all_directions[index] * RADIUS_METERS * value
		sparkle.scale = Vector3.ONE * scale_now
		_materials[index].albedo_color = Color(1.0, 1.0, 1.0, value)


func _play_sounds(tank: Node3D) -> void:
	var centre: Vector3 = tank.global_position + Vector3.UP * CENTRE_HEIGHT_METERS
	var stream: AudioStream = load(SOUND) as AudioStream
	if stream != null:
		var _voice: Variant = BattleAudio.play(tank, stream, centre, 1.0, BattleAudio.NEAR_RADIUS_METRES,
			BattleAudio.FAR_RADIUS_METRES, BattleAudio.FAR_DELIMITER, 0.0, 0.0, tank)
