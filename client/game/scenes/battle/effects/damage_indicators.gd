class_name BattleDamageIndicators
extends Control
## The damage numbers of a battle: the original's `DamageIndicatorModel` (client-to-original
## alternativa/tanks/models/tank/damageindicator/DamageIndicatorModel.as) and the pool and frame loop that the
## battlefield's graphic-effects list gives its `DamageIndicatorEffect` ([DamageIndicatorEffect]). One node under the
## battle's `%Hud`, right behind the user titles, so a number is drawn over the 3D scene and under the HUD panels — the
## original puts the sprite into the scene's front container (DamageIndicatorEffect.as:62-66).
##
## [b]Who sees a number[/b]: the SHOOTER, and only the shooter. The model's one entry point is
## `showDamageForShooter(Vector<TargetTankDamage>)` (:27-52), called on the shooter's client with the targets its shot
## damaged; every other client is told nothing. Here the server's `battle.damaged` / `battle.healed` go to the whole battle,
## so the filter is [code]sourcePlayerId == the local player[/code] ([method on_damaged] / [method on_healed]).
## A tank's own damage on itself is never shown (a thunder splash or a ricochet that comes back into its shooter's face):
## the reference server sends `damage_tank` only to a damager who is not the victim (server-main
## gtanks/battles/TankKillModel.java:155-158 `if (damager != controller)`), and nothing in the model draws a number over the
## shooter's own tank. Likewise a heal (the isida's) is shown over the tank that was healed and never over the healer's own
## (TankKillModel.java:212-214 sends the healer a `heal_tank` only `healer != target`), which also keeps the repair kit's
## self-heal ticks and the isida's self-heal off the screen. One exception is RSC's (2026-10-23, ISIDA-25): the local tank
## that another player's isida healed sees that heal while it is still hurt after it ([method on_healed]).
##
## [b]Where[/b] (:35-49): the target's last hit point when it has one — here the `point` of the `battle.damaged`, the world
## point the shooter's hit report named — else its turret mount (`getTurret3D()` x, y, z). A `point` of exactly (0, 0, 0)
## is "no hit point": the server writes the zero vector for a hit that has none (a burn tick,
## server/src/Arena.Server/Battles/CombatService.cs:1172-1174).
##
## [b]What it says[/b]: the damage as the server rolled it, cut to a whole number — the original's `int` parameter
## (`start(origin, color, int)`, DamageIndicatorEffect.as:54) and `Math.floor(damage)` in client-main
## BattleController.as:1139. The colour is the type's (`getEffectColor`, :54-67): FATAL red, CRITICAL yellow, HEAL green,
## anything else white — [constant COLOR_FATAL] etc.
##
## [b]Which type[/b]: the original's server picks it (`TargetTankDamage.damageIndicatorType`; the closed server is not in
## the reference tree), so this is the closest reading of what the wire carries:
## [br]- FATAL — the hit leaves the target at 0 health. The reference server's own `damage_tank` marks exactly this case, with its
## `killedTank` flag, and the client colours that red (client-main alternativa/tanks/models/battlefield/effects/DamageEffect.as:33-44
## — type 1 red, 2 green, otherwise white; server-main TankKillModel.java:155-158);
## [br]- CRITICAL — `critical: true` (smoky's critical hit, docs/RSC_PORT_SPEC.md §4.2), the only critical the wire has;
## [br]- HEAL — [code]battle.healed[/code];
## [br]- NORMAL otherwise. ASSUMPTION: a hit that is both critical and a kill is FATAL (the reference's enum carries one
## type per damage entry and the client maps no combination; a kill is the more telling thing to see).
##
## [b]The player's setting[/b]: the settings dialog's "Show damage" box (client-main gui/settings/tabs/game/GameSettingsTab.as:36,
## SettingEnum.SHOW_DAMAGE `showDamage`, ISettingsService.showDamage default true) — [method SettingsStore.get_show_damage].
## Off, nothing is drawn.
##
## [b]Cost[/b]: a number is a pooled node with one Label and one CanvasGroup; a finished one goes back to the pool, so a stream
## of hits (the vulcan's tick, the isida's beam) allocates nothing after the first seconds. ASSUMPTION: the original has no
## cap; here at most [constant MAX_ACTIVE] numbers live at once and the oldest is recycled for the next. The fastest ticking
## weapon, the vulcan, ticks every 250 ms (CombatService.VulcanTickPeriodMs; the three beams every 500 ms), so a number's 2.1 s
## life holds about nine per target: 64 covers seven vulcan targets at once, which a shooter cannot hold in his sights.

## `DamageIndicatorType` (projects/tanks/client/battlefield/models/user/damageindicator/DamageIndicatorType.as:9-12).
const TYPE_NORMAL: int = 0
const TYPE_CRITICAL: int = 1
const TYPE_FATAL: int = 2
const TYPE_HEAL: int = 3
## `ColorConstants.WHITE` / `USER_TITLE_YELLOW` / `USER_TITLE_RED` / `GREEN_TEXT` (client-main forms/ColorConstants.as:14, :40,
## :36, :28), as the original writes them: decimal 0xRRGGBB.
const COLOR_NORMAL: int = 16777215
const COLOR_CRITICAL: int = 14207247
const COLOR_FATAL: int = 15741974
const COLOR_HEAL: int = 381208
## ASSUMPTION: see "Cost".
const MAX_ACTIVE: int = 64

## Live numbers, oldest first (the draw order: a new one is last, so on top).
var _active: Array[DamageIndicatorEffect] = []
## Finished numbers waiting for the next hit (the original's object pool).
var _pool: Array[DamageIndicatorEffect] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(delta: float) -> void:
	if _active.is_empty():
		return
	advance(delta * 1000.0, get_viewport().get_camera_3d())


## One frame of every live number, [param delta_ms] milliseconds long: the motion of each (`play`), the ones that ended back
## to the pool, then the survivors put on screen through [param camera]. [method _process] is the only caller in a battle;
## a tool that steps time by hand calls it too.
func advance(delta_ms: float, camera: Camera3D) -> void:
	var index: int = _active.size() - 1
	while index >= 0:
		var effect: DamageIndicatorEffect = _active[index]
		if not effect.play(delta_ms):
			_release(index)
		index -= 1
	for effect: DamageIndicatorEffect in _active:
		effect.place(camera)


## `showDamageForShooter` for one `battle.damaged` payload (DamageIndicatorModel.as:27-52): draws the number when
## [param own_id] is the shooter ([code]sourcePlayerId[/code]) and not the victim, the damage is at least one whole point and
## the player has "Show damage" on. [param turret_origin] is the victim's turret mount in world metres, where the number goes
## when the hit named no point (:44-47). The caller has already settled that there is a living target to draw over (the
## model's `_local_2.target != null`). Returns the effect, or null when nothing was drawn.
func on_damaged(payload: Dictionary, own_id: String, turret_origin: Vector3) -> DamageIndicatorEffect:
	if own_id.is_empty() or _text_of(payload, "sourcePlayerId") != own_id or _text_of(payload, "playerId") == own_id:
		return null
	var amount: int = whole_damage(payload.get("damage"))
	if amount <= 0:
		return null
	return show_number(hit_origin(payload, turret_origin), type_of_hit(payload), amount)


## The same for one `battle.healed` payload: a green number over the healed tank (`HEAL`, :62-63), to the healer — and to
## the local tank another player healed, while it is still hurt after the heal (RSC, audit ISIDA-25): RSC's server sends the
## healed target its own `damage_tank … HEAL` only then (K/battles/weapons/IsidaWeaponHandler.kt:83-90), and its client
## draws every `damage_tank` it receives over that tank (AS/obfuscation/hewug/Zogy.as:24-49). Its number is RSC's rule:
## below full health the server's heal was not cut, so `amount` is the tick's whole heal, the number RSC prints (the heal
## itself is the data value of owner decision O-W8, docs/RSC_PORT_SPEC.md §8.1). A heal that fills the tank up
## shows the healed tank nothing, as RSC; a tank's heal on itself (the repair kit, the isida's self-heal) stays off the
## screen. The wire carries no hit point for a heal, so the number rises from the target's turret mount.
func on_healed(payload: Dictionary, own_id: String, turret_origin: Vector3) -> DamageIndicatorEffect:
	var source: String = _text_of(payload, "sourcePlayerId")
	var target: String = _text_of(payload, "playerId")
	if own_id.is_empty() or source.is_empty() or source == target:
		return null
	if source != own_id and (target != own_id or not _still_hurt(payload)):
		return null
	var amount: int = whole_damage(payload.get("amount"))
	if amount <= 0:
		return null
	return show_number(turret_origin, TYPE_HEAL, amount)


## `DamageIndicatorEffect.start(origin, color, value)` (:54-59): takes a number from the pool (or makes one), starts it and
## puts it on top. Null when the player has "Show damage" off. [param lean] is for a tool that wants a fixed picture
## (see [method DamageIndicatorEffect.start]).
func show_number(origin: Vector3, type: int, amount: int, lean: Vector2 = Vector2(NAN, NAN)) -> DamageIndicatorEffect:
	if not SettingsStore.get_show_damage():
		return null
	var effect: DamageIndicatorEffect = null
	if _active.size() >= MAX_ACTIVE:
		# The oldest is the one nearest to fading out; it makes room.
		effect = _active.pop_front()
	elif not _pool.is_empty():
		effect = _pool.pop_back()
	else:
		effect = DamageIndicatorEffect.new()
		add_child(effect)
	move_child(effect, -1)
	effect.start(origin, color_of(type), amount, lean)
	_active.append(effect)
	return effect


## The numbers on screen now, oldest first (tools).
func active_effects() -> Array[DamageIndicatorEffect]:
	return _active


## How many finished numbers wait in the pool (tools).
func pooled_count() -> int:
	return _pool.size()


## Drops every number at once (`kill()` on each, then back to the pool) — a battle that ends or restarts.
func clear() -> void:
	while not _active.is_empty():
		_release(_active.size() - 1)


## `getEffectColor` (DamageIndicatorModel.as:54-67), 0xRRGGBB.
static func color_of(type: int) -> int:
	match type:
		TYPE_FATAL:
			return COLOR_FATAL
		TYPE_CRITICAL:
			return COLOR_CRITICAL
		TYPE_HEAL:
			return COLOR_HEAL
	return COLOR_NORMAL


## The type of one `battle.damaged` payload: FATAL when the hit leaves its target at zero health, else CRITICAL when it carries
## `critical: true`, else NORMAL (see "Which type").
static func type_of_hit(payload: Dictionary) -> int:
	var health: Variant = payload.get("health")
	if (health is float or health is int) and float(health) <= 0.0:
		return TYPE_FATAL
	if payload.get("critical") == true:
		return TYPE_CRITICAL
	return TYPE_NORMAL


## Where a hit's number starts: the payload's `point` (the target's last hit point, DamageIndicatorModel.as:39-43) when it is a
## real point, else [param turret_origin] (:44-47).
static func hit_origin(payload: Dictionary, turret_origin: Vector3) -> Vector3:
	var value: Variant = payload.get("point")
	if value is Dictionary:
		var fields: Dictionary = value
		var point: Vector3 = Vector3(_number_of(fields, "x"), _number_of(fields, "y"), _number_of(fields, "z"))
		if point.is_finite() and not point.is_zero_approx():
			return point
	return turret_origin


## The number a payload's damage reads as: the whole part, 0 for anything that is not a finite number (the original's
## `int` parameter, DamageIndicatorEffect.as:54; client-main BattleController.as:1139 `Math.floor`).
static func whole_damage(value: Variant) -> int:
	if not (value is float or value is int):
		return 0
	var amount: float = float(value)
	if not is_finite(amount):
		return 0
	return int(floorf(amount))


## Back to the pool: [param index] of [member _active].
func _release(index: int) -> void:
	var effect: DamageIndicatorEffect = _active[index]
	_active.remove_at(index)
	effect.kill()
	_pool.append(effect)


## True when the payload's `health` is a number below its `maxHealth` (RSC's `targetTank.health < maxHealth` after the
## heal, IsidaWeaponHandler.kt:83).
static func _still_hurt(payload: Dictionary) -> bool:
	var health: float = _number_of(payload, "health")
	var max_health: float = _number_of(payload, "maxHealth")
	return is_finite(health) and is_finite(max_health) and health < max_health


static func _text_of(source: Dictionary, key: String) -> String:
	var value: Variant = source.get(key)
	return value as String if value is String else ""


## A JSON number from [param source], NAN when the key is missing or not one.
static func _number_of(source: Dictionary, key: String) -> float:
	var value: Variant = source.get(key)
	if value is float or value is int:
		return float(value)
	return NAN
