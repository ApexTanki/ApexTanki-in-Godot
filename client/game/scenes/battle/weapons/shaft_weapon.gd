class_name ShaftWeapon
extends BeamWeapon
## The sniper: a tap fires a quick shot, a hold opens the sniper mode and its release fires the aimed shot from
## the scope camera; an energy pool and the reload gate both shots.
##
## MECHANICS — the RSC shaft (docs/RSC_PORT_SPEC.md §2.9, §3.10; `R/weapons_a.md` §6). `AS/` is the decompiled RSC
## client (`RSC\Client\library.swf`), `WP/` = `AS/alternativa/tanks/models/weapon/`, `O/` = `AS/obfuscation/`,
## `TG/` = `AS/alternativa/tanks/models/weapons/targeting/`, `SD` = the RSC shots-data `D/shots-data.json`. The
## model is `WP/shaft/Fofewago.as`, the weapon `WP/shaft/Hora.as`, its states `O/gitepy/{IdleState, Cawejew, Pys,
## Mafew}.as` and transitions `O/fonu/{Fyw, Fepiwe, Fovijopir, Tolizel}.as`, the scope cameras
## `O/gur/{Qudylin, Wonesegy}.as` and the mouse turret controller `O/poluto/Fowu.as`.
##   * The state machine (`Hora.as:619-630`): IDLE → READY on a press, only when `now ≥ nextShotTime` (`IdleState`,
##     `Hora.as:603-606`); READY → ACTIVATION after [constant READY_HOLD_MS] held with a FULL pool (`Cawejew.as:27-37`),
##     READY → IDLE with a quick shot on a release (`Fyw`); ACTIVATION lasts `targetingTransitionTime` (`Pys.as:152-175`)
##     → AIMING, a release in it is a quick shot charged against the energy the activation started with (`Fepiwe`);
##     AIMING: a release fires the aimed shot and the mode ends `afterShotPause` later (`Mafew.as:123-129,154-167`).
##     The barrel inside the map (`Hora.mofufuqo`, `:453-466`) stops READY, ACTIVATION and AIMING without a shot.
##     Both shots stamp `nextShotTime = now + reload` (`:495,597`).
##   * The pool (`Hora.as:375-379,637-653`): `E(t) = clamp(E_add + (t − t0)·rate/1000, 0, max_energy)`, recharging at
##     `charge_rate` and draining at `discharge_rate` from ACTIVATION on; full after a reset (`:283-298`). A quick shot
##     needs and spends `fastShotEnergy` (`:570-573`); an aimed shot leaves `min(E, max − minAimedShotEnergy)` = 0
##     (`:497`). The HUD value is `E / max_energy` (`:305-308`).
##   * The quick shot (`Hora.hawapule`, `:562-601`): the sector targeting `Tirufyne` — angle-only priority, SINGLE hit
##     (`TG/Tirufyne.as:12-16`; `WP/shaft/Fofewago.as:184`); unless the barrel is in the map, the recoil `impactForce`
##     at the muzzle and the push `impactForce × W(t)` (W ≡ 1, correction C3) at the hit along the winning direction.
##   * The aimed shot (`Hora.gadotity`, `:484-498`): one ray from the scope camera along its look, the first tank it
##     meets and no other (`:500-542`); the push `impactForce + (aimingImpact − impactForce) × used / max_energy`,
##     `used` = the energy the mode has drained (`qesohilo`, `:671-675`), along the camera direction; the recoil
##     `impactForce` at the muzzle. Forces: `WeaponForces(aimingImpact × 5e6, impactForce × 5e6)` — the recoil slot
##     holds the COMMON impact, not the kickback (`WP/shaft/Fofewago.as:185`).
##   * Aiming: the turret's speed in ACTIVATION `horizontal_targeting_speed × turretTurnAcceleration` (`Pys.as:106-108`)
##     and in AIMING `k × horizontal_targeting_speed × targetingAcceleration` (`Mafew.as:107-112`, owner decision O-W5),
##     the acceleration `targetingAcceleration`, through the turret's own smoother (`O/garud/Rib.as:50,382-393`); the
##     elevation within `[−auto_aiming_down, +auto_aiming_up]`, accelerated at `horizontal_targeting_speed` up to
##     `vertical_targeting_speed × k` (`Hora.as:181`; `O/gur/Qudylin.as:114-135`), no sway; `k` is `Mafew.manojymy`
##     (`:185-199`), ≡ 1 with the data (`SD:50-52`).
##   * Damage is the server's (spec §4.9); this client's report mirrors the server's default (O-W4, ASSUMPTION A-3):
##     the quick shot the roll, the aimed shot `roll + (aimMaxDamage − roll) × used / max_energy`.
##
## PRESENTATION — the RSC scope uses a linear camera/skin/reticle transition during ACTIVATION, the native centered
## bitmap without an added black mask, and Bulo's follow-camera FOV / skin return at 0.005 per millisecond.
## The zoom and targeting loops and the trails' strip maths follow the port's effect implementations
## (`weapon/shaft/sfx/ShaftSFXModel.as`, `TargetingController.as`, `ShaftDeactivationTask.as` cites below). Since the
## owner's request of 2026-10-15 the PICTURES are RSC's — the muzzle flash, the trail, the explosion, the hit mark and the
## four reticles (res://assets/rsc_shaft/, [constant RSC_ART_DIR]) — and so is the zoom: RSC's own diagonal 40° → 23° FOV
## (`O/gitepy/Mafew.as:147`), which replaced the owner's 5× / 55° → 15°. RSC's shrub hiding is presentation and not
## ported. No laser pointer: RSC draws none (`laserPointerBlueColor` / `laserPointerRedColor`, `SD:57-58`, have no reader;
## owner decision r8, O-R8), and nothing relays an aim direction.
##
## The camera is a second [Camera3D] this weapon owns and makes current, not the tank's: [PlayerTank] rewrites its
## own camera every rendered frame (player_tank.gd `_apply_camera_arm`). Leaving the mode makes the tank's camera current
## again and restores its FOV. The hull fade uses local material copies, then hides local geometry at zero alpha;
## instance transparency alone does not work on the Mobile renderer. The controls are
## locked ([method PlayerTank.set_chassis_locked], throttle and steer only; the body keeps simulating, owner decision r7;
## RSC `stopMovement` + `finypa(true)`, `Pys.as:104-105`, `Hora.govuz` `:395-396`) from ACTIVATION to `legify`
## (`WP/shaft/Hora.as:424-446`, `finypa(false)` at `:435`), the turret keys and the steer keys still turning the turret.
## With mouse control and the mouse captured, the aim is RSC's MOUSE scope (`O/gur/Wonesegy.as`, `O/poluto/Fowu.as`) —
## see [method _update_mouse_aim].

## The two shots this weapon fires, so [method _fire_shot] knows which one it is resolving.
enum ShotKind {
	QUICK,  ## `Hora.hawapule` (`WP/shaft/Hora.as:562-601`): the sector targeting from the barrel origin
	AIMED,  ## `Hora.gadotity` (`:484-498`): one line from the scope camera
}

## The pool's mode — RSC `Hefad` (`Hora.as:137,637-653`).
enum EnergyMode {
	RECHARGE,  ## the pool rises at `charge_rate` per second
	DRAIN,     ## the pool falls at `discharge_rate` per second — ACTIVATION and AIMING
}

## The RSC state machine (`Huq`; `WP/shaft/Hora.as:619-630`) — the MECHANICS.
enum ShaftState {
	IDLE,        ## `IdleState`: waits for a press past `nextShotTime`
	READY,       ## `Cawejew`: the 200 ms hold; a release here is a quick shot
	ACTIVATION,  ## `Pys`: `targetingTransitionTime` of camera blend; a release here is a quick shot
	AIMING,      ## `Mafew`: the scope; a release here is the aimed shot, then `afterShotPause`
}

## The sniper picture's states — the PRESENTATION the owner's scope runs on (camera, zoom, mask, reticle, hull
## fade, loops). Driven by [enum ShaftState]: ACTIVATION is ZOOM_IN, AIMING before its shot is AIMING and after it
## POST_SHOT, and leaving AIMING or ACTIVATION restores the follow-camera FOV and skin in ZOOM_OUT while mechanics are IDLE.
enum AimState {
	IDLE,       ## no sniper picture
	ZOOM_IN,    ## ACTIVATION: the camera blend into the barrel and the hull fade
	AIMING,     ## AIMING: the scope, the elevation, the drain
	POST_SHOT,  ## AIMING after the aimed shot: the `afterShotPause`
	ZOOM_OUT,   ## the picture and the hull coming back
}


## One hit point's trail: `createEffectsForPoint` (ShaftSFXModel.as:203-223) — a `TrailEffect1`
## quad growing BACK from the hit point toward the shooter, and on a tank hit a `TrailEffect2` quad
## growing FORWARD past it, both fading over 1000 ms. One node under the field owns the one or two
## [TrailQuad]s and is their one clock, the way `TrailEffect1.play` counts `timeToLive` (:37-47).
class HitTrail extends Node3D:
	## `ShaftSFXData.trailLength = 500` centimetres (ShaftSFXData.as:20): the longest a trail is,
	## and the length one full strip of the texture covers (`len / 500` is the bottom V, :215).
	const MAX_LENGTH_M: float = 5.00
	## `TrailEffect1.WIDTH = 80` centimetres (TrailEffect1.as:15).
	const BACK_WIDTH_M: float = 0.80
	## `TrailEffect2.BASE_WIDTH = 48` centimetres (TrailEffect2.as:15).
	const FORWARD_WIDTH_M: float = 0.48
	## `Trail2`'s V runs 0.5 at the hit point to 1 at the far end (Trail2.as:23-26) and
	## `createTrailEffect(…, TrailEffect2, …, 0.5)` passes the same 0.5 (ShaftSFXModel.as:218).
	const FORWARD_V_START: float = 0.5
	## `TRAIL_DURATION = 1000` milliseconds (ShaftSFXModel.as:44); `alphaSpeed = 1 / duration`
	## per millisecond (TrailEffect1.as:34), so the alpha is `1 − elapsed / 1000`.
	const LIFE_MS: float = 1000.0
	## `Trail1.length` / `Trail2.length` clamp `if (value < 10) value = 10` centimetres
	## (Trail1.as:59-62, Trail2.as:59-62).
	const MIN_LENGTH_M: float = 0.10

	## The back-growing quad, `TrailEffect1`.
	var _back: TrailQuad = null
	## The forward-growing quad, `TrailEffect2`; null on a map hit.
	var _forward: TrailQuad = null
	## Milliseconds since the trail was made — `timeToLive` counted the other way.
	var _elapsed_ms: float = 0.0

	## Builds the trail at [param hit_point] along [param shot_direction] (world metres), reaching
	## [param length_m] back (and, when [param overshoot], forward), drawn with [param texture]
	## under [param parent]. Null when there is nothing to draw it with.
	static func play(parent: Node3D, hit_point: Vector3, shot_direction: Vector3, length_m: float,
			texture: Texture2D, overshoot: bool) -> HitTrail:
		if parent == null or texture == null:
			return null
		var trail: HitTrail = HitTrail.new()
		trail.name = "HitTrail"
		trail.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		parent.add_child(trail)
		var along: Vector3 = shot_direction.normalized()
		var reach: float = maxf(length_m, MIN_LENGTH_M)
		# Trail1 (Trail1.as:23-26, :35-46): the quad from `y = −length` to `y = 0` with the bottom
		# V at `length / 500` and the hit point at V = 0 — [TrailQuad]'s near end is `tiles`, its far
		# end 0, so the near end is the one back toward the shooter. blendMode "normal": Trail1 and
		# Trail2 set none (docs/WEAPONS_SPEC.md §4.3).
		trail._back = TrailQuad.between(trail, hit_point - along * reach, hit_point, BACK_WIDTH_M, texture, false, 0)
		if trail._back != null:
			trail._back.set_uv_tiles(reach / MAX_LENGTH_M)
		if overshoot:
			# Trail2 (Trail2.as:23-26): `y = 0` at V = 0.5, `y = +length` at V = 1. Built from the far
			# end back to the hit point, so the near end (V = tiles + scroll = 1.0) is the far end and
			# the hit point reads 0.5 — the same picture, mirrored across the strip's own width.
			trail._forward = TrailQuad.between(trail, hit_point + along * reach, hit_point, FORWARD_WIDTH_M,
				texture, false, 0)
			if trail._forward != null:
				trail._forward.set_uv_tiles(FORWARD_V_START)
				trail._forward.set_uv_scroll(FORWARD_V_START)
		trail._apply_alpha(1.0)
		return trail

	## Ends the trail now (`TrailEffect1.kill`, TrailEffect1.as:58-61). Safe to call twice.
	func stop() -> void:
		set_process(false)
		if is_instance_valid(_back):
			_back.stop()
		if is_instance_valid(_forward):
			_forward.stop()
		if not is_queued_for_deletion():
			queue_free()

	## How many quads this trail draws — one on a map hit, two on a tank hit. For the check.
	func quad_count() -> int:
		var count: int = 0
		if is_instance_valid(_back):
			count += 1
		if is_instance_valid(_forward):
			count += 1
		return count

	func _process(delta: float) -> void:
		# `if (timeToLive < 0) return false` (TrailEffect1.as:39-42): tested before the frame is
		# counted, so the quad is still drawn on the frame its time runs out.
		if _elapsed_ms > LIFE_MS:
			stop()
			return
		_elapsed_ms += delta * 1000.0
		_apply_alpha(clampf(1.0 - _elapsed_ms / LIFE_MS, 0.0, 1.0))

	## `beam.alpha = beam.alpha − alphaSpeed × dt` (TrailEffect1.as:44, TrailEffect2.as:44) on both.
	func _apply_alpha(alpha: float) -> void:
		if is_instance_valid(_back):
			_back.set_tint(Color(1.0, 1.0, 1.0, alpha))
		if is_instance_valid(_forward):
			_forward.set_tint(Color(1.0, 1.0, 1.0, alpha))


## The muzzle flash: `createMuzzleFlashEffect` (ShaftSFXModel.as:126-135) — a camera-facing
## `AnimatedSpriteEffectNew` on a `MuzzlePositionProvider`, i.e. a [BillboardSheet] that follows the
## turret. This node is the provider: it sits under the turret at the flash's local anchor and
## re-anchors the sheet's world point every frame before the sheet places itself, exactly as
## `MuzzlePositionProvider.updateObjectPosition` re-derives it from the turret matrix
## (MuzzlePositionProvider.as:33-40). Under the turret and not the field, so it dies with the tank.
class MuzzleSprite extends Node3D:
	## ASSUMPTION: the texel density of the 70 × 63 cm sprite the 60 × 53 TankiVerse frame had (`animSprite.init(70, 63,
	## …)`, ShaftSFXModel.as:133, about 85 px per metre) carried to the RSC frame: 102 × 102 px is 1.19 × 1.19 m.
	const SIZE_M: Vector2 = Vector2(1.19, 1.19)
	## `pos.init(param2, param1, 10)` (:131): 10 centimetres further down the barrel than the muzzle
	## marker (`localPosition.y += param3`, MuzzlePositionProvider.as:28). Tanki's +Y is local −Z.
	const FORWARD_OFFSET_M: float = 0.10
	## `muzzleFlashTexture` 75337 is a 512 × 128 sheet of FIVE flashes in a row, 102 px apart (the alpha channel's column
	## runs start at 20, 115, 213, 315 and 428 and are 64-86 px wide; rows 8-97): five frames of 102 × 102 and a
	## 2 px / 26 px padding to the power of two. A flash grows from a spark to a soft ball.
	const FRAME: Vector2i = Vector2i(102, 102)
	## ASSUMPTION: 20 fps makes the five frames the 250 ms the single 4 fps frame lasted.
	const FPS: float = 20.0

	## The flipbook this node anchors.
	var _sheet: BillboardSheet = null

	## Plays the flash on [param turret] at [param local_muzzle] (turret-local metres) and returns
	## the anchor node, or null when the sheet did not load.
	static func play(turret: Node3D, local_muzzle: Vector3, sheet: WeaponAssets.Sheet) -> MuzzleSprite:
		if turret == null or sheet == null:
			return null
		var anchor: MuzzleSprite = MuzzleSprite.new()
		anchor.name = "MuzzleSprite"
		anchor.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		turret.add_child(anchor)
		anchor.position = local_muzzle + Vector3(0.0, 0.0, -FORWARD_OFFSET_M)
		# Rotation 0 and no push toward the camera (`init(70, 63, anim, 0, pos)`, :133): the
		# provider's own point is where it stands. blendMode "normal", AnimatedSpriteEffectNew.as:28's
		# default (docs/WEAPONS_SPEC.md §4.3).
		var world_point: Vector3 = anchor.global_position
		anchor._sheet = BillboardSheet.play(anchor, sheet, world_point, SIZE_M.x, 0.0, false)
		if anchor._sheet == null:
			anchor.queue_free()
			return null
		var quad: QuadMesh = anchor._sheet.mesh as QuadMesh
		if quad != null:
			quad.size = SIZE_M
		return anchor

	func _process(_delta: float) -> void:
		# The sheet frees itself on its last frame (BillboardSheet._process); the anchor follows it.
		if not is_instance_valid(_sheet) or _sheet.is_queued_for_deletion():
			queue_free()
			return
		# The one write into another class's field this weapon makes, flagged for [BillboardSheet]
		# to grow a follow parameter: `_point` is the world point it re-places itself at every frame
		# (billboard_sheet.gd:99-101), and a provider is exactly something that moves that point.
		# Written from the PHYSICS pose on purpose. The sheet is a child of this anchor, which is a
		# child of the interpolated %TurretRoot: BillboardSheet._place stores its local transform
		# against the parent's physics pose and the renderer draws it at `parent_as_drawn × local`
		# (docs/FRAME_RATE.md, measurement 2), so the interpolation is applied by the engine already.
		# Reading `get_global_transform_interpolated()` here applied it a second time and drew the
		# flash up to one tick of travel behind its anchor — 0.033-0.101 m into the barrel tip at
		# 7.3-7.6 m/s, measured. Only a `top_level` node (PlayerTank's CameraArm) or a node under the
		# field reads the drawn pose itself.
		_sheet._point = global_position


# --- The RSC keys this class reads (weapon_catalog.gd EXTRAS_KEYS "shaft"; docs/RSC_PORT_SPEC.md §2.9) --------
# Every value is the row's `special_entity` (`SD`, the M0 row at `SD:24-60`; M1 `:83-119`, M2 `:122-158`, M3
# `:161-197`), read raw into `ShaftCC` (`BC:338-362`; `WP/shaft/Fofewago.as:114-120`).

## `max_energy` — the pool's full scale, 1000 on every modification (`SD:35 / 94 / 133 / 172`; `Hora.as:375-379`).
const KEY_MAX_ENERGY: String = "max_energy"
## `charge_rate` — energy per second while recharging: 124.08 / 126.52 / 128.96 / 130 (`SD:36 / 95 / 134 / 173`).
const KEY_CHARGE_RATE: String = "charge_rate"
## `discharge_rate` — energy per second while the mode drains: 254.4 / 286.9 / 319.4 / 333.33
## (`SD:37 / 96 / 135 / 174`; `Hora.as:648-650`).
const KEY_DISCHARGE_RATE: String = "discharge_rate"
## `vertical_targeting_speed` — rad/s, the elevation speed cap and the mouse pitch speed: 0.1584759 / 0.2010619 /
## 0.243648 / 0.2617994 (`SD:40 / 99 / 138 / 177`; `Hora.as:181` → `O/gur/Qudylin.as:44,121`; `Fofewago.as:277` →
## `O/garud/Vaba.as:36` → `O/poluto/Fowu.as:47-48,110-113`).
const KEY_VERTICAL_TARGETING_SPEED: String = "vertical_targeting_speed"
## `horizontal_targeting_speed` — the elevation ACCELERATION in rad/s² (`Qudylin.as:45,120`) and the factor of the
## turret's scoped speed (`O/gitepy/Pys.as:108`; `O/gitepy/Mafew.as:109`): 0.3169518 / 0.4019493 / 0.4871214 /
## 0.5235988 (`SD:41 / 100 / 139 / 178`).
const KEY_HORIZONTAL_TARGETING_SPEED: String = "horizontal_targeting_speed"
## `initial_fov` / `minimum_fov` — RSC's own scope FOV, the open and the closed end (diagonal, `O/gur/Wonesegy.as:171-184`):
## 0.6981317 / 0.4014257 rad on every modification (`SD:42-43` and siblings). Drawn since the owner's decision of
## 2026-10-15 ([method scope_fov]); before it they were read for [method aim_fov_degrees] only (D4).
const KEY_INITIAL_FOV: String = "initial_fov"
const KEY_MINIMUM_FOV: String = "minimum_fov"
## `afterShotPause` — ms the mode stays up after the aimed shot, 500 (`SD:46`; `Mafew.as:164`).
const KEY_AFTER_SHOT_PAUSE: String = "afterShotPause"
## `aimingImpact` — the aimed shot's push at a full drain, points: 5.0396 / 6.2586 / 7.4776 / 8 (`SD:47 / 106 / 145 /
## 184`; `Fofewago.as:185`; `Hora.as:671-675`).
const KEY_AIMING_IMPACT: String = "aimingImpact"
## `fastShotEnergy` — what a quick shot needs and spends: 443.28 / 421.34 / 399.4 / 390 (`SD:48 / 107 / 146 / 185`;
## `Hora.as:570-573`).
const KEY_FAST_SHOT_ENERGY: String = "fastShotEnergy"
## `minAimedShotEnergy` — the aimed shot leaves `min(E, max − this)` in the pool: 1000 (`SD:49`; `Hora.as:497`).
const KEY_MIN_AIMED_SHOT_ENERGY: String = "minAimedShotEnergy"
## `rotationCoeffKmin` / `T1` / `T2` — the AIMING speed factor `k` (`Mafew.manojymy`, `Mafew.as:185-199`):
## 1 / 0 / 0.95 on every modification (`SD:50-52`), so `k` ≡ 1.
const KEY_ROTATION_COEFF_KMIN: String = "rotationCoeffKmin"
const KEY_ROTATION_COEFF_T1: String = "rotationCoeffT1"
const KEY_ROTATION_COEFF_T2: String = "rotationCoeffT2"
## `targetingAcceleration` — the turret's acceleration in ACTIVATION and AIMING, rad/s², 0.4712389 (`SD:53`;
## `Pys.as:107`; `Mafew.as:94`).
const KEY_TARGETING_ACCELERATION: String = "targetingAcceleration"
## `targetingTransitionTime` — ms of ACTIVATION, 500 (`SD:54`; `Hora.as:626` → `Pys.as:85,110,156-163`).
const KEY_TARGETING_TRANSITION_TIME: String = "targetingTransitionTime"
## `aimMaxDamage` — the garage `SHAFT_AIMING_MODE_MAX_DAMAGE` 1650 / 2038 / 2620 / 2911 (`W/shaft.json:25 / 144 / 203 /
## 262`): the aimed shot's damage at a full drain, SERVER-side (O-W4, P-DATA); here only for the report.
const KEY_AIM_MAX_DAMAGE: String = "aimMaxDamage"

# --- The numbers that are code in RSC ------------------------------------------------------------------

## `MAX_DIRECTION_DELTA` 15° (`O/gur/Wonesegy.as:32-34`): with the mouse, the scope's yaw stays within this of the
## turret's (`:139-147`).
const MOUSE_AIM_MAX_DELTA: float = PI / 12.0
## How far past a tank the aimed shot walks through goes on from, metres: RSC's next start is 0.1 cm past the hit
## (`cyf + (time + 0.1) × direction`, `WP/shaft/Hora.as:518`).
const AIMED_RAY_STEP_M: float = 0.001
## ASSUMPTION: a bound on the tanks one aimed shot walks through ([method _aim_line]); RSC's loop has none, and a battle's
## line holds fewer.
const AIM_LINE_MAX_PASSES: int = 16
## READY's hold: `loqago = 200` ms (`WP/shaft/Hora.as:81`, `new Cawejew(this, loqago)` `:624`; `O/gitepy/Cawejew.as:22-36`).
## A release before it is a quick shot; past it, with a full pool, the mode opens.
const READY_HOLD_MS: int = 200
## The turret's speed-cap smoother `Dobyt(0.3, 10, 0, 0)` (`O/garud/Rib.as:50`; `AS/alternativa/tanks/battle/objects/
## tank/Dobyt.as:14-48`): a cap set with `setMaxTurnSpeed(v, false)` (ACTIVATION `Pys.as:108`, AIMING `Mafew.as:109`)
## is approached at +0.3 rad/s per second going up and −10 going down; one set with `true` (the exits, `Pys.as:141`,
## `Mafew.as:173`) is taken at once (`Rib.as:382-393`).
const TURRET_CAP_RISE_PER_S: float = 0.3
const TURRET_CAP_FALL_PER_S: float = 10.0
## RSC's own scope zoom (owner decision of 2026-10-15, replacing the owner's 55° → 15° / 5× of 2026-09-21): the FOV
## opens at `initial_fov` and closes to `minimum_fov` as the pool drains (`O/gitepy/Mafew.as:145-147`), 0.6981317 rad
## (40°) and 0.4014257 rad (23°) on all four modifications (`shots-data.json` `special_entity`, lines 42-43 of the M0 row;
## the catalog carries both keys). Both are DIAGONAL angles (`O/gur/Wonesegy.as:171-184`); the camera takes a vertical
## one, so [method vertical_fov_of_diagonal] converts them with the viewport's own shape. The fallbacks are for a row
## that lacks the keys.
const RSC_INITIAL_FOV_RAD: float = 0.6981317007977318
const RSC_MINIMUM_FOV_RAD: float = 0.4014257279586958
## The scope's vertical FOV at the moment the aimed shot was fired, degrees: what the zoom-out starts from. The first
## value is only the 16:9 reading of `initial_fov` until [method _read_stats] and the first shot replace it.
var _scope_release_fov: float = 20.2
## RSC Bulo: return FOV grows by 0.005 radians/ms on the follow camera, alongside skin alpha.
var _return_diagonal_fov: float = 0.0
var _return_target_diagonal_fov: float = 0.0
## `initial_fov` and `minimum_fov` of the row in degrees (diagonal), read by [method _read_stats].
var _initial_fov_deg: float = rad_to_deg(RSC_INITIAL_FOV_RAD)
var _minimum_fov_deg: float = rad_to_deg(RSC_MINIMUM_FOV_RAD)
## `targetCameraPosition = new Vector3(0, 30, 10)` (TargetingController.as:96): turret-local
## centimetres in Tanki's (right, forward, up) — 0.30 m ahead of the turret pivot and 0.10 m above it,
## which is (0, 0.10, −0.30) m in this project's (right, up, −forward) turret frame.
const ZOOM_IN_CAMERA_LOCAL: Vector3 = Vector3(0.0, 0.10, -0.30)
## `Quaternion.createFromAxisAngle(X_AXIS, −π/2)` (TargetingController.as:87) turns an Alternativa
## camera's +Z look axis onto the turret's forward: the blend ends looking straight down the barrel
## with no roll, which is the turret's own basis here. Kept as a named identity for the reader.
const ZOOM_IN_CAMERA_BASIS: Basis = Basis.IDENTITY
## `ALPHA_SPEED = 5 × 0.001` per millisecond (ShaftDeactivationTask.as:19): the hull comes back
## 0 → 1 in 200 ms.
const ZOOM_OUT_ALPHA_RATE_PER_MS: float = 0.005
## `SHOT_SOUND_VOLUME = 0.4` (ShaftSFXModel.as:48), at the muzzle (:121-123).
const SHAFT_SHOT_SOUND_VOLUME: float = 0.4
## `EXPLOSION_SOUND_VOLUME = 0.8` (ShaftSFXModel.as:41), at every hit point (:236-239).
const EXPLOSION_SOUND_VOLUME: float = 0.8
## `_loc3_.init(owner, param1, _loc2_, 100)` (ShaftSFXModel.as:238): the impact report starts 100 ms
## late, as smoky's does.
const EXPLOSION_SOUND_DELAY_MS: int = 100
## The loop that plays for the whole mode, at RSC's volume: `Sound3D.create(sfxData.zoomModeSound, kogyvy)` with
## `kogyvy = 0.35` (AS/alternativa/tanks/models/weapon/shaft/Roguqine.as:32, :77; audit V-48) — the same file as
## TankiVerse's, which plays it at `ZOOM_MODE_SOUND_VOLUME = 0.7` (ShaftSFXModel.as:37; this port's value until 2026-10-23).
const ZOOM_MODE_SOUND_VOLUME: float = 0.35
## `CHARGING_SOUND_FADE_TIME_MS = 1000` (ShaftSFXModel.as:42): the loop fades out over this when
## the pool reaches 0 (`fadeChargingEffect`, :108-116; `MobileSound3DEffect.fade`, :151-153).
const ZOOM_MODE_FADE_MS: float = 1000.0
## The targeting loop is `soundManager.playSound(sound, 0, 9999)` (ShaftSFXModel.as:169) → Flash's
## `Sound.play(startTime, loops, null)` (SoundManager.as:43-49): a flat 2-D channel at the default
## `SoundTransform` volume of 1.
const TARGETING_SOUND_VOLUME_DB: float = 0.0
## The pictures are the RSC / FlashTanki server's (owner request of 2026-10-15: "change the shot effect on Shaft"),
## `data/static/original/<id>/1/`, converted by tools/import_rsc_shaft.gd into this folder (PROVENANCE.txt names the
## sources). `garage/items/weapons/default/shaft.json` gives the `visual` block to modification 0 alone, so the muzzle,
## the trail, the explosion and the hit mark are one set for the four modifications; the reticle is the one picture
## `shots-data.json` names per modification (`reticleImageId`). They replace the TankiVerse / Tanki Online sheets
## (`turret/shaft/m{N}/shaft_*.png`, `Indicator_aim_m{N}.png`, `ShaftModel_decal.png`).
const RSC_ART_DIR: String = "res://assets/rsc_shaft/"
## `explosionTexture` 970970: a 1024 × 256 sheet of 13 frames in one row, each 78 wide (the column runs of the alpha
## channel are 78 px apart and 47-60 px wide, measured) and 200 tall (the content spans rows 14-183); the right 10 px
## and the bottom 56 px are padding to the next power of two.
const EXPLOSION_SHEET_FILE: String = "explosion.png"
const EXPLOSION_FRAME: Vector2i = Vector2i(78, 200)
## ASSUMPTION: the RSC frame rate lives in library.swf's ShaftSFXModel, which is not on disk as source; 24 fps makes
## the 13 frames last 541.67 ms, the 566.67 ms (17 frames at 30 fps) the sprite had before.
const EXPLOSION_FPS: float = 24.0
## ASSUMPTION: the sprite keeps the height it had (6.25 m for a 200 px frame, ShaftSFXModel.as:230 `2.5 × 250 cm`) and
## the frame's own shape, 78 : 200, so a burst is a tall oval as drawn, not the old 7.50 × 6.25 m rectangle.
const EXPLOSION_SPRITE_SIZE_M: Vector2 = Vector2(2.44, 6.25)
## `EXPLOSION_OFFSET_TO_CAMERA = 110` centimetres (ShaftSFXModel.as:40): the sprite is pushed this far
## toward the camera every frame (`StaticObject3DPositionProvider.init(point, 110)`, :228).
const EXPLOSION_OFFSET_TO_CAMERA_M: float = 1.10
## `resourceSound.json:185-186`: `shaft_shot` → `turret/shaft/shot.wav`; `:197-198`:
## `shaft_explosion_sound` → the SAME file. The three shaft `.wav` files hold MP3 data
## (`FF FB 90 C4`, read off disk); [WeaponAssets] sniffs the bytes.
const SHOT_SOUND_FILE: String = "shot.wav"
## `resourceSound.json:189-190`: `shaft_zoomModeSound` → `turret/shaft/zoomMode.wav`.
const ZOOM_MODE_SOUND_FILE: String = "zoomMode.wav"
## `resourceSound.json:193-194`: `shaft_targetingSound` → `turret/shaft/targetingSound.wav`.
const TARGETING_SOUND_FILE: String = "targetingSound.wav"
## `trailTexture` 500334, 64 × 512 — the same size as `shaft_trail.png`, so [HitTrail]'s strip maths is unchanged.
const TRAIL_TEXTURE_FILE: String = "trail.png"
## `muzzleFlashTexture` 75337, the flash's own sheet — see [constant MuzzleSprite.FRAME].
const MUZZLE_SHEET_FILE: String = "muzzle.png"
## `hitMarkTexture` 870536, 35 × 35 px — the crater, the size of `ShaftModel_decal.png`; it is drawn at radius 50 cm
## (`addDecal(point, muzzlePosition, 50, decalMaterial)`, ShaftModel.as:377, :395, :528, :544), the same 0.50 m as
## [constant BeamWeapon.DECAL_RADIUS_M].
const DECAL_FILE: String = "hit_mark.png"
## `reticleImageId` per modification (339826 / 213432 / 575434 / 213443), 484 × 484 px like the TankiVerse
## `Indicator_aim_m<N>.png` they replace; centred on the stage (ShaftModel.as:719-723).
const RETICLE_FILE: String = "reticle_m%d.png"
## The sniper camera's node name, for the check and a scene dump.
const AIM_CAMERA_NAME: StringName = &"ShaftAimCamera"
## The reticle layer's node name.
const RETICLE_NAME: StringName = &"ShaftReticle"
## The scope mask layer's node name.
const SCOPE_MASK_NAME: StringName = &"ShaftScopeMask"
## The mask's [member CanvasLayer.layer]: −1 draws over the 3-D picture and UNDER layer 0, where the
## battle HUD lives — the black surround must not swallow the health bar and the minimap.
const SCOPE_MASK_LAYER: int = -1
## The mask's shader, next to this file.
const SCOPE_MASK_SHADER: Shader = preload("res://scenes/battle/weapons/shaft_scope_mask.gdshader")
## The reticle texture's edge, pixels — `Indicator_aim_m<N>.png` is 484 × 484 on every modification
## (checked by tools/weapon_checks/beam_checks.gd); used when the texture is not on disk.
const RETICLE_SIZE_PX: float = 484.0
## How soft the mask's edge is, pixels: enough to lose the stair-step, small enough to sit behind the
## ring's own stroke.
const SCOPE_MASK_FEATHER_PX: float = 2.0

# --- The row, read once ([method _read_stats]) --------------------------------------------------------------

## The pool's full scale — `ShaftCC.kazobilu` (`max_energy`).
var _max_energy: float = 0.0
## `ShaftCC.chargeRate` / `tikinapys`, per second (`Hora.as:644,649`).
var _charge_rate: float = 0.0
var _discharge_rate: float = 0.0
## `fastShotEnergy` and `minAimedShotEnergy` (`Hora.as:571,497`).
var _fast_shot_energy: float = 0.0
var _min_aimed_shot_energy: float = 0.0
## `aimingImpact`, coefficient points (`Fofewago.as:185`).
var _aiming_impact: float = 0.0
## The elevation limits, radians: `Qudylin.noc` = `auto_aiming_up` and `qaq` = −`auto_aiming_down` (`Hora.as:181`;
## `O/gur/Qudylin.as:39-46,83-97`).
var _elevation_max: float = 0.0
var _elevation_min: float = 0.0
## `Qudylin.vahotir` (the elevation speed cap, `vertical_targeting_speed`) and `zynis` (the elevation acceleration,
## `horizontal_targeting_speed`) — `Qudylin.as:39-46`.
var _elevation_speed_max: float = 0.0
var _elevation_acceleration: float = 0.0
## `horizontal_targeting_speed` as the turret-speed factor (`Pys.as:108`, `Mafew.as:109`) and `targetingAcceleration`.
var _horizontal_targeting_speed: float = 0.0
var _targeting_acceleration: float = 0.0
## `targetingTransitionTime` and `afterShotPause`, ms.
var _transition_ms: float = 0.0
var _after_shot_pause_ms: int = 0
## `rotationCoeffKmin` / `T1` / `T2` (`Mafew.as:185-199`).
var _rotation_k_min: float = 1.0
var _rotation_t1: float = 0.0
var _rotation_t2: float = 1.0
## `targetFOV` of the TankiVerse port in degrees — the scope's full zoom (owner's 15°); the fallback FOV of a mode
## opened with no camera.
var _aim_fov_deg: float = 0.0
## `aimMaxDamage`, HP — the report's aimed-damage ceiling (O-W4).
var _aim_max_damage: float = 0.0

# --- The RSC state machine and pool (WP/shaft/Hora.as) ------------------------------------------------------

## The current RSC state — `Hora.currentState` (`:127`).
var _state: ShaftState = ShaftState.IDLE
## `IdleState.piru` (`O/gitepy/IdleState.as:12`): a press is waiting for `nextShotTime`.
var _idle_wants_ready: bool = false
## `Cawejew.cemalihi` (`O/gitepy/Cawejew.as:13,24`): when READY may switch to ACTIVATION.
var _ready_until_ms: int = 0
## `Pypoqa.niba` (`O/gitepy/Pypoqa.as:6`): the energy when ACTIVATION began (`Pys.as:109`).
var _niba: float = 0.0
## `Mafew.nerol` (`:65,159-161`): the aimed shot has gone in this AIMING.
var _aim_fired: bool = false
## `Mafew.exitTime` (`:63,100,123-129,164`): when the mode ends after the aimed shot; −1 before it.
var _aim_exit_ms: int = -1
## `Mafew.fug` (`:67,102,140-144`): the zoom loop's fade at an empty pool has not been asked for yet.
var _charging_effect_active: bool = false
## The AIMING speed factor `k` (`Mafew.manojymy`, `:148-149`) — scales the turret's and the elevation's caps.
var _speed_factor: float = 1.0
## The turret limits this weapon holds on the tank while scoped ([method PlayerTank.set_turret_limits]): the target the
## smoother walks to, its current value and the acceleration, rad/s and rad/s²; [member _turret_cap_target] < 0 when
## the turret is the tank's own.
var _turret_cap_target: float = -1.0
var _turret_cap: float = -1.0
var _turret_acceleration: float = 0.0
## `energyMode` / `rikoveg` / `tud` / `gez` (`Hora.as:131-137`) — the additive, the slope per second and the base time.
## The base is an `int`, as `gez` is (`EncryptedInt`, `:131`): a full pool set by a reset is `now − max/rate × 1000`
## truncated toward zero, a fraction of a millisecond EARLIER than the exact one, so the clamped energy reads exactly
## `max_energy` at once and READY's `== max` gate (`Cawejew.as:33`) holds on the very next frame.
var _energy_mode: EnergyMode = EnergyMode.RECHARGE
var _energy_additive: float = 0.0
var _energy_speed: float = 0.0
var _energy_base_ms: int = 0
## Which shot [method _fire_shot] is resolving.
var _shot_kind: ShotKind = ShotKind.QUICK

# --- The sniper picture (presentation) ------------------------------------------------------------------------

## The sniper picture's state.
var _aim_state: AimState = AimState.IDLE
## What is left of ACTIVATION, ms — `Pys.hiwu` (`:42,110,156-163`); also the camera blend's clock.
var _zoom_in_left_ms: float = 0.0
## The FOV at entry, degrees (`fovInterpolator`'s start, :111): the ordinary follow-camera FOV, the
## one the magnification is measured from.
var _fov_from_deg: float = 0.0
## The ordinary FOV the current zoom level is measured from — the entry FOV on the way in, the FOV
## for the viewport as it is at the exit on the way out (`deactivationTask.targetFov`, :134).
var _zoom_base_fov_deg: float = 0.0
## How far into the zoom the picture is, 0 (the ordinary view) to 1 (the FOV [method scope_fov] gives), the camera's FOV
## being the lerp between the two. Also the reticle's opacity during entry.
var _zoom_level: float = 0.0
## [member _zoom_level] at the moment the mode was left, until the return FOV has arrived.
var _zoom_out_from_level: float = 0.0
## The scope's elevation, its speed and its input direction — `Qudylin.huluwyqyc`, `qari`, `cyqyt`
## (`O/gur/Qudylin.as:21,29,35`).
var _elevation: float = 0.0
var _elevation_speed: float = 0.0
var _elevation_direction: int = 0
## `initialCameraPosition` / `initialCameraOrientation` as one turret-local transform
## (`calculateCameraInitialValues`, TargetingController.as:203-213).
var _camera_start_local: Transform3D = Transform3D.IDENTITY
## The pose the sniper camera has this frame, world space — also the origin and direction the aimed shot is traced
## from (RSC `Qudylin.qokyg` / `jobojykyl`, the camera's position and look, `O/gur/Qudylin.as:62-76`).
var _aim_camera_pose: Transform3D = Transform3D.IDENTITY
## The camera this weapon owns while the mode is up (local tank only), or null.
var _aim_camera: Camera3D = null
## The camera that was current when the mode was entered — the tank's — handed back at the end.
var _tank_camera: Camera3D = null
## The reticle layer while the mode is up, or null.
var _reticle: CanvasLayer = null
## The black surround's layer and its material, while the mode is up, or null.
var _scope_mask: CanvasLayer = null
var _scope_material: ShaderMaterial = null
## The tank's own meshes the hull fade drives (`skin.hullMesh` and `skin.turretMesh`, TankSkin.as:344-345).
var _faded_meshes: Array[GeometryInstance3D] = []
## Local copies and visibility snapshots: Mobile needs material alpha, not instance transparency.
var _scope_mesh_state: Dictionary = {}
## `skin.hullMesh.alpha` (TargetingController.as:110): 1 outside the mode.
var _hull_alpha: float = 1.0
## `alphaInterpolator`'s start (:110): the alpha at entry.
var _alpha_from: float = 1.0
## True from a replayed `battle.aim.changed(true)` until `(false)` — the copy of this weapon on ANOTHER
## player's tank, which never runs the state machine above (that is the local player's camera, reticle,
## chassis lock and 2-D targeting loop) and shows only what a bystander sees (see [method replay_aim]).
var _replay_aiming: bool = false
## The clock of the last replayed step (the zoom loop's follow measures its frame from it).
var _replay_step_ms: int = -1
## `manualModeEffect` (ShaftSFXUserData.as:14): the zoom loop, or null.
var _zoom_voice: WeaponAudio.Voice = null
## The loop's `actualVolume` and its `volumeFadeSpeed` per millisecond (MobileSound3DEffect.as:40, :98-104).
var _zoom_volume: float = 0.0
var _zoom_fade_per_ms: float = 0.0
## `turretSoundChannel` (ShaftSFXUserData.as:15): the 2-D targeting loop, or null.
var _targeting_player: AudioStreamPlayer = null
## A dev tool's stand-in for the elevation keys (`Mafew.as:121-122,136` reads the turret control's up / down bits).
var _aim_input_override_active: bool = false
var _aim_input_override: int = 0
## Mouse aiming (docs/CONTROLS_SPEC.md §3): the aiming type is MOUSE while the tank reports
## [method PlayerTank.is_mouse_aiming]. [member _target_elevation] is the scope's mouse pitch — RSC `Wonesegy.rotationX`
## (`O/gur/Wonesegy.as:137-138`) — and [member _target_direction] the turret direction it asks for (`:139-147`;
## `O/poluto/Fowu.as:69-71`); [member _elevation] follows the pitch (`Fowu.cubef`, `:72-77`).
var _mouse_aiming: bool = false
var _target_elevation: float = 0.0
var _target_direction: float = 0.0

## The explosion sheet, 17 × 200 × 200 at 30 fps.
var _explosion_sheet: WeaponAssets.Sheet = null
## The muzzle flash sheet, 1 × 60 × 53 at 4 fps.
var _muzzle_sheet: WeaponAssets.Sheet = null
## `shaft_trail.png`, the gradient strip both trails are drawn with.
var _trail_texture: Texture2D = null
## `shaft_zoomModeSound`.
var _zoom_sound: AudioStream = null
## `shaft_targetingSound`.
var _targeting_sound: AudioStream = null
## The 484 × 484 reticle for this modification.
var _reticle_texture: Texture2D = null


# --- Setup, the trigger and the frame ------------------------------------------------------------


## Reads the row and resolves this modification's art. [BeamWeapon]'s own setup is not run: it would ask for the
## railgun's charge parts and strips, which shaft has none of.
func _on_setup() -> void:
	_read_stats()
	_explosion_sheet = ShotEffects.sheet("shaft", shot_effect_id, "explosion")
	_muzzle_sheet = ShotEffects.sheet("shaft", shot_effect_id, "muzzle")
	_trail_texture = ShotEffects.texture("shaft", shot_effect_id, "trail")
	_decal_texture = rsc_texture(DECAL_FILE)
	_shot_sound = WeaponAssets.sound(_sound_path("shot"))
	_zoom_sound = WeaponAssets.sound(_sound_path("zoomMode"))
	_targeting_sound = WeaponAssets.sound(_sound_path("targetingSound"))
	_reticle_texture = rsc_texture(RETICLE_FILE % stats.art_modification)
	# [method _process] has work only during ZOOM_OUT; it switches itself on and off.
	set_process(false)


## One of this weapon's RSC pictures ([constant RSC_ART_DIR]) by file name, or null when the project does not have it.
## Public for tools/weapon_checks/beam_checks.gd.
static func rsc_texture(file_name: String) -> Texture2D:
	return load(RSC_ART_DIR + file_name) as Texture2D


## The trigger went down — RSC `Hora.suvu` → `currentState.rawa(TRIGGER_PULL)` (`WP/shaft/Hora.as:310-316`). Only IDLE
## answers it (`O/gitepy/IdleState.as:38-57`): the press is remembered, and READY is entered at once when
## `now ≥ nextShotTime` ([method _try_ready]). A copy on another player's tank only keeps the flag.
func activate(now_ms: int) -> void:
	super.activate(now_ms)
	if not is_local or not _is_alive():
		return
	if _state == ShaftState.IDLE and not _idle_wants_ready:
		_idle_wants_ready = true
		_try_ready(now_ms)


## The trigger came up — RSC `Hora.dygajocyc` → `currentState.rawa(TRIGGER_RELEASE)` (`WP/shaft/Hora.as:318-324`),
## answered at once (the RSC trigger controller dispatches the edge, `WP/shared/Lerih.as:139-147`):
##   IDLE        forgets the press (`O/gitepy/IdleState.as:45-46,59-62`);
##   READY       → IDLE through `Fyw`: the quick shot from the energy now (`O/gitepy/Cawejew.as:43-50`;
##               `O/fonu/Fyw.as:17-20`);
##   ACTIVATION  → IDLE: `Pys.exit` (`O/gitepy/Pys.as:138-145`), then `Fepiwe` — the scope left (`legify`), the quick
##               shot charged against the energy the activation began with, so the drain is refunded, and the manual
##               targeting reported stopped (`O/fonu/Fepiwe.as:17-22`; `Pys.as:195-202` passes `niba`);
##   AIMING      the aimed shot, once; the pool recharges and the mode ends `afterShotPause` later (`Mafew.as:154-167`).
## [param notify] is the wire's business: the release is the fire command either way, which is what
## [method Weapon.try_fire] relies on. A dead tank's release fires nothing.
func deactivate(now_ms: int, notify: bool = true) -> void:
	super.deactivate(now_ms, notify)
	if not is_local:
		return
	if not _is_alive():
		if _state != ShaftState.IDLE:
			_abort_aim()
		_idle_wants_ready = false
		return
	match _state:
		ShaftState.IDLE:
			_idle_wants_ready = false
		ShaftState.READY:
			_quick_shot(now_ms, -1.0)
			_enter_idle(now_ms)
		ShaftState.ACTIVATION:
			_exit_activation()
			_exit_aim(now_ms)
			_quick_shot(now_ms, _niba)
			_enter_idle(now_ms)
		ShaftState.AIMING:
			if not _aim_fired:
				_aim_fired = true
				_aimed_shot(now_ms)
				_set_energy_mode(EnergyMode.RECHARGE, now_ms)
				_aim_exit_ms = now_ms + _after_shot_pause_ms


## Opening a top-bar dialog (BattleScreen._set_dialog_open), or any other loss of the controls, with the trigger
## down must NOT let go: for shaft the release is the fire command, so letting go behind a dialog would discharge the
## shot the player never took. The press and the mode are dropped instead, with no shot (RSC `disable` → STOP,
## `WP/shaft/Hora.as:274-281`).
func on_controls_lost(now_ms: int) -> void:
	super.deactivate(now_ms, false)
	_idle_wants_ready = false
	_abort_aim()


## One tick driven by the tank's own fire action: press, update, release, update — a tap's quick shot goes on the
## release (READY → `Fyw`), so it is reported by this same call. A press on a held trigger changes nothing, as in
## the base.
func try_fire(now_ms: int) -> bool:
	var before: int = _shots
	var was_pressed: bool = _trigger_pressed
	activate(now_ms)
	tick(now_ms, 0)
	if not was_pressed:
		deactivate(now_ms, false)
		tick(now_ms, 0)
	return _shots > before


## One frame: the RSC state's update (`Hora.fivuli` → `currentState.update`, `WP/shaft/Hora.as:326-332`), then the
## sniper picture and the turret's cap smoother. Returns `E / max_energy`, the HUD bar (`getStatus`,
## `:305-308`).
func tick(now_ms: int, delta_ms: int) -> float:
	if not is_local:
		# A replayed shaft has no trigger, no pool and no camera of its own to run; the only thing that moves
		# between two replayed events is the zoom loop's follow.
		_step_replay_aim(now_ms)
		return _indicator(now_ms)
	if _is_alive():
		_step_state(now_ms, delta_ms)
	elif _state != ShaftState.IDLE or _aim_state != AimState.IDLE:
		# A tank that died mid-aim: RSC disables the weapon, which STOPs the state (`Hora.as:274-281`).
		_abort_aim()
	if _aim_state != AimState.IDLE:
		_update_aim(now_ms, delta_ms)
	_step_turret_cap(delta_ms)
	return _indicator(now_ms)


## The HUD value without advancing anything: `nase(now) / max_energy` (`WP/shaft/Hora.as:305-308`).
func get_indicator(now_ms: int) -> float:
	return _indicator(now_ms)


## True when a press right now fires a quick shot: IDLE, past `nextShotTime` (`O/gitepy/IdleState.as:64-71`;
## `Hora.fibanewe`, `WP/shaft/Hora.as:603-606`) and with `fastShotEnergy` in the pool (`Hora.as:571`).
func is_ready(now_ms: int) -> bool:
	return _state == ShaftState.IDLE and reload_left_ms(now_ms) <= 0 and energy_at(now_ms) >= _fast_shot_energy


## RSC `Hora.reset` (`WP/shaft/Hora.as:283-298`): the current state exited, IDLE entered, the pool FULL and recharging
## (`:297`); and the sniper picture torn down at once, so a fresh spawn never opens on the scope. Called by
## [method Weapon.setup] before [method _on_setup], hence the row read here as well.
func reset() -> void:
	super.reset()
	if stats != null:
		_read_stats()
	_abort_aim()
	_drop_replay_aim()
	_state = ShaftState.IDLE
	_idle_wants_ready = false
	_apply_energy_mode(EnergyMode.RECHARGE, _max_energy, Time.get_ticks_msec())


## Death, a turret swap or leaving the battle: the mode is torn down without a shot, the camera handed back, the
## turret its own again, the pool recharging from where it is (RSC `disable` → STOP, `WP/shaft/Hora.as:274-281`).
func stop_effects() -> void:
	super.stop_effects()
	_abort_aim()
	_drop_replay_aim()


## The zoom loop lives under the field, not under this node, and has no life limit (it is a loop): a
## weapon freed with its tank — a REMOTE tank whose player left while it was aiming — must take it
## along, or it would sound for the rest of the battle. The same rule [HealWeapon] and [SpinupWeapon]
## follow for their loops. The turret is handed back too.
func _exit_tree() -> void:
	super()
	_stop_zoom_voice()
	_clear_turret_limits()


# --- The RSC state machine (WP/shaft/Hora.as:619-630; O/gitepy/*) -----------------------------------------------


## One update of the current state — `currentState.update(now, dt)` (`WP/shaft/Hora.as:330`).
func _step_state(now_ms: int, delta_ms: int) -> void:
	match _state:
		ShaftState.IDLE:
			# `IdleState.update` (`O/gitepy/IdleState.as:26-32`): a remembered press goes to READY once the reload
			# is over.
			if _idle_wants_ready:
				_try_ready(now_ms)
		ShaftState.READY:
			# `Cawejew.update` (`O/gitepy/Cawejew.as:27-37`): the barrel in the map STOPs; past the hold, with the
			# pool exactly full, SWITCH to ACTIVATION.
			if _barrel_in_wall():
				_enter_idle(now_ms)
			elif now_ms >= _ready_until_ms and _is_full(now_ms):
				_enter_activation(now_ms)
		ShaftState.ACTIVATION:
			# `Pys.update` (`O/gitepy/Pys.as:152-175`): the transition counts down, then SWITCH to AIMING. The camera
			# blend that rides on the countdown is the picture's ([method _step_zoom_in]).
			if _zoom_in_left_ms <= 0.0:
				_exit_activation()
				_enter_aiming(now_ms)
			else:
				_zoom_in_left_ms -= float(delta_ms)
		ShaftState.AIMING:
			# `Mafew.update` (`O/gitepy/Mafew.as:114-152`): after the shot only the exit time is watched; before it
			# the barrel in the map STOPs (`Tolizel`, the manual targeting reported stopped) and otherwise the frame
			# of aiming runs.
			if _aim_exit_ms > 0:
				if now_ms >= _aim_exit_ms:
					_exit_aiming(now_ms)
					_enter_idle(now_ms)
			elif _barrel_in_wall():
				_exit_aiming(now_ms)
				_enter_idle(now_ms)
			else:
				_step_aiming(now_ms, delta_ms)


## `IdleState.lacoqik` (`O/gitepy/IdleState.as:64-71`): READY when `now ≥ nextShotTime` (`Hora.fibanewe`,
## `WP/shaft/Hora.as:603-606`) — `Cawejew.enter` then starts its hold (`O/gitepy/Cawejew.as:22-25`).
func _try_ready(now_ms: int) -> void:
	if reload_left_ms(now_ms) > 0:
		return
	_idle_wants_ready = false
	_state = ShaftState.READY
	_ready_until_ms = now_ms + READY_HOLD_MS


## `IdleState.enter` (`O/gitepy/IdleState.as:20-24`): a trigger still held is a press waiting for `nextShotTime`, and
## the pool recharges from where it is (`Hora.cunaro`, `WP/shaft/Hora.as:339-349`).
func _enter_idle(now_ms: int) -> void:
	_state = ShaftState.IDLE
	_idle_wants_ready = _trigger_pressed
	_set_energy_mode(EnergyMode.RECHARGE, now_ms)


## READY → ACTIVATION — `Pys.enter` (`O/gitepy/Pys.as:102-124`): the hull stopped and locked (`:104-105`); the
## turret's acceleration `targetingAcceleration` (`:107`) and its cap walking to `horizontal_targeting_speed ×
## turretTurnAcceleration` (`:108`, the row's turret acceleration; spec SH12); `niba` = the energy now (`:109`);
## `targetingTransitionTime` to run (`:110`); the pool draining (`:120`). The camera blend, the hull fade, the reticle,
## the mask and the zoom loop are the picture's ([method _enter_aim]).
func _enter_activation(now_ms: int) -> void:
	_state = ShaftState.ACTIVATION
	_niba = energy_at(now_ms)
	_zoom_in_left_ms = _transition_ms
	_set_turret_limits(_horizontal_targeting_speed * stats.turn_acceleration, _targeting_acceleration, false)
	_enter_aim(now_ms)
	_set_energy_mode(EnergyMode.DRAIN, now_ms)


## `Pys.exit` (`O/gitepy/Pys.as:138-145`): the turret's own max speed back at once and its own acceleration. RSC also
## frees the controls here (`Pys.as:140`); the next state locks them again in the same frame, and a release here goes
## through [method _exit_aim] (`legify`).
func _exit_activation() -> void:
	_clear_turret_limits()


## ACTIVATION → AIMING — `Mafew.enter` (`O/gitepy/Mafew.as:91-105`): the turret's acceleration `targetingAcceleration`
## (`:94`), `kuseky(1)` (`:95`, `:107-112`), the pool draining (`:96`), `govuz` — the hull stopped and locked, the scope
## at the barrel origin, level and still (`WP/shaft/Hora.as:392-417`) — and no shot yet (`:100-102`).
func _enter_aiming(now_ms: int) -> void:
	_state = ShaftState.AIMING
	_aim_fired = false
	_aim_exit_ms = -1
	_charging_effect_active = true
	_elevation = 0.0
	_elevation_speed = 0.0
	_elevation_direction = 0
	_apply_speed_factor(1.0)
	_set_energy_mode(EnergyMode.DRAIN, now_ms)
	if is_local and _tank != null and is_instance_valid(_tank):
		_tank.set_chassis_locked(true)
	# The picture: the zoom has arrived and follows the pool's FOV for as long as the mode is up.
	_aim_state = AimState.AIMING
	_apply_zoom_level(1.0)


## AIMING → IDLE — `Mafew.exit` (`O/gitepy/Mafew.as:169-178`): the targeting loop off (`:171`), the zoom loop stopped
## (`effects.hyhu`, `:172`), the turret's own speed and acceleration back at once (`:173-174`), the scope left
## (`legify`, `:175`; [method _exit_aim]).
func _exit_aiming(now_ms: int) -> void:
	_set_targeting_sound(false)
	_stop_zoom_voice()
	_clear_turret_limits()
	_exit_aim(now_ms)


## One AIMING frame before the shot — `Mafew.update` (`O/gitepy/Mafew.as:134-151`): the elevation keys and the
## targeting loop (`:136-138`; with the mouse, RSC's MOUSE scope, [method _update_mouse_aim]); the zoom loop fades once
## when the pool runs dry (`:139-144`); the speed factor `k` of the share drained since ACTIVATION began goes on the
## turret's and the elevation's caps (`:145-149`, `kuseky` `:107-112`).
func _step_aiming(now_ms: int, delta_ms: int) -> void:
	if _update_mouse_aim(delta_ms):
		_set_targeting_sound((_elevation != _target_elevation and not _is_max_elevation()) or _turret_turning())
	else:
		var direction: int = _read_elevation_input()
		_set_elevation_direction(direction)
		_set_targeting_sound((direction != 0 and not _is_max_elevation()) or _turret_turning())
	if energy_at(now_ms) <= 0.0 and _charging_effect_active:
		_charging_effect_active = false
		_fade_zoom_voice()
	_apply_speed_factor(_rotation_factor(aim_share_at(now_ms)))


## `Mafew.kuseky(k)` (`O/gitepy/Mafew.as:107-112`): the turret's cap walks to `k × horizontal_targeting_speed ×
## targetingAcceleration` (the turret's acceleration, just set to `targetingAcceleration`) — owner decision O-W5, the RSC
## product as written — and the elevation's cap and the mouse pitch speed take `k` (`Qudylin.pewyre`, `Fowu.sew`).
func _apply_speed_factor(k: float) -> void:
	_speed_factor = k
	_set_turret_limits(k * _horizontal_targeting_speed * _targeting_acceleration, _targeting_acceleration, false)


## `Mafew.manojymy(share)` (`O/gitepy/Mafew.as:185-199`): 1 below `rotationCoeffT1`, linear to `rotationCoeffKmin` at
## `rotationCoeffT2`, then `rotationCoeffKmin` — always 1 with the data's `Kmin = 1` (`SD:50-52`).
func _rotation_factor(share: float) -> float:
	if share < _rotation_t1:
		return 1.0
	if share < _rotation_t2:
		return 1.0 - (1.0 - _rotation_k_min) * (share - _rotation_t1) / (_rotation_t2 - _rotation_t1)
	return _rotation_k_min


## The turret limits this weapon holds while scoped: [param cap] rad/s and [param acceleration] rad/s² — RSC
## `Rib.setMaxTurnSpeed(cap, immediate)` and `setTurnAcceleration` (`O/garud/Rib.as:382-403`). A cap set without
## [param immediate] is walked to by [method _step_turret_cap]. Local tank only.
func _set_turret_limits(cap: float, acceleration: float, immediate: bool) -> void:
	if not is_local or _tank == null or not is_instance_valid(_tank):
		return
	if _turret_cap_target < 0.0:
		# The smoother starts from the turret's own max speed, which the exits restore with `immediate = true`.
		_turret_cap = stats.turn_speed
	_turret_cap_target = maxf(cap, 0.0)
	if immediate:
		_turret_cap = _turret_cap_target
	_turret_acceleration = maxf(acceleration, 0.0)
	_tank.set_turret_limits(_turret_cap, _turret_acceleration)


## The turret is the tank's own again: `setMaxTurnSpeed(turretRotationSpeed, true)` and the saved acceleration
## (`O/gitepy/Pys.as:141-142`; `O/gitepy/Mafew.as:173-174`).
func _clear_turret_limits() -> void:
	var held: bool = _turret_cap_target >= 0.0
	_turret_cap_target = -1.0
	_turret_cap = -1.0
	if held and _tank != null and is_instance_valid(_tank):
		_tank.clear_turret_limits()


## The turret cap's smoother — `Rib`'s `Dobyt(0.3, 10, 0, 0)`, stepped with the turret (`O/garud/Rib.as:50,211`;
## `AS/alternativa/tanks/battle/objects/tank/Dobyt.as:29-48`): +0.3 rad/s per second up, −10 down.
func _step_turret_cap(delta_ms: int) -> void:
	if _turret_cap_target < 0.0 or _tank == null or not is_instance_valid(_tank):
		return
	var dt: float = float(maxi(delta_ms, 0)) / 1000.0
	if _turret_cap < _turret_cap_target:
		_turret_cap = minf(_turret_cap + TURRET_CAP_RISE_PER_S * dt, _turret_cap_target)
	elif _turret_cap > _turret_cap_target:
		_turret_cap = maxf(_turret_cap - TURRET_CAP_FALL_PER_S * dt, _turret_cap_target)
	_tank.set_turret_limits(_turret_cap, _turret_acceleration)


## The tank this weapon hangs off is alive.
func _is_alive() -> bool:
	return _tank != null and is_instance_valid(_tank) and _tank.get_health() > 0.0


# --- Another player's shaft (docs/WEAPONS_SPEC.md §2.13) ---------------------------------------------


## `battle.aim.changed`: the tank this weapon hangs off entered ([param aiming] true) or left the zoom
## mode. Nothing of the LOCAL mode runs — no second camera, no reticle, no black surround, no chassis
## lock, no 2-D targeting loop, no state machine, no hull fade — because all of those are the local
## player's alone (ShaftModel.as:261-264: `TargetingController` is the local user's, and the fade is
## `TargetingController`'s, client-to-original ShaftWeapon.as:232-243, client-main
## TargetingController.as:110, :176-177). What a bystander sees and hears is what the original's
## `RemoteShaftWeapon.startManualTargeting` makes (client-to-original RemoteShaftWeapon.as:100-108):
##   * the zoom loop on the turret — `createManualModeEffects(turret3D)`, the same call
##     [method _start_zoom_voice] ports for the shooter;
##   * the turret slowed to the targeting speed (`TurnSpeedModificationTask`), which reaches this tank
##     already done, in the yaw the owner's pose stream carries.
## The tank itself stays fully drawn, turret motor and all: a scoped sniper is exactly as visible to
## everybody else as it is in the original. (An earlier cut faded the remote hull and muted its turret
## motor on the word of a one-line summary in Arena.Contracts Payloads.cs; the reference has neither.)
## The loop stops at the shot ([method replay_shot], `RemoteShaftWeapon`'s `fire` →
## `stopManualTargeting`, ShaftModel.as:165-175) and at the edge to false.
func replay_aim(aiming: bool) -> void:
	if is_local or aiming == _replay_aiming:
		return
	_replay_aiming = aiming
	if aiming:
		_start_zoom_voice()
		return
	_stop_zoom_voice()


## True from a replayed aim edge to true until the edge to false (or a death or respawn drops it).
func is_replay_aiming() -> bool:
	return _replay_aiming


## One shot of the tank this weapon hangs off. A quick shot is the default's: the muzzle, the gun axis
## and the fan all come from this tank's own pose. An AIMED shot cannot be — it is traced from the
## shooter's CAMERA, which is nowhere on this tank — so it is the one shot that reads the wire: the
## `origin` of `battle.shot.fired` is the camera's position and `direction` its look axis
## (shaft_weapon.gd `_fire_shot`, `origin = _aim_camera_pose.origin`), which is exactly what
## [method _fire_shot] wants back in [member _aim_camera_pose]. Which of the two it is comes from the
## replayed aim flag: the aim edge is sent when the mode is entered and the shot while it is still up
## (the edge to false follows the shot's 500 ms POST_SHOT), and the wire keeps them in order.
func replay_shot(now_ms: int, origin: Vector3, direction: Vector3, _muzzle_index: int) -> void:
	if is_local:
		return
	_shots += 1
	if _replay_aiming and direction.length_squared() > 0.0:
		_shot_kind = ShotKind.AIMED
		var look: Vector3 = direction.normalized()
		# Any up that is not the look axis will do: `_fire_shot` reads only −Z of the pose.
		var up: Vector3 = Vector3.UP if absf(look.dot(Vector3.UP)) < 0.999 else Vector3.FORWARD
		_aim_camera_pose = Transform3D(Basis.looking_at(look, up), origin)
	else:
		_shot_kind = ShotKind.QUICK
	_fire_shot(now_ms)
	if _shot_kind == ShotKind.AIMED:
		# `RemoteShaftWeapon`'s `fire` stops the manual-targeting loop before it shows the shot.
		_stop_zoom_voice()


## The replayed aim between two events: the zoom loop follows the turret (`MobileSound3DEffect`'s
## per-frame follow, the same one [method _follow_zoom_voice] runs for the shooter). Called every
## rendered frame from [method tick] of a non-local weapon. The step is measured from the clock and not
## taken from the frame's rounded `delta_ms`: a frame shorter than half a millisecond rounds to 0 there.
func _step_replay_aim(now_ms: int) -> void:
	var delta_ms: int = 0 if _replay_step_ms < 0 else maxi(now_ms - _replay_step_ms, 0)
	_replay_step_ms = now_ms
	if _replay_aiming:
		_follow_zoom_voice(delta_ms)


## A replayed aim dropped at once — a death, a respawn, a turret swap: the loop off. Does nothing for a
## weapon that was never replayed onto (on the shooter's own weapon, [method _abort_aim] has already
## restored the hull by the time this runs).
func _drop_replay_aim() -> void:
	if not _replay_aiming and _faded_meshes.is_empty():
		return
	_replay_aiming = false
	_stop_zoom_voice()
	_apply_hull_alpha(1.0)
	_faded_meshes.clear()


# --- For the HUD, the battle screen, the bots and the checks ------------------------------------------------


## The RSC state ([enum ShaftState]).
func shaft_state() -> ShaftState:
	return _state


## The sniper picture's state.
func aim_state() -> AimState:
	return _aim_state


## True while the sniper picture is up in any of its four states.
func is_aiming() -> bool:
	return _aim_state != AimState.IDLE


## The pool at [param now_ms], in energy units — RSC `Hora.nase` (`WP/shaft/Hora.as:375-379`).
func energy_at(now_ms: int) -> float:
	return clampf(_energy_additive + float(now_ms - _energy_base_ms) * _energy_speed / 1000.0, 0.0, _max_energy)


## `max_energy`, the pool's full scale.
func max_energy() -> float:
	return _max_energy


## `fastShotEnergy`: what a quick shot needs and spends (`WP/shaft/Hora.as:571-573`).
func fast_shot_energy() -> float:
	return _fast_shot_energy


## The pool's mode right now.
func energy_mode() -> EnergyMode:
	return _energy_mode


## Seconds from an empty pool to a full one — `max_energy / charge_rate`: 8.059 / 7.904 / 7.754 / 7.692 s (spec §2.9
## *Derived*). Not the shot cycle: a quick shot from full leaves `max − fastShotEnergy` and the reload gates the next.
func refill_seconds() -> float:
	if _charge_rate <= 0.0:
		return 0.0
	return _max_energy / _charge_rate


## Seconds from a full pool to an empty one while scoped — `max_energy / discharge_rate`: 3.931 / 3.486 / 3.131 / 3.000 s
## (spec §2.9 *Derived*).
func drain_seconds() -> float:
	if _discharge_rate <= 0.0:
		return 0.0
	return _max_energy / _discharge_rate


## The row's `num_rays_up` — kept for the tools: RSC's shaft aims with the sector system and never reads it (spec
## §1.2; `O/fatik/Bakybyb.as:51-53` is its only reader, ricochet's).
func quick_rays_up() -> int:
	return stats.aim_rays_up


## The scope's closed FOV in degrees — RSC's `minimum_fov`, 23°, a DIAGONAL angle ([method scope_fov] is the vertical one
## the camera takes).
func aim_fov_degrees() -> float:
	return _aim_fov_deg


## The magnification of the sniper picture right now: 1 outside the mode and while it starts, 3.4× (the open end of
## RSC's `initial_fov`) to 6.0× (`minimum_fov`) at 16:9 once the zoom has arrived.
func zoom_magnification() -> float:
	if _aim_camera == null or not is_instance_valid(_aim_camera): return 1.0
	return tan(deg_to_rad(_zoom_base_fov_deg) * 0.5) / tan(deg_to_rad(_aim_camera.fov) * 0.5)


## How far into the zoom the picture is, 0..1 (the log-scale level [method zoom_magnification] is
## the power of).
func zoom_level() -> float:
	return _zoom_level


## The vertical FOV in degrees that shows the picture [param magnification] times larger than
## [param base_fov_deg] does: `tan(fov / 2) = tan(base / 2) / magnification`.
static func fov_for_magnification(base_fov_deg: float, magnification: float) -> float:
	var half_tan: float = tan(deg_to_rad(base_fov_deg) * 0.5) / maxf(magnification, 0.0001)
	return rad_to_deg(2.0 * atan(half_tan))


## The scope's pitch right now, radians, positive up (`Qudylin.gimyba`).
func elevation() -> float:
	return _elevation


## The two pitch limits, radians: (−`auto_aiming_down`, `auto_aiming_up`) = (−0.2617994, 0.2094395) on every
## modification (`SD:24-25` and siblings; `WP/shaft/Hora.as:181`; `O/gur/Qudylin.as:83-97`).
func elevation_limits() -> Vector2:
	return Vector2(_elevation_min, _elevation_max)


## The AIMING speed factor `k` in force (`Mafew.manojymy`).
func speed_factor() -> float:
	return _speed_factor


## The turret cap this weapon holds on the tank right now, rad/s, or −1 when the turret is its own.
func turret_cap() -> float:
	return _turret_cap


## The turret cap the smoother is walking to, rad/s, or −1 when the turret is its own.
func turret_cap_target() -> float:
	return _turret_cap_target


## The sniper camera's pose this frame, world space — where the aimed shot is traced from.
func aim_camera_pose() -> Transform3D:
	return _aim_camera_pose


## The camera this weapon owns while the mode is up (the local tank only), or null.
func aim_camera() -> Camera3D:
	return _aim_camera


## The hull's alpha, 1 outside the mode.
func hull_alpha() -> float:
	return _hull_alpha


## The share of the pool the mode has drained at [param now_ms]: `(niba − E) / max_energy` (`O/gitepy/Mafew.as:145-146`;
## `WP/shaft/Hora.as:491`), 0..1.
func aim_share_at(now_ms: int) -> float:
	if _max_energy <= 0.0:
		return 0.0
	return clampf((_niba - energy_at(now_ms)) / _max_energy, 0.0, 1.0)


## The aimed shot's push at [param now_ms], coefficient points — `Hora.qesohilo(used)` (`WP/shaft/Hora.as:671-675`):
## `impactForce + (aimingImpact − impactForce) × used / max_energy`, `used = niba − E(now)` (`:491`). At a full drain
## 5.0396 / 6.2586 / 7.4776 / 8 points, 8315 / 10327 / 12338 / 13200 N·s (spec §2.9 *Derived*).
func aimed_impulse_at(now_ms: int) -> float:
	return stats.impact_coeff + (_aiming_impact - stats.impact_coeff) * aim_share_at(now_ms)


## The damage this client reports for an aimed shot rolled [param roll] with [param share] drained: the server's
## default (O-W4, ASSUMPTION A-3, spec §4.9) — `roll + (aimMaxDamage − roll) × share`, by analogy to the impulse lerp.
## The server rolls and scales the damage that counts on its own clock.
func aimed_damage(roll: float, share: float) -> float:
	return roll + (_aim_max_damage - roll) * clampf(share, 0.0, 1.0)


## Drives the elevation without the input map: +1 pitches up, −1 down, 0 holds — what a dev tool
## presses instead of the elevation keys.
func set_aim_input_override(direction: int) -> void:
	_aim_input_override_active = true
	_aim_input_override = clampi(direction, -1, 1)


## Hands the elevation back to the input map.
func clear_aim_input_override() -> void:
	_aim_input_override_active = false
	_aim_input_override = 0


## The zoom loop while the mode is up, or null.
func zoom_voice() -> AudioStreamPlayer3D:
	return _zoom_voice


## The 2-D targeting loop while it plays, or null.
func targeting_player() -> AudioStreamPlayer:
	return _targeting_player


# --- The two shots (WP/shaft/Hora.as:484-601) ---------------------------------------------------------------


## RSC `Hora.hawapule(E)` (`WP/shaft/Hora.as:562-601`): [param energy] is the pool the shot is charged against —
## negative for the energy now (`Fyw`, a release in READY), `niba` for a release in ACTIVATION (`Fepiwe`). A shot goes
## only when it holds `fastShotEnergy`, which it then spends (`:570-573`); the pool recharges from what is left either
## way (`:600`).
func _quick_shot(now_ms: int, energy: float) -> void:
	var pool: float = energy_at(now_ms) if energy < 0.0 else energy
	if pool >= _fast_shot_energy:
		pool -= _fast_shot_energy
		_shot_kind = ShotKind.QUICK
		_shots += 1
		_fire_shot(now_ms)
	_apply_energy_mode(EnergyMode.RECHARGE, pool, now_ms)


## RSC `Hora.gadotity(niba)` (`WP/shaft/Hora.as:484-498`): the aimed shot, then the pool recharges from
## `min(E, max − minAimedShotEnergy)` (`:497`) — 0 with the data's `minAimedShotEnergy = max_energy` (`SD:35,49`). The
## picture holds its scope through the `afterShotPause` (POST_SHOT); the zoom loop stops (`effects.hyhu`, `:487`).
func _aimed_shot(now_ms: int) -> void:
	_scope_release_fov = scope_fov(now_ms)
	_shot_kind = ShotKind.AIMED
	_shots += 1
	_fire_shot(now_ms)
	_apply_energy_mode(EnergyMode.RECHARGE, minf(energy_at(now_ms), _max_energy - _min_aimed_shot_energy), now_ms)
	_stop_zoom_voice()
	_aim_state = AimState.POST_SHOT


## One shot's resolution, in RSC's order; the energy is the caller's.
##   QUICK (`hawapule`, `WP/shaft/Hora.as:574-598`): unless the barrel is inside the map (`mofufuqo`, `:574`;
##         [method _barrel_in_wall]) — the sector targeting from the barrel origin (`:576-578`; [method _quick_fan]),
##         the recoil (`dimiled`, `:592`), the push `impactForce × W(t)` on the tank hit along the winning direction
##         (`:577,587-593`; W ≡ 1, correction C3), the hit effects (`:594`); then, whatever the barrel did, the muzzle
##         effects (`rijewury`, `:596`), `nextShotTime = now + reload` (`:597`) and `quick_shot_shaft` (`:598`).
##   AIMED (`gadotity`, `:484-498`): the line from the scope camera along the aim (`vojodupof`, `:489`, `:507-508`;
##         [method _aim_ray_direction], [method _aim_line]); then the direction is the camera's look (`jobojykyl`,
##         `:490`) — the recoil and the push `qesohilo(niba − E)` go along it (`:493-494`; [method aimed_impulse_at]), and
##         it is the shot's wire direction — `nextShotTime = now + reload` (`:495`), `fire_target` (`:496`). With the keys
##         the aim IS the camera's look; with the mouse it lags behind it ([method _update_mouse_aim]).
## The recoil is `impactForce` at the muzzle along −gun (`dimiled`, `:655-661`; [method recoil_coeff]).
func _fire_shot(now_ms: int) -> void:
	var index: int = _barrel_index()
	var muzzle: Vector3 = muzzle_transform(index).origin
	var gun: Vector3 = gun_direction()
	var origin: Vector3
	var direction: Vector3
	# The direction the hit trails are drawn along: the gun axis for the quick shot and the aimed ray's for the aimed one
	# (the line they mark), as the TankiVerse presentation drew them (ShaftModel.as:388, :538).
	var trail_direction: Vector3
	var line: PierceResult = null
	var impulse: float = stats.impact_coeff
	var damage: float = stats.roll_damage()
	var blocked: bool = false
	if _shot_kind == ShotKind.QUICK:
		origin = barrel_origin(index)
		direction = gun
		trail_direction = gun
		blocked = _barrel_in_wall()
		if not blocked:
			line = _quick_fan(origin, direction)
			if line != null:
				direction = line.direction
	else:
		origin = _aim_camera_pose.origin
		direction = -_aim_camera_pose.basis.z.normalized()
		var aim: Vector3 = _aim_ray_direction()
		trail_direction = aim
		line = _aim_line(origin, aim)
		var share: float = aim_share_at(now_ms)
		impulse = aimed_impulse_at(now_ms)
		damage = aimed_damage(damage, share)
	if not blocked:
		apply_kickback(index, false, recoil_coeff())
		if line != null and not line.points.is_empty():
			_apply_shaft_hit(line, origin, direction, trail_direction, muzzle, gun, impulse, damage)
	# The flash and the report (presentation).
	_play_muzzle_flash(index, muzzle)
	if _shot_sound != null:
		var parent: Node3D = _effect_parent()
		if parent != null:
			WeaponAudio.play_3d(parent, _shot_sound, muzzle, SHAFT_SHOT_SOUND_VOLUME, 0)
	stamp_reload(now_ms)
	shot_fired.emit(origin, direction, index)


## The one target of a shot and the map behind an empty line: a shaft line holds at most one tank — the quick shot's
## caster is single-hit (`Dapynoc`, `TG/Tirufyne.as:15`) and the aimed ray stops at the first tank (`Hora.as:524-531`).
## The tank takes the hit effects, its push of [param impulse] points at the hit point along [param direction]
## (`hywiquli` → `Tank.tyvedyz`, `WP/shaft/Hora.as:663-669`) and the [param damage] report; the map takes the hit
## effects and the crater (presentation).
func _apply_shaft_hit(line: PierceResult, origin: Vector3, direction: Vector3, trail_direction: Vector3,
		muzzle: Vector3, gun: Vector3, impulse: float, damage: float) -> void:
	if not line.targets.is_empty():
		var victim: PlayerTank = line.targets[0]
		var point: Vector3 = line.points[0]
		_play_hit_effects(point, muzzle, gun, trail_direction, true)
		apply_impulse_coeff(victim, point, direction, impulse)
		damage_dealt.emit(victim, damage, point)
		target_hit.emit(point, line.normals[0], victim, origin.distance_to(point))
		return
	if line.ended_on_map:
		var last: int = line.points.size() - 1
		_play_hit_effects(line.points[last], muzzle, gun, trail_direction, false)
		var parent: Node3D = _effect_parent()
		if parent != null and _decal_texture != null:
			WeaponDecal.drop(parent, line.points[last], line.normals[last], DECAL_RADIUS_M, _decal_texture, true)
		target_hit.emit(line.points[last], line.normals[last], null, origin.distance_to(line.points[last]))


## The quick shot's targeting — RSC `Tirufyne(self, id, 1e10 cm)` (`WP/shaft/Fofewago.as:184`; `TG/Tirufyne.as:12-16`):
## the sector loop with the angle-only `Kyjojypyr` priority (`O/zima/Kyjojypyr.as:15,31`) and the single-hit caster —
## [method BeamWeapon._trace] with this row. Null only without a physics space.
func _quick_fan(origin: Vector3, direction: Vector3) -> PierceResult:
	return _trace(origin, direction)


## RSC `Hora.vojodupof` (`WP/shaft/Hora.as:500-542`): one ray from the scope camera along [param direction] (the aim,
## [method _aim_ray_direction]) walked through the scene. The map ends it (`:519-523`); a tank it meets is the target
## when that part counts ([method _aimed_hit_counts], `cogegujo` `:544-560`) — no penetration — and is otherwise walked
## through: the whole tank left out (`qadakak(tank.bij())`, `:532`) and the walk going on [constant AIMED_RAY_STEP_M] past
## the hit (`:518`). The ray sees RSC's WEAPON group — the map and every tank's weapon-hit volume, its turret boxes and a
## standing wreck included ([method Weapon.hit_collision_mask]); a spawning tank's volume is on no layer. Visual-only
## meshes with no collision (bushes, props) do not stop it — RSC walks the graphics scene (`Hora.as:500-542`); ASSUMPTION
## A-W3.
func _aim_line(origin: Vector3, direction: Vector3) -> PierceResult:
	var line: PierceResult = PierceResult.new()
	line.direction = direction.normalized()
	if _tank == null or not _tank.is_inside_tree():
		return line
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	var exclude: Array[RID] = shooter_exclude()
	var from: Vector3 = origin
	var end: Vector3 = origin + line.direction * minf(stats.max_range_m, RAY_LENGTH_CAP_M)
	for _pass: int in AIM_LINE_MAX_PASSES:
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, end, hit_collision_mask(), exclude)
		query.hit_back_faces = true
		var hit: Dictionary = space.intersect_ray(query)
		if hit.is_empty():
			return line
		var victim: PlayerTank = PlayerTank.tank_of(hit["collider"])
		if victim == null:
			line.points.append(hit["position"])
			line.normals.append(hit["normal"])
			line.ended_on_map = true
			return line
		if _aimed_hit_counts(space, victim, hit):
			line.targets.append(victim)
			line.points.append(hit["position"])
			line.normals.append(hit["normal"])
			return line
		exclude.append_array(victim.weapon_ray_exclude())
		from = (hit["position"] as Vector3) + line.direction * AIMED_RAY_STEP_M
	return line


## RSC `Hora.cogegujo` (`WP/shaft/Hora.as:544-560`): whether the aimed ray's [param hit] on [param victim] counts. Never
## while the tank's skin is not fully opaque (`TankSkin.puqym() == 1`, `:559`; [method PlayerTank.wreck_alpha] — a fading
## wreck); on a TURRET box only when no static geometry stands between the hit and the turret's nearest barrel origin —
## a muzzle with its forward part zeroed (`nekuforat`, `:195-215`) — by a static-only ray (`hasStaticHit(…, Myw.dyhan, 1)`,
## `:553-556`).
func _aimed_hit_counts(space: PhysicsDirectSpaceState3D, victim: PlayerTank, hit: Dictionary) -> bool:
	if victim.wreck_alpha() < 1.0:
		return false
	var collider: CollisionObject3D = hit["collider"] as CollisionObject3D
	if collider == null:
		return true
	var shape_node: Node = collider.shape_owner_get_owner(collider.shape_find_owner(int(hit["shape"]))) as Node
	if shape_node == null or not String(shape_node.name).begins_with("TurretHitBox"):
		return true
	var point: Vector3 = hit["position"]
	var nearest: Vector3 = point
	var nearest_squared: float = INF
	for index: int in maxi(victim.get_muzzle_count(), 1):
		var muzzle: Transform3D = victim.get_muzzle_transform(index)
		var barrel: Vector3 = muzzle.origin - muzzle.basis.z * victim.get_muzzle_local(index).z
		if barrel.distance_squared_to(point) < nearest_squared:
			nearest_squared = barrel.distance_squared_to(point)
			nearest = barrel
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(point, nearest, STATIC_GROUP_MASK)
	query.hit_back_faces = true
	return space.intersect_ray(query).is_empty()


# --- The sniper picture (TankiVerse TargetingController.as and the owner's scope; presentation) ---------------


## The picture of ACTIVATION opening (`TargetingController.enter` :100-130, TankiVerse; RSC `Pys.enter`'s visual half,
## `O/gitepy/Pys.as:111-119`): the camera blend from the live camera, the hull fade, the zoom loop, the chassis lock,
## the turret whine off, and for the local player the second camera, the mask and the reticle. A picture still easing
## out of the previous mode is finished first. The state machine has set the countdown ([member _zoom_in_left_ms]),
## the turret limits and the pool.
func _enter_aim(_now_ms: int) -> void:
	if _aim_state != AimState.IDLE:
		_finish_zoom_out()
	_aim_state = AimState.ZOOM_IN
	# Level and still (RSC `govuz` zeroes the scope's elevation and its input, `WP/shaft/Hora.as:400-401`).
	_elevation = 0.0
	_elevation_speed = 0.0
	_elevation_direction = 0
	# Mouse aiming starts over with every aim: the first AIMING frame takes the aiming type from the tank.
	_mouse_aiming = false
	# :111 — the zoom starts from the live FOV; :203-213 — the live camera's pose relative to the
	# turret is where the blend starts. The live camera is the viewport's current one, the tank's.
	var turret_frame: Transform3D = _turret_frame(false)
	_tank_camera = get_viewport().get_camera_3d() if is_inside_tree() else null
	if _tank_camera != null:
		_fov_from_deg = _tank_camera.fov
		_camera_start_local = turret_frame.affine_inverse() * _tank_camera.global_transform
	else:
		_fov_from_deg = _aim_fov_deg
		_camera_start_local = Transform3D(ZOOM_IN_CAMERA_BASIS, ZOOM_IN_CAMERA_LOCAL)
	_aim_camera_pose = turret_frame * _camera_start_local
	_zoom_base_fov_deg = _fov_from_deg
	_zoom_level = 0.0
	# :110 — the hull fade starts from the alpha it has. The local skin's alone: `TargetingController`
	# is the local user's (`TankData.localTankData.tank.skin`, ShaftModel.as:263).
	_alpha_from = _hull_alpha
	if is_local:
		_collect_fade_meshes()
		# RSC `Pys.enter` → `stopMovement()` + `finypa(true)` (`O/gitepy/Pys.as:104-105`): the chassis stops answering
		# the drive keys for as long as the mode is up. The turret and the fire action stay live.
		if _tank != null:
			_tank.set_chassis_locked(true)
		# `startAimingActivation` → `enableTurretSound(false)` (client-to-original ShaftWeapon.as:226; client-main
		# `TargetingController.enter` → `getTurretController().enableTurretSound(false)`, :127-128): the local
		# shooter's turret whine is silent for the whole mode.
		_set_turret_motor(false)
	# :115 — the loop's fade has not been asked for; :126 `targetModeOn` → `createManualModeEffects`
	# (ShaftSFXModel.as:96-106): the zoom loop on the turret.
	_charging_effect_active = true
	_start_zoom_voice()
	# The camera and the reticle are the local player's alone (:261, :262-264).
	if is_local and _tank_camera != null:
		_make_aim_camera()
		_show_reticle()
		_apply_zoom_level(0.0)


## The picture's frame (TargetingController.as:151-201 and the deactivation task ShaftDeactivationTask.as:54-72,
## TankiVerse; the zoom, the mask and the ease are the owner's). The state machine has already moved the mechanics.
func _update_aim(_now_ms: int, delta_ms: int) -> void:
	var rendered: bool = delta_ms > 0
	match _aim_state:
		AimState.ZOOM_IN:
			# ACTIVATION's blend, on the countdown the state machine runs (RSC `Pys.update`, `O/gitepy/Pys.as:162-173`).
			_step_zoom_in(rendered)
		AimState.AIMING, AimState.POST_SHOT:
			# The scope at RSC's zoom; the camera controller keeps stepping through the post-shot pause, as the
			# battle keeps stepping RSC's (`Qudylin.update`), so the last elevation direction still integrates.
			_apply_zoom_level(1.0)
			_step_aim_camera(delta_ms, rendered)
		AimState.ZOOM_OUT:
			# RSC Bulo.fivuli: the follow camera is already current, the reticle gone, and its
			# diagonal FOV and the local skin return at 0.005 radians / alpha per millisecond.
			_return_diagonal_fov = minf(_return_diagonal_fov + 0.005 * float(delta_ms), _return_target_diagonal_fov)
			var zoom_done: bool = _return_diagonal_fov >= _return_target_diagonal_fov
			_zoom_level = 0.0 if zoom_done else _zoom_out_from_level
			var alpha: float = minf(_hull_alpha + ZOOM_OUT_ALPHA_RATE_PER_MS * float(delta_ms), 1.0)
			_apply_hull_alpha(alpha)
			if zoom_done and alpha >= 1.0:
				_finish_zoom_out()
	_follow_zoom_voice(delta_ms)


## One frame of the blend into the barrel during ACTIVATION, at the progress `1 − left / targetingTransitionTime`
## (RSC `Pys.update`, `O/gitepy/Pys.as:162-167`): the hull fades and the zoom and the camera move together.
func _step_zoom_in(rendered: bool) -> void:
	var progress: float = clampf(1.0 - _zoom_in_left_ms / maxf(_transition_ms, 1.0), 0.0, 1.0)
	_apply_hull_alpha(lerpf(_alpha_from, 0.0, progress))
	# RSC Pys.update: the camera, FOV, skin alpha and reticle use the same linear progress.
	_apply_zoom_level(progress)
	_blend_camera(progress, rendered)


## The picture leaves the mode — RSC `legify` (`WP/shaft/Hora.as:424-446`; TankiVerse `TargetingController.exit`
## :132-143): the follow camera is active again, the restore starts, the targeting loop stops. Nothing when no picture
## is up or it is already easing out.
func _exit_aim(now_ms: int) -> void:
	if _aim_state == AimState.IDLE or _aim_state == AimState.ZOOM_OUT:
		return
	# The zoom-out starts from the FOV the picture has now; after an aimed shot that was taken at the shot
	# ([method _aimed_shot]).
	if _aim_state != AimState.POST_SHOT:
		_scope_release_fov = _aim_camera.fov if is_instance_valid(_aim_camera) else scope_fov(now_ms)
	_aim_state = AimState.ZOOM_OUT
	# CameraFovCalculator's ordinary FOV for this viewport, also written by the follow camera.
	if is_inside_tree():
		_zoom_base_fov_deg = ClassicFollowCamera.vertical_fov_degrees(get_viewport().get_visible_rect().size)
	_zoom_out_from_level = _zoom_level
	var aspect: float = _viewport_aspect()
	_return_diagonal_fov = 2.0 * atan(tan(deg_to_rad(_scope_release_fov) * 0.5) * sqrt(1.0 + aspect * aspect))
	_return_target_diagonal_fov = 2.0 * atan(tan(deg_to_rad(_zoom_base_fov_deg) * 0.5) * sqrt(1.0 + aspect * aspect))
	# Return the camera immediately; Bulo opens its FOV while the skin becomes opaque again.
	# RSC Hora.legify removes the bitmap and returns the follow camera immediately.
	_hide_reticle()
	_hide_scope_mask()
	if is_instance_valid(_tank_camera) and _tank_camera.is_inside_tree():
		_tank_camera.make_current()
	_set_targeting_sound(false)
	# `stopAiming` → `enableTurretSound(true)` (ShaftWeapon.as:606; TargetingController.exit, :139).
	_set_turret_motor(true)
	# Apply the return FOV after PlayerTank updates the follow camera each rendered frame.
	if _aim_camera != null:
		set_process(true)
	_stop_zoom_voice()
	# RSC `legify` → `finypa(false)` (`WP/shaft/Hora.as:435`): the controls are the player's again as the picture starts
	# to ease out (owner decision r7).
	_unlock_chassis()


## Both ramps have arrived: restore the ordinary FOV exactly and release the scope's local resources.
func _finish_zoom_out() -> void:
	set_process(false)
	_zoom_level = 0.0
	_hide_reticle()
	_hide_scope_mask()
	_apply_hull_alpha(1.0)
	_faded_meshes.clear()
	_scope_mesh_state.clear()
	if _tank_camera != null and is_instance_valid(_tank_camera) and _tank_camera.is_inside_tree():
		_tank_camera.fov = _zoom_base_fov_deg
		_tank_camera.make_current()
	_tank_camera = null
	if is_instance_valid(_aim_camera):
		_aim_camera.queue_free()
	_aim_camera = null
	_aim_state = AimState.IDLE


## The mode down at once with no shot — a death, a reset, a turret swap, the controls lost (RSC `disable` → STOP,
## `WP/shaft/Hora.as:274-281`): the state IDLE, the turret its own again, the pool recharging from where it is; and the
## picture torn down without the zoom-out ease, every sound off, the hull back.
func _abort_aim() -> void:
	_state = ShaftState.IDLE
	_aim_fired = false
	_aim_exit_ms = -1
	_clear_turret_limits()
	if _energy_mode == EnergyMode.DRAIN:
		_set_energy_mode(EnergyMode.RECHARGE, Time.get_ticks_msec())
	if _aim_state == AimState.IDLE and _zoom_voice == null and _targeting_player == null and _reticle == null \
			and _scope_mask == null:
		return
	_stop_zoom_voice()
	_set_targeting_sound(false)
	_set_turret_motor(true)
	_hide_reticle()
	_unlock_chassis()
	_finish_zoom_out()


## Per rendered frame during ZOOM_OUT, RSC Bulo opens the follow camera's FOV. Done here because
## PlayerTank writes its camera AFTER it ticks the weapon (player_tank.gd `_process`), and this node
## processes after its ancestor.
func _process(_delta: float) -> void:
	if _aim_state != AimState.ZOOM_OUT or _aim_camera == null or _tank_camera == null \
			or not is_instance_valid(_tank_camera):
		return
	_tank_camera.fov = vertical_fov_of_diagonal(rad_to_deg(_return_diagonal_fov), _viewport_aspect())


# --- The camera (TargetingController.as:216-231; RSC O/gur/Qudylin.as, O/gur/Wonesegy.as) -----------------------


## `updateCamera(p)` (TargetingController.as:216-231): the position lerped and the orientation
## slerped from the pose at entry to `targetCameraPosition` / `targetCameraOrientation`, both in the
## turret's frame, then taken into the world through the turret's matrix.
func _blend_camera(progress: float, rendered: bool) -> void:
	var start: Transform3D = _camera_start_local
	var target: Transform3D = Transform3D(ZOOM_IN_CAMERA_BASIS, ZOOM_IN_CAMERA_LOCAL)
	var local: Transform3D = Transform3D(
		Basis(start.basis.get_rotation_quaternion().slerp(target.basis.get_rotation_quaternion(), progress)),
		start.origin.lerp(target.origin, progress))
	_aim_camera_pose = _turret_frame(rendered) * local
	_place_aim_camera()


## The keyboard scope — RSC `Qudylin.update` (`O/gur/Qudylin.as:114-148`), stepped every frame of AIMING and of its
## post-shot pause: with an elevation direction, `speed += horizontal_targeting_speed × dt`, capped at
## `vertical_targeting_speed × k` (`:118-125`), then `elevation += direction × speed × dt`, clamped to the limits
## (`:126-134`); the camera at the barrel origin (`govuz` → `camite`, `WP/shaft/Hora.as:398-399`) looking down the turret
## pitched by the elevation (`:136-147`). No sway: RSC's scope has none (spec SH11). With the mouse,
## [method _update_mouse_aim] has moved the elevation already and the direction is 0, and the camera is RSC's MOUSE scope
## (`O/gur/Wonesegy.as:151-167`): at the same barrel origin, but looking at the mouse target itself — its yaw and pitch on
## the hull's drawn frame (the hull mesh's rotation, `:159-167`) — while the turret and the aim's pitch lag behind.
func _step_aim_camera(delta_ms: int, rendered: bool) -> void:
	var dt: float = float(delta_ms) / 1000.0
	if _elevation_direction != 0 and dt > 0.0:
		_elevation_speed = minf(_elevation_speed + _elevation_acceleration * dt, _elevation_speed_max * _speed_factor)
		_elevation = clampf(_elevation + float(_elevation_direction) * _elevation_speed * dt, _elevation_min, _elevation_max)
	var turret_frame: Transform3D = _turret_frame(rendered)
	var local_muzzle: Vector3 = _tank.get_muzzle_local(_barrel_index())
	var eye: Vector3 = turret_frame * Vector3(local_muzzle.x, local_muzzle.y, 0.0)
	var look: Basis = turret_frame.basis * Basis(Vector3.RIGHT, _elevation)
	if _mouse_aiming:
		look = _hull_frame(rendered).basis * Basis(Vector3.UP, _target_direction) * Basis(Vector3.RIGHT, _target_elevation)
	_aim_camera_pose = Transform3D(look.orthonormalized(), eye)
	_place_aim_camera()


## The aimed shot's ray direction — RSC `myhop.buwo` (`WP/shaft/Hora.as:508`): with the mouse the turret controller's
## lagging aim, the turret's PHYSICS frame pitched by the aim's elevation (`Fowu.buwo` / `molonof`,
## `O/poluto/Fowu.as:105-120`); with the keys the camera's own look, which is that aim already.
func _aim_ray_direction() -> Vector3:
	if is_local and _mouse_aiming:
		return -(_turret_frame(false).basis * Basis(Vector3.RIGHT, _elevation)).z.normalized()
	return -_aim_camera_pose.basis.z.normalized()


## `Qudylin.rywa = direction` (`O/gur/Qudylin.as:48-55`): a new direction resets the speed.
func _set_elevation_direction(direction: int) -> void:
	if _elevation_direction != direction:
		_elevation_direction = direction
		_elevation_speed = 0.0


## `Qudylin.bogose` (`O/gur/Qudylin.as:57-60`): the elevation at either stop.
func _is_max_elevation() -> bool:
	return _elevation == _elevation_max or _elevation == _elevation_min


## The elevation input: `up − down` from the turret control's two bits (`O/gitepy/Mafew.as:121-122,136`), which in the
## scope are the drive keys (`O/poluto/Wewewyjy.as:22`) — read through the input map by action name
## (docs/CONTROLS_SPEC.md §2), or a dev tool's override.
func _read_elevation_input() -> int:
	if _aim_input_override_active:
		return _aim_input_override
	if _tank == null or not _tank.controls_enabled:
		return 0
	var up: bool = InputMap.has_action(InputBindings.ACTION_MOVE_FORWARD) and Input.is_action_pressed(InputBindings.ACTION_MOVE_FORWARD)
	var down: bool = InputMap.has_action(InputBindings.ACTION_MOVE_BACK) and Input.is_action_pressed(InputBindings.ACTION_MOVE_BACK)
	return int(up) - int(down)


## `Rib.isRotating()` (`O/gitepy/Mafew.as:138`): the turret is turning.
func _turret_turning() -> bool:
	return _tank != null and not is_zero_approx(_tank.get_turret_yaw_rate())


## One AIMING frame of MOUSE aiming (docs/CONTROLS_SPEC.md §3); false (and nothing done) while the aiming type is the
## keys'. RSC's mouse scope (`O/gur/Wonesegy.as`) with its turret controller (`O/poluto/Fowu.as`):
##   * the type follows the tank's capture; a change of type starts the elevation from rest, the mouse targets from
##     where the barrel and the turret point now;
##   * the movement since the last frame moves the scope's pitch by `−dy × vFov / H`, clamped to the limits
##     `[−auto_aiming_down, +auto_aiming_up]` only (`Wonesegy.as:136-138`), and its yaw by `−dx × hFov / W`, kept within
##     [constant MOUSE_AIM_MAX_DELTA] (15°) of the turret (`:139-147`) — Godot's vertical FOV, `f = (H/2) / tan(fov/2)`,
##     where RSC derives the focal length from the diagonal FOV (`:171-184`; the scope's FOV is the owner's here);
##   * the turret turns to the scope's yaw (`Fowu.as:69-71`), or holds the look-around's;
##   * the aim's pitch follows the scope's at `vertical_targeting_speed × k` rad/s, no acceleration (`Fowu.as:72-77`,
##     `sew` `:110-113`; spec SH15), held while looking around (RSC's right button stops the turret, `Fowu.as:59-62`).
## The camera follows the mouse target at once (`Wonesegy.as:132-167`, [method _step_aim_camera]); the turret and the aim's
## pitch follow behind (`Fowu.as:52-80`), and the aimed ray takes the lagging aim, the push and the wire the camera's look
## (`WP/shaft/Hora.as:484-498,507-508`; [method _fire_shot]).
func _update_mouse_aim(delta_ms: int) -> bool:
	var mouse: bool = is_local and not _aim_input_override_active and _tank != null and is_instance_valid(_tank) \
		and _tank.is_mouse_aiming()
	if mouse != _mouse_aiming:
		_mouse_aiming = mouse
		_elevation_direction = 0
		_elevation_speed = 0.0
		if mouse:
			_target_elevation = _elevation
			_target_direction = _tank.get_turret_yaw()
	if not mouse:
		return false
	var movement: Vector2 = _tank.consume_shaft_mouse_delta()
	var view: Vector2 = get_viewport().get_visible_rect().size if is_inside_tree() else Vector2.ZERO
	if view.x > 0.0 and view.y > 0.0:
		var fov: float = deg_to_rad(_aim_camera.fov if _aim_camera != null and is_instance_valid(_aim_camera) else _aim_fov_deg)
		var focal: float = view.y * 0.5 / tan(fov * 0.5)
		var vertical_fov: float = 2.0 * atan(view.y / (2.0 * focal))
		var horizontal_fov: float = 2.0 * atan(view.x / (2.0 * focal))
		_target_elevation = clampf(_target_elevation - movement.y * vertical_fov / view.y, _elevation_min, _elevation_max)
		var turret_yaw: float = _tank.get_turret_yaw()
		_target_direction = wrapf(_target_direction - movement.x * horizontal_fov / view.x, -PI, PI)
		var off_turret: float = wrapf(_target_direction - turret_yaw, -PI, PI)
		if absf(off_turret) > MOUSE_AIM_MAX_DELTA:
			_target_direction = wrapf(turret_yaw + signf(off_turret) * MOUSE_AIM_MAX_DELTA, -PI, PI)
	_tank.set_turret_local_target(_tank.get_look_around_yaw() if _tank.is_look_around_held() else _target_direction)
	if _tank.is_look_around_held():
		return true
	var dt: float = float(delta_ms) / 1000.0
	if dt <= 0.0:
		return true
	_elevation = move_toward(_elevation, _target_elevation, _elevation_speed_max * _speed_factor * dt)
	return true


## MOUSE aiming's target elevation and direction (radians; the direction hull-local like the turret's yaw),
## and whether the aiming type is MOUSE — for the tools.
func get_mouse_aim_target() -> Vector2:
	return Vector2(_target_elevation, _target_direction)


func is_mouse_aiming() -> bool:
	return _mouse_aiming


## The turret's world frame — the pose it is DRAWN at on a rendered frame, the physics pose otherwise,
## the rule PlayerTank's own camera follows (player_tank.gd `_apply_camera_arm`).
func _turret_frame(rendered: bool) -> Transform3D:
	if _turret == null:
		return Transform3D.IDENTITY
	if rendered and _turret.is_inside_tree():
		return _turret.get_global_transform_interpolated()
	return _turret.global_transform


## The hull's world frame the turret turns on — %TurretRoot's parent, which carries everything of the tank but the
## turret's yaw (RSC's hull mesh, `bij().repijumu()`, `O/gur/Wonesegy.as:159-167`) — by the same drawn / physics rule as
## [method _turret_frame].
func _hull_frame(rendered: bool) -> Transform3D:
	var hull: Node3D = _turret.get_parent() as Node3D if _turret != null else null
	if hull == null:
		return Transform3D.IDENTITY
	if rendered and hull.is_inside_tree():
		return hull.get_global_transform_interpolated()
	return hull.global_transform


## The second camera: the tank's own settings copied, current from now on, placed every frame from
## [member _aim_camera_pose]. Under this node with `top_level`, as PlayerTank's arm is, so the
## turret's transform chain does not add itself to a pose already written in world space.
func _make_aim_camera() -> void:
	if _aim_camera != null and is_instance_valid(_aim_camera):
		_aim_camera.queue_free()
	var camera: Camera3D = Camera3D.new()
	camera.name = AIM_CAMERA_NAME
	camera.top_level = true
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.keep_aspect = _tank_camera.keep_aspect
	camera.near = _tank_camera.near
	camera.far = _tank_camera.far
	camera.cull_mask = _tank_camera.cull_mask
	camera.environment = _tank_camera.environment
	camera.attributes = _tank_camera.attributes
	camera.fov = _fov_from_deg
	add_child(camera)
	_aim_camera = camera
	_place_aim_camera()
	camera.make_current()


## Writes the pose into the camera node, when there is one.
func _place_aim_camera() -> void:
	if _aim_camera != null and is_instance_valid(_aim_camera) and _aim_camera.is_inside_tree():
		_aim_camera.global_transform = _aim_camera_pose


# --- The hull fade (TargetingController.as:110, :176-177; ShaftDeactivationTask.as:61-67) ----------


## `skin.hullMesh` and `skin.turretMesh` (TankSkin.as:344-345): every mesh of the tank's model —
## the children of the node that holds both roots — and nothing this weapon draws itself.
func _collect_fade_meshes() -> void:
	_faded_meshes.clear()
	_scope_mesh_state.clear()
	if _turret == null or _turret.get_parent() == null:
		return
	var stack: Array[Node] = [_turret.get_parent()]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node == self:
			continue
		var instance: GeometryInstance3D = node as GeometryInstance3D
		if instance != null:
			_faded_meshes.append(instance)
			var original: Material = null
			if instance is MeshInstance3D:
				var mesh: MeshInstance3D = instance as MeshInstance3D
				original = mesh.material_override
				if original == null and mesh.mesh != null and mesh.mesh.get_surface_count() > 0:
					original = mesh.get_active_material(0)
			_scope_mesh_state[instance.get_instance_id()] = {
				"visible": instance.visible, "transparency": instance.transparency,
				"original": original,
				"override": (instance as MeshInstance3D).material_override if instance is MeshInstance3D else null,
				"fade": null,
			}
		for child: Node in node.get_children():
			stack.append(child)


## RSC skin.setAlpha(alpha). Each local mesh gets its own alpha material so the Mobile renderer
## really fades it; shared paint materials and other tanks stay untouched. At zero it is hidden,
## including any laser/helper geometry, so nothing of our tank can obstruct the sniper camera.
func _apply_hull_alpha(alpha: float) -> void:
	_hull_alpha = clampf(alpha, 0.0, 1.0)
	for instance: GeometryInstance3D in _faded_meshes:
		if not is_instance_valid(instance):
			continue
		var state: Dictionary = _scope_mesh_state.get(instance.get_instance_id(), {})
		if state.is_empty():
			continue
		if _hull_alpha >= 1.0:
			instance.visible = bool(state["visible"])
			instance.transparency = float(state["transparency"])
			if instance is MeshInstance3D and (instance as MeshInstance3D).material_override == state["fade"]:
				(instance as MeshInstance3D).material_override = state["override"] as Material
			continue
		instance.visible = bool(state["visible"]) and _hull_alpha > 0.001
		instance.transparency = 0.0
		if not instance is MeshInstance3D:
			continue
		var mesh: MeshInstance3D = instance as MeshInstance3D
		var source: Material = state["original"] as Material
		var fade: Material = state["fade"] as Material
		if fade == null:
			fade = _scope_fade_material(source)
			state["fade"] = fade
		if fade == null:
			continue
		mesh.material_override = fade
		if fade is ShaderMaterial:
			var shader_fade: ShaderMaterial = fade as ShaderMaterial
			shader_fade.set_shader_parameter(&"phantom_alpha", _hull_alpha)
			# Animated paints continue on the source material while its local scope copy is worn.
			if source is ShaderMaterial:
				var colormap: Variant = (source as ShaderMaterial).get_shader_parameter(&"colormap_texture")
				if colormap != null:
					shader_fade.set_shader_parameter(&"colormap_texture", colormap)
		elif fade is BaseMaterial3D and source is BaseMaterial3D:
			var color: Color = (source as BaseMaterial3D).albedo_color
			color.a *= _hull_alpha
			(fade as BaseMaterial3D).albedo_color = color


static func _scope_fade_material(source: Material) -> Material:
	if source is ShaderMaterial:
		var original: ShaderMaterial = source as ShaderMaterial
		var shader: Shader = TankParts.alpha_shader_for(original.shader)
		if shader != null:
			var copy: ShaderMaterial = original.duplicate() as ShaderMaterial
			copy.shader = shader
			return copy
	elif source is BaseMaterial3D:
		var copy: BaseMaterial3D = source.duplicate() as BaseMaterial3D
		copy.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		return copy
	return null


# --- The pool (WP/shaft/Hora.as:339-379, :637-653) -----------------------------------------------------------


## RSC `Hora.cunaro(mode)` (`WP/shaft/Hora.as:339-349`): a change of mode from the energy now.
func _set_energy_mode(mode: EnergyMode, now_ms: int) -> void:
	if mode != _energy_mode:
		_apply_energy_mode(mode, energy_at(now_ms), now_ms)


## RSC `Hora.lemopefys(mode, E, t)` (`WP/shaft/Hora.as:637-653`): the additive, the slope and the base time that make
## [method energy_at] read [param pool] at [param now_ms] and move from there — RECHARGE `E_add = 0`, `rate =
## charge_rate`, `t0 = t − E/rate × 1000` (`:642-646`); DRAIN `E_add = max`, `rate = −discharge_rate`,
## `t0 = t + (max − E)/rate × 1000` (`:647-650`, where RSC also sends `begin_enegry_drain`; Arena's battle screen
## sends the `battle.aim` edge instead). The base is truncated to an `int` as RSC's `gez` is (see
## [member _energy_base_ms]).
func _apply_energy_mode(mode: EnergyMode, pool: float, now_ms: int) -> void:
	_energy_mode = mode
	match mode:
		EnergyMode.RECHARGE:
			_energy_additive = 0.0
			_energy_speed = _charge_rate
			if _energy_speed != 0.0:
				_energy_base_ms = int(float(now_ms) - (pool / _energy_speed) * 1000.0)
			else:
				_energy_base_ms = now_ms
		EnergyMode.DRAIN:
			_energy_additive = _max_energy
			_energy_speed = -_discharge_rate
			if _energy_speed != 0.0:
				_energy_base_ms = int(float(now_ms) + ((_max_energy - pool) / _energy_speed) * 1000.0)
			else:
				_energy_base_ms = now_ms


## READY's gate `nase(t) == jymon()` (`O/gitepy/Cawejew.as:33`): the pool at its cap. The clamp makes the cap exact, so
## `>=` is the same test written for floats.
func _is_full(now_ms: int) -> bool:
	return energy_at(now_ms) >= _max_energy


## `getStatus` (`WP/shaft/Hora.as:305-308`): `E / max_energy`.
func _indicator(now_ms: int) -> float:
	if _max_energy <= 0.0:
		return 1.0
	return clampf(energy_at(now_ms) / _max_energy, 0.0, 1.0)


## RSC `Hora.mofufuqo` (`WP/shaft/Hora.as:453-466`): a ray from the hull body's position to the barrel origin meets the
## map within the segment — the barrel is inside a wall. It stops READY (`Cawejew.as:29-31`) and AIMING
## (`Mafew.as:130-133`) and voids a quick shot's hit (`Hora.as:574`). RSC casts it into the graphics scene; it is
## [method Weapon.is_turret_above_ground] (`BattleUtils.cetyryju`, the same segment against the collision scene)
## negated. No ground condition gates the mode (spec SH6).
func _barrel_in_wall() -> bool:
	return not is_turret_above_ground(_barrel_index())


# --- The presentation (ShaftSFXModel.as) ------------------------------------------------------------


## `createHitPointsGraphicEffects` → `createEffectsForPoint` (ShaftSFXModel.as:190-223) for one point:
## the trail when the point lies ahead of the muzzle along the GUN axis (`vDot(param3) > 0`, :208),
## clamped to 5.00 m, growing forward too on a tank hit; the explosion sprite, its sound, and the
## `_explosion` light row (00_PORT_SPEC §6.6 item 12 — the row exists under shaft's ids and had no
## reader in the shipped client, weapon_lights.gd).
func _play_hit_effects(point: Vector3, muzzle: Vector3, gun: Vector3, shot_direction: Vector3, on_tank: bool) -> void:
	var parent: Node3D = _effect_parent()
	if parent == null:
		return
	var to_point: Vector3 = point - muzzle
	if to_point.dot(gun) > 0.0:
		var length_m: float = minf(to_point.length(), HitTrail.MAX_LENGTH_M)
		HitTrail.play(parent, point, shot_direction, length_m, _trail_texture, on_tank)
	# blendMode "normal": the explosion's init passes none (ShaftSFXModel.as:230; AnimatedSpriteEffectNew.as:28).
	var sprite: BillboardSheet = BillboardSheet.play(parent, _explosion_sheet, point, EXPLOSION_SPRITE_SIZE_M.x,
		EXPLOSION_OFFSET_TO_CAMERA_M, false)
	if sprite != null:
		# `init(750, 625, …)` (:230): the quad is 7.50 wide by 6.25 tall, not square.
		var quad: QuadMesh = sprite.mesh as QuadMesh
		if quad != null:
			quad.size = EXPLOSION_SPRITE_SIZE_M
	if _shot_sound != null:
		WeaponAudio.play_3d(parent, _shot_sound, point, EXPLOSION_SOUND_VOLUME, EXPLOSION_SOUND_DELAY_MS)
	var flash: Dictionary = WeaponLights.animation(_light_id("explosion"))
	if not flash.is_empty():
		WeaponLight.play(parent, flash, point, null, Vector3.ZERO)


## `createMuzzleFlashEffect` (ShaftSFXModel.as:126-135) under the turret, and the `_muzzle` light row
## at the muzzle following the turret (00_PORT_SPEC §6.6 item 12).
func _play_muzzle_flash(index: int, muzzle: Vector3) -> void:
	var local_muzzle: Vector3 = _tank.get_muzzle_local(index)
	if _turret != null:
		MuzzleSprite.play(_turret, local_muzzle, _muzzle_sheet)
	var parent: Node3D = _effect_parent()
	var glow: Dictionary = WeaponLights.animation(_light_id("muzzle"))
	if parent != null and not glow.is_empty():
		WeaponLight.play(parent, glow, muzzle, _turret, local_muzzle)


## `createManualModeEffects` (ShaftSFXModel.as:96-106): `MobileSound3DEffect.init(null, sound,
## turretMesh, 0, 9999)` — the zoom loop at RSC's 0.35 ([constant ZOOM_MODE_SOUND_VOLUME]; RSC's `Roguqine.qewimequg`,
## Roguqine.as:71-81, starts the same loop), on the turret, looping until killed (A-7: a real
## loop), following the turret, and kept through a crowded moment to start again when it fits
## (9999 loops: MobileSound3DEffect.as:142-154).
func _start_zoom_voice() -> void:
	_stop_zoom_voice()
	var parent: Node3D = _effect_parent()
	if parent == null or _zoom_sound == null or _turret == null:
		return
	var voice: WeaponAudio.Voice = WeaponAudio.play_3d(parent, _zoom_sound, _turret.global_position,
		ZOOM_MODE_SOUND_VOLUME, 0, 0, WeaponAudio.NEAR_RADIUS_METRES, WeaponAudio.FAR_RADIUS_METRES,
		WeaponAudio.FAR_DELIMITER, _turret, true) as WeaponAudio.Voice
	if voice == null:
		return
	_zoom_voice = voice
	_zoom_volume = ZOOM_MODE_SOUND_VOLUME
	_zoom_fade_per_ms = 0.0


## `MobileSound3DEffect`'s fade (`:98-104`): once a fade was asked for the volume falls `volumeFadeSpeed`
## per millisecond until the effect kills itself at nothing. The per-frame follow (`:95-97`) is the voice's own.
func _follow_zoom_voice(delta_ms: int) -> void:
	if _zoom_voice == null:
		return
	if not is_instance_valid(_zoom_voice) or _zoom_voice.is_queued_for_deletion():
		_zoom_voice = null
		return
	if _zoom_fade_per_ms > 0.0:
		_zoom_volume -= _zoom_fade_per_ms * float(delta_ms)
		if _zoom_volume <= 0.0:
			_stop_zoom_voice()
			return
		_zoom_voice._base_volume = _zoom_volume


## `fadeChargingEffect` (ShaftSFXModel.as:108-116) → `MobileSound3DEffect.fade(1000)`:
## `volumeFadeSpeed = actualVolume / ms` (:151-153).
func _fade_zoom_voice() -> void:
	if _zoom_voice == null:
		return
	_zoom_fade_per_ms = _zoom_volume / ZOOM_MODE_FADE_MS


## `stopManualSound` (ShaftSFXModel.as:137-149) → `kill()`.
func _stop_zoom_voice() -> void:
	if _zoom_voice != null and is_instance_valid(_zoom_voice):
		_zoom_voice.queue_free()
	_zoom_voice = null
	_zoom_fade_per_ms = 0.0


## `playTargetingSound(…, play)` (ShaftSFXModel.as:151-188): a flat 2-D loop started when asked to
## play and no channel is open, stopped when asked to stop and one is.
func _set_targeting_sound(play: bool) -> void:
	if play:
		if _targeting_player != null and is_instance_valid(_targeting_player):
			return
		if _targeting_sound == null or not is_inside_tree():
			return
		var player: AudioStreamPlayer = AudioStreamPlayer.new()
		player.name = "ShaftTargetingLoop"
		player.stream = _looping_copy(_targeting_sound)
		player.volume_db = TARGETING_SOUND_VOLUME_DB
		add_child(player)
		player.play()
		_targeting_player = player
		return
	if _targeting_player != null and is_instance_valid(_targeting_player):
		_targeting_player.stop()
		_targeting_player.queue_free()
	_targeting_player = null


## [WeaponAssets] hands out one cached stream per file with looping OFF; a per-use copy carries the
## loop flag (weapon_assets.gd:221-224), which is A-7's real loop.
static func _looping_copy(stream: AudioStream) -> AudioStream:
	var copy: AudioStream = stream.duplicate() as AudioStream
	if copy is AudioStreamMP3:
		(copy as AudioStreamMP3).loop = true
	elif copy is AudioStreamWAV:
		(copy as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
	return copy


## `Main.stage.addChild(this.image)` (ShaftModel.as:261) and `updateCrossPosition` (:719-723): the
## modification's reticle centred over everything. A [CanvasLayer] draws above the scene's own
## controls, which is the stage top.
func _show_reticle() -> void:
	_hide_reticle()
	if _reticle_texture == null or not is_inside_tree():
		return
	var overlay: CanvasLayer = CanvasLayer.new()
	overlay.name = RETICLE_NAME
	overlay.layer = 1
	var image: TextureRect = TextureRect.new()
	image.name = "Reticle"
	image.texture = _reticle_texture
	image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	overlay.add_child(image)
	add_child(overlay)
	_reticle = overlay
	get_viewport().size_changed.connect(_fit_reticle)
	_fit_reticle()


## Hora.kik centres the native RSC bitmap on stage; refit it on resize, including sub-viewports.
func _fit_reticle() -> void:
	if _reticle == null or not is_instance_valid(_reticle):
		return
	var image: TextureRect = _reticle.get_node_or_null("Reticle") as TextureRect
	if image == null or image.texture == null:
		return
	var dimensions: Vector2 = image.texture.get_size()
	image.size = dimensions
	image.position = ((get_viewport().get_visible_rect().size - dimensions) * 0.5).floor()


## `Main.stage.removeChild(this.image)` (ShaftModel.as:309).
func _hide_reticle() -> void:
	if is_inside_tree() and get_viewport().size_changed.is_connected(_fit_reticle):
		get_viewport().size_changed.disconnect(_fit_reticle)
	_release_layer(_reticle)
	_reticle = null


## Takes an overlay layer out of the tree NOW and frees it at the end of the frame, so nothing that
## looks for it by name in the same frame finds a layer that has already been let go.
func _release_layer(layer: CanvasLayer) -> void:
	if layer == null or not is_instance_valid(layer):
		return
	if layer.get_parent() != null:
		layer.get_parent().remove_child(layer)
	layer.queue_free()


## The controls are the player's again ([method PlayerTank.set_chassis_locked]): RSC `legify` → `finypa(false)`
## (`WP/shaft/Hora.as:435`), here as the picture starts to ease out ([method _exit_aim], owner decision r7) or the mode
## was cut short ([method _abort_aim]). Only the local tank was ever locked, so only it is freed. The turret is handed back by the state
## machine ([method _clear_turret_limits]).
func _unlock_chassis() -> void:
	if is_local and _tank != null and is_instance_valid(_tank):
		_tank.set_chassis_locked(false)


## The local shooter's turret whine off for the aiming mode and back on after it
## ([method PlayerTank.enable_turret_sound], `Tank.enableTurretSound`, client-to-original Tank.as:370-373). A
## remote shaft's whine is never touched: `RemoteShaftWeapon` has no such call (client-to-original
## RemoteShaftWeapon.as:100-108), and its owner's turret still turns on this screen.
func _set_turret_motor(enabled: bool) -> void:
	if is_local and _tank != null and is_instance_valid(_tank):
		_tank.enable_turret_sound(enabled)


# --- The zoom and the scope's black surround (owner-directed, 2026-09-21) ---------------------------


## Puts the picture at [param level] of the zoom (0 ordinary, 1 the FOV of [method scope_fov]) and
## the mask and the reticle at the same opacity, so the black surround comes in and goes out with the
## magnification and never ahead of or behind it.
func _apply_zoom_level(level: float) -> void:
	_zoom_level = clampf(level, 0.0, 1.0)
	if _aim_camera != null and is_instance_valid(_aim_camera):
		var target_fov: float = scope_fov(Time.get_ticks_msec()) if scope_active() else _scope_release_fov
		_aim_camera.fov = lerpf(_zoom_base_fov_deg, target_fov, _zoom_level)
	if _scope_material != null:
		_scope_material.set_shader_parameter("opacity", _zoom_level)
	if _reticle != null and is_instance_valid(_reticle):
		var image: CanvasItem = _reticle.get_node_or_null("Reticle") as CanvasItem
		if image != null:
			image.modulate.a = _zoom_level


## The black surround: a full-screen rect on a layer under the HUD whose shader keeps the disc of the
## reticle's ring clear. Local player only, like the reticle it frames.
func _show_scope_mask() -> void:
	_hide_scope_mask()
	if not is_inside_tree():
		return
	var layer: CanvasLayer = CanvasLayer.new()
	layer.name = SCOPE_MASK_NAME
	layer.layer = SCOPE_MASK_LAYER
	var rect: ColorRect = ColorRect.new()
	rect.name = "Mask"
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = SCOPE_MASK_SHADER
	# The ring's outer edge is half the reticle texture (484 px on disk, every modification): the
	# mask stops there, so the ring's own stroke draws over the seam.
	var reticle_px: float = float(_reticle_texture.get_width()) if _reticle_texture != null else RETICLE_SIZE_PX
	material.set_shader_parameter("radius_px", reticle_px * 0.5)
	material.set_shader_parameter("feather_px", SCOPE_MASK_FEATHER_PX)
	material.set_shader_parameter("opacity", 0.0)
	rect.material = material
	rect.resized.connect(_fit_scope_mask.bind(rect))
	layer.add_child(rect)
	add_child(layer)
	_scope_mask = layer
	_scope_material = material
	_fit_scope_mask(rect)


## The shader works in pixels of the rect, so it is told the rect's size whenever it changes.
func _fit_scope_mask(rect: ColorRect) -> void:
	if _scope_material != null and is_instance_valid(rect):
		_scope_material.set_shader_parameter("rect_px", rect.size)


func _hide_scope_mask() -> void:
	_release_layer(_scope_mask)
	_scope_mask = null
	_scope_material = null


# --- The row and the seams of BeamWeapon --------------------------------------------------------------------


## The row into typed fields, in the units the code runs in (the keys above; the auto-aim angles are the
## elevation limits, `WP/shaft/Hora.as:181`).
func _read_stats() -> void:
	_max_energy = _extra(KEY_MAX_ENERGY)
	_charge_rate = _extra(KEY_CHARGE_RATE)
	_discharge_rate = _extra(KEY_DISCHARGE_RATE)
	_fast_shot_energy = _extra(KEY_FAST_SHOT_ENERGY)
	_min_aimed_shot_energy = _extra(KEY_MIN_AIMED_SHOT_ENERGY)
	_aiming_impact = _extra(KEY_AIMING_IMPACT)
	_elevation_max = stats.aim_angle_up
	_elevation_min = -stats.aim_angle_down
	_elevation_speed_max = _extra(KEY_VERTICAL_TARGETING_SPEED)
	_elevation_acceleration = _extra(KEY_HORIZONTAL_TARGETING_SPEED)
	_horizontal_targeting_speed = _extra(KEY_HORIZONTAL_TARGETING_SPEED)
	_targeting_acceleration = _extra(KEY_TARGETING_ACCELERATION)
	_transition_ms = _extra(KEY_TARGETING_TRANSITION_TIME)
	_after_shot_pause_ms = int(_extra(KEY_AFTER_SHOT_PAUSE))
	_rotation_k_min = float(stats.extras.get(KEY_ROTATION_COEFF_KMIN, 1.0))
	_rotation_t1 = float(stats.extras.get(KEY_ROTATION_COEFF_T1, 0.0))
	_rotation_t2 = float(stats.extras.get(KEY_ROTATION_COEFF_T2, 1.0))
	_initial_fov_deg = rad_to_deg(float(stats.extras.get(KEY_INITIAL_FOV, RSC_INITIAL_FOV_RAD)))
	_minimum_fov_deg = rad_to_deg(float(stats.extras.get(KEY_MINIMUM_FOV, RSC_MINIMUM_FOV_RAD)))
	_aim_fov_deg = _minimum_fov_deg
	_scope_release_fov = vertical_fov_of_diagonal(_initial_fov_deg, 16.0 / 9.0)
	_aim_max_damage = _extra(KEY_AIM_MAX_DAMAGE)


## One number out of [member WeaponStats.extras], 0 for a key the row lacks — [WeaponCatalog] has already said so once.
func _extra(key: String) -> float:
	return float(stats.extras.get(key, 0.0))


## No charge: RSC's shaft has none ([method WeaponStats.charge_ms] is the railgun's alone). [BeamWeapon]'s countdown
## never starts.
func _charge_ms() -> int:
	return 0


## Shaft's lines stop at their first tank: the quick shot's caster is `Dapynoc` (`TG/Tirufyne.as:15`).
func _pierces() -> bool:
	return false


## No pierce: one target per shot (`TG/Tirufyne.as:12-16`; `WP/shaft/Hora.as:500-542`).
func pierce_coeff() -> float:
	return 0.0


## Shaft recoils with its COMMON impact, not its kickback: `WeaponForces(aimingImpact × 5e6, impactForce × 5e6)` puts
## `impactForce` in the recoil slot (`WP/shaft/Fofewago.as:185`), which `dimiled` applies at the muzzle
## (`WP/shaft/Hora.as:655-661`). The row's `kickback` (the wire fallback 1.4043, P-PHYS) is unused.
func recoil_coeff() -> float:
	return stats.impact_coeff


## The four sounds, all one level above the modification folders (`turret/shaft/`): `shot` and
## `explosion` are one file (`resourceSound.json:185-186`, `:197-198`), `zoomMode` (`:189-190`) and
## `targetingSound` (`:193-194`) their own. Anything else is the shot.
func _sound_path(event: String = "shot") -> String:
	match event:
		"zoomMode":
			return "turret/%s/%s" % [stats.asset_id, ZOOM_MODE_SOUND_FILE]
		"targetingSound":
			return "turret/%s/%s" % [stats.asset_id, TARGETING_SOUND_FILE]
		_:
			return "turret/%s/%s" % [stats.asset_id, SHOT_SOUND_FILE]


## The crater picture's file name under [constant RSC_ART_DIR] — RSC's `hitMarkTexture` (it was
## `[Embed(source="ShaftModel_decal.png")]`, shaft/ShaftModel_decal.as:6, in the TankiVerse client).
func _decal_path() -> String:
	return DECAL_FILE


## The scope camera's VERTICAL FOV at [param now_ms], degrees: RSC's diagonal FOV closing from `initial_fov` to
## `minimum_fov` as the pool drains (`O/gitepy/Mafew.as:145-147`), turned into the vertical one for this viewport's shape.
func scope_fov(now_ms: int) -> float:
	var charge: float = 1.0 - energy_at(now_ms) / maxf(_max_energy, 0.001)
	var diagonal: float = lerpf(_initial_fov_deg, _minimum_fov_deg, clampf(charge, 0.0, 1.0))
	return vertical_fov_of_diagonal(diagonal, _viewport_aspect())


## The vertical FOV of a picture [param aspect] (width / height) wide whose DIAGONAL field is [param diagonal_deg]:
## `tan(vertical / 2) = tan(diagonal / 2) × height / diagonal = tan(diagonal / 2) / sqrt(1 + aspect²)`. At 16:9 RSC's
## 40° → 23° is 20.2° → 11.4° vertical, 3.4× → 6.0× the follow camera's 61.93°.
static func vertical_fov_of_diagonal(diagonal_deg: float, aspect: float) -> float:
	var half_tan: float = tan(deg_to_rad(diagonal_deg) * 0.5) / sqrt(1.0 + aspect * aspect)
	return rad_to_deg(2.0 * atan(half_tan))


## The shape of the picture the scope camera draws into: the viewport this weapon is in, 16:9 when it is in none.
func _viewport_aspect() -> float:
	var viewport: Viewport = get_viewport() if is_inside_tree() else null
	if viewport == null:
		return 16.0 / 9.0
	var size: Vector2 = viewport.get_visible_rect().size
	return size.x / maxf(size.y, 1.0)

func scope_active() -> bool:
	return _aim_state == AimState.ZOOM_IN or _aim_state == AimState.AIMING


## Whether the last shot was the aimed one (`Hora.gadotity`) rather than a quick one (`Hora.hawapule` — a tap, or a
## release during the 500 ms ACTIVATION, `O/fonu/Fepiwe.as`). Valid from [signal Weapon.shot_fired] on, which is where
## [BattleScreen] and the bot bridge read it for the `aimed` of `battle.shot` and `battle.hit`: the server's aim clock
## starts with the scope ([method scope_active] is true through ACTIVATION), so without this word a quick shot released
## inside the activation was scored as an aimed one (docs/RSC_PORT_SPEC.md §4.9).
func last_shot_aimed() -> bool:
	return _shot_kind == ShotKind.AIMED
