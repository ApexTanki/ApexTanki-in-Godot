extends Node
## Uses the same weapon events and hit batching as BattleScreen. No damage is invented here.
const Shells: Script = preload("res://server_sim/bot_shells.gd")
var world: Node3D
var tank: PlayerTank
var id: String
var weapon: Weapon
var command: Dictionary = {}
var held: bool = false
var stop_owed: bool = false
var targets: Array[Dictionary] = []
var static_point: Variant = null
var damage: bool = false
var queued: bool = false
var shot_origin: Vector3
var main_id: String = ""
## Why the last fire command was refused (diagnostics: BOT_STATS), "" when it was not.
var refusal: String = ""
# Reused by every shell-corridor sweep in _safe_shot (60 Hz while firing): no shape or query allocated per check.
var _shell_query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
var _shell_shape: SphereShape3D = SphereShape3D.new()
## About a hull's half width: the gun may point this far off the aim point at its distance (BotFireControl.HalfWidthMetres).
const HALF_WIDTH_M: float = 1.1
## How long one answer of [method _safe_shot] stands for the same command, ms: three physics steps. The check runs the
## weapon's whole auto-aim ([method Weapon.auto_aim_hit]: the RSC sector targeting costs 0.8-3 ms a call with a few tanks
## near the gun line), and at 60 Hz for every firing bot that was most of a 16.7 ms step for ten bots in one melee
## (review of 2026-10-03). A player's weapon aims once per shot; a bot now asks at 20 Hz. A new command asks at once.
const SAFE_SHOT_CACHE_MS: int = 50
var _safe_checked_ms: int = -SAFE_SHOT_CACHE_MS
var _safe_command: Dictionary = {}
var _safe_result: bool = false
var _safe_refusal: String = ""

func setup(owner_world: Node3D, body: PlayerTank, player_id: String) -> void:
	world = owner_world
	tank = body
	id = player_id
	weapon = tank.get_weapon()
	weapon.shot_fired.connect(_shot)
	weapon.target_hit.connect(_hit)
	weapon.damage_dealt.connect(_damage)
	weapon.charge_started.connect(func(_muzzle: int) -> void: _report_after_pose("charge", {}))
	weapon.released_by_weapon.connect(_stop)
	if weapon is SpinupWeapon:
		weapon.overheat_changed.connect(func(burning: bool) -> void: _report("heat", {"burning": burning}))

func _report(kind: String, payload: Dictionary) -> void:
	payload["turretId"] = weapon.stats.turret_id
	payload["modification"] = weapon.stats.modification
	world.report(id, kind, payload)

## A report the server judges against the bot's pose — a shot, hit, charge or release of the nine RSC turrets — with the
## bot's next pose asked for right ahead of it (bot_world.gd `request_pose`), as battle.gd's `_send_weapon_report` sends a
## player's behind a fresh pose (N-07; RSC `Vegepos.figahe`, `AS/obfuscation/cawutare/Tane.as:63-67`). Hammer's and
## vulcan's go as before (decision 1).
func _report_after_pose(kind: String, payload: Dictionary) -> void:
	if Weapon.casts_on_weapon_group(weapon.stats): world.request_pose(id)
	_report(kind, payload)

func _physics_process(_delta: float) -> void:
	if not is_instance_valid(tank): queue_free(); return
	var live: bool = tank.is_alive() and not tank.is_spawn_protected() and Time.get_ticks_msec() - world.last_reply < 600
	refusal = "" if live else "not_live"
	var allowed: bool = live and bool(command.get("fire", false)) and _safe_shot_cached()
	# A Vulcan the brain keeps spinning through a short loss of sight holds its trigger — never with a friend in its line.
	if not allowed and live and weapon is SpinupWeapon and bool(command.get("keepSpun", false)):
		var origin: Vector3 = weapon.barrel_origin()
		allowed = not _friend_in_line(world.get_world_3d().direct_space_state, origin,
			origin + weapon.gun_direction() * minf(weapon.stats.max_range_m, 1000), false)
	# Shaft quick taps use its real energy pool. Scope steering requires the camera input path;
	# never fake a scope orientation or bypass its chassis lock to simulate a charged shot.
	if weapon is ShaftWeapon:
		if allowed and tank.is_reload_ready(): tank.fire()
		return
	if allowed and not held: weapon.activate(Time.get_ticks_msec())
	elif not allowed and held:
		weapon.deactivate(Time.get_ticks_msec(), true)
		_stop()
	held = allowed

## The command's aim point turned on round [param origin] as far as the turret has been led since (bot_body.gd aim_lead).
func _led(point: Vector3, origin: Vector3) -> Vector3:
	var lead: float = tank.aim_lead() if tank.has_method(&"aim_lead") else 0.0
	return origin + (point - origin).rotated(Vector3.UP, lead) if lead != 0.0 else point

func _refuse(reason: String) -> bool:
	refusal = reason
	return false

## [method _safe_shot], asked again only for a new command or once its last answer is [constant SAFE_SHOT_CACHE_MS] old.
func _safe_shot_cached() -> bool:
	var now: int = Time.get_ticks_msec()
	if now - _safe_checked_ms < SAFE_SHOT_CACHE_MS and is_same(command, _safe_command):
		refusal = _safe_refusal
		return _safe_result
	_safe_result = _safe_shot()
	_safe_refusal = refusal
	_safe_checked_ms = now
	_safe_command = command
	return _safe_result

func _safe_shot() -> bool:
	var observation: Dictionary = world.sensors.get(id, {})
	if Time.get_ticks_msec() * .001 - float(observation.get("sampleTime", 0)) > .45: return _refuse("stale_sensors")
	var splash_at: Variant = command.get("splashAt")
	if splash_at is Dictionary and weapon is SplashWeapon: return _safe_splash(world.vec(splash_at), observation)
	var target_id: String = str(command.get("target", ""))
	var seen: bool = false
	for contact: Dictionary in observation.get("visible", []):
		if str(contact.id) == target_id: seen = true; break
	if weapon is HealWeapon:
		for contact: Dictionary in observation.get("support", []):
			if str(contact.id) == target_id: seen = true; break
	if not seen or not command.get("aimPoint") is Dictionary: return _refuse("target_unseen")
	var origin: Vector3 = weapon.barrel_origin()
	var aim: Vector3 = _led(world.vec(command.aimPoint), origin)
	var desired: Vector3 = aim - origin
	var gun: Vector3 = weapon.gun_direction()
	var flat_gun: Vector3 = Vector3(gun.x, 0, gun.z).normalized()
	var flat_aim: Vector3 = Vector3(desired.x, 0, desired.z).normalized()
	# A hull's width at the distance — or a cone gun's own cone, as the brain judges it (BotFireControl.Tolerance).
	var tolerance: float = clampf(atan(HALF_WIDTH_M / maxf(2, desired.length())), .012, .5)
	if weapon is StreamWeapon: tolerance = maxf(tolerance, weapon.half_cone_angle())
	elif weapon is HealWeapon: tolerance = maxf(tolerance, HealWeapon.CONE_HALF_ANGLE_RAD)
	if absf(flat_gun.signed_angle_to(flat_aim, Vector3.UP)) > tolerance: return _refuse("gun_off_aim")
	var space: PhysicsDirectSpaceState3D = world.get_world_3d().direct_space_state
	var stats: WeaponStats = weapon.stats
	var hit: WeaponTargetSystem.Hit = _fan(space, origin, gun)
	var speed: float = Shells.speed(stats)
	if speed > 0:
		# The shell meets the map only with its axial ray (weapon_projectile.gd; PlasmaShot.as:130-151 — its ring of radial
		# rays finds tanks alone): the line to the predicted intercept must be clear of the map.
		var wall: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + desired, 1, [tank.get_rid()]))
		if not wall.is_empty() and origin.distance_to(wall.position) < desired.length() * .98: return _refuse("shell_blocked")
		_shell_shape.radius = maxf(.12, Shells.radius(stats))
		_shell_query.shape = _shell_shape
		_shell_query.exclude = weapon.shooter_exclude()
		# The shell is as wide as its radius: the first tank it would touch on the way must not be a friend, even one a
		# thin ray down the line misses.
		if _shell_meets_friend(space, origin, desired): return _refuse("shell_friend")
	elif weapon is StreamWeapon:
		var found: bool = false
		var cone: Array[WeaponConeTargetSystem.Target] = WeaponConeTargetSystem.cone(space, origin, gun,
			weapon.barrel_length(0), weapon.reach_m(), weapon.half_cone_angle(), weapon.hit_collision_mask(),
			weapon.shooter_exclude(), weapon.elevation_axis())
		for contact: WeaponConeTargetSystem.Target in cone:
			if _spared(contact.victim): return _refuse("cone_friend")
			# Any enemy in the cone is worth the burst, not only the chosen one (owner report 2026-10-02).
			found = true
		if not found: return _refuse("cone_no_target")
	elif weapon is HealWeapon:
		var ray: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, aim, weapon.hit_collision_mask(),
			weapon.shooter_exclude()))
		var hit_tank: PlayerTank = PlayerTank.tank_of(ray.get("collider"))
		if hit_tank == null or hit_tank.get_contact_id() != target_id: return _refuse("heal_no_target")
	else:
		# The first tank on the line takes the shot: the chosen target, or another enemy in front of it — never a spared one.
		if hit == null or not hit.victim is PlayerTank or (hit.victim.get_contact_id() != target_id and _spared(hit.victim)):
			return _refuse("hit_not_target")
	# Do not launch through nearby allied hulls. Piercing beams check the full firing line.
	var corridor_direction: Vector3 = hit.direction if hit != null and speed <= 0 else gun
	# The corridor reaches the aim point AND the point the auto-aim actually takes the shot to: with a wide priority base (RSC
	# smoky's 44.35 m, D/shots-data.json:664) the sector targeting may pick a ray that strikes the target's turret a little beyond the aim point,
	# and a spared tank standing there must still be seen (bot_weapon_check "no shot into/out of the truce zone").
	var corridor_reach: float = desired.length()
	if hit != null:
		corridor_reach = maxf(corridor_reach, origin.distance_to(hit.point) + .5)
	var corridor_end: Vector3 = origin + corridor_direction * (minf(stats.max_range_m, 1000) if stats.family == WeaponStats.Family.BEAM else corridor_reach)
	if not weapon is HealWeapon and _friend_in_line(space, origin, corridor_end, stats.family == WeaponStats.Family.BEAM): return _refuse("friend_in_line")
	if weapon is SplashWeapon and hit != null and not _blast_clear(hit.point, observation): return _refuse("blast_unsafe")
	return true

## A splash gun told to blast [param spot], where a target it was fighting was last seen before it hid (the brain's
## SplashAt): the shot must land within the blast's reach of the spot, clear of the bot itself and its friends, with no
## friend in its line — no sight of the target is needed, as for a player firing at a corner.
func _safe_splash(spot: Vector3, observation: Dictionary) -> bool:
	if not command.get("aimPoint") is Dictionary: return _refuse("splash_no_aim")
	var origin: Vector3 = weapon.barrel_origin()
	var desired: Vector3 = _led(world.vec(command.aimPoint), origin) - origin
	var gun: Vector3 = weapon.gun_direction()
	var flat_gun: Vector3 = Vector3(gun.x, 0, gun.z).normalized()
	var flat_aim: Vector3 = Vector3(desired.x, 0, desired.z).normalized()
	if absf(flat_gun.signed_angle_to(flat_aim, Vector3.UP)) > clampf(atan(HALF_WIDTH_M / maxf(2, desired.length())), .012, .5): return _refuse("splash_gun_off_aim")
	var space: PhysicsDirectSpaceState3D = world.get_world_3d().direct_space_state
	var hit: WeaponTargetSystem.Hit = _fan(space, origin, gun)
	if hit == null or hit.point.distance_to(spot) > weapon.splash_radius_m(): return _refuse("splash_misses_spot")
	if hit.victim is PlayerTank and _spared(hit.victim): return _refuse("splash_friend")
	return _blast_clear(hit.point, observation) and not _friend_in_line(space, origin, hit.point, false)

## The bridge's blast margins: farther than the blast plus 1 m from the bot itself and plus 2 m from every friend it sees
## and every tank the truce spares.
func _blast_clear(point: Vector3, observation: Dictionary) -> bool:
	var radius: float = weapon.splash_radius_m()
	if tank.global_position.distance_to(point) < radius + 1: return false
	# A friend beside the blast is hurt only with the battle's friendly fire on (CombatService skips teammates otherwise).
	for ally: Dictionary in observation.get("allies", []) if world.friendly_fire else []:
		if world.vec(ally.position).distance_to(point) < radius + 2: return false
	for contact: Dictionary in observation.get("visible", []):
		var at: Vector3 = world.vec(contact.position)
		if at.distance_to(point) < radius + 2 and _truce_spares(str(contact.id), at): return false
	return true

## The weapon's own auto-aim from its barrel: what its shot would hit now. [method Weapon.auto_aim_hit] runs the RSC
## sector targeting for the RSC guns and the vertical fan for the rest (docs/RSC_PORT_SPEC.md §3.1.4); the barrel
## origin and gun axis it aims from are the [param _origin] and [param _gun] this bridge passes everywhere.
func _fan(_space: PhysicsDirectSpaceState3D, _origin: Vector3, _gun: Vector3) -> WeaponTargetSystem.Hit:
	return weapon.auto_aim_hit(weapon.aim_team() if world.team_mode else "")

## Whether a friend's hull stands on the line [param origin] → [param end] before anything else stops the shot (a
## [param piercing] beam goes through every tank, so any friend on the whole line counts). Cast as the weapon casts
## ([method Weapon.hit_collision_mask], [method Weapon.shooter_exclude]): an RSC turret meets the weapon-hit volumes —
## turret boxes and standing wrecks included — hammer, vulcan and the striker the active chassis.
func _friend_in_line(space: PhysicsDirectSpaceState3D, origin: Vector3, end: Vector3, piercing: bool) -> bool:
	var excluded: Array[RID] = weapon.shooter_exclude()
	for _index: int in 16:
		var ray: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, end, weapon.hit_collision_mask(),
			excluded))
		if ray.is_empty(): return false
		var body: PlayerTank = PlayerTank.tank_of(ray.get("collider"))
		if body == null: return false
		# A standing wreck stops an RSC shot like a tank, but there is nobody left in it to spare.
		if body.is_alive() and _spared(body): return true
		excluded.append_array(body.weapon_ray_exclude())
		if not piercing: return false
	return false

## A tank this bot must not hit: a friend in a team battle, or one the gold box's truce spares ([method _truce_spares]).
func _spared(body: Node3D) -> bool:
	if world.team_mode and body.get_meta(&"team", "") == tank.get_meta(&"team", ""): return true
	return _truce_spares(str(body.get_contact_id()), body.global_position)

## Bot plan phase 13: while the gold box's truce holds (the world's [code]truce[/code], from the server's frame), a tank
## inside its drop zone — or any tank, while this bot stands inside — is spared, unless it hurt this bot since the
## announcement (the command's aggressors).
func _truce_spares(other_id: String, at: Vector3) -> bool:
	var zone: Variant = world.truce
	if not zone is Dictionary: return false
	var centre: Vector3 = world.vec(zone.centre)
	var radius: float = float(zone.radius)
	var mine: Vector3 = tank.global_position
	var inside: bool = Vector2(mine.x - centre.x, mine.z - centre.z).length() <= radius \
		or Vector2(at.x - centre.x, at.z - centre.z).length() <= radius
	return inside and not other_id in Array(command.get("aggressors", []))

## Whether the shell's sphere, swept from [param origin] along [param motion], touches a friend's hull first: the tank
## bodies the weapon's own shells meet ([method Weapon.hit_collision_mask] without the map — the weapon-hit volumes for
## twins and ricochet, the active chassis for hammer).
func _shell_meets_friend(space: PhysicsDirectSpaceState3D, origin: Vector3, motion: Vector3) -> bool:
	_shell_query.collision_mask = weapon.hit_collision_mask() & ~PlayerTank.RAY_COLLISION_MASK
	_shell_query.transform = Transform3D(Basis.IDENTITY, origin)
	_shell_query.motion = motion
	var fractions: PackedFloat32Array = space.cast_motion(_shell_query)
	if fractions[1] >= 1.0: return false
	_shell_query.transform = Transform3D(Basis.IDENTITY, origin + motion * fractions[1])
	_shell_query.motion = Vector3.ZERO
	var rest: Dictionary = space.get_rest_info(_shell_query)
	var body: PlayerTank = PlayerTank.tank_of(instance_from_id(int(rest.collider_id))) if not rest.is_empty() else null
	return body != null and body.is_alive() and _spared(body)

func _shot(origin: Vector3, direction: Vector3, muzzle: int) -> void:
	shot_origin = origin
	stop_owed = _period() != null
	var payload: Dictionary = {"origin": world.wire(origin), "direction": world.wire(direction), "muzzle": muzzle, "clientTimeMs": Time.get_ticks_msec()}
	# Shaft's own word for the shot, as battle.gd sends it (docs/RSC_PORT_SPEC.md §4.9).
	if weapon is ShaftWeapon: payload["aimed"] = (weapon as ShaftWeapon).last_shot_aimed()
	# RSC's `fire_dummy`, as battle.gd sends it (WC-11).
	if weapon.last_shot_dummy(): payload["dummy"] = true
	_report_after_pose("shot", payload)

func _stop() -> void:
	if stop_owed: _report_after_pose("stop", {})
	stop_owed = false

func _open() -> void:
	if queued: return
	queued = true
	targets = []
	static_point = null
	damage = false
	main_id = ""
	_flush.call_deferred()

func _entry(player_id: String) -> Dictionary:
	for entry: Dictionary in targets:
		if str(entry.playerId) == player_id: return entry
	var entry: Dictionary = {"playerId": player_id}
	targets.append(entry)
	return entry

func _hit(point: Vector3, _normal: Vector3, victim: Node3D, distance: float) -> void:
	_open()
	if not victim is PlayerTank: static_point = world.wire(point); return
	var player_id: String = victim.get_contact_id()
	if main_id.is_empty(): main_id = player_id
	var entry: Dictionary = _entry(player_id)
	entry["point"] = world.wire(point)
	entry["distance"] = distance
	# WC-1: the point in the victim's own frame, as battle.gd sends it (RSC `BattleUtils.globalToLocal`).
	if Weapon.reports_local_point(weapon.stats): entry["localPoint"] = world.wire(Weapon.local_point_of(victim as PlayerTank, point))
	# A twins or ricochet shell's own heading at the hit, as battle.gd sends it (docs/RSC_PORT_SPEC.md §4.1.4).
	if weapon is ProjectileWeapon and weapon.stats.is_rsc():
		var heading: Vector3 = (weapon as ProjectileWeapon).last_hit_heading()
		if heading.is_finite() and heading.length_squared() > 0.0: entry["direction"] = world.wire(heading.normalized())
	# A hammer volley's pellets this victim took, as battle.gd sends them (docs/PROTOCOL.md `targets[].pellets`).
	if weapon is HammerWeapon:
		entry["pellets"] = (weapon as HammerWeapon).last_hit_pellets()
		var pellet_heading: Vector3 = (weapon as HammerWeapon).last_hit_heading()
		if pellet_heading.is_finite() and pellet_heading.length_squared() > 0.0: entry["direction"] = world.wire(pellet_heading.normalized())

func _damage(victim: Node3D, _amount: float, point: Vector3) -> void:
	if not victim is PlayerTank: return
	_open()
	damage = true
	var entry: Dictionary = _entry(victim.get_contact_id())
	if not entry.has("point"):
		entry["point"] = world.wire(point)
		# A thunder splash victim reports its centre's distance from the explosion, as battle.gd `_hit_distance` does: the
		# server's 12 m sphere and S(d) read it (docs/RSC_PORT_SPEC.md §4.5).
		entry["distance"] = SplashWeapon.centre_of(victim as PlayerTank).distance_to(point) \
			if weapon is SplashWeapon else shot_origin.distance_to(point)

func _period() -> Variant:
	match weapon.stats.family:
		WeaponStats.Family.STREAM, WeaponStats.Family.HEAL: return 500
		WeaponStats.Family.SPINUP: return 250
	return null

func _flush() -> void:
	queued = false
	if _period() != null and not damage: return
	if targets.is_empty() and static_point == null: return
	if weapon is SplashWeapon and not main_id.is_empty():
		for index: int in targets.size():
			if str(targets[index].playerId) == main_id:
				var entry: Dictionary = targets[index]
				targets.remove_at(index)
				targets.push_front(entry)
				break
	for index: int in targets.size(): targets[index]["pierceIndex"] = index
	var payload: Dictionary = {"targets": targets, "staticPoint": static_point, "tickPeriod": _period()}
	if weapon is ShaftWeapon: payload["aimed"] = (weapon as ShaftWeapon).last_shot_aimed()
	_report_after_pose("hit", payload)
	# Emptied, as battle.gd `_flush_hit_batch` empties its batch.
	targets = []
	static_point = null
	damage = false
	main_id = ""
