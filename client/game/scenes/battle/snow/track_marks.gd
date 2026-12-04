class_name TrackMarks
extends Node3D
## The snow battles' track marks (snow surface design notes "Track marks"): two per tank, one
## per [constant SPACING_M] of ground each tread covers, drawn by ONE MultiMesh of unit quads on one material, aged and
## faded in the vertex stage ([code]track_marks.gdshader[/code]) and gone exactly [constant SnowSurface.TRACK_LIFETIME]
## seconds after they were stamped. Client only: it reads each tank's own tread contacts ([method PlayerTank.get_tread_contacts])
## and sends nothing. The node exists only on a snow battle, never under --headless, and only with Particles on (like TankDust).
##
## One node per SceneTree ([method for_node]); one global ring of [constant GLOBAL_CAP] marks overwriting the oldest first,
## and at most [constant TANK_CAP] per tank ([MarkRing]). A mark written early is overwritten early: the lifetime is only the
## upper bound.

## What [method plan_stamp] and [method TreadTrail.step] answer.
const STAMP_NONE: int = 0
const STAMP: int = 1
## The contact jumped (a teleport, a respawn): this point is the new start, no mark joins it to the old one.
const RESTART: int = 2

## Ground a tread covers between two marks, metres; the quad is a little longer so neighbours overlap.
const SPACING_M: float = 0.8
const MARK_LENGTH_M: float = 1.0
## The tread's width on the ground: the model info gives only the track's centre line, not its band.
const MARK_WIDTH_M: float = 0.55
## A contact that moved more than this in one step jumped.
const MAX_JUMP_M: float = 3.0
## How far above the ground a mark lies, along the hull's up.
const LIFT_M: float = 0.02
const FADE_IN_S: float = 0.15
const PEAK_ALPHA: float = 0.25
## Beyond this a mark fades out with the camera's distance, gone at [constant FAR_FADE_M].
const NEAR_FADE_M: float = 45.0
const FAR_FADE_M: float = 60.0
const GLOBAL_CAP: int = 2048
const TANK_CAP: int = 240
## The clock is taken back by a multiple of this whenever it passes it, every live mark's birth with it ([method advance_clock]):
## the OpenGL (Compatibility) renderer stores a MultiMesh's custom data as HALF floats, whose resolution is 2 s past 2048 s, so
## a clock that grew for the whole battle would stamp births seconds wrong. Under 30 s the resolution is 0.016 s.
const REBASE_S: float = 30.0
## Under the dust: marks draw first among the transparent surfaces.
const RENDER_PRIORITY: int = -2
const SHADER_PATH: String = "res://scenes/battle/snow/track_marks.gdshader"
const GROUP: StringName = &"track_marks"
const NODE_NAME: StringName = &"TrackMarks"

## One marks node per SceneTree (its instance id -> TrackMarks), like TankDust's: the dev tools build several trees in one
## process. A node that leaves its tree takes its entry with it ([method _exit_tree]).
static var _nodes: Dictionary = {}

var _multimesh: MultiMesh = null
var _material: ShaderMaterial = null
var _ring: MarkRing = null
## The look the shader's tint is set for (SnowSurface.ATMOSPHERE_…).
var _atmosphere: StringName = SnowSurface.ATMOSPHERE_NONE
## The node's clock, seconds: what a mark's birth is stamped with and what the shader ages it by. Kept under [constant REBASE_S].
var _clock: float = 0.0
## Per slot: the birth the slot's mark was stamped with (on [member _clock]), so a rebase can move it.
var _births: PackedFloat32Array = PackedFloat32Array()
## Marks written so far, and one past the highest slot written (the instances drawn until the ring is full).
var _stamps: int = 0
var _high: int = 0
## Tank instance id -> its Trails. A tank is in here from the first step it is followed to the moment it leaves the tree.
var _tanks: Dictionary = {}


## One tread's follow-up between two steps: where its last mark went, or nothing when it has none to continue from.
class TreadTrail:
	extends RefCounted
	var has_last: bool = false
	var last: Vector3 = Vector3.ZERO

	## One step: [param on_map] whether this tread stands on the map (grounded, and not on another tank), [param contact]
	## where its ray meets the ground. A tread that is off the map forgets where it was, so it neither stamps on a roof nor
	## draws a line from before it was lifted; the first step on the map only records where it is.
	func step(on_map: bool, contact: Vector3) -> int:
		if not on_map:
			has_last = false
			return TrackMarks.STAMP_NONE
		if not has_last:
			has_last = true
			last = contact
			return TrackMarks.STAMP_NONE
		var plan: int = TrackMarks.plan_stamp(contact, last, TrackMarks.SPACING_M, TrackMarks.MAX_JUMP_M)
		if plan != TrackMarks.STAMP_NONE:
			last = contact
		return plan


## A tank's two tread trails.
class Trails:
	extends RefCounted
	var left: TreadTrail = TreadTrail.new()
	var right: TreadTrail = TreadTrail.new()


## What a tread that is at [param contact] does after its last mark was at [param last] (a Vector3, or null for none yet):
## [constant STAMP] once it has moved [param spacing] metres, [constant RESTART] when it moved more than [param max_jump]
## (the contact jumped: a teleport, a respawn), [constant STAMP_NONE] otherwise. Pure.
static func plan_stamp(contact: Vector3, last: Variant, spacing: float, max_jump: float) -> int:
	if not (last is Vector3):
		return STAMP_NONE
	var moved: float = contact.distance_to(last as Vector3)
	if moved > max_jump:
		return RESTART
	# A tenth of a millimetre of slack: a contact exactly one spacing away must not lose to float rounding.
	if moved >= spacing - 0.0001:
		return STAMP
	return STAMP_NONE


## A mark's alpha at [param age] seconds: a smooth fade-in over [param fade_in], then a smoothstep ease-out (half the peak at
## half the life, zero slope at both ends, so nothing pops) that reaches exactly 0.0 at [param lifetime] and stays there.
## The vertex stage of track_marks.gdshader is this formula.
static func age_alpha(age: float, lifetime: float, fade_in: float, peak: float) -> float:
	if age <= 0.0 or age >= lifetime:
		return 0.0
	var ramp: float = smoothstep(0.0, fade_in, age) if fade_in > 0.0 else 1.0
	var left: float = 1.0 - age / lifetime
	return peak * ramp * left * left * (3.0 - 2.0 * left)


## The marks of [param node]'s battle: the one already made, else (on a snow battle with Particles on) a fresh one added to
## the scene root (deferred, as TankDust adds its ring). Null under --headless, off snow, and when [param node] is not in a
## tree. A node a dev tool installed ([method install_for_tools]) is found first, headless or not.
static func for_node(node: Node) -> TrackMarks:
	if node == null or not node.is_inside_tree():
		return null
	var tree: SceneTree = node.get_tree()
	var key: int = tree.get_instance_id()
	var atmosphere: StringName = SnowSurface.atmosphere_for(node)
	var cached: Variant = _nodes.get(key, null)
	if is_instance_valid(cached):
		var existing: TrackMarks = cached as TrackMarks
		existing._apply_atmosphere(atmosphere)
		return existing
	if atmosphere == SnowSurface.ATMOSPHERE_NONE or DisplayServer.get_name() == "headless":
		return null
	for member: Node in tree.get_nodes_in_group(GROUP):
		var found: TrackMarks = member as TrackMarks
		if found != null and not found.is_queued_for_deletion():
			_nodes[key] = found
			found._apply_atmosphere(atmosphere)
			return found
	var marks: TrackMarks = _build(atmosphere)
	if marks == null:
		return null
	marks.add_to_group(GROUP)
	var host: Node = tree.current_scene if tree.current_scene != null else tree.root
	host.add_child.call_deferred(marks)
	_nodes[key] = marks
	return marks


## Dev tools only: a marks node under [param host] even under --headless (nothing is drawn there, but every stamp is kept),
## registered as [param host]'s battle's. Null when the shader is missing.
static func install_for_tools(host: Node) -> TrackMarks:
	if host == null or not host.is_inside_tree():
		return null
	var atmosphere: StringName = SnowSurface.atmosphere_for(host)
	var marks: TrackMarks = _build(atmosphere if atmosphere != SnowSurface.ATMOSPHERE_NONE else SnowSurface.ATMOSPHERE_SNOW_DAY)
	if marks == null:
		return null
	marks.add_to_group(GROUP)
	host.add_child(marks)
	_nodes[host.get_tree().get_instance_id()] = marks
	return marks


## The battle of [param node] is over: its marks node goes with it. The node hangs under the scene root, which outlives a
## battle (as [WeaponField] does: `battle.gd` clears both when it leaves), so without this its marks would be drawn in the
## lobby and the next battle, and it would keep costing a frame there. A later snow battle builds its own.
static func clear_for_node(node: Node) -> void:
	if node == null or not node.is_inside_tree():
		return
	var tree: SceneTree = node.get_tree()
	var cached: Variant = _nodes.get(tree.get_instance_id(), null)
	if is_instance_valid(cached):
		(cached as TrackMarks).queue_free()
	_nodes.erase(tree.get_instance_id())
	for member: Node in tree.get_nodes_in_group(GROUP):
		if member is TrackMarks and not member.is_queued_for_deletion():
			member.queue_free()


## One tiny mark on a node of its own at [method EffectMaterial.warm_spot], for WeaponWarmup to draw on a frame behind the
## loading overlay and free: the marks shader is compiled and its pipeline built there instead of on a snow battle's first
## metre of driving (a hitch on Vulkan, a stall on the OpenGL launcher). The tint is the battle's look, day when it has none.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var atmosphere: StringName = SnowSurface.atmosphere_for(field)
	var marks: TrackMarks = _build(atmosphere if atmosphere != SnowSurface.ATMOSPHERE_NONE else SnowSurface.ATMOSPHERE_SNOW_DAY, 1)
	if marks == null:
		return nodes
	field.add_effect(marks)
	marks.global_transform = Transform3D(Basis.IDENTITY, EffectMaterial.warm_spot(camera))
	# The size of the warm-up's other effects, flat on the ground plane, half a second old: past its fade-in, so it is drawn.
	marks.write_mark(0, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * EffectMaterial.WARM_SIZE_M), Vector3.ZERO))
	marks.advance_clock(0.5)
	nodes.append(marks)
	return nodes


## One physics step's marks of [param tank] (called from `PlayerTank._advance_tracks`, after the dust): nothing on a map
## that is not snow, with Particles off, or for a tank that is dead or a phantom ([method PlayerTank._dust_allowed]).
static func emit_drive(tank: PlayerTank) -> void:
	if SnowSurface.atmosphere_for(tank) == SnowSurface.ATMOSPHERE_NONE:
		return
	if not GraphicsSettings.soft_particles_enabled() or not tank._dust_allowed():
		return
	var marks: TrackMarks = for_node(tank)
	if marks != null:
		marks._follow(tank)


## How many marks were written so far (dev tools).
func stamp_count() -> int:
	return _stamps


## [param tank]'s marks still on the ring (dev tools).
func live_count_for(tank: PlayerTank) -> int:
	return _ring.live_count(tank.get_instance_id())


func live_count_for_id(id: int) -> int:
	return _ring.live_count(id)


## Whether a tank (its instance id) is followed here (dev tools).
func tracks_tank(id: int) -> bool:
	return _tanks.has(id)


func _process(delta: float) -> void:
	advance_clock(delta)


## The clock [param delta] seconds on, rebased when it passes [constant REBASE_S]: the clock goes back by whole multiples of
## it and every written mark's birth with it (<= [constant GLOBAL_CAP] custom-data writes, twice a minute), so a mark's age,
## the clock minus its birth, is unchanged. A mark that is already dead keeps a birth far enough back to stay dead.
func advance_clock(delta: float) -> void:
	_clock += delta
	if _clock >= REBASE_S:
		var shift: float = floorf(_clock / REBASE_S) * REBASE_S
		_clock -= shift
		var dead_birth: float = -2.0 * SnowSurface.TRACK_LIFETIME
		for slot: int in _high:
			var birth: float = maxf(_births[slot] - shift, dead_birth)
			_births[slot] = birth
			_multimesh.set_instance_custom_data(slot, Color(birth, PEAK_ALPHA, 0.0, 0.0))
	_material.set_shader_parameter(&"now_s", _clock)


## The node's clock, seconds (dev tools).
func clock() -> float:
	return _clock


## How old the mark in [param slot] is, seconds (dev tools).
func age_of_mark(slot: int) -> float:
	return _clock - _births[slot]


## The node's entry of [member _nodes] goes with it: a tree whose marks left builds or finds a new one.
func _exit_tree() -> void:
	for key: Variant in _nodes.keys():
		if _nodes[key] == self:
			_nodes.erase(key)


## The ring of [param pool_size] marks on the marks shader, or null when the shader is missing.
static func _build(atmosphere: StringName, pool_size: int = GLOBAL_CAP) -> TrackMarks:
	var shader: Shader = load(SHADER_PATH) as Shader
	if shader == null:
		return null
	var marks: TrackMarks = TrackMarks.new()
	marks.name = NODE_NAME
	marks.top_level = true
	marks.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	marks._ring = MarkRing.new(pool_size, TANK_CAP)
	marks._births.resize(pool_size)
	marks._births.fill(0.0)
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE
	quad.orientation = PlaneMesh.FACE_Y
	var multimesh: MultiMesh = MultiMesh.new()
	# The format first: a MultiMesh takes no format change once it holds instances.
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = quad
	multimesh.instance_count = pool_size
	multimesh.visible_instance_count = 0
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	material.render_priority = RENDER_PRIORITY
	material.set_shader_parameter(&"lifetime", SnowSurface.TRACK_LIFETIME)
	material.set_shader_parameter(&"fade_in_s", FADE_IN_S)
	material.set_shader_parameter(&"near_m", NEAR_FADE_M)
	material.set_shader_parameter(&"far_m", FAR_FADE_M)
	var instance: MultiMeshInstance3D = MultiMeshInstance3D.new()
	instance.name = "Marks"
	instance.multimesh = multimesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	instance.custom_aabb = TankDust.CULL_BOX
	instance.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	marks.add_child(instance)
	marks._multimesh = multimesh
	marks._material = material
	marks._apply_atmosphere(atmosphere)
	return marks


## The shader's tint for [param atmosphere] (a no-op when it is the one already set, or none).
func _apply_atmosphere(atmosphere: StringName) -> void:
	if atmosphere == _atmosphere or not SnowSurface.MARK_TINTS.has(atmosphere):
		return
	_atmosphere = atmosphere
	var tint: Color = (SnowSurface.MARK_TINTS[atmosphere] as Color).srgb_to_linear()
	_material.set_shader_parameter(&"tint", Vector3(tint.r, tint.g, tint.b))


## Both treads of [param tank] for this step: each stamps when it moved a spacing along the map.
func _follow(tank: PlayerTank) -> void:
	var contacts: PackedVector3Array = tank.get_tread_contacts()
	if contacts.size() < PlayerTank.WHEEL_COUNT:
		return
	var id: int = tank.get_instance_id()
	var trails: Trails = _tanks.get(id, null) as Trails
	if trails == null:
		trails = Trails.new()
		_tanks[id] = trails
		tank.tree_exiting.connect(_forget.bind(id), CONNECT_ONE_SHOT)
	var left: int = PlayerTank.WHEELS_PER_TRACK >> 1
	var right: int = PlayerTank.WHEELS_PER_TRACK + (PlayerTank.WHEELS_PER_TRACK >> 1)
	if trails.left.step(tank.is_tread_on_map(left), contacts[left]) == STAMP:
		_stamp(tank, contacts[left], id)
	if trails.right.step(tank.is_tread_on_map(right), contacts[right]) == STAMP:
		_stamp(tank, contacts[right], id)


## A tank left the tree: its state and its place on the ring are freed. Its marks stay on the screen and fade on their own.
func _forget(id: int) -> void:
	_tanks.erase(id)
	_ring.release_owner(id)


## One mark at [param contact], lying on the hull's own ground plane: its width along the hull's right, its length along
## the hull's forward, lifted [constant LIFT_M] along the hull's up.
func _stamp(tank: PlayerTank, contact: Vector3, id: int) -> void:
	var hull: Basis = tank.global_basis
	write_mark(id, Transform3D(Basis(hull.x * MARK_WIDTH_M, hull.y, hull.z * MARK_LENGTH_M), contact + hull.y * LIFT_M))


## One mark for owner [param id] at [param placement] (the unit quad's transform), born now: the ring's slot for it, its
## transform, and its birth on the clock. The one writer: a tank's stamp, the warm-up and the dev tools all come through here.
func write_mark(id: int, placement: Transform3D) -> int:
	var slot: int = _ring.claim(id)
	_multimesh.set_instance_transform(slot, placement)
	_births[slot] = _clock
	_multimesh.set_instance_custom_data(slot, Color(_clock, PEAK_ALPHA, 0.0, 0.0))
	_stamps += 1
	if slot >= _high:
		_high = slot + 1
		_multimesh.visible_instance_count = _high
	return slot
