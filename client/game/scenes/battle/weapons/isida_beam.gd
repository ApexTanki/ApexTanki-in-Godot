class_name IsidaBeam
extends Node3D
## One isida beam, drawn with the isida shot effect of the RSC / FlashTanki server — owner-directed 2026-10-15 ("use isida shot
## effect from this source code: …\Desktop\RSC"), which replaces the BinbunVFX "Beam VFX" pack of 2026-09-23 (docs/WEAPONS_SPEC.md
## section 6.8; the pack stays vendored and unused). [HealWeapon] builds one per burst and moves it every rendered frame;
## everything about WHERE the beam runs (muzzle to the target's turret pivot less 1.50 m, never under 0.10 m) is the original's
## `updateShaft` (HealingGunGraphicEffect.as:232-255) and lives in [HealWeapon]. This class only owns how it LOOKS.
##
## The server names four pictures for the weapon (`damagingRay`, `damagingBall`, `healingRay`, `healingBall`, the same for
## m0..m3, converted by tools/import_rsc_isida.gd into res://assets/rsc_isida/) and, per modification, a recolour of each mode's
## pair (`bcsh`: brightness, contrast, saturation, hue — [IsidaRscData.BCSH]). So:
##   * the RAY is the 128 x 512 strip, one plane the whole length of the beam, turned about the beam's axis to face the camera
##     (isida_ray.gdshader), 1.00 m wide like the original's, repeating every [constant RAY_TILE_M] and flowing along the beam
##     — toward the target when healing, back toward the gun when damaging (the nanobots go where the matter goes);
##   * the BALL is the 32-frame sheet (isida_ball.gdshader), a camera-facing sprite on the muzzle ([constant START_BALL_M],
##     the original's 1.20 m spark) and one on the beam's end ([constant END_BALL_M], its 2.00 m end ball), stepped by the
##     shader's own clock at [constant BALL_FPS]; the end ball of DAMAGE plays backwards, as the original's did (:177-184);
##   * IDLE (nothing locked) draws the muzzle ball alone, the heal sheet as it comes (the server's idle light is one blue for
##     all four modifications, so its sprite is not recoloured either).
## The materials are shared by every beam of a style (mode, modification, role) and nothing runs per frame but the placement.
##
## How the recolour is read — an **assumption**: the numbers are those of the Flash "adjust colour" filter (brightness is
## added in 0..255 units, contrast a factor 1 + c/100, saturation 1 + 3 s/100 when positive and 1 + s/100 when negative,
## hue a rotation in degrees), applied hue, saturation, contrast, brightness on the picture's own (sRGB) values. Tried
## against the server's own light colours of the same mode and modification, this reading lands the sprite's hue within about
## 15 degrees of the light's on seven of the eight rows (docs/WEAPONS_SPEC.md section 6.8).

const RAY_SHADER_PATH: String = "res://scenes/battle/weapons/isida_ray.gdshader"
const BALL_SHADER_PATH: String = "res://scenes/battle/weapons/isida_ball.gdshader"
const ART_DIR: String = "res://assets/rsc_isida/"
## The four pictures, by the names of [constant IsidaRscData.RESOURCE_IDS].
const ART_NAMES: PackedStringArray = ["damage_ray", "heal_ray", "damage_ball", "heal_ball"]

## The ray plane's width, metres (the original's 1.00 m `TrailQuad`).
const RAY_WIDTH_M: float = 1.0
## Metres of beam per repeat of the 128 x 512 strip (a quarter of its aspect ratio at the plane's width).
const RAY_TILE_M: float = 4.0
## The muzzle ball and the end ball, square edge in metres (HealingGunGraphicEffect.as:71-72, 120 and 200 cm).
const START_BALL_M: float = 1.2
const END_BALL_M: float = 2.0
## The sheet's rate, frames per second (32 frames: a 1.6 s lap). The original stepped its 10-cell sheets at 15 fps; the
## server's sheet is three times as long. **Assumption**: the rate is not in the source.
const BALL_FPS: float = 20.0
## Below this squared sine between the beam and the up hint the two are parallel and [method Basis.looking_at] has no roll to
## solve for. Not a source number: the threshold [TrailQuad] and [MuzzleFlash] use for their own degenerate frame.
const PARALLEL_EPSILON: float = 0.000001

## The art and the shaders, loaded once and kept for every beam of the battle.
static var _textures: Dictionary = {}
static var _ray_shader: Shader = null
static var _ball_shader: Shader = null
## One [ShaderMaterial] per style key ("ray_damage_m2", "ball_heal_m0_end", …).
static var _materials: Dictionary = {}
static var _art_tried: bool = false
static var _art_requested: bool = false

## The three parts: the ray plane, and the muzzle and end balls.
var _ray: MeshInstance3D = null
var _start_ball: MeshInstance3D = null
var _end_ball: MeshInstance3D = null
## The colour last given to [method set_tint]: the server's light colour of the mode and modification — kept for the lights and
## the checks; the sprites are recoloured by [IsidaRscData.BCSH], not by it.
var _tint: Color = Color.WHITE
## True after [method show_beam], false after [method show_idle].
var _beam_shown: bool = false
var _healing: bool = false
var _modification: int = 0
## The last placement, world metres: kept so a [method place] that runs before this node is in the tree is applied in
## [method _ready].
var _from_point: Vector3 = Vector3.ZERO
var _facing: Basis = Basis.IDENTITY
## Metres from the start to the end, as last placed; 0 before the first non-zero placement.
var _length_m: float = 0.0
var _placed: bool = false


## Starts loading the art and the two shaders on the resource loader's own thread (docs/CONVENTIONS.md item 12), so that
## [method make] finds them ready — WeaponWarmup.prepare() calls it as a battle's load starts when the roster has an isida.
## Nothing when they are loaded, were tried or are already requested.
static func request_pack() -> void:
	if _art_tried or _art_requested or _all_loaded():
		return
	var any: bool = false
	for path: String in _art_paths():
		if ResourceLoader.exists(path):
			any = ResourceLoader.load_threaded_request(path, "", true) == OK or any
	for path: String in [RAY_SHADER_PATH, BALL_SHADER_PATH]:
		if ResourceLoader.exists(path):
			any = ResourceLoader.load_threaded_request(path, "", true) == OK or any
	_art_requested = any


## True when [method load_art] would hand the art back without loading anything now: it is cached, or every threaded request
## has finished. False before a request, while it runs, and when the art is missing.
static func pack_ready() -> bool:
	if _all_loaded():
		return true
	if not _art_requested:
		return false
	for path: String in _art_paths() + PackedStringArray([RAY_SHADER_PATH, BALL_SHADER_PATH]):
		if ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_LOADED:
			return false
	return true


## Loads (or takes from the threaded request) the four pictures and the two shaders, once. False — with one error for the
## whole run — when one is missing from the project.
static func load_art() -> bool:
	if _all_loaded():
		return true
	if _art_tried:
		return false
	_art_tried = true
	_art_requested = false
	for index: int in ART_NAMES.size():
		var texture: Texture2D = load(_art_paths()[index]) as Texture2D
		if texture == null:
			push_error("IsidaBeam: %s is not in the project; isida draws no beam." % _art_paths()[index])
			return false
		_textures[ART_NAMES[index]] = texture
	_ray_shader = load(RAY_SHADER_PATH) as Shader
	_ball_shader = load(BALL_SHADER_PATH) as Shader
	if _ray_shader == null or _ball_shader == null:
		push_error("IsidaBeam: the isida shaders are not in the project; isida draws no beam.")
		return false
	return true


## Warm-up behind the loading overlay (WeaponWarmup, docs/WEAPONS_SPEC.md section 4.3): one beam through [method make], shown
## whole, running [constant EffectMaterial.WARM_SIZE_M] across the view from [method EffectMaterial.warm_spot] — both
## shaders compiled with the real textures. The caller frees it. Nothing when the art is missing or [param field] is not in
## the tree.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var beam: IsidaBeam = make(field)
	if beam == null:
		return nodes
	var spot: Vector3 = EffectMaterial.warm_spot(camera)
	beam.place(spot, spot + camera.global_basis.x * EffectMaterial.WARM_SIZE_M, camera.global_basis.y)
	beam.show_beam(Color.WHITE, false, 0)
	nodes.append(beam)
	return nodes


## Builds one beam under [param parent] — through [method WeaponField.add_effect] when the parent is the battle's field —
## with no shadows and the weapon visual layer, hidden until [method show_idle] or [method show_beam] dresses it. Null when
## [param parent] is null or the art is missing.
static func make(parent: Node3D) -> IsidaBeam:
	if parent == null or not load_art():
		return null
	var beam: IsidaBeam = IsidaBeam.new()
	beam.name = "IsidaBeam"
	beam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	beam._build()
	var field: WeaponField = parent as WeaponField
	if field != null:
		field.add_effect(beam)
	else:
		parent.add_child(beam)
	return beam


## Remembers [param tint], the server's light colour of this mode and modification. The sprites do not take it (see the class
## doc); [HealWeapon] and the checks read it back.
func set_tint(tint: Color) -> void:
	_tint = Color(tint.r, tint.g, tint.b, 1.0)


## The colour last given to [method set_tint]; white before the first.
func get_tint() -> Color:
	return _tint


## IDLE — nothing locked: the muzzle ball alone, the heal sheet as it comes, [param modification] is only remembered. The ray and
## the end ball are hidden, the way the original dropped them and kept the spark (HealingGunGraphicEffect.as:305-317).
func show_idle(tint: Color, modification: int = 0) -> void:
	set_tint(tint)
	_beam_shown = false
	_modification = modification
	_healing = true
	_ray.visible = false
	_end_ball.visible = false
	_start_ball.material_override = _material(&"ball", true, -1, &"start")
	_start_ball.visible = true


## HEAL / DAMAGE — a target locked: the muzzle ball, the ray and the end ball in the look of [param modification]'s [param
## healing] or damage mode (HealingGunGraphicEffect.as:318-359 add the ray and the end ball).
func show_beam(tint: Color, healing: bool = false, modification: int = 0) -> void:
	set_tint(tint)
	_beam_shown = true
	_healing = healing
	_modification = clampi(modification, 0, 3)
	_ray.material_override = _material(&"ray", healing, _modification, &"", shot_effect_id)
	_start_ball.material_override = _material(&"ball", healing, _modification, &"start", shot_effect_id)
	_end_ball.material_override = _material(&"ball", healing, _modification, &"end", shot_effect_id)
	_ray.visible = true
	_start_ball.visible = true
	_end_ball.visible = true


## True after [method show_beam], false after [method show_idle] (and before either).
func is_beam_shown() -> bool:
	return _beam_shown


## True when the last dressing was a healing look (idle counts: it is the heal sheet).
func is_healing_look() -> bool:
	return _healing


## The modification the last [method show_beam] was dressed for.
func get_modification() -> int:
	return _modification


## Puts the start at [param from_point] and aims −Z at [param to_point] (world metres), rolled so the beam's +Y follows [param
## up_hint] (the gun frame's own up; any axis not parallel to the beam when it is). A zero distance moves the start and keeps
## the previous orientation and length. Before this node is in the tree the values are kept and applied in [method _ready].
func place(from_point: Vector3, to_point: Vector3, up_hint: Vector3) -> void:
	_from_point = from_point
	var span: Vector3 = to_point - from_point
	var distance: float = span.length()
	if not is_zero_approx(distance):
		var direction: Vector3 = span / distance
		_facing = Basis.looking_at(direction, _up_for(direction, up_hint))
		_length_m = distance
	_placed = true
	_apply_placement()


## Metres from the start to the end, as last placed; 0 before the first non-zero placement.
func get_length() -> float:
	return _length_m


## The beam's start, world metres: this node's origin.
func get_start_point() -> Vector3:
	return global_position if is_inside_tree() else _from_point


## The beam's end, world metres: where the end ball stands. Computed from the kept placement while the beam is not in the
## tree yet.
func get_end_point() -> Vector3:
	if is_instance_valid(_end_ball) and _end_ball.is_inside_tree():
		return _end_ball.global_position
	return _from_point - _facing.z * _length_m


## The three drawn parts (the checks read their materials and visibility).
func get_ray() -> MeshInstance3D:
	return _ray


func get_start_ball() -> MeshInstance3D:
	return _start_ball


func get_end_ball() -> MeshInstance3D:
	return _end_ball


## The material a style uses ([param kind] &"ray" or &"ball", [param role] &"start" / &"end" for a ball): shared by every beam
## of the same look, built once. [param modification] −1 is the idle look (no recolour). The checks compare against it.
static func style_material(kind: StringName, healing: bool, modification: int, role: StringName) -> ShaderMaterial:
	if not load_art():
		return null
	return _material(kind, healing, modification, role)


## Frees the beam. Safe to call more than once.
func stop() -> void:
	if is_queued_for_deletion():
		return
	queue_free()


func _ready() -> void:
	_apply_placement()


## The three parts, hidden: a plane whose +Y runs down the beam (rotated so it follows the node's −Z, its Y scale the length
## in [method _apply_placement]) and two unit sprites. Each gets no shadow, no GI and the weapon visual layer
## (docs/WEAPONS_SPEC.md section 2.8, the same walk [method WeaponField.add_effect] stamps).
func _build() -> void:
	var plane: QuadMesh = QuadMesh.new()
	plane.size = Vector2.ONE
	plane.center_offset = Vector3(0.0, 0.5, 0.0)
	_ray = _part("Ray", plane)
	var sprite: QuadMesh = QuadMesh.new()
	sprite.size = Vector2.ONE
	_start_ball = _part("StartBall", sprite)
	_end_ball = _part("EndBall", sprite)
	# Each ball starts on its own frame, so the two do not pulse together.
	_start_ball.set_instance_shader_parameter(&"phase", randf())
	_end_ball.set_instance_shader_parameter(&"phase", randf())
	_ray.transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3.ZERO)


func _part(part_name: String, mesh: Mesh) -> MeshInstance3D:
	var node: MeshInstance3D = MeshInstance3D.new()
	node.name = part_name
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	node.extra_cull_margin = 2.0
	node.visible = false
	add_child(node)
	return node


## Writes the kept placement once this node is in the tree: the transform on this node, the length on the ray's Y scale and the
## end ball's place. A zero length is never written.
func _apply_placement() -> void:
	if not _placed or not is_inside_tree():
		return
	global_transform = Transform3D(_facing, _from_point)
	if _length_m > 0.0:
		_ray.transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5).scaled_local(Vector3(1.0, _length_m, 1.0)), Vector3.ZERO)
		_end_ball.position = Vector3(0.0, 0.0, -_length_m)


static func _art_paths() -> PackedStringArray:
	var paths: PackedStringArray = PackedStringArray()
	for art_name: String in ART_NAMES:
		paths.append(ART_DIR + art_name + ".png")
	return paths


static func _all_loaded() -> bool:
	return _textures.size() == ART_NAMES.size() and _ray_shader != null and _ball_shader != null


## The shared material of one look, built on first use.
var shot_effect_id: String = ""


static func _material(kind: StringName, healing: bool, modification: int, role: StringName, effect_id: String = "") -> ShaderMaterial:
	var key: String = "%s_%s_m%d_%s_%s" % [kind, "heal" if healing else "damage", modification, role, effect_id]
	var cached: Variant = _materials.get(key)
	if cached is ShaderMaterial:
		return cached
	var material: ShaderMaterial = ShaderMaterial.new()
	var adjust: Vector4 = Vector4.ZERO
	if ShotEffects.profiles("isida").is_empty() and modification >= 0 and modification < IsidaRscData.BCSH.size():
		var row: Dictionary = IsidaRscData.BCSH[modification]["heal" if healing else "damage"]
		adjust = Vector4(float(row["brightness"]), float(row["contrast"]), float(row["saturation"]), float(row["hue"]))
	material.resource_name = "isida_" + key
	if kind == &"ray":
		material.shader = _ray_shader
		material.set_shader_parameter(&"ray_texture", ShotEffects.texture("isida", effect_id, "healRay" if healing else "damageRay"))
		material.set_shader_parameter(&"width_m", RAY_WIDTH_M)
		material.set_shader_parameter(&"tile_m", RAY_TILE_M)
		# Healing flows toward the target, damaging back to the gun.
		material.set_shader_parameter(&"flow", 1.1 if healing else -1.1)
	else:
		material.shader = _ball_shader
		var ball: Texture2D = ShotEffects.texture("isida", effect_id, "healBall" if healing else "damageBall")
		material.set_shader_parameter(&"ball_texture", ball)
		if ball != null:
			var authored: Dictionary = ball.get_meta(&"shot_frame", {})
			var width: float = float(authored.get("frameWidth", ball.get_width()))
			var height: float = float(authored.get("frameHeight", ball.get_height()))
			material.set_shader_parameter(&"grid", Vector2(ball.get_width() / width, ball.get_height() / height))
			material.set_shader_parameter(&"frame_count", float(authored.get("numFrames", 1)))
		material.set_shader_parameter(&"size_m", START_BALL_M if role == &"start" else END_BALL_M)
		var authored_fps: float = float(ball.get_meta(&"shot_frame", {}).get("fps", BALL_FPS)) if ball != null else BALL_FPS
		material.set_shader_parameter(&"fps", authored_fps)
		# The end ball of DAMAGE plays backwards (HealingGunGraphicEffect.as:177-184).
		material.set_shader_parameter(&"direction", -1.0 if (role == &"end" and not healing) else 1.0)
	material.set_shader_parameter(&"adjust", adjust)
	_materials[key] = material
	return material


## [param up_hint] when it is usable for a beam along [param direction], else world up, else — for a vertical beam — world back:
## [method Basis.looking_at] errors on an up parallel to the target.
static func _up_for(direction: Vector3, up_hint: Vector3) -> Vector3:
	var up: Vector3 = up_hint.normalized()
	if up.cross(direction).length_squared() > PARALLEL_EPSILON:
		return up
	if Vector3.UP.cross(direction).length_squared() > PARALLEL_EPSILON:
		return Vector3.UP
	return Vector3.BACK
