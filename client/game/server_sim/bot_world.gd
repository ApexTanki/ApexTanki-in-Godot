extends Node3D
## Private physics worker launched by Arena.Server. AI choices and health authority remain in C#.
const Body: Script = preload("res://server_sim/bot_body.gd")
const Navigation: Script = preload("res://server_sim/bot_navigation.gd")
const WeaponBridge: Script = preload("res://server_sim/bot_weapon_bridge.gd")
const Catalog: Script = preload("res://tools/sample_catalog.gd")
const PoseOutbox: Script = preload("res://server_sim/bot_pose_outbox.gd")
const Shells: Script = preload("res://server_sim/bot_shells.gd")
const Threats: Script = preload("res://server_sim/bot_threats.gd")
const Gold: Script = preload("res://server_sim/bot_gold.gd")
const Stats: Script = preload("res://server_sim/bot_stats.gd")
const Tactical: Script = preload("res://server_sim/bot_tactical_map.gd")
const Selftest: Script = preload("res://server_sim/bot_selftest.gd")
const TANK_SCENE: PackedScene = preload("res://scenes/battle/player_tank.tscn")
## How far below its spawn a tank may fall on a map without a lowerDeathZone: BattleScreen.FALLBACK_KILL_DEPTH
## (scenes/battle/battle.gd), the player's own rule.
const FALLBACK_KILL_DEPTH: float = 100.0
## The player's self-destruct countdown — BattleScreen.SELF_DESTRUCT_DELAY_MS = TankModel.SUICIDE_DELAY (TankModel.as:134).
const SELF_DESTRUCT_DELAY_MS: int = 3000
## ASSUMPTION (no reference value; a bot needs a rule a player applies by eye): a tank whose up axis points less than
## this much upward is on its roof or side, and after FLIPPED_SELF_DESTRUCT_MS there it presses self-destruct.
const FLIPPED_UP_Y: float = 0.3
const FLIPPED_SELF_DESTRUCT_MS: int = 5000
## ASSUMPTION (no reference value): a bot with a goal farther than STUCK_GOAL_M that makes less than STUCK_PROGRESS_M of
## headway in stuck_self_destruct_ms while asked to drive is wedged and presses self-destruct (bot_worker_check shortens it).
const STUCK_GOAL_M: float = 4.0
const STUCK_PROGRESS_M: float = 2.0
var stuck_self_destruct_ms: int = 30000
## A bot gives way only to a tank under way faster than this (m/s). ASSUMPTION (AI tuning): a parked tank is steered round.
const GIVE_WAY_SPEED: float = 1.0
## A bot's navigation component is looked up again once it has moved this far (m). ASSUMPTION: under half a grid STEP.
const COMPONENT_RECHECK_M: float = 1.5
var components_known: Dictionary = {}
var link: StreamPeerTCP = StreamPeerTCP.new()
var incoming: String = ""
var navigation: RefCounted = Navigation.new()
var actors: Dictionary = {}
var bots: Dictionary = {}
var routes: Dictionary = {}
var goals: Dictionary = {}
var route_times: Dictionary = {}
var planned_goals: Dictionary = {}
var senders: Dictionary = {}
var reports: Array[Dictionary] = []
var observations: Array[Dictionary] = []
var world_ready: bool = false
var waiting: bool = false
var send_left: float = 0.0
var sense_left: float = 0.0
var team_mode: bool = false
var last_reply: int = 0
var debug_left: float = 5.0
var diagnostics: bool = false
var intents: Dictionary = {}
var bridges: Dictionary = {}
var sensors: Dictionary = {}
var next_sense: Dictionary = {}
var next_positions: Dictionary = {}
var position_cache: Dictionary = {}
var avoid_points: Dictionary = {}
var replan_requests: Dictionary = {}
var observation_us: int = 0
var observation_max_us: int = 0
var observation_count: int = 0
## Diagnostics: the share of the observation cost that the 5 Hz full sensing (perceive) and its firing positions take.
var perceive_us: int = 0
var perceive_count: int = 0
var positions_us: int = 0
var positions_count: int = 0
var bonuses: Array = []
var active_effects: Dictionary = {}
## Each tank's loadout as the server last listed it (what its model shows a player), by id.
var loadouts: Dictionary = {}
## The loadout each tank was built with, by id: a different one listed while it is off the field rebuilds it (phase 16).
var built_loadouts: Dictionary = {}
var pickup_times: Dictionary = {}
## The navigation component whose search points each bot was last sent (bot id → component).
var search_sent: Dictionary = {}
## The shells in flight and railgun charges the bots see coming (bot plan phase 11).
var threats: RefCounted = Threats.new()
## The gold box's crates as a player's client drops them (bot plan phase 13).
var gold_crates: RefCounted = Gold.new()
## How the bots play (BOT_STATS), sampled only with ARENA_BOT_DIAGNOSTICS=1.
var play_stats: RefCounted = Stats.new()
## The map's chokes, high ground and routes (bot plan phase 14), sent once with the first frame after READY.
var tactical: RefCounted = Tactical.new()
var annotations_sent: bool = false
## The gold box's truce ({centre, radius}) from the server's frame, or null: the weapon bridges spare the zone.
var truce: Variant = null
## The battle's friendly fire from the server's frame: with it off a blast beside a teammate hurts nobody.
var friendly_fire: bool = false
var perception_ms: int = 200
var geometry_ms: int = 1200
var replan_ms: int = 800
var position_keys: Dictionary = {}
var outbox: RefCounted = PoseOutbox.new()
var map_gravity: float = PlayerTank.DEFAULT_GRAVITY
## The map's ground (SnowSurface.physics_profile_for): snow handling for the bots of a winter map, `{}` for the plain drive.
var surface_profile: Dictionary = {}
var lower_death_zone_m: float = -INF
## The loaded map and its scale (load_world).
var map_data: MapData = null
var units_to_meters: float = TankiSpace.DEFAULT_UNITS_TO_METERS
var flipped_since: Dictionary = {}
var stuck_since: Dictionary = {}
var self_destructed: Dictionary = {}
var destruct_at: Dictionary = {}
var contacts_dirty: bool = true
## A permanent battle with nobody inside: the server answers {"pause": true} and the world sleeps (scene tree and physics
## paused, 10 fps) while this node keeps the link alive with a heartbeat; its first normal answer wakes the world.
var paused: bool = false
const PAUSED_HEARTBEAT_MS: int = 250
var heartbeat_at: int = 0

func _ready() -> void:
	# This node runs the link, also while the world sleeps; everything it adds to the world is pausable.
	process_mode = Node.PROCESS_MODE_ALWAYS
	GraphicsSettings.use_tool_defaults()
	diagnostics = OS.get_environment("ARENA_BOT_DIAGNOSTICS") == "1"
	Engine.max_fps = 60
	use_environment_paths()
	var selftest_map: String = OS.get_environment("ARENA_BOT_SELFTEST")
	if not selftest_map.is_empty():
		get_tree().quit(0 if await Selftest.run(self, selftest_map) else 1)
		return
	var port: int = OS.get_environment("ARENA_BOT_PORT").to_int()
	var key: String = OS.get_environment("ARENA_BOT_KEY")
	if port <= 0 or key.length() != 64:
		push_error("BOT_WORLD requires its server launcher")
		get_tree().quit(1)
		return
	link.connect_to_host("127.0.0.1", port)
	var started: int = Time.get_ticks_msec()
	while link.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		link.poll()
		if Time.get_ticks_msec() - started > 5000: get_tree().quit(1); return
		await get_tree().process_frame
	send_line(key)
	var config: Dictionary = {}
	while config.is_empty():
		var line: String = read_line()
		if not line.is_empty(): config = JSON.parse_string(line)
		if Time.get_ticks_msec() - started > 10000: get_tree().quit(1); return
		await get_tree().process_frame
	perception_ms = int(clampf(float(config.get("perceptionSeconds", .2)), .1, .4) * 1000)
	geometry_ms = int(clampf(float(config.get("geometrySeconds", 1.2)), .5, 3) * 1000)
	replan_ms = int(clampf(float(config.get("replanSeconds", .8)), .4, 3) * 1000)
	if not await load_world(str(config.mapFile)): get_tree().quit(1); return
	# Protocol 2 (GodotBotWorkerLauncher.Protocol): a server of another version refuses this worker at once.
	send_line("READY 2")
	last_reply = Time.get_ticks_msec()
	world_ready = true


## Where a packaged worker reads its files (bot plan phase 18): the maps folder (server/maps: one XML file per map)
## from ARENA_BOT_MAPS, the tank models from ARENA_BOT_TANK_GLTF and the tank data from
## ARENA_BOT_TANK_DATA; each unset one is the development tree's.
func use_environment_paths() -> void:
	var models: String = OS.get_environment("ARENA_BOT_TANK_GLTF")
	if not models.is_empty(): TankParts.set_gltf_folder(models)
	var data: String = OS.get_environment("ARENA_BOT_TANK_DATA")
	if not data.is_empty(): TankParts.set_data_folder(data)

static func maps_folder() -> String:
	var folder: String = OS.get_environment("ARENA_BOT_MAPS")
	return folder if not folder.is_empty() else ProjectSettings.globalize_path("res://../../server/maps").simplify_path()

## Loads [param map_file] as a battle does and builds what the bots sense with: the map's collision and rules, the
## navigation grid and the tactical map. False when the map cannot be used.
func load_world(map_file: String) -> bool:
	var loader: MapLoader = MapLoader.new()
	loader.load_on_ready = false
	loader.create_debug_markers = false
	loader.data_folder = maps_folder()
	loader.map_file = map_file
	loader.process_mode = Node.PROCESS_MODE_PAUSABLE
	# The worker senses with the collision only: no props, no prop library (phase 18; map_collision_only_check proves parity).
	loader.collision_only = true
	add_child(loader)
	if await loader.load_map_async() == null: return false
	map_data = loader.map_data
	units_to_meters = loader.units_to_meters
	# The player's own rules for this map (battle.gd): its gravity, and the height a tank falling off it dies at.
	if is_finite(map_data.gravity): map_gravity = map_data.gravity * units_to_meters
	surface_profile = SnowSurface.physics_profile_for(map_data)
	if is_finite(map_data.lower_death_zone): lower_death_zone_m = map_data.lower_death_zone * units_to_meters
	await get_tree().physics_frame
	await get_tree().physics_frame
	await navigation.build(self, map_data, units_to_meters)
	if navigation.graph.get_point_count() < 10: return false
	tactical.build(navigation, map_data, units_to_meters)
	return true

func send_line(line: String) -> void:
	link.put_data((line + "\n").to_utf8_buffer())

func read_line() -> String:
	link.poll()
	if link.get_status() != StreamPeerTCP.STATUS_CONNECTED: return ""
	var available: int = link.get_available_bytes()
	if available > 0:
		var bytes: Array = link.get_data(available)
		if bytes[0] == OK: incoming += PackedByteArray(bytes[1]).get_string_from_utf8()
	if incoming.length() > 2000000: get_tree().quit(1); return ""
	var newline: int = incoming.find("\n")
	if newline < 0: return ""
	var line: String = incoming.substr(0, newline).strip_edges()
	incoming = incoming.substr(newline + 1)
	return line

func _process(_delta: float) -> void:
	if not world_ready: return
	var line: String = read_line()
	if not line.is_empty():
		var frame: Variant = JSON.parse_string(line)
		if frame is Dictionary:
			if bool(frame.get("pause", false)): enter_pause()
			else:
				if paused: leave_pause()
				# The server's tick failed: every bot stands still for this frame and the world stays as it is.
				if bool(frame.get("hold", false)): hold_all()
				else: apply_frame(frame)
		waiting = false
		last_reply = Time.get_ticks_msec()
	if link.get_status() != StreamPeerTCP.STATUS_CONNECTED or Time.get_ticks_msec() - last_reply > 10000:
		get_tree().quit()
	elif Time.get_ticks_msec() - last_reply > 1000:
		for tank: PlayerTank in bots.values():
			tank.set_input_override(0, 0, 0)
			tank.server_aim_yaw = null

func apply_frame(frame: Dictionary) -> void:
	team_mode = str(frame.get("mode", "DM")) != "DM"
	bonuses = frame.get("bonuses", [])
	gold_crates.prune(bonuses)
	truce = frame.get("truce")
	friendly_fire = bool(frame.get("friendlyFire", false))
	active_effects.clear()
	for effect: Dictionary in frame.get("effects", []):
		var player_id: String = str(effect.playerId)
		if not active_effects.has(player_id): active_effects[player_id] = []
		active_effects[player_id].append(effect)
	# The players' hits on bots, ahead of this frame's lives: a frame that kills a bot carries its killing impact, and RSC
	# pushes at contact while the tank is alive (`Tank.as:421-429`; S contract WC-2…WC-4).
	for impact: Dictionary in frame.get("impacts", []):
		var struck: PlayerTank = bots.get(str(impact.playerId))
		if struck == null or not struck.is_alive(): continue
		var local_point: Variant = impact.get("localPoint")
		var at_centre: Variant = impact.get("atCentre")
		struck.apply_server_knockback(float(impact.get("impulse", 0)), vec(impact.direction), vec(impact.point),
			vec(local_point) if local_point is Dictionary else Vector3.ZERO, local_point is Dictionary, at_centre is bool and at_centre)
	var wanted: Dictionary = {}
	for actor: Dictionary in frame.get("actors", []):
		var id: String = str(actor.id)
		wanted[id] = true
		# A tank the server re-equipped while it was off the field is built again with its new loadout (bot plan phase 16); a
		# bot keeps its pose sender, so its sequence numbers go on. Off the field, not merely dead: a corpse still streaming its
		# wreck is rebuilt once the wreck is gone.
		if actors.has(id) and actors[id].is_off_field() and actor.get("loadout") is Dictionary and not same_loadout(built_loadouts.get(id, {}), actor.loadout):
			var sender: Variant = senders.get(id)
			remove_actor(id)
			create_actor(actor)
			if sender != null: senders[id] = sender
		if actor.get("loadout") is Dictionary: loadouts[id] = actor.loadout
		if not actors.has(id): create_actor(actor)
		var tank: PlayerTank = actors[id]
		# A player who switches team is from then on judged as a member of the new one (ally or enemy, firing lanes).
		if team_mode and str(tank.get_meta(RemoteTank.TEAM_META, "")) != str(actor.team):
			# A replica's set_team keeps its member and its meta together (remote_tank.gd); a bot's body has only the meta.
			if tank is RemoteTank: (tank as RemoteTank).set_team(str(actor.team))
			else: tank.set_meta(RemoteTank.TEAM_META, str(actor.team))
		var life: Dictionary = actor.life
		var incarnation: int = int(life.incarnation)
		var is_bot: bool = bots.has(id)
		var spawn: Variant = actor.get("spawn")
		if spawn is Dictionary and str(life.state) in ["active", "newcome"] \
				and (tank.is_dead() or incarnation != tank.get_respawn_count()):
			if is_bot:
				routes.erase(id)
				goals.erase(id)
				route_times.erase(id)
				planned_goals.erase(id)
				tank.server_aim_yaw = null
				sensors.erase(id)
				position_cache.erase(id)
				next_positions.erase(id)
			tank.apply_server_respawn(Transform3D(Basis(Vector3.UP, float(spawn.yaw)), vec(spawn.position)),
				incarnation, float(life.activationInMs) / 1000.0)
			if is_bot: tank.set_kill_height(kill_height_for(float(spawn.position.y)))
		if str(life.state) in ["dead", "joining"]:
			# A bot's kill (the server's deathAgeMs, WebSocketHub.TickBotsAsync) is the real death a player's client applies to
			# its own tank on battle.killed (battle.gd _on_event_bus_weapon_killed): RSC's death kick (+5 m/s, `Nyf.as:72`;
			# PlayerTank._advance_death_kick, the owner's alone) and a solid wreck streamed until it is off the field. A join, a
			# round restart (no deathAgeMs) and a kill heard of after its wreck would be gone take it off with nothing shown —
			# a corpse too, which a restart takes off at once.
			var killed: bool = is_bot and str(life.state) == "dead" and actor.get("deathAgeMs") != null
			if not tank.is_dead():
				if killed and float(actor.deathAgeMs) < PlayerTank.CORPSE_SECONDS * 1000.0:
					tank.apply_death("", float(life.get("respawnInMs", 0)) / 1000.0)
				else: tank.remove_from_field()
			elif not killed and not tank.is_off_field(): tank.remove_from_field()
		elif str(life.state) == "active": tank.activate()
		tank.set_max_health(float(life.maxHealth))
		tank.set_health(float(life.health))
		tank.apply_temperature(float(life.get("temperature", 0)))
		tank.apply_freeze_slow(float(life.get("slowFactor", 1)))
		if is_bot:
			var nitro_ms: int = 0
			for effect: Dictionary in active_effects.get(id, []):
				if str(effect.effect) == "nitro": nitro_ms = int(effect.remainingMs)
			if nitro_ms > 0: tank.apply_speed_boost(1.5, 1.0, float(nitro_ms) * .001, true) # BattleScreen.SUPPLY_SPEED_FACTOR
			else: tank.clear_speed_boost(true)
		if not is_bot and actor.get("pose") is Dictionary:
			var snapshot: TankSnapshot = NetClient.decode_tank_snapshot(actor.pose)
			if snapshot != null: (tank as RemoteTank).push_snapshot(snapshot)
	# A frame without an actor list says nothing about the actors: they stay. Only a list removes the ones it lacks.
	for id: String in actors.keys() if frame.has("actors") else []:
		if wanted.has(id): continue
		remove_actor(id)
	if contacts_dirty:
		contacts_dirty = false
		var contacts: Array[PlayerTank] = []
		for tank: PlayerTank in actors.values(): contacts.append(tank)
		for tank: PlayerTank in contacts: tank.set_contact_tanks(contacts)
	# The players' shots and charges, as their clients relay them to every member (the server sends them on). A shot marked
	# `dummy` is RSC's fire_dummy, which puts nothing in the air (WC-11): no shell to see coming, as for a bot's own (report).
	var received_ms: int = Time.get_ticks_msec()
	for shot: Dictionary in frame.get("shots", []):
		if bool(shot.get("dummy", false)): continue
		threats.add_shot(str(shot.playerId), WeaponCatalog.stats_for(str(shot.turretId), int(shot.modification)),
			vec(shot.origin), vec(shot.direction), received_ms, get_world_3d().direct_space_state)
	for charge: Dictionary in frame.get("charges", []):
		threats.add_charge(str(charge.playerId), WeaponCatalog.stats_for(str(charge.turretId), int(charge.modification)),
			received_ms)
	# A mine that went off under a bot: the same throw a player's client gives its own tank (docs/MINES_SPEC.md "Mine physics").
	for blast: Dictionary in frame.get("mineBlasts", []):
		var struck: PlayerTank = bots.get(str(blast.playerId))
		if struck != null and struck.is_alive():
			struck.apply_mine_blast(vec(blast.point), Vector3.UP, float(blast.impulse))
	for command: Dictionary in frame.get("commands", []):
		var id: String = str(command.id)
		if not bots.has(id): continue
		var tank: PlayerTank = bots[id]
		if bool(frame.get("finished", false)) or not tank.is_alive() or tank.is_spawn_protected():
			tank.set_input_override(0, 0, 0)
			tank.server_aim_yaw = null
			bridges[id].command = {}
			continue
		tank.set_input_override(float(command.throttle), float(command.steer), float(command.turret))
		tank.server_aim_yaw = command.get("aimYaw")
		tank.server_aim_rate = float(command.get("aimYawRate")) if command.get("aimYawRate") != null else 0.0
		tank.server_aim_at = Time.get_ticks_msec()
		intents[id] = str(command.intent)
		if command.get("goal") is Dictionary: goals[id] = vec(command.goal)
		elif command.has("goal"):
			# The server says there is no goal now: stop following the route to the old one.
			goals.erase(id)
			routes.erase(id)
			planned_goals.erase(id)
		bridges[id].command = command
		avoid_points[id] = command.get("avoid") if command.get("avoid") is Array else []
		if bool(command.get("replan", false)): replan_requests[id] = true

func create_actor(actor: Dictionary) -> void:
	var id: String = str(actor.id)
	var tank: PlayerTank
	if bool(actor.bot):
		tank = TANK_SCENE.instantiate()
		tank.set_script(Body)
		tank.set_meta(&"player_id", id)
		bots[id] = tank
		senders[id] = TankStateSender.new()
	else:
		tank = RemoteTank.create(id, str(actor.team))
		# A player who rides another tank — a bot's body or another player's replica — stands on it in this world too
		# (docs/RSC_PORT_SPEC.md §6.2 R6), so what the bots aim at and drive round is where the players see it.
		(tank as RemoteTank).carrier_lookup = func(carrier_id: String) -> Variant: return actors.get(carrier_id)
	if team_mode: tank.set_meta(RemoteTank.TEAM_META, str(actor.team))
	elif tank.has_meta(RemoteTank.TEAM_META): tank.remove_meta(RemoteTank.TEAM_META)
	tank.controls_enabled = false
	tank.persists_camera_height = false
	tank.authoritative_respawn = true
	tank.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(tank)
	dress_actor(id, tank, actor)
	if bool(actor.bot):
		tank.set_gravity_strength(map_gravity)
		tank.set_surface_profile(surface_profile)
	tank.set_camera_enabled(false)
	tank.remove_from_field()
	actors[id] = tank
	contacts_dirty = true
	if bool(actor.bot):
		tank.kill_height_reached.connect(func() -> void: report(id, "self_destruct", {}))
		attach_bridge(id, tank)

## Builds [param tank] from [param actor]'s loadout: the hull, the turret, their modifications and skins.
func dress_actor(id: String, tank: PlayerTank, actor: Dictionary) -> void:
	var look: Dictionary = actor.get("loadout") if actor.get("loadout") is Dictionary else {}
	var hull: String = str(look.get("hullId", "hunter"))
	var turret: String = str(look.get("turretId", "smoky"))
	var hm: int = int(look.get("hullModification", 0))
	var tm: int = int(look.get("turretModification", 0))
	# The listed skins (§4.4, §7; omitted on the wire when null): a skin changes no number, but the tank is built with the
	# skin's mesh, so its turret mount and muzzles are where every player's client has them (ASSUMPTION A-SK-3). A skin
	# whose package is not in the worker's tanks_gltf is built as the standard part, with one warning.
	var hull_skin: String = str(look.get("hullSkinId")) if look.get("hullSkinId") is String else ""
	var turret_skin: String = str(look.get("turretSkinId")) if look.get("turretSkinId") is String else ""
	tank.setup(hull, turret, {}, GarageFormat.modification_stats(Catalog.item(hull), hm),
		GarageFormat.modification_stats(Catalog.item(turret), tm),
		hm, tm, "", hull_skin, turret_skin)
	built_loadouts[id] = {"hullId": hull, "turretId": turret, "hullModification": hm, "turretModification": tm,
		"turretSkinId": look.get("turretSkinId"), "hullSkinId": look.get("hullSkinId")}

## A bot's weapon bridge (the weapon's events as the battle screen reports them), made for the weapon its tank holds now.
func attach_bridge(id: String, tank: PlayerTank) -> void:
	var bridge: Node = WeaponBridge.new()
	bridge.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(bridge)
	bridge.setup(self, tank, id)
	bridges[id] = bridge
	next_sense[id] = Time.get_ticks_msec() + (bots.size() % 4) * 50

func hold_all() -> void:
	for id: String in bots:
		var tank: PlayerTank = bots[id]
		tank.set_input_override(0, 0, 0)
		tank.server_aim_yaw = null
		if bridges.has(id): bridges[id].command = {}

func enter_pause() -> void:
	if paused: return
	paused = true
	get_tree().paused = true
	Engine.max_fps = 10
	heartbeat_at = 0
	# What the bots did since the last frame is stale by the time anybody wakes the world (a paused server ignores it).
	reports.clear()

func leave_pause() -> void:
	paused = false
	get_tree().paused = false
	Engine.max_fps = 60
	# The world's clocks stopped while it slept: a sleep is no headway lost, so the stuck, flipped and self-destruct
	# countdowns start again from now.
	stuck_since.clear()
	flipped_since.clear()
	destruct_at.clear()
	# Every bot's state goes out with the first frame after waking, whatever its cadence says.
	for id: String in senders: senders[id].request_mandatory()
	next_sense.clear()
	send_left = 0

## While the world sleeps: an empty frame every PAUSED_HEARTBEAT_MS, one at a time, so the server's 10 s silence bound
## never ends a sleeping worker.
func send_heartbeat() -> void:
	var now: int = Time.get_ticks_msec()
	if waiting or now < heartbeat_at: return
	heartbeat_at = now + PAUSED_HEARTBEAT_MS
	send_line(JSON.stringify({"reports": [], "observations": [], "paused": true}))
	waiting = true

## The height a bot spawned at [param spawn_y] dies at when it falls off the map: battle.gd's rule for the player's own
## tank (lowerDeathZone, never above the spawn; else FALLBACK_KILL_DEPTH below it).
func kill_height_for(spawn_y: float) -> float:
	if is_finite(lower_death_zone_m): return minf(lower_death_zone_m, spawn_y)
	return spawn_y - FALLBACK_KILL_DEPTH

## A bot on its roof, or wedged short of its goal, presses the player's self-destruct key: the player's own countdown
## (SELF_DESTRUCT_DELAY_MS), then the command — once per life.
func guard_body(id: String, tank: PlayerTank, now: int) -> void:
	if not tank.is_alive() or tank.is_spawn_protected():
		flipped_since.erase(id)
		stuck_since.erase(id)
		destruct_at.erase(id)
		return
	if destruct_at.has(id):
		if now >= int(destruct_at[id]): self_destruct(id, tank)
		return
	if tank.global_basis.y.y < FLIPPED_UP_Y:
		if not flipped_since.has(id): flipped_since[id] = now
		elif now - int(flipped_since[id]) >= FLIPPED_SELF_DESTRUCT_MS: press_self_destruct(id, now)
	else: flipped_since.erase(id)
	# Stuck: a goal farther than STUCK_GOAL_M and no STUCK_PROGRESS_M of headway for the window, during which the brain
	# asked to drive at least once. A bot its brain holds still on purpose (throttle 0 throughout) is not stuck; a wedged
	# one's throttle flicks between 0 and ±1 (blocked, turning, backing out), so the throttle of one tick proves nothing.
	var goal: Variant = goals.get(id)
	if goal == null or flat_distance(tank.global_position, goal) <= STUCK_GOAL_M:
		stuck_since.erase(id)
		return
	var driving: bool = tank.get_control_state().x != 0
	var anchor: Variant = stuck_since.get(id)
	if anchor == null or tank.global_position.distance_to(anchor[1]) > STUCK_PROGRESS_M:
		stuck_since[id] = [now, tank.global_position, driving]
		return
	if driving: anchor[2] = true
	if now - int(anchor[0]) < stuck_self_destruct_ms: return
	if bool(anchor[2]): press_self_destruct(id, now)
	else: stuck_since[id] = [now, tank.global_position, false]

## Starts the player's self-destruct countdown for this bot (falling through the kill height skips it, as it does for a
## player: battle.gd _on_player_tank_kill_height_reached).
func press_self_destruct(id: String, now: int) -> void:
	destruct_at[id] = now + SELF_DESTRUCT_DELAY_MS

func self_destruct(id: String, tank: PlayerTank) -> void:
	var life: int = tank.get_respawn_count()
	destruct_at.erase(id)
	flipped_since.erase(id)
	stuck_since.erase(id)
	if int(self_destructed.get(id, -1)) == life: return
	self_destructed[id] = life
	report(id, "self_destruct", {})

## The state TankStateSender reads for [param tank] this tick.
static func snapshot_of(tank: PlayerTank) -> TankSnapshot:
	var snapshot: TankSnapshot = TankSnapshot.new()
	snapshot.incarnation = tank.get_respawn_count()
	snapshot.origin = tank.global_position
	snapshot.orientation = tank.global_basis.orthonormalized().get_rotation_quaternion()
	snapshot.linear_velocity = tank.linear_velocity
	snapshot.angular_velocity = tank.angular_velocity
	snapshot.turret_yaw = tank.get_turret_yaw()
	snapshot.turret_rate = tank.get_turret_yaw_rate()
	var control: Vector2i = tank.get_control_state()
	snapshot.throttle = control.x
	snapshot.steer = control.y
	# A bot that rides another tank says so, as a player's client does (docs/RSC_PORT_SPEC.md §6.2 R6): the players then
	# draw it on its carrier.
	tank.write_carrier_state(snapshot)
	return snapshot

## The bot's next pose goes out at once, ahead of the report that asked for it — RSC's `Vegepos.figahe` →
## `TankModel.lysi(true)`, an immediate fullMove before a report the server judges against the tank
## (`AS/obfuscation/cawutare/Tane.as:63-67`; N-07). The weapon bridge calls it right before an RSC turret's shot, hit,
## charge or release report; the frame then carries the pose ahead of the report ([method _physics_process]).
func request_pose(id: String) -> void:
	if senders.has(id): senders[id].request_mandatory()

func report(id: String, type: String, payload: Dictionary) -> void:
	if reports.size() < 256: reports.append({"id": id, "type": type, "payload": payload})
	if diagnostics and type == "hit": print("BOT_WORLD hit ", id, " ", JSON.stringify(payload))
	if diagnostics and type == "shot": play_stats.shot(id)
	# A bot's own shells and charges are threats every other bot sees coming (a player's come from the server's relay); RSC's
	# `fire_dummy` puts nothing in the air (WC-11).
	if bots.has(id) and bots[id].get_weapon() != null:
		var stats: WeaponStats = bots[id].get_weapon().stats
		if type == "shot" and not bool(payload.get("dummy", false)):
			threats.add_shot(id, stats, vec(payload.origin), vec(payload.direction), Time.get_ticks_msec(), get_world_3d().direct_space_state)
		elif type == "charge": threats.add_charge(id, stats, Time.get_ticks_msec())

## Whether [param other_id] is an enemy of the bot [param id]: anyone else in a deathmatch, the other team's otherwise.
func is_enemy_of(id: String, other_id: String) -> bool:
	if other_id == id: return false
	if not team_mode: return true
	var me: Node = actors.get(id)
	var them: Node = actors.get(other_id)
	if me == null or them == null: return true
	return str(me.get_meta(RemoteTank.TEAM_META, "")) != str(them.get_meta(RemoteTank.TEAM_META, ""))

func _physics_process(delta: float) -> void:
	if not world_ready: return
	if paused:
		send_heartbeat()
		return
	debug_left -= delta
	if diagnostics and debug_left <= 0:
		debug_left = 5.0
		print("BOT_WORLD cost ", JSON.stringify({"bots": bots.size(), "samples": observation_count,
			"observeMeanUs": float(observation_us) / maxi(1, observation_count), "observeMaxUs": observation_max_us,
			"perceives": perceive_count, "perceiveMeanUs": float(perceive_us) / maxi(1, perceive_count),
			"positions": positions_count, "positionsMeanUs": float(positions_us) / maxi(1, positions_count)}))
		perceive_us = 0
		perceive_count = 0
		positions_us = 0
		positions_count = 0
		observation_us = 0
		observation_max_us = 0
		observation_count = 0
		for view: Dictionary in observations:
			print("BOT_WORLD status ", JSON.stringify({"id": view.id, "at": view.position, "active": view.active,
				"path": view.hasPath, "visible": view.visible, "canFire": view.canFire, "angle": view.pathAngle,
				"blocked": view.blocked, "intent": intents.get(view.id, "Spawning"), "goal": str(goals.get(view.id)),
				"decision": bridges[view.id].command if bridges.has(view.id) else {}}))
	# Every physics tick, sending or not (TankStateSender's contract): each bot's newest committed pose waits in the outbox
	# for the next frame, so a frame carries it whatever tick the frame falls on. A corpse goes on streaming until it is off
	# the field, as a player's client streams its own wreck and the hop in it (battle.gd _poll_tank_state).
	var tick: int = Engine.get_physics_frames()
	var now_ms: int = Time.get_ticks_msec()
	for id: String in bots:
		var tank: PlayerTank = bots[id]
		if tank.is_off_field():
			senders[id].observe_tick(tick, now_ms)
			continue
		outbox.offer(id, senders[id].poll(tick, now_ms, snapshot_of(tank)))
		if not tank.is_dead(): guard_body(id, tank, now_ms)
	send_left -= delta
	if waiting or send_left > 0: return
	send_left = maxf(send_left + 0.05, 0.001)
	observations.clear()
	threats.prune(now_ms)
	for id: String in bots:
		var tank: PlayerTank = bots[id]
		var started: int = Time.get_ticks_usec()
		observations.append(observe(id, tank))
		var elapsed: int = Time.get_ticks_usec() - started
		observation_us += elapsed
		observation_max_us = maxi(observation_max_us, elapsed)
		observation_count += 1
		if diagnostics: play_stats.sample(id, observations[-1], bridges[id].command if bridges.has(id) else {},
			bridges.has(id) and bridges[id].held, bridges[id].refusal if bridges.has(id) else "", 0.05, now_ms)
	if diagnostics: play_stats.flush(now_ms)
	# Every bot's pose leads the frame's reports, so the server holds the pose a report is judged against before the
	# report (N-07, [method request_pose]); the other reports follow in the order they were made.
	var frame_reports: Array[Dictionary] = []
	outbox.flush(func(id: String, pose: Dictionary) -> void: frame_reports.append({"id": id, "type": "pose", "payload": pose}))
	frame_reports.append_array(reports)
	var frame: Dictionary = {"reports": frame_reports, "observations": observations}
	if not annotations_sent:
		frame["annotations"] = tactical.wire()
		annotations_sent = true
	send_line(JSON.stringify(frame))
	reports.clear()
	waiting = true

func observe(id: String, tank: PlayerTank) -> Dictionary:
	var now: int = Time.get_ticks_msec()
	var weapon: Weapon = tank.get_weapon()
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if now >= int(next_sense.get(id, 0)) or not sensors.has(id):
		var sensed_at: int = Time.get_ticks_usec()
		sensors[id] = perceive(id, tank, now)
		perceive_us += Time.get_ticks_usec() - sensed_at
		perceive_count += 1
		next_sense[id] = now + perception_ms
	var result: Dictionary = sensors[id].duplicate()
	var path: PackedVector3Array = routes.get(id, PackedVector3Array())
	var needs_route: bool = path.is_empty() or not planned_goals.has(id) or replan_requests.has(id)
	if goals.has(id) and planned_goals.has(id):
		needs_route = needs_route or goals[id].distance_to(planned_goals[id]) > 4.0
	if not avoid_points.get(id, []).is_empty() and now - int(route_times.get(id, -10000)) > 1600: needs_route = true
	if goals.has(id) and needs_route and now - int(route_times.get(id, -10000)) > replan_ms:
		var risks: Array[Vector3] = []
		for point: Dictionary in avoid_points.get(id, []): risks.append(vec(point))
		routes[id] = navigation.route(tank.global_position, goals[id], risks)
		route_times[id] = now
		planned_goals[id] = goals[id]
		replan_requests.erase(id)
		path = routes[id]
	while path.size() > 1 and flat_distance(tank.global_position, path[0]) < 2.0: path.remove_at(0)
	routes[id] = path
	var forward: Vector3 = -tank.global_basis.z
	forward.y = 0
	forward = forward.normalized()
	var angle: float = 0
	var distance: float = 0
	var turn_ahead: float = 0
	if not path.is_empty():
		var desired: Vector3 = path[0] - tank.global_position
		desired.y = 0
		distance = desired.length()
		angle = forward.signed_angle_to(desired.normalized(), Vector3.UP)
		if path.size() > 1:
			var outgoing: Vector3 = path[1] - path[0]
			outgoing.y = 0
			turn_ahead = desired.normalized().signed_angle_to(outgoing.normalized(), Vector3.UP) * clampf(7.0 / maxf(distance, 1), 0, 1)
			var lookahead: float = clampf(tank.linear_velocity.length() * .4 + 1.5, 1.5, 4)
			if distance < lookahead and absf(turn_ahead) < .7:
				var ahead: Vector3 = path[0].move_toward(path[1], lookahead - distance)
				if navigation.clear_segment(self, tank.global_position, ahead):
					desired = ahead - tank.global_position
					desired.y = 0
					angle = forward.signed_angle_to(desired.normalized(), Vector3.UP)
	var blocked: bool = false
	var rear_clear: bool = true
	for offset: float in [-1.5, 0.0, 1.5]:
		var start: Vector3 = tank.global_position + Vector3.UP * 1.8 + tank.global_basis.x * offset
		var obstacle: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(start, start + forward * 3.3, 3, [tank.get_rid()]))
		if not obstacle.is_empty() and Vector3(obstacle.normal).y < 0.65: blocked = true
		var rear: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(start, start - forward * 4, 3, [tank.get_rid()]))
		if not rear.is_empty() and Vector3(rear.normal).y < 0.65: rear_clear = false
	var rear_floor: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(
		tank.global_position - forward * 4 + Vector3.UP * 2, tank.global_position - forward * 4 + Vector3.DOWN * 3, 1))
	if rear_floor.is_empty(): rear_clear = false
	# Floor 4 m ahead too: the fighting motor drives straight along the tangent to its target, not down an A* route.
	var front_floor: bool = not space.intersect_ray(PhysicsRayQueryParameters3D.create(
		tank.global_position + forward * 4 + Vector3.UP * 2, tank.global_position + forward * 4 + Vector3.DOWN * 3, 1)).is_empty()
	var avoidance: float = 0
	var give_way: bool = false
	# Local contact avoidance is based on visible nearby tanks, including human teammates.
	for contact: Dictionary in result.get("nearby", []):
		var relative: Vector3 = vec(contact.position) - tank.global_position
		var ahead: float = relative.dot(forward)
		var side: float = relative.dot(tank.global_basis.x)
		if ahead > 0 and ahead < 9 and absf(side) < 4.2:
			avoidance += (1 if side >= 0 else -1) * (1 - absf(side) / 4.2) * .65
			if ahead < 5.5 and absf(side) < 3.5:
				# Only to a tank under way (a parked one is steered round): live CTF, a carrier waited for ever behind a parked escort.
				give_way = give_way or bool(contact.get("moving", false)) and (not str(contact.id).begins_with("bot:") or id > str(contact.id))
	var data: Dictionary = weapon_data(weapon)
	var effects: Array[String] = []
	for effect: Dictionary in active_effects.get(id, []): effects.append(str(effect.effect))
	for pickup: Dictionary in result.get("pickups", []):
		if str(pickup.kind) == "gold": continue
		if flat_distance(tank.global_position, vec(pickup.position)) < 3.5 and now >= int(pickup_times.get(id, 0)):
			report(id, "pickup", {"bonusId": pickup.id})
			pickup_times[id] = now + 1000
	# The gold box is taken only by touching its crate, wherever it is in its fall (bot_gold.gd).
	for bonus: Dictionary in bonuses:
		if str(bonus.kind) != "gold" or now < int(pickup_times.get(id, 0)): continue
		var crate: Variant = gold_crates.centre(space, bonus)
		if crate is Vector3 and gold_crates.touches(space, tank, crate):
			report(id, "pickup", {"bonusId": bonus.bonusId})
			pickup_times[id] = now + 1000
	result.merge({"position": wire(tank.global_position), "pathAngle": angle, "waypointDistance": distance,
		"hasPath": not path.is_empty(), "blocked": blocked, "active": tank.is_alive() and not tank.is_spawn_protected(),
		"canFire": tank.is_reload_ready(), "healthRatio": tank.get_health_ratio(), "weapon": data,
		"speed": tank.linear_velocity.length(), "turnAhead": turn_ahead, "avoidance": avoidance,
		"yield": give_way, "rearClear": rear_clear, "frontFloor": front_floor,
		# The way it drives (forward is -basis.z) in the game's yaw atan2(-x, -z), as gunYaw.
		"hullYaw": atan2(tank.global_basis.z.x, tank.global_basis.z.z),
		"incarnation": tank.get_respawn_count(), "muzzle": wire(weapon.barrel_origin()),
		"gunYaw": atan2(-weapon.gun_direction().x, -weapon.gun_direction().z), "effects": effects,
		# The brain leads its aim from where the muzzle will be (its own motion) and carries what the sensors saw at
		# sampleTime forward to now (bot plan phase 9).
		"velocity": wire(tank.linear_velocity), "observedAt": float(now) * .001}, true)
	result.erase("nearby")
	# Shells and charges, every frame (a shell crosses 35 m in half a second): never stale like the 0.2 s sensors.
	result["incoming"] = threats.incoming(tank, func(owner: String) -> bool: return is_enemy_of(id, owner), actors, space, now)
	# A bot's search points (its navigation component's) go out once, and again only when its component changes: the
	# server keeps the last list (bot plan phase 10, review S14).
	var component: int = component_near(id, tank.global_position)
	if int(search_sent.get(id, -2)) != component:
		search_sent[id] = component
		var searches: Array[Dictionary] = []
		for point: Vector3 in navigation.reachable_search(tank.global_position): searches.append(wire(point))
		result["searchPoints"] = searches
	return result

func perceive(id: String, tank: PlayerTank, now: int) -> Dictionary:
	var weapon: Weapon = tank.get_weapon()
	var origin: Vector3 = weapon.barrel_origin()
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var visible: Array[Dictionary] = []
	var allies: Array[Dictionary] = []
	var support: Array[Dictionary] = []
	var nearby: Array[Dictionary] = []
	var stats: WeaponStats = weapon.stats
	for other_id: String in actors:
		var other: PlayerTank = actors[other_id]
		if other == tank or not other.is_alive() or other.is_spawn_protected(): continue
		# What a player's eye can see of a tank (bot plan phase 10): its middle, its top, its front and its back. It is seen
		# when any of them shows past walls; how many show is its exposure.
		# Every sample sits inside the hull's collision boxes: they run from the body's origin up to the hull's height less
		# TRACK_CLEARANCE, over CHAMFER_LENGTH_RATIO of its length (the nose and tail are inclined plates).
		var size: Vector3 = other.get_hull_size()
		var body_height: float = maxf(size.y - PlayerTank.TRACK_CLEARANCE, .2)
		var up: Vector3 = other.global_basis.y
		var middle: Vector3 = other.global_position + up * (body_height * .5)
		if origin.distance_to(middle) > 80: continue
		var along: Vector3 = other.global_basis.z * maxf(size.z * PlayerTank.CHAMFER_LENGTH_RATIO * .5 - .2, 0.0)
		var samples: Array[Vector3] = [middle, other.global_position + up * maxf(body_height - .1, .1), middle - along, middle + along]
		var shown: int = 0
		var at: Vector3 = middle
		for point: Vector3 in samples:
			var ray: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, point, 3, [tank.get_rid()]))
			if ray.get("collider") != other: continue
			if shown == 0: at = point
			shown += 1
		if shown == 0: continue
		var distance: float = origin.distance_to(at)
		if distance < 14: nearby.append({"id": other_id, "position": wire(at), "moving": velocity_of(other).length() > GIVE_WAY_SPEED})
		if team_mode and other.get_meta(&"team") == tank.get_meta(&"team"):
			# A teammate's health bar is on screen for a player, a bot sees it too (never an enemy's).
			allies.append({"id": other_id, "position": wire(at), "health": other.get_health_ratio()})
			if weapon is HealWeapon and other.get_health_ratio() < .85:
				var healing_direction: Vector3 = Vector3(at.x - origin.x, 0, at.z - origin.z).normalized()
				var healing_gun: Vector3 = weapon.gun_direction()
				healing_gun.y = 0
				support.append({"id": other_id, "position": wire(at), "distance": distance, "fireClear": true,
					"aimYaw": atan2(-healing_direction.x, -healing_direction.z), "healUrgency": 1 - other.get_health_ratio(),
					"aimError": healing_gun.normalized().signed_angle_to(healing_direction, Vector3.UP)})
			continue
		var desired: Vector3 = at - origin
		desired.y = 0
		var gun: Vector3 = weapon.gun_direction()
		gun.y = 0
		# What a player sees of an enemy besides where it is: its turret and hull (the models show their modification), its
		# effect icons and where its gun points. Never its health.
		var look: Dictionary = loadouts.get(other_id, {})
		var shows: Array[String] = []
		for effect: Dictionary in active_effects.get(other_id, []): shows.append(str(effect.effect))
		var other_gun: Vector3 = other.get_weapon().gun_direction() if other.get_weapon() != null else -other.global_basis.z
		# A line of fire is what a player judges: would the shot reach this tank first if the turret turned to it — not
		# whether the gun points at it now (owner report 2026-10-02). The sightline above already answers it: its ray from
		# the barrel reached this tank before the map or any other tank; the turret's vertical auto-aim must reach that
		# point too (bot plan phase 17: one weapon fan per enemy was ~85 % of the worker's sensing time).
		var rise: float = atan2(at.y - origin.y, maxf(Vector2(at.x - origin.x, at.z - origin.z).length(), .01))
		var slack: float = atan(1.0 / maxf(distance, 1.0))
		var reachable: bool = rise <= stats.aim_angle_up + slack and rise >= -stats.aim_angle_down - slack
		visible.append({"id": other_id, "position": wire(at), "centre": wire(middle), "distance": distance,
			"aimError": gun.normalized().signed_angle_to(desired.normalized(), Vector3.UP),
			"aimYaw": atan2(-desired.x, -desired.z), "fireClear": weapon is StreamWeapon or weapon is HealWeapon or reachable,
			"turretId": str(look.get("turretId", "")), "turretModification": int(look.get("turretModification", 0)),
			"hullId": str(look.get("hullId", "")), "hullModification": int(look.get("hullModification", 0)),
			"effects": shows, "gunYaw": atan2(-other_gun.x, -other_gun.z), "exposure": float(shown) / samples.size()})
	visible.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.distance) < float(b.distance))
	var position_key: String = str(visible[0].id) if not visible.is_empty() else ""
	if now >= int(next_positions.get(id, 0)) or position_keys.get(id, "") != position_key:
		next_positions[id] = now + geometry_ms
		position_keys[id] = position_key
		var placed_at: int = Time.get_ticks_usec()
		position_cache[id] = firing_positions(tank, visible)
		positions_us += Time.get_ticks_usec() - placed_at
		positions_count += 1
	var positions: Array = position_cache.get(id, []) if not visible.is_empty() else []
	var cover: Variant = null
	var cover_cost: float = INF
	for candidate: Dictionary in positions:
		if float(candidate.exposure) == 0 and float(candidate.travel) < cover_cost:
			cover = candidate.position
			cover_cost = float(candidate.travel)
	var pickups: Array[Dictionary] = []
	for bonus: Dictionary in bonuses:
		# The gold box's drop zone is public (its icon on the ground, the siren): every bot knows the floor it falls to.
		if str(bonus.kind) == "gold":
			var landing: Variant = gold_crates.landing(space, bonus)
			if landing is Vector3: pickups.append({"id": bonus.bonusId, "kind": "gold", "position": wire(landing)})
			continue
		var at: Vector3 = vec(bonus.position)
		var floor_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP, at + Vector3.DOWN * 150, 1))
		if floor_hit.is_empty() or Vector3(floor_hit.normal).y < .7: continue
		var floor_at: Vector3 = floor_hit.position
		# Match the real crate's 1.5 m/s descent, then navigate to the reachable floor beneath it.
		if float(bonus.ageMs) * .001 < maxf(0, (at.y - floor_at.y) / 1.5 - 1): continue
		at = floor_at
		if at.distance_to(tank.global_position) > 35: continue
		if not space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, at + Vector3.UP * 1.5, 1)).is_empty(): continue
		pickups.append({"id": bonus.bonusId, "kind": bonus.kind, "position": wire(at)})
	return {"id": id, "sampleTime": float(now) * .001, "visible": visible, "allies": allies, "nearby": nearby,
		"cover": cover, "positions": positions, "pickups": pickups, "support": support}

func firing_positions(tank: PlayerTank, visible: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if visible.is_empty(): return result
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var from: Vector3 = tank.global_position
	var threat: Vector3 = vec(visible[0].position)
	for index: int in 8:
		var desired: Vector3 = from + Vector3(cos(index * TAU / 8), 0, sin(index * TAU / 8)) * (9 if index % 2 == 0 else 15)
		var candidate: Vector3 = navigation.graph.get_point_position(navigation.graph.get_closest_point(desired))
		if candidate.distance_to(from) > 20: continue
		var path: PackedVector3Array = navigation.route(from, candidate)
		if path.is_empty(): continue
		var travel: float = 0
		for n: int in range(1, path.size()): travel += path[n].distance_to(path[n - 1])
		if travel > 28: continue
		var exposure: int = 0
		for contact: Dictionary in visible.slice(0, 4):
			if space.intersect_ray(PhysicsRayQueryParameters3D.create(vec(contact.position), candidate + Vector3.UP * 1.5, 1)).is_empty(): exposure += 1
		var clear: bool = space.intersect_ray(PhysicsRayQueryParameters3D.create(candidate + Vector3.UP * 1.5, threat, 1)).is_empty()
		result.append({"position": wire(candidate), "travel": travel, "exposure": exposure, "fireClear": clear})
	return result

func weapon_data(weapon: Weapon) -> Dictionary:
	var stats: WeaponStats = weapon.stats
	var family: String = "hitscan"
	var preferred: float = minf(40, stats.full_damage_radius_m)
	var minimum: float = 10
	var reach: float = minf(80, stats.max_range_m)
	var energy: float = 1
	var charging: bool = false
	var charge_seconds: float = 0
	match stats.family:
		WeaponStats.Family.PROJECTILE:
			family = "projectile"
			preferred = minf(32, stats.full_damage_radius_m)
			if stats.turret_id == "hammer": preferred = 12; minimum = 4
		WeaponStats.Family.SPLASH:
			family = "splash"
			minimum = weapon.splash_radius_m() + 3
			preferred = maxf(minimum + 10, 35)
		WeaponStats.Family.BEAM:
			family = "beam"
			preferred = 50
			if weapon is BeamWeapon:
				charging = weapon.is_charging()
				charge_seconds = float(weapon.charge_left_ms(Time.get_ticks_msec())) * .001 if charging else 0
			elif weapon is ShaftWeapon:
				energy = weapon.get_indicator(Time.get_ticks_msec())
				preferred = 40
		WeaponStats.Family.STREAM:
			family = "stream"
			reach = weapon.reach_m()
			preferred = reach * .7
			minimum = 3
			energy = weapon.get_indicator(Time.get_ticks_msec())
		WeaponStats.Family.SPINUP:
			family = "spinup"
			preferred = 40
			energy = weapon.get_indicator(Time.get_ticks_msec())
		WeaponStats.Family.HEAL:
			family = "heal"
			reach = weapon.get_lock_range_m()
			preferred = reach * .7
			minimum = 2
			energy = weapon.get_indicator(Time.get_ticks_msec())
	if (weapon is ProjectileWeapon or weapon is HammerWeapon) and Shells.reach(stats) > 0:
		reach = minf(reach, Shells.reach(stats))
	# The aim's own numbers (bot plan phase 9): a charged beam's whole charge (RSC railgun chargingTimeMsec, WeaponStats.charge_ms), a stream's
	# cone and the heal lock's half-angle (the weapons' own), a splash gun's blast reach.
	var charge_total: float = float(stats.charge_ms()) * .001 if weapon is BeamWeapon else 0.0
	var cone: float = 0.0
	if weapon is StreamWeapon: cone = weapon.half_cone_angle()
	elif weapon is HealWeapon: cone = HealWeapon.CONE_HALF_ANGLE_RAD
	var splash_radius: float = weapon.splash_radius_m() if weapon is SplashWeapon else 0.0
	return {"id": stats.turret_id, "family": family, "range": reach,
		"preferredRange": maxf(8, preferred),
		"minimumRange": minimum, "projectileSpeed": 0.0 if weapon is HammerWeapon else Shells.speed(stats),
		"chargeSeconds": charge_seconds, "energy": energy, "charging": charging,
		"chargeTotal": charge_total, "coneHalfAngle": cone, "splashRadius": splash_radius}

static func vec(value: Dictionary) -> Vector3:
	return Vector3(float(value.x), float(value.y), float(value.z))

static func wire(value: Vector3) -> Dictionary:
	return {"x": value.x, "y": value.y, "z": value.z}

## Whether two listed loadouts build the same tank: hull and turret, each with its modification, and the two skins
## (docs/GARAGE_2017_2019_SPEC.md §7; the two ids are omitted on the wire when null, so absent == absent). The skins are
## read by the server at every spawn (§6.7.4), so a tank whose skin changed is rebuilt here, off the field.
static func same_loadout(a: Dictionary, b: Dictionary) -> bool:
	return str(a.get("hullId")) == str(b.get("hullId")) and str(a.get("turretId")) == str(b.get("turretId")) and int(a.get("hullModification", 0)) == int(b.get("hullModification", 0)) and int(a.get("turretModification", 0)) == int(b.get("turretModification", 0)) \
\
		and str(a.get("turretSkinId")) == str(b.get("turretSkinId")) and str(a.get("hullSkinId")) == str(b.get("hullSkinId"))

## The navigation component a bot at [param at] is in, searched again only once it has moved COMPONENT_RECHECK_M: the
## start-node search is too dear for every observation of every bot (milestone 4 review: observe cost +40 %).
func component_near(id: String, at: Vector3) -> int:
	var known: Variant = components_known.get(id)
	if known is Array and at.distance_to(known[0]) < COMPONENT_RECHECK_M: return int(known[1])
	var component: int = navigation.component_of(at)
	components_known[id] = [at, component]
	return component

## How fast [param tank] is going: a replica's from its pose stream, a body's own.
static func velocity_of(tank: PlayerTank) -> Vector3:
	return (tank as RemoteTank).get_contact_shadow_velocity() if tank is RemoteTank else tank.linear_velocity

static func flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

## Takes [param id]'s tank and everything kept about it out of the world (it left, or is rebuilt with a new loadout).
func remove_actor(id: String) -> void:
	actors[id].queue_free()
	actors.erase(id)
	bots.erase(id)
	senders.erase(id)
	routes.erase(id)
	goals.erase(id)
	route_times.erase(id)
	planned_goals.erase(id)
	intents.erase(id)
	components_known.erase(id)
	if bridges.has(id): bridges[id].queue_free(); bridges.erase(id)
	sensors.erase(id)
	next_sense.erase(id)
	next_positions.erase(id)
	position_cache.erase(id)
	position_keys.erase(id)
	pickup_times.erase(id)
	avoid_points.erase(id)
	loadouts.erase(id)
	search_sent.erase(id)
	replan_requests.erase(id)
	outbox.forget(id)
	flipped_since.erase(id)
	stuck_since.erase(id)
	self_destructed.erase(id)
	destruct_at.erase(id)
	built_loadouts.erase(id)
	contacts_dirty = true
