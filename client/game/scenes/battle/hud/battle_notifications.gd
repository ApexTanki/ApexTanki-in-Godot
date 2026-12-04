class_name BattleNotifications
extends Node
## Turns the battle's synchronized events into the reference's two message components: the centre lines
## ([BattleMessages], client-main BattlefieldMessages) and the top-right battle log ([BattleActionFeed], client-main
## gui/statistics/messages). Only real server events reach it — never a client-local guess — and each one is shown once:
## - objective events of `battle.objectives` (BattleScreen already drops the events a late joiner's first snapshot
##   carries and every id it has shown, decision N5) → centre line + log line (CTFModel.as:188-397, DOMModel.as:193-230);
## - `battle.killed` → a kill line with the killer's weapon icon, or "<name> self-destructed" for a kill with no killer
##   (TankModel.showUserDeathMessage :1058-1080);
## - roster changes of `battle.upserted` → "<name> joined" / "<name> left" (StatisticsModel.userConnect :244-253,
##   userDisconnect :255-272). The first roster this screen sees is the baseline and says nothing (the reference
##   initialises the tanks already there before the joiner's own, unannounced, BattleController.as:1855-1861); the local
##   player's own "joined" comes from [method announce_own_join] once the map is up, and roster changes never name the
##   local player. ASSUMPTION (timing): another player's line appears when the server adds them to the roster, not when
##   their client has loaded the map as in the reference — the target sends nothing battle-wide at that moment;
## - `battle.notice` (gold box, equipment change; docs/PROTOCOL.md) → the lines and the `gold` siren the reference plays
##   for each kind, deduplicated by the notice id. Every notice id gets a siren of its own ([SirenVoice]), as every
##   reference `playSound` gets a Flash channel of its own: a later notice never restarts or cuts a siren already
##   sounding, the sirens overlap, at most [constant MAX_SOUNDS] at once, and each one frees itself when it ends
##   (docs/BATTLE_AUDIO_SPEC.md §2a).
##
## Owned by BattleScreen and freed with it; no EventBus connection of its own (BattleScreen forwards what it receives),
## no timer, no static state. Its sirens are stopped when the battle is left ([method stop_sounds]) and when the screen
## goes. The players it has seen are remembered for the whole stay so a line can still name a player who has just left
## (the reference keeps the UserStat until the line is built).

const GOLD_SOUND: String = "sounds/gold.mp3" ## resourceserver-main manifests/resourceSound.json:29-30, id "gold".
## How many non-positional sounds the reference plays at once: client-to-original alternativa/tanks/sound/SoundManager.as:22
## `MAX_SOUNDS = 10` with `canPlaySound` = `numSounds < MAX_SOUNDS` (:65-67); client-main SoundManager.as:19
## `maxSounds = 10`, `playSound` :45-48. A sound asked for while the cap is full is DROPPED (`playSound` returns null)
## and the ones playing are left alone. ASSUMPTION (partial port): the reference counts every non-3D `playSound` channel
## against the 10; only the sirens are counted here, as the project has no shared 2D roster (objective_field.gd:489-502
## keeps its own players).
const MAX_SOUNDS: int = 10
## The gold siren of a Halloween map (BonusAssets.SKIN_HALLOWEEN): TLVK's `sound_siren_halloween/sound.mp3`, the event's own
## siren, in place of the standard `sounds/gold.mp3` (owner request of 2026-10-14). In the project, not in the weapons'
## data folder, so it ships with the game; a missing file falls back to the standard siren.
const HALLOWEEN_GOLD_SOUND: String = "res://assets/sfx/gold_siren_halloween.mp3"
## The gold siren of the Christmas map (map-settings ambience "christmas"): the owner's goldboxNY.mp3 (owner request of
## 2026-11-06), in place of the standard siren on that map only. Set per battle by [method set_christmas_map]; a missing
## file falls back to the standard siren.
const CHRISTMAS_GOLD_SOUND: String = "res://assets/sfx/gold_siren_christmas.mp3"

## Whether the battle on screen is on the Christmas map. Static because [method siren_stream] is, and like the bonus skin it
## outlives a battle, so every battle sets it.
static var _christmas_map: bool = false


## One gold siren: a one-shot [AudioStreamPlayer] whose stream is set once and played once — never re-streamed, never
## restarted — the port of the new `SoundChannel` every reference `Sound.play()` returns (client-main SoundManager.as:49,
## client-to-original SoundManager.as:55). It frees itself when the stream ends: on `finished`, the reference's
## SOUND_COMPLETE → `removeSoundChannel` (client-main :179-195, client-to-original :202-220), or, should `finished` not
## come (a driver that does not keep time), [constant BattleAudio.LIFETIME_SLACK_MS] after the stream's length, the rule
## [BattleAudio.Voice] follows (battle_audio.gd:133-137, :172-174). That fallback is timed on the clock from `play()`,
## not by summing frame deltas as BattleAudio does: the first frame's delta also holds the time before `play()`, so after
## a hitch the sum would run ahead and cut the siren's end before `finished` (measured 2026-09-24: 147 ms ahead after the
## first frame of a run). Non-positional at 0 dB on the default bus: the reference's `playSound(sound, 0, 1)` passes no
## SoundTransform, i.e. volume 1.
class SirenVoice extends AudioStreamPlayer:
	## [method Time.get_ticks_msec] at `play()`, and how long after it the voice frees itself whatever the mixer says.
	var _started_ms: int = 0
	var _life_limit_ms: float = 0.0

	## Plays [param sound] once. Called once, right after the voice entered the tree.
	func start(sound: AudioStream) -> void:
		stream = sound
		_life_limit_ms = maxf(sound.get_length(), 0.0) * 1000.0 + BattleAudio.LIFETIME_SLACK_MS
		finished.connect(_on_finished)
		_started_ms = Time.get_ticks_msec()
		play()

	func _process(_delta: float) -> void:
		if is_queued_for_deletion():
			return
		if float(Time.get_ticks_msec() - _started_ms) > _life_limit_ms:
			stop()
			queue_free()

	func _on_finished() -> void:
		queue_free()


var _messages: BattleMessages = null
var _feed: BattleActionFeed = null
var _own_id: String = ""
## Player id → `{ name, rank, team }` of the roster this screen last saw.
var _roster: Dictionary = {}
## Every player seen during this stay, the same shape; never shrinks while the screen lives.
var _seen: Dictionary = {}
var _roster_ready: bool = false
var _team_mode: bool = true
var _last_notice_id: int = -1
var _own_joined: bool = false
## The gold sirens started and not yet seen gone, oldest first; [method _live_sirens] drops the ones that ended.
var _sirens: Array[SirenVoice] = []


func setup(messages: BattleMessages, feed: BattleActionFeed, own_id: String) -> void:
	_messages = messages
	_feed = feed
	_own_id = own_id


## The screen is going (SceneRouter frees it, or a tool does): no siren outlives it.
func _exit_tree() -> void:
	stop_sounds()


## A roster from `battle.upserted` (or the battle record the screen opened with). The first call is the baseline.
func sync_roster(battle: Dictionary) -> void:
	_team_mode = str(battle.get("mode", "")).strip_edges().to_upper() != "DM"
	var current: Dictionary = {}
	for team: String in ["red", "blue"]:
		var members: Variant = battle.get(team, [])
		if not (members is Array):
			continue
		for member: Variant in members:
			if not (member is Dictionary):
				continue
			var id: String = str((member as Dictionary).get("id", ""))
			if id.is_empty():
				continue
			# `premium` (premium account, owner request of 2026-10-25): the feed's premium rank icon.
			current[id] = {"name": str((member as Dictionary).get("username", "")),
				"rank": _read_rank((member as Dictionary).get("rank", 0)), "team": team if _team_mode else "",
				"premium": ClassicSkin.is_premium(member as Dictionary)}
	if _roster_ready:
		for id: String in current:
			if not _roster.has(id) and id != _own_id:
				_log(current[id], "BATTLE_FEED_JOINED")
		for id: String in _roster:
			if not current.has(id) and id != _own_id:
				_log(_roster[id], "BATTLE_FEED_LEFT")
	_roster = current
	_roster_ready = true
	for id: String in current:
		_seen[id] = current[id]


## "<own name> joined" in the local player's own log, once per stay: the reference logs the local tank too, when it is
## initialised after the map loaded (BattlefieldModel.java:454-458 broadcasts init_tank to the joiner as well;
## BattleController.as:1855-1861 sets localTankInited first, so TankModel.as:559 announces it).
func announce_own_join() -> void:
	if _own_joined or _own_id.is_empty():
		return
	var own: Dictionary = player(_own_id)
	if own.is_empty():
		return
	_own_joined = true
	_log(own, "BATTLE_FEED_JOINED")


## `battle.killed`: [param killer_id] is "" for a kill with no killer (a self-destruct, a fall, a burn).
func on_killed(victim_id: String, killer_id: String, turret_id: String) -> void:
	if _feed == null or victim_id.is_empty():
		return
	var victim: Dictionary = player(victim_id)
	if killer_id.is_empty() or killer_id == victim_id:
		if not victim.is_empty():
			_feed.add_user_line(victim, tr("BATTLE_FEED_SELF_DESTRUCTED"))
		return
	_feed.add_kill_line(player(killer_id), turret_id, victim)


## One NEW objective event (BattleScreen has deduplicated it). [param own_team] is the viewer's team.
func on_objective_event(event: Dictionary, own_team: String) -> void:
	var kind: String = str(event.get("kind", ""))
	var actor_id: String = str(event.get("playerId", "")) if event.get("playerId") is String else ""
	var actor: Dictionary = {}
	if not actor_id.is_empty():
		actor = player(actor_id, str(event.get("playerName", "")) if event.get("playerName") is String else "")
		if actor.is_empty():
			return # the reference shows nothing for an actor it cannot name (CTFModel.as:205, :257, :316, :369)
		if str(actor.get("team", "")).is_empty() and _team_mode:
			actor["team"] = _actor_team(kind, str(event.get("team", "")).to_lower())
	if _messages != null:
		var centre: Dictionary = BattleMessages.objective_line(event, own_team, str(actor.get("name", "")))
		if not centre.is_empty():
			_messages.add_message(centre["color"], centre["text"])
	if _feed == null:
		return
	var team: String = str(event.get("team", "")).to_lower()
	match kind:
		"point_captured", "point_lost":
			var cp: Dictionary = BattleMessages.objective_line(event, own_team, "")
			if not cp.is_empty():
				_feed.add_user_line({}, cp["text"]) # logUserAction(null, text): the text alone, white (DOMModel.as:195/214)
		"flag_taken", "flag_dropped", "flag_returned", "flag_captured":
			var own: String = own_team.to_lower()
			if own not in ["red", "blue"] or team not in ["red", "blue"]:
				return
			if kind == "flag_returned" and actor_id.is_empty():
				# logAction(text): "Our flag returned" / "Enemy flag returned", no name (CTFModel.as:252).
				_feed.add_user_line({}, tr("BATTLE_MSG_CTF_OUR_FLAG_RETURNED" if team == own else "BATTLE_MSG_CTF_ENEMY_FLAG_RETURNED"))
				return
			var perspective: Dictionary = BattleMessages.flag_perspective(kind, team == own)
			_feed.add_user_line(actor, tr(perspective["key"]))


## `battle.notice` (docs/PROTOCOL.md): the centre line and the log line its kind has in the reference, and a `gold`
## siren of its own for "soon" and "dropped" (BattleController.as:1002, StatisticsModel.as:380) - and for the container's
## `container_soon`, which is announced like gold (owner request of 2026-10-14). A notice id already
## shown is ignored, so one notice never sounds twice.
func on_notice(payload: Dictionary) -> void:
	var id: int = int(payload.get("id", 0)) if payload.get("id") is int or payload.get("id") is float else 0
	if id <= _last_notice_id:
		return
	_last_notice_id = id
	var kind: String = str(payload.get("kind", ""))
	var actor_id: String = str(payload.get("playerId", "")) if payload.get("playerId") is String else ""
	var actor_name: String = str(payload.get("playerName", "")) if payload.get("playerName") is String else ""
	var actor: Dictionary = player(actor_id, actor_name) if not actor_id.is_empty() or not actor_name.is_empty() else {}
	if _messages != null:
		var centre: Dictionary = BattleMessages.notice_line(kind, str(actor.get("name", "")))
		if not centre.is_empty():
			_messages.add_message(centre["color"], centre["text"])
	var log_key: String = ""
	match kind:
		"gold_taken":
			log_key = "BATTLE_MSG_GOLD_TAKEN"
		"gold_dropped":
			log_key = "BATTLE_MSG_GOLD_DROPPED"
		"container_taken":
			# Owner request of 2026-10-14: `<name> has taken the container`, in the log as `gold_taken` is. The two
			# container notices are the gold ones with another box: `container_soon` sirens like `gold_soon` below.
			log_key = "BATTLE_MSG_CONTAINER_TAKEN"
		"equipment_changed":
			# EN from BattleController.as:1212 (`logUserAction(json.tank_id, "has changed equipment")`); the RU text in
			# strings.csv ("сменил снаряжение") is an ASSUMPTION — the reference has none (DECISIONS N4).
			log_key = "BATTLE_FEED_EQUIPMENT_CHANGED"
	if _feed != null and not log_key.is_empty() and not actor.is_empty():
		_feed.add_user_line(actor, tr(log_key))
	if kind in ["gold_soon", "gold_dropped", "container_soon"]:
		_play_siren()


## The log's view of a player: `{ name, rank, team }` from the current roster, else from anyone seen this stay, else
## just [param fallback_name] (no rank, no team); {} when nothing names them.
func player(player_id: String, fallback_name: String = "") -> Dictionary:
	if _roster.has(player_id):
		return (_roster[player_id] as Dictionary).duplicate()
	if _seen.has(player_id):
		return (_seen[player_id] as Dictionary).duplicate()
	if not fallback_name.is_empty():
		return {"name": fallback_name, "rank": 0, "team": ""}
	return {}


func get_last_notice_id() -> int:
	return _last_notice_id


## The gold sirens sounding now, oldest first (a copy; for tools).
func siren_voices() -> Array[SirenVoice]:
	return _live_sirens().duplicate()


## Stops and frees every gold siren: the reference's `stopAllSounds` when the battle unloads (client-main
## BattlefieldModel.as:707 objectUnloaded, :355 disconnect; client-to-original BattleRunner.as:285-288 shutdown).
## BattleScreen calls it when the battle is left, and [method _exit_tree] when the screen goes.
func stop_sounds() -> void:
	for voice: SirenVoice in _live_sirens():
		voice.stop()
		voice.queue_free()
	_sirens.clear()


# --- Internals -----------------------------------------------------------------------------------------------------

func _log(who: Dictionary, key: String) -> void:
	if _feed != null and not str(who.get("name", "")).is_empty():
		_feed.add_user_line(who, tr(key))


## The actor's team when the roster no longer has it: the carrier of a taken / dropped flag plays for the other team,
## the capturer for the scoring team, a returner for the flag's own team.
static func _actor_team(kind: String, team: String) -> String:
	if team not in ["red", "blue"]:
		return ""
	var other: String = "blue" if team == "red" else "red"
	return other if kind in ["flag_taken", "flag_dropped"] else team


static func _read_rank(value: Variant) -> int:
	if value is int or value is float:
		return int(value)
	return 0


## Tells the sirens whether this battle is on the Christmas map (called at the start of every battle).
static func set_christmas_map(is_christmas: bool) -> void:
	_christmas_map = is_christmas


## The sound a gold notice plays on this map: the Christmas siren on the Christmas map, the Halloween siren on a Halloween map ([method BonusAssets.skin]), the
## original's `gold` otherwise - and whenever the Halloween file is missing. Null when neither loads.
static func siren_stream() -> AudioStream:
	if _christmas_map and ResourceLoader.exists(CHRISTMAS_GOLD_SOUND):
		var christmas: AudioStream = load(CHRISTMAS_GOLD_SOUND) as AudioStream
		if christmas != null:
			return christmas
	if BonusAssets.skin() == BonusAssets.SKIN_HALLOWEEN and ResourceLoader.exists(HALLOWEEN_GOLD_SOUND):
		var halloween: AudioStream = load(HALLOWEEN_GOLD_SOUND) as AudioStream
		if halloween != null:
			return halloween
	return WeaponAssets.sound(GOLD_SOUND)


## One gold siren for one notice, each a `soundManager.playSound` in the reference (BattleController.as:1002,
## StatisticsModel.as:380; client-to-original GoldBonusesModel.as:56): a voice of its own, so the sirens already sounding
## go on untouched. With [constant MAX_SOUNDS] sounding the new one is dropped, as `playSound` drops it.
func _play_siren() -> void:
	if _live_sirens().size() >= MAX_SOUNDS or not is_inside_tree():
		return
	var stream: AudioStream = siren_stream()
	if stream == null:
		return
	var voice: SirenVoice = SirenVoice.new()
	voice.name = "GoldSiren"
	add_child(voice)
	voice.start(stream)
	_sirens.append(voice)


## [member _sirens] without the voices that have ended or been freed; the roster itself is pruned to it.
func _live_sirens() -> Array[SirenVoice]:
	var live: Array[SirenVoice] = []
	for voice: SirenVoice in _sirens:
		if is_instance_valid(voice) and not voice.is_queued_for_deletion():
			live.append(voice)
	_sirens = live
	return live
