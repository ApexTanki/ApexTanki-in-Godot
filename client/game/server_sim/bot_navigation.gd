extends RefCounted
## Collision-derived, layered navigation. No bot movement is applied here.
const STEP: float = 3.0
var graph: AStar3D = AStar3D.new()
var search_points: Array[Vector3] = []
var columns: Dictionary = {}
var components: Dictionary = {}
var searches_by_component: Dictionary = {}
var _segment_query: PhysicsShapeQueryParameters3D
## Each node's floor normal: the hull's clearance is checked along it.
var normals: Dictionary = {}
## The grid's corner (build): a position's column is its offset from it in STEP cells.
var _low: Vector3 = Vector3.ZERO
## A route starts at the nearest node on the tank's own level within this many columns: one at most START_RISE_M above
## its tracks and START_DROP_M below them. ASSUMPTION (AI tuning): a ramp node 3 m on rises less than 1.5 m; a deck over a
## street stands about 3 m above it.
const START_CELLS: int = 4
const START_RISE_M: float = 1.5
const START_DROP_M: float = 2.0
## How many of the nearest such nodes are tried for a clear line before the nearest is taken regardless.
const START_SIGHT_CHECKS: int = 6
## The world the grid was built in (build), for start_node's line checks.
var _world: Node3D = null
## How many start-node searches were made (bot_worker_check: a parked bot does not search every frame).
var start_node_calls: int = 0

## A basis whose up is [param up]: a shape stood on a floor with that normal.
static func along(up: Vector3) -> Basis:
	return Basis(Quaternion(Vector3.UP, up)) if up.dot(Vector3.UP) < .9999 else Basis.IDENTITY

func build(world: Node3D, data: MapData, units: float) -> void:
	var locations: Array[Vector3] = []
	for spawn: Dictionary in data.spawn_points: locations.append(TankiSpace.to_godot_position(spawn.position, units))
	for point: Dictionary in data.control_points: locations.append(TankiSpace.to_godot_position(point.position, units))
	for flag: Vector3 in data.flags.values(): locations.append(TankiSpace.to_godot_position(flag, units))
	if locations.is_empty(): return
	var low: Vector3 = locations[0]
	var high: Vector3 = low
	for at: Vector3 in locations:
		low = low.min(at)
		high = high.max(at)
	low -= Vector3(16, 12, 16)
	high += Vector3(16, 32, 16)
	_low = low
	_world = world
	var shape: CylinderShape3D = CylinderShape3D.new()
	# Hunter is 3.3 m wide. Keep side clearance without treating its full length as its width.
	shape.radius = 1.9
	shape.height = 1.8
	var clearance: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	clearance.shape = shape
	clearance.collision_mask = 1
	var space: PhysicsDirectSpaceState3D = world.get_world_3d().direct_space_state
	var width: int = mini(160, int(ceilf((high.x - low.x) / STEP)) + 1)
	var depth: int = mini(160, int(ceilf((high.z - low.z) / STEP)) + 1)
	for z: int in depth:
		for x: int in width:
			var key: Vector2i = Vector2i(x, z)
			var top: Vector3 = Vector3(low.x + x * STEP, high.y, low.z + z * STEP)
			var bottom: Vector3 = Vector3(top.x, low.y, top.z)
			var ids: Array[int] = []
			for _layer: int in 12:
				var hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(top, bottom, 1))
				if hit.is_empty(): break
				var at: Vector3 = hit.position
				top.y = at.y - 0.35
				if top.y <= bottom.y: break
				if Vector3(hit.normal).y < 0.78: continue
				# The hull stands along the floor, as a tank does on a ramp: an upright cylinder would meet a ramp of more than
				# about 25 degrees with its own rim and leave every ramp - and the platforms they lead to - off the grid.
				var up: Vector3 = Vector3(hit.normal).normalized()
				clearance.transform = Transform3D(along(up), at + up * 1.8)
				if not space.intersect_shape(clearance, 1).is_empty(): continue
				var id: int = graph.get_available_point_id()
				graph.add_point(id, at)
				ids.append(id)
				normals[id] = up
			if not ids.is_empty(): columns[key] = ids
		if z % 4 == 0: await world.get_tree().process_frame
	for key: Vector2i in columns:
		# Diagonals use the same swept hull clearance and floor check, so open areas do not
		# force a heavy tracked vehicle through a staircase of 90-degree grid turns.
		for offset: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i(1, 1), Vector2i(1, -1)]:
			if not columns.has(key + offset): continue
			for a_id: int in columns[key]:
				for b_id: int in columns[key + offset]:
					var a: Vector3 = graph.get_point_position(a_id)
					var b: Vector3 = graph.get_point_position(b_id)
					if absf(a.y - b.y) > 2.2: continue
					var tilt: Vector3 = (Vector3(normals[a_id]) + Vector3(normals[b_id])).normalized()
					clearance.transform = Transform3D(along(tilt), a + tilt * 1.8)
					clearance.motion = b - a
					var cast: PackedFloat32Array = space.cast_motion(clearance)
					if cast[0] < 0.999: continue
					var midpoint: Vector3 = (a + b) * 0.5
					var floor_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(
						midpoint + Vector3.UP * 2, midpoint + Vector3.DOWN * 1, 1))
					if not floor_hit.is_empty(): graph.connect_points(a_id, b_id)
	var component: int = 0
	for seed_id: int in graph.get_point_ids():
		if components.has(seed_id): continue
		var queue: Array[int] = [seed_id]
		components[seed_id] = component
		var cursor: int = 0
		while cursor < queue.size():
			var id: int = queue[cursor]
			cursor += 1
			for other: int in graph.get_point_connections(id):
				if components.has(other): continue
				components[other] = component
				queue.append(other)
		component += 1
	for id: int in graph.get_point_ids():
		if graph.get_point_connections(id).is_empty(): continue
		var at: Vector3 = graph.get_point_position(id)
		var group: int = int(components[id])
		if not searches_by_component.has(group): searches_by_component[group] = []
		var group_points: Array = searches_by_component[group]
		var distant: bool = true
		for point: Vector3 in group_points:
			if at.distance_to(point) < 18: distant = false; break
		if distant and group_points.size() < 96:
			search_points.append(at)
			group_points.append(at)
	print("BOT_WORLD navigation: %d points, %d search locations" % [graph.get_point_count(), search_points.size()])

func route(from: Vector3, to: Vector3, observed_threats: Array[Vector3] = []) -> PackedVector3Array:
	if graph.get_point_count() == 0: return PackedVector3Array()
	var weighted: Array[int] = []
	# A bounded proximity penalty, based only on sightings supplied by the carrier's brain.
	# Restore weights after this synchronous query so another bot cannot inherit its knowledge.
	if not observed_threats.is_empty():
		for id: int in graph.get_point_ids():
			var at: Vector3 = graph.get_point_position(id)
			var risk: float = 0
			for threat: Vector3 in observed_threats.slice(0, 4): risk += maxf(0, 1 - at.distance_to(threat) / 22)
			if risk > 0:
				graph.set_point_weight_scale(id, 1 + risk * 2)
				weighted.append(id)
	var raw: PackedVector3Array = graph.get_point_path(start_node(from), graph.get_closest_point(to))
	for id: int in weighted: graph.set_point_weight_scale(id, 1)
	if raw.size() < 3: return raw
	# Merge only collinear, already swept edges. This preserves clearance and height changes
	# while giving a tracked vehicle a stable far waypoint along each straight corridor.
	var smooth: PackedVector3Array = PackedVector3Array([raw[0]])
	for i: int in range(1, raw.size() - 1):
		var before: Vector3 = (raw[i] - raw[i - 1]).normalized()
		var after: Vector3 = (raw[i + 1] - raw[i]).normalized()
		if before.dot(after) < 0.999: smooth.append(raw[i])
	smooth.append(raw[-1])
	return smooth

## The navigation component (a connected part of the grid) the point nearest [param from] belongs to; -1 for none.
func component_of(from: Vector3) -> int:
	return int(components.get(start_node(from), -1))

func reachable_search(from: Vector3) -> Array:
	var nearest: int = start_node(from)
	return searches_by_component.get(components.get(nearest, -1), [])

func clear_segment(world: Node3D, from: Vector3, to: Vector3) -> bool:
	var space: PhysicsDirectSpaceState3D = world.get_world_3d().direct_space_state
	if _segment_query == null:
		# One hull-sized cylinder for every lookahead check (each bot, every frame): built once, not per call.
		var shape: CylinderShape3D = CylinderShape3D.new()
		shape.radius = 1.9
		shape.height = 1.8
		_segment_query = PhysicsShapeQueryParameters3D.new()
		_segment_query.shape = shape
		_segment_query.collision_mask = 1
	_segment_query.transform = Transform3D(Basis.IDENTITY, from + Vector3.UP * 1.8)
	_segment_query.motion = to - from
	if space.cast_motion(_segment_query)[0] < .999: return false
	for fraction: float in [.25, .5, .75, 1.0]:
		var at: Vector3 = from.lerp(to, fraction)
		var ground: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 2, at + Vector3.DOWN * 1.2, 1))
		if ground.is_empty() or Vector3(ground.normal).y < .78: return false
	return true

## The node a tank at [param from] starts its way at: the nearest connected one on its own level within START_CELLS
## columns that it has a clear line to — not over its head (the 3D-nearest node of a tank on the ground under a deck is on
## the deck, which it cannot drive to: live CTF, 2026-10-02) nor far below it; the 3D-nearest node when there is none.
func start_node(from: Vector3) -> int:
	start_node_calls += 1
	var cell: Vector2i = Vector2i(roundi((from.x - _low.x) / STEP), roundi((from.z - _low.z) / STEP))
	var candidates: Array[Vector2] = []
	for dz: int in range(-START_CELLS, START_CELLS + 1):
		for dx: int in range(-START_CELLS, START_CELLS + 1):
			for id: int in columns.get(cell + Vector2i(dx, dz), []):
				var at: Vector3 = graph.get_point_position(id)
				var rise: float = at.y - from.y
				if rise > START_RISE_M or rise < -START_DROP_M or graph.get_point_connections(id).is_empty(): continue
				candidates.append(Vector2(Vector2(at.x - from.x, at.z - from.z).length() + absf(rise), id))
	if candidates.is_empty() or _world == null: return graph.get_closest_point(from)
	candidates.sort()
	var space: PhysicsDirectSpaceState3D = _world.get_world_3d().direct_space_state
	for candidate: Vector2 in candidates.slice(0, START_SIGHT_CHECKS):
		var at: Vector3 = graph.get_point_position(int(candidate.y))
		if space.intersect_ray(PhysicsRayQueryParameters3D.create(from + Vector3.UP, at + Vector3.UP, 1)).is_empty(): return int(candidate.y)
	return int(candidates[0].y)
