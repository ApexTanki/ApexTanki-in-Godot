extends RefCounted
## How the bots play, for tuning (bot plan phase 17's BOT_STATS; printed only with ARENA_BOT_DIAGNOSTICS=1): per bot,
## the share of its active time it spent stuck (driving with no speed), turning in place, making no headway (under 3 m in
## 3 s while told to drive — rocking or circling in place), with an enemy in its weapon's reach, asking to fire at one and
## actually firing; its target switches and the mean time it kept a target; its shots. Printed every [constant PERIOD_MS].
const PERIOD_MS: int = 30000
## ASSUMPTION (measurement only): "driving" is a throttle above this; "no speed" below STUCK_SPEED m/s.
const DRIVING: float = .3
const STUCK_SPEED: float = .7
const HEADWAY_M: float = 3.0
const HEADWAY_MS: int = 3000
const CROWDED_M: float = 8.0

var _bots: Dictionary = {}
var _next_print: int = 0

func shot(id: String) -> void:
	_entry(id).shots += 1

## One worker frame of bot [param id]: its observation, the command it drives by and whether its trigger is held.
func sample(id: String, view: Dictionary, command: Dictionary, held: bool, refusal: String, dt: float, now_ms: int) -> void:
	var s: Dictionary = _entry(id)
	if not bool(view.get("active", false)):
		s.anchor = null
		return
	s.alive += dt
	var speed: float = float(view.get("speed", 0))
	var throttle: float = absf(float(command.get("throttle", 0)))
	var steer: float = absf(float(command.get("steer", 0)))
	if throttle > DRIVING and speed < STUCK_SPEED:
		s.stuck += dt
		var doing: String = str(command.get("intent", ""))
		s.stuck_by[doing] = float(s.stuck_by.get(doing, 0.0)) + dt
	elif throttle <= DRIVING and steer > .5 and speed < 1.0: s.spin += dt
	var at: Vector3 = Vector3(float(view.position.x), float(view.position.y), float(view.position.z))
	if s.anchor == null or (s.anchor as Vector3).distance_to(at) > HEADWAY_M:
		s.anchor = at
		s.anchor_ms = now_ms
	elif now_ms - int(s.anchor_ms) > HEADWAY_MS and throttle > DRIVING:
		s.no_headway += dt
		var going: String = str(command.get("intent", ""))
		s.headway_by[going] = float(s.headway_by.get(going, 0.0)) + dt
	var reach: float = float((view.get("weapon", {}) as Dictionary).get("range", 80))
	var in_reach: bool = false
	for contact: Dictionary in view.get("visible", []):
		if float(contact.distance) <= reach: in_reach = true
	s.turret = str((view.get("weapon", {}) as Dictionary).get("id", ""))
	if in_reach and bool(view.get("canFire", false)):
		s.ready += dt
		if not held: s.ready_idle += dt
		if not bool(command.get("fire", false)):
			var why: String = str(command.get("fireHold")) if command.get("fireHold") != null else ("no_target" if command.get("target") == null else "other")
			# How far off the gun is (the command's turret = clamp(error × 1.5)): slewing to a target, or just outside the hull.
			if why == "aim":
				var off: float = absf(float(command.get("turret", 0))) / 1.5
				why = "aim<0.1" if off < .1 else ("aim<0.5" if off < .5 else "aim_slew")
				if why == "aim_slew" and now_ms >= int(s.get("slew_print", 0)):
					s.slew_print = now_ms + 4000
					var bearing: Variant = null
					for contact: Dictionary in view.get("visible", []):
						if str(contact.id) == str(command.get("target")): bearing = contact.get("aimYaw")
					print("BOT_SLEW ", JSON.stringify({"id": id, "intent": command.get("intent"), "aimYaw": command.get("aimYaw"),
						"gunYaw": view.get("gunYaw"), "hullYaw": view.get("hullYaw"), "targetBearing": bearing, "turret": command.get("turret"),
						"rate": command.get("aimYawRate"), "throttle": command.get("throttle"), "steer": command.get("steer"), "speed": view.get("speed")}))
			s.holds[why] = float(s.holds.get(why, 0.0)) + dt
	# TDM spacing (bot plan row 15: nearest ally >= 8 m while engaged): fighting with a teammate closer than that.
	if in_reach:
		for ally: Dictionary in view.get("allies", []):
			var mate: Vector3 = Vector3(float(ally.position.x), float(ally.position.y), float(ally.position.z))
			if mate.distance_to(at) < CROWDED_M:
				s.crowded += dt
				break
	if in_reach:
		s.engaged += dt
		if bool(command.get("fire", false)): s.wants_fire += dt
		if held: s.firing += dt
		elif bool(command.get("fire", false)):
			var why: String = refusal if not refusal.is_empty() else "unknown"
			s.refusals[why] = float(s.refusals.get(why, 0.0)) + dt
	var target: String = str(command.get("target")) if command.get("target") != null else ""
	if target != s.target:
		if not target.is_empty() and not str(s.target).is_empty(): s.switches += 1
		if not str(s.target).is_empty():
			s.held_total += float(now_ms - int(s.target_ms)) * .001
			s.held_count += 1
		s.target = target
		s.target_ms = now_ms
	var intent: String = str(command.get("intent", ""))
	s.intents[intent] = float(s.intents.get(intent, 0.0)) + dt

## Prints and restarts the statistics every [constant PERIOD_MS].
func flush(now_ms: int) -> void:
	if _next_print == 0: _next_print = now_ms + PERIOD_MS
	if now_ms < _next_print: return
	_next_print = now_ms + PERIOD_MS
	var all: Dictionary = {"alive": 0.0, "stuck": 0.0, "spin": 0.0, "no_headway": 0.0, "engaged": 0.0, "wants_fire": 0.0,
		"firing": 0.0, "switches": 0, "held_total": 0.0, "held_count": 0, "shots": 0, "ready": 0.0, "ready_idle": 0.0, "crowded": 0.0,
		"refusals": {}, "holds": {}, "stuck_by": {}, "headway_by": {}}
	var bots: Dictionary = {}
	for id: String in _bots:
		var s: Dictionary = _bots[id]
		for key: String in all:
			if not key in ["refusals", "holds", "stuck_by", "headway_by"]: all[key] += s[key]
		for key: String in s.stuck_by: all.stuck_by[key] = float(all.stuck_by.get(key, 0.0)) + float(s.stuck_by[key])
		for key: String in s.headway_by: all.headway_by[key] = float(all.headway_by.get(key, 0.0)) + float(s.headway_by[key])
		for key: String in s.holds: all.holds[key] = float(all.holds.get(key, 0.0)) + float(s.holds[key])
		for key: String in s.refusals: all.refusals[key] = float(all.refusals.get(key, 0.0)) + float(s.refusals[key])
		bots[id] = _shares(s)
	print("BOT_STATS ", JSON.stringify({"all": _shares(all), "bots": bots}))
	_bots.clear()

func _shares(s: Dictionary) -> Dictionary:
	var alive: float = maxf(float(s.alive), .001)
	var engaged: float = maxf(float(s.engaged), .001)
	var out: Dictionary = {"aliveS": snappedf(float(s.alive), .1), "stuck": snappedf(s.stuck / alive, .001),
		"spin": snappedf(s.spin / alive, .001), "noHeadway": snappedf(s.no_headway / alive, .001),
		"engaged": snappedf(s.engaged / alive, .001), "wantsFire": snappedf(s.wants_fire / engaged, .001),
		"firing": snappedf(s.firing / engaged, .001), "switchesPerMin": snappedf(float(s.switches) / alive * 60, .1),
		"meanTargetS": snappedf(float(s.held_total) / maxf(float(s.held_count), 1), .1), "shots": s.shots,
		"readyIdle": snappedf(float(s.ready_idle) / maxf(float(s.ready), .001), .001), "shotsPerMin": snappedf(float(s.shots) / alive * 60, .1),
		"crowdedWhileEngaged": snappedf(float(s.crowded) / engaged, .001)}
	if s.has("turret"): out["turret"] = s.turret
	if s.has("refusals"):
		var refusals: Dictionary = {}
		for key: String in s.refusals: refusals[key] = snappedf(float(s.refusals[key]) / maxf(float(s.wants_fire), .001), .01)
		out["refusedShare"] = refusals
	if s.has("holds"):
		var holds: Dictionary = {}
		for key: String in s.holds: holds[key] = snappedf(float(s.holds[key]) / maxf(float(s.ready), .001), .01)
		out["heldShare"] = holds
	if s.has("stuck_by"):
		var stuck_by: Dictionary = {}
		for key: String in s.stuck_by: stuck_by[key] = snappedf(float(s.stuck_by[key]) / alive, .01)
		out["stuckBy"] = stuck_by
		var headway_by: Dictionary = {}
		for key: String in s.headway_by: headway_by[key] = snappedf(float(s.headway_by[key]) / alive, .01)
		out["noHeadwayBy"] = headway_by
	if s.has("intents"):
		var intents: Dictionary = {}
		for key: String in s.intents: intents[key] = snappedf(float(s.intents[key]) / alive, .01)
		out["intents"] = intents
	return out

func _entry(id: String) -> Dictionary:
	if not _bots.has(id):
		_bots[id] = {"alive": 0.0, "stuck": 0.0, "spin": 0.0, "no_headway": 0.0, "engaged": 0.0, "wants_fire": 0.0,
			"firing": 0.0, "switches": 0, "target": "", "target_ms": 0, "held_total": 0.0, "held_count": 0, "shots": 0,
			"anchor": null, "anchor_ms": 0, "intents": {}, "refusals": {}, "ready": 0.0, "ready_idle": 0.0, "turret": "", "holds": {}, "stuck_by": {}, "headway_by": {}, "crowded": 0.0}
	return _bots[id]
