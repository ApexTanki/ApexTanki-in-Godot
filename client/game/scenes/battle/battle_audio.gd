class_name BattleAudio
extends RefCounted
## Every positional sound in a battle: Alternativa's hand-rolled 3-D falloff AND pan, its per-sound curve, its
## voice budget and its looping/following voices (docs/BATTLE_AUDIO_SPEC.md §1, §1a, §1b, §2).
##
## This is the port of four reference classes at once, because in the original they are one system:
##
##   `sfx/Sound3D.as`              the curve, the pan, the base volume, the runtime volume, play/stop
##   `sfx/SoundOptions.as`         the three default radii every sound starts from
##   `sfx/Sound3DEffect.as`        a one-shot at a FIXED world point, with a playback delay
##   `sfx/MobileSound3DEffect.as`  a voice that re-reads its object's position every frame
##   `sound/SoundManager.as`       the per-frame sort, the voice budget, enable/disable
##
## [b]What the reference computes[/b] — `Sound3D.init` (client-main `sfx/Sound3D.as:94-101`),
## `calculateSoundProperties` (`:131-154`) and `checkVolume` (`:156-164`); client-to-original `Sound3D.as` has the
## same arithmetic:
##
##     k      = (sqrt(farDelimiter) − 1) / (farRadius − nearRadius)
##     d < nearRadius : volume = 1, pan = 0
##     d ≥ nearRadius : volume = 1 / (1 + k × (d − nearRadius))²
##                      pan    = dot((source − camera) / d, camera.xAxis) × (1 − volume)
##     SoundTransform.volume = volume × baseVolume × runtimeVolume      (never clamped, `:161`, `:184-187`)
##
## ASSUMPTION (D2, docs/BATTLE_AUDIO_SPEC.md §1): the Flash runtime applies a `SoundTransform.volume` above 1 as
## gain. The reference code never clamps it and every piece of evidence the spec lists points that way, but no
## Flash Player output was measured; this port plays it unclamped on that assumption.
##
## and Flash plays that transform per channel: `pan = p` sets `leftToLeft = sqrt(1 − p)` and
## `rightToRight = sqrt(1 + p)` with both cross terms 0 (Ruffle's regression test recorded from Flash Player,
## `tests/swfs/avm2/soundtransform/output.txt`: pan 0.5 → 0.7071 / 1.2247), so
##
##     L = volume × sqrt(1 − pan) × left input,   R = volume × sqrt(1 + pan) × right input
##
## [b]How that reaches Godot's mixer[/b] (§1b). An [AudioStreamPlayer3D] is not neutral even with its attenuation
## disabled — measured on 4.7.2, under the Dummy and the WASAPI driver alike: its attenuation high-shelf follows the
## player's own volume and took 35 dB off 10 kHz at 50 m; its panner put a centred sound at 0.707 per channel (3 dB
## under every 2-D sound); and `max_db` caps a player at +6 dB at most, where the idle engine needs +15.6. So every
## voice here:
##   * keeps its attenuation OFF and its attenuation filter at 0 dB — nothing but volume and pan, like Flash;
##   * has its node put, every frame, on the camera's own left/right axis ([constant EAR_DISTANCE_METRES] out), and
##     its `panning_strength` set so Godot's panner splits it in exactly Flash's ratio. Measured (§1b): a source on
##     the listener's lateral axis comes out with L / R = 1 − tightness / 2 and L² + R² = 1, each channel scaled by
##     itself — a left-only stereo input gives 0.00000 on the right — which is Flash's per-channel law, stereo files
##     included (smoky's shot and explosion are wide stereo). A bus [AudioEffectPanner] cross-feeds one channel into
##     the other instead (left-only in → 0.21 on the right at pan 0.3), which is why it is not used;
##   * plays on [constant VOICE_BUS], a bus [constant VOICE_BUS_GAIN_DB] hot that sends to Master, so the volume the
##     reference asks for — up to 6 for a turning tank's idle loop — fits under the player's `max_db`.
## The node's own position is therefore NOT where the sound is: [member Voice._world_point] is.
##
## [b]The listener is the camera[/b] (§1a), as in the reference: `SoundManager.updateSoundEffects` sorts by the
## distance to `camera.pos` (client-main `SoundManager.as:121`, client-to-original `:138`) and every effect measures
## and pans from `camera.pos` / `camera.xAxis` (`Sound3DEffect.as:75`, `MobileSound3DEffect.as:89`,
## `TankSoundEffects.as:115-117`). [constant LISTENER_IS_CAMERA] is the one switch back to the tank listener the
## owner asked for on 2026-09-20.
##
## [b]The curve is per sound, not global.[/b] `SoundOptions`' 1000 / 5000 / 5 is only the default; two callers pass
## their own radii:
##
##   turret rotation   500 / 2000 / 5, baseVolume 0.5   (client-to-original sfx/TankSoundEffects.as:30)
##   isida healing     1000 / 2000 / 2, baseVolume 1     (sfx/healing/HealingGunSoundEffect.as:138)
##
## `SoundManager` sorts its effects by distance every frame and keeps the nearest within `MAX_SOUNDS_3D = 21`
## slots (client-to-original `sound/SoundManager.as:23`, `:144-180`); the rest are disabled. That budget is
## [b]shared by everything[/b] — a tank costs two slots whether or not it is making noise
## (`TankSoundEffects.numSounds = 2`, `:131-134`) — and [WeaponAudio] registers its voices here for exactly that
## reason: one roster, one budget, as in the original.
##
## Its companion distance cull is [b]not[/b] reproduced: client-main's `SoundManager.maxDistance` is never
## assigned, so `maxDistanceSqr` is `NaN` and the cull never fired; the original has none at all.

## `SoundOptions.nearRadius = 1000` centimetres (sfx/SoundOptions.as:6): inside this a sound is at
## full volume. 10.00 m in this project's units.
const NEAR_RADIUS_METRES: float = 10.0
## `SoundOptions.farRadius = 5000` centimetres (`:7`) — 50.00 m.
const FAR_RADIUS_METRES: float = 50.0
## `SoundOptions.farDelimiter = 5` (`:8`) — dimensionless. The curve is built so that the volume at
## `farRadius` is exactly `1 / farDelimiter`, i.e. 0.2.
const FAR_DELIMITER: float = 5.0
## `SoundManager.MAX_SOUNDS_3D = 21` (client-to-original sound/SoundManager.as:23): how many voice slots may sound at
## once across the whole battle. The fork has 20 and stops at the first voice that does not fit (client-main
## `SoundManager.as:20`, `:138-140`); the original skips it and keeps filling (`:165-169`), and this port follows the
## original where the two disagree (docs/BATTLE_AUDIO_SPEC.md §2).
const MAX_SOUNDS_3D: int = 21
## What a silent voice is set to. Godot's `linear_to_db(0)` is −inf, which is legal but unreadable in
## a debugger. −80 dB is an [b]assumption[/b] — the source has no decibels anywhere, it multiplies
## linear volumes — chosen only because it is inaudible and finite. [WeaponAudio] made the same one.
const SILENT_DB: float = -80.0
## How long past a stream's own length a one-shot may live before it frees itself without waiting for
## `finished`. Four frames at 60 Hz — long enough that the signal wins the race in a normal run,
## short enough that a headless one leaves nothing standing.
const LIFETIME_SLACK_MS: float = 64.0
## Who the listener is. True: the camera, as in the reference (see the class comment). False: the player's own hull
## ([method PlayerTank.get_audio_listener_position]) for the distance and the sort — the owner's 2026-09-20 request,
## reverted 2026-09-25 with the measurements in docs/BATTLE_AUDIO_SPEC.md §1a; the pan still reads the camera's
## right axis either way, because that is the only "left" and "right" the player has.
const LISTENER_IS_CAMERA: bool = true
## The bus every battle voice plays on, built under Master on first use ([method _voice_bus]). A HARNESS name, not
## content: the reference has no buses at all.
const VOICE_BUS: StringName = &"BattleVoices"
## That bus's fixed gain. The voice's own `volume_db` carries `20·log10(volume × √2) − this`, and Godot caps a 3-D
## player's `volume_db` at `max_db` ([constant VOICE_MAX_DB]), so the loudest volume a voice can reach is
## `10^((16 + 6) / 20) / √2` = 8.9 — above the reference's largest, the idle engine's 2 × 3 = 6
## (client-to-original EngineSounds.as:36, :54). An ASSUMPTION in value only: any gain that leaves that headroom plays
## the same.
const VOICE_BUS_GAIN_DB: float = 16.0
## Godot's own ceiling for [member AudioStreamPlayer3D.max_db].
const VOICE_MAX_DB: float = 6.0
## How far beside the camera a voice's node is put, on the camera's own left/right axis. Only the direction matters —
## the attenuation is off and the distance cull is 0 — and the camera moves at most a metre a frame, so a kilometre
## keeps the angle Godot sees within a thousandth of a radian of a right angle even if the two were a frame apart.
## A HARNESS number.
const EAR_DISTANCE_METRES: float = 1000.0
## Every voice processes after the nodes that move the camera — [PlayerTank] at the default 0, [BattleScreen] at
## `PROCESS_PRIORITY_AFTER_TANK` (1) — so the listener it reads is this frame's, which is where the original runs its
## sound update too: after the camera, once per rendered frame (client-main BattlefieldModel.as:1599-1616).
const VOICE_PROCESS_PRIORITY: int = 10


## One positional sound: an [AudioStreamPlayer3D] that drives its own volume and pan off the reference, serves its
## own start delay, optionally follows a node and optionally loops.
##
## It is one class where the original has three (`Sound3D` + `Sound3DEffect` +
## `MobileSound3DEffect`), because the split there exists to let a pooled effect own a pooled sound;
## Godot's scene tree already owns the player, and the only behavioural difference that survives is
## whether [member _follow] is set.
class Voice extends AudioStreamPlayer3D:
	## Emitted when this voice falls out of the budget (false) or comes back into it (true), after the voice has
	## done its own part — see [member _owner_restarts].
	signal audibility_changed(audible: bool)

	## `Sound3D._baseVolume` (sfx/Sound3D.as:40): the sound's own volume, fixed at creation. May be above 1 — the
	## idle engine's is 2.
	var _base_volume: float = 1.0
	## `Sound3D._volume` (`:38`): the runtime multiplier the owner writes while the sound plays. The
	## engine state machine is nothing but this knob (EngineSounds.as:53, :62, :106, :123).
	var _volume: float = 1.0
	## The three numbers of this sound's own curve — `Sound3D.init`'s `param2/3/4` (`:94-101`).
	var _near_metres: float = NEAR_RADIUS_METRES
	var _far_metres: float = FAR_RADIUS_METRES
	var _delimiter: float = FAR_DELIMITER
	## Where the sound is, world metres. Fixed for a `Sound3DEffect` — the original copies the
	## position once (`:40`) and never moves it. NOT the node's own position (see the class comment).
	var _world_point: Vector3 = Vector3.ZERO
	## `MobileSound3DEffect.readPosition` (`:119-124`): when set, the world point is re-read from this
	## node every frame instead. A tank's engine is this; an explosion is not.
	var _follow: Node3D = null
	## `Sound3DEffect.playbackDelay` (`:19`) in milliseconds, counted down before the stream starts.
	var _delay_ms: float = 0.0
	## `Sound3D.play`'s `param1` (`:166`): where in the stream to start, in milliseconds. The turret
	## whine starts 100 ms in (TankSoundEffects.as:74) and vulcan's clips seek past their MP3 padding.
	var _seek_ms: float = 0.0
	## Whether this voice's stream loops. The original counts loops (`ETERNAL_LOOP = 1000000`, Sound3D.as:15); a
	## Godot stream either loops or does not, and a million repeats of a 2.7 s clip is 31 days, so the two are the
	## same thing.
	var _loop: bool = false
	## `Sound3DEffect._playing` (`:24`): whether [method AudioStreamPlayer3D.play] has been called.
	var _started: bool = false
	## Metres from the listener, refreshed by [method BattleAudio._rank] once a frame.
	var _distance_metres: float = 0.0
	## `dot((source − listener) / d, camera.xAxis)` (Sound3D.as:148-152) — the pan before the `(1 − volume)` factor,
	## refreshed with [member _distance_metres].
	var _pan_x: float = 0.0
	## False once this voice has fallen outside the budget — the original's `effect.enabled = false`,
	## which drops the channel (Sound3DEffect.as:96-106, MobileSound3DEffect.as:111-117).
	var _audible: bool = true
	## [member _audible] as this voice last acted on it.
	var _was_audible: bool = true
	## What this voice costs against [constant MAX_SOUNDS_3D]. One for a normal sound.
	##
	## A tank is the exception: `TankSoundEffects` is ONE effect reporting `numSounds = 2` (`:131-134`) whether
	## or not both its clips are sounding, so at most ten tanks can be audible at once. [TankAudio]
	## reproduces that by declaring 2 on its engine voice and 0 on its turret voice — the turret is
	## the second of the engine's pair, not a third slot.
	var _slot_cost: int = 1
	## The voice whose budget decision this one shares, or null to be ranked on its own. [TankAudio] points its turret
	## voice at its engine voice: in the original both clips are one effect, enabled or disabled together
	## (TankSoundEffects.as:141-172), so the whine can never outlive the engine the budget dropped.
	var _sibling: Node = null
	## True for a voice its owner keeps: a loop (`MobileSound3DEffect` with `loops > 1` stays alive when disabled and
	## restarts from its start time when it is enabled again, `:57-75`, `:142-154`) or an engine clip [TankAudio]
	## manages. A one-shot frees itself when the stream ends or when it falls out of the budget; a persistent voice
	## that falls out of the budget is only stopped.
	var _persistent: bool = false
	## True when the OWNER restarts this persistent voice after it comes back into the budget, rather than the voice
	## replaying its own stream — [TankAudio]'s engine, whose return re-applies the commanded engine mode from
	## silence (`TankSoundEffects.set enabled` → `updateSounds`, `:141-172`). The voice then waits, stopped and
	## still holding its slots, for [signal audibility_changed] to be answered.
	var _owner_restarts: bool = false
	## Set while an [member _owner_restarts] voice is back in the budget but its owner has not replaced it yet.
	var _held: bool = false
	## Milliseconds since the stream actually started, and the point at which a one-shot frees itself
	## whatever the mixer says. `finished` is the normal way out, but a driver that is not playing
	## anything never emits it — a headless run is exactly that case.
	var _played_ms: float = 0.0
	var _life_limit_ms: float = 0.0

	func _ready() -> void:
		finished.connect(_on_finished)

	func _process(delta: float) -> void:
		# The manager ranks the whole roster before it plays any of it (SoundManager.as:138-139), so
		# the budget is answered first and a voice beyond it never starts at all.
		BattleAudio._rank(self)
		if _audible != _was_audible:
			_was_audible = _audible
			if not _audible and not _persistent:
				# `enabled = false` → `numSounds` 0 → the manager destroys the effect on the spot
				# (SoundManager.as:182-199); one queue_free() is the same thing.
				queue_free()
				return
			if not _audible:
				# `enabled = false` drops the channel of a kept effect too (MobileSound3DEffect.as:111-117).
				_halt()
			elif _owner_restarts:
				_held = true
			audibility_changed.emit(_audible)
			if is_queued_for_deletion():
				return
		if not _audible or _held:
			volume_db = SILENT_DB
			return
		# `playbackDelay -= millis; if (playbackDelay > 0) return;` (Sound3DEffect.as:57-61) — the
		# delay is spent before the stream starts, and the voice is silent until it is. A kept voice that comes back
		# into the budget starts again here, from its start time (MobileSound3DEffect.as:68-75).
		if not _started:
			_delay_ms -= delta * 1000.0
			if _delay_ms > 0.0:
				return
			_started = true
			_played_ms = 0.0
			play(_seek_ms * 0.001)
		elif not _persistent:
			_played_ms += delta * 1000.0
			if _life_limit_ms > 0.0 and _played_ms > _life_limit_ms:
				queue_free()
				return
		BattleAudio._drive(self)

	## The runtime multiplier, `Sound3D.set volume` (`:125-129`). Takes effect on the next frame's
	## output, exactly as the original's does on the next `checkVolume`.
	func set_runtime_volume(value: float) -> void:
		_volume = maxf(value, 0.0)

	func get_runtime_volume() -> float:
		return _volume

	## `Sound3D.stop` (`:175-182`) then `play` (`:166-173`): a re-play always stops the existing
	## channel first, so restarting a clip always cuts rather than overlapping itself.
	func restart(seek_ms: float = 0.0) -> void:
		_seek_ms = seek_ms
		_played_ms = 0.0
		_held = false
		if _started:
			stop()
		_started = true
		play(_seek_ms * 0.001)

	## Out of the budget: the channel is dropped and the voice waits silent.
	func _halt() -> void:
		if _started:
			stop()
			_started = false
		volume_db = SILENT_DB

	## The stream ran out. A one-shot takes itself out of the tree, the way
	## `BonusField._play_pickup_sound` does (bonus_field.gd:172). A kept voice stays for its owner.
	func _on_finished() -> void:
		if _persistent:
			return
		queue_free()

	func _exit_tree() -> void:
		BattleAudio._forget(self)


## Every live voice, nearest first once [method _rank] has run this frame. [WeaponAudio] voices are in
## the same array, so the budget is one budget.
static var _voices: Array[Node] = []
## The process frame [method _rank] last sorted on, so the whole roster shares one sort.
static var _ranked_frame: int = -1
## The current camera's position and right axis as [method _rank] last read them — Godot's own listener, and the
## axis every voice is panned along.
static var _eye: Vector3 = Vector3.ZERO
static var _eye_right: Vector3 = Vector3.RIGHT
## What distances and pans are measured from — the camera, or the hull when [constant LISTENER_IS_CAMERA] is false.
static var _listener: Vector3 = Vector3.ZERO
## Whether [method _check_speaker_mode] has looked at the output yet this run.
static var _speaker_mode_checked: bool = false


## Plays [param stream] at [param world_point] under [param parent] and returns the voice, or null
## when there is nothing to play.
##
## [param base_volume] is the sound's own `baseVolume`. [param near_metres], [param far_metres] and
## [param delimiter] are its curve — leave them at the defaults for a sound the original creates
## from [SoundOptions], pass its own three for one that does not. [param delay_ms] holds the start
## back the way `Sound3DEffect.playbackDelay` does; [param seek_ms] starts the stream part way in;
## [param follow] makes it a `MobileSound3DEffect` that tracks a node; [param loop] loops the stream from
## [param loop_offset_ms] and keeps the voice through a budget drop; [param persistent] keeps a voice that does not
## loop the same way, for an owner that manages it (the engine's acceleration clip).
static func play(parent: Node3D, stream: AudioStream, world_point: Vector3,
		base_volume: float = 1.0,
		near_metres: float = NEAR_RADIUS_METRES,
		far_metres: float = FAR_RADIUS_METRES,
		delimiter: float = FAR_DELIMITER,
		delay_ms: float = 0.0,
		seek_ms: float = 0.0,
		follow: Node3D = null,
		loop: bool = false,
		loop_offset_ms: float = 0.0,
		slot_cost: int = 1,
		persistent: bool = false) -> Voice:
	if parent == null or stream == null:
		return null
	var voice: Voice = Voice.new()
	voice.name = "BattleVoice"
	_setup(voice, parent, stream, world_point, base_volume, near_metres, far_metres, delimiter, delay_ms, seek_ms,
		follow, loop, loop_offset_ms, slot_cost, persistent)
	return voice


## Fills in and registers a voice built by [method play] or [method WeaponAudio.play_3d] — one set of rules for
## both.
static func _setup(voice: Voice, parent: Node3D, stream: AudioStream, world_point: Vector3, base_volume: float,
		near_metres: float, far_metres: float, delimiter: float, delay_ms: float, seek_ms: float, follow: Node3D,
		loop: bool, loop_offset_ms: float, slot_cost: int, persistent: bool) -> void:
	var length_ms: float = maxf(stream.get_length(), 0.0) * 1000.0
	voice.stream = _stream_for(stream, loop, loop_offset_ms)
	voice._base_volume = base_volume
	voice._near_metres = near_metres
	voice._far_metres = far_metres
	voice._delimiter = delimiter
	voice._world_point = world_point
	voice._follow = follow
	voice._delay_ms = delay_ms
	voice._seek_ms = clampf(seek_ms, 0.0, length_ms)
	voice._loop = loop
	voice._persistent = loop or persistent
	voice._slot_cost = maxi(slot_cost, 0)
	# A looping stream has no end to wait for; a one-shot frees itself once the rest of it has played.
	voice._life_limit_ms = 0.0 if loop else maxf(length_ms - voice._seek_ms, 0.0) + LIFETIME_SLACK_MS
	# Only volume and pan, as Flash's SoundTransform — see the class comment.
	voice.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
	voice.attenuation_filter_db = 0.0
	# The original's distance cull never fires, so nothing is culled here either; 0 is Godot's own "no limit".
	voice.max_distance = 0.0
	voice.max_db = VOICE_MAX_DB
	voice.panning_strength = 0.0
	voice.bus = _voice_bus()
	# Silent until the first frame has measured the distance, so a sound across the map does not
	# crack at full volume for one frame before the curve catches up.
	voice.volume_db = SILENT_DB
	# Driven per rendered frame, so it must not also be interpolated between physics ticks.
	voice.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	voice.process_priority = VOICE_PROCESS_PRIORITY
	parent.add_child(voice)
	# Measured against the last listener already, so even a voice that plays before the next ranking is placed right.
	_measure(voice)
	voice.global_position = _ear_point(0.0)
	_voices.append(voice)


## A stream that loops, or the shared one when it does not need to. [WeaponAssets.sound] hands out
## one stream per file with looping OFF and every caller shares it, so a looping voice has to take
## its own copy rather than switch the flag on everyone else's.
static func _stream_for(stream: AudioStream, loop: bool, loop_offset_ms: float) -> AudioStream:
	if not loop:
		return stream
	var own: AudioStream = stream.duplicate() as AudioStream
	if own == null:
		return stream
	var offset: float = maxf(loop_offset_ms, 0.0) * 0.001
	if own is AudioStreamMP3:
		(own as AudioStreamMP3).loop = true
		(own as AudioStreamMP3).loop_offset = offset
	elif own is AudioStreamOggVorbis:
		(own as AudioStreamOggVorbis).loop = true
		(own as AudioStreamOggVorbis).loop_offset = offset
	elif own is AudioStreamWAV:
		(own as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
	return own


## `Sound3D.calculateSoundProperties`'s volume term (`sfx/Sound3D.as:131-153`) at
## [param distance_metres] on the curve [param near_metres] / [param far_metres] /
## [param delimiter], before any base or runtime volume is applied. 1.0 inside the near radius,
## `1 / (1 + k(d − near))²` outside it, and exactly `1 / delimiter` at the far radius.
##
## On the default curve that is 1.0 out to 10 m, 0.584 at 20 m, 0.382 at 30 m, 0.269 at 40 m, 0.200
## at 50 m and 0.070 at 100 m. On the turret's 5 / 20 / 5 curve it is 1.0 out to 5 m, 0.502 at 10 m,
## 0.301 at 15 m and 0.200 at 20 m.
static func volume_at(distance_metres: float, near_metres: float = NEAR_RADIUS_METRES,
		far_metres: float = FAR_RADIUS_METRES, delimiter: float = FAR_DELIMITER) -> float:
	# `volumeCoefficient = (sqrt(farDelimiter) − 1) / (farRadius − nearRadius)` (Sound3D.as:99).
	var span: float = far_metres - near_metres
	if span <= 0.0:
		return 1.0
	var coefficient: float = (sqrt(delimiter) - 1.0) / span
	# The original tests `<`, not `<=`; at exactly nearRadius both branches give 1 (`:138`).
	if distance_metres < near_metres:
		return 1.0
	var falloff: float = 1.0 + coefficient * (distance_metres - near_metres)
	return 1.0 / (falloff * falloff)


## The pan `calculateSoundProperties` gives a voice this frame (`Sound3D.as:138-152`): 0 inside its near radius,
## otherwise its direction along the camera's right axis times `(1 − volume)`.
static func pan_of(voice: Voice) -> float:
	if voice._distance_metres < voice._near_metres:
		return 0.0
	var curve: float = volume_at(voice._distance_metres, voice._near_metres, voice._far_metres, voice._delimiter)
	return clampf(voice._pan_x * (1.0 - curve), -1.0, 1.0)


## The `SoundTransform.volume` a voice gets this frame: `volume × baseVolume × runtimeVolume` (Sound3D.as:156-164,
## :184-187), unclamped — the reference has no clamp, and that Flash plays a volume above 1 as gain is
## ASSUMPTION (D2, docs/BATTLE_AUDIO_SPEC.md §1).
static func level_of(voice: Voice) -> float:
	return volume_at(voice._distance_metres, voice._near_metres, voice._far_metres, voice._delimiter) \
		* voice._base_volume * voice._volume


## `Sound3D.checkVolume` (`:156-164`) handed to Godot's mixer — see the class comment for why it takes this shape.
## Flash's `L = level × sqrt(1 − pan)`, `R = level × sqrt(1 + pan)` is `level × √2` split in the ratio
## `sqrt((1 − |pan|) / (1 + |pan|))` towards the side the pan points to: the ratio is set through
## `panning_strength` on a node on that side of the camera, and `level × √2` through `volume_db` on the hot bus.
static func _drive(voice: Voice) -> void:
	var level: float = level_of(voice)
	if level <= 0.0:
		voice.volume_db = SILENT_DB
		return
	var pan: float = pan_of(voice)
	var ratio: float = sqrt((1.0 - absf(pan)) / (1.0 + absf(pan)))
	voice.panning_strength = _panning_strength_for(ratio)
	voice.global_position = _ear_point(pan)
	voice.volume_db = linear_to_db(level * sqrt(2.0)) - VOICE_BUS_GAIN_DB


## The `panning_strength` that makes Godot 4.7's 3-D panner give a node on the listener's lateral axis the quieter
## channel [param ratio] times the louder one. Measured (docs/BATTLE_AUDIO_SPEC.md §1b): the panner's tightness is
## `panning_strength × 2 × audio/general/3d_panning_strength`, and on that axis `quiet / loud = 1 − tightness / 2`.
static func _panning_strength_for(ratio: float) -> float:
	var project_strength: float = float(ProjectSettings.get_setting("audio/general/3d_panning_strength", 0.5))
	if project_strength <= 0.0:
		return 0.0
	return clampf(1.0 - ratio, 0.0, 1.0) / project_strength


## Where a voice's node goes: [constant EAR_DISTANCE_METRES] out along the camera's right axis, on the side
## [param pan] points to (right for 0).
static func _ear_point(pan: float) -> Vector3:
	return _eye + _eye_right * (EAR_DISTANCE_METRES if pan >= 0.0 else -EAR_DISTANCE_METRES)


## The bus the voices play on, built under Master the first time it is asked for — and again if something has since
## rebuilt the bus layout. Looked up by name every time, so buses other code adds or removes (the ambience's, the
## settings') cannot shift it.
static func _voice_bus() -> StringName:
	_check_speaker_mode()
	var index: int = AudioServer.get_bus_index(VOICE_BUS)
	if index < 0:
		AudioServer.add_bus()
		index = AudioServer.bus_count - 1
		AudioServer.set_bus_name(index, VOICE_BUS)
		AudioServer.set_bus_send(index, &"Master")
	AudioServer.set_bus_volume_db(index, VOICE_BUS_GAIN_DB)
	return VOICE_BUS


## The pan above is measured for a STEREO output only (docs/BATTLE_AUDIO_SPEC.md §1b): on a 3.1 / 5.1 / 7.1 endpoint
## — some virtual-surround headsets report one — Godot spreads a 3-D player over its centre, side and rear speakers
## by another law, and a voice parked on the listener's left/right axis no longer comes out in Flash's ratio. Not
## reproduced there (ASSUMPTION, the same section): the volume is still the reference's, the split is Godot's. Said
## once per run, so the log shows why such a machine would not pan as the checks measured.
static func _check_speaker_mode() -> void:
	if _speaker_mode_checked:
		return
	_speaker_mode_checked = true
	var mode: AudioServer.SpeakerMode = AudioServer.get_speaker_mode()
	if mode != AudioServer.SPEAKER_MODE_STEREO:
		push_warning("BattleAudio: the audio output is not stereo (speaker mode %d); the battle voices keep the reference's volume, but their left/right split is only measured for stereo (docs/BATTLE_AUDIO_SPEC.md §1b)." % mode)


## How many voice slots are alive right now, counting a tank's two as two. It settles at
## [constant MAX_SOUNDS_3D] rather than never exceeding it: a burst can add voices after this frame's
## ranking has already run, and each of those is dropped on its own first frame.
static func slot_count() -> int:
	_prune()
	var total: int = 0
	for voice: Node in _voices:
		total += _slot_cost_of(voice)
	return total


## How many voices are alive, whatever they cost.
static func voice_count() -> int:
	_prune()
	return _voices.size()


## The live roster, for a caller that wants to count a kind of its own — [WeaponAudio.voice_count]
## is the one that does. The array is this class's; treat it as read-only.
static func voices() -> Array[Node]:
	_prune()
	return _voices


## Where the listener stood at the last ranking — the camera, per [constant LISTENER_IS_CAMERA]. For the checks.
static func listener_position() -> Vector3:
	return _listener


## Measures every voice against the listener and marks the ones beyond the budget, at most once per rendered frame —
## `SoundManager.updateSoundEffects` sorts its whole list once a frame and then walks it nearest-first
## (client-to-original `sound/SoundManager.as:133-200`). [param caller] is only there to find the viewport:
## [BattleAudio] is a [RefCounted] with no tree.
static func _rank(caller: Node3D) -> void:
	var frame: int = Engine.get_process_frames()
	if frame == _ranked_frame:
		return
	_ranked_frame = frame
	_prune()
	_read_listener(caller)
	for voice: Node in _voices:
		# `readPosition` (MobileSound3DEffect.as:119-124) feeds the sort, so a followed voice is moved first.
		# Untyped: a node that has been freed cannot go into a typed variable, and a followed node may be.
		var follow: Variant = voice._follow
		if is_instance_valid(follow) and (follow as Node3D).is_inside_tree():
			voice._world_point = (follow as Node3D).global_position
		_measure(voice)
	# `sortEffects` (`:238-245`) sorts on ascending squared distance, which is ascending distance.
	_voices.sort_custom(func(left: Node, right: Node) -> bool:
		return left._distance_metres < right._distance_metres)
	# `processEffectsInActiveRange` (`:144-180`): a voice that would overflow the budget is disabled and the walk
	# goes on, so a smaller one further away can still take the last slot; only once the budget is exactly full does
	# the walk stop, and `deactivateRemainingEffects` (`:182-200`) disables the rest.
	var used: int = 0
	var closed: bool = false
	for voice: Node in _voices:
		if voice._sibling != null:
			continue
		if closed:
			voice._audible = false
			continue
		var cost: int = _slot_cost_of(voice)
		if used + cost > MAX_SOUNDS_3D:
			voice._audible = false
			if used == MAX_SOUNDS_3D:
				closed = true
		else:
			used += cost
			voice._audible = true
	# A voice that shares its sibling's slots shares its fate (TankSoundEffects.as:141-172).
	for voice: Node in _voices:
		var sibling: Variant = voice._sibling
		if sibling == null:
			continue
		voice._audible = is_instance_valid(sibling) and not (sibling as Node).is_queued_for_deletion() \
			and bool((sibling as Node).get("_audible"))


## The current camera, read once per ranking: Godot's own listener (where every voice's node is put beside) and the
## reference's `camera.pos` / `camera.xAxis`. With no camera there is no listener at all — Godot plays no 3-D sound —
## and the last one read is kept.
static func _read_listener(caller: Node3D) -> void:
	if not caller.is_inside_tree():
		return
	var camera: Camera3D = caller.get_viewport().get_camera_3d()
	if camera == null:
		return
	_eye = camera.global_position
	_eye_right = camera.global_basis.x.normalized()
	_listener = _eye
	if not LISTENER_IS_CAMERA:
		var tank: PlayerTank = camera.owner as PlayerTank
		if tank != null:
			_listener = tank.get_audio_listener_position()


## One voice's distance and its pan direction from the listener (Sound3D.as:134-152, SoundManager.as:247-264).
static func _measure(voice: Node) -> void:
	var offset: Vector3 = voice._world_point - _listener
	var distance: float = offset.length()
	voice._distance_metres = distance
	voice._pan_x = offset.dot(_eye_right) / distance if distance > 0.0001 else 0.0


## A voice's slot cost.
static func _slot_cost_of(voice: Node) -> int:
	if voice.get("_slot_cost") == null:
		return 1
	return maxi(int(voice._slot_cost), 0)


## Drops the voices that have already gone, so a freed player cannot hold a slot. The roster is only copied when a
## voice has gone: [method _rank] runs this every frame, and a frame with nothing to drop allocated a new array each
## time (perf pass, research perf.md C11).
static func _prune() -> void:
	var stale: bool = false
	for voice: Node in _voices:
		if not is_instance_valid(voice) or voice.is_queued_for_deletion():
			stale = true
			break
	if not stale:
		return
	var live: Array[Node] = []
	for voice: Node in _voices:
		if is_instance_valid(voice) and not voice.is_queued_for_deletion():
			live.append(voice)
	_voices = live


## One voice leaving the tree. Called from [method Voice._exit_tree] so the roster is right even when
## something else frees the player — a battle ending, [method WeaponField.clear_effects].
static func _forget(voice: Node) -> void:
	var index: int = _voices.find(voice)
	if index >= 0:
		_voices.remove_at(index)
