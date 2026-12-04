extends RefCounted
## The tank's death effect as RSC plays it, 110 ms after the kill (the delay is PlayerTank's, `tankexpl_goffset`,
## AS/obfuscation/fafiqu/Nyf.as:18, :43-45): `Kyqifav.zazyra` (AS/obfuscation/fafiqu/Kyqifav.as:110-120, from
## Nyf.as:74-75) — the kill sound at the turret ([method play]) and the blast of RSC's own art ([TankBlast]: fireball,
## shock wave, smoke and light). The dead paint and the kick of the same effect are PlayerTank's.
## Since 2026-11-05 the Christmas blast ([ChristmasBlast]) is drawn instead ([constant USE_CHRISTMAS_BLAST]).
## The kill sound is read from the resource-server folder, never copied into the repo
## (`D/static/original/878808/1/sound.swf` is byte-identical to its `explosion-tnk.mp3`).

const EXPLOSION_SOUND: String = "explosion-tnk.mp3"
## `homoke = 0.4` (Kyqifav.as:58): the kill sound's volume.
const EXPLOSION_VOLUME: float = 0.4
## The blast's sheets, imported into the project (tools/import_rsc_tank.gd).
const BLAST_ART: PackedStringArray = [TankBlast.FIREBALL_PATH, TankBlast.SHOCK_WAVE_PATH, TankBlast.SMOKE_PATH]
## Owner request of 2026-11-05: the Christmas blast ([ChristmasBlast]) plays instead of RSC's ([TankBlast]), which is
## switched off but kept; false brings RSC's back. The kill sound is the same either way.
const USE_CHRISTMAS_BLAST: bool = true

## RSC's `Math.random()` for the blast's rolls and smoke throws.
static var _rng: RandomNumberGenerator = null
## The pictures [method warm] took, held for the process so the resource cache keeps them for every later death.
static var _held: Array[Resource] = []


## Starts loading the death's art on worker threads ([method warm] takes it): the blast's three sheets and the dead
## paint (PlayerTank.DEAD_PAINT_PATH). The battle screen calls it as its map load starts (perf pass, research perf.md
## C5: the first death of a session decoded its art on the frame of the kill).
static func prefetch() -> void:
	for path: String in _art_paths():
		if not ResourceLoader.has_cached(path):
			ResourceLoader.load_threaded_request(path)


## Puts every asset of a death into memory (the sheets and the dead paint into the resource cache, the sound into the
## WeaponAssets cache, which outlives the battle) behind the loading overlay, so no kill is the frame that loads them.
## The blast's shader is compiled by [method warm_draw], from WeaponWarmup, once the camera is up.
static func warm() -> void:
	if _held.is_empty():
		for path: String in _art_paths():
			var art: Resource = null
			if ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				art = ResourceLoader.load_threaded_get(path)
			if art == null:
				art = load(path)
			if art != null:
				_held.append(art)
	if not WeaponAssets.has_data_folder():
		return
	WeaponAssets.sound(EXPLOSION_SOUND)


## The death's pictures: the blast's art and the dead paint.
static func _art_paths() -> PackedStringArray:
	var paths: PackedStringArray = ChristmasBlast.art_paths() if USE_CHRISTMAS_BLAST else BLAST_ART.duplicate()
	paths.append(PlayerTank.DEAD_PAINT_PATH)
	return paths


## One tiny blast a few centimetres in front of [param camera] ([method TankBlast.warm]), for WeaponWarmup to draw on the
## frame behind the overlay and free: the first kill of the battle would otherwise compile the sprite shader. Returns
## the nodes it made.
static func warm_draw(field: WeaponField, camera: Camera3D) -> Array[Node]:
	if USE_CHRISTMAS_BLAST:
		return ChristmasBlast.warm(field, camera)
	return TankBlast.warm(field, camera)


## [param tank]'s death effect, on the frame its death age reaches PlayerTank.DEATH_EFFECT_DELAY. FIRST the kill sound,
## `battleService.huruvo()` at volume 0.4 at the turret object's position with no delay (`vomot`, Kyqifav.as:122-133) —
## before the headless return, so the bots' worker and the headless checks still hear it — THEN, with a screen, the
## blast: the shock wave's static ray from the body straight down 5 m (`puj`, Kyqifav.as:159-162, the map only) and
## [method TankBlast.launch] of its [method TankBlast.plan].
static func play(tank: PlayerTank) -> void:
	var field: WeaponField = WeaponField.for_node(tank)
	if field == null:
		return
	if WeaponAssets.has_data_folder():
		_play_sound_in(field, tank.get_turret_transform_interpolated().origin)
	if DisplayServer.get_name() == "headless":
		return
	var com: Vector3 = tank.global_transform * tank.center_of_mass
	var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		com, com + Vector3.DOWN * TankBlast.GROUND_RAY_M, PlayerTank.RAY_COLLISION_MASK)
	ray.exclude = [tank.get_rid()]
	var hit: Dictionary = tank.get_world_3d().direct_space_state.intersect_ray(ray)
	var ground: Dictionary = {"hit": false}
	if not hit.is_empty():
		var point: Vector3 = hit.get("position", com)
		ground = {"hit": true, "position": point, "normal": hit.get("normal", Vector3.UP), "distance": com.distance_to(point)}
	if _rng == null:
		_rng = RandomNumberGenerator.new()
		_rng.randomize()
	if USE_CHRISTMAS_BLAST:
		_launch_in(field, ChristmasBlast.plan(com, tank.get_hull_size(), ground, _rng))
	else:
		_launch_in(field, TankBlast.plan(com, tank.get_hull_size(), ground, _rng))


## Plays the kill sound in [param field] once the field is in the tree. Only the field and the point wait for a
## deferral, never the tank: a tank freed in the frame of its death made the deferred call an engine error
## ("Cannot convert argument 1 from Object to Object", final verification of 2026-09-24, respawn_camera_check).
static func _play_sound_in(field: Variant, point: Vector3) -> void:
	if not is_instance_valid(field):
		return
	var weapon_field: WeaponField = field as WeaponField
	if weapon_field == null:
		return
	if not weapon_field.is_inside_tree():
		_play_sound_in.call_deferred(weapon_field, point)
		return
	WeaponAudio.play_3d(weapon_field, WeaponAssets.sound(EXPLOSION_SOUND), point, EXPLOSION_VOLUME, 0)


## [method TankBlast.launch] once [param field] is in the tree; only the field and the plan wait for a deferral, never
## the tank (see [method _play_sound_in]).
static func _launch_in(field: Variant, blast_plan: Dictionary) -> void:
	if not is_instance_valid(field):
		return
	var weapon_field: WeaponField = field as WeaponField
	if weapon_field == null:
		return
	if not weapon_field.is_inside_tree():
		_launch_in.call_deferred(weapon_field, blast_plan)
		return
	if USE_CHRISTMAS_BLAST:
		ChristmasBlast.launch(weapon_field, blast_plan)
	else:
		TankBlast.launch(weapon_field, blast_plan)
