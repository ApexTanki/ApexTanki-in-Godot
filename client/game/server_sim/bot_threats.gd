extends RefCounted
## What a bot sees coming at it (bot plan phase 11): the shells in flight and the railgun charges of the battle — the
## bots' own from their weapons, the players' from the server's relay of their battle.shot.fired / battle.charge.started,
## the same events every player's client draws. Each bot gets, per threat: when it arrives (a shell's closest approach,
## a charge's end), how close it passes, and where that point lies on the bot's own forward and right axes — so its
## brain can tell which way to drive out of it. A shell behind a wall is neither seen nor a threat: it meets the wall.
const Shells: Script = preload("res://server_sim/bot_shells.gd")
## ASSUMPTION (a reporting bound, not game content): shells passing within this much of the hull are reported, so a near
## miss that a turn of the hull could make a hit is not hidden from the brain.
const NEAR_MISS_M: float = 3.0

var _shells: Array[Dictionary] = []
var _charges: Dictionary = {}

## A shot of [param owner] with [param stats] left [param origin] along [param direction] at [param now_ms]; only a
## shell turret's (a hit is instant) is followed — for as far as its shell flies, or to the first wall in [param space]
## on its way, where it bursts.
func add_shot(owner: String, stats: WeaponStats, origin: Vector3, direction: Vector3, now_ms: int,
		space: PhysicsDirectSpaceState3D) -> void:
	var speed: float = Shells.speed(stats)
	if speed <= 0.0 or direction.length_squared() < 1e-6: return
	var heading: Vector3 = direction.normalized()
	var reach: float = Shells.reach(stats)
	if reach <= 0.0: reach = minf(stats.max_range_m, 1000.0)
	var wall: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + heading * reach, 1))
	if not wall.is_empty(): reach = origin.distance_to(wall.position)
	_shells.append({"owner": owner, "origin": origin, "direction": heading, "speed": speed,
		"radius": Shells.radius(stats), "reach": reach, "at": now_ms})

## [param owner]'s railgun started charging at [param now_ms] (RSC railgun chargingTimeMsec, ms — WeaponStats.charge_ms).
func add_charge(owner: String, stats: WeaponStats, now_ms: int) -> void:
	var total: int = stats.charge_ms()
	if total > 0: _charges[owner] = {"at": now_ms, "total": total}

## Drops the shells that flew their reach and the charges that ended.
func prune(now_ms: int) -> void:
	_shells = _shells.filter(func(shell: Dictionary) -> bool:
		return float(shell.speed) * float(now_ms - int(shell.at)) * .001 < float(shell.reach))
	for owner: String in _charges.keys():
		if now_ms - int(_charges[owner].at) > int(_charges[owner].total): _charges.erase(owner)

## The threats to [param tank] at [param now_ms]: [param is_enemy] tells whose shells and charges count, [param actors]
## holds the chargers' tanks (their gun is the charge's line, as a player sees it point).
func incoming(tank: PlayerTank, is_enemy: Callable, actors: Dictionary, space: PhysicsDirectSpaceState3D, now_ms: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var size: Vector3 = tank.get_hull_size()
	var centre: Vector3 = tank.global_position + tank.global_basis.y * (maxf(size.y - PlayerTank.TRACK_CLEARANCE, .2) * .5)
	var forward: Vector3 = -tank.global_basis.z
	var right: Vector3 = tank.global_basis.x
	var hull_reach: float = Vector2(size.x, size.z).length() * .5
	for shell: Dictionary in _shells:
		if not is_enemy.call(str(shell.owner)): continue
		var speed: float = float(shell.speed)
		var flown: float = speed * float(now_ms - int(shell.at)) * .001
		if flown >= float(shell.reach): continue
		var at: Vector3 = Vector3(shell.origin) + Vector3(shell.direction) * flown
		var closing: Vector3 = Vector3(shell.direction) * speed - tank.linear_velocity
		var offset: Vector3 = at - centre
		var time: float = clampf(-offset.dot(closing) / maxf(closing.length_squared(), 1e-6), 0.0, (float(shell.reach) - flown) / speed)
		if time <= 0.0: continue
		var closest: Vector3 = offset + closing * time
		if closest.length() > hull_reach + float(shell.radius) + NEAR_MISS_M: continue
		if not space.intersect_ray(PhysicsRayQueryParameters3D.create(at, centre + closest, 1)).is_empty(): continue
		result.append({"from": shell.owner, "kind": "shell", "time": time, "miss": closest.length(),
			"ahead": closest.dot(forward), "side": closest.dot(right)})
	for owner: String in _charges:
		if not is_enemy.call(owner): continue
		var charger: PlayerTank = actors.get(owner) as PlayerTank
		if charger == null or not charger.is_alive() or charger.get_weapon() == null: continue
		var muzzle: Vector3 = charger.get_weapon().barrel_origin()
		# A player aims the turret's yaw; the height is the auto-aim's: the line is judged on the ground plane.
		var gun: Vector3 = charger.get_weapon().gun_direction()
		gun.y = 0.0
		if gun.length_squared() < 1e-6: continue
		gun = gun.normalized()
		var to_bot: Vector3 = centre - muzzle
		to_bot.y = 0.0
		var along: float = to_bot.dot(gun)
		if along <= 0.0: continue
		if not space.intersect_ray(PhysicsRayQueryParameters3D.create(muzzle, centre, 1)).is_empty(): continue
		var line_point: Vector3 = gun * along - to_bot
		var left: int = int(_charges[owner].total) - (now_ms - int(_charges[owner].at))
		result.append({"from": owner, "kind": "charge", "time": maxf(float(left) * .001, 0.0), "miss": line_point.length(),
			"ahead": line_point.dot(forward), "side": line_point.dot(right)})
	return result
