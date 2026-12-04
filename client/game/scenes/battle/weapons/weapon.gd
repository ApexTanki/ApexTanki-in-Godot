class_name Weapon
extends Node3D
## One tank's weapon (docs/WEAPONS_SPEC.md §2). Owned by a [PlayerTank] and parented under its
## %TurretRoot, so it inherits the turret's yaw for free and the turret's own basis is the gun's:
## −Z is the shot direction, +X the elevation axis a vertical auto-aim fan turns about, and +Z the
## direction the recoil shoves the hull.
##
## The original has no object like this. `WeaponCommonModel` is simultaneously the weapon of every
## tank in the battle and keeps per-tank state in `ClientObject` dictionaries keyed by the model
## class (WeaponCommonModel.as:71-91), which is where four of its shipped bugs come from — two tanks
## with one turret id share one state block, `SmokySFXModel` keeps the shot-effect id in a *static*
## field where the last caller wins (SmokySFXModel.as:47-48), the `sessionId` is a random number in
## 10 000, and one light is held per model rather than per shot. One node per tank is both the
## Godot-natural shape and the fix; nothing in the original's behaviour depends on the sharing.
##
## Order of operations inside one frame, transcribed from WeaponCommonModel.as:275-314:
##   1. the trigger edge is read — a press calls [method activate], a release [method deactivate];
##   2. a press and a release inside the same frame still get one [method tick] between them, which
##      is what makes a single tap always fire (WeaponCommonModel.as:163) and is exactly what
##      [method try_fire] does for the tank's own fire action;
##   3. [method tick] returns the 0..1 value the HUD bar draws — the reload cycle for a gun, the
##      energy or heat gauge for the weapons that have one.
##
## Subclasses override [method _fire_shot] (and, for the held weapons, [method tick]); everything
## the eleven turrets share — the gun frame, the recoil, the impulse conversion and the effect
## field — lives here.
##
## --- Shared engine API of the RSC port (docs/RSC_PORT_SPEC.md §3.1) ------------------------------
## Nine turrets run on RSC rules ([method WeaponStats.is_rsc]); hammer and vulcan keep the TankiVerse
## ones (D3). What the families build on:
##   [method impulse_per_coeff]        N·s per coefficient point of THIS turret: 1 650 (RSC, §1.6) or 1 500
##                                     (hammer, vulcan). [method apply_impulse_coeff] and
##                                     [method apply_kickback] use it; never multiply by
##                                     [constant IMPULSE_PER_COEFF] yourself.
##   [method apply_kickback]           `(index, at_barrel_origin := false, coeff := NAN)`: the recoil at the
##                                     muzzle (default) or at the barrel origin (smoky, thunder, §3.1.7), of
##                                     `kickback_coeff` or an explicit coefficient (shaft recoils with its
##                                     `impact_coeff`, `WP/shaft/Fofewago.as:185`).
##   [method is_turret_above_ground]   RSC `BattleUtils.cetyryju` (§3.1.3): the hull-centre → barrel-origin
##                                     segment is clear of the map. False → the shot fires with no hit.
##   [method barrel_hits_map]          RSC `BattleUtils.kakogylyh`: a map ray of barrel length from the barrel
##                                     origin along the gun is blocked (twins and ricochet then shoot along
##                                     the gun axis, `O/venu/Duq.as:164,178-181`, `O/fatik/Docokesy.as:183-194`).
##   [method gun_frame]                the RSC `AllGlobalGunParams` of one barrel for [WeaponTargetSystem].
##   [method auto_aim]                 the RSC sector targeting of this turret (§3.1.4: smoky, thunder,
##                                     twins, railgun, the shaft quick shot) → [WeaponTargetSystem.Result],
##                                     null for every other turret.
##   [method hit_collision_mask], [method shooter_exclude]
##                                     what this turret's rays and shells hit and leave out: RSC's WEAPON group —
##                                     the map and every tank's weapon-hit volume, the turret boxes and standing
##                                     wrecks included ([constant RSC_HIT_COLLISION_MASK]) — with both bodies of the
##                                     shooter left out ([method PlayerTank.weapon_ray_exclude]) for the nine RSC
##                                     turrets; [constant HIT_COLLISION_MASK] and the chassis for hammer, vulcan and
##                                     the striker. A result's collider is resolved with [method PlayerTank.tank_of].
##   [method auto_aim_hit]             the first hit [method auto_aim] resolves, or the legacy vertical fan's
##                                     hit for the turrets without sector targeting — the bots' "what would
##                                     my shot hit now" ([code]client/game/server_sim/bot_weapon_bridge.gd[/code]).
##   [method last_shot_dummy]          inside [signal shot_fired]: the shot is RSC's `fire_dummy` (twins, ricochet,
##                                     railgun) — `battle.shot.dummy` (WC-11).
##   [method reports_local_point], [method local_point_of]
##                                     WC-1: which rows' direct hits carry the victim-local point, and the point in
##                                     the victim's own frame (`BattleUtils.globalToLocal`).
##   [method stamp_reload], [method reload_left_ms]
##                                     the RSC reload clock: `next = now + reload` stamped BEFORE the shot
##                                     resolves (`WP/smoky/Fiwyge.as:124`), status `1 − (next − now)/reload`.
##   [Weapon.EnergyClock]              the RSC time-origin energy pool shared by the stream weapons
##                                     (`O/vynoq/Luzim.as:282-298`), ricochet (`O/fatik/Docokesy.as:206-214`),
##                                     isida (`O/beteg/Futybywil.as:404-425`) and shaft (`WP/shaft/Hora.as:375-379`).

## A shot went off: [param origin] is the barrel origin it was traced from, [param direction] the
## gun axis, [param muzzle_index] which barrel. Two families say more: a shell (twins, hammer, ricochet)
## reports its muzzle and the AUTO-AIMED direction it was launched along — the original's `dirToTarget`
## (PlasmaModel.as:266-272, SnowmanModel.as:329-334, RicochetModel.as:362-367) — and shaft's aimed shot the
## camera it was traced from. The presentation listens to this, never the simulation.
signal shot_fired(origin: Vector3, direction: Vector3, muzzle_index: int)
## The shot resolved onto something. [param victim] is the [PlayerTank] that was hit, or null for
## the map. [param distance] is metres from the barrel origin.
signal target_hit(world_point: Vector3, normal: Vector3, victim: Node3D, distance: float)
## The shot would take [param amount] HP off [param victim] (a negative amount is isida's heal). No
## weapon writes anybody's health on this client — combat is the server's (docs/WEAPONS_SPEC.md §5)
## — so this is the number the battle screen will put on the wire, and nothing more, until then.
signal damage_dealt(victim: Node3D, amount: float, world_point: Vector3)
## A held weapon let go of its trigger on its own — firebird's overheat, freeze's empty pool, isida's
## spent charge — while the player may still be holding the key. The original owes the server the same
## release for it as for the player's own: `deactivateWeapon(time, true)` → `stopFireCommand` (client-main
## FlamethrowerModel.as:152-156, :240-250; FreezeModel.as:136-148, :164; HealingGunModel.as:229-246, :255),
## so [BattleScreen] sends `battle.shot.stop` on it exactly as on the key's release edge, and the other
## clients' copies of this weapon end the burst when this one does.
signal released_by_weapon()
## A charge started — the press edge of a weapon that charges before it fires (the railgun alone): the original's
## `startFireCommand` → `battle;start_fire` at the press (client-main RailgunModel.as:288, :292-295). Only a LOCAL weapon
## emits it; [BattleScreen] sends it as `battle.charge`, and every other client shows the charge on this tank
## ([method replay_charge]). [param muzzle_index] is the barrel the charge is drawn at.
signal charge_started(muzzle_index: int)

# --- The force scale (docs/RSC_PORT_SPEC.md §1.6; docs/WEAPONS_SPEC.md §2.5) -----------------------

## `WeaponConst.BASE_IMPACT_FORCE` = 5 000 000 (RSC `WP/WeaponConst.as:9`; the same literal as the TankiVerse
## client's weapon/WeaponConst.as:6): every `impactForce` / `kickback` point is multiplied by this to become
## a force in the original's centimetre units (`O/mobakobup/Tiwo.as:29-34`).
const AS3_BASE_IMPACT_FORCE: float = 5000000.0
## Centimetre units to metres, so the product above becomes newtons (ASSUMPTION A-1: the reference never
## converts force to SI; this is Arena's existing convention, `CombatService.cs` ImpulseNewtonSecondsPerCoeff).
const AS3_FORCE_TO_NEWTONS: float = 0.01
## RSC's physics step: `update(33)` with `dt = 33/1000` (`AS/alternativa/tanks/battle/BattleRunner.as:28,30`).
## A force goes into the body's accumulator for exactly one step (`AS/alternativa/physics/Body.as:265-281,
## 376-378`; `PhysicsScene.as:219-228`), so one `addWorldForceScaled` is an impulse of `F × 0.033 s`.
const AS3_STEP_SECONDS: float = 0.033
## The TankiVerse client's `PHYSICS_STEP_MILLIS = 30` (battlefield/BattlefieldModel.as:145), the step hammer
## and vulcan were tuned against and keep (docs/RSC_PORT_SPEC.md D3).
const TANKIVERSE_STEP_SECONDS: float = 0.03
## One coefficient point is this many newton-seconds for the nine RSC turrets: 5 000 000 × 0.01 × 0.033 =
## 1 650 N·s (spec §1.6). A smoky M0 shot's 1.75 impact is 2 887.5 N·s (spec §2.1). Read it through
## [method impulse_per_coeff], which also knows hammer's and vulcan's scale.
const IMPULSE_PER_COEFF: float = AS3_BASE_IMPACT_FORCE * AS3_FORCE_TO_NEWTONS * AS3_STEP_SECONDS
## Hammer's and vulcan's scale, unchanged (D3): 5 000 000 × 0.01 × 0.03 = 1 500 N·s per point.
const TANKIVERSE_IMPULSE_PER_COEFF: float = AS3_BASE_IMPACT_FORCE * AS3_FORCE_TO_NEWTONS * TANKIVERSE_STEP_SECONDS

## What a ray of hammer, vulcan and the striker may hit: the map (layer 1, PlayerTank.RAY_COLLISION_MASK) and the chassis
## of an active tank (layer 2, [constant PlayerTank.ACTIVE_TANK_LAYER]) — decision 1 keeps their behaviour (lead ruling
## D4: no turret boxes, and their rays pass wrecks). The shooter's own body is excluded by RID, which is what the
## original's `GunPredicate` does (shared/CommonTargetSystem.as:131-139). [method hit_collision_mask] picks the mask.
const HIT_COLLISION_MASK: int = 1 | 2
## RSC's WEAPON group as Arena lays it out: the map (layer 1) and every tank's weapon-hit volume (layer 4,
## [constant PlayerTank.TANK_HIT_LAYER]) — the full tank box and the turret's box helpers, a standing wreck's included
## (`O/kyre/Myw.as:12`; `Tank.as:476-488,807-815`; `Cuqubyci.as:90-98`; `TankModel.as:1094,1098`). The nine RSC turrets
## cast with it ([method hit_collision_mask]); hammer, vulcan and the striker keep [constant HIT_COLLISION_MASK].
const RSC_HIT_COLLISION_MASK: int = 1 | PlayerTank.TANK_HIT_LAYER
## The map alone (layer 1) — RSC's `Myw.dyhan` STATIC group, which `BattleUtils.cetyryju` and
## `kakogylyh` cast against (`AS/alternativa/tanks/battle/BattleUtils.as:133-151`).
const STATIC_GROUP_MASK: int = 1

## The numbers this weapon runs on. Never null after [method setup].
var stats: WeaponStats = null
## Independent of turret modification, model skin and alterations; replicated in the spawn loadout.
var shot_effect_id: String = ""
## False for a weapon replaying another tank's shot off the wire — the one on a [RemoteTank]
## ([method RemoteTank._build_weapon] clears it). Everything a shot LOOKS and SOUNDS like is
## identical; what it can DO to a body is not: a non-local weapon never pushes anybody, the local
## tank above all, because the server already sends the real knockback as `battle.damaged`
## (docs/WEAPONS_SPEC.md §2.10, §2.13). Its damage and hit reports are emitted like any other's and
## nothing listens to them — [BattleScreen] connects those two signals for the local weapon only.
var is_local: bool = true

## The tank that owns this weapon.
var _tank: PlayerTank = null
## %TurretRoot — this node's parent, kept so the gun frame does not walk the tree per shot.
var _turret: Node3D = null
## Where effects, decals and sounds are put. Never null after [method setup]: WeaponField makes one
## when the scene has none, so a dev tool needs no battle screen.
var _field: WeaponField = null
## The trigger, as the input or the wire left it.
var _trigger_pressed: bool = false
## `nextReadyTime` (SmokyModel.as:57): the millisecond the weapon may fire again, on the same clock
## as [method Time.get_ticks_msec].
var _next_ready_ms: int = 0
## How many shots this weapon has fired since it was built. Only [method try_fire] reads it, to
## answer whether the tick it drove actually produced a shot.
var _shots: int = 0
## RSC's `fire_dummy` (railgun `O/zoniseg/Gyly.as:176-179`, twins `O/venu/Duq.as:183-186`, ricochet
## `O/fatik/Docokesy.as:196-199`): whether the shot being reported is a dummy — set by the families that have one, before
## their [signal shot_fired] ([method last_shot_dummy]). Never set by any other.
var _last_shot_dummy: bool = false


## Binds the weapon to its tank. Called by [method PlayerTank.setup] right after the model is built,
## so [method PlayerTank.get_muzzle_local] already answers with the new turret's markers.
func setup(tank: PlayerTank, weapon_stats: WeaponStats) -> void:
	_tank = tank
	_turret = get_parent() as Node3D
	stats = weapon_stats
	shot_effect_id = str(tank.get_meta(&"shot_effect_id", ""))
	_field = WeaponField.for_node(self)
	reset()
	_on_setup()


## Subclass hook: the stats are in place and the tank is known. Nothing here by default.
func _on_setup() -> void:
	pass


## The trigger went down (`IWeaponController.activateWeapon`).
func activate(now_ms: int) -> void:
	_trigger_pressed = true


## The trigger came up (`IWeaponController.deactivateWeapon`). [param notify] is the original's
## `sendServerCommand`: false when the release is local bookkeeping (a respawn, a top-bar dialog taking
## the controls) rather than the player letting go.
func deactivate(now_ms: int, notify: bool = true) -> void:
	_trigger_pressed = false


## The weapon's own gauge releases the trigger (see [signal released_by_weapon]): the release as the
## original makes it, `deactivateWeapon(time, true)`, and the signal the wire hears it by. Only a LOCAL
## weapon announces it — a replayed copy's gauge running out is this client's bookkeeping, and nothing
## listens to a copy anyway.
func release_by_weapon(now_ms: int) -> void:
	deactivate(now_ms, true)
	if is_local:
		released_by_weapon.emit()


## The tank lost its controls with the trigger down — a top-bar dialog over the battle
## (BattleScreen._set_dialog_open), a loading screen, a tool: the frozen
## input will never send the release, so the tank lets go on the player's behalf. For every gun that is
## the ordinary release; a weapon for which the release is itself an action (shaft's fires the aimed shot)
## overrides it.
func on_controls_lost(now_ms: int) -> void:
	deactivate(now_ms, true)


## One frame of the weapon, on the idle clock (docs/WEAPONS_SPEC.md §2.6). Returns the 0..1 HUD
## value: 1 when the weapon is ready, walking 0 → 1 while it reloads. The base implementation is the
## reload gate every gun shares; a subclass that fires overrides [method _fire_shot], not this.
func tick(now_ms: int, delta_ms: int) -> float:
	if not _trigger_pressed or now_ms < _next_ready_ms:
		return get_indicator(now_ms)
	# The original sets the next ready time BEFORE resolving the shot (SmokyModel.as:172), so a
	# shot that resolves onto nothing still costs a full reload.
	_next_ready_ms = now_ms + _reload_ms()
	_shots += 1
	_fire_shot(now_ms)
	return 0.0


## Subclass hook: resolve one shot — effects, trace, recoil, impact. The reload gate has already run
## and [member _shots] has already been counted.
func _fire_shot(now_ms: int) -> void:
	pass


## One tick driven by the tank's own fire action: press, tick, release — which is exactly what a
## single tap does in the original, where a press and a release inside one frame still get one
## update between them (WeaponCommonModel.as:163). True when the tick produced a shot.
func try_fire(now_ms: int) -> bool:
	var before: int = _shots
	var was_pressed: bool = _trigger_pressed
	activate(now_ms)
	tick(now_ms, 0)
	if not was_pressed:
		deactivate(now_ms, false)
	return _shots > before


## The HUD value without advancing anything: 1 when ready, `1 + (now − ready) / reload` while the
## cycle runs — the original's own expression (SmokyModel.as:167-170), which is the same number as
## PlayerTank's `1 − left / reload`.
func get_indicator(now_ms: int) -> float:
	var reload_ms: int = _reload_ms()
	if now_ms >= _next_ready_ms or reload_ms <= 0:
		return 1.0
	return clampf(1.0 + float(now_ms - _next_ready_ms) / float(reload_ms), 0.0, 1.0)


## The RSC reload clock's stamp: `nextTime = now + reload`, set BEFORE the shot resolves, so a shot that
## lands on nothing still costs a full reload (`WP/smoky/Fiwyge.as:124`; thunder `O/jihadufef/Masevyfe.as:137`,
## railgun `O/zoniseg/Gyly.as:161`, twins `O/venu/Duq.as:145`, ricochet `O/fatik/Docokesy.as:161`, shaft
## `WP/shaft/Hora.as:495,597`). [method tick] does the same for the plain guns; this is for a family that
## runs its own clock (railgun's charge, shaft's two shots, ricochet's energy gate).
func stamp_reload(now_ms: int) -> void:
	_next_ready_ms = now_ms + _reload_ms()


## Milliseconds until the reload clock lets the weapon fire again, 0 when it already may. The RSC status
## `1 − (nextTime − now)/reload` (`WP/smoky/Fiwyge.as:102-106`) is [method get_indicator].
func reload_left_ms(now_ms: int) -> int:
	return maxi(_next_ready_ms - now_ms, 0)


## The wait, in seconds, that the HUD's own shadow cycle (PlayerTank.reload_started) should time for
## the shot that just went off. The gate's own [code]reloadMsec[/code] for every gun; a weapon whose wait
## is not one fixed number — hammer, whose rounds inside a clip and whose last round wait differently —
## overrides it.
func reload_seconds_for_hud() -> float:
	return stats.reload_seconds


## True when the weapon would fire on a trigger press right now.
func is_ready(now_ms: int) -> bool:
	return now_ms >= _next_ready_ms


## True while the trigger is down as the input or the wire left it. On a replayed held weapon that is
## from `battle.shot.fired` until `battle.shot.stopped`, a death, a respawn, or the gauge letting go on
## its own — what [method RemoteTank._release_if_owner_silent] watches. A gun's replay never presses it.
func is_trigger_pressed() -> bool:
	return _trigger_pressed


## Whether the shot this weapon is reporting is RSC's `fire_dummy` — the turret's hull-centre → barrel-origin segment in the
## map (`BattleUtils.cetyryju`): effects, recoil and the reload, no shell, no line. Valid inside [signal shot_fired]; read
## there by [BattleScreen] and the bot bridge for `battle.shot.dummy` (WC-11). False for every turret with no dummy shot.
func last_shot_dummy() -> bool:
	return _last_shot_dummy


## Back to the state a fresh spawn leaves: trigger up, reload finished (`reset()`,
## SmokyModel.as:253-257).
func reset() -> void:
	_trigger_pressed = false
	_next_ready_ms = 0


## Death, a turret swap or leaving the battle: drop anything still playing. Nothing to stop for a
## weapon whose effects are all one-shot; the held families override this.
func stop_effects() -> void:
	pass


# --- Replaying another player's shot (docs/WEAPONS_SPEC.md §2.13) ------------------------------
#
# The original's `RemoteWeaponController` does exactly this much: a fire packet calls `activate()` /
# `deactivate()` on the remote tank's weapon (client-to-original/.../tank/RemoteWeaponController.as:31-39)
# and the weapon shows the shot. Here it is `battle.shot.fired` → [method replay_shot], `battle.shot.stopped` →
# [method replay_stop], `battle.aim.changed` → [method replay_aim], `battle.charge.started` →
# [method replay_charge], routed by [BattleScreen] to the [RemoteTank] the message names. Every one of
# them refuses to run on a LOCAL weapon: it would fire a second shot on the owner's own tank, and
# [BattleScreen] would send that second shot back to the server.


## One shot of the tank this weapon hangs off, as the wire reported it: [param origin] and
## [param direction] are what `battle.shot.fired` carried and [param muzzle_index] is the barrel.
##
## The default is the whole of a plain gun: the reload gate is the OWNER's (the server has already
## refused a shot that broke it), so the shot resolves at once through [method _fire_shot] — flash,
## report, a local re-trace for the impact point and the crater. The muzzle, the gun axis and the
## trace all come from THIS tank's own pose, not from [param origin] / [param direction]: the pose
## stream keeps the turret where the owner's is (docs/BATTLE_SPEC.md §4.7), and the wire's numbers
## differ per family (the barrel origin with its forward part dropped for the guns, the world muzzle
## for the shells, the camera for shaft's aimed shot), so a consumer that read them uniformly would be
## wrong for half the turrets. The families whose shot the pose cannot reproduce read them in their own
## override — shaft's aimed shot, and the shells, which fly along the owner's AUTO-AIMED direction
## ([ProjectileWeapon], the original's `dirToTarget`); the held families map this onto [method activate].
func replay_shot(now_ms: int, _origin: Vector3, _direction: Vector3, _muzzle_index: int) -> void:
	if is_local:
		return
	_shots += 1
	_fire_shot(now_ms)


## [method replay_shot] with the optional wire fields of a shot that carries more than a muzzle and a direction — the
## striker's rocket id, its target tank and its place in the salvo (`battle.shot.fired`'s `rocketId`, `targetId`,
## `salvoIndex`, the tank node already resolved by [BattleScreen]), and RSC's `fire_dummy` (`battle.shot.fired.dummy`,
## WC-11). [param extras] holds `rocket_id` (int), `target` (a [PlayerTank] or null) and `salvo_index` (int, −1 for none),
## which the striker reads, and `dummy` (bool), which twins, ricochet and the railgun read ([ProjectileWeapon],
## [BeamWeapon]). Every other weapon ignores them.
func replay_shot_ex(now_ms: int, origin: Vector3, direction: Vector3, muzzle_index: int, _extras: Dictionary) -> void:
	replay_shot(now_ms, origin, direction, muzzle_index)


## True when the [signal shot_fired] being emitted starts a new HUD reload cycle (the player's yellow bar). Every shot of every
## turret does, except the later rockets of a striker's salvo: the cycle started with the first of them.
func shot_starts_reload_cycle() -> bool:
	return true


## `battle.shot.stopped`: the owner let go of a held weapon (firebird, freeze, vulcan, isida). A
## [method deactivate] that does not notify — nothing is owed to the wire for a remote tank's release.
## A gun with no release edge never receives one; for it this is a harmless flag write.
func replay_stop(now_ms: int) -> void:
	if is_local:
		return
	deactivate(now_ms, false)


## `battle.aim.changed`: the owner entered or left a zoom mode. Only shaft has one; the rest ignore it.
func replay_aim(_aiming: bool) -> void:
	pass


## `battle.charge.started`: the owner's charge began at [param _now_ms] (railgun). Only [BeamWeapon] charges; every
## other weapon has nothing to show before its shot and ignores it.
func replay_charge(_now_ms: int) -> void:
	pass


# --- The gun frame (WeaponUtils.as:45-59) ------------------------------------------------------

## The [param index]th muzzle as a world frame — the turret's basis at the marker.
func muzzle_transform(index: int = 0) -> Transform3D:
	return _tank.get_muzzle_transform(index)


## Where a shot is traced from: the muzzle marker with its **forward** component dropped, in world
## metres. The original builds it by copying only `.x` and `.z` of the marker into a vector whose
## `.y` — its forward axis — is left at zero (WeaponUtils.as:49-52), so the ray starts on the
## turret's own plane at the barrel's lateral and vertical offset, not at the barrel tip. After the
## axis swap (tanki_space.gd:16-17) the forward component is local −Z, so it is Z that is zeroed.
func barrel_origin(index: int = 0) -> Vector3:
	var local: Vector3 = _tank.get_muzzle_local(index)
	return _turret.global_transform * Vector3(local.x, local.y, 0.0)


## The gun axis in world space: turret-local +Y over there, −Z here.
func gun_direction() -> Vector3:
	return -_turret.global_basis.z.normalized()


## The axis a vertical auto-aim fan turns about: turret-local +X, which survives the axis swap
## unchanged.
func elevation_axis() -> Vector3:
	return _turret.global_basis.x.normalized()


## The side the auto-aim scores targets from: the owning tank's `team` meta ([constant RemoteTank.TEAM_META],
## set by [method RemoteTank.set_team] and `BattleScreen._apply_local_team`), or "" — `BattleTeamType.NONE` —
## when it has none (deathmatch, a tool). The original builds every evaluator from the SHOOTER's own tank
## data (`CommonTargetEvaluator.create(localTankData, …)`, CommonTargetEvaluator.as:31-44), whose team is what
## the same-team rule compares against (:57-65); a remote shooter's copy gets one built from THAT tank
## (MachineGunModel.as:259), which is what [member _tank] is on a [RemoteTank]. Every fan call passes it.
func aim_team() -> String:
	if _tank == null or not _tank.has_meta(RemoteTank.TEAM_META):
		return ""
	return String(_tank.get_meta(RemoteTank.TEAM_META))


## How far the muzzle marker sits in front of the turret pivot, metres — the original's barrel
## length, which the cone weapons use to push their apex out of the hull.
func barrel_length(index: int = 0) -> float:
	return absf(_tank.get_muzzle_local(index).z)


## True for a row of the nine RSC turrets, the ones that cast on RSC's WEAPON group ([constant RSC_HIT_COLLISION_MASK]):
## an RSC row of any family but the striker's rocket — the striker's row is RSC-shaped data (docs/STRIKER_SPEC.md) but
## the turret is not RSC's, and it keeps its hit mask with hammer and vulcan (decision 1; lead ruling D4).
static func casts_on_weapon_group(weapon_stats: WeaponStats) -> bool:
	return weapon_stats != null and weapon_stats.is_rsc() and weapon_stats.family != WeaponStats.Family.ROCKET


## WC-1: whether a direct hit of this row carries the victim-local point — the impact families of the nine RSC turrets
## (smoky; thunder's struck tank; twins' and ricochet's shells; every body of a railgun line; shaft). RSC's smoky, thunder,
## railgun and shaft reports carry it (`BattleUtils.globalToLocal`: `AS/alternativa/tanks/models/weapon/smoky/Riqicuso.as:175`,
## `O/jihadufef/Mihadiwo.as:177`, `O/zoniseg/Nel.as:261`, `WP/shaft/Fofewago.as:107`); twins' and ricochet's carry the struck
## body's position beside the world point (`O/venu/Pocifafoc.as:130-142`), which S's contract turns into the same field.
## Not the streams, isida, hammer, vulcan or the striker, and never a splash victim (those come through
## [signal damage_dealt] alone).
static func reports_local_point(row: WeaponStats) -> bool:
	return casts_on_weapon_group(row) and row.family in [WeaponStats.Family.HITSCAN, WeaponStats.Family.SPLASH,
		WeaponStats.Family.PROJECTILE, WeaponStats.Family.BEAM]


## [param world_point] in [param victim]'s own body frame as this client draws it — RSC `BattleUtils.globalToLocal`
## (`AS/alternativa/tanks/battle/BattleUtils.as:105-109`); the victim's client applies the push at
## `victim.global_transform * localPoint` (WC-2).
static func local_point_of(victim: PlayerTank, world_point: Vector3) -> Vector3:
	return victim.global_transform.affine_inverse() * world_point


## The collision mask this turret's rays and shells cast with: RSC's WEAPON group ([constant RSC_HIT_COLLISION_MASK]: the
## map and every weapon-hit volume) for the nine RSC turrets ([method casts_on_weapon_group]), [constant
## HIT_COLLISION_MASK] for hammer, vulcan and the striker. A collider it returns is a tank through
## [method PlayerTank.tank_of].
func hit_collision_mask() -> int:
	return RSC_HIT_COLLISION_MASK if casts_on_weapon_group(stats) else HIT_COLLISION_MASK


## The bodies this turret's rays and shells leave out: both bodies of its own tank, the chassis and its weapon-hit volume
## ([method PlayerTank.weapon_ray_exclude]; RSC filters the shooter's whole body, `WP/RayCollisionFilter.as:16-19`), for
## the nine RSC turrets; the chassis alone for hammer, vulcan and the striker. Empty before [method setup].
func shooter_exclude() -> Array[RID]:
	if _tank == null:
		return []
	if casts_on_weapon_group(stats):
		return _tank.weapon_ray_exclude()
	return [_tank.get_rid()]


## The RSC `AllGlobalGunParams` of barrel [param index] (`WP/WeaponUtils.as:19-32`,
## `WP/AllGlobalGunParams.as:8-14`): `vegenel` = the muzzle, `hiwanu` = [method barrel_origin], `navi` =
## [method elevation_axis], `direction` = [method gun_direction]. Null before [method setup].
func gun_frame(index: int = 0) -> WeaponTargetSystem.GunFrame:
	if _tank == null or _turret == null:
		return null
	var frame: WeaponTargetSystem.GunFrame = WeaponTargetSystem.GunFrame.new()
	frame.barrel_origin = barrel_origin(index)
	frame.muzzle = muzzle_transform(index).origin
	frame.direction = gun_direction()
	frame.navi = elevation_axis()
	frame.shooter = _tank
	return frame


## RSC `BattleUtils.cetyryju` ("is the turret above ground", `AS/alternativa/tanks/battle/BattleUtils.as:133-144`):
## a STATIC-only segment test from the hull body's position — its centre of mass — to the barrel origin
## (`raycastStatic(position, hiwanu − position, STATIC, maxTime 1)`, so exactly that segment). True when the
## segment is clear. When it is blocked the RSC guns still fire (reload stamp, recoil, muzzle effects) but
## resolve no hit: smoky and thunder send a plain `fire` (`WP/smoky/Fiwyge.as:130,146-149`;
## `O/jihadufef/Masevyfe.as:142,160-163`), railgun, twins and ricochet a `fire_dummy`
## (`O/zoniseg/Gyly.as:165,176-179`; `O/venu/Duq.as:150-176`; `O/fatik/Docokesy.as:168-194`). Spec §3.1.3.
## True (no gate) for a weapon that is not set up or not in a tree.
func is_turret_above_ground(index: int = 0) -> bool:
	if _tank == null or not _tank.is_inside_tree():
		return true
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	if space == null:
		return true
	var centre: Vector3 = _tank.global_transform * _tank.center_of_mass
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(centre, barrel_origin(index))
	query.collision_mask = STATIC_GROUP_MASK
	# RSC collision triangles are two-sided (CollisionTriangle.as); see WeaponProjectile._cast.
	query.hit_back_faces = true
	return space.intersect_ray(query).is_empty()


## RSC `BattleUtils.kakogylyh` (`AS/alternativa/tanks/battle/BattleUtils.as:146-151`): a STATIC-only ray from
## the barrel origin along the gun axis, as long as the barrel (`|hiwanu − vegenel|`). True when it is
## blocked — twins and ricochet then shoot along the gun axis instead of the auto-aimed direction, and still
## launch the shell (`O/venu/Duq.as:161-181`; `O/fatik/Docokesy.as:183-194`; spec TW1, RC3).
func barrel_hits_map(index: int = 0) -> bool:
	if _tank == null or not _tank.is_inside_tree():
		return false
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	if space == null:
		return false
	var origin: Vector3 = barrel_origin(index)
	var length: float = origin.distance_to(muzzle_transform(index).origin)
	if length <= 0.0:
		return false
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(origin, origin + gun_direction() * length)
	query.collision_mask = STATIC_GROUP_MASK
	query.hit_back_faces = true
	return not space.intersect_ray(query).is_empty()


## The RSC sector auto-aim of this turret (docs/RSC_PORT_SPEC.md §3.1.4), resolved now from barrel
## [param index]: smoky and thunder (`Qibakid`), twins (`Qibakid` + rays from the muzzle), railgun
## (`Mybuwine`, penetrating) and the shaft quick shot (`Tirufyne`). [param team] is the shooter's side as
## [method aim_team] gives it; null means exactly that. Null for every other turret (hammer and vulcan keep
## [method WeaponTargetSystem.fan], ASSUMPTION A-19; streams, isida and ricochet have their own targeting) and
## before the weapon is in a tree. See [method WeaponTargetSystem.Targeting.for_stats] for the per-turret table.
func auto_aim(index: int = 0, team: Variant = null) -> WeaponTargetSystem.Result:
	if stats == null or _tank == null or not _tank.is_inside_tree():
		return null
	var targeting: WeaponTargetSystem.Targeting = WeaponTargetSystem.Targeting.for_stats(stats,
		aim_team() if team == null else String(team))
	if targeting == null:
		return null
	return targeting.target(_tank.get_world_3d().direct_space_state, gun_frame(index))


## What a shot from barrel 0 would hit right now, as one [WeaponTargetSystem.Hit] (or null): the nearest hit of
## [method auto_aim] for the sector-targeting turrets ([method WeaponTargetSystem.Result.nearest]: the front tank of
## a railgun line; its [member WeaponTargetSystem.Hit.direction] is the winning direction), and the legacy vertical
## fan of [method WeaponTargetSystem.fan] with this row's own angles and ray counts for every other turret, cast on
## the weapon's own [method hit_collision_mask]. This is the bots' question (client/game/server_sim/bot_weapon_bridge.gd
## `_fan`); a weapon resolving its own shot uses [method auto_aim].
func auto_aim_hit(team: Variant = null) -> WeaponTargetSystem.Hit:
	if stats == null or _tank == null or not _tank.is_inside_tree():
		return null
	var side: String = aim_team() if team == null else String(team)
	var result: WeaponTargetSystem.Result = auto_aim(0, side)
	if result != null:
		var nearest: WeaponTargetSystem.Hit = result.nearest()
		if nearest != null:
			nearest.direction = result.direction
		return nearest
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	return WeaponTargetSystem.fan(space, barrel_origin(0), gun_direction(), elevation_axis(),
		minf(stats.max_range_m, WeaponTargetSystem.PHYSICS_RAY_CAP_M), stats.aim_angle_up, stats.aim_rays_up,
		stats.aim_angle_down, stats.aim_rays_down,
		1000.0 if stats.family == WeaponStats.Family.BEAM else stats.full_damage_radius_m,
		hit_collision_mask(), shooter_exclude(), side)


# --- Force (docs/RSC_PORT_SPEC.md §1.6, §3.1.6-3.1.7; docs/WEAPONS_SPEC.md §2.5) ---------------------

## Newton-seconds per coefficient point for THIS turret: the row's [member WeaponStats.impulse_per_coeff] —
## 1 650 for the nine RSC turrets, 1 500 for hammer and vulcan (D3) — or [constant IMPULSE_PER_COEFF] before
## [method setup].
func impulse_per_coeff() -> float:
	return stats.impulse_per_coeff if stats != null else IMPULSE_PER_COEFF


## Applies one original step's impulse of [param coeff] coefficient points at [param point] along
## [param direction] to [param body] — the RSC `Tank.tyvedyz(point, dir, F)` (`Tank.as:421-429`), which only
## acts while the target is alive; [method PlayerTank.apply_weapon_hit] keeps that rule.
##
## PlayerTank's accumulator holds a *force* that the integrator multiplies by the step
## (`acceleration = _force_accumulator / mass`), while the original's was cleared every step — so
## passing the raw force would deliver the original's kick only at its own step rate. Dividing the impulse
## (`coeff × impulse_per_coeff()`) by this project's own step delivers the same newton-seconds whatever the
## tick rate.
##
## Does nothing for a weapon that is not local ([member is_local]): a replayed remote shot must never
## shove anybody, the LOCAL tank least of all — its real knockback is the `impulse` of the
## `battle.damaged` the server sends for the hit, which [BattleScreen] applies once.
func apply_impulse_coeff(body: PlayerTank, point: Vector3, direction: Vector3, coeff: float) -> void:
	if not is_local or body == null or coeff == 0.0:
		return
	var step: float = 1.0 / maxf(float(Engine.physics_ticks_per_second), 1.0)
	body.apply_weapon_hit(point, direction.normalized() * coeff * impulse_per_coeff() / step)


## The shot's shove on its own shooter: `addWorldForceScaled(point, gunDirection, -recoil)` along −gun.
##
## Where (spec §3.1.7): at the muzzle by default — railgun, twins, ricochet and shaft
## (`O/zoniseg/Gyly.as:163`; `O/venu/Duq.as:143-159`; `O/fatik/Docokesy.as:165,178-181`;
## `WP/shaft/Hora.as:655-661`), and hammer and vulcan as before (WeaponCommonModel.as:126) — or at the
## **barrel origin** with [param at_barrel_origin] — smoky and thunder on the shooter's own client
## (`WP/smoky/Fiwyge.as:126`; `O/jihadufef/Masevyfe.as:139`). The muzzle sits forward of and above the
## centre of mass, so a recoil there also lifts the nose a little; at the barrel origin it lifts less.
##
## How much: [param coeff] coefficient points, the row's `kickback_coeff` when left at NAN. Shaft recoils with
## its `impact_coeff` instead — `WeaponForces(aimingImpact×5e6, commonImpact)` puts the common impact in the
## recoil slot (`WP/shaft/Fofewago.as:185`).
func apply_kickback(index: int = 0, at_barrel_origin: bool = false, coeff: float = NAN) -> void:
	if not is_local:
		return
	var points: float = stats.kickback_coeff if is_nan(coeff) else coeff
	var point: Vector3 = barrel_origin(index) if at_barrel_origin else muzzle_transform(index).origin
	if stats.is_rsc() and _tank != null and points != 0.0:
		# RSC pushes its own body straight (`qiniwu().addWorldForceScaled`, e.g. `WP/smoky/Fiwyge.as:126`), never
		# through `Tank.tyvedyz`, so a recoil does not raise the hull-up limiter's ceiling ([method PlayerTank.apply_recoil];
		# docs/RSC_PORT_SPEC.md §1.6, §3.1.6).
		var step: float = 1.0 / maxf(float(Engine.physics_ticks_per_second), 1.0)
		_tank.apply_recoil(point, -gun_direction().normalized() * points * impulse_per_coeff() / step)
		return
	apply_impulse_coeff(_tank, point, -gun_direction(), points)


# --- Helpers -----------------------------------------------------------------------------------

## The reload gate in milliseconds. Integer, because every accumulator in the original is one and
## the HUD expression above divides by it.
func _reload_ms() -> int:
	return int(roundf(stats.reload_seconds * 1000.0))


# --- The RSC energy clock (docs/RSC_PORT_SPEC.md §1.5, §3.5, §3.8-3.10) ---------------------------

## A time-origin energy pool, the one shape every RSC energy weapon shares. The RSC client never integrates
## energy per frame: it keeps a time origin and evaluates a closed form on demand —
##   stream idle   `E = min(cap, R·(now − t0)/1000)`, firing `E = max(0, cap − D·(now − t0)/1000)`, re-based so
##                 the value is continuous at every switch (`O/vynoq/Luzim.as:282-298`);
##   ricochet      `E = clamp(qip·(now − t0), 0, cap)` with `qip = energyRechargeSpeed/1000` per ms, a shot
##                 re-bases `t0 = now − (E − energyPerShot)/qip` (`O/fatik/Docokesy.as:63-78,206-214`);
##   isida         closed `min(cap, chargeRate·Δt/1000)`, open `max(0, cap − rate(state)·Δt/1000)`, re-based on
##                 every state change (`O/beteg/Futybywil.as:352-365,404-425`);
##   shaft         `E(t) = clamp(E_add + (t − t0)·rate/1000, 0, max_energy)` (`WP/shaft/Hora.as:375-379,637-653`).
## All four are "the energy at the origin plus a signed rate times the time since, clamped to [0, cap]"; the
## re-bases above are [method set_rate] and [method spend]. Energy is raw RSC units and only ratios matter
## (spec §1.5); a rate is units per second, positive to charge and negative to drain.
class EnergyClock extends RefCounted:
	## The pool's ceiling, raw units (`energyCapacity`, `capacity`, `max_energy`).
	var capacity: float = 0.0
	## The energy at [member _origin_ms], already clamped.
	var _origin_energy: float = 0.0
	## The time origin, milliseconds on the weapon's clock ([method Time.get_ticks_msec]).
	var _origin_ms: int = 0
	## Units per second since the origin: + charging, − draining.
	var _rate_per_s: float = 0.0

	func _init(pool_capacity: float = 0.0) -> void:
		capacity = maxf(pool_capacity, 0.0)

	## Starts over at [param now_ms] with [param energy] in the pool, moving at [param rate_per_s].
	func reset(now_ms: int, energy: float, rate_per_s: float) -> void:
		_origin_ms = now_ms
		_origin_energy = clampf(energy, 0.0, capacity)
		_rate_per_s = rate_per_s

	## The energy at [param now_ms]: `clamp(E0 + rate·(now − t0)/1000, 0, capacity)`.
	func energy(now_ms: int) -> float:
		return clampf(_origin_energy + _rate_per_s * float(now_ms - _origin_ms) / 1000.0, 0.0, capacity)

	## Switches to [param rate_per_s] at [param now_ms] without a jump: the RSC re-base
	## (`t0 = now − (cap − E)/D·1000` on a press, `t0 = now − E/R·1000` on a release, `Luzim.as:295-298`).
	func set_rate(now_ms: int, rate_per_s: float) -> void:
		_origin_energy = energy(now_ms)
		_origin_ms = now_ms
		_rate_per_s = rate_per_s

	## Takes [param amount] out at [param now_ms], keeping the rate: ricochet's per-shot spend
	## (`Docokesy.as:211-214`), shaft's quick shot (`Hora.as:571-573`).
	func spend(now_ms: int, amount: float) -> void:
		_origin_energy = clampf(energy(now_ms) - amount, 0.0, capacity)
		_origin_ms = now_ms

	## The rate the pool is moving at, units per second.
	func rate() -> float:
		return _rate_per_s

	## `E / capacity` — the HUD value every RSC energy weapon reports (`Luzim.as:132-144`,
	## `Docokesy.as:137-140`, `Futybywil.as:164-176`); 0 for an empty pool definition.
	func ratio(now_ms: int) -> float:
		return energy(now_ms) / capacity if capacity > 0.0 else 0.0

	## The RSC tick budget fixed when a stream or isida opens: `N = int(1000·E/(rate·tick))`
	## (`O/vynoq/Luzim.as:233-236`; `O/beteg/Futybywil.as:325-350`). [param drain_per_s] is the positive drain
	## rate; 0 ticks for a non-positive rate or tick. A full charge gives exactly 10 ticks for firebird, 18 for
	## freeze (RSC 1 000 / 111 a second, 9.009 s, `D/shots-data.json:481,483`) and 14 for isida (spec §2.2, §2.7,
	## §2.5). The cut is RSC's `int()`; the 1e-6 of a tick added before it only keeps a rate that was rounded UP at
	## its last stored decimal (the 2018 freeze's 142.857143 gave 13.999999986) from losing the last tick of a full pool.
	static func tick_budget(energy_units: float, drain_per_s: float, tick_ms: float) -> int:
		if drain_per_s <= 0.0 or tick_ms <= 0.0:
			return 0
		return int(1000.0 * energy_units / (drain_per_s * tick_ms) + 0.000001)
