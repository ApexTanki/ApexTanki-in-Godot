class_name ProjectileWeapon
extends Weapon
## The shell gun of twins and ricochet: an aim that picks a direction, then a swept shell that flies it. (The hammer was the
## third turret here until 2026-10-19 — a TankiVerse single shell with a three-round magazine; it is [HammerWeapon]'s
## volley of ricochet pellets now, docs/WEAPONS_SPEC.md §6.9, and nothing of it is left in this file.)
##
## **Twins and ricochet run the RSC client** (docs/RSC_PORT_SPEC.md §3.3, §3.9; [method _fire_rsc_shot]). The
## mechanics are the decompiled RSC classes — twins `O/venu/Duq.as` (weapon) with its shell `O/venu/Qeg.as` →
## `O/facod/Fiwugowyr.as` → `O/facod/Jybawabaz.as`, ricochet `O/fatik/Docokesy.as` with `O/fatik/Pizafi.as`
## (in [RicochetWeapon]) — and the shell is [WeaponProjectile] under its RSC [WeaponProjectile.Rules]
## ([method WeaponProjectile.launch_rsc]). One RSC shot (`Duq.pekuna`, `Duq.as:143-159`; ricochet's
## `Docokesy.pekuna`, `Docokesy.as:159-176`, is the same sequence on one barrel):
##   1. the reload is stamped BEFORE anything resolves (`jusob = now + reload`, `Duq.as:145`) — in
##      [method Weapon.tick]; reload = shots-data `reload`, 250 ms on every twins modification (`SD:607/573/590/537`);
##   2. the gun frame of the CURRENT barrel (`gytamy(…, currentBarrel)`, `:146`), the recoil `kickback` at the
##      MUZZLE along −gun (`addWorldForceScaled(vegenel, direction, −kickback)`, `:147`; spec §3.1.7), the muzzle
##      effects (`:148-149`) — all of them whatever follows;
##   3. `BattleUtils.cetyryju` (`:150`; [method Weapon.is_turret_above_ground]): when the hull-centre → barrel-origin
##      segment is blocked by the map the shot is a DUMMY (`sosir` → `fire_dummy`, `:183-186`): no shell;
##   4. otherwise `beve` (`:161-176`): a map ray of barrel length from the barrel origin along the gun
##      (`kakogylyh`, `:164,178-181`; [method Weapon.barrel_hits_map]) blocked → the shot goes along the gun AXIS,
##      clear → along the sector auto-aim from the MUZZLE (`Qibakid(…, weakening.wyky())` + `sab()`, `:67-68`;
##      [method Weapon.auto_aim]). Either way the shell IS launched, from the muzzle, with the barrel origin for its
##      first step (`Qeg.rykysap(gunParams, …)`, `:174`), and `fire` is sent (`:175`);
##   5. the barrel steps whatever happened (`currentBarrel = (currentBarrel + 1) % n`, `:158`) — left, right, left;
##   6. the shell reports back: a tank takes `impactForce × W(distance)` along the shell's heading at the contact
##      (`Qeg.zasesono`, `O/venu/Qeg.as:91-101`; W is [method WeaponStats.weakening]) and the hit; the map takes the
##      explosion and a crater (`:107-113`); a shell past its flight limit (`min_damage_radius`, `Qeg.as:86-89`) dies
##      without a word (`Fiwugowyr.lefy`, `O/facod/Fiwugowyr.as:90-93`).
## Shell numbers: speed `special_entity.speed` (`Qeg.as:81-84`), ring radius `shellRadius` (`:150-153`), flight
## limit `min_damage_radius` — [method WeaponStats.shell_speed_mps], [method WeaponStats.shell_range_m],
## [method WeaponStats.shell_radius_m]. `special_entity.distance` only fades the RSC sprite (`Qeg.as:126-130`) and is
## not ported (presentation, spec §0.4).
##
## The PRESENTATION of both stays the TankiVerse client's (docs/RSC_PORT_SPEC.md §0.4, D4): every sprite, sound,
## light and size in [Profile], [ShotSprite] and [ShellVisual] is cited to `PlasmaSFXModel.as` / `PlasmaShot.as` as before.
## What twins and ricochet differ in for their LOOK is data, so it sits in a [Profile] (twins' built once at the bottom of the file,
## every number with the line it came from; ricochet's by [RicochetWeapon]); the handful of methods ricochet overrides are marked
## as such.
##
## One of the shipped bugs of the TankiVerse client this family fixes deliberately (docs/WEAPONS_SPEC.md §8):
##   * D-13 — twins' muzzle light (presentation, kept). The original plays the `_explosion` curve at the muzzle
##     (PlasmaSFXModel.as:102 calls `getLightDataExplosion`) and reads neither `twins_m<N>_muzzle`
##     nor `twins_m<N>_shot`, though both rows exist for it. Here the `_muzzle` curve lights the
##     muzzle and the `_shot` row rides the flying shell.

## A shell left the muzzle. [param shell] is the [WeaponProjectile] now flying; the dev check
## listens to it to follow one shell's life. Emitted after [signal Weapon.shot_fired].
signal shell_launched(shell: WeaponProjectile)

# --- Shared presentation (docs/WEAPONS_SPEC.md §6.3 step 9) ---------------------------------------

## `StaticObject3DPositionProvider.init(pos, 50)` on the explosion sprite (PlasmaSFXModel.as:112): 50 cm toward the camera
## every frame, so the sprite stands clear of the wall it went off against.
const EXPLOSION_OFFSET_TO_CAMERA_M: float = 0.50
## OWNER-DIRECTED (docs/HOTFIX_0_2_3.md, "Ricochet ... Smaller impact visuals also apply to Twins"): the explosion sprite
## of a shell that hit a TANK is drawn at this share of its size. Twins and ricochet set it on their profile
## ([member Profile.tank_hit_scale]). Presentation only.
const TANK_HIT_EXPLOSION_SCALE: float = 0.55
## `StaticObject3DPositionProvider.init(pos, 110)` on the explosion light (PlasmaSFXModel.as:121): 110 cm toward the camera.
const EXPLOSION_LIGHT_OFFSET_M: float = 1.10
## `sprite.rotation -= 0.003 * millis` (PlasmaShot.as:186): the flying ball
## rolls at −3 rad/s about the view axis. Negative is the source's sign.
const SHELL_SPIN_RAD_PER_S: float = -3.0
## `AnimatedSprite3D`'s own soft-particle fade is a default inside the closed engine (gap G-2), so
## the twins ball takes the 130 cm every `AnimatedSpriteEffectNew` is built with
## (sfx/AnimatedSpriteEffectNew.as:27, and [constant BillboardSheet.SOFT_ATTENUATION_METRES]) — an
## **assumption**; ricochet sets its own 80 cm and does not use this.
const SHELL_SOFT_ATTENUATION_M: float = BillboardSheet.SOFT_ATTENUATION_METRES
## The muzzle sprite's `Sprite3D` (SpriteShotEffect.as:36) never sets a soft attenuation either; the
## same **assumption** as above.
const MUZZLE_SOFT_ATTENUATION_M: float = BillboardSheet.SOFT_ATTENUATION_METRES
## A wire direction shorter than this (squared, of a unit vector) cannot be normalised into a launch
## direction; [method replay_shot] then keeps this tank's own aim. A numeric guard, not game content.
const MIN_WIRE_DIRECTION_SQUARED: float = 0.00000001

## The numbers that differ between twins and ricochet (see [Profile]), resolved once in [method _on_setup].
var _profile: Profile = null
## `currentBarrel`: which muzzle fires next. Twins steps it after every shot, dummy or not (RSC `Duq.pekuna`,
## `O/venu/Duq.as:158`); ricochet has one muzzle and it stays 0.
var _barrel: int = 0
## The shells this weapon has in the air, so the weapon's own deletion — a turret swap, its tank freed, the battle left —
## can take them down ([method _notification]); its tank's death does not ([method _drop_shells]). Freed shells drop out
## as they report or expire.
var _shells: Array[WeaponProjectile] = []
## The launch direction `battle.shot.fired` carried, normalised, for the one replayed shot
## [method replay_shot] is resolving; [constant Vector3.ZERO] at every other moment
## ([method _rsc_shot_direction]).
var _replay_direction: Vector3 = Vector3.ZERO
## True while [method replay_shot_ex] resolves a relayed `fire_dummy` (`battle.shot.fired.dummy`, WC-11).
var _replay_dummy: bool = false
## The RSC shell rules of this turret ([method WeaponProjectile.Rules.for_stats]): twins' or ricochet's. Resolved in
## [method _on_setup]; null (and a warning) for a turret this family was never written for.
var _rsc_rules: WeaponProjectile.Rules = null
## The heading of the last shell that hit a tank, at the contact ([method last_hit_heading]).
var _last_hit_heading: Vector3 = Vector3.ZERO

## The explosion sheet, the flying ball's sheet, the muzzle flash texture, the crater texture and
## the gun report, resolved once per turret modification and cached inside [WeaponAssets].
var _explosion_sheet: WeaponAssets.Sheet = null
var _shell_sheet: WeaponAssets.Sheet = null
var _muzzle_texture: Texture2D = null
var _decal_texture: Texture2D = null
var _shot_sound: AudioStream = null


## Resolves this modification's profile and art. A missing data folder costs one warning per path
## and a silent, invisible shell — the weapon still flies and still reports its hits.
func _on_setup() -> void:
	_rsc_rules = WeaponProjectile.Rules.for_stats(stats)
	if _rsc_rules == null:
		push_warning("ProjectileWeapon: no RSC shell rules for turret '%s'; it will fire no shell." % stats.turret_id)
	_profile = _build_profile()
	_explosion_sheet = WeaponAssets.sheet(_asset_path(_profile.explosion_file, stats.art_modification),
		_profile.explosion_frame.x, _profile.explosion_frame.y, _profile.explosion_fps)
	if _profile.shell_sprite:
		_shell_sheet = WeaponAssets.sheet(_asset_path(_profile.shell_file, stats.art_modification),
			_profile.shell_frame.x, _profile.shell_frame.y, _profile.shell_fps)
	if _profile.muzzle_sprite:
		_muzzle_texture = WeaponAssets.texture(_asset_path(_profile.muzzle_file, stats.art_modification))
	if not _profile.decal_file.is_empty():
		_decal_texture = WeaponAssets.decal_texture(_profile.decal_file)
	_shot_sound = WeaponAssets.sound(_profile.shot_sound_file)


## The presentation numbers this weapon draws with (its [Profile]) — for the dev checks.
func profile() -> Profile:
	return _profile


## One shot of another player's tank (twins and ricochet come through here). The barrel is
## the WIRE's: the owner's barrel steps after every shot ([method _fire_shot], :263 of PlasmaModel.as),
## and a copy that stepped its own would flip out of phase with it after one lost or refused packet, so
## [member _barrel] is set from [param muzzle_index] first — clamped to the barrels this hull's turret
## really has — and [method _fire_shot] then leaves it stepped for the next one. Ricochet has ONE barrel
## (`muzzles[0]`, RicochetModel.as:341) and its own [method _fire_shot] never reads [member _barrel],
## so for it this assignment is inert.
##
## The shell flies from THIS tank's muzzle along the WIRE's direction — the owner's auto-aimed launch
## direction, [param direction] of `battle.shot.fired` — and no fan is cast here: the original's remote
## `fire` copies the sent `dirToTarget` and launches along it verbatim (PlasmaModel.as:134-139;
## ricochet normalises its sent vector, RicochetModel.as:159-160), so every client
## shows the shell the shooter fired. No angle clamp is put on the wire's vector: the original has none.
## A zero-length vector — which [RemoteTank] lets through, it refuses only non-finite ones — falls back
## to this tank's own fan, the replay this port ran before the wire carried the aim (an **ASSUMPTION**:
## the original has no such case, its sender always writes `dirToTarget`). Its hits go through the
## guarded force calls and to no listener ([member Weapon.is_local]).
##
## Twins and ricochet (RSC): the remote copy is `Jyk.cijafe` (`O/venu/Jyk.as:42-48`, `cijafe`/`dimiled`) and
## `Cykulez.pekuna` (`O/fatik/Cykulez.as:40-46`): the muzzle effects and a shell along the WIRE's direction, no aim of
## its own, no barrel test — whatever the copy's own pose says. A dummy shot is the wire's word, not the copy's:
## `battle.shot.fired.dummy` (RSC `fire_dummy`, routed by `AS/BattleController.as:1709-1731` to `Jyk.nakole` /
## `Cykulez.kyw`, `O/venu/Jyk.as:50-61`, `O/fatik/Cykulez.as:48-52`: the recoil and the effects, no shell) reaches the
## copy through [method replay_shot_ex].
func replay_shot(now_ms: int, _origin: Vector3, direction: Vector3, muzzle_index: int) -> void:
	if is_local:
		return
	_barrel = clampi(muzzle_index, 0, maxi(_tank.get_muzzle_count(), 1) - 1)
	_replay_direction = direction.normalized() if direction.is_finite() and direction.length_squared() > MIN_WIRE_DIRECTION_SQUARED else Vector3.ZERO
	_shots += 1
	_fire_shot(now_ms)
	_replay_direction = Vector3.ZERO


## [method replay_shot] with the wire's optional fields: `dummy` (RSC `fire_dummy`, `battle.shot.fired.dummy`, WC-11) makes
## the copy play the shot's recoil and effects and launch nothing (`O/venu/Jyk.as:50-61`, `O/fatik/Cykulez.as:48-52`).
func replay_shot_ex(now_ms: int, origin: Vector3, direction: Vector3, muzzle_index: int, extras: Dictionary) -> void:
	_replay_dummy = bool(extras.get("dummy", false))
	replay_shot(now_ms, origin, direction, muzzle_index)
	_replay_dummy = false


## Back to the state a fresh spawn leaves: the reload open and the first barrel next — twins `Duq.reset()`,
## `currentBarrel = 0` (`O/venu/Duq.as:118-123`); ricochet has one barrel.
func reset() -> void:
	super.reset()
	_barrel = 0


## One shot. The reload gate has already run in [method Weapon.tick]; the sequence is the RSC one ([method _fire_rsc_shot]).
func _fire_shot(now_ms: int) -> void:
	_fire_rsc_shot(now_ms)


## One RSC shot — twins `Duq.pekuna` (`O/venu/Duq.as:143-159`), ricochet `Docokesy.pekuna`
## (`O/fatik/Docokesy.as:159-176`); the reload stamp (and ricochet's energy) has already been taken in
## [method tick] (`Duq.as:145`; `Docokesy.as:161-162`):
##   * the gun frame of the current barrel (`gytamy`, `Duq.as:146`; `Docokesy.as:163`, one barrel);
##   * the recoil, `kickback` at the MUZZLE along −gun (`Duq.as:147`; `Docokesy.as:165,178-181`) — spec §3.1.7;
##   * the muzzle effects (`Duq.as:148-149`; `Docokesy.as:166-167`), whatever follows;
##   * `BattleUtils.cetyryju` (`Duq.as:150`; `Docokesy.as:168`): a blocked hull-centre → barrel-origin segment
##     makes a DUMMY shot — `fire_dummy` (`Duq.as:183-186`; `Docokesy.as:196-199`), no shell: reported on
##     [signal Weapon.shot_fired] along the gun axis with [method Weapon.last_shot_dummy] true, which puts `dummy` on
##     `battle.shot` (WC-11). A replaying copy runs no test of its own: the wire's `dummy` decides
##     ([method replay_shot_ex]);
##   * otherwise `beve` ([method _rsc_shot_direction]) and the shell from the muzzle, its first step sweeping the
##     barrel from the barrel origin (`Qeg.rykysap` / `Pizafi.rykysap` with the gun params, `Duq.as:173-174`;
##     `Docokesy.as:216-221`), then `fire` with the launch direction (`Duq.as:175`; `Docokesy.as:220`);
##   * the barrel steps whatever happened (`Duq.as:158`; ricochet has one, so it stays 0).
func _fire_rsc_shot(_now_ms: int) -> void:
	var index: int = _barrel_index()
	var muzzle: Transform3D = muzzle_transform(index)
	var origin: Vector3 = barrel_origin(index)
	var gun: Vector3 = gun_direction()
	# OWNER-DIRECTED (2026-11-09): twins has no punchback on its own tank — the RSC recoil is dropped for it
	# (ricochet keeps its own, [method _is_twins]).
	if not _is_twins():
		apply_kickback(index)
	_play_shot_effects(index, muzzle, origin)
	_last_shot_dummy = _replay_dummy if not is_local else not is_turret_above_ground(index)
	if _last_shot_dummy:
		shot_fired.emit(muzzle.origin, gun, index)
	else:
		var direction: Vector3 = _rsc_shot_direction(index, muzzle.origin, gun)
		_launch_rsc_shell(origin, muzzle.origin, direction)
		shot_fired.emit(muzzle.origin, direction, index)
	_barrel = (_barrel + 1) % maxi(_tank.get_muzzle_count(), 1)


## `beve`'s direction (twins `O/venu/Duq.as:161-172`, ricochet `O/fatik/Docokesy.as:183-192`): a replayed shot
## takes the owner's off the wire (the remote copy launches along it verbatim, `O/venu/Jyk.as` `cijafe`,
## `O/fatik/Cykulez.as` `pekuna`); otherwise the gun AXIS when the map stands inside the barrel's length
## (`kakogylyh`, [method Weapon.barrel_hits_map]), else this turret's auto-aim from the MUZZLE
## ([method _aim_direction]: twins' sector targeting, ricochet's bouncing fan).
func _rsc_shot_direction(index: int, muzzle_point: Vector3, gun: Vector3) -> Vector3:
	if not is_local and _replay_direction != Vector3.ZERO:
		return _replay_direction
	if barrel_hits_map(index):
		return gun
	return _aim_direction(muzzle_point, gun)


## The weapon itself goes — a turret swap ([method PlayerTank._build_weapon]), its tank freed, the battle left: its shells
## go with it, as RSC's go with the battle runner that holds them; nothing is left to report them to.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_drop_shells()


## The shells in the air, taken down — only when the weapon itself goes ([method _notification]). Death, a phantom, a tank
## taken off the field stop nothing here ([method Weapon.stop_effects] is not overridden): the shells fly on. RSC's are
## battle objects that only their own `destroy()` removes — a shell registers itself with the battle runner when it is
## fired and leaves it from `destroy` alone (`O/facod/Jybawabaz.as:138-139,205-212`), the weapons keep no list of them,
## and the hit callback asks only whether the battle runs (`O/venu/Pocifafoc.as:130-142` →
## `AS/alternativa/tanks/models/battle/battlefield/BattlefieldModel.as:962-965`) — so a shell fired before its shooter's
## death still lands and is reported (owner decision r10; the server resolves it, docs/RSC_PORT_SPEC.md §4.1.4b).
func _drop_shells() -> void:
	for shell: WeaponProjectile in _shells:
		if is_instance_valid(shell):
			shell.stop()
	_shells.clear()


## `currBarrel`, the muzzle the next shot leaves from — 0 or 1 for twins, always 0 for ricochet.
func current_barrel() -> int:
	return _barrel


## Whether a map hit of this weapon paints a crater. Twins does (PlasmaModel.as:341); ricochet does not, and says so by
## overriding this.
func leaves_crater() -> bool:
	return not _profile.decal_file.is_empty()


## How many shells of this weapon are flying right now.
func live_shell_count() -> int:
	var count: int = 0
	for shell: WeaponProjectile in _shells:
		if is_instance_valid(shell):
			count += 1
	return count


# --- The shot ------------------------------------------------------------------------------------


## The auto-aim, reduced to a direction. Ricochet replaces it with its bouncing fan ([RicochetWeapon]).
##
## RSC twins: the sector targeting of the current barrel ([method Weapon.auto_aim], docs/RSC_PORT_SPEC.md §3.1.4) —
## `new Qibakid(owner, weapon, weakening.wyky())` with `fojy().sab()` (`O/venu/Duq.as:67-68`): rays leave the MUZZLE
## unless within `dot > 0.9999` of the gun axis (`O/kajiz/Vopefow.as:19,45-52`), reach `min_damage_radius`
## (65.03 / 69.79 / 74.56 / 80 m, `SD:610/576/593/540`), scored by `Jig` with `fullDist = max_damage_radius` 15 m
## (`O/zima/Jig.as:26,36-39`; `SD:609/575/592/539`) over `max(auto_aiming_down 0.2792527, auto_aiming_up 0.2268928)`
## (`SD:603-604`); `Sib.jesenebo()` — the winning direction, the gun axis when nothing scored (`TG/Fetajid.as:43,59-63`).
## [param from] is not read: the frame carries the muzzle.
func _aim_direction(_from: Vector3, gun: Vector3) -> Vector3:
	if _tank == null or not _tank.is_inside_tree():
		return gun
	var result: WeaponTargetSystem.Result = auto_aim(_barrel_index())
	return result.direction if result != null else gun


## Puts an RSC shell in the air ([method WeaponProjectile.launch_rsc]): from [param muzzle] along
## [param direction], its first step sweeping the barrel from [param origin] (`Jybawabaz.rykysap`,
## `O/facod/Jybawabaz.as:127-143`, copies `hiwanu` and `vegenel` out of the gun params), with this turret's
## [member _rsc_rules], speed, flight limit, ring radius and — ricochet — `maxRicochetCount`. It flies through RSC's
## WEAPON group (`O/facod/Fiwugowyr.as:33`; `O/fatik/Pizafi.as:139`; [method Weapon.hit_collision_mask]): the map and
## every tank's weapon-hit volume, turret boxes and standing wrecks included. The shooter is the one body `considerBody`
## filters (`Jybawabaz.as:234-237`; ricochet until its first bounce, `O/fatik/Pizafi.as:282-285`) — both its RIDs
## ([method Weapon.shooter_exclude]). Returns the shell, or null when [WeaponProjectile] refused the arguments (it warns
## itself).
func _launch_rsc_shell(origin: Vector3, muzzle: Vector3, direction: Vector3) -> WeaponProjectile:
	var parent: Node3D = _effect_parent()
	var exclude: Array[RID] = shooter_exclude()
	var shell: WeaponProjectile = WeaponProjectile.launch_rsc(parent, origin, muzzle, direction, _shell_speed_mps(),
		_shell_range_m(), _shell_radius_m(), _max_bounces(), hit_collision_mask(), exclude, _rsc_rules)
	if shell == null:
		return null
	_track_shell(shell)
	return shell


## Keeps [param shell] in [member _shells], dresses it and listens to its four reports.
func _track_shell(shell: WeaponProjectile) -> void:
	_shells.append(shell)
	_dress_shell(shell)
	shell.hit_tank.connect(_on_shell_hit_tank.bind(shell))
	shell.hit_map.connect(_on_shell_hit_map.bind(shell))
	shell.expired.connect(_on_shell_expired.bind(shell))
	shell.bounced.connect(_on_shell_bounced.bind(shell))
	shell_launched.emit(shell)


## Hangs the flying ball — and, for twins, its light — under the shell (`PlasmaShot.addToContainer`,
## :105-110). Ricochet extends this with its tail and its own light.
func _dress_shell(shell: WeaponProjectile) -> void:
	var visual: ShellVisual = ShellVisual.new()
	visual.name = "ShellVisual"
	shell.add_child(visual)
	shell.visual = visual
	if _shell_sheet != null:
		visual.ball = ShotSprite.on_shell(visual, _shell_sheet, _profile.shell_size_m,
			SHELL_SPIN_RAD_PER_S, _profile.shell_random_roll, _profile.shell_soft_attenuation_m, _profile.effect_tint)
	if _profile.shell_light:
		# D-13: the single-keyframe `<id>_m<N>_shot` row, held for the shell's whole life. The
		# original's constant white omni (PlasmaShot.as:58, :70, :109 — 1.50 → 5.00 m, 0.4) is what
		# it replaces.
		var animation: Dictionary = WeaponLights.animation(_light_id("shot"))
		if not animation.is_empty():
			visual.light = WeaponLight.play_loop(visual, animation, shell, Vector3.ZERO)


## The muzzle sprite, the muzzle light and the gun report
## (`WeaponCommonModel.createShotEffects` → `PlasmaSFXModel.createShotEffects`, :79-96).
func _play_shot_effects(index: int, muzzle: Transform3D, _origin: Vector3) -> void:
	var parent: Node3D = _effect_parent()
	var local_muzzle: Vector3 = _tank.get_muzzle_local(index)
	if _profile.muzzle_sprite and _muzzle_texture != null:
		# `SpriteShotEffect.init(material, muzzleLocalPos, turret, 10, 85, 50, 50, ct)`
		# (PlasmaSFXModel.as:84): anchored to the TURRET, `localOffset` further down the barrel —
		# the marker's forward axis is local −Z here (weapon.gd:181-184).
		ShotSprite.at_muzzle(_turret, local_muzzle + Vector3(0.0, 0.0, -_profile.muzzle_offset_m),
			_profile.muzzle_size_m, _profile.muzzle_bright_ms, _profile.muzzle_fade_ms, _muzzle_texture,
			MUZZLE_SOFT_ATTENUATION_M, _profile.effect_tint)
	if _profile.muzzle_light and parent != null:
		var muzzle_light: Dictionary = WeaponLights.animation(_light_id("muzzle"))
		if not muzzle_light.is_empty():
			WeaponLight.play(parent, muzzle_light, muzzle.origin, _turret, local_muzzle)
	if parent == null:
		return
	if _shot_sound != null:
		var at: Vector3 = muzzle.origin if _profile.shot_sound_at_muzzle else _turret.global_position
		WeaponAudio.play_3d(parent, _shot_sound, at, _profile.shot_sound_volume, 0)


## The explosion sprite and its light at the point the shell touched (`createExplosionEffects`,
## PlasmaSFXModel.as:105-124). No impact sound: twins loads one and hands `null` for the slot (PlasmaSFXModel.as:115, D-14).
## [param victim] is null for the map; the base explosion does not care, ricochet's sound does not
## either, so it is here for a subclass that might.
func _play_impact_effects(world_point: Vector3, victim: PlayerTank) -> void:
	var parent: Node3D = _effect_parent()
	if parent == null:
		return
	if _explosion_sheet != null:
		# blendMode "normal" for both families: `explosionEffect.init(…)` passes no blend
		# (PlasmaSFXModel.as:113), so AnimatedSpriteEffectNew.as:28's default holds.
		BillboardSheet.play(parent, _explosion_sheet, world_point,
			_profile.explosion_size_m * (_profile.tank_hit_scale if victim != null else 1.0),
			EXPLOSION_OFFSET_TO_CAMERA_M, false, _profile.effect_tint)
	if not _profile.explosion_light:
		return
	var explosion_light: Dictionary = WeaponLights.animation(_light_id("explosion"))
	if not explosion_light.is_empty():
		WeaponLight.play(parent, explosion_light, _toward_camera(world_point, EXPLOSION_LIGHT_OFFSET_M),
			null, Vector3.ZERO)


# --- What the shell reports ----------------------------------------------------------------------


## A shell touched a tank: the explosion at the contact, the impulse along the shell's heading there and the
## damage report. [param direction] is the shell's heading at the contact (after any bounce), [param travelled_metres]
## the path flown to it.
##
## RSC (twins, ricochet): `tank.tyvedyz(hitPoint, shellDir, impactForce × W(distance))` — twins `Qeg.zasesono`
## (`O/venu/Qeg.as:95-101`), ricochet `Pizafi.zuhanizu` (`O/fatik/Pizafi.as:334-342`) — with `distance` the shell's
## `travelled + t` (`Jybawabaz.pawa`, `O/facod/Jybawabaz.as:264-267`; `Pizafi.as:146,165`) and `W` the shots-data
## distance weakening ([method WeaponStats.weakening], spec §1.7): twins full to 15 m, falling to 5.78 / 10.3 /
## 14.83 / 20 % at 65.03 / 69.79 / 74.56 / 80 m (`SD:609-611/575-577/592-594/539-541`); ricochet full to 67.38 /
## 72.29 / 77.19 / 80 m and 0 at 81.06 / 88.43 / 95.79 / 100 m (`SD:776-778/734-736/755-757/713-715`), so a ricochet
## shell at its `shotDistance` pushes with nothing. The damage itself is the server's (spec §4.3; P-SERVER): the
## report carries the row's roll, and [signal Weapon.target_hit] the distance the server weakens it by.
func _on_shell_hit_tank(victim: PlayerTank, world_point: Vector3, direction: Vector3,
		travelled_metres: float, shell: WeaponProjectile) -> void:
	_forget_shell(shell)
	_last_hit_heading = direction
	_play_impact_effects(world_point, victim)
	if not _is_twins() or _is_enemy_tank(victim):
		apply_impulse_coeff(victim, world_point, direction, stats.impact_coeff * stats.weakening(travelled_metres))
	damage_dealt.emit(victim, stats.roll_damage(), world_point)
	# A tank contact carries no surface normal (the ring reports its ray's point, not a face); the
	# reversed heading stands in for it — an assumption nothing downstream depends on.
	target_hit.emit(world_point, -direction, victim, travelled_metres)


## True for the twins turret (the family is shared with ricochet).
func _is_twins() -> bool:
	return stats != null and stats.turret_id == "twins"


## OWNER-DIRECTED (2026-11-09), twins: its shell's push lands on an ENEMY tank only — never on the shooter's own tank and
## never on a teammate. In a mode with no teams ("" on both) every other tank is an enemy.
func _is_enemy_tank(victim: PlayerTank) -> bool:
	if victim == null or victim == _tank:
		return false
	var mine: String = aim_team()
	if mine == "":
		return true
	return not (victim.has_meta(RemoteTank.TEAM_META) and String(victim.get_meta(RemoteTank.TEAM_META)) == mine)


## The heading of the shell behind the tank hit being reported, at the contact — the direction RSC pushes the victim
## along (`tyvedyz(hitPoint, shellDir, …)`: twins `O/venu/Qeg.as:95-101`, ricochet `O/fatik/Pizafi.as:334-342`, after
## its last bounce). Valid inside the [signal Weapon.target_hit] / [signal Weapon.damage_dealt] of a tank hit, which is
## where [BattleScreen] and the bot bridge read it for `battle.hit`'s `targets[].direction` (docs/RSC_PORT_SPEC.md
## §4.1.4): several shells are in flight at once, so the server cannot tell from the hit which shot's direction it was.
func last_hit_heading() -> Vector3:
	return _last_hit_heading


## A shell ended on the map: the explosion, and a crater where the turret has one — RSC twins
## `Qeg.zasesono`'s static branch (`O/venu/Qeg.as:107-113`: `fire_static` and the crater), ricochet's last wall
## (`Pizafi.kotaliqi`, `O/fatik/Pizafi.as:198-209`: the explosion and `fire_static`, no crater).
func _on_shell_hit_map(world_point: Vector3, normal: Vector3, _direction: Vector3,
		travelled_metres: float, _bounces_left: int, shell: WeaponProjectile) -> void:
	_forget_shell(shell)
	_play_impact_effects(world_point, null)
	var parent: Node3D = _effect_parent()
	if _decal_texture != null and parent != null:
		WeaponDecal.drop(parent, world_point, normal, _profile.decal_radius_m, _decal_texture,
			_profile.decal_random_rotation)
	target_hit.emit(world_point, normal, null, travelled_metres)


## The flight limit is spent: bookkeeping only, no effect, no signal — RSC `Fiwugowyr.qocudup` → `destroy`
## (`O/facod/Fiwugowyr.as:69-72,85-88`) and `Pizafi.update`'s range gate (`O/fatik/Pizafi.as:127-131`), TankiVerse
## `plasmaShotDissolved` (PlasmaModel.as:291-294).
func _on_shell_expired(_world_point: Vector3, _travelled_metres: float, shell: WeaponProjectile) -> void:
	_forget_shell(shell)


## Twins never bounces (its shell takes no bounces, [method _max_bounces]); ricochet
## overrides this with its flash and its report.
func _on_shell_bounced(_world_point: Vector3, _normal: Vector3, _new_direction: Vector3,
		_bounces_left: int, _shell: WeaponProjectile) -> void:
	pass


func _forget_shell(shell: WeaponProjectile) -> void:
	_shells.erase(shell)


# --- The small overridable bits ----------------------------------------------------------------


## The numbers of this turret's presentation: twins' by asset id. Ricochet builds its
## own from its own constants.
func _build_profile() -> Profile:
	return Profile.for_asset(stats.asset_id)


## Which barrel fires: `currBarrel`, which twins steps after every shot.
func _barrel_index() -> int:
	return _barrel


## The shell's speed, metres per second ([method WeaponStats.shell_speed_mps]): RSC twins `special_entity.speed`
## 65.03 / 69.79 / 74.56 / 80 (`SD:616/582/599/546`; `Qeg.vuq`, `O/venu/Qeg.as:81-84`), RSC ricochet `shellSpeed`
## (`O/fatik/Fugorybo.as:95-103`). The RSC client
## multiplies by 100 into centimetres (`O/venu/Pocifafoc.as:53-61`); this port works in metres and does not.
func _shell_speed_mps() -> float:
	return stats.shell_speed_mps()


## The flight limit, metres ([method WeaponStats.shell_range_m]): RSC twins `min_damage_radius` 65.03 / 69.79 /
## 74.56 / 80 (`Qeg.rywycahe` → `weakening.wyky()`, `O/venu/Qeg.as:86-89`; `SD:610/576/593/540`), RSC ricochet
## `shotDistance` (`O/fatik/Pizafi.as:127`).
func _shell_range_m() -> float:
	return stats.shell_range_m()


## The ring radius, metres ([method WeaponStats.shell_radius_m]): RSC `shellRadius` 0.5 on every twins and ricochet
## modification (`Qeg.gow`, `O/venu/Qeg.as:150-153`, `SD:615/581/598/545`; `Pizafi.gow`, `O/fatik/Pizafi.as:423-426`).
func _shell_radius_m() -> float:
	return stats.shell_radius_m()


## How many map hits mirror the shell before one ends it: none for twins (the RSC `InelasticShell` ends on its
## first static hit, `O/facod/Fiwugowyr.as:33-47`); ricochet overrides it.
func _max_bounces() -> int:
	return 0


## `turret/<asset id>/m<N>/<file>` under the weapons data folder.
func _asset_path(file_name: String, modification: int) -> String:
	return ShotEffects.legacy_path(stats.turret_id, shot_effect_id, file_name, "turret/%s/m%d/%s" % [stats.asset_id, modification, file_name])


## The `sfx_data.json` key for one of this turret's light animations: `<turret>_m<N>_<event>`,
## exactly as `LightDataManager` keys them.
func _light_id(event: String) -> String:
	return ShotEffects.event_light(stats.turret_id, shot_effect_id, event, "%s_m%d_%s" % [stats.asset_id, stats.art_modification, event])


## Where a world-space effect goes: the battle's [WeaponField], or — in a dev tool that built a tank
## with no field in the tree — the tank's own parent, the nearest node that does not turn with the
## turret. The same rule as [method HitscanWeapon._effect_parent].
func _effect_parent() -> Node3D:
	if _field != null and is_instance_valid(_field):
		return _field
	_field = WeaponField.for_node(self)
	if _field != null:
		return _field
	if _tank != null and _tank.get_parent() is Node3D:
		return _tank.get_parent() as Node3D
	return _tank


## [param point] pushed [param distance] metres toward the active camera — the original's
## `StaticObject3DPositionProvider`, which does the same every frame for the sprite itself.
func _toward_camera(point: Vector3, distance: float) -> Vector3:
	var parent: Node3D = _effect_parent()
	var field: WeaponField = parent as WeaponField
	var camera: Camera3D = field.active_camera() if field != null else null
	if camera == null and is_inside_tree():
		camera = get_viewport().get_camera_3d()
	if camera == null:
		return point
	return point + (camera.global_position - point).normalized() * distance


# --- The per-turret numbers ----------------------------------------------------------------------


## The presentation numbers that differ between twins and ricochet. They are constants in two
## different ActionScript files, which is why they are a table keyed by the asset id and not a
## subclass: nothing in the LOOP differs. Every value carries the line it was read from; twins' builder below and
## [RicochetWeapon]'s are the only places a number is written.
class Profile extends RefCounted:
	## Which asset folder these numbers belong to (`twins` or `ricochet`).
	var asset_id: String = ""
	## The explosion sheet under `m<N>/`, its cell in pixels and its rate.
	var explosion_file: String = ""
	var explosion_frame: Vector2i = Vector2i.ZERO
	var explosion_fps: float = 30.0
	## The explosion sprite's side, metres.
	var explosion_size_m: float = 0.0
	## What the sprite is scaled by when the shell touched a tank (1.0 = full size; see TANK_HIT_EXPLOSION_SCALE). The map's
	## contact always draws it at full size.
	var tank_hit_scale: float = 1.0
	## Whether the `<id>_m<N>_explosion` light plays at the contact.
	var explosion_light: bool = false
	## Whether the flying ball is drawn from [member shell_file] at all. False for a turret whose
	## shell carries a head of its own instead — ricochet's [ElectricShell] — in which case none of
	## the `shell_*` art below is read.
	var shell_sprite: bool = true
	## The flying ball's sheet, cell and rate.
	var shell_file: String = ""
	var shell_frame: Vector2i = Vector2i.ZERO
	var shell_fps: float = 30.0
	## The ball's side, metres.
	var shell_size_m: float = 0.0
	## Whether the ball starts at a random roll.
	var shell_random_roll: bool = false
	## The ball's soft-particle depth fade, metres.
	var shell_soft_attenuation_m: float = 0.0
	## Whether the `<id>_m<N>_shot` light rides the shell.
	var shell_light: bool = false
	## The muzzle sprite (`SpriteShotEffect`): whether there is one, its file under `m<N>/`, how far
	## past the muzzle it stands (metres), its side (metres) and its bright / fade times (ms).
	var muzzle_sprite: bool = false
	var muzzle_file: String = ""
	var muzzle_offset_m: float = 0.0
	var muzzle_size_m: float = 0.0
	var muzzle_bright_ms: int = 0
	var muzzle_fade_ms: int = 0
	## Whether the `<id>_m<N>_muzzle` light plays at the muzzle.
	var muzzle_light: bool = false
	## The gun report: file under the data folder, base volume, and whether it plays at the muzzle
	## (true) or at the turret mesh origin (false).
	var shot_sound_file: String = ""
	var shot_sound_volume: float = 1.0
	var shot_sound_at_muzzle: bool = true
	## The crater: "" for none; under the DECAL folder.
	var decal_file: String = ""
	var decal_radius_m: float = 0.0
	var decal_random_rotation: bool = true
	## The hue the muzzle sprite and the explosion sheet are RECOLOURED onto (see
	## [constant BillboardSheet.TINT_FUNCTION]); its alpha is how far, 0 leaving the art as shipped.
	## Ricochet only: its shell has a colour ladder of its own and the sprites were drawn in another.
	var effect_tint: Color = Color(0.0, 0.0, 0.0, 0.0)

	## Built profiles, one per asset id.
	static var _profiles: Dictionary = {}

	## The profile for [param turret_asset_id]: twins', or — for an asset this family was
	## never written for — twins' with a warning, so a mis-wired catalog row still shoots.
	static func for_asset(turret_asset_id: String) -> Profile:
		var key: String = turret_asset_id.strip_edges().to_lower()
		if _profiles.has(key):
			return _profiles[key]
		var built: Profile = null
		match key:
			"twins":
				built = _twins()
			_:
				push_warning("ProjectileWeapon: no profile for asset \"%s\"; using twins'." % turret_asset_id)
				built = _twins()
		_profiles[key] = built
		return built

	## Twins — PlasmaSFXModel.as, PlasmaShot.as, PlasmaModel.as.
	static func _twins() -> Profile:
		var p: Profile = Profile.new()
		p.asset_id = "twins"
		# `getTextureAnimation(null, explosionTexture, 200, 200)`, `fps = 30` (PlasmaSFXModel.as:72-73)
		# over `turret/twins/m<N>/explosion.png`, 2000 × 200 px on all four modifications (measured):
		# 10 frames, 333.33 ms. `twins_m<N>_explosionTexture` (resourceImages.json:4863-4876).
		p.explosion_file = "explosion.png"
		p.explosion_frame = Vector2i(200, 200)
		p.explosion_fps = 30.0
		# `var size:Number = 260` (PlasmaSFXModel.as:108) — hard-coded, so the weakening coefficient
		# never scales it: 2.60 m in the source. OWNER-DIRECTED (2026-09-21, "twins' shot is very
		# large, reduce it slightly"): drawn at ×0.8, 2.08 m. Presentation only — the hit geometry
		# (RSC `shellRadius`, the eight-ray ring) is untouched.
		p.explosion_size_m = 2.08
		p.tank_hit_scale = TANK_HIT_EXPLOSION_SCALE
		# `createExplosionLightEffect` → `twins_m<N>_explosion` (PlasmaSFXModel.as:114, :117-124).
		p.explosion_light = true
		# `getTextureAnimation(null, plasmaTexture, 150, 150)`, `fps = 20` (PlasmaSFXModel.as:74-75)
		# over `turret/twins/m<N>/charge.png`, 1500 × 150 px (measured): 10 frames looped
		# (PlasmaShot.as:101), 500 ms per lap. `PlasmaShot.ANIMATION_FPS = 30` (:34) is declared and
		# never used. `twins_m<N>_plasmaTexture` (resourceImages.json:4883-4896).
		p.shell_file = "charge.png"
		p.shell_frame = Vector2i(150, 150)
		p.shell_fps = 20.0
		# `PlasmaShot.SIZE = 250` (PlasmaShot.as:30): 2.50 m square in the source. OWNER-DIRECTED
		# (2026-09-21, same instruction): drawn at ×0.8, 2.00 m. (That was set against the TankiVerse 2.06 m hit
		# ring; the RSC ring is 1.00 m across, `shellRadius` 0.5, `SD:615` — the drawn size is not tied to it.)
		p.shell_size_m = 2.00
		# `sprite.rotation = 6.28 * Math.random()` (PlasmaShot.as:99).
		p.shell_random_roll = true
		p.shell_soft_attenuation_m = SHELL_SOFT_ATTENUATION_M
		# D-13: `twins_m<N>_shot` on the shell.
		p.shell_light = true
		# `SpriteShotEffect.init(shotFlashMaterial, muzzleLocalPos, turret, 10, 85, 50, 50, ct)`
		# (PlasmaSFXModel.as:84; signature SpriteShotEffect.as:38): 10 cm past the muzzle, 85 cm
		# square, 50 ms bright then 50 ms of linear fade. The material is the whole `shot.png`
		# (:63-64), 100 × 100 px (measured), `twins_m<N>_shotTexture` (resourceImages.json:4903-4916).
		p.muzzle_sprite = true
		p.muzzle_file = "shot.png"
		p.muzzle_offset_m = 0.10
		# 85 cm in the source; OWNER-DIRECTED ×0.8 with the two above: 0.68 m.
		p.muzzle_size_m = 0.68
		p.muzzle_bright_ms = 50
		p.muzzle_fade_ms = 50
		# D-13: `twins_m<N>_muzzle` at the muzzle.
		p.muzzle_light = true
		# `twins_shotSound` → `turret/twins/plazma_shot.mp3` (resourceSound.json:109-110), volume 0.8
		# (PlasmaSFXModel.as:88), positioned at the turret mesh origin (:89-92).
		p.shot_sound_file = "turret/twins/plazma_shot.mp3"
		p.shot_sound_volume = 0.8
		p.shot_sound_at_muzzle = false
		# `addDecal(hitPos, _barrelOrigin, 100, decalMaterial)` (PlasmaModel.as:341): a 1.00 m crater
		# from `plasma/PlasmaModel_decal.png` (PlasmaModel_decal.as:6; 100 × 100 px, measured), with
		# the default random rotation.
		p.decal_file = "plasma/PlasmaModel_decal.png"
		p.decal_radius_m = 1.00
		p.decal_random_rotation = true
		return p


# --- The two sprites -----------------------------------------------------------------------------


## A camera-facing quad that also ROLLS about the view axis — Alternativa's `Sprite3D.rotation`,
## which [BillboardSheet] does not carry because none of its callers set it. Two of the original's
## objects live in it:
##   * `sfx/SpriteShotEffect` (:38-88), the muzzle flash of twins and ricochet: welded to the turret
##     `localOffset` past the muzzle marker, a random roll, `brightTime` at full alpha, then
##     `fadeTime` of `alpha = time / fadeTime`, gone;
##   * `AnimatedSprite3D` on a shell (PlasmaShot.as:69, :96-101, :177-186): a looped flipbook at the
##     sheet's own rate, a random start frame, spun at a constant rate, riding the shell's position.
## Both test their counter BEFORE they subtract it (SpriteShotEffect.as:63, :74), so a 50 ms phase is
## drawn for 50 ms plus one frame — kept literally.
class ShotSprite extends MeshInstance3D:
	## A muzzle sprite, or one on a shell.
	enum Mode { MUZZLE, SHELL }
	## The muzzle sprite's two states — `STATE_BRIGHT`, `STATE_FADE` (SpriteShotEffect.as:20-21).
	enum Phase { BRIGHT, FADE }

	var _mode: Mode = Mode.SHELL
	## [BillboardSheet]'s effect material: the frame rect, `alpha`, the recolour and the composite.
	var _material: ShaderMaterial = null
	## The recolour asked for (see [constant BillboardSheet.TINT_FUNCTION]); an alpha of 0 draws the art as it is.
	var _tint: Color = Color(0.0, 0.0, 0.0, 0.0)
	## The sheet a shell sprite walks; a muzzle sprite has none (the whole texture is the frame).
	var _sheet: WeaponAssets.Sheet = null
	## The fractional frame (`AnimatedSprite3D.update`) and the whole one last written.
	var _frame: float = 0.0
	var _frame_index: int = -1
	## The roll about the view axis, radians, and its rate per second.
	var _roll: float = 0.0
	var _spin: float = 0.0
	## The muzzle sprite's anchor: the turret and the marker-plus-offset in its space.
	var _turret: Node3D = null
	var _local_anchor: Vector3 = Vector3.ZERO
	## The muzzle sprite's timeline.
	var _phase: Phase = Phase.BRIGHT
	var _time_ms: float = 0.0
	var _fade_ms: float = 0.0

	## `SpriteShotEffect.init` (:38-53) on [param turret] at [param local_anchor] (turret space,
	## the muzzle marker already moved down the barrel): [param size_metres] square, bright for
	## [param bright_ms], fading for [param fade_ms], the whole [param texture] as its face, a random
	## roll (:48). Returns null when there is nothing to draw it with.
	static func at_muzzle(turret: Node3D, local_anchor: Vector3, size_metres: float, bright_ms: int,
			fade_ms: int, texture: Texture2D, soft_attenuation_m: float,
			tint: Color = Color(0.0, 0.0, 0.0, 0.0)) -> ShotSprite:
		if turret == null or texture == null:
			return null
		var sprite: ShotSprite = ShotSprite.new()
		sprite.name = "MuzzleSprite"
		sprite._tint = tint
		sprite._mode = Mode.MUZZLE
		sprite._turret = turret
		sprite._local_anchor = local_anchor
		sprite._phase = Phase.BRIGHT
		sprite._time_ms = float(bright_ms)
		sprite._fade_ms = float(fade_ms)
		sprite._roll = randf() * TAU
		sprite._build(texture, size_metres, soft_attenuation_m)
		# Under the turret and not under the field: it follows the barrel for its whole 100 ms
		# (SpriteShotEffect.as:82-86 re-derives its place from the turret matrix every frame).
		turret.add_child(sprite)
		sprite._face(turret.global_transform * local_anchor)
		return sprite

	## `AnimatedSprite3D` on a shell (PlasmaShot.as:69, :96-101): [param sheet] looped at its own rate
	## from a random start frame (:98), [param size_metres] square, spun at [param spin_rad_per_s],
	## starting at a random roll when [param random_roll] (:99) and at 0 otherwise.
	## Rides [param parent]'s position.
	static func on_shell(parent: Node3D, sheet: WeaponAssets.Sheet, size_metres: float,
			spin_rad_per_s: float, random_roll: bool, soft_attenuation_m: float,
			tint: Color = Color(0.0, 0.0, 0.0, 0.0)) -> ShotSprite:
		if parent == null or sheet == null or sheet.texture == null:
			return null
		var sprite: ShotSprite = ShotSprite.new()
		sprite.name = "ShellSprite"
		sprite._tint = tint
		sprite._mode = Mode.SHELL
		sprite._sheet = sheet
		sprite._spin = spin_rad_per_s
		sprite._roll = randf() * TAU if random_roll else 0.0
		sprite._frame = randf() * float(maxi(sheet.frame_count, 1))
		sprite._build(sheet.texture, size_metres, soft_attenuation_m)
		parent.add_child(sprite)
		sprite._apply_frame(int(sprite._frame))
		sprite._face(parent.global_position)
		return sprite

	## Multiplies the sprite's alpha — the ricochet shell's fade over its last metres
	## (RicochetShot.as:320-337).
	func set_alpha(alpha: float) -> void:
		if _material != null:
			_material.set_shader_parameter(&"alpha", clampf(alpha, 0.0, 1.0))

	func _process(delta: float) -> void:
		var millis: float = delta * 1000.0
		match _mode:
			Mode.MUZZLE:
				if not is_instance_valid(_turret):
					queue_free()
					return
				# SpriteShotEffect.play (:58-81): the counter is tested before it is spent.
				if _phase == Phase.BRIGHT:
					if _time_ms < 0.0:
						_phase = Phase.FADE
						_time_ms = _fade_ms
					else:
						_time_ms -= millis
				else:
					if _time_ms < 0.0:
						queue_free()
						return
					_time_ms -= millis
					set_alpha(_time_ms / _fade_ms if _fade_ms > 0.0 else 0.0)
				if _turret.is_inside_tree():
					_face(_turret.global_transform * _local_anchor)
			Mode.SHELL:
				var parent: Node3D = get_parent() as Node3D
				if parent == null:
					return
				# `sprite.update(dt)` (PlasmaShot.as:127) with `looped = true` (:101).
				if _sheet != null and _sheet.frame_count > 0:
					_frame = fposmod(_frame + delta * _sheet.fps, float(_sheet.frame_count))
					_apply_frame(int(_frame))
				_roll += _spin * delta
				_face(parent.global_position)

	## Writes frame [param index]'s rectangle of the sheet into the material's frame rect.
	func _apply_frame(index: int) -> void:
		if _material == null or _sheet == null or index == _frame_index:
			return
		_frame_index = index
		var rect: Rect2 = _sheet.frame_uv(clampi(index, 0, maxi(_sheet.frame_count - 1, 0)))
		if rect.size.x <= 0.0 or rect.size.y <= 0.0:
			return
		_material.set_shader_parameter(&"frame_uv", Vector4(rect.position.x, rect.position.y, rect.size.x, rect.size.y))

	## Places the quad at [param anchor], facing the camera, rolled about the view axis: the camera's
	## own basis (a screen-aligned sprite, as [BillboardSheet] does) times `Sprite3D.rotation` about
	## the quad's normal — local +Z, which is the axis that points at the camera.
	func _face(anchor: Vector3) -> void:
		var roll: Basis = Basis(Vector3.BACK, _roll)
		var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
		if camera == null:
			global_transform = Transform3D(roll, anchor)
			return
		global_transform = Transform3D(camera.global_basis * roll, anchor)

	## The quad, the material and the render flags every effect plane shares.
	func _build(texture: Texture2D, size_metres: float, soft_attenuation_m: float) -> void:
		var quad: QuadMesh = QuadMesh.new()
		quad.size = Vector2(size_metres, size_metres)
		mesh = quad
		_material = _build_material(texture, soft_attenuation_m, _tint)
		material_override = _material
		# `useShadowMap = false` / `useLight = false` on every effect sprite (AnimatedSprite3D.as:23-24,
		# SFXUtils.as:82-85), and nothing this short-lived belongs in a GI bake.
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		layers = GraphicsSettings.WEAPON_VISUAL_LAYER
		# Driven per rendered frame, so it must not also be interpolated between physics ticks.
		physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF

	## [BillboardSheet]'s effect material over [param texture]: unshaded, depth write off and cull disabled like
	## every effect plane, linear filtering with no mipmaps and no repeat (the frame rectangle is a uniform and a repeat
	## would wrap it into the neighbouring frame), the owner's recolour when [param tint] asks for one, and blendMode
	## "normal": SpriteShotEffect and the shells' AnimatedSprite3D set none (PlasmaSFXModel.as:84, PlasmaShot.as:96-101),
	## so the reference drew them straight-alpha over the frame (docs/WEAPONS_SPEC.md §4.3). The
	## proximity fade is the sprite's own [param soft_attenuation_m] when the player's soft-particles setting is on.
	static func _build_material(texture: Texture2D, soft_attenuation_m: float, tint: Color) -> ShaderMaterial:
		var material: ShaderMaterial = BillboardSheet._build_material(texture, false, tint)
		material.set_shader_parameter(&"fade_distance",
			soft_attenuation_m if soft_attenuation_m > 0.0 and GraphicsSettings.soft_particles_enabled() else 0.0)
		return material


## What rides a shell (`WeaponProjectile.visual`): the ball, an optional light, and — ricochet —
## the tail. It moves with the shell for free, being its child; what it does per frame is the two
## per-frame rules of `RicochetShot.play` that the ball and the tail cannot do alone
## (`RicochetShot.as:289-337`), both inert for twins, which leaves the two lengths at 0.
class ShellVisual extends Node3D:
	## The flying sprite.
	var ball: ShotSprite = null
	## The shell's light, or null (ricochet's own comes from [RicochetWeapon]).
	var light: WeaponLight = null
	## A head hung on the shell instead of — or beside — the ball: ricochet's [ElectricShell].
	## Anything with a `set_alpha(float)` fades with the ball over the shell's last metres.
	var head: Node3D = null
	## The tail behind the shell, or null (only ricochet has one).
	var trail: TrailQuad = null
	## The tail's own colour. The per-frame look-down alpha multiplies it, so a weapon that tints its
	## tail sets this once instead of fighting that rule every frame.
	var trail_tint: Color = Color.WHITE
	## How far behind the shell the tail reaches, metres.
	var trail_length_m: float = 0.0
	## Above this `|dot(shell − camera, heading)|` the tail thins out: `2 × (1 − dot)`
	## (RicochetShot.as:311-318).
	var trail_look_down_dot: float = 0.5
	## The ball fades to nothing over the last this many metres of the shell's range; 0 for no fade.
	var fade_last_m: float = 0.0
	## The shell's range, metres, for that fade.
	var range_m: float = 0.0

	func _process(_delta: float) -> void:
		var shell: WeaponProjectile = get_parent() as WeaponProjectile
		if shell == null:
			return
		var heading: Vector3 = shell.heading()
		var centre: Vector3 = shell.global_position
		if trail != null and is_instance_valid(trail):
			# `SFXUtils.alignObjectPlaneToView(tailTrail, currPos, direction, camera.pos)`
			# (RicochetShot.as:290): the plane's +Y is the heading and it spans `−length..0` behind the
			# anchor (`SimplePlane(width, length, 0.5, 1)`, :447; SimplePlane.as:27-28).
			trail.set_endpoints(centre, centre - heading * trail_length_m)
			var alpha: float = 1.0
			var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
			if camera != null:
				var to_shell: Vector3 = centre - camera.global_position
				if to_shell.length_squared() > 0.0:
					var facing: float = absf(to_shell.normalized().dot(heading))
					if facing > trail_look_down_dot:
						alpha = 2.0 * (1.0 - facing)
			# `× impactCoeff` (:313, :317) is 1 at every distance in this build (D-5).
			trail.set_tint(Color(trail_tint.r, trail_tint.g, trail_tint.b, trail_tint.a * alpha))
		if fade_last_m > 0.0:
			# RicochetShot.as:320-337: over the last 1000 cm, `alpha = round(remaining / 1000 × 100) / 100`.
			var faded: float = 1.0
			var travelled: float = shell.travelled()
			if travelled > range_m - fade_last_m:
				var remaining: float = range_m - travelled
				faded = roundf(remaining / fade_last_m * 100.0) / 100.0 if remaining >= 0.0 else 0.0
			if ball != null and is_instance_valid(ball):
				ball.set_alpha(faded)
			if head != null and is_instance_valid(head) and head.has_method("set_alpha"):
				head.call("set_alpha", faded)
