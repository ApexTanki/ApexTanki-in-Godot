extends RefCounted
## ARENA_BOT_SELFTEST=<map file> (bot plan phase 18): the check the server's installer runs before it turns bots on — can
## this worker, with the folders it was given (ARENA_BOT_MAPS, ARENA_BOT_TANK_GLTF, ARENA_BOT_TANK_DATA), do its job? No
## server: it loads the map as a battle does (collision-only), builds the navigation and tactical map, builds every hull
## and turret at every modification (TankModel.build, what PlayerTank.setup reads its geometry from) and fingerprints
## what the worker uses of them, then drops one bot onto the first spawn point. Prints BOT_SELFTEST {...}.
## client/game/tools/bot_selftest_check.gd proves it.

## The dropped bot must come to rest within this of its spawn point's height (m) in SETTLE_FRAMES physics frames.
const SETTLE_DROP_M: float = 3.0
const SETTLE_FRAMES: int = 90

## True when every part held. [param world] is the worker (server_sim/bot_world.gd).
static func run(world: Node, map_file: String) -> bool:
	var started: int = Time.get_ticks_msec()
	var errors: Array[String] = []
	var result: Dictionary = {"ok": false, "map": map_file, "maps": world.maps_folder(), "tankModels": TankParts.gltf_folder()}
	if not await world.load_world(map_file):
		errors.append("the map does not load from " + world.maps_folder())
	else:
		result["nodes"] = world.navigation.graph.get_point_count()
		result["points"] = world.tactical.points.size()
		var lines: PackedStringArray = []
		var built: int = 0
		for hull: String in TankModel.HULL_IDS:
			# A hull's levels 0..30 draw four models (owner rebalance of 2026-11-05): one level of each band.
			for level: int in [0, 10, 20, 30]:
				var info: Dictionary = build(hull, "smoky", level, 0)
				if not bool(info.get("built")): errors.append("hull %s level %d is not built" % [hull, level]); continue
				built += 1
				lines.append("hull %s level %d size %s mount %s" % [hull, level, snap(info.size), snap(info.mount)])
		for turret: String in TankModel.TURRET_IDS:
			for level: int in TankModel.MAX_MODIFICATION + 1:
				var info: Dictionary = build("hunter", turret, 0, level)
				if not bool(info.get("built")) or Array(info.get("muzzles", [])).is_empty():
					errors.append("turret %s M%d is not built" % [turret, level]); continue
				built += 1
				var muzzles: Array[String] = []
				for muzzle: Vector3 in info.muzzles: muzzles.append(snap(muzzle))
				lines.append("turret %s M%d muzzles %s flag %s" % [turret, level, ",".join(muzzles), snap(info.flag_mount)])
		result["parts"] = built
		result["fingerprint"] = "\n".join(lines).sha256_text()
		var settle: String = await drop_one(world)
		if not settle.is_empty(): errors.append(settle)
	result["errors"] = errors
	result["ok"] = errors.is_empty()
	result["ms"] = Time.get_ticks_msec() - started
	print("BOT_SELFTEST ", JSON.stringify(result))
	return errors.is_empty()

## TankModel.build's answer for one hull and turret, built into roots of its own and freed.
static func build(hull: String, turret: String, hull_level: int, turret_level: int) -> Dictionary:
	var hull_root: Node3D = Node3D.new()
	var turret_root: Node3D = Node3D.new()
	var info: Dictionary = TankModel.build(hull_root, turret_root, hull, turret, {}, hull_level, turret_level)
	hull_root.free()
	turret_root.free()
	return info

## A vector to the tenth of a millimetre: what the fingerprint compares across machines.
static func snap(value: Vector3) -> String:
	return "(%.4f,%.4f,%.4f)" % [value.x, value.y, value.z]

## Drops a bot onto the map's first spawn point and lets it settle: "" when it comes to rest there, else why not.
static func drop_one(world: Node) -> String:
	var data: MapData = world.map_data
	if data.spawn_points.is_empty(): return "the map has no spawn point"
	var spawn: Vector3 = TankiSpace.to_godot_position(data.spawn_points[0].position, world.units_to_meters)
	var id: String = "bot:selftest"
	world.create_actor({"id": id, "bot": true, "team": "",
		"loadout": {"hullId": "hunter", "turretId": "smoky", "hullModification": 0, "turretModification": 0}})
	var tank: PlayerTank = world.bots[id]
	tank.apply_server_respawn(Transform3D(Basis.IDENTITY, spawn + Vector3.UP), 1, 0.0)
	tank.set_kill_height(world.kill_height_for(spawn.y))
	tank.activate()
	for _frame: int in SETTLE_FRAMES: await world.get_tree().physics_frame
	if not tank.is_alive(): return "the dropped bot died"
	if absf(tank.global_position.y - spawn.y) > SETTLE_DROP_M or tank.linear_velocity.length() > .5:
		return "the dropped bot did not come to rest on its spawn point (%s, %.2f m/s)" % [snap(tank.global_position - spawn), tank.linear_velocity.length()]
	return ""
