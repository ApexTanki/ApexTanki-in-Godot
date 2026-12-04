class_name AtmosphereAudio
extends Node
## The sound of the Halloween atmosphere (docs/HALLOWEEN_ATMOSPHERE.md "Audio"), on top of the map's own bed
## ([MapAmbience]) and under every combat sound:
##
##   beds       three quiet non-positional loops that cover the whole map seamlessly: cold wind (swelling with the shared
##              wind's gusts), distant forest rustle, and a restrained dark drone for the tonal texture
##   fire       positional crackle loops, and roar loops on the two nearest stands, at the burning stands themselves
##              (the sources merged into stands); a small pool of voices handed to the stands nearest the listener,
##              attenuated by distance, low-passed with it and muffled (volume and cutoff) when the map's geometry is
##              between the listener and the stand
##   creatures  an owl, a crow or a distant bell now and then, at a random place around the listener, at random
##              intervals, never the same clip twice running and never more than two at once
##
## EVERYTHING goes through one bus, "Atmosphere", whose send is the Weather bus: the Weather sound slider and the master
## volume govern all of it, and a limiter on the bus keeps the sum from clipping or jumping. Voice counts are fixed:
## three beds, [member AtmosphereConfig.audio_fire_voices] crackle voices, two roar voices and two creature voices.
##
## All the audio files are synthesised (tools/atmosphere/make_audio.js): original, no recordings, no attribution owed.

const AUDIO_FOLDER: String = "res://assets/halloween_atmosphere/audio/"
const BUS_NAME: String = "Atmosphere"
## What a bed plays at, dB, before the group's level; the loops were generated quiet (peaks 0.16-0.29).
const WIND_BASE_DB: float = -7.0
const FOREST_BASE_DB: float = -13.0
const DRONE_BASE_DB: float = -17.0
const FIRE_CRACKLE_DB: float = -4.0
const FIRE_ROAR_DB: float = -8.0
const OWL_DB: float = -12.0
const CROW_DB: float = -11.0
const BELL_DB: float = -9.0
const SILENT_DB: float = -80.0
const FADE_IN_S: float = 3.0
const FADE_DB_PER_S: float = 40.0
## Sources closer together than this merge into one stand (one sound emitter), metres.
const STAND_RADIUS_M: float = 14.0
const REASSIGN_SECONDS: float = 0.6
const OCCLUSION_SECONDS: float = 0.25
const OCCLUDED_DB: float = -7.0
const OCCLUDED_CUTOFF_HZ: float = 1500.0
const OPEN_CUTOFF_HZ: float = 5200.0
const CREATURE_MIN_S: float = 16.0
const CREATURE_MAX_S: float = 40.0
const CREATURE_FIRST_MIN_S: float = 5.0
const CREATURE_FIRST_MAX_S: float = 12.0

const ONE_SHOTS: Dictionary = {
	"owl": ["owl_a", "owl_b", "owl_c"],
	"crow": ["crow_a", "crow_b", "crow_c"],
	"bell": ["bell_a", "bell_b"],
}

var _config: AtmosphereConfig = null
var _wind: AtmosphereWind = null
var _level: float = 1.0
var _active: bool = false
var _clock: float = 0.0

var _wind_bed: AudioStreamPlayer = null
var _forest_bed: AudioStreamPlayer = null
var _drone_bed: AudioStreamPlayer = null
var _bed_fade: float = 0.0

## [{ position: Vector3 }] — the merged stands, metres.
var _stands: Array[Vector3] = []
## Per fire voice: { player: AudioStreamPlayer3D, role: "crackle"|"roar", stand: int, pending: int, level: float,
## occlusion: float (0 open … 1 muffled), base_db: float }
var _fire_voices: Array[Dictionary] = []
var _creature_voices: Array[AudioStreamPlayer3D] = []
var _next_creature: float = 10.0
var _last_clip: String = ""
var _pending_second_call: float = -1.0
var _pending_second_clip: String = ""
var _since_reassign: float = 0.0
var _since_occlusion: float = 0.0
var _streams: Dictionary = {}
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _excluded: Array[RID] = []


func setup(config: AtmosphereConfig, wind: AtmosphereWind, fire_positions: PackedVector3Array, excluded: Array[RID]) -> void:
	_config = config
	_wind = wind
	_level = config.audio_level
	_excluded = excluded
	_rng.seed = 31102016
	if not config.audio_enabled:
		return
	_build_bus()
	_build_beds()
	_build_stands(fire_positions)
	_build_fire_voices()
	_build_creature_voices()
	_next_creature = _rng.randf_range(CREATURE_FIRST_MIN_S, CREATURE_FIRST_MAX_S)
	_active = true


func is_active() -> bool:
	return _active


## 0..2, scales every voice of the atmosphere.
func set_level(value: float) -> void:
	_level = clampf(value, 0.0, 2.0)


func stop() -> void:
	_active = false
	for player: AudioStreamPlayer in [_wind_bed, _forest_bed, _drone_bed]:
		if player != null and is_instance_valid(player):
			player.stop()
	for voice: Dictionary in _fire_voices:
		var player: AudioStreamPlayer3D = voice["player"]
		if is_instance_valid(player):
			player.stop()
	for player: AudioStreamPlayer3D in _creature_voices:
		if is_instance_valid(player):
			player.stop()


func _exit_tree() -> void:
	stop()


## One call per frame from the controller. [param eye] is the listener (the camera) position in the world.
func update(delta: float, eye: Vector3, space: PhysicsDirectSpaceState3D) -> void:
	if not _active:
		return
	_clock += delta
	_bed_fade = minf(_bed_fade + delta / FADE_IN_S, 1.0)
	_update_beds(delta)
	_since_reassign += delta
	if _since_reassign >= REASSIGN_SECONDS:
		_since_reassign = 0.0
		_assign_voices(eye)
	_since_occlusion += delta
	if _since_occlusion >= OCCLUSION_SECONDS:
		_since_occlusion = 0.0
		_measure_occlusion(eye, space)
	_update_fire_voices(delta)
	_update_creatures(delta, eye)


## For the checks: how many voices exist, which bus they play on and whether the loops are flagged to loop.
func voices() -> Dictionary:
	var fire_players: int = _fire_voices.size()
	var beds: int = 0
	var bus_ok: bool = true
	for player: AudioStreamPlayer in [_wind_bed, _forest_bed, _drone_bed]:
		if player != null:
			beds += 1
			bus_ok = bus_ok and player.bus == BUS_NAME
	for voice: Dictionary in _fire_voices:
		bus_ok = bus_ok and (voice["player"] as AudioStreamPlayer3D).bus == BUS_NAME
	for player: AudioStreamPlayer3D in _creature_voices:
		bus_ok = bus_ok and player.bus == BUS_NAME
	return { "beds": beds, "fire": fire_players, "creature": _creature_voices.size(), "stands": _stands.size(),
		"all_on_bus": bus_ok, "level": _level }


## For tools: what is playing.
func report_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	if not _active:
		lines.append("audio: inactive (enabled=%s)" % (_config.audio_enabled if _config != null else false))
		return lines
	lines.append("audio: level %.2f, beds wind %.1f dB forest %.1f dB drone %.1f dB, %d stands, bus %s" % [
		_level, _wind_bed.volume_db, _forest_bed.volume_db, _drone_bed.volume_db, _stands.size(), BUS_NAME])
	for voice: Dictionary in _fire_voices:
		var player: AudioStreamPlayer3D = voice["player"]
		lines.append("  fire %s: stand %d, %.1f dB, occlusion %.2f, playing=%s" % [
			voice["role"], int(voice["stand"]), player.volume_db, float(voice["occlusion"]), player.playing])
	return lines


# --- Building ---------------------------------------------------------------------------------------


## "Atmosphere" under the Weather bus with a limiter; the send is set every call, so a stale bus is corrected. The Weather
## bus is made sure of first and this one must sit at a higher index (SettingsStore.ensure_weather_bus() has the reason).
func _build_bus() -> void:
	var weather: int = SettingsStore.ensure_weather_bus()
	var index: int = AudioServer.get_bus_index(BUS_NAME)
	if index < 0:
		AudioServer.add_bus()
		index = AudioServer.bus_count - 1
		AudioServer.set_bus_name(index, BUS_NAME)
	AudioServer.set_bus_send(index, SettingsStore.WEATHER_BUS_NAME)
	if weather >= 0 and index < AudioServer.get_bus_index(SettingsStore.WEATHER_BUS_NAME):
		AudioServer.move_bus(index, -1)
		index = AudioServer.get_bus_index(BUS_NAME)
	if AudioServer.get_bus_effect_count(index) == 0:
		var limiter: AudioEffectHardLimiter = AudioEffectHardLimiter.new()
		limiter.ceiling_db = -3.0
		limiter.pre_gain_db = 0.0
		limiter.release = 0.12
		AudioServer.add_bus_effect(index, limiter)


func _stream(file_name: String) -> AudioStream:
	if _streams.has(file_name):
		return _streams[file_name]
	var path: String = AUDIO_FOLDER + file_name + ".wav"
	var stream: AudioStream = null
	if ResourceLoader.exists(path):
		stream = load(path) as AudioStream
	else:
		push_warning("AtmosphereAudio: %s is not in the project - that sound is silent." % path)
	_streams[file_name] = stream
	return stream


func _bed(file_name: String) -> AudioStreamPlayer:
	var stream: AudioStream = _stream(file_name)
	if stream == null:
		return null
	var player: AudioStreamPlayer = AudioStreamPlayer.new()
	player.name = file_name.to_pascal_case()
	player.stream = stream
	player.bus = BUS_NAME
	player.volume_db = SILENT_DB
	add_child(player)
	# Beds start at a random point so two battles do not begin on the same breath of wind.
	var length: float = stream.get_length()
	player.play(_rng.randf() * maxf(length - 1.0, 0.0))
	return player


func _build_beds() -> void:
	_wind_bed = _bed("wind_cold")
	_forest_bed = _bed("forest_rustle")
	_drone_bed = _bed("drone_dark")


func _build_stands(fire_positions: PackedVector3Array) -> void:
	var sums: Array[Vector3] = []
	var counts: Array[int] = []
	for position: Vector3 in fire_positions:
		var placed: bool = false
		for index: int in sums.size():
			var centre: Vector3 = sums[index] / float(counts[index])
			if Vector2(centre.x - position.x, centre.z - position.z).length() <= STAND_RADIUS_M:
				sums[index] += position
				counts[index] += 1
				placed = true
				break
		if not placed:
			sums.append(position)
			counts.append(1)
	for index: int in sums.size():
		var centre: Vector3 = sums[index] / float(counts[index])
		_stands.append(centre + Vector3(0.0, 3.0, 0.0))


func _build_fire_voices() -> void:
	if _stands.is_empty() or not _config.fire_enabled:
		return
	var crackle: AudioStream = _stream("fire_crackle")
	var roar: AudioStream = _stream("fire_roar")
	var crackle_voices: int = clampi(_config.audio_fire_voices, 0, 12)
	for index: int in crackle_voices:
		_add_fire_voice("crackle", crackle, FIRE_CRACKLE_DB)
	if crackle_voices > 0:
		for index: int in 2:
			_add_fire_voice("roar", roar, FIRE_ROAR_DB)


func _add_fire_voice(role: String, stream: AudioStream, base_db: float) -> void:
	if stream == null:
		return
	var player: AudioStreamPlayer3D = AudioStreamPlayer3D.new()
	player.name = "Fire%s%d" % [role.capitalize(), _fire_voices.size()]
	player.stream = stream
	player.bus = BUS_NAME
	player.volume_db = SILENT_DB
	player.unit_size = 13.0 if role == "crackle" else 18.0
	player.max_distance = 130.0
	player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	player.attenuation_filter_cutoff_hz = OPEN_CUTOFF_HZ
	player.attenuation_filter_db = -18.0
	player.max_db = 0.0
	add_child(player)
	player.play(_rng.randf() * maxf(stream.get_length() - 1.0, 0.0))
	_fire_voices.append({ "player": player, "role": role, "stand": -1, "pending": -1, "level": 0.0, "occlusion": 0.0,
		"base_db": base_db })


func _build_creature_voices() -> void:
	for index: int in 2:
		var player: AudioStreamPlayer3D = AudioStreamPlayer3D.new()
		player.name = "Creature%d" % index
		player.bus = BUS_NAME
		player.unit_size = 22.0
		player.max_distance = 180.0
		player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		player.attenuation_filter_cutoff_hz = 6000.0
		add_child(player)
		_creature_voices.append(player)


# --- Running ---------------------------------------------------------------------------------------


func _update_beds(_delta: float) -> void:
	var gust: float = _wind.gust()
	var group: float = _level_db(_config.audio_wind)
	if _wind_bed != null:
		# The wind sound swells with the wind that bends the flames: up to +6 dB in the strongest gust.
		_wind_bed.volume_db = _faded_db(WIND_BASE_DB + group + 6.0 * gust / maxf(_config.wind_gust, 0.2))
	if _forest_bed != null:
		_forest_bed.volume_db = _faded_db(FOREST_BASE_DB + _level_db(_config.audio_forest) + 3.0 * gust)
	if _drone_bed != null:
		_drone_bed.volume_db = _faded_db(DRONE_BASE_DB + _level_db(_config.audio_tonal))


## Group level (0..2) and the overall level together, as dB.
func _level_db(group: float) -> float:
	return linear_to_db(maxf(group * _level, 0.0001))


func _faded_db(target_db: float) -> float:
	var fade: float = smoothstep(0.0, 1.0, _bed_fade)
	return lerpf(SILENT_DB, target_db, fade) if fade < 1.0 else target_db


## Crackle voices go to the stands nearest the listener, roar voices to the nearest two. A voice that has to move fades
## out first (update_fire_voices) and takes its new stand at silence.
func _assign_voices(eye: Vector3) -> void:
	if _stands.is_empty() or _fire_voices.is_empty():
		return
	var ranked: Array[Dictionary] = []
	for index: int in _stands.size():
		ranked.append({ "index": index, "distance": eye.distance_squared_to(_stands[index]) })
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["distance"]) < float(b["distance"]))
	for role: String in ["crackle", "roar"]:
		var voices: Array[int] = []
		for index: int in _fire_voices.size():
			if _fire_voices[index]["role"] == role:
				voices.append(index)
		var wanted: Array[int] = []
		for rank: int in mini(voices.size(), ranked.size()):
			wanted.append(int(ranked[rank]["index"]))
		var kept: Array[int] = []
		var free_voices: Array[int] = []
		for voice_index: int in voices:
			var voice: Dictionary = _fire_voices[voice_index]
			var target: int = int(voice["pending"]) if int(voice["pending"]) >= 0 else int(voice["stand"])
			if target >= 0 and wanted.has(target) and not kept.has(target):
				kept.append(target)
			else:
				free_voices.append(voice_index)
		var missing: Array[int] = []
		for stand_index: int in wanted:
			if not kept.has(stand_index):
				missing.append(stand_index)
		for voice_index: int in free_voices:
			var voice: Dictionary = _fire_voices[voice_index]
			if missing.is_empty():
				voice["pending"] = -1
				voice["stand"] = -1
				continue
			var next_stand: int = missing.pop_back()
			if float(voice["level"]) <= 0.001:
				voice["stand"] = next_stand
				voice["pending"] = -1
				(voice["player"] as AudioStreamPlayer3D).global_position = _stands[next_stand]
			else:
				voice["pending"] = next_stand


## Raycasts from the listener to each audible fire voice: map geometry in between muffles it. Only static geometry counts
## (the map's collision body), never a tank.
func _measure_occlusion(eye: Vector3, space: PhysicsDirectSpaceState3D) -> void:
	if space == null:
		return
	for voice: Dictionary in _fire_voices:
		if int(voice["stand"]) < 0:
			continue
		var target: Vector3 = (voice["player"] as AudioStreamPlayer3D).global_position
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(eye, target)
		query.exclude = _excluded
		query.collision_mask = 1
		var hit: Dictionary = space.intersect_ray(query)
		var blocked: bool = false
		if not hit.is_empty():
			var collider: Object = hit.get("collider")
			var along: float = eye.distance_to(hit["position"])
			blocked = collider is StaticBody3D and along < eye.distance_to(target) - 2.0
		voice["blocked"] = blocked


func _update_fire_voices(delta: float) -> void:
	var group: float = _level_db(_config.audio_fire)
	for voice: Dictionary in _fire_voices:
		var player: AudioStreamPlayer3D = voice["player"]
		var wanted: float = 1.0 if (int(voice["stand"]) >= 0 and int(voice["pending"]) < 0) else 0.0
		voice["level"] = move_toward(float(voice["level"]), wanted, delta * 1.6)
		var occluded: float = 1.0 if bool(voice.get("blocked", false)) else 0.0
		voice["occlusion"] = move_toward(float(voice["occlusion"]), occluded, delta * 3.0)
		if float(voice["level"]) <= 0.001:
			player.volume_db = SILENT_DB
			if int(voice["pending"]) >= 0:
				voice["stand"] = int(voice["pending"])
				voice["pending"] = -1
				player.global_position = _stands[int(voice["stand"])]
			continue
		var level_db: float = linear_to_db(maxf(float(voice["level"]), 0.0001))
		var target: float = float(voice["base_db"]) + group + level_db + OCCLUDED_DB * float(voice["occlusion"])
		player.volume_db = _faded_db(target)
		player.attenuation_filter_cutoff_hz = lerpf(OPEN_CUTOFF_HZ, OCCLUDED_CUTOFF_HZ, float(voice["occlusion"]))


func _update_creatures(delta: float, eye: Vector3) -> void:
	if _config.audio_creatures <= 0.001 or _level <= 0.001:
		return
	_next_creature -= delta
	if _pending_second_call >= 0.0:
		_pending_second_call -= delta
		if _pending_second_call < 0.0 and not _pending_second_clip.is_empty():
			_play_creature(_pending_second_clip, eye, true)
			_pending_second_clip = ""
	if _next_creature > 0.0:
		return
	_next_creature = _rng.randf_range(CREATURE_MIN_S, CREATURE_MAX_S)
	var roll: float = _rng.randf()
	var kind: String = "owl" if roll < 0.42 else ("crow" if roll < 0.82 else "bell")
	var clips: Array = ONE_SHOTS[kind]
	var clip: String = String(clips[_rng.randi() % clips.size()])
	if clip == _last_clip and clips.size() > 1:
		clip = String(clips[(clips.find(clip) + 1) % clips.size()])
	_last_clip = clip
	_play_creature(clip, eye, false)
	# A crow often answers itself.
	if kind == "crow" and _rng.randf() < 0.35:
		_pending_second_call = _rng.randf_range(1.2, 3.0)
		_pending_second_clip = String(clips[_rng.randi() % clips.size()])


func _play_creature(clip: String, eye: Vector3, nearby: bool) -> void:
	var stream: AudioStream = _stream(clip)
	if stream == null:
		return
	var player: AudioStreamPlayer3D = null
	for candidate: AudioStreamPlayer3D in _creature_voices:
		if not candidate.playing:
			player = candidate
			break
	if player == null:
		return
	var is_bell: bool = clip.begins_with("bell")
	var is_crow: bool = clip.begins_with("crow")
	var distance: float = _rng.randf_range(60.0, 120.0) if is_bell else (_rng.randf_range(35.0, 70.0) if not nearby else _rng.randf_range(28.0, 50.0))
	var azimuth: float = _rng.randf() * TAU
	var height: float = _rng.randf_range(9.0, 18.0) if is_crow else (_rng.randf_range(5.0, 12.0) if not is_bell else _rng.randf_range(4.0, 14.0))
	player.global_position = eye + Vector3(cos(azimuth) * distance, height, sin(azimuth) * distance)
	player.stream = stream
	var base_db: float = BELL_DB if is_bell else (CROW_DB if is_crow else OWL_DB)
	player.volume_db = base_db + _level_db(_config.audio_creatures)
	player.pitch_scale = _rng.randf_range(0.94, 1.06)
	player.play()
