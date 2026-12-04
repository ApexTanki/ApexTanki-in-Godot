extends RefCounted
## The gold box as a player's client shows it (bot plan phase 13): where its crate comes down and when a tank touches it.
## The floor is BonusDropZone's — a ray down from above the region at its centre, then on rings inside its footprint; a
## roof over that point means no parachute, and the crate grows out of the floor there — the fall is BonusBox's (from the
## server's release height at FALL_SPEED until it rests on the floor), and the touch is the crate's own pickup cube against
## the tank layer (BonusBox's Area3D). So a bot takes the box exactly where and when a player's tank in its place would.
## Not modelled (ASSUMPTION, a few decimetres at most): the parachute's swing and the slide of a crate landing on a slope.

## bonusId → {"floor": Vector3, "parachute": bool}, or {} for a region with no floor. The floor never moves.
var _landings: Dictionary = {}
var _cube: BoxShape3D = BoxShape3D.new()
var _query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()

func _init() -> void:
	_cube.size = Vector3.ONE * BonusBox.HALF_SIZE * 2.0
	_query.shape = _cube
	_query.collision_mask = BonusBox.TANK_COLLISION_LAYER

## The floor the crate of [param bonus] (a forwarded gold payload) lands on, or null when its region has none.
func landing(space: PhysicsDirectSpaceState3D, bonus: Dictionary) -> Variant:
	var found: Dictionary = _landing_of(space, bonus)
	return found.get("floor")

## Where the crate's centre is now, or null when its region has no floor or the crate is not yet touchable.
func centre(space: PhysicsDirectSpaceState3D, bonus: Dictionary) -> Variant:
	var found: Dictionary = _landing_of(space, bonus)
	if found.is_empty(): return null
	var floor_at: Vector3 = found.floor
	var age: float = float(bonus.get("ageMs", 0)) * .001
	var resting: float = floor_at.y + BonusBox.HALF_SIZE
	if not found.parachute:
		# It grows out of the floor and opens its trigger at the end of its flash.
		if age < BonusBox.GROUND_SPAWN_SECONDS + BonusBox.SPAWN_FLASH_TIMES[-1]: return null
		return Vector3(floor_at.x, resting, floor_at.z)
	var release: float = maxf(float(bonus.position.y), floor_at.y)
	return Vector3(floor_at.x, maxf(release - BonusBox.FALL_SPEED * age, resting), floor_at.z)

## Whether [param tank]'s hull is inside the pickup cube of a crate centred at [param at].
func touches(space: PhysicsDirectSpaceState3D, tank: PlayerTank, at: Vector3) -> bool:
	_query.transform = Transform3D(Basis.IDENTITY, at)
	for hit: Dictionary in space.intersect_shape(_query, 16):
		if hit.get("collider") == tank: return true
	return false

## Forgets the crates that are no longer in [param bonuses].
func prune(bonuses: Array) -> void:
	var live: Dictionary = {}
	for bonus: Dictionary in bonuses: live[str(bonus.bonusId)] = true
	for id: String in _landings.keys():
		if not live.has(id): _landings.erase(id)

func _landing_of(space: PhysicsDirectSpaceState3D, bonus: Dictionary) -> Dictionary:
	var id: String = str(bonus.bonusId)
	if not _landings.has(id): _landings[id] = _probe(space, bonus)
	return _landings[id]

func _probe(space: PhysicsDirectSpaceState3D, bonus: Dictionary) -> Dictionary:
	var release: Vector3 = _vec(bonus.position)
	var low: Vector3 = _vec(bonus.regionMin)
	var high: Vector3 = _vec(bonus.regionMax)
	var reach: Vector2 = Vector2(absf(high.x - low.x), absf(high.z - low.z)) * .5
	var offsets: Array[Vector3] = [Vector3.ZERO]
	for ring: float in BonusDropZone.GROUND_PROBE_RINGS:
		for spoke: int in BonusDropZone.GROUND_PROBE_SPOKES:
			var angle: float = TAU * float(spoke) / float(BonusDropZone.GROUND_PROBE_SPOKES)
			offsets.append(Vector3(cos(angle) * reach.x * ring, 0.0, sin(angle) * reach.y * ring))
	for offset: Vector3 in offsets:
		var top: Vector3 = Vector3(release.x + offset.x, maxf(low.y, high.y) + 1.0, release.z + offset.z)
		var down: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			top, top + Vector3.DOWN * BonusDropZone.GROUND_PROBE_DEPTH, BonusDropZone.MAP_COLLISION_LAYER)
		down.hit_back_faces = true
		var hit: Dictionary = space.intersect_ray(down)
		if hit.is_empty(): continue
		var middle: Vector3 = Vector3(top.x, (low.y + high.y) * .5, top.z)
		var up: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			middle, middle + Vector3.UP * BonusDropZone.CEILING_PROBE_HEIGHT, BonusDropZone.MAP_COLLISION_LAYER)
		up.hit_back_faces = true
		return {"floor": Vector3(hit.position), "parachute": space.intersect_ray(up).is_empty()}
	return {}

static func _vec(value: Dictionary) -> Vector3:
	return Vector3(float(value.x), float(value.y), float(value.z))
