class_name SupplySounds
extends RefCounted
## The supplies' sounds (owner request of 2026-11-05: "for sounds ... take it from GitHub repository terminal-cs/TO-Assets,
## Battle/Boxes/Supply/Sounds"; the nine files are in assets/sfx/supplies, see its README): an activation sound for the repair kit,
## double armour, double damage and nitro, a deactivation sound for the three timed ones when their time runs out, and the two slot
## sounds - "ready" when a supply's wait is over, "not ready" when its key is pressed too early.
##
## Every one plays through [BattleAudio] on the tank it belongs to, like the overdrive's: the player's own at full volume, anybody
## else's by distance.

const FOLDER: String = "res://assets/sfx/supplies/"
## effect id -> the sound its activation plays.
const ACTIVATION: Dictionary[String, String] = {
	"repair_kit": "repair_activate",
	"double_armor": "double_armor_activate",
	"double_damage": "double_damage_activate",
	"nitro": "nitro_activate",
}
## effect id -> the sound its end plays (the repair kit has none: it simply stops healing).
const DEACTIVATION: Dictionary[String, String] = {
	"double_armor": "double_armor_deactivate",
	"double_damage": "double_damage_deactivate",
	"nitro": "nitro_deactivate",
}
const READY: String = "activation_ready"
const NOT_READY: String = "activation_not_ready"
## Where on the tank the voice sits, metres above its origin.
const VOICE_HEIGHT_METERS: float = 1.0


static func play_activation(tank: Node3D, effect_id: String) -> void:
	_play(tank, String(ACTIVATION.get(effect_id, "")))


static func play_deactivation(tank: Node3D, effect_id: String) -> void:
	_play(tank, String(DEACTIVATION.get(effect_id, "")))


## A supply's wait is over: its slot is ready again. [param tank] is the player's own.
static func play_ready(tank: Node3D) -> void:
	_play(tank, READY)


## The key of a supply that is still running or waiting was pressed. [param tank] is the player's own.
static func play_not_ready(tank: Node3D) -> void:
	_play(tank, NOT_READY)


## The sound file [param name] (without folder and extension) is there, or false: the tools run without the imported audio.
static func has_sound(sound_name: String) -> bool:
	return ResourceLoader.exists(FOLDER + sound_name + ".mp3")


static func _play(tank: Node3D, sound_name: String) -> void:
	if sound_name.is_empty() or tank == null or not tank.is_inside_tree() or not has_sound(sound_name):
		return
	var stream: AudioStream = load(FOLDER + sound_name + ".mp3") as AudioStream
	if stream == null:
		return
	var _voice: Variant = BattleAudio.play(tank, stream, tank.global_position + Vector3.UP * VOICE_HEIGHT_METERS, 1.0,
		BattleAudio.NEAR_RADIUS_METRES, BattleAudio.FAR_RADIUS_METRES, BattleAudio.FAR_DELIMITER, 0.0, 0.0, tank)
