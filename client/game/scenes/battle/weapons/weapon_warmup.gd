class_name WeaponWarmup
extends Node3D
## Draws every weapon effect the battle's roster can fire once, behind the loading overlay, so no first shot of the
## battle is the frame that compiles its shaders (0.2.1 WP-D step 6; docs/WEAPONS_SPEC.md §4.3 "Warm-up",
## docs/GRAPHICS_SPEC.md "The first frame of a battle"). The pattern: tiny instances a few pixels in front of the
## camera, drawn on the one frame the battle screen already draws with the overlay up, freed [constant PREWARM_FRAMES]
## frames later.
##
## Forward+ compiles a pipeline when a mesh and material first enter the scenario, and the driver's shader compile lands
## on first creation or first draw; both used to land on the first shot — 77 ms-class frames in `perf_battle --shots`
## (docs/FRAME_RATE.md). Here both land on the drawn frame behind the overlay.
##
## Nothing is re-implemented: every drawn effect class exposes `static func warm(field, camera) -> Array[Node]` that
## builds one instance of itself through its own factory (BillboardSheet.play, TrailQuad.between, MuzzleFlash.play,
## SplashWeapon.ThunderBurst.play, BeamWeapon.ChargeSprite.play, StreamEffects' particle and plane builders,
## VulcanEffects.SpritePlane.create, ElectricShell.attach, IsidaBeam.make) on a blank texture, and this node only
## decides which of them the roster needs ([method effects_for]), keeps what they hand back and frees it.
##
## [method warm] is a no-op under --headless (nothing is drawn there, and `RenderingServer.frame_post_draw` never
## fires) and when the project setting [constant SETTING_ENABLED] is false — the fallback switch of the design.
##
## How the battle screen uses it (battle.gd, the load groups): `WeaponWarmup.prepare(turret_ids)` as the load starts,
## next to `_prepare_roster_looks()`, so the isida pack loads on the resource loader's thread meanwhile; then, in the
## last group, `WeaponWarmup.warm(field, camera, turret_ids)` right after `_install_mine_field()` /
## `_replay_recorded_effects()` and `_player_tank.make_camera_current()` and BEFORE the one
## `await get_tree().process_frame` that draws the hidden
## frame — the WeaponField must be in the tree, the camera current, and [param turret_ids] the roster's turret ids
## plus the local player's own.

## The project setting that switches the warm-up off (absent = on). Read at every call, so a tool can flip it in memory.
const SETTING_ENABLED: String = "game/weapons/warmup"
## The node name under the field, so a second call finds and replaces a running warm-up.
const NODE_NAME: StringName = &"WeaponWarmup"
## Frames the warm nodes stay before they are freed: the first `_process` after [method warm] is the drawn frame's, the
## second frees. ASSUMPTION.
const PREWARM_FRAMES: int = 2
## The effect classes each family's shots draw, by [enum WeaponStats.Family]; the two ids with effects of their own
## are added in [method effects_for]. A drawn effect a family shares with another (twins' shell sprite is
## BillboardSheet's shader on the same quad) is listed once.
const FAMILY_EFFECTS: Dictionary = {
	WeaponStats.Family.HITSCAN: ["MuzzleFlash", "BillboardSheet"],
	WeaponStats.Family.SPLASH: ["MuzzleFlash", "BillboardSheet", "ThunderBurst"],
	WeaponStats.Family.PROJECTILE: ["BillboardSheet"],
	WeaponStats.Family.BEAM: ["TrailQuad"],
	WeaponStats.Family.STREAM: ["StreamEffects"],
	WeaponStats.Family.SPINUP: ["VulcanEffects", "TrailQuad"],
	WeaponStats.Family.HEAL: ["IsidaBeam"],
	WeaponStats.Family.ROCKET: ["BillboardSheet", "StrikerRocket"],
}
## Ricochet's electric head and tail (RicochetWeapon._dress_shell), railgun's charge glow (BeamWeapon) and its zap — the
## bolt, its flashes and the contact flash on every pierced tank (ZapShot) — shaft's impact sheet (ShaftWeapon): effects
## of one turret, not of its family.
const TURRET_EFFECTS: Dictionary = {
	"ricochet": ["TrailQuad", "ElectricShell"],
	"railgun": ["ChargeSprite", "ZapShot"],
	"shaft": ["BillboardSheet"],
}
## The tank death's blast (PlayerTank.DeathEffect), warmed in every battle whatever the roster fires.
const TANK_EXPLOSION_EFFECT: String = "TankExplosion"
## The spawn phantom's three shader variants (TankParts.warm_phantom), warmed in every battle: every tank respawns as a
## phantom, and the variant a tank's look needs was otherwise loaded and compiled on its first respawn.
const TANK_PHANTOM_EFFECT: String = "TankPhantom"
## RSC's track dust (TankDust.warm), warmed in every battle: every tank that drives or fires raises it.
const TANK_DUST_EFFECT: String = "TankDust"
## The snow battles' track marks (TrackMarks.warm), warmed on a snow battle only (SnowSurface.atmosphere_for).
const TRACK_MARKS_EFFECT: String = "TrackMarks"
## The turret whose pack [method prepare] requests ahead (IsidaBeam.request_pack).
const ISIDA_TURRET_ID: String = "isida"

## Dev tools only: true runs [method warm] under --headless and with the setting off, so the check can prove the
## nodes without a window. Never set by the game.
static var force_for_tools: bool = false

var _warm_nodes: Array[Node] = []
var _warmed: PackedStringArray = PackedStringArray()
var _frames_left: int = 0


## True when [method warm] would build anything: not --headless and the setting on (or [member force_for_tools]).
static func is_enabled() -> bool:
	if force_for_tools:
		return true
	if DisplayServer.get_name() == "headless":
		return false
	return bool(ProjectSettings.get_setting(SETTING_ENABLED, true))


## Work that can start as the battle's load begins, for the roster [param turret_ids]: the isida pack's threaded load
## when the roster has one. Cheap and safe to call more than once.
static func prepare(turret_ids: PackedStringArray) -> void:
	if not is_enabled():
		return
	for turret_id: String in turret_ids:
		if WeaponCatalog.has_weapon(turret_id) and WeaponCatalog.stats_for(turret_id, 0).turret_id == ISIDA_TURRET_ID:
			IsidaBeam.request_pack()
			return


## Warms every effect the turrets [param turret_ids] draw (each effect class once), under [param field], in front of
## [param camera]; the nodes are freed [constant PREWARM_FRAMES] frames later. A warm-up still running under the field
## is replaced. A no-op under --headless, with [constant SETTING_ENABLED] false, and when the field is not in the tree.
static func warm(field: WeaponField, camera: Camera3D, turret_ids: PackedStringArray) -> void:
	if not is_enabled():
		return
	if field == null or not is_instance_valid(field) or not field.is_inside_tree():
		return
	if camera == null or not is_instance_valid(camera) or not camera.is_inside_tree():
		return
	var previous: WeaponWarmup = active(field)
	if previous != null:
		previous._free_warm_nodes()
		field.remove_child(previous)
		previous.free()
	var warmup: WeaponWarmup = WeaponWarmup.new()
	warmup.name = NODE_NAME
	field.add_child(warmup)
	warmup._run(field, camera, turret_ids)


## The warm-up running under [param field], or null.
static func active(field: WeaponField) -> WeaponWarmup:
	if field == null or not is_instance_valid(field):
		return null
	return field.get_node_or_null(NodePath(NODE_NAME)) as WeaponWarmup


## The effect classes [param turret_id]'s shots draw — the family's plus the turret's own — in the order they are
## warmed; empty for an id the catalog does not know.
static func effects_for(turret_id: String) -> PackedStringArray:
	var effects: PackedStringArray = PackedStringArray()
	if not WeaponCatalog.has_weapon(turret_id):
		return effects
	var stats: WeaponStats = WeaponCatalog.stats_for(turret_id, 0)
	for effect_name: String in FAMILY_EFFECTS.get(stats.family, []):
		if not effects.has(effect_name):
			effects.append(effect_name)
	for effect_name: String in TURRET_EFFECTS.get(stats.turret_id, []):
		if not effects.has(effect_name):
			effects.append(effect_name)
	return effects


## The nodes this warm-up holds (freed instances are not pruned) — for the check.
func warm_nodes() -> Array[Node]:
	return _warm_nodes


## The effect classes this warm-up drew, in order — for the check.
func warmed_effects() -> PackedStringArray:
	return _warmed


## Frames until the warm nodes are freed — for the check.
func frames_left() -> int:
	return _frames_left


func _run(field: WeaponField, camera: Camera3D, turret_ids: PackedStringArray) -> void:
	var pending: PackedStringArray = PackedStringArray()
	for turret_id: String in turret_ids:
		for effect_name: String in effects_for(turret_id):
			if not pending.has(effect_name):
				pending.append(effect_name)
	# The tank's death explosion belongs to no turret: every battle has one, and its sprite shader and sheets would
	# otherwise be the first kill's compile and upload (TankBlast.warm, through tank_death_effect.gd warm_draw).
	if not pending.has(TANK_EXPLOSION_EFFECT):
		pending.append(TANK_EXPLOSION_EFFECT)
	if not pending.has(TANK_PHANTOM_EFFECT):
		pending.append(TANK_PHANTOM_EFFECT)
	if not pending.has(TANK_DUST_EFFECT):
		pending.append(TANK_DUST_EFFECT)
	# A snow battle's track marks: their shader is otherwise compiled on the first metre of driving.
	if SnowSurface.atmosphere_for(field) != SnowSurface.ATMOSPHERE_NONE and not pending.has(TRACK_MARKS_EFFECT):
		pending.append(TRACK_MARKS_EFFECT)
	for effect_name: String in pending:
		var made: Array[Node] = _warm_effect(effect_name, field, camera)
		if made.is_empty():
			continue
		_warmed.append(effect_name)
		_warm_nodes.append_array(made)
	_frames_left = PREWARM_FRAMES


## One effect class's `warm(field, camera)`; the names are those of [constant FAMILY_EFFECTS] / [constant TURRET_EFFECTS].
func _warm_effect(effect_name: String, field: WeaponField, camera: Camera3D) -> Array[Node]:
	match effect_name:
		"BillboardSheet":
			return BillboardSheet.warm(field, camera)
		"TrailQuad":
			return TrailQuad.warm(field, camera)
		"MuzzleFlash":
			return MuzzleFlash.warm(field, camera)
		"ThunderBurst":
			return SplashWeapon.ThunderBurst.warm(field, camera)
		"ChargeSprite":
			return BeamWeapon.ChargeSprite.warm(field, camera)
		"ZapShot":
			return ZapShot.warm(field, camera)
		"StreamEffects":
			return StreamEffects.warm(field, camera)
		"VulcanEffects":
			return VulcanEffects.warm(field, camera)
		"ElectricShell":
			return ElectricShell.warm(field, camera)
		"IsidaBeam":
			return IsidaBeam.warm(field, camera)
		"StrikerRocket":
			return StrikerRocket.warm(field, camera)
		TANK_EXPLOSION_EFFECT:
			return PlayerTank.DeathEffect.warm_draw(field, camera)
		TANK_PHANTOM_EFFECT:
			return TankParts.warm_phantom(field, camera)
		TANK_DUST_EFFECT:
			return TankDust.warm(field, camera)
		TRACK_MARKS_EFFECT:
			return TrackMarks.warm(field, camera)
		_:
			push_warning("WeaponWarmup: no warm() for effect class '%s'." % effect_name)
			return []


func _process(_delta: float) -> void:
	if _frames_left <= 0:
		return
	_frames_left -= 1
	if _frames_left == 0:
		_free_warm_nodes()
		queue_free()


func _exit_tree() -> void:
	_free_warm_nodes()


func _free_warm_nodes() -> void:
	for node: Node in _warm_nodes:
		if is_instance_valid(node) and not node.is_queued_for_deletion():
			node.queue_free()
	_warm_nodes.clear()
	_frames_left = 0
