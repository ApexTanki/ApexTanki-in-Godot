class_name MineField
extends Node3D
## Every mine of one battle, drawn and triggered (docs/MINES_SPEC.md; owner request of 2026-09-24: TankiVerse parity,
## SUPPLIES_SPEC §4.4). The port of client-main `BattleMinesModel.as` (alternativa/tanks/models/battlefield/mine) on the
## server-authoritative wire:
##
## - `battle.mine.placed` ([method apply_placed], `putMine` :193-215 → `addMine` :435-456): a ray straight down from the
##   server's anchor (the owner's body centre) onto the map's static collision; no hit → no mine (the reference's own
##   rule); the mine lies on the hit point with its up along the surface normal, in the owner's colour — DM: our own
##   green, anybody else's yellow; a team battle: the OWNER's team, red or blue (`getMineMaterial` :559-572; the colour
##   comes from the owner's roster row, which fixes the reference's late-join defect D1).
## - `battle.mine.armed` ([method apply_armed], `activateMine` :216-236): the flash and the armed sound at 0.3.
## - `battle.mine.exploded` ([method apply_exploded], `explodeMine` :255-281): the main explosion sprite, the explosion
##   sound at 0.5 and the 2 m crater at the mine; the victim's own client (only — the owner-only rule of every push
##   and of the death kick, other clients see it through the pose stream) takes the impact at the mine along its
##   surface normal; the mine goes.
## - `battle.mine.removed` ([method apply_removed], `removeMines` :237-254): an idle explosion and the deactivation sound
##   at 0.1 per mine.
## - the round's finish and restart ([method clear], `finishBattle` → `removeAllMines` :298-301, :457-472): silently.
## - the join snapshot ([method apply_recorded], `initMines`): each mine at its state, an armed one flashing as the
##   reference's deferred mine does when it is materialised (`addUserToField` → `addMine(…, armed)` → `arm()`), with no
##   sound.
##
## The trigger (`tick` :302-344), local tank only: every physics step each armed mine that can go off under it
## ([method ProximityMine.can_explode]) is tested as a 1 m sphere at the mine against the local tank's collision on the
## ACTIVE tank layer — a phantom or a dead tank is not on it, so neither triggers a mine (the original's ACTIVE rule,
## client-to-original ProximityMine.as:169-171; the TankiVerse client's phantom trigger is defect D5, not copied). On a
## contact the pose stream is asked for a mandatory state and the touch goes out after the next pose (the original's
## MANDATORY_UPDATE before `mine_hit`, [method flush_touches]); the server validates it. A touch that is refused or goes
## unanswered is reported again after [constant TOUCH_REARM_MS] while the tank still touches the mine (the reference's
## `hitCommandSent` never resets, defect D11); a refusal `unknown_target` (our own mine, a teammate's) is final.

## ASSUMPTION (the reference never re-sends, its server never refuses): a refused or unanswered touch is sent again after
## this long while the tank still touches the mine — the CTF flag touch's and the gold box take's re-send.
const TOUCH_REARM_MS: int = 1000
## The refusal after which a mine is never reported again (SUPPLIES_SPEC §2.6: own or a teammate's mine).
const CODE_UNKNOWN_TARGET: String = "unknown_target"
## mine.cfg `radius 1` (metres): the trigger sphere (BattleMinesModel.as:124, ProximityMine.as:38, :179-183).
const TRIGGER_RADIUS_METRES: float = 1.0
## ASSUMPTION (the reference ray is 1e10 cm, i.e. unlimited): how far the placement ray looks down from the anchor.
const PLACEMENT_RAY_METRES: float = 1000.0
## The map's collision layer (MapLoader.collision_layer; ObjectiveField.MAP_COLLISION_MASK).
const MAP_COLLISION_MASK: int = 1
## `Sound3D.create(…, volume)` of the three sounds (BattleMinesModel.as:223, :251, :269), the default SoundOptions curve.
const ARMED_SOUND_VOLUME: float = 0.3
const REMOVED_SOUND_VOLUME: float = 0.1
const EXPLOSION_SOUND_VOLUME: float = 0.5
## The main explosion: 300 × 250 px frames × `mine_main_scale` 3 → 900 × 750 cm = 9.0 × 7.5 m, origin (0.5, 0.772),
## 50 cm toward the camera (`addExplosionEffect(…, 0.5, 0.772)` → `AnimatedSpriteEffect.init(w, h, …, 0, 50, fps, false,
## ox, oy)`, BattleMinesModel.as:69, :268, :429-434), soft attenuation 140 cm (AnimatedSpriteEffect.as:43).
const MAIN_EXPLOSION_SIZE: Vector2 = Vector2(9.0, 7.5)
const MAIN_EXPLOSION_ORIGIN: Vector2 = Vector2(0.5, 0.772)
## The idle explosion: 100 × 100 px × `mine_idle_scale` 3 → 3.0 × 3.0 m, origin (0.5, 0.9) (:70, :250).
const IDLE_EXPLOSION_SIZE: Vector2 = Vector2(3.0, 3.0)
const IDLE_EXPLOSION_ORIGIN: Vector2 = Vector2(0.5, 0.9)
const EXPLOSION_OFFSET_TO_CAMERA_METRES: float = 0.5
const EXPLOSION_SOFT_ATTENUATION_METRES: float = 1.40
## The reference sets no blend mode on the explosion sprites (AnimatedSpriteEffect.as:33-43, BattleMinesModel.as:431-432),
## so both take the engine's default, blendMode "normal" — straight alpha, which the decompiled engine settles
## (Camera3D.as:790-796; WEAPONS_SPEC.md A-6, resolved 2026-09-25, and §4.3). The main explosion was drawn additive under
## the old A-6 rule ("ADD for fire"); the fire sheet has real alpha and dark smoke in it, which ADD erased.
const MAIN_EXPLOSION_ADDITIVE: bool = false
const IDLE_EXPLOSION_ADDITIVE: bool = false
## `DECAL_RADIUS 200` cm (BattleMinesModel.as:68), random rotation (the default RotationState, BattleView3D.as:130-146).
const DECAL_RADIUS_METRES: float = 2.0
## A touch test is skipped for a mine farther than this from the local body centre, metres — only a cost bound: the
## largest hull's half diagonal plus the trigger radius is well under it.
const TOUCH_PREFILTER_METRES: float = 8.0

var _local_id: String = ""
var _local_tank: PlayerTank = null
## player id → "red" | "blue" | "" (the roster; BattleScreen._team_of_player).
var _team_lookup: Callable = Callable()
var _team_mode: bool = false
## `func(mine_id: String) -> bool`: sends `battle.mine.touch`.
var _send_touch: Callable = Callable()
## `func() -> bool`: whether the local tank may set off a mine now (placed, alive, active, not leaving, not in the finish
## window) — BattleScreen._can_take_bonus.
var _can_touch: Callable = Callable()
## `func() -> void`: the pose stream sends a state before the touch.
var _request_pose: Callable = Callable()
## mine id → [ProximityMine].
var _mines: Dictionary = {}
## Mine ids that were placed but found no floor (the reference creates none); their later messages are no-ops.
var _unplaced: Dictionary = {}
## Touches waiting for the next pose ([method flush_touches]).
var _pending_touches: PackedStringArray = PackedStringArray()
var _mesh: ArrayMesh = null
var _mesh_loaded: bool = false
var _decal_texture: Texture2D = null
var _decal_loaded: bool = false
var _touch_shape: SphereShape3D = SphereShape3D.new()
var _touch_query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
var _last_update_ms: int = -1
## How many explosions / removals / craters this field has played (tools).
var _stats: Dictionary = {"exploded": 0, "removed": 0, "decals": 0, "sounds": 0, "impulses": 0}


func _ready() -> void:
	_sync_processing()


## Mine messages wake an empty field; no frame or physics callbacks are needed between mines.
func _sync_processing() -> void:
	var occupied: bool = not _mines.is_empty()
	set_process(occupied)
	set_physics_process(occupied and is_instance_valid(_local_tank))
	if not occupied:
		_last_update_ms = -1


## Wires the field. [param team_lookup] (`func(player_id: String) -> String`) reads a player's team off the roster,
## [param team_mode] is false in DM; the three callables may be empty (tools).
func setup(local_id: String, local_tank: PlayerTank, team_lookup: Callable, team_mode: bool,
		send_touch: Callable = Callable(), can_touch: Callable = Callable(), request_pose: Callable = Callable()) -> void:
	_local_id = local_id
	_local_tank = local_tank
	_team_lookup = team_lookup
	_team_mode = team_mode
	_send_touch = send_touch
	_can_touch = can_touch
	_request_pose = request_pose
	_touch_shape.radius = TRIGGER_RADIUS_METRES
	_touch_query.shape = _touch_shape
	_touch_query.collision_mask = PlayerTank.ACTIVE_TANK_LAYER
	_touch_query.collide_with_areas = false
	_touch_query.collide_with_bodies = true
	_sync_processing()


# --- The server's messages ------------------------------------------------------------------------------------------


## "battle.mine.placed" (decoded): `{ mineId, ownerId, position: Vector3, armInMs }`. Returns the mine, or null when it
## has no floor under it or is already known.
func apply_placed(payload: Dictionary) -> ProximityMine:
	var mine_id: String = str(payload.get("mineId", ""))
	if mine_id.is_empty() or _mines.has(mine_id) or _unplaced.has(mine_id) or not is_inside_tree():
		return null
	var anchor_value: Variant = payload.get("position", Vector3.ZERO)
	var anchor: Vector3 = anchor_value if anchor_value is Vector3 else Vector3.ZERO
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(anchor,
		anchor + Vector3.DOWN * PLACEMENT_RAY_METRES, MAP_COLLISION_MASK)
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		_unplaced[mine_id] = true
		return null
	var owner_id: String = str(payload.get("ownerId", ""))
	var owner_team: String = _team_of(owner_id) if _team_mode else ""
	var colour: String = _colour_for(owner_id, owner_team)
	var mine: ProximityMine = ProximityMine.new()
	mine.setup(mine_id, owner_id, owner_team, colour, anchor, Vector3(hit["position"]),
		Vector3(hit.get("normal", Vector3.UP)), _mine_mesh(), MineAssets.texture(colour), Time.get_ticks_msec())
	add_child(mine)
	_mines[mine_id] = mine
	_sync_processing()
	if bool(payload.get("armed", false)):
		mine.arm(Time.get_ticks_msec())
	return mine


## "battle.mine.armed": the flash and the armed sound at 0.3 (`activateMine` :216-236).
func apply_armed(mine_id: String) -> void:
	var mine: ProximityMine = get_mine(mine_id)
	if mine == null or mine.armed:
		return
	mine.arm(Time.get_ticks_msec())
	_play(MineAssets.armed_sound(), mine.ground_point, ARMED_SOUND_VOLUME)


## "battle.mine.exploded" (decoded): `{ mineId, ownerId, playerId, position, impulse }`.
func apply_exploded(payload: Dictionary) -> void:
	var mine_id: String = str(payload.get("mineId", ""))
	var mine: ProximityMine = get_mine(mine_id)
	if mine == null:
		_unplaced.erase(mine_id)
		return
	var point: Vector3 = mine.ground_point
	var surface_normal: Vector3 = mine.normal
	var sheet: WeaponAssets.Sheet = MineAssets.main_explosion()
	if sheet != null:
		var _sprite: BillboardSheet = BillboardSheet.play_sprite(self, sheet, point, MAIN_EXPLOSION_SIZE,
			MAIN_EXPLOSION_ORIGIN, EXPLOSION_OFFSET_TO_CAMERA_METRES, MAIN_EXPLOSION_ADDITIVE, EXPLOSION_SOFT_ATTENUATION_METRES)
	_play(MineAssets.explosion_sound(), point, EXPLOSION_SOUND_VOLUME)
	var crater: Texture2D = _crater()
	if crater != null:
		# `addExplosionDecal` (:282-287): projected onto the mine's point from 1 m along its normal.
		var _decal: WeaponDecal = WeaponDecal.drop(self, point, surface_normal, DECAL_RADIUS_METRES, crater, true)
		_stats["decals"] = int(_stats["decals"]) + 1
	_stats["exploded"] = int(_stats["exploded"]) + 1
	# `tankData.tank.addWorldForceScaled(mine.position, mine.normal, BASE_IMPACT_FORCE × impactForce)` (:274-279): the
	# victim's own client only — like the death kick (PlayerTank._advance_death_kick), every other client sees the throw
	# in its poses. The push is the original's exactly (owner request of 2026-10-14: "use original tanki online matching
	# physics of mine explosion"): PlayerTank.apply_mine_blast puts the impulse the server sent (docs/MINES_SPEC.md "Mine
	# physics") through apply_weapon_hit(), the door of every weapon's knockback.
	var victim_id: String = str(payload.get("playerId", ""))
	var impulse: float = float(payload.get("impulse", 0.0))
	if victim_id == _local_id and not _local_id.is_empty() and impulse > 0.0 and _local_tank != null \
			and is_instance_valid(_local_tank):
		_local_tank.apply_mine_blast(point, surface_normal, impulse)
		_stats["impulses"] = int(_stats["impulses"]) + 1
	_remove(mine_id)


## "battle.mine.removed" (decoded): `{ ownerId, mineIds: PackedStringArray, reason }` — an idle explosion and the
## deactivation sound at each (`removeMines` :237-254).
func apply_removed(payload: Dictionary) -> void:
	var ids_value: Variant = payload.get("mineIds", PackedStringArray())
	var ids: PackedStringArray = ids_value if ids_value is PackedStringArray else PackedStringArray()
	if ids_value is Array:
		for value: Variant in ids_value as Array:
			ids.append(str(value))
	for mine_id: String in ids:
		var mine: ProximityMine = get_mine(mine_id)
		_unplaced.erase(mine_id)
		if mine == null:
			continue
		var sheet: WeaponAssets.Sheet = MineAssets.idle_explosion()
		if sheet != null:
			var _sprite: BillboardSheet = BillboardSheet.play_sprite(self, sheet, mine.ground_point, IDLE_EXPLOSION_SIZE,
				IDLE_EXPLOSION_ORIGIN, EXPLOSION_OFFSET_TO_CAMERA_METRES, IDLE_EXPLOSION_ADDITIVE,
				EXPLOSION_SOFT_ATTENUATION_METRES)
		_play(MineAssets.removed_sound(), mine.ground_point, REMOVED_SOUND_VOLUME)
		_stats["removed"] = int(_stats["removed"]) + 1
		_remove(mine_id)


## "battle.mine.refused" to our touch: `unknown_target` is final; any other code leaves the re-send
## ([constant TOUCH_REARM_MS]) to run.
func apply_refused(mine_id: String, code: String) -> void:
	var mine: ProximityMine = get_mine(mine_id)
	if mine == null:
		return
	if code == CODE_UNKNOWN_TARGET:
		mine.touch_blocked = true


## Replays AppState's record (AppState.recorded_mines: the join snapshot and every message since, aged): each mine at its
## state, silently.
func apply_recorded(entries: Array[Dictionary]) -> void:
	for entry: Dictionary in entries:
		var _mine: ProximityMine = apply_placed(entry)


## Every mine gone at once, with no effect and no sound — the round's finish (`finishBattle` → `removeAllMines`) and its
## restart, and a tool resetting the field.
func clear() -> void:
	for mine: Variant in _mines.values():
		if is_instance_valid(mine):
			(mine as Node).queue_free()
	_mines.clear()
	_unplaced.clear()
	_pending_touches = PackedStringArray()
	_sync_processing()


## The local tank is a new tank (a respawn's activation): every touch it reported in its last life is forgotten.
func reset_touches() -> void:
	for mine: Variant in _mines.values():
		if is_instance_valid(mine):
			(mine as ProximityMine).touch_sent = false
	_pending_touches = PackedStringArray()


## Sends the touches queued since the last call — called by the battle screen right after its pose poll, so the server
## has the tank's fresh state before it checks the touch (the original's MANDATORY_UPDATE then `mine_hit`).
func flush_touches() -> void:
	if _pending_touches.is_empty():
		return
	var touches: PackedStringArray = _pending_touches
	_pending_touches = PackedStringArray()
	for mine_id: String in touches:
		if not _mines.has(mine_id):
			continue
		if _send_touch.is_valid():
			var _sent: Variant = _send_touch.call(mine_id)


# --- Tools ------------------------------------------------------------------------------------------------------------


func get_mine(mine_id: String) -> ProximityMine:
	var mine: Variant = _mines.get(mine_id)
	return mine as ProximityMine if is_instance_valid(mine) else null


func mine_ids() -> PackedStringArray:
	return PackedStringArray(_mines.keys())


func mine_count() -> int:
	return _mines.size()


## `{ exploded, removed, decals, sounds, impulses }` played so far.
func get_stats() -> Dictionary:
	return _stats.duplicate()


## The touches waiting for the next pose.
func pending_touches() -> PackedStringArray:
	return _pending_touches


# --- Per frame ------------------------------------------------------------------------------------------------------


func _process(_delta: float) -> void:
	if _mines.is_empty():
		_last_update_ms = -1
		return
	var now_ms: int = Time.get_ticks_msec()
	var delta_ms: int = 0 if _last_update_ms < 0 else now_ms - _last_update_ms
	_last_update_ms = now_ms
	var local_alive: bool = _local_tank != null and is_instance_valid(_local_tank) and _local_tank.is_alive()
	var local_team: String = _team_of(_local_id) if _team_mode else ""
	var centre: Vector3 = _local_body_centre(true) if local_alive else Vector3.ZERO
	var scope: Transform3D = Transform3D()
	var scoped: bool = local_alive and _shaft_scoped()
	if scoped:
		scope = (_local_tank.get_weapon() as ShaftWeapon).aim_camera_pose()
	for mine_id: String in _mines:
		var mine: ProximityMine = _mines[mine_id]
		var enemy: bool = mine.can_explode(_local_id, local_team, _team_mode, local_alive)
		var distance: float = 0.0
		if enemy:
			distance = centre.distance_to(mine.ground_point)
			if scoped:
				var angle: float = _scope_angle_degrees(scope, mine.ground_point)
				if angle <= ProximityMine.SHAFT_SCOPE_ANGLE_DEGREES:
					distance = angle * ProximityMine.SHAFT_METRES_PER_DEGREE
		mine.update(now_ms, delta_ms, local_alive, enemy, distance)


func _physics_process(_delta: float) -> void:
	if _mines.is_empty() or _local_tank == null or not is_instance_valid(_local_tank) or not is_inside_tree():
		return
	if not _local_tank.is_alive() or _local_tank.is_spawn_protected() or _local_tank.is_off_field():
		return
	if _can_touch.is_valid() and not bool(_can_touch.call()):
		return
	var local_team: String = _team_of(_local_id) if _team_mode else ""
	var centre: Vector3 = _local_body_centre(false)
	var now_ms: int = Time.get_ticks_msec()
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	for mine_id: String in _mines:
		var mine: ProximityMine = _mines[mine_id]
		if mine.touch_blocked or not mine.can_explode(_local_id, local_team, _team_mode, true):
			continue
		if centre.distance_squared_to(mine.ground_point) > TOUCH_PREFILTER_METRES * TOUCH_PREFILTER_METRES:
			mine.touch_sent = false
			continue
		_touch_query.transform = Transform3D(Basis.IDENTITY, mine.ground_point)
		var touching: bool = false
		for hit: Dictionary in space.intersect_shape(_touch_query, 8):
			if hit.get("collider") == _local_tank:
				touching = true
				break
		if not touching:
			mine.touch_sent = false
			continue
		if mine.touch_sent and now_ms - mine.touch_ms < TOUCH_REARM_MS:
			continue
		mine.touch_sent = true
		mine.touch_ms = now_ms
		if not _pending_touches.has(mine.mine_id):
			_pending_touches.append(mine.mine_id)
		if _request_pose.is_valid():
			_request_pose.call()


# --- Internals --------------------------------------------------------------------------------------------------------


func _remove(mine_id: String) -> void:
	var mine: ProximityMine = get_mine(mine_id)
	_mines.erase(mine_id)
	_sync_processing()
	var index: int = _pending_touches.find(mine_id)
	if index >= 0:
		_pending_touches.remove_at(index)
	if mine != null:
		mine.queue_free()


## `getMineMaterial` (:559-572): DM — our own green, anybody else's yellow; a team battle — the owner's team's red or blue;
## an owner of no known team yellow (the reference's default).
func _colour_for(owner_id: String, owner_team: String) -> String:
	if not _team_mode:
		return "green" if owner_id == _local_id and not _local_id.is_empty() else "yellow"
	match owner_team:
		"red":
			return "red"
		"blue":
			return "blue"
	return "yellow"


func _team_of(player_id: String) -> String:
	if player_id.is_empty() or not _team_lookup.is_valid():
		return ""
	return str(_team_lookup.call(player_id))


## The local tank's body centre — `tank.state.pos`, the centre of mass half the hull height up (PlayerTank
## `_apply_mass_properties`). [param interpolated] for the rendered frame.
func _local_body_centre(interpolated: bool) -> Vector3:
	var placement: Transform3D = _local_tank.get_global_transform_interpolated() if interpolated else _local_tank.global_transform
	return placement * Vector3(0.0, _local_tank.get_hull_size().y * 0.5, 0.0)


## Whether the local tank is a shaft in its sniper mode (`TARGETING`, ShaftModes; the reference's "controls locked" and
## TARGETING test, ProximityMine.as:192-201).
func _shaft_scoped() -> bool:
	var shaft: ShaftWeapon = _local_tank.get_weapon() as ShaftWeapon
	return shaft != null and shaft.aim_state() == ShaftWeapon.AimState.AIMING


## ASSUMPTION (the reference combines the pitch and yaw offsets of the scope camera, :194-205): the angle between the
## scope camera's forward and the direction to the mine, degrees.
static func _scope_angle_degrees(scope: Transform3D, point: Vector3) -> float:
	var to_mine: Vector3 = point - scope.origin
	if to_mine.length_squared() <= 0.000001:
		return 0.0
	return rad_to_deg((-scope.basis.z).angle_to(to_mine))


func _mine_mesh() -> ArrayMesh:
	if not _mesh_loaded:
		_mesh_loaded = true
		_mesh = MineAssets.load_mesh()
	return _mesh


func _crater() -> Texture2D:
	if not _decal_loaded:
		_decal_loaded = true
		_decal_texture = MineAssets.decal()
	return _decal_texture


func _play(stream: AudioStream, point: Vector3, volume: float) -> void:
	if stream == null:
		return
	var _voice: BattleAudio.Voice = BattleAudio.play(self, stream, point, volume)
	_stats["sounds"] = int(_stats["sounds"]) + 1
