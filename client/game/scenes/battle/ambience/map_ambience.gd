class_name MapAmbience
extends Node
## The sound of the map itself: a BED that plays under every battle and, on autumn maps only, a thin
## WIND layer on top of it. Neither is positional — nothing about the weather is at a place — so
## both are plain [AudioStreamPlayer]s and neither costs one of [BattleAudio]'s twenty 3-D voices.
##
## [b]REBUILT 2026-09-20, BY OWNER DECISION.[/b] The previous version of this file gave every theme
## its own authored ambience layer (summer / autumn / winter / night, ~2 MB each) mixed under the
## bed with a sidechain-ducked bus. The owner had all four deleted and asked for something much
## smaller: SUMMER plays only the bed, WINTER gets its own bed in place of a layer, and AUTUMN keeps
## a single gentle wind sound and nothing else. `assets/sfx/ambience/README.md` is the fuller
## account; this comment is the summary a reader of this file needs.
##
## [b]The bed is the original's, exactly, for SUMMER, AUTUMN and STORM.[/b] `BattlefieldModel.
## initSounds` plays one looping ambient per battle at half volume —
## `playSound(ambientSound, 0, 1000000, new SoundTransform(0.5))` (BattlefieldModel.as:594) — and
## the sound it reaches for by default is `default_ambient_sound`, which `resourceSound.json:73`
## resolves to `fon.mp3`. That file is [constant BED_FILE] and [constant BED_VOLUME_LINEAR] is that
## 0.5. The original's two overrides (a halloween skybox or a `_hw_` map swap in
## `halloween_sound_id`, BattlefieldModel.as:388-394) are [method is_halloween_map]: this build has
## no halloween THEME that every Halloween map shares (the Halloween 2016 night map stands under the
## WINTER theme), so the swap is keyed on the map itself - its id, or the Halloween preset of its
## <atmosphere> block (owner request of 2026-10-14: "halloween night map should have original tanki
## online halloween ambience sound").
##
## [b]WINTER is an owner departure, not the original's.[/b] There is no per-theme bed in either
## Tanki reference on this machine — see the class comment this replaced, or the README, for the
## proof — so there is nothing to port for a winter-specific bed either. [constant WINTER_BED_FILE]
## is the file the owner supplied directly (2026-09-20); it plays in place of [constant BED_FILE],
## not alongside it, and there is no separate winter layer.
##
## [b]The wind layer is authored, not ported[/b] — the same reason the old four layers were: no
## Tanki source on this machine has a wind sound of its own. `tools/make_ambience.ps1` synthesises
## [constant AUTUMN_WIND_FILE] from seeded noise, kept deliberately quiet at the owner's
## instruction ("not strong").
##
## [b]Night does not change any of this.[/b] The original plays the same ambient whatever the theme
## and whatever the time of day — `initSounds` reads no night flag — so [method apply]'s `night`
## parameter is accepted (battle.gd already has it to hand from [method BattleScreen.battle_night])
## but does nothing to the audio. A summer battle at night sounds like a summer battle.
##
## [b]Why the layer does not fight the bed.[/b] The layer is quiet broadband noise and the bed is
## music; a plain high-pass on the layer's own bus is enough to keep its low end out of the music's,
## which is all the mixing this needs now that only one theme ever has a layer at all. The louder,
## multi-theme layer this replaced needed an EQ dip and a sidechain compressor to stay out of the
## bed's way; a single quiet wind sound does not.

# --- What plays --------------------------------------------------------------------------------

## `default_ambient_sound` → `fon.mp3` (resourceSound.json:73), the bed for every theme except
## WINTER.
const BED_FILE: String = "res://assets/sfx/ambience/fon.mp3"
## The owner-supplied bed for WINTER, in place of [constant BED_FILE] (2026-09-20).
const WINTER_BED_FILE: String = "res://assets/sfx/ambience/winter.mp3"
const HALLOWEEN_BED_FILE: String = "res://assets/sfx/ambience/halloween.mp3"
## The `<map-settings ambience>` word that keeps [constant BED_FILE] on a map whatever its theme; any other word is the
## name of a bed in [constant AMBIENCE_FOLDER] (bed_path()).
const AMBIENCE_DEFAULT: String = "default"
const AMBIENCE_FOLDER: String = "res://assets/sfx/ambience"
## `new SoundTransform(0.5)` (BattlefieldModel.as:594). Applies to whichever bed is playing.
const BED_VOLUME_LINEAR: float = 0.5

## The one layer this build has: a wind sound, authored by `tools/make_ambience.ps1`, that plays
## under AUTUMN only.
const AUTUMN_WIND_FILE: String = "res://assets/sfx/ambience/wind.wav"
## Kept low because the owner asked for "not strong" — the wav is already generated quiet (peak
## 0.14 of full scale), and this trims it further rather than being where the quietness comes from.
const LAYER_VOLUME_DB: float = -6.0

# --- The two buses -------------------------------------------------------------------------------

## The bed's bus and the layer's bus. The bed sends to Master: fon.mp3 and winter.mp3 are the map's
## general ambience, governed only by the master volume (SettingsStore.set_master_volume()). The layer
## is the autumn wind, a weather sound, so it sends to the Weather bus (SettingsStore.WEATHER_BUS_NAME,
## the settings' Weather sound slider — SettingsStore.set_weather_volume()), which sends to Master.
const MUSIC_BUS: String = "Ambience Bed"
const LAYER_BUS: String = "Ambience Layer"
## Below this the layer is only rumble, and rumble is what would compete with the bed's own bass.
const LAYER_HIGHPASS_HZ: float = 140.0

# --- Fades -------------------------------------------------------------------------------------------

const FADE_IN_S: float = 2.5
const FADE_OUT_S: float = 1.2
const SILENT_DB: float = -80.0
## Below this a fade is finished as far as anyone can hear (the same line [StormWeather] draws).
const MIN_AUDIBLE_LINEAR: float = 0.0001

@onready var _bed: AudioStreamPlayer = %Bed
@onready var _layer: AudioStreamPlayer = %Layer

## The streams, loaded once each and kept for the battle's life.
var _streams: Dictionary = {}
## The running fade of each player, so a second call interrupts the first instead of racing it, and
## so [method _exit_tree] can end every one of them. A tween left running on a freed node keeps both
## alive past the scene, which shows up as a leaked instance at exit rather than as anything audible.
var _fades: Dictionary = {}
## Which bed file is currently playing, so a repeated [method apply] with the same theme does not
## restart it.
var _current_bed_path: String = ""
## What [method apply] last settled the layer on ("" for no layer), same idea as the bed.
var _current_layer_path: String = ""
var _active: bool = false


func _ready() -> void:
	_build_buses()
	_bed.bus = MUSIC_BUS
	_layer.bus = LAYER_BUS
	_bed.volume_db = SILENT_DB
	_layer.volume_db = SILENT_DB


## Leaving a battle frees this screen, and [method stop]'s fade rarely gets to finish before that
## happens — so the voices are still running when the node goes. A playing [AudioStreamPlayer] is a
## live reference to its stream from inside the audio server, which outlives the node and is
## reported as `Resource still in use at exit` if the process is quitting at the same moment. One
## line here is the whole of it, and it costs nothing when the fade DID finish.
func _exit_tree() -> void:
	_kill_fade(_bed)
	_kill_fade(_layer)
	_bed.stop()
	_layer.stop()


## Starts the bed [param theme] asks for and, on AUTUMN, the wind layer, fading both up. Calling it
## again with the same theme is free; calling it with another swaps whichever of the two changed.
## [param night] is accepted and not used — see the class comment.
func apply(theme: String, _night: bool, halloween_map: bool = false, ambience: String = "") -> void:
	_active = true
	_start_bed(bed_path(theme, halloween_map, ambience))
	var wanted_layer: String = layer_path(theme)
	if wanted_layer == _current_layer_path and (_layer.playing or wanted_layer.is_empty()):
		return
	_current_layer_path = wanted_layer
	_swap_layer(wanted_layer)


## Fades everything out and stops it. Safe to call when nothing is playing.
func stop() -> void:
	if not _active:
		return
	_active = false
	_current_bed_path = ""
	_current_layer_path = ""
	_fade_to(_bed, SILENT_DB, FADE_OUT_S, true)
	_fade_to(_layer, SILENT_DB, FADE_OUT_S, true)


## Which bed file [param theme] plays: [constant HALLOWEEN_BED_FILE] for HALLOWEEN and for a map
## that [method is_halloween_map] names ([param halloween_map]), [constant WINTER_BED_FILE] for
## WINTER, [constant BED_FILE] for everything else. Static so the check tool can assert the table
## without building the node.
static func bed_path(theme: String, halloween_map: bool = false, ambience: String = "") -> String:
	# <map-settings ambience>: "default" keeps the plain bed whatever the theme; any other word names a bed of its own in
	# the ambience folder (`christmas` → christmas.mp3: the Christmas map's own sound in place of the WINTER snowfall bed,
	# owner request of 2026-11-02). A word with no file behind it falls through to the theme's bed.
	var word: String = ambience.strip_edges().to_lower()
	if word == AMBIENCE_DEFAULT:
		return BED_FILE
	if word.is_valid_filename() and not word.is_empty():
		var own: String = AMBIENCE_FOLDER.path_join(word + ".mp3")
		if ResourceLoader.exists(own):
			return own
	if halloween_map or MapEnvironment.normalize_theme(theme) == MapEnvironment.THEME_HALLOWEEN:
		return HALLOWEEN_BED_FILE
	return WINTER_BED_FILE if MapEnvironment.normalize_theme(theme) == MapEnvironment.THEME_WINTER else BED_FILE


## Whether [param map_id] / [param atmosphere] (MapData.atmosphere, the map XML's <atmosphere> block)
## is a map that plays the Halloween bed whatever its theme: the original's rule (a `_hw_` map id,
## BattlefieldModel.as:388-394), a map named for Halloween, or a map whose atmosphere block carries
## one of [constant AtmosphereConfig.PRESETS] - both presets are the Halloween 2016 look, the second
## one being its night variant. Static so battle.gd and the check tool share the one rule.
static func is_halloween_map(map_id: String, atmosphere: Dictionary) -> bool:
	var id: String = map_id.strip_edges().to_lower()
	if id.contains("_hw_") or id.contains("halloween"):
		return true
	if atmosphere.is_empty():
		return false
	var attrs: Variant = atmosphere.get("attrs", {})
	if not (attrs is Dictionary):
		return false
	var preset: String = String((attrs as Dictionary).get("preset", AtmosphereConfig.PRESET_HALLOWEEN)).strip_edges().to_lower()
	return AtmosphereConfig.PRESETS.has(preset)


## Which layer [param theme] plays: [constant AUTUMN_WIND_FILE] for AUTUMN, "" for everything else
## (SUMMER, WINTER, STORM all have none). Static for the same reason as [method bed_path].
static func layer_path(theme: String) -> String:
	if MapEnvironment.normalize_theme(theme) == MapEnvironment.THEME_AUTUMN:
		return AUTUMN_WIND_FILE
	return ""


## What the battle is playing right now, for tools/battle_check.gd and the debug overlay:
## `bed=<file> layer=<file|none>`.
func describe() -> String:
	return "bed=%s (%s, %.1f dB) layer=%s (%s, %.1f dB)" % [
		_current_bed_path.get_file() if not _current_bed_path.is_empty() else BED_FILE.get_file(),
		"playing" if _bed.playing else "stopped", _bed.volume_db,
		_current_layer_path.get_file() if not _current_layer_path.is_empty() else "none",
		"playing" if _layer.playing else "stopped", _layer.volume_db]


# --- Playing -------------------------------------------------------------------------------------


func _start_bed(path: String) -> void:
	if path == _current_bed_path and _bed.playing:
		_fade_to(_bed, linear_to_db(BED_VOLUME_LINEAR), FADE_IN_S)
		return
	var stream: AudioStream = _stream(path)
	if stream == null:
		return
	_current_bed_path = path
	_bed.stream = stream
	_bed.volume_db = SILENT_DB
	_bed.play()
	_fade_to(_bed, linear_to_db(BED_VOLUME_LINEAR), FADE_IN_S)


func _swap_layer(path: String) -> void:
	if path.is_empty():
		if _layer.playing:
			_fade_to(_layer, SILENT_DB, FADE_OUT_S, true)
		return
	var stream: AudioStream = _stream(path)
	if stream == null:
		return
	_layer.stream = stream
	_layer.volume_db = SILENT_DB
	_layer.play()
	_fade_to(_layer, LAYER_VOLUME_DB, FADE_IN_S)


## Rides [param player] to [param target_db] over [param seconds], replacing whatever fade it was
## already running, and stops it at the end when [param then_stop].
func _fade_to(player: AudioStreamPlayer, target_db: float, seconds: float, then_stop: bool = false) -> void:
	_kill_fade(player)
	var tween: Tween = create_tween()
	tween.tween_property(player, "volume_db", target_db, seconds)
	if then_stop:
		tween.tween_callback(player.stop)
	_fades[player] = tween


func _kill_fade(player: AudioStreamPlayer) -> void:
	var tween: Tween = _fades.get(player) as Tween
	if tween != null and tween.is_valid():
		tween.kill()
	_fades.erase(player)


## One stream, loaded once. An MP3 has to be told to loop in code (the importer's `loop` flag is not
## set on either bed file); a WAV carries its loop in its own `smpl` chunk, which the importer reads
## under its default "Detect From WAV" mode, so nothing is written back onto it here.
func _stream(path: String) -> AudioStream:
	if _streams.has(path):
		return _streams[path]
	var stream: AudioStream = null
	if ResourceLoader.exists(path):
		stream = ResourceLoader.load(path) as AudioStream
	if stream == null:
		push_warning("MapAmbience: %s is not in the project — that part of the ambience is silent." % path)
	elif stream is AudioStreamMP3:
		# `playSound(..., 0, 1000000, ...)` (BattlefieldModel.as:594) is a loop that outlives any
		# battle. Duplicated first so the flag is this scene's and not the import cache's.
		stream = stream.duplicate() as AudioStream
		(stream as AudioStreamMP3).loop = true
	_streams[path] = stream
	return stream


# --- The buses ---------------------------------------------------------------------------------------


## Builds [constant MUSIC_BUS] under Master and [constant LAYER_BUS] under the Weather bus if they
## are not there yet, with the layer's high-pass on it. Idempotent: a second battle in the same
## process finds them already built and changes nothing.
##
## The Weather bus is made sure of FIRST, and the layer bus must sit at a higher index than it:
## Godot mixes a bus whose send target has an equal or higher index straight into Master, so a layer
## bus in front of Weather would ignore the Weather sound slider (SettingsStore.ensure_weather_bus()
## has the measurement). SettingsStore builds Weather at startup, so the layer normally lands behind
## it anyway; if it is ever found in front, it is moved to the end of the list.
func _build_buses() -> void:
	var weather: int = SettingsStore.ensure_weather_bus()
	var music: int = _ensure_bus(MUSIC_BUS, SettingsStore.MASTER_BUS_NAME)
	var layer: int = _ensure_bus(LAYER_BUS, SettingsStore.WEATHER_BUS_NAME)
	if layer < 0 or music < 0 or weather < 0:
		return
	# Weather's index is read again: a bus created in front of it shifts it, so the one taken above
	# can be stale by now.
	if layer < AudioServer.get_bus_index(SettingsStore.WEATHER_BUS_NAME):
		AudioServer.move_bus(layer, -1)
		layer = AudioServer.get_bus_index(LAYER_BUS)
	if AudioServer.get_bus_effect_count(layer) > 0:
		return
	var highpass: AudioEffectFilter = AudioEffectHighPassFilter.new()
	highpass.cutoff_hz = LAYER_HIGHPASS_HZ
	AudioServer.add_bus_effect(layer, highpass)


## The index of bus [param bus_name], adding it if it is missing; its send is set to
## [param send_to] every call, so a bus an older build left sending elsewhere is corrected. −1 only if
## the server refused to grow, which cannot happen in practice and is handled rather than asserted.
static func _ensure_bus(bus_name: String, send_to: String) -> int:
	var index: int = AudioServer.get_bus_index(bus_name)
	if index < 0:
		AudioServer.add_bus()
		index = AudioServer.bus_count - 1
		if index < 0:
			return -1
		AudioServer.set_bus_name(index, bus_name)
	AudioServer.set_bus_send(index, send_to)
	return index
