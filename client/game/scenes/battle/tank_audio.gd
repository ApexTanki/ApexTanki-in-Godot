class_name TankAudio
extends Node3D
## A tank's own sounds: the three-clip engine and the turret whine (docs/BATTLE_AUDIO_SPEC.md §2).
##
## This is `alternativa.tanks.sfx.EngineSounds` and `alternativa.tanks.sfx.TankSounds` together,
## because in the original they are one object hung off `TankData.sounds` and registered with the
## global `SoundManager` as a single `ISound3DEffect`.
##
## [b]A tank owns exactly four sounds and nothing else.[/b] Verified across the whole reference
## client: there is no track sound (`alternativa/tanks/vehicles/` contains no audio code at all), no
## damage or hit sound (those belong to the weapons), and no death sound of its own — the explosion
## is fired by `BattlefieldModel.killTank` (`:1170-1175`), not by the tank.
##
##   idle          `engineidle_sound`  -> engineidle.mp3   baseVolume 2    EngineSounds.as:34
##   accelerating  `startmoving_sound` -> startmoving.mp3  baseVolume 1    EngineSounds.as:35
##   moving        `move_sound`        -> move.mp3         baseVolume 1    EngineSounds.as:36
##   turret        `turret_sound`      -> turret.mp3       baseVolume 0.5  TankSounds.as:27
##
## The resource-name-to-file mapping is `resourceserver-main/manifests/resourceSound.json:205-218`
## and the names are `TankModel.createTankSounds` (`TankModel.as:1834-1842`). All four files sit at
## the root of the resource server, which is this project's `[game] weapons/data_folder`, so
## [WeaponAssets.sound] reads the originals themselves rather than a copy.
##
## [b]There is no crossfade and there is no pitch change.[/b] This is the single most important fact
## in the system and the easiest thing to get wrong. Two clips are never heard together: a transition
## ramps the CURRENTLY PLAYING clip's linear volume down at a fixed 0.001 per millisecond until it
## crosses a per-transition threshold, then hard-cuts to the idle clip at a fixed new volume
## (`EngineSounds.update`, `:39-67`). Flash's `SoundTransform` has only `volume` and `pan`; nothing
## anywhere touches a playback rate.
##
## [b]The state is chosen by the control bits alone[/b] — never by speed, throttle magnitude, turn
## rate or RPM. `TankModel.setControlState` (`:1769-1814`) is the only chooser and it is three lines:
## movement beats turning beats idle, and the SIGN of the movement is discarded, so reversing sounds
## exactly like driving forward. A tank pinned against a wall with the key held roars; a tank
## coasting at 30 m/s with the key released idles.
##
## [b]Where this port follows the ORIGINAL client rather than the TankiVerse fork.[/b] The fork
## (`client-main`) has three regressions against `client-to-original`, all of them audible, and the
## owner's instruction is that the game should sound like the original:
##
##   1. `setIdleMode` is missing the original's `currentSound3D != idleSound3D` guard
##      (`client-to-original/.../EngineSounds.as:83-87`), so a TURNING -> IDLE transition fades the
##      idle clip against itself for 2.8 s. [method _set_idle_mode] keeps the guard.
##   2. The accelerating -> moving handoff is deferred a frame in the fork and costs a gap; the
##      original switches inside the completion handler and starts the moving clip 80 ms in, past the
##      MP3 encoder padding (`MP3_BEGINNING_GAP = 80`, `client-to-original/.../EngineSounds.as:22, :162`).
##      [constant MP3_BEGINNING_GAP_MS] is that 80 ms — and the original starts the idle loop the same
##      way, from silence (`:79`) and after a fade (`:55`); only the acceleration clip plays from 0.
##   3. The fork's turret whine does not loop — `play(100, 0)` and then silence. The original plays a
##      6.818 s intro and then loops the tail from 3000 ms forever
##      (`client-to-original/.../TankSoundEffects.as:91-97`). [constant TURRET_LOOP_OFFSET_MS] is that.
##
## A fourth fork bug is not reproduced either: `TankSounds.destroy()` stops the clips without setting
## `_enabled = false`, so in the fork a tank is silent after its first death until the player presses
## a movement key. `Tank.kill()` in the original disables first and then removes
## (`client-to-original/.../Tank.as:390-393`); [method set_enabled] does the same.
##
## The node follows its tank, which makes both voices `MobileSound3DEffect`s in the original's terms:
## `TankSounds.play` reads `tank.state.pos` every frame (`:88-102`) — the PHYSICS body origin, not
## the interpolated render position and not the turret mount.
##
## [b]The voice budget talks back.[/b] `SoundManager` switches the whole `TankSoundEffects` off while the
## tank's two slots do not fit and on again when they do (client-to-original `TankSoundEffects.as:141-172`):
## off is `setSilentMode` plus the whine stopped; on re-applies the commanded mode FROM SILENCE. The engine
## voice therefore stays registered through it all — it is what holds the tank's two slots — and tells
## this node through [signal BattleAudio.Voice.audibility_changed] ([method _on_engine_audibility_changed]);
## the whine shares the engine's slots ([member BattleAudio.Voice._sibling]).

## `EngineSounds` mode constants (`sfx/EngineSounds.as:11-15`), values and all. SILENT is the state a
## tank is in before it joins the sound manager and after it dies.
enum Mode {
	SILENT = 0,
	IDLE = 1,
	ACCELERATING = 2,
	MOVING = 3,
	TURNING = 4,
}

## `EngineSounds.fadeSpeed = 0.001` per millisecond (`:24`) — one full unit of linear volume per
## second. The ONLY rate in the system.
const FADE_PER_SECOND: float = 1.0
## Where a fade into IDLE stops and the hard cut happens — `EngineSounds.as:92`.
const FADE_LIMIT_IDLE: float = 0.2
## ...and into TURNING — `EngineSounds.as:130`. Higher, so the cut comes sooner: (1 − 0.6) / 0.001 =
## 400 ms against the idle transition's 800 ms.
const FADE_LIMIT_TURNING: float = 0.6

## The runtime volume the idle clip is given when it starts from silence — client-to-original
## `EngineSounds.as:78`.
const IDLE_VOLUME_FROM_SILENT: float = 1.0
## ...when a fade lands on it and the commanded mode is IDLE — `EngineSounds.as:54`.
const IDLE_VOLUME_SETTLED: float = 2.0
## ...and when the commanded mode is TURNING, whether it was reached by a fade (`:54`) or directly
## from IDLE (`:119`) — and it stays there when the turn key is released over the idle clip (`:71-91`
## leaves the volume alone). With the idle clip's baseVolume of 2 that is an effective 6: the clip is
## 16 dB quieter than the moving one (docs/BATTLE_AUDIO_SPEC.md §1), and ×6 is what brings it level.
const IDLE_VOLUME_TURNING: float = 3.0

## `Sound3D.create(idleSound, 1000, 5000, 5, 2)` — `EngineSounds.as:34`. The engine clips all sit on
## the default curve; only the base volumes differ.
const ENGINE_IDLE_BASE_VOLUME: float = 2.0
## `EngineSounds.as:35-36`: both the acceleration and the moving clip.
const ENGINE_DRIVE_BASE_VOLUME: float = 1.0

## `Sound3D.create(turretSound, 500, 2000, 5, 0.5)` — `TankSounds.as:27`. Its own curve, and a much
## steeper one: full volume only to 5 m, down to 0.2 by 20 m, where the engine is still at 0.586.
const TURRET_NEAR_METRES: float = 5.0
const TURRET_FAR_METRES: float = 20.0
const TURRET_DELIMITER: float = 5.0
const TURRET_BASE_VOLUME: float = 0.5
## `turretSound.play(100, 0)` (`TankSounds.as:76`): the whine starts 100 ms in, past the clip's
## silent head.
const TURRET_START_MS: float = 100.0
## ...and the original then loops it from 3000 ms — `client-to-original/.../TankSoundEffects.as:95`
## (`this.turretSound.play(3000, 9999)`). A 3.818 s loop body on a 6.818 s clip.
const TURRET_LOOP_OFFSET_MS: float = 3000.0

## `EngineSounds.MP3_BEGINNING_GAP = 80` ms — `client-to-original/.../EngineSounds.as:22`. The
## original starts both loops this far in — `play(MP3_BEGINNING_GAP, n)` for the idle loop from silence
## (`:79`) and after a fade (`:55`) and for the moving loop (`:162`) — and Flash's `play(startTime, loops)`
## returns to `startTime` on every repeat, so the encoder padding at the head of the file is never heard.
const MP3_BEGINNING_GAP_MS: float = 80.0

## `TankSounds.numSounds = 2` (`:113`). The manager budgets two slots for a tank whether or not both
## clips are sounding, so at most ten tanks can be audible at once. The engine voice carries both;
## the turret voice declares nothing, because it is the second of this pair and not a third slot.
const TANK_SLOT_COST: int = 2

## Where the four clips live below the resource-server root — `resourceSound.json:205-218`.
const IDLE_SOUND_FILE: String = "engineidle.mp3"
const ACCELERATION_SOUND_FILE: String = "startmoving.mp3"
const MOVING_SOUND_FILE: String = "move.mp3"
const TURRET_SOUND_FILE: String = "turret.mp3"

var _idle_stream: AudioStream = null
var _acceleration_stream: AudioStream = null
var _moving_stream: AudioStream = null
var _turret_stream: AudioStream = null

## `EngineSounds.mode` (`:17`), which starts SILENT.
var _mode: int = Mode.SILENT
## `TankSounds._engineMode` (`:19`): the mode the OWNER last commanded, cached so it can be re-applied
## when the tank comes back into the voice budget. It starts IDLE and is never MOVING — which is why
## a tank that fell out of earshot while rolling comes back by replaying the acceleration clip.
var _commanded_mode: int = Mode.IDLE
## `TankSounds._enabled` (`:20`), false until the tank joins the field.
var _enabled: bool = false
## The other half of `TankSoundEffects._enabled`: whether the tank's two slots are inside the voice budget
## this frame (`SoundManager.processEffectsInActiveRange` sets it every frame, client-to-original
## SoundManager.as:165-175). While it is false the commands are only remembered, as the original's
## `setIdleMode` & co. do while `_enabled` is false (TankSoundEffects.as:33-58).
var _in_budget: bool = true
## `TankSoundEffects._turretSoundEnabled` (`:25`): [method set_turret_sound_enabled]. `Tank.spawn` sets it
## (Tank.as:381), and a spawn is the only way a tank starts making sound, so it starts true here.
var _turret_sound_enabled: bool = true

## The single live engine voice. `EngineSounds` holds three `Sound3D`s and swaps which one is
## `currentSound3D`; here one voice is rebuilt, because a Godot player owns its stream.
var _engine_voice: BattleAudio.Voice = null
## Which clip [member _engine_voice] is playing, so a re-command can be recognised as a no-op.
var _engine_clip: int = Mode.SILENT
## `EngineSounds.fading` (`:22`) and `fadeLimit` (`:25`).
var _fading: bool = false
var _fade_limit: float = 1.0
## The runtime volume of the engine's current clip while it has no voice: what the original's stopped
## `currentSound3D.volume` still holds (1 when first made, Sound3D.as:100), which a fade from silence ramps.
var _silent_volume: float = 1.0

var _turret_voice: BattleAudio.Voice = null
## `TankSounds.turretSoundPlaying` (`:18`).
var _turret_playing: bool = false


## Builds the tank's sounds under [param tank], or null when the resource-server folder has none of
## them. Returns a node that has ALREADY been added as a child, because it has to follow the tank.
static func create(tank: Node3D) -> TankAudio:
	if tank == null:
		return null
	var audio: TankAudio = TankAudio.new()
	audio.name = "TankAudio"
	audio._idle_stream = WeaponAssets.sound(IDLE_SOUND_FILE)
	audio._acceleration_stream = WeaponAssets.sound(ACCELERATION_SOUND_FILE)
	audio._moving_stream = WeaponAssets.sound(MOVING_SOUND_FILE)
	audio._turret_stream = WeaponAssets.sound(TURRET_SOUND_FILE)
	if audio._idle_stream == null and audio._moving_stream == null:
		# No engine art on this machine. WeaponAssets has already warned once per missing path; a
		# second warning here would be noise, and a silent tank is better than a broken one.
		return null
	# Driven per rendered frame off the camera distance, so it must not also be interpolated between
	# physics ticks.
	audio.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	tank.add_child(audio)
	return audio


func _process(delta: float) -> void:
	# `EngineSounds.update` (`:39-67`). The distance and the pan are BattleAudio's job; the only thing
	# this has to do per frame is run the fade.
	if _mode == Mode.SILENT or not _enabled:
		return
	if _engine_clip != Mode.SILENT and (_engine_voice == null or not is_instance_valid(_engine_voice)
			or _engine_voice.is_queued_for_deletion()):
		# Nothing but this node frees the engine voice; if something else ever does (a field clearing its
		# children), a tank left in a sounding mode with no voice would stay mute until its driver pressed a
		# key — the silent-forever bug. It is silence, so it is treated as silence: the commanded mode is
		# re-applied from SILENT, as `TankSoundEffects.updateSounds` does (:150-172).
		_engine_voice = null
		_engine_clip = Mode.SILENT
		_mode = Mode.SILENT
		_fading = false
		_apply_commanded_mode()
		return
	if not _fading:
		return
	# With no voice at all — a turn commanded from silence, say a respawn with the key held
	# (EngineSounds.as:122-126) — the ramp runs on the stopped clip's last volume, as the original's
	# `currentSound3D.volume` does.
	var voiced: bool = _engine_voice != null and is_instance_valid(_engine_voice)
	var level: float = (_engine_voice.get_runtime_volume() if voiced else _silent_volume) \
		- FADE_PER_SECOND * delta
	if voiced:
		_engine_voice.set_runtime_volume(level)
	else:
		_silent_volume = level
	# `if (currentSound3D.volume < fadeLimit)` — the test is after the subtraction, so the ramp
	# always overshoots by up to one frame, exactly as the original's does.
	if level >= _fade_limit:
		return
	_fading = false
	# The hard cut: stop whatever was fading and start the idle clip at its settled volume.
	_start_engine_clip(Mode.IDLE,
		IDLE_VOLUME_TURNING if _mode == Mode.TURNING else IDLE_VOLUME_SETTLED)


# --- What the tank commands ------------------------------------------------------------------------


## The tank's control state this frame, as `TankModel.setControlState` reads it (`:1769-1814`):
## [param move_dir] is `(FORWARD ? 1 : 0) − (BACK ? 1 : 0)` and [param turn_dir] is
## `(LEFT ? 1 : 0) − (RIGHT ? 1 : 0)`. Only their being non-zero matters, and movement beats turning
## beats idle.
func set_drive_state(move_dir: int, turn_dir: int) -> void:
	if move_dir != 0:
		_command(Mode.ACCELERATING)
	elif turn_dir != 0:
		_command(Mode.TURNING)
	else:
		_command(Mode.IDLE)


## The turret whine, on for exactly as long as the turret is turning —
## `DefaultTurretController.rotateTurret` ends with
## `sounds.playTurretSound(tank.turretTurnSpeed != 0)` (`:118`). There is no coast-down in the
## original: `stopTurret()` snaps the speed to zero the frame the key is released, so this is
## strictly key-gated.
func set_turret_turning(turning: bool) -> void:
	# Disabling the tank clears _enabled before stopping its voices. Stopping
	# must still work in that state, or a death during a turn leaves this loop alive.
	# `if (turning && _turretSoundEnabled)` (TankSoundEffects.as:70): a muted turret stays silent while it turns.
	if turning and (not _enabled or not _turret_sound_enabled):
		return
	if turning:
		if _turret_playing:
			return
		_turret_playing = true
		_start_turret_voice()
		return
	if not _turret_playing:
		return
	_turret_playing = false
	_free_turret_voice()


## `Tank.enableTurretSound` → `TankSoundEffects.set turretSoundEnabled` (client-to-original Tank.as:370-373,
## TankSoundEffects.as:99-109). Off stops the whine at once and keeps a turning turret silent; on lets the next
## frame's [method set_turret_turning] start it again, from 100 ms as always (`playTurretSound`, `:65-80`). The
## local shaft turns it off for its whole aiming mode (ShaftWeapon.as:226, :606; client-main
## TargetingController.as:128, :139) — the whine of a turret being aimed through a scope is never heard.
func set_turret_sound_enabled(enabled: bool) -> void:
	if _turret_sound_enabled == enabled:
		return
	_turret_sound_enabled = enabled
	if not enabled and _turret_playing:
		_turret_playing = false
		_free_turret_voice()


func is_turret_sound_enabled() -> bool:
	return _turret_sound_enabled


## `TankSounds.set enabled` (`:119-127`). True when the tank joins the battlefield — the idle loop
## starts the moment it does, which is `SoundManager.addEffect` setting `enabled = true` on insertion
## (`:73-82`). False on death, and it must be set BEFORE the tank is removed: that is the ordering
## `Tank.kill()` uses in the original (`client-to-original/.../Tank.as:390-393`) and the one the fork
## gets wrong, leaving a respawned tank mute.
func set_enabled(enabled: bool) -> void:
	if _enabled == enabled:
		return
	_enabled = enabled
	if not enabled:
		# `TankModel.kill` clears the control bits at `:810` while `tankData.enabled` is STILL true —
		# so the commanded mode really does land on IDLE — and only disables at `:812`. Doing it here
		# rather than in the caller is what stops a tank that died mid-turn from coming back turning.
		_commanded_mode = Mode.IDLE
		_set_silent_mode()
		# ...and `removeEffect` (client-to-original Tank.as:393): the tank leaves the budget too. A tank that was
		# already silent because the budget had dropped it still held its stopped voice (and its two slots).
		_free_engine_voice()
		set_turret_turning(false)
		return
	# `SoundManager.addEffect` sets `enabled = true` (client-to-original SoundManager.as:87-95), and
	# `Tank.spawn` turns the whine back on (Tank.as:375-386).
	_in_budget = true
	_turret_sound_enabled = true
	_apply_commanded_mode()


## `TankSoundEffects.updateSounds` with `_enabled` true (`:150-166`): re-apply the cached command from
## wherever the engine is. `_commanded_mode` is never MOVING, so a tank that was rolling replays the
## acceleration clip from the top — the original does exactly this.
func _apply_commanded_mode() -> void:
	match _commanded_mode:
		Mode.ACCELERATING, Mode.MOVING:
			_set_acceleration_mode()
		Mode.TURNING:
			_set_turning_mode()
		_:
			_set_idle_mode()


## The engine voice fell out of the voice budget (false) or came back into it (true) — `SoundManager`
## setting `TankSoundEffects.enabled` (client-to-original SoundManager.as:165-175, TankSoundEffects.as:141-172).
## Out: `setSilentMode`, the whine stopped with it ([member BattleAudio.Voice._sibling]) — but the voice itself
## stays registered, stopped, because it is what holds the tank's two slots (`numSounds = 2`, `:131-134`); a tank
## with no voice could never be ranked back in. Back: the commanded mode is re-applied from SILENT — the idle loop
## at runtime 1 (EngineSounds.as:75-79), the acceleration clip from its first sample (`:93-109`), or, turning, a
## fade of the stopped clip down to 0.6 in silence and then the idle loop at 3 (`:111-129`, `:46-56`).
func _on_engine_audibility_changed(audible: bool) -> void:
	if not _enabled or audible == _in_budget:
		return
	_in_budget = audible
	if not audible:
		_mode = Mode.SILENT
		_fading = false
		return
	_apply_commanded_mode()


func is_enabled() -> bool:
	return _enabled


## Which clip is sounding, for the audio check to assert on.
func get_mode() -> int:
	return _mode


func is_turret_sounding() -> bool:
	return _turret_playing


# --- The state machine -----------------------------------------------------------------------------


func _command(mode: int) -> void:
	_commanded_mode = mode
	if not _enabled or not _in_budget:
		return
	match mode:
		Mode.ACCELERATING:
			_set_acceleration_mode()
		Mode.TURNING:
			_set_turning_mode()
		_:
			_set_idle_mode()


## `EngineSounds.setIdleMode` (`:77-95`), WITH the original's guard — see the class comment.
func _set_idle_mode() -> void:
	if _mode == Mode.IDLE:
		return
	if _mode == Mode.SILENT:
		_mode = Mode.IDLE
		_start_engine_clip(Mode.IDLE, IDLE_VOLUME_FROM_SILENT)
		return
	# `if (this.currentSound3D != this.idleSound3D)` (client-to-original EngineSounds.as:83-87) — without it,
	# a TURNING -> IDLE transition ramps the idle clip against itself for 2.8 s and then restarts it. With the
	# idle clip current the original touches nothing, so a tank that stops turning goes on idling at 3.
	if _engine_clip != Mode.IDLE:
		_fading = true
		_fade_limit = FADE_LIMIT_IDLE
	_mode = Mode.IDLE


## `EngineSounds.setAccelerationMode` (`:96-112`). Re-pressing while already rolling is a no-op, and
## the cut is hard — no fade out of whatever was playing.
func _set_acceleration_mode() -> void:
	if _mode == Mode.ACCELERATING or _mode == Mode.MOVING:
		return
	_fading = false
	_mode = Mode.ACCELERATING
	# One shot. When it ends, `soundComplete` hands over to the moving loop.
	_start_engine_clip(Mode.ACCELERATING, 1.0)


## `EngineSounds.setTurningMode` (`:113-132`). From IDLE this is not a transition at all — the
## already-looping idle clip's volume jumps to 3 in one frame, with no restart.
func _set_turning_mode() -> void:
	if _mode == Mode.TURNING:
		return
	if _mode == Mode.IDLE:
		if not _fading and _engine_voice != null and is_instance_valid(_engine_voice):
			_engine_voice.set_runtime_volume(IDLE_VOLUME_TURNING)
	else:
		_fading = true
	_fade_limit = FADE_LIMIT_TURNING
	_mode = Mode.TURNING


## `EngineSounds.setSilentMode` (`:68-76`). Instant, no fade.
func _set_silent_mode() -> void:
	if _mode == Mode.SILENT:
		return
	_mode = Mode.SILENT
	_fading = false
	_free_engine_voice()


## `EngineSounds.soundComplete` (`:152-162`): the acceleration clip ran out. The original checks that
## the mode is still ACCELERATING — a player who let go during the 4.384 s clip is already fading
## into IDLE and must not be handed the moving loop.
func _on_acceleration_finished() -> void:
	if _mode != Mode.ACCELERATING:
		return
	_mode = Mode.MOVING
	# `movingSound3D.volume = accelerationSound3D.volume` (`:160`) — the 1 carries across.
	var carried: float = 1.0
	if _engine_voice != null and is_instance_valid(_engine_voice):
		carried = _engine_voice.get_runtime_volume()
	_start_engine_clip(Mode.MOVING, carried)


# --- Voices ------------------------------------------------------------------------------------------


## Stops whatever the engine was playing and starts [param clip] at [param volume]. This is the
## "hard cut" every transition ends in; [Sound3D.play] stops the existing channel first (`:166-173`),
## so a restart never overlaps itself.
func _start_engine_clip(clip: int, volume: float) -> void:
	_free_engine_voice()
	var stream: AudioStream = _stream_for_clip(clip)
	if stream == null:
		_engine_clip = Mode.SILENT
		return
	# Only the acceleration clip is a one-shot; the idle and moving clips loop for as long as the tank
	# holds them. Both loops start past the MP3 padding and return there on every repeat —
	# `play(MP3_BEGINNING_GAP, 1000)` / `(…, 10000)` (client-to-original EngineSounds.as:55, :79, :162) —
	# and the acceleration clip plays from its first sample (`play(0, 0)`, `:104`).
	var loops: bool = clip != Mode.ACCELERATING
	var seek: float = 0.0 if clip == Mode.ACCELERATING else MP3_BEGINNING_GAP_MS
	# Every engine clip is kept through a budget drop (`persistent`), the one-shot acceleration clip too:
	# the voice holds the tank's two slots, and this node restarts the engine when it fits again
	# ([method _on_engine_audibility_changed]). A one-shot left to free itself took the tank's sound with it.
	_engine_voice = BattleAudio.play(self, stream, global_position,
		ENGINE_IDLE_BASE_VOLUME if clip == Mode.IDLE else ENGINE_DRIVE_BASE_VOLUME,
		BattleAudio.NEAR_RADIUS_METRES, BattleAudio.FAR_RADIUS_METRES, BattleAudio.FAR_DELIMITER,
		0.0, seek, self, loops, seek, TANK_SLOT_COST, true)
	_engine_clip = clip
	_link_turret_voice()
	if _engine_voice == null:
		return
	_engine_voice.name = "Engine"
	_engine_voice._owner_restarts = true
	_engine_voice.audibility_changed.connect(_on_engine_audibility_changed)
	_engine_voice.set_runtime_volume(volume)
	if clip == Mode.ACCELERATING:
		_engine_voice.finished.connect(_on_acceleration_finished)


func _stream_for_clip(clip: int) -> AudioStream:
	match clip:
		Mode.ACCELERATING:
			return _acceleration_stream
		Mode.MOVING:
			return _moving_stream
		_:
			return _idle_stream


## `TankSounds.playTurretSound(true)` (`:65-80`) plus the original's loop (see the class comment):
## a 6.818 s intro from 100 ms in, then the 3000 ms tail forever.
func _start_turret_voice() -> void:
	_free_turret_voice()
	if _turret_stream == null:
		return
	_turret_voice = BattleAudio.play(self, _turret_stream, global_position,
		TURRET_BASE_VOLUME, TURRET_NEAR_METRES, TURRET_FAR_METRES, TURRET_DELIMITER,
		0.0, TURRET_START_MS, self, true, TURRET_LOOP_OFFSET_MS, 0)
	if _turret_voice != null:
		_turret_voice.name = "TurretWhine"
	_link_turret_voice()


## The whine is the second sound of the engine's pair (`TankSoundEffects` is one effect with `numSounds = 2`,
## `:131-134`), so it takes the engine voice's budget decision instead of being ranked on its own — it can never
## outlive an engine the budget dropped. Re-pointed whenever either voice is rebuilt; with no engine clip at all
## (none on this machine) it is ranked alone, at its own cost of 0.
func _link_turret_voice() -> void:
	if _turret_voice == null or not is_instance_valid(_turret_voice):
		return
	_turret_voice._sibling = _engine_voice if _engine_voice != null and is_instance_valid(_engine_voice) else null


func _free_engine_voice() -> void:
	if _engine_voice != null and is_instance_valid(_engine_voice):
		_silent_volume = _engine_voice.get_runtime_volume()
		_engine_voice.stop()
		_engine_voice.set_process(false)
		_engine_voice.queue_free()
	_engine_voice = null
	_engine_clip = Mode.SILENT
	_link_turret_voice()


func _free_turret_voice() -> void:
	if _turret_voice != null and is_instance_valid(_turret_voice):
		_turret_voice.stop()
		_turret_voice.set_process(false)
		_turret_voice.queue_free()
	_turret_voice = null
