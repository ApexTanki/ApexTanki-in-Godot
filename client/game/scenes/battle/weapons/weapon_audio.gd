class_name WeaponAudio
extends RefCounted
## Every weapon sound in the battle, on [BattleAudio]'s voices: Alternativa's hand-rolled 3-D falloff and pan, its
## voice budget and its playback delay (docs/WEAPONS_SPEC.md §2.9, docs/BATTLE_AUDIO_SPEC.md §1).
##
## A weapon sound is the same `Sound3D` as every other sound in the original, created through the same
## `Sound3D.create(sound, near, far, delimiter, baseVolume)` (client-main `sfx/Sound3D.as:51-63`, `:94-101`) and
## registered with the same `SoundManager` as a `Sound3DEffect` (a one-shot at a fixed point) or a
## `MobileSound3DEffect` (a voice that follows its object and may loop). So this class no longer keeps a voice of its
## own: [method play_3d] builds a [BattleAudio.Voice] — the curve, the pan, the follow, the loop and the budget are
## all [BattleAudio]'s — and [WeaponAudio.Voice] exists only so a check can tell the weapons' voices apart from the
## tanks' ([method voice_count]).
##
## The original has exactly one `SoundManager` for the whole battle: a tank's engine and a smoky round compete for
## the same slots, and a tank costs two of them whether or not it is making noise (`TankSoundEffects.numSounds = 2`,
## client-to-original `sfx/TankSoundEffects.as:131-134`). Ranking weapons on a roster of their own would give the
## battle twice the slots.
##
## One player per event, freed on `finished` (or at the stream's length when `finished` never comes), exactly as
## `BonusField._play_pickup_sound` (`client/game/scenes/battle/bonuses/bonus_field.gd`) does it. No pool.

## `SoundOptions.nearRadius = 1000` centimetres (sfx/SoundOptions.as:6): inside this the sound is at full volume —
## 10.00 m, [constant BattleAudio.NEAR_RADIUS_METRES].
const NEAR_RADIUS_METRES: float = BattleAudio.NEAR_RADIUS_METRES
## `SoundOptions.farRadius = 5000` centimetres (`:7`) — 50.00 m.
const FAR_RADIUS_METRES: float = BattleAudio.FAR_RADIUS_METRES
## `SoundOptions.farDelimiter = 5` (`:8`) — the curve is exactly `1 / 5` at the far radius.
const FAR_DELIMITER: float = BattleAudio.FAR_DELIMITER


## One weapon sound. Everything it does is [BattleAudio.Voice]'s; the class only names the kind.
class Voice extends BattleAudio.Voice:
	pass


## Plays [param stream] at [param world_point] under [param parent] and returns the player, or null when there is
## nothing to play. [param volume] is the weapon's own base volume (`SHOT_SOUND_VOLUME` and friends) and
## [param delay_ms] holds the start back, as smoky's impact sound does by 100 ms. [param seek_ms] starts the stream
## that far in — `Sound3D.play(startTime, loops)` (Sound3D.as:166-173) — and the voice still frees itself once the
## rest of the stream has played.
##
## [param near_metres], [param far_metres] and [param delimiter] are the sound's own curve; leave them at the
## defaults for a sound created from `SoundOptions`, as nearly every weapon sound is — isida's 10 / 20 / 2
## (HealingGunSoundEffect.as:138) and vulcan's own 1000 / 5000 / 5 (MachineGunSoundManager.as:203) are the ones that
## pass theirs. [param follow] re-reads the sound's position from a node every frame (`MobileSound3DEffect`,
## `:95-97`). [param loop] loops the stream back to [param seek_ms] — Flash's `play(startTime, loops)` returns to
## `startTime` on every loop — and keeps the voice through a budget drop, to start again from [param seek_ms] when
## it fits again, which is what a `MobileSound3DEffect` with `loops > 1` does (MobileSound3DEffect.as:57-75,
## :162-174); the owner stops it.
static func play_3d(parent: Node3D, stream: AudioStream, world_point: Vector3, volume: float,
		delay_ms: int, seek_ms: int = 0,
		near_metres: float = NEAR_RADIUS_METRES,
		far_metres: float = FAR_RADIUS_METRES,
		delimiter: float = FAR_DELIMITER,
		follow: Node3D = null,
		loop: bool = false) -> AudioStreamPlayer3D:
	if parent == null or stream == null:
		return null
	var voice: Voice = Voice.new()
	voice.name = "WeaponVoice"
	BattleAudio._setup(voice, parent, stream, world_point, volume, near_metres, far_metres, delimiter,
		float(delay_ms), float(seek_ms), follow, loop, float(seek_ms), 1, false)
	return voice


## How many weapon voices are alive right now. It settles at [constant BattleAudio.MAX_SOUNDS_3D] rather than never
## exceeding it: a burst can add voices after this frame's ranking has already run, and each of those is dropped on
## its own first frame. The weapon check reads it to prove a burst does not run the mixer out
## (docs/WEAPONS_SPEC.md §7).
##
## It counts weapon voices only, not the battle's whole roster, because that is the number the weapon
## check is about. [method BattleAudio.slot_count] is the one to read for the budget itself.
static func voice_count() -> int:
	var total: int = 0
	for voice: Node in BattleAudio.voices():
		if voice is Voice:
			total += 1
	return total
