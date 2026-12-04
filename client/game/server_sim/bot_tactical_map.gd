extends RefCounted
## The map as a strong player reads it (bot plan phase 14; docs/BOT_TACTICS_RESEARCH.md: mines at chokes, defenders at a
## base's entrances, snipers on high ground): computed once from the navigation grid after READY and sent to the server's
## planners (phase 15) with the first frame. Three kinds of point, at most [constant MAX_POINTS] in all:
##   * choke — a narrow way that much of the map's traffic must pass;
##   * high — ground standing well above its surroundings;
##   * route — the busiest ways between the spawns, the flags and the control points.
## Traffic is the share of shortest routes between those places through a node; width is a column's distance in cells to
## the nearest unwalkable cell. ASSUMPTION (AI tuning, not from the reference): every threshold below.

const MAX_POINTS: int = 128
const MAX_CHOKES: int = 48
const MAX_HIGH: int = 48
const MAX_ROUTES: int = 32
## A choke: at most this many cells from a wall, on at least this share of the routes.
const CHOKE_CLEARANCE: int = 2
const CHOKE_TRAFFIC: float = .12
## High ground: this many metres above the mean ground within HIGH_RADIUS cells.
const HIGH_RISE_M: float = 3.0
const HIGH_RADIUS: int = 8
## A busy route: on at least this share of the routes.
const ROUTE_TRAFFIC: float = .2
## Points of one kind keep this far apart.
const SPACING_M: float = 9.0
## At most this many spawns take part in the traffic (evenly spread over the map's list).
const MAX_SPAWNS: int = 10

## {kind, position: Vector3, score, width (m), rise (m)}, the best of each kind first.
var points: Array[Dictionary] = []

func build(navigation: RefCounted, data: MapData, units: float) -> void:
	points.clear()
	var graph: AStar3D = navigation.graph
	var columns: Dictionary = navigation.columns
	if graph.get_point_count() == 0: return
	var clearance: Dictionary = _clearance(columns)
	var places: Array[Vector3] = _places(data, units)
	var traffic: Dictionary = _traffic(graph, places)
	# High ground counts only where the map's places can drive to it.
	var main: int = navigation.component_of(places[0]) if not places.is_empty() else -1
	var rise: Dictionary = _rise(graph, columns)
	var chokes: Array[Dictionary] = []
	var high: Array[Dictionary] = []
	var routes: Array[Dictionary] = []
	for key: Vector2i in columns:
		var cells: int = int(clearance.get(key, 0))
		for id: int in columns[key]:
			var at: Vector3 = graph.get_point_position(id)
			var share: float = float(traffic.get(id, 0.0))
			var lift: float = float(rise.get(id, 0.0))
			var width: float = float(cells * 2 - 1) * navigation.STEP
			if share >= CHOKE_TRAFFIC and cells <= CHOKE_CLEARANCE:
				chokes.append({"kind": "choke", "position": at, "score": share * float(CHOKE_CLEARANCE + 1 - cells), "width": width, "rise": lift})
			if lift >= HIGH_RISE_M and int(navigation.components.get(id, -2)) == main:
				high.append({"kind": "high", "position": at, "score": lift, "width": width, "rise": lift})
			if share >= ROUTE_TRAFFIC:
				routes.append({"kind": "route", "position": at, "score": share, "width": width, "rise": lift})
	points.append_array(_spread(chokes, MAX_CHOKES))
	points.append_array(_spread(high, MAX_HIGH))
	points.append_array(_spread(routes, MAX_ROUTES))
	if points.size() > MAX_POINTS: points.resize(MAX_POINTS)

## The points as the wire carries them (positions as {x, y, z}).
func wire() -> Array:
	var out: Array = []
	for point: Dictionary in points:
		var at: Vector3 = point.position
		out.append({"kind": point.kind, "position": {"x": at.x, "y": at.y, "z": at.z}, "score": snappedf(point.score, .001),
			"width": point.width, "rise": snappedf(point.rise, .01)})
	return out

## The places the map's traffic runs between: a spread of its spawns, its flags and its control points.
func _places(data: MapData, units: float) -> Array[Vector3]:
	var places: Array[Vector3] = []
	var spawns: Array = data.spawn_points
	var step: int = maxi(1, int(ceil(float(spawns.size()) / MAX_SPAWNS)))
	for index: int in range(0, spawns.size(), step):
		places.append(TankiSpace.to_godot_position(spawns[index].position, units))
	for flag: Vector3 in data.flags.values(): places.append(TankiSpace.to_godot_position(flag, units))
	for point: Dictionary in data.control_points: places.append(TankiSpace.to_godot_position(point.position, units))
	return places

## Each column's distance in cells to the nearest missing column (1 = on the edge), by a breadth-first sweep.
func _clearance(columns: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	var queue: Array[Vector2i] = []
	var around: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
		Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
	for key: Vector2i in columns:
		for offset: Vector2i in around:
			if not columns.has(key + offset):
				result[key] = 1
				queue.append(key)
				break
	var cursor: int = 0
	while cursor < queue.size():
		var key: Vector2i = queue[cursor]
		cursor += 1
		for offset: Vector2i in around:
			var next: Vector2i = key + offset
			if columns.has(next) and not result.has(next):
				result[next] = int(result[key]) + 1
				queue.append(next)
	return result

## Each node's share of the shortest routes between every two places that one connected part of the grid joins.
func _traffic(graph: AStar3D, places: Array[Vector3]) -> Dictionary:
	var counts: Dictionary = {}
	var routes: int = 0
	var ids: Array[int] = []
	for at: Vector3 in places: ids.append(graph.get_closest_point(at))
	for a: int in ids.size():
		for b: int in range(a + 1, ids.size()):
			if ids[a] == ids[b]: continue
			var path: PackedInt64Array = graph.get_id_path(ids[a], ids[b])
			if path.is_empty(): continue
			routes += 1
			for id: int in path: counts[id] = int(counts.get(id, 0)) + 1
	var share: Dictionary = {}
	for id: int in counts: share[id] = float(counts[id]) / maxi(1, routes)
	return share

## Each node's height above the mean of the columns' highest ground within HIGH_RADIUS cells (a summed-area table).
func _rise(graph: AStar3D, columns: Dictionary) -> Dictionary:
	var low: Vector2i = Vector2i(1 << 30, 1 << 30)
	var high: Vector2i = Vector2i(-(1 << 30), -(1 << 30))
	for key: Vector2i in columns:
		low = Vector2i(mini(low.x, key.x), mini(low.y, key.y))
		high = Vector2i(maxi(high.x, key.x), maxi(high.y, key.y))
	var width: int = high.x - low.x + 2
	var depth: int = high.y - low.y + 2
	var sums: PackedFloat64Array = PackedFloat64Array()
	var counts: PackedInt32Array = PackedInt32Array()
	sums.resize(width * depth)
	counts.resize(width * depth)
	for z: int in range(1, depth):
		for x: int in range(1, width):
			var key: Vector2i = Vector2i(low.x + x - 1, low.y + z - 1)
			var top: float = 0.0
			var has: int = 0
			if columns.has(key):
				top = -INF
				for id: int in columns[key]: top = maxf(top, graph.get_point_position(id).y)
				has = 1
			var here: int = z * width + x
			sums[here] = top + sums[here - 1] + sums[here - width] - sums[here - width - 1]
			counts[here] = has + counts[here - 1] + counts[here - width] - counts[here - width - 1]
	var result: Dictionary = {}
	for key: Vector2i in columns:
		var x0: int = clampi(key.x - low.x + 1 - HIGH_RADIUS, 1, width - 1)
		var x1: int = clampi(key.x - low.x + 1 + HIGH_RADIUS, 1, width - 1)
		var z0: int = clampi(key.y - low.y + 1 - HIGH_RADIUS, 1, depth - 1)
		var z1: int = clampi(key.y - low.y + 1 + HIGH_RADIUS, 1, depth - 1)
		var sum: float = sums[z1 * width + x1] - sums[(z0 - 1) * width + x1] - sums[z1 * width + x0 - 1] + sums[(z0 - 1) * width + x0 - 1]
		var count: int = counts[z1 * width + x1] - counts[(z0 - 1) * width + x1] - counts[z1 * width + x0 - 1] + counts[(z0 - 1) * width + x0 - 1]
		if count == 0: continue
		var mean: float = sum / count
		for id: int in columns[key]: result[id] = graph.get_point_position(id).y - mean
	return result

## The best candidates first, each at least SPACING_M from every one kept before it; ties broken by place, so the same
## map always gives the same points.
static func _spread(candidates: Array[Dictionary], limit: int) -> Array[Dictionary]:
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if not is_equal_approx(float(a.score), float(b.score)): return float(a.score) > float(b.score)
		var pa: Vector3 = a.position
		var pb: Vector3 = b.position
		if not is_equal_approx(pa.x, pb.x): return pa.x < pb.x
		if not is_equal_approx(pa.z, pb.z): return pa.z < pb.z
		return pa.y < pb.y)
	var kept: Array[Dictionary] = []
	for candidate: Dictionary in candidates:
		if kept.size() >= limit: break
		var near: bool = false
		for other: Dictionary in kept:
			if (other.position as Vector3).distance_to(candidate.position) < SPACING_M: near = true; break
		if not near: kept.append(candidate)
	return kept
