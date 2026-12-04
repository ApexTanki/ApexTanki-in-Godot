class_name ObjectiveField
extends Node3D
## The CTF flags and the CP points in the world (objectives port, owner request of 2026-09-24: TankiVerse parity, decision
## O2; docs/OBJECTIVE_MODES.md). Everything here is presentation of the server's `battle.objectives` snapshots and events,
## plus the one input the reference gives the client: the local hull touching a flag's trigger box ([signal flag_touched],
## sent as `battle.flag.touch`; the server validates it against the stored pose).
##
## CTF (client-main ctf/CTFModel.as, CTFFlag.as):
## - A flag is a camera-facing sprite of the owner's 128 × 256 flag image assets/ctf/flag_<team>.png (owner request
##   of 2026-09-24), one frame, 4 m tall and 128 × 400 / 256 = 2 m wide, standing on its bottom edge — the original
##   client's own frame (client-to-original commonflag/Flag.as:37-40, createSkin :88-97; CTFFlag.createSkin :161-173
##   draws the same way). At its base it stands 0.5 m above the
##   ground under the base point (a 200 m ray down from 0.5 m above it, then + 0.5 m, :51-66); a dropped flag stands on the
##   ground under where it was dropped (dropAt :117-129); a carried one hangs at the carrier's turret `fmnt` marker, turned
##   with the turret, 0.4 m lower (update :139-160), at half alpha for the local carrier and hidden while the carrier's tank
##   is not on the field (setCarrier :99-110).
## - Each base has its pedestal model 1 cm above the ground (CTFModel.initFlag :559-565, createPedestal :567-581).
## - Contact: every physics step the local hull's collision shapes are tested against the flag's 1 × 4 × 1 m box standing on
##   the flag — the enemy flag when it is not carried and the 5 s lock after our own F drop is over, else our own flag at its
##   base when we carry theirs, and our own flag when it is dropped (tick :414-447, testFlagIntersection :595-615). Only an
##   active tank tests (a phantom or a corpse has no tank collision layer, and NEWCOME / SUICIDE are skipped there too).
## - Sounds are 2D at volume 1 (`soundManager.playSound(sound, 0, 1)`): taken, dropped, returned, captured.
##
## CP (client-main dom/DOMModel.as, Point.as, cp/*, sfx/*):
## - The `dom_pedestal` model at the keypoint, textured pedestalRC / pedestalBC / pedestalNC by the point's owner
##   (initObject, updatePedestal :184-246).
## - The point's 5.12 m billboard 3 m above the keypoint (control_point_sprite.gdshader, ControlPointMarkers.as). Its
##   fill moves every frame: each snapshot's score, speed and step age go into the point's CpProgressPredictor, and
##   _process draws the predictor's value for that frame (KeyPoint.render, client-to-original domination/hud/KeyPoint.as
##   :128-131). The key-point panel and the screen markers read the same value through [method display_progress]
##   (CP visuals, owner request of 2026-09-24). The score itself, the owner, the pedestal and the sounds stay the server's.
## - One capture beam per occupant (DominationBeam), from the snapshot's `occupants`.
## - Sounds are 3D at the point with base volume 1.5 and the default SoundOptions curve (DOMModel.createSoundEffect
##   :172-176): start / stop capturing on any tank's enter / leave, captured / lost by our team or by the enemy.
##
## Assets are read from the configured TankiVerse resource folder through WeaponAssets (`[game] weapons/data_folder`), the
## pattern the objectives already used (decision P6); the point sprite, markers and beams are the client's own embedded
## legacy bitmaps (ClassicSkin). The flag images are the exception: the owner's own art, imported under assets/ctf
## (its README), so a flag never depends on a folder of this machine.

## The local hull touched the trigger box of [param team]'s flag: send `battle.flag.touch`.
signal flag_touched(team: String)

## The whole image is the one frame: `FLAG_FRAME_WIDTH 128`, `FLAG_FRAME_HEIGHT 0x0100` (client-to-original
## commonflag/Flag.as:39-40), the size of the owner's images. ASSUMPTION: client-main's 85 × 176 (CTFModel.as:76-77) was
## the frame of its own 96 × 192 art and is replaced with the original client's, which these images match exactly.
const FLAG_FRAME: Rect2 = Rect2(0, 0, 128, 256)
## `SKIN_HEIGHT 400` cm (Flag.as:37, CTFFlag.as:32); the width follows the frame, 128 × 400 / 256 = 200 cm (Flag.as:90).
const FLAG_HEIGHT: float = 4.0
## The owner's flag images (assets/ctf/README.md), two literal paths so tools/validate_client.ps1 checks both exist.
const FLAG_TEXTURE_RED: String = "res://assets/ctf/flag_red.png"
const FLAG_TEXTURE_BLUE: String = "res://assets/ctf/flag_blue.png"
const FLAG_Z_DISPLACEMENT: float = 0.5
const FLAG_MOUNT_DROP: float = 0.4
const LOCAL_CARRIER_ALPHA: float = 0.5
const GROUND_RAY_LENGTH: float = 200.0
## The trigger box: CollisionBox half extents (50, 50, 200) cm, its bottom at the flag (CTFFlag.as:79-88, :172).
const FLAG_BOX_SIZE: Vector3 = Vector3(1.0, 4.0, 1.0)
## FLAG_LOCK_DURATION (CTFModel.as:109).
const FLAG_LOCK_MS: int = 5000
## ASSUMPTION (the reference never re-sends, because its server never refuses a touch): a touch the server refused — the
## stored pose lagging behind a fast tank — is re-sent after this long while the hull still touches the box, and at once
## after the hull has left it.
const TOUCH_REARM_MS: int = 1000
## ASSUMPTION: a dropped flag's ray starts 1 m above the drop point, about the body centre the reference's
## `tank.state.pos` is (the server's stored pose is the hull's bottom).
const DROP_RAY_LIFT: float = 1.0
const POINT_HEIGHT: float = 3.0
const POINT_SPRITE_SIZE: float = 5.12
const POINT_SOUND_BASE_VOLUME: float = 1.5
const MAP_COLLISION_MASK: int = 1
## resourceserver-main manifests/resourceSound.json and resourceImages.json / resourceModels.json ids → files.
const SOUND_FLAG_TAKE: String = "ctf/flag-slole.mp3"
const SOUND_FLAG_DROP: String = "ctf/flag-lost.mp3"
const SOUND_FLAG_RETURN: String = "ctf/flag-return.mp3"
const SOUND_FLAG_WIN: String = "ctf/flag-win.mp3"
## `maxSounds = 10` (client-main alternativa/tanks/sound/SoundManager.as:19; client-to-original `MAX_SOUNDS = 10`,
## :22): a 2-D sound asked for while ten are playing is dropped (`playSound`, client-main :43-56). ASSUMPTION
## (partial port, as BattleNotifications.MAX_SOUNDS): the ten counted here are this field's own flag sounds, not
## every 2-D sound of the battle, because the port has no shared 2-D roster.
const MAX_SOUNDS_2D: int = 10
const SOUND_START_CAPTURING: String = "dom/start_capturing.mp3"
const SOUND_STOP_CAPTURING: String = "dom/stop_capturing.mp3"
const SOUND_POINT_CAPTURED: String = "dom/point_captured.mp3"
const SOUND_ENEMY_POINT_CAPTURED: String = "dom/enemy_point_captured.mp3"
const SOUND_LOST_POINT: String = "dom/lost_point.mp3"
const SOUND_ENEMY_LOST_POINT: String = "dom/enemy_lost_point.mp3"
const POINT_SHADER: Shader = preload("res://scenes/battle/objectives/control_point_sprite.gdshader")
## Where the CP art lives since the owner replaced it on 2026-09-24 (docs/OBJECTIVE_MODES.md "Art"): the point sprite's
## three states and its letter strip, and the pedestal's three states. The original's own art stays where it was — the
## sprite's in assets/legacy under its SWF linkage names, the pedestal's in the resource-server folder — and neither is
## read any more; [method _pedestal_texture] falls back to the resource server only when this folder has no file, so a
## machine that has the reference data but not this art still shows a pedestal.
const CP_ART_PREFIX: String = "res://assets/cp/"
## Point owner ("none" / "red" / "blue") -> the sprite state and the pedestal file of that owner.
const POINT_ART: Dictionary = {"none": "point_none.png", "red": "point_red.png", "blue": "point_blue.png"}
const PEDESTAL_ART: Dictionary = {"none": "pedestal_none.png", "red": "pedestal_red.png", "blue": "pedestal_blue.png"}
## The A..H strip the sprite cuts its letter from, 8 cells of 64 px.
const POINT_LETTERS: String = "point_letters.png"
## The resource-server pedestals of the reference, used only when [constant CP_ART_PREFIX] has no file for that owner.
const PEDESTAL_FALLBACK: Dictionary = {"red": "dom/pedestalRC.jpg", "blue": "dom/pedestalBC.jpg", "none": "dom/pedestalNC.jpg"}
## The flag sprite's material (flag_sprite.gdshader): the owner's image 1:1, as the original's TextureMaterial drew it.
const FLAG_SHADER: Shader = preload("res://scenes/battle/objectives/flag_sprite.gdshader")

var _tank_lookup: Callable
var _team_lookup: Callable
var _local_id: String = ""
var _local_team: String = ""
var _local_tank: PlayerTank = null
var _mode: String = ""
## team → { root: Node3D, sprite: Sprite3D, base: Vector3, state, carrier, server: Vector3, dropped_at: Vector3,
## touch_sent: bool, touch_ms: int }
var _flags: Dictionary = {}
## id → { root: Node3D, material: StandardMaterial3D, sprite: MeshInstance3D, owner, progress, top: Vector3, beams: {},
## predictor: CpProgressPredictor, shown: float (the sprite's `progress` uniform as last set) }
var _points: Dictionary = {}
## The clock the CP fill is drawn on, milliseconds; unset = the frame's time (see _now_ms). Tools hand in a manual one.
var clock_ms: Callable = Callable()
var _clock_frame: int = -1
var _clock_now_ms: float = 0.0
var _frozen: bool = false
var _lock_until_ms: int = 0
var _drop_sent: bool = false
## The flag sounds still playing, one channel each ([method _play_2d]).
var _voices_2d: Array[Node] = []
var _touch_shape: BoxShape3D = BoxShape3D.new()
var _touch_query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
var _pedestal_textures: Dictionary = {}


## [param tank_lookup] (player id → the built PlayerTank / RemoteTank or null) and [param team_lookup] (player id → "red" |
## "blue" | "") come from BattleScreen, which owns the tanks and the roster.
func setup(tank_lookup: Callable, team_lookup: Callable, local_id: String, local_team: String, local_tank: PlayerTank,
		mode: String) -> void:
	_tank_lookup = tank_lookup
	_team_lookup = team_lookup
	_local_id = local_id
	_local_team = local_team
	_local_tank = local_tank
	_mode = mode
	_touch_shape.size = FLAG_BOX_SIZE
	_touch_query.shape = _touch_shape
	_touch_query.collision_mask = PlayerTank.ACTIVE_TANK_LAYER
	_touch_query.collide_with_areas = false
	_touch_query.collide_with_bodies = true
	set_physics_process(mode == "CTF")
	if mode == "CP":
		# Every pedestal skin now, while the battle loads (BattleScreen._install_objectives() calls this behind the loading
		# window), not on the frame a team first takes a point: each is a 512 px lossless texture, and loading one there
		# took 10-22 ms of that frame on the RTX 3070 test PC (Phase 2 stage 2B).
		for team: String in PEDESTAL_ART:
			_pedestal_texture(team)


## One `battle.objectives` snapshot: builds the flags and points on the first, then follows states, positions, owners,
## scores and occupants.
func apply_snapshot(state: Dictionary) -> void:
	var was_frozen: bool = _frozen
	_frozen = str(state.get("phase", "running")) == "finished"
	for value: Variant in state.get("flags", []):
		if value is Dictionary:
			_apply_flag(value as Dictionary)
	for value: Variant in state.get("points", []):
		if value is Dictionary:
			# A round that ends (every point back to 0) or starts is jumped to, not eased.
			_apply_point(value as Dictionary, _frozen != was_frozen)


## One NEW objective event (BattleScreen drops history and repeats): its sound, and the lock after our own F drop.
func play_event(event: Dictionary) -> void:
	var kind: String = str(event.get("kind", ""))
	var team: String = str(event.get("team", "")).to_lower()
	var actor: String = str(event.get("playerId", "")) if event.get("playerId") is String else ""
	match kind:
		"flag_taken":
			_play_2d(SOUND_FLAG_TAKE)
		"flag_dropped":
			# dropFlag (CTFModel.as:306-355): the sound needs a known carrier; our own F drop starts the 5 s lock.
			if not actor.is_empty():
				_play_2d(SOUND_FLAG_DROP)
			if actor == _local_id and _drop_sent:
				_drop_sent = false
				_lock_until_ms = Time.get_ticks_msec() + FLAG_LOCK_MS
		"flag_returned":
			_play_2d(SOUND_FLAG_RETURN)
		"flag_captured":
			if not actor.is_empty():
				_play_2d(SOUND_FLAG_WIN)
		"point_entered":
			_play_at_point(str(event.get("pointId", "")), SOUND_START_CAPTURING)
		"point_left":
			_play_at_point(str(event.get("pointId", "")), SOUND_STOP_CAPTURING)
		"point_captured":
			_play_at_point(str(event.get("pointId", "")), SOUND_POINT_CAPTURED if team == _local_team else SOUND_ENEMY_POINT_CAPTURED)
		"point_lost":
			_play_at_point(str(event.get("pointId", "")), SOUND_LOST_POINT if team == _local_team else SOUND_ENEMY_LOST_POINT)
		"points_cleared":
			for point: Dictionary in _points.values():
				_clear_beams(point)


## Our F drop over ground is on its way (`dropCommandSent`; marked at the press, before the outbox sends it): the echo's
## flag_dropped starts the lock.
func mark_drop_sent() -> void:
	_drop_sent = true


## `dropCommandSent`: a drop is on its way and not answered yet.
func is_drop_pending() -> bool:
	return _drop_sent


## The local player carries the enemy flag.
func local_carries_flag() -> bool:
	for flag: Dictionary in _flags.values():
		if str(flag.get("state", "")) == "carried" and str(flag.get("carrier", "")) == _local_id:
			return true
	return false


## The round is over (`finishBattle`: dropCommandSent = false) or a new one starts (the lock and pending drop go).
func reset_round() -> void:
	_drop_sent = false
	_lock_until_ms = 0
	for flag: Dictionary in _flags.values():
		flag["touch_sent"] = false


## A flag's display state (tools): `{ state, carrier, position: Vector3, visible, alpha, base, texture_path,
## texture_size: Vector2i, world_size: Vector2 (metres), drawn_texture_path (the image the flag's material samples) }`.
func get_flag(team: String) -> Dictionary:
	var flag: Dictionary = _flags.get(team, {})
	if flag.is_empty():
		return {}
	var root: Node3D = flag["root"]
	var sprite: Sprite3D = flag["sprite"]
	return {"state": flag["state"], "carrier": flag["carrier"], "position": root.global_position,
		"visible": sprite.visible, "alpha": sprite.modulate.a, "base": flag["base"],
		"texture_path": sprite.texture.resource_path if sprite.texture != null else "",
		"texture_size": Vector2i(sprite.texture.get_size()) if sprite.texture != null else Vector2i.ZERO,
		"world_size": sprite.region_rect.size * sprite.pixel_size, "drawn_texture_path": _drawn_flag_texture_path(sprite)}


## The resource path of the image [param sprite]'s flag material samples ("" without one).
static func _drawn_flag_texture_path(sprite: Sprite3D) -> String:
	var material: ShaderMaterial = sprite.material_override as ShaderMaterial
	var texture: Texture2D = material.get_shader_parameter("flag_texture") as Texture2D if material != null else null
	return texture.resource_path if texture != null else ""


## The flag image of [param team] ("red" | "blue"), or null when the copy is missing (a broken checkout).
static func flag_texture(team: String) -> Texture2D:
	var path: String = FLAG_TEXTURE_BLUE if team == "blue" else FLAG_TEXTURE_RED
	if not ResourceLoader.exists(path):
		push_warning("ObjectiveField: %s is missing; the %s flag is drawn without a texture." % [path, team])
		return null
	return load(path) as Texture2D


## A point's display state (tools): `{ owner, progress (the server's score), pedestal: "none"|"red"|"blue",
## beams: [player ids], spriteProgress (the sprite's uniform), displayProgress (the predictor now) }`.
func get_point(id: String) -> Dictionary:
	var point: Dictionary = _points.get(id, {})
	if point.is_empty():
		return {}
	var material: ShaderMaterial = (point["sprite"] as MeshInstance3D).material_override as ShaderMaterial
	return {"owner": point["owner"], "progress": point["progress"], "pedestal": point["pedestal"],
		"beams": (point["beams"] as Dictionary).keys(), "spriteProgress": float(material.get_shader_parameter("progress")),
		"displayProgress": display_progress(id)}


## The fill of point [param id] as drawn now, −100..100 (0 for an unknown point): what the sprite shows this frame, for
## the key-point panel and the screen markers (KeyPointHUDIndicator / KeyPointMarker read `clientProgress` too).
func display_progress(id: String) -> float:
	var point: Dictionary = _points.get(id, {})
	return (point["predictor"] as CpProgressPredictor).value_at(_now_ms()) if not point.is_empty() else 0.0


func get_lock_remaining_ms() -> int:
	return maxi(0, _lock_until_ms - Time.get_ticks_msec())


## supplies port (docs/MINES_SPEC.md "Base lock"; owner request of 2026-09-24: TankiVerse parity): whether [param point]
## (the local tank's body centre) lies within [param radius] metres — a 3-D distance, strictly less — of either CTF flag's
## BASE (`CTFModel.isPositionInFlagProximity`, client-main ctf/CTFModel.as:496-508: the flag's `basePosition`, which is
## this field's flag `base`, CTFFlag.as:54-64) or of any CP point (`DOMModel.isPositionInPointProximity`,
## dom/DOMModel.as:276-289: the key point). False in DM / TDM, which have neither. The mine slot is FORCED-locked inside
## (BattleMinesModel.as:326-343, `minDistanceFromBase` 6 m of mine.cfg).
func is_near_base(point: Vector3, radius: float) -> bool:
	var limit: float = radius * radius
	for flag: Dictionary in _flags.values():
		if (flag["base"] as Vector3).distance_squared_to(point) < limit:
			return true
	for key_point: Dictionary in _points.values():
		var root: Node3D = key_point["root"]
		if is_instance_valid(root) and root.global_position.distance_squared_to(point) < limit:
			return true
	return false


# --- CTF -----------------------------------------------------------------------------------------------------------


func _apply_flag(item: Dictionary) -> void:
	var team: String = str(item.get("team", "red"))
	if not _flags.has(team):
		_flags[team] = _make_flag(team, _vector(item.get("basePosition", {})))
	var flag: Dictionary = _flags[team]
	var new_state: String = str(item.get("state", "base"))
	var carrier: String = str(item.get("carrierId", "")) if item.get("carrierId") is String else ""
	var server: Vector3 = _vector(item.get("position", {}))
	var moved: bool = new_state == "dropped" and (str(flag["state"]) != "dropped" or not server.is_equal_approx(flag["server"]))
	if new_state != str(flag["state"]) or carrier != str(flag["carrier"]) or moved:
		# CTFFlag.reset / setCarrier clear takeCommandSent on every change of the flag's state.
		flag["touch_sent"] = false
	if moved:
		flag["dropped_at"] = _ground_below(server + Vector3.UP * DROP_RAY_LIFT, server)
	flag["state"] = new_state
	flag["carrier"] = carrier
	flag["server"] = server


func _make_flag(team: String, base_point: Vector3) -> Dictionary:
	# The flag's base: 0.5 m above the ground under 0.5 m above the base point (CTFFlag :51-66).
	var lifted: Vector3 = base_point + Vector3.UP * FLAG_Z_DISPLACEMENT
	var base: Vector3 = _ground_below(lifted, lifted) + Vector3.UP * FLAG_Z_DISPLACEMENT
	var pedestal: Node3D = _pedestal("ctf/pedestal/%s_pedestal/flag_stand_%s.3ds" % [team, team],
		WeaponAssets.texture("ctf/pedestal/%s_pedestal/fs_%s.jpg" % [team, team]), null)
	pedestal.name = team.capitalize() + "Pedestal"
	pedestal.position = base - Vector3.UP * (FLAG_Z_DISPLACEMENT - 0.01)
	add_child(pedestal)
	var root: Node3D = Node3D.new()
	root.name = team.capitalize() + "Flag"
	add_child(root)
	root.global_position = base
	var sprite: Sprite3D = Sprite3D.new()
	sprite.name = "Flag"
	sprite.texture = flag_texture(team)
	# The import has mipmaps (assets/ctf/README.md); set explicitly, it is also SpriteBase3D's default.
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	sprite.region_enabled = true
	sprite.region_rect = FLAG_FRAME
	sprite.pixel_size = FLAG_HEIGHT / FLAG_FRAME.size.y
	sprite.centered = true
	# originY = 1: the sprite stands on its bottom edge, and turns to the camera about it.
	sprite.offset = Vector2(0.0, FLAG_FRAME.size.y * 0.5)
	sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISABLED
	sprite.transparent = true
	sprite.shaded = false
	sprite.double_sided = true
	# Drawn by flag_sprite.gdshader instead of the sprite's own material: the same unlit, blended, camera-facing quad, the
	# image's colours run backwards through the frame's tone mapper so they reach the screen as supplied (Flag.as's
	# TextureMaterial had no tone mapper) — the CP sprite's arrangement.
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = FLAG_SHADER
	material.set_shader_parameter("flag_texture", sprite.texture)
	material.set_shader_parameter("tonemap_curve", _tonemap_curve(GraphicsSettings.tonemap_mode()))
	material.set_shader_parameter("tonemap_white", GraphicsSettings.tonemap_white())
	material.set_shader_parameter("tonemap_exposure", GraphicsSettings.tonemap_exposure())
	sprite.material_override = material
	root.add_child(sprite)
	return {"root": root, "sprite": sprite, "base": base, "state": "base", "carrier": "", "server": base_point,
		"dropped_at": base, "touch_sent": false, "touch_ms": 0}


func _process(_delta: float) -> void:
	for team: String in _flags:
		_place_flag(_flags[team])
	if not _points.is_empty():
		var now: float = _now_ms()
		for point_id: String in _points:
			_draw_fill(_points[point_id], now)


func _place_flag(flag: Dictionary) -> void:
	var root: Node3D = flag["root"]
	var sprite: Sprite3D = flag["sprite"]
	match str(flag["state"]):
		"carried":
			var tank: PlayerTank = _tank(str(flag["carrier"]))
			if tank == null or tank.is_off_field() or not tank.is_visible_in_tree():
				sprite.visible = false
				return
			var turret: Transform3D = tank.get_turret_transform_interpolated()
			root.global_position = turret * tank.get_flag_mount_local() - Vector3.UP * FLAG_MOUNT_DROP
			sprite.visible = true
			sprite.modulate.a = LOCAL_CARRIER_ALPHA if str(flag["carrier"]) == _local_id else 1.0
		"dropped":
			root.global_position = flag["dropped_at"]
			sprite.visible = true
			sprite.modulate.a = 1.0
		_:
			root.global_position = flag["base"]
			sprite.visible = true
			sprite.modulate.a = 1.0


func _physics_process(_delta: float) -> void:
	if _frozen or _local_tank == null or not is_instance_valid(_local_tank) or _local_team.is_empty():
		return
	if not _local_tank.is_alive() or _local_tank.is_spawn_protected() or _local_tank.is_off_field():
		return
	var own: Dictionary = _flags.get(_local_team, {})
	var enemy: Dictionary = _flags.get("blue" if _local_team == "red" else "red", {})
	if own.is_empty() or enemy.is_empty():
		return
	if str(enemy["state"]) != "carried" and Time.get_ticks_msec() > _lock_until_ms:
		_test_touch(enemy)
	elif str(enemy["carrier"]) == _local_id and str(own["state"]) == "base":
		_test_touch(own)
	if str(own["state"]) == "dropped":
		_test_touch(own)


func _test_touch(flag: Dictionary) -> void:
	var root: Node3D = flag["root"]
	var touching: bool = false
	_touch_query.transform = Transform3D(Basis.IDENTITY, root.global_position + Vector3.UP * (FLAG_BOX_SIZE.y * 0.5))
	for hit: Dictionary in get_world_3d().direct_space_state.intersect_shape(_touch_query, 16):
		if hit.get("collider") == _local_tank:
			touching = true
			break
	var now: int = Time.get_ticks_msec()
	if not touching:
		flag["touch_sent"] = false
		return
	if bool(flag["touch_sent"]) and now - int(flag["touch_ms"]) < TOUCH_REARM_MS:
		return
	flag["touch_sent"] = true
	flag["touch_ms"] = now
	flag_touched.emit(_team_of_flag(flag))


func _team_of_flag(flag: Dictionary) -> String:
	for team: String in _flags:
		if _flags[team] == flag:
			return team
	return ""


# --- CP ------------------------------------------------------------------------------------------------------------


## One point of a snapshot. [param force_snap]: the round's phase changed with this snapshot.
func _apply_point(item: Dictionary, force_snap: bool = false) -> void:
	var id: String = str(item.get("id", ""))
	if not _points.has(id):
		_points[id] = _make_point(id, _vector(item.get("position", {})))
	var point: Dictionary = _points[id]
	var point_owner: String = str(item.get("owner", "")) if item.get("owner") is String else ""
	point["owner"] = point_owner
	point["progress"] = float(item.get("progress", 0.0))
	var pedestal: String = point_owner if point_owner in ["red", "blue"] else "none"
	if pedestal != str(point["pedestal"]):
		point["pedestal"] = pedestal
		(point["material"] as StandardMaterial3D).albedo_texture = _pedestal_texture(pedestal)
	# The fill: the server's score, the speed of its next step and that step's age (docs/PROTOCOL.md `progressRate`,
	# `progressAgeMs`; absent from an older server = no speed, the fill then eases toward each score).
	var now: float = _now_ms()
	(point["predictor"] as CpProgressPredictor).push(float(point["progress"]), float(item.get("progressRate", 0.0)),
		point_owner, now, float(item.get("progressAgeMs", 0.0)), force_snap)
	_draw_fill(point, now)
	var occupants: Array = item.get("occupants", []) if item.get("occupants") is Array else []
	_sync_beams(point, occupants)


## The sprite's `progress` uniform at the predictor's value for [param now] (ms), set only when it changed.
func _draw_fill(point: Dictionary, now: float) -> void:
	var shown: float = (point["predictor"] as CpProgressPredictor).value_at(now)
	if shown == float(point["shown"]):
		return
	point["shown"] = shown
	((point["sprite"] as MeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("progress", shown)


## The CP fill's clock: [member clock_ms] when a tool set one, else the time the current frame first asked — one value per
## frame, so every snapshot handled in a frame and every view drawn in it (sprite, panel, markers) share it.
func _now_ms() -> float:
	if clock_ms.is_valid():
		return float(clock_ms.call())
	var frame: int = Engine.get_process_frames()
	if frame != _clock_frame:
		_clock_frame = frame
		_clock_now_ms = float(Time.get_ticks_usec()) * 0.001
	return _clock_now_ms


func _make_point(id: String, keypoint: Vector3) -> Dictionary:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.roughness = 0.7
	material.albedo_texture = _pedestal_texture("none")
	var pedestal: Node3D = _pedestal("dom/pedestal.3ds", null, material)
	pedestal.name = "ControlPoint_" + id.validate_node_name()
	pedestal.position = keypoint
	add_child(pedestal)
	var sprite: MeshInstance3D = MeshInstance3D.new()
	sprite.name = "PointSprite_" + id.validate_node_name()
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(POINT_SPRITE_SIZE, POINT_SPRITE_SIZE)
	sprite.mesh = quad
	sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var shader: ShaderMaterial = ShaderMaterial.new()
	shader.shader = POINT_SHADER
	shader.set_shader_parameter("none_texture", cp_art(String(POINT_ART["none"])))
	shader.set_shader_parameter("red_texture", cp_art(String(POINT_ART["red"])))
	shader.set_shader_parameter("blue_texture", cp_art(String(POINT_ART["blue"])))
	shader.set_shader_parameter("chars_texture", cp_art(POINT_LETTERS))
	shader.set_shader_parameter("letter_index", float(maxi(0, id.unicode_at(0) - "A".unicode_at(0))) if not id.is_empty() else 0.0)
	shader.set_shader_parameter("progress", 0.0)
	# The frame's tone mapper, for the shader to run backwards (tonemap_inverse.gdshaderinc; the sky's
	# MapEnvironment._set_sky_uniforms does the same from the Environment GraphicsSettings writes).
	shader.set_shader_parameter("tonemap_curve", _tonemap_curve(GraphicsSettings.tonemap_mode()))
	shader.set_shader_parameter("tonemap_white", GraphicsSettings.tonemap_white())
	shader.set_shader_parameter("tonemap_exposure", GraphicsSettings.tonemap_exposure())
	sprite.material_override = shader
	add_child(sprite)
	var top: Vector3 = keypoint + Vector3.UP * POINT_HEIGHT
	sprite.global_position = top
	return {"root": pedestal, "material": material, "sprite": sprite, "owner": "", "progress": 0.0, "pedestal": "none",
		"top": top, "beams": {}, "predictor": CpProgressPredictor.new(), "shown": 0.0}


## Which branch of tonemap_inverse.gdshaderinc undoes [param tonemap_mode] (MapEnvironment._tonemap_curve's table): ACES
## and Filmic have an exact inverse; any other tone mapper is only divided by the exposure.
static func _tonemap_curve(tonemap_mode: int) -> int:
	match tonemap_mode:
		Environment.TONE_MAPPER_ACES:
			return MapEnvironment.TONEMAP_CURVE_ACES
		Environment.TONE_MAPPER_FILMIC:
			return MapEnvironment.TONEMAP_CURVE_FILMIC
	return MapEnvironment.TONEMAP_CURVE_NONE


## One beam per occupant whose tank is built and not dead; a beam whose occupant left (or whose tank is gone or dead) is
## freed. A dead tank has none: the reference's kill leaves the point in the same server step
## (`tankLeaveCapturingPoint`, server-main TankKillModel.java:361-372), so no beam ever reaches a wreck — here a snapshot
## that still lists the victim may come after its `battle.killed` (final review fix of 2026-09-24).
func _sync_beams(point: Dictionary, occupants: Array) -> void:
	var beams: Dictionary = point["beams"]
	var wanted: Dictionary = {}
	for value: Variant in occupants:
		if value is String:
			wanted[value] = true
	for player_id: String in beams.keys():
		var beam: DominationBeam = beams[player_id]
		if not wanted.has(player_id) or not _beam_is_live(beam):
			if is_instance_valid(beam):
				beam.queue_free()
			beams.erase(player_id)
	for player_id: String in wanted:
		if beams.has(player_id):
			continue
		var tank: PlayerTank = _tank(player_id)
		if tank == null or tank.is_dead():
			continue
		var beam: DominationBeam = DominationBeam.new()
		beam.name = "Beam_" + player_id.validate_node_name()
		add_child(beam)
		beam.setup(tank, point["top"], _team_of(player_id))
		beams[player_id] = beam


## True while [param beam] exists and its occupant's tank is built and not dead.
static func _beam_is_live(beam: Variant) -> bool:
	if not is_instance_valid(beam):
		return false
	var tank: Node3D = (beam as DominationBeam).get_tank()
	if not is_instance_valid(tank):
		return false
	var player_tank: PlayerTank = tank as PlayerTank
	return player_tank == null or not player_tank.is_dead()


## A tank of [param player_id] died (or left the field in an explosion): its capture beams go at once, as the reference's
## `tank_leave_capturing_point` follows the kill in the same server step (TankKillModel.java:361-372 → DOMModel
## .serverTankLeaveCapturingPoint, client-main DOMModel.as:262-267), not with the next snapshot.
func drop_beams_of(player_id: String) -> void:
	for point: Dictionary in _points.values():
		var beams: Dictionary = point["beams"]
		if not beams.has(player_id):
			continue
		var beam: Variant = beams[player_id]
		if is_instance_valid(beam):
			(beam as Node).queue_free()
		beams.erase(player_id)


func _clear_beams(point: Dictionary) -> void:
	var beams: Dictionary = point["beams"]
	for beam: Variant in beams.values():
		if is_instance_valid(beam):
			(beam as Node).queue_free()
	beams.clear()


## One file of the owner's CP art ([constant CP_ART_PREFIX]), or null with one warning when it is not in the project —
## the same rule the rest of the battle follows for art it did not make: nothing is drawn in its place.
static func cp_art(file_name: String) -> Texture2D:
	var path: String = CP_ART_PREFIX + file_name
	if not ResourceLoader.exists(path):
		push_warning("ObjectiveField: the CP texture %s is not in the project." % path)
		return null
	return load(path) as Texture2D


## The pedestal's skin for [param team] ("none" / "red" / "blue"): the owner's own art, or — only where that folder has
## no file — the reference's resource-server pedestal it replaced.
func _pedestal_texture(team: String) -> Texture2D:
	if not _pedestal_textures.has(team):
		var held_by: String = team if PEDESTAL_ART.has(team) else "none"
		var texture: Texture2D = cp_art(String(PEDESTAL_ART[held_by]))
		if texture == null:
			texture = WeaponAssets.texture(String(PEDESTAL_FALLBACK[held_by]))
		_pedestal_textures[team] = texture
	return _pedestal_textures[team]


# --- shared --------------------------------------------------------------------------------------------------------


## A pedestal model from the resource folder with [param texture] (or [param material] when given). Empty when the model
## file is not on this machine — nothing is made up in its place.
func _pedestal(model_path: String, texture: Texture2D, material: StandardMaterial3D) -> Node3D:
	var root: Node3D = Node3D.new()
	var mesh_node: MeshInstance3D = MeshInstance3D.new()
	var surface: StandardMaterial3D = material
	if surface == null:
		surface = StandardMaterial3D.new()
		surface.roughness = 0.7
		surface.albedo_texture = texture
	var file: String = WeaponAssets.data_folder().path_join(model_path)
	if FileAccess.file_exists(file):
		var report: MapLoadReport = MapLoadReport.new()
		var model: Model3DS = Model3DS.parse(FileAccess.get_file_as_bytes(file), model_path, report)
		if model != null:
			mesh_node.mesh = BonusAssets.build_textured_model(model, surface, model_path)
	root.add_child(mesh_node)
	return root


## Where a 200 m ray down from [param from] meets the map; [param fallback] when it meets nothing (dropAt / the base).
func _ground_below(from: Vector3, fallback: Vector3) -> Vector3:
	if not is_inside_tree():
		return fallback
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * GROUND_RAY_LENGTH,
		MAP_COLLISION_MASK)
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	return hit.get("position", fallback) if not hit.is_empty() else fallback


func _tank(player_id: String) -> PlayerTank:
	if player_id.is_empty() or not _tank_lookup.is_valid():
		return null
	var tank: Variant = _tank_lookup.call(player_id)
	return tank as PlayerTank if is_instance_valid(tank) else null


func _team_of(player_id: String) -> String:
	if player_id == _local_id:
		return _local_team
	return str(_team_lookup.call(player_id)) if _team_lookup.is_valid() else ""


## `battlefieldModel.soundManager.playSound(sound, 0, 1)` (client-main CTFModel.as:233, :304, :343, :395;
## client-to-original :135, :152, :204, :226): every call is a Flash `Sound.play()`, a NEW channel at volume 1 that
## plays to its end — a flag event over the last one overlaps it, however many there are, and never cuts it — up to
## [constant MAX_SOUNDS_2D] at once. [BattleNotifications.SirenVoice] is exactly that channel (a one-shot 2-D player
## that frees itself at the stream's end), so each event gets one of its own.
func _play_2d(file: String) -> void:
	var stream: AudioStream = WeaponAssets.sound(file)
	if stream == null:
		return
	var live: Array[Node] = []
	for voice: Node in _voices_2d:
		if is_instance_valid(voice) and not voice.is_queued_for_deletion():
			live.append(voice)
	_voices_2d = live
	if _voices_2d.size() >= MAX_SOUNDS_2D:
		return
	var voice: BattleNotifications.SirenVoice = BattleNotifications.SirenVoice.new()
	voice.name = "Sound2D_" + file.get_file().get_basename().validate_node_name()
	add_child(voice, true)
	voice.start(stream)
	_voices_2d.append(voice)


func _play_at_point(id: String, file: String) -> void:
	var point: Dictionary = _points.get(id, {})
	if point.is_empty():
		return
	var stream: AudioStream = WeaponAssets.sound(file)
	if stream != null:
		BattleAudio.play(self, stream, point["top"], POINT_SOUND_BASE_VOLUME)


static func _vector(value: Variant) -> Vector3:
	if not (value is Dictionary):
		return Vector3.ZERO
	var fields: Dictionary = value
	return Vector3(float(fields.get("x", 0)), float(fields.get("y", 0)), float(fields.get("z", 0)))
