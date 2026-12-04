class_name PlayerTank
extends RigidBody3D
## The local player's tank (docs/PHYSICS_SPEC.md): a [RigidBody3D] with [member custom_integrator]
## driven by ten raycast suspension wheels, five per track. Everything the tank does happens in
## [method _integrate_forces]; nothing is scripted or tweened.
##
## Per step, in the order of PHYSICS_SPEC §2: limit the previous step's hull-up speed (the original's
## post-collision pass, and conditional — free flight is exempt), ramp the speed and turn caps,
## raycast the ten wheels — at the map and at other active tanks' boxes, so a tank can stand on and ride another
## (docs/RSC_PORT_SPEC.md §6) — and push at their ray origins with a spring + damper, and — while at
## least one wheel is on the ground — cancel the tangential part of gravity, bleed the sideways
## velocity, apply the drive force and write the yaw rate about the hull's own up axis, all three relative to the
## surface the wheels stand on (zero on the map). Then the velocity clamps, the tank-versus-tank contacts and the
## turret. In the air there is no throttle, no steering and no lateral grip.
##
## Axes: the original is Z-up with +Y forward, this project is Y-up with -Z forward, so every `.z`
## test on a surface normal over there is a `.y` test here. Forward is `-basis.z`, right `basis.x`,
## up `basis.y`.
##
## Constants are per second; the two genuinely per-tick quantities of the original (the 0.997
## velocity damping and the vertical-speed rise limit) are converted with `dt / 0.033`.
##
## Input: nothing here is a key code. Throttle, steer, turret, centre-turret, fire and the two camera
## actions are all read from the input map by the action names of [InputBindings]
## (docs/CONTROLS_SPEC.md §2), which owns the table, the defaults and the player's own rebinds — so
## the shipped W/S, A/D, Z/X, C, space / left mouse button and Q/E are only *defaults*, and a rebind
## made in Settings reaches a running battle with no restart. The keys are polled; the mouse button
## is taken as an event in _unhandled_input(), so a click the battle HUD consumed (a supply slot, a
## top-bar button) does not also fire. Tools drive it without a keyboard through
## set_input_override() / clear_input_override(), and freeze it with `set_physics_process(false)` —
## the integrator then holds it still.
##
## The camera height (CONTROLS_SPEC §1) is read the same way, through
## InputBindings.ACTION_CAMERA_UP / ACTION_CAMERA_DOWN, every idle frame. Holding one
## walks the reference height/distance curve at CAMERA_HEIGHT_RATE units/s; the angle is persisted in SettingsStore (once per
## gesture, not per frame) and survives respawn, leaving a battle and every map, because nothing in
## setup(), spawn_at(), teleport_to() or the respawn touches it. Tools move it without a key through
## set_camera_input_override() / clear_camera_input_override().
##
## [b]Mouse control[/b] (docs/CONTROLS_SPEC.md §3; the owner's "mouse control from TankiVerse", with the
## battle behaviour of the decompiled original, client-to-original). [BattleMouseControl] owns the
## capture and hands this tank what the original's listeners got: [method on_mouse_lock] (the
## MouseLockListener half of LocalTurretController), [method on_mouse_relative] (its
## MouseMovementListener half and FollowCameraController's vertical look), [method set_look_around]
## (the right button's LOOK_AROUND), [method add_camera_wheel] (FollowCameraController.onMouseWheel),
## [method exit_mouse_look] (a keyboard turret key) and [member mouse_shot_held] (the left button's
## SHOT). While mouse look is on, the turret turns toward a WORLD yaw at its own speed and acceleration
## — Turret.as's TARGET_ANGLE_WORLD, not TankiVerse's hull-speed copy — so it holds its aim while the
## hull turns under it, and the camera looks along the mouse's flat direction (Tank.getCameraParams).
## The camera — and only the camera — leaves the original there: it IS that direction on every rendered
## frame, where the original chased it at FollowCameraController.getAngularSpeed's faster gain (the
## owner's request of 2026-10-13, CONTROLS_SPEC §3.4; [method _apply_camera_arm]). With mouse control
## off (the default) none of it runs and the tank answers the keyboard exactly as before.
##
## The model comes from TankModel.build() — the same call, the same cached meshes and the same cached
## materials the garage preview uses — and its two track surfaces are advanced every physics step
## by RSC's tread animation, each tread at its ground speed or eased toward what the controls ask of it
## ([method _advance_tracks]; `TracksAnimator.as`), and drawn every rendered frame,
## interpolated like the hull ([method _draw_track_scroll]), through a per-instance shader
## parameter, so a tank on the map still shares one material with every other tank.
##
## Besides the physics it carries the three pieces of state the battle HUD draws
## (BATTLE_HUD_SPEC §2): health, the reload cycle and the supply speed boost. None of them touches
## the integrator — the boost only writes the ramp's *target*, which is how the original's supplies
## worked — so a HUD can be built on the signals below without knowing anything about the model.
##
## [b]Combat[/b] (docs/PROTOCOL.md). Health is the SERVER's: `battle.damaged` and `battle.healed`
## land in [method set_health], `battle.killed` in [method apply_death], and the knockback that comes
## with a hit in [method apply_server_knockback]. What a weapon hits is not this body but its HitVolume
## ([method get_hit_volume], on [constant TANK_HIT_LAYER] while [method is_solid_tank]): RSC's tank box and the
## turret's `Box*` helpers, which turn with the turret; [method tank_of] resolves a collider to its tank and
## [method weapon_ray_exclude] keeps a tank's own weapon off both bodies. [method apply_damage] is the other door and it is the
## OFFLINE one — the dev checks and the local preview, where nothing is on the wire to ask. A dead
## tank answers no input, fires nothing and takes no further damage until the respawn clock
## ([constant DEFAULT_RESPAWN_SECONDS]) or server respawn puts it back at full health. The kill sound, the tank
## explosion and the wreck follow RSC's delayed death effect (AS/obfuscation/fafiqu/Nyf.as; tank_death_effect.gd).
##
## [b]Respawn[/b] (docs/BATTLE_LIFECYCLE.md "Respawn"; owner decision r11 of 2026-10-18: RSC's timeline). Online the
## server owns every step: the camera holds on the death, `battle.spawn.prepare` flies it to the next spawn
## ([method prepare_spawn]), `battle.respawned` puts the tank down as a phantom with its centre of mass
## [constant RESPAWN_LIFT] above the point ([method apply_server_respawn]), and the server's own `battle.activated`,
## [constant ACTIVATION_DELAY_SECONDS] later whatever the phantom overlaps, makes it a normal tank ([method activate];
## `K/commands/handlers/BattleHandler.kt:170-171` — the client asks for nothing, RSC's `activate_tank` has no server
## handler, `K/commands/CommandName.kt:220`). Before its first spawn, and after a round restart, it is off the field
## ([method remove_from_field]). Offline the same sequence runs on the tank's own clocks.
##
## [b]Three seams the weapons publish and this script applies[/b], each with a neutral default so a
## turret that does not use one costs nothing: [method set_turret_rate_multiplier] (vulcan's
## `weaponTurnDecelerationCoeff` while spun up), [method set_chassis_locked] (shaft's aimed mode —
## no throttle, no steer, the turret still turns) and [method set_movement_multiplier] (what a
## freeze victim gets). All three end with the tank's life and with every respawn.

# --- Battle HUD (BATTLE_HUD_SPEC §2) -----------------------------------------------------------

## The tank's health changed: a new hull was set up, the tank respawned, a repair kit was used or a
## server-sent value arrived. Carries both numbers so a bar can be redrawn from this alone.
signal health_changed(current_health: float, max_health: float)
## A shot was fired and the reload cycle started; [param seconds] is the equipped turret's own
## reload time, the time [method get_reload_progress] takes to walk from 0 to 1.
signal reload_started(seconds: float)
## The reload cycle finished and the weapon is ready ([method get_reload_progress] reads 1).
signal reload_ready()
## A supply speed boost started or ran out. [param seconds_left] is its remaining duration (0 when
## it just ended). The caps themselves still ramp toward their new target, they do not jump.
signal speed_boost_changed(active: bool, seconds_left: float)

# --- Combat (docs/PROTOCOL.md "battle.damaged" / "battle.killed") ------------------------------

## The tank died: health reached 0, or the server's `battle.killed` arrived. [param killer_id] is
## the player id the kill is credited to and "" for a suicide or a fall (the wire sends null there,
## PROTOCOL.md). [param respawn_seconds] is how long [method is_alive] stays false — the clock
## [method get_respawn_seconds_left] counts down.
##
## The tank owns its explosion, wreck and death camera; the screen owns the HUD and wire events.
signal died(killer_id: String, respawn_seconds: float)
## The respawn clock ran out: the tank is back on its spawn at full health with its weapon reset.
## [signal health_changed] has already carried the new number, so a bar needs only that one.
signal respawned()
## Falling is a death request in network battles; the server owns its score and respawn.
signal kill_height_reached()
## The phantom ("newcome") state began ([param active] true, [param seconds_left] until the server's activation is due —
## online a display clock, offline the tank's own) or ended (false, 0). The name is the pre-port one;
## docs/BATTLE_LIFECYCLE.md "Respawn".
signal spawn_protection_changed(active: bool, seconds_left: float)
## The phantom became a normal tank ([method activate]; `TankEvent.ACTIVATED`, TankModel.as:613-629): online on the
## server's `battle.activated`, offline when its own clock runs out.
signal activated()
## The fire action's own edge, as [method _read_fire_input] took it from the player: true on the
## press, false on the release. It exists because the release is a **wire** event — `battle.shot.stop`
## for the four held-fire turrets (PROTOCOL.md) — and [method Weapon.deactivate] is a call, not a
## signal, so the battle screen has nothing else to listen to. Only a genuine player release is
## announced: the `notify = false` deactivations (a death, a top-bar dialog taking the controls) are
## local bookkeeping and stay
## silent, exactly as the parameter's own meaning says.
signal fire_trigger_changed(pressed: bool)

# --- Suspension (PHYSICS_SPEC §2 "Wheels"; docs/RSC_PORT_SPEC.md §5.2) --------------------------
#
# `AS/` below is the decompiled RSC client (docs/RSC_PORT_SPEC.md §0.1, `rsc_decompiled2\full_as\scripts\`); its world
# unit is the centimetre, so its lengths are ×0.01 here (spec §1.1).

## `pehehi = 5` rays per track (`AS/alternativa/tanks/battle/objects/tank/Nun.as:8`; `AS/obfuscation/zuhelo/Havyra.as:69`).
const WHEELS_PER_TRACK: int = 5
const WHEEL_COUNT: int = 10
## Ray length and rest ride height, metres: `qagipi = 50` and `hopatyf = 25` (`AS/obfuscation/zuhelo/Karysud.as:6-8`).
const SUSPENSION_RAY_LENGTH: float = 0.50
const SUSPENSION_REST_LENGTH: float = 0.25
## The wheel line sits this far above the hull's bottom (the hull's origin is at ground level): `nicukuro = 10`
## (`Nun.as:6`; `Havyra.as:76-77`, `−0.5·meshZ + 10` from the centre of mass, i.e. 10 above the tank-box bottom).
const WHEEL_LINE_HEIGHT: float = 0.10
## How far the body's origin rides over the ground once the suspension has settled
## (0.25 − 0.10 = 0.15 m). Presentation only: the hull model hangs by exactly this much so its
## tracks touch the floor, and the collision box starts at the origin, so the tracks — which the ten
## rays already are — are the only part of the hull that is not in the box.
const TRACK_CLEARANCE: float = SUSPENSION_REST_LENGTH - WHEEL_LINE_HEIGHT
## Track centres are this far inside the hull's sides together: `_local_4 = meshWidth − 40` and the tracks at
## `±0.5·_local_4` (`Havyra.as:75-77`) — with NO minimum (O-C7, docs/RSC_PORT_SPEC.md §8.1: the 0.30 m floor this port
## had is gone; no shipped hull is narrow enough to have reached it).
const TRACK_INSET: float = 0.40
## The five wheels of a track are spread over this fraction of the hull length: `meshLength · 0.8` (`Havyra.as:74`),
## rays at +0.4 L … −0.4 L (`AS/obfuscation/zuhelo/Halibukyd.as:41-44`).
const WHEEL_SPAN_FACTOR: float = 0.8
## cos 60°: a wheel counts as grounded only while its hit normal is within 60° of world up — `normal.z > ferecojih`
## (`AS/obfuscation/zuhelo/Tezy.as:78-81`; `Nun.as:10-12`, `cos(π/3)`), whatever the ray hit: the map or another tank's
## box (spec §6.1 item 1). The soaring probe ([method _is_soaring]) uses the same constant.
const GROUND_NORMAL_MIN_DOT: float = 0.5
## 60° — past this a wheel is ignored and the drive force is gone (`Havyra.as:282`, `:445`).
const GROUND_NORMAL_MAX_ANGLE: float = PI / 3.0
## 45° — full traction up to here, fading linearly to 0 at GROUND_NORMAL_MAX_ANGLE (`Havyra.as:190-203`, `:281`, `:448-451`).
const TRACTION_FULL_ANGLE: float = PI / 4.0
## cos 45°: the anti-creep force only runs while the hull is this close to level (`Math.SQRT1_2`, `Havyra.as:477-478`).
const LEVEL_MIN_DOT: float = 0.7071067811865476
## At least this many wheels of one track must be down for the anti-creep force (`gavime >> 1` = 5 >> 1, `Havyra.as:471`).
const ANTI_CREEP_MIN_WHEELS: int = 2
## Map geometry (PlayerTank itself is layer 2, so the wheel rays never see the tank's own body). Other tanks are not in
## this mask: a wheel finds an ACTIVE tank's box analytically ([method TankContact.raycast_box]) as RSC's
## `TanksCollisionDetector.raycast` tests the static tree and every tank body (`AS/obfuscation/kyre/TanksCollisionDetector.as:256-281`,
## `:438-526`; spec §6.2 R1) — see [method _update_wheels].
const RAY_COLLISION_MASK: int = 1
## `|r|² > 1` source units² (`Havyra.as:410`), m²: a wheel whose hit lies closer than 1 cm to the hits' centroid adds
## nothing to the surface's angular velocity ([method _update_wheels]).
const SURFACE_ARM_MIN_SQUARED: float = 0.0001

# --- Drive (PHYSICS_SPEC §2 "Drive", "Steering", "Clamps") ------------------------------------

## Gravity in m/s² for a battle whose map names none — `visual.gravity: 1000` × 0.01
## (PHYSICS_SPEC §1). It is only the fallback: the live value is [member _gravity], which the map
## writes through [method set_gravity], because the original takes the scene gravity from the battle
## (TankPhysicsScene.as:22) and re-reads it every tick (TrackedChassis.as:124-128, :455-479).
const DEFAULT_GRAVITY: float = 10.0
## `force = dv/dt · mass · (n + 0.21 · (20 − n)) / 10` — the literal formula, magic constant
## included: 1.21 × with all ten wheels down (`Havyra.as:277-279`).
const TRACTION_TERM: float = 0.21
const TRACTION_REFERENCE: float = 20.0
const TRACTION_DIVISOR: float = 10.0
## The drive never asks for less than this (m/s²) once past half the **nominal** top speed — the
## hull's own `speed`, not the ramped cap (PHYSICS_SPEC §2 "Drive"; RSC tests against the smoother's
## target `vur()`, while the clamp and the taper below it use the ramped value): `jen = 400` cm/s²
## (`Havyra.as:15`, `:272-276`).
const DRIVE_MIN_ACCELERATION: float = 4.0
## Dead zone of the sign used with DRIVE_MIN_ACCELERATION: `numberSign(x, 0.1)` cm/s² (`Havyra.as:275`;
## `AS/alternativa/tanks/utils/MathUtils.as:114-125`).
const DRIVE_SIGN_EPSILON: float = 0.001
## RSC steps at 33 ms (`rasomil = 33`, `lup = 0.033`, `AS/alternativa/tanks/battle/BattleRunner.as:28,30`); the two
## per-tick quantities below are scaled by `dt / 0.033` (O-C8: this port keeps its 60 Hz step).
const REFERENCE_STEP: float = 0.033
## `linearDamping = rotationalDamping = 0.997` per step (`AS/alternativa/physics/Body.as:17,19`).
const VELOCITY_DAMPING: float = 0.997
## `MAX_SPEED_Z = 1500` cm/s (`Body.as:21`, applied `:383-386`).
const MAX_VERTICAL_SPEED: float = 15.0
## Metres per second of rise allowed per REFERENCE_STEP: `maxZSpeedDelta` 600 cm/s (`Body.as:69`, `:387-390`).
const MAX_VERTICAL_SPEED_RISE: float = 6.0
## `minZAcceleration` −1100 cm/s² (`Body.as:71`, `:371-374`).
const MIN_VERTICAL_ACCELERATION: float = -11.0
## `|ω|` ≤ 10 rad/s (`Body.as:411-414`).
const MAX_ANGULAR_SPEED: float = 10.0
## Caps ramp, they do not jump (m/s² and rad/s²): the speed smoother `Myba(100, 1000)` cm/s² and the turn smoother
## `Myba(0.3, 10)` rad/s² (`AS/alternativa/tanks/battle/objects/tank/Tank.as:244-245`; `Myba.as:32-54`).
const SPEED_CAP_RISE: float = 1.0
const SPEED_CAP_FALL: float = 10.0
const TURN_CAP_RISE: float = 0.3
const TURN_CAP_FALL: float = 10.0
## ASSUMPTION — a technical bound, not a game value (audit finding C3): how far past the hull's own diagonal a hit's
## point may lie from the centre of mass before [method apply_weapon_hit] clamps its lever arm. The point of a
## `battle.damaged` is the shooter's word, relayed by the server after only a finite check. The one genuine reach beyond
## the hull is thunder's splash sphere: 12 m on every modification (RSC `splashDamageRadius`, `SD:254,272,685,703` — the
## sphere the server re-checks, `TurretSplash.RadiusM`).
const HIT_SPLASH_REACH: float = 12.0

## Original Tanki traction: use each hull's sideAcceleration without an arcade grip multiplier.
## Fast/light hulls retain momentum through a tight turn; heavy hulls shed lateral speed faster.
## A multiplier above 1 erases that distinction: at 2.5 every hull turns on rails.
const LATERAL_GRIP: float = 1.0

# --- Post-collision hull-up limiter (PHYSICS_SPEC §2 "Hull-up limiter") ------------------------

## `MAX_UP_VELOCITY = 200` source units/s × 0.01 (`nycatamy = 200`, `AS/obfuscation/kyre/Ziki.as:17`, used `:124`):
## the ceiling on the speed along the **oriented hull up axis**, and only while the gate of `Ziki.as:122` holds. It
## is not a world-up clamp and it is not unconditional — in genuine free flight the whole pass is
## skipped and nothing here touches the velocity.
const MAX_UP_VELOCITY: float = 2.0
## `Ziki.as:113-120`: an up axis tipped this far past horizontal — or exactly this flat while
## the hull is moving *down* it — flips the limiter into the opposite hemisphere, so an overturned
## tank is still limited away from whatever it is lying on rather than into it.
const HULL_UP_FLIP_DOT: float = 0.1
## `12.5` source units × 0.01 (`AS/obfuscation/kyre/Kysusufyk.as:18`). The probe box is the hull box
## grown by this much of **half**-height (`Kysusufyk.as:32-40`) and then swept the same distance
## down the hull's own up axis (`Kysusufyk.as:69-78`), so its top stays on the hull box's top and
## its bottom reaches 2 × 0.125 = 0.25 m below the hull box's bottom.
const SOARING_PROBE_DEPTH: float = 0.125
## How many contact pairs the soaring probe reads: the bound on the work (RSC reads every contact,
## `AS/obfuscation/kyre/Kysusufyk.as:42-63`). ASSUMPTION A-P5: a probe that meets more static faces is deep in the map.
const SOARING_MAX_CONTACTS: int = 32
## A pair this close is touching, not penetrating: no `ShapeContact` (as `get_rest_info` gave none before).
const SOARING_MIN_DEPTH_SQUARED: float = 1e-8

# --- Hull collision geometry (PHYSICS_SPEC §3 "Hull collision geometry") ----------------------

## `_loc14_` of CollisionBoxesBuilder.as:29. The source's two central boxes stop this fraction of the
## way out to each end, and the two inclined plates below cover the remaining 18 % of the half
## length — each plate's vertical diagonal stands exactly at ±0.82 · half-length.
const CHAMFER_LENGTH_RATIO: float = 0.82
## CollisionBoxesBuilder.as:26 lays the plates out inside a body 10 source units shorter than the
## collision height (`param2 - 10` × 0.01 m), which is why a plate's top corner sits 0.10 m under the
## hull's top rather than on it.
const CHAMFER_HEIGHT_INSET: float = 0.10
## The tolerance `MathUtils.numbersEqual(_loc30_, _loc26_, 0.00001)` is called with at
## CollisionBoxesBuilder.as:43 — a plain `|a − b| < ε` (MathUtils.as:128-136).
const CHAMFER_EPSILON: float = 0.00001
## `_arg_2 * 3 / 4` of CollisionBoxesBuilder.as:73 and :78: each of the two central boxes is this
## fraction of the collision height tall — the lower one from the belly up, the upper one from the top
## down — so between them they cover the whole height and overlap through its middle half.
const CENTRAL_BOX_HEIGHT_RATIO: float = 0.75

# --- Defaults (hunter M0 / smoky M0) — only until setup() hands over the catalog's stats ---------------------------
#
# The hull numbers are RSC hunter M0's `physics` block (`H/hunter.json:47-57`, docs/RSC_PORT_SPEC.md §5.1; the same row
# GarageCatalog.Rsc.g.cs publishes), in the catalog's units: m/s, m/s², degrees (the RSC radians × 180/π, as
# GarageCatalog.RscHull converts them), N per m/s and kg.

## `speed` 8 (`H/hunter.json:48`).
const DEFAULT_MAX_SPEED: float = 8.0
## `acceleration` 9.09, `reverseAcceleration` 11.74, `sideAcceleration` 7.74 (`H/hunter.json:50-52`).
const DEFAULT_ACCELERATION: float = 9.09
const DEFAULT_REVERSE_ACCELERATION: float = 11.74
const DEFAULT_SIDE_ACCELERATION: float = 7.74
## `turnSpeed` 1.32296 rad/s, `turnAcceleration` 2.246239 rad/s², `reverseTurnAcceleration` 3.657687 rad/s²
## (`H/hunter.json:49,53,54`), in degrees.
const DEFAULT_TURN_SPEED: float = 75.80000727589353
const DEFAULT_TURN_ACCELERATION: float = 128.6999972889527
const DEFAULT_REVERSE_TURN_ACCELERATION: float = 209.5700106911337
## `damping` 1500 (`H/hunter.json:55`). (RSC's own constructor default, 1250 `Karysud.as:12`, is never used: every
## tank is built with its hull's value, `TankModel.as:1421`.)
const DEFAULT_DAMPING: float = 1500.0
## `mass` 1761 kg (`H/hunter.json:56`).
const DEFAULT_MASS: float = 1761.0
## smoky M0's `physics.turretRotationSpeed` 1.2479104151759457 rad/s and `turretTurnAcceleration` 2.3216369710028575
## rad/s² (`W/smoky.json:63-64`, docs/RSC_PORT_SPEC.md §2.1), in the degrees the catalog publishes: 71.5°/s, 133.02°/s².
const DEFAULT_TURRET_TURN_SPEED: float = 71.5
const DEFAULT_TURRET_TURN_ACCELERATION: float = 133.02000000000004
## A defensive default for the max health until the hull stats say otherwise (BATTLE_HUD_SPEC §3). Not RSC (hunter M0's
## `maxHealth` is 1500, `H/hunter.json:19`); kept only as the stand-in for a tank set up with no stats at all
## (docs/RSC_PORT_SPEC.md §5.1, beside `CombatService.FallbackMaxHealth`).
const DEFAULT_ARMOR: float = 200.0
## smoky M0's `reloadSeconds` — the reload cycle's length until the turret stats say otherwise: RSC shots-data
## `reload` 1848 ms (`SD:662`, docs/RSC_PORT_SPEC.md §2.1; the row GarageCatalog.Rsc.g.cs publishes).
const DEFAULT_RELOAD_SECONDS: float = 1.848
## Where a shot starts when the turret model (and its `muzzle01` marker) is not on this machine,
## %TurretRoot-local metres: out in front of and above the turret pivot, so a weapon still fires
## from somewhere sensible on a fallback tank. Real turrets override it from their own marker
## (docs/TANK_MODELS.md §1), which is what [method get_muzzle_local] hands out.
const FALLBACK_MUZZLE_LOCAL: Vector3 = Vector3(0.0, 0.6, -1.6)
## hunter's measured hull box (TANK_MODELS.md §3), used until setup() reports the real one.
const DEFAULT_HULL_LENGTH: float = 5.24
const DEFAULT_HULL_WIDTH: float = 3.30
const DEFAULT_HULL_HEIGHT: float = 1.485

# --- Presentation -----------------------------------------------------------------------------

## The camera height a player who has never touched the camera keys gets: the angle the battle
## shipped with, so nothing moves under anyone who does not ask for it.
const CAMERA_PITCH_DEGREES: float = -24.673670300327323
## RSC's tread animation ([method _advance_tracks]; `AS/alternativa/tanks/battle/objects/tank/tankskin/TracksAnimator.as`,
## cm → m): above 80 cm/s a grounded tread follows the ground (`0.8 * wononos`, :107-111), and 100 cm/s is what a
## blocked tread is eased toward per unit of control (`wononos = 100`, :15, :72).
const TREAD_FOLLOW_SPEED: float = 0.8
const TREAD_BLOCKED_SPEED: float = 1.0
## `MathUtils.numberSign(v, 1)` (TracksAnimator.as:110; `AS/alternativa/tanks/utils/MathUtils.as:114-125`): a tread
## rolling slower than 1 cm/s has no direction.
const TREAD_SIGN_DEADBAND: float = 0.01

# --- Camera height (CONTROLS_SPEC §1) ----------------------------------------------------------

## The two input-map actions the height listens to are [InputBindings]' own
## `ACTION_CAMERA_UP` / `ACTION_CAMERA_DOWN` — this script keeps no action name of its own, so there
## is exactly one place where the camera's actions are spelled (the table of CONTROLS_SPEC §2). They
## are read by name through the input map and never as a physical key, so the Controls page owns the
## binding and a rebind applies to the running battle at once.
##
## Nominal LOOK pitch at the ends of ProTLVK's recovered Bézier path.
## Eye-to-pivot elevation is ten degrees steeper, framing the tank below centre.
const CAMERA_PITCH_HIGH_DEGREES: float = -66.24632068044133
const CAMERA_PITCH_LOW_DEGREES: float = -4.898695434400302
const CAMERA_HEIGHT_RATE: float = 0.7
## Spawn markers sit on the ground and the hull's origin rides SUSPENSION_REST_LENGTH −
## WHEEL_LINE_HEIGHT (0.15 m) above it, so this is the rest height plus a little slack for a marker
## sunk into the floor. Keep it near the rest height: a bigger drop makes a soft hull (wasp) ring
## for seconds after every spawn.
## How long the vulcan's burn takes to build to a full fire, and to cool back down, seconds. The original
## walks its colour transform at `colorTranformPercentSpeed = 0.4` toward the server's 0.5
## (TankSkin.as:51, :308-336; `change_temperature_tank <id> 0.5`, VulcanModel.java:66), 1.25 s either
## way. OWNER-DIRECTED (2026-09-22): "the heating should be relatively slow, and the cooldown the same" —
## at 1.25 s the burn read as a colour switching on. Linear on the heat; the look eases on top of it
## (TankBurnEffect.levels_for, tank_burn.gdshaderinc).
const BURN_HEAT_SECONDS: float = 4.5
const BURN_COOL_SECONDS: float = 5.0
## RSC's temperature colour transform (AS/alternativa/tanks/battle/objects/tank/tankskin/TankSkin.as:114-115): the hot
## one `filu = ColorTransform(1, 0.75, 0.6, 1, −16, −66, −66)` and the cold one `kacot = ColorTransform(0.8, 1, 1.2, 1,
## 40, 60, 70)`, offsets on the shader's 0..1 scale (Flash's offset / 255, PaintFragmentShader.as:59-63).
const TEMPERATURE_HOT_MULTIPLIER: Vector3 = Vector3(1.0, 0.75, 0.6)
const TEMPERATURE_HOT_OFFSET: Vector3 = Vector3(-16.0, -66.0, -66.0) / 255.0
const TEMPERATURE_COLD_MULTIPLIER: Vector3 = Vector3(0.8, 1.0, 1.2)
const TEMPERATURE_COLD_OFFSET: Vector3 = Vector3(40.0, 60.0, 70.0) / 255.0
## The share of the way to the target the shown transform moves per rendered frame (`nuret(tupic, …, ziry, 0.03)`,
## TankSkin.as:262-267, called every frame by Tank.render, Tank.as:552) at RSC's frame rate (AS/Game.as:42
## `frameRate="60"`); [method _advance_temperature_tint] makes it frame-rate independent.
const TEMPERATURE_EASE_PER_FRAME: float = 0.03
const REFERENCE_FRAME_RATE: float = 60.0
## Below this on every component the shown transform is its target.
const TEMPERATURE_TINT_SNAP: float = 0.00001
## The seat height of an OFFLINE placement (dev tools, the offline preview): spawn markers sit on the ground and the
## hull's origin rides SUSPENSION_REST_LENGTH − WHEEL_LINE_HEIGHT (0.15 m) above it, so this is the rest height plus a
## little slack for a marker sunk into the floor (BATTLE_SPEC.md; not a reference number). A SERVER spawn places the
## tank's centre of mass [constant RESPAWN_LIFT] above the point instead ([method _respawn_placement]).
const SPAWN_LIFT: float = 0.20
## RSC's spawn lift, of the CENTRE OF MASS: the server lifts the spawn point 200 cm (`position.z += 200`,
## `K/battles/BattleTank.kt:266`) and every client sets the body POSITION — its centre of mass — there
## (`TankModel.as:1016-1065` → `gakawa` `:405-416` → `Tank.lymyfedyh`, `Tank.as:900-911`); 200 source units × 0.01.
const RESPAWN_LIFT: float = 2.0
## Respawn when the tank falls this far below the kill height.
const KILL_MARGIN: float = 5.0
## A contact whose normal is flatter than this counts as a wall, not as floor (is_on_wall()).
const WALL_NORMAL_MAX_DOT: float = 0.5
## The upper central box's friction (`AS/alternativa/tanks/battle/objects/tank/Cuqubyci.as:14,85`, `wari =
## PhysicsMaterial(0, 1)`) against the map's 1.0 (`AS/obfuscation/raryzuzif/Wywowema.as:14`; a contact takes the smaller
## of the two, `AS/alternativa/physics/ShapeContact.as:101-106`). ASSUMPTION A-P4: Godot has one friction per body, so
## this is the whole body's for a step whose every map contact was that box's ([method _apply_map_friction]).
const UPPER_BOX_FRICTION: float = 1.0
## Below this speed (m/s) [method get_slip_angle_degrees] reports 0: the angle between a hull axis
## and a velocity that is almost zero is noise.
const SLIP_MIN_SPEED: float = 0.05

# --- Mouse control (docs/CONTROLS_SPEC.md §3; client-to-original, see the class comment) ------------

## `MOUSE_SENS_MUL = 0.0001` (LocalTurretController.as:27): the mouse-look yaw moves
## `−dx × sensitivity × this` radians per pixel of horizontal movement (:128).
const MOUSE_SENS_MUL: float = 0.0001
## `ROTATE_SENS = 0.001` (FollowCameraController.as:46): the camera's height shift moves `dy × this` per
## pixel of vertical movement, clamped to ±1 (:422-429), and adds `shift × 0.1` to the height (:282-290).
const MOUSE_LOOK_SHIFT_SENS: float = 0.001
const MOUSE_LOOK_SHIFT_LIMIT: float = 1.0
## `ANGLE_EPSILON = toRadians(0.5)` (Turret.as:24): a turret this close to its target angle snaps onto
## it and stops (rotateToLocalDirection, :180-204).
const TURRET_TARGET_EPSILON: float = PI / 360.0
## A wheel notch queues `delta × 2` units of camera movement (FollowCameraController.onMouseWheel,
## :431-459), and updateCameraHeight spends one unit per RENDERED frame as a held camera key at
## CAMERA_HEIGHT_RATE (:355-390) — frame-rate dependent in the reference. ASSUMPTION: one unit is
## 1/60 s of camera movement here (the Flash stage's 60 Hz), so a notch moves the camera the same at
## any frame rate.
const MOUSE_WHEEL_UNIT_SECONDS: float = 1.0 / 60.0

# --- Combat (docs/PROTOCOL.md; 00_PORT_SPEC §5.6 "Kills, deaths, score, respawn") ---------------

## How long a dead tank stays dead when nobody says otherwise: RSC's timeline (owner decision r11), the prepare 3 000 ms
## after the kill (the wreck is gone, `TankModel.as:1098`) plus the spawn 4 000 ms after that
## ([constant RESPAWN_SPAWN_DELAY_SECONDS]).
##
## It is a **fallback**, not the authority. The server's `battle.killed` carries `respawnInMs`, and
## that number is what a real death follows: `EventBus.weapon_killed` carries it and the battle
## screen hands it to [method apply_death]. This constant is what a dev tool gets, and what a kill
## message that arrived without the field falls back to. It is the server's own delay
## (`CombatService.RespawnDelayMs` 7 000 = prepare 3 000 + spawn 4 000), so the two agree by construction.
const DEFAULT_RESPAWN_SECONDS: float = 7.0
## How long before the respawn the fly camera starts: its own 3 000 ms (`BattlefieldModel.as:171`, `Pipujic.as:30-32`)
## and the server's `delay(1000)` before the spawn (`K/commands/handlers/BattleHandler.kt:167`; S `RespawnSpawnDelayMs`).
## Online the server's `battle.spawn.prepare` starts it; an offline death starts it on its own clock this long before its
## respawn, so the tools see the same sequence.
const RESPAWN_SPAWN_DELAY_SECONDS: float = 4.0
## How long a freshly spawned tank stays a phantom: RSC's server activates it 3 000 ms after the spawn on its own clock,
## whatever it overlaps (`delay(3000)`; `newTank.activate()`, `K/commands/handlers/BattleHandler.kt:170-171`; S
## `ActivationDelayMs`). `battle.respawned.activationDelayMs` carries the server's number; offline this is the clock.
const ACTIVATION_DELAY_SECONDS: float = 3.0
## Collision layer of the chassis body of an active tank (player_tank.tscn `collision_layer = 2`): bonus, mine and
## objective touches query it. A phantom, a wreck and a tank off the field are on layer 0.
const ACTIVE_TANK_LAYER: int = 2
## The weapon-hit layer (RSC group WEAPON 8, `AS/obfuscation/kyre/Myw.as:12`): every tank's HitVolume, a body of its own
## because Godot gives a body one layer and the chassis body's four map shapes are no weapon target (group STATIC 16,
## `Cuqubyci.as:60-85`; weapons test `group & WEAPON`, `TanksCollisionDetector.as:489-500`).
const TANK_HIT_LAYER: int = 4
## The name of that body, a direct child of the tank ([method get_hit_volume], [method tank_of]).
const HIT_VOLUME_NODE_NAME: StringName = &"HitVolume"
## The scene-tree group every tank is in from [method _ready] on — the local one, every [RemoteTank] and the bot
## worker's alike: the tank registry the RSC sector auto-aim walks ([method WeaponTargetSystem._tanks_around]; RSC
## `O/qejoqa/Nogatomuz.as:39-45` walks the battle's own tank list).
const TANK_GROUP: StringName = &"tanks"
## RSC's death kick, `Nyf.qav` (AS/obfuscation/fafiqu/Nyf.as:63-76): `velocity.z + 500` cm/s (:72) — 500 cm/s ADDED to
## the world-up velocity, × 0.01 (owner decision r5).
const DEATH_KICK_UP_SPEED: float = 5.0
## Nyf.as:73: `angularVelocity.reset(2, 2, 2)` — the world-frame angular velocity SET to (2, 2, 2) rad/s
## (Body.as:114-117, :258-264); source (x, y, z) → Godot (x, z, −y) (docs/PHYSICS_SPEC.md §3).
const DEATH_KICK_ANGULAR_VELOCITY: Vector3 = Vector3(2.0, 2.0, -2.0)
## RSC removes the corpse 3000 ms after the kill (AS/alternativa/tanks/models/tank/TankModel.as:1098,
## `new Nava(getTimer() + 3000, tank)`), counted here from [method apply_death] like [member _death_age].
const CORPSE_SECONDS: float = 3.0
## ...fading its alpha over the last 500 ms (AS/alternativa/tanks/models/tank/spawn/Nava.as:54-63, `(end − now) / 500`;
## [method corpse_alpha]).
const CORPSE_FADE_SECONDS: float = 0.5
## The dead tank's colormap, RSC 97860 (AS/alternativa/tanks/models/tank/TankModel.as:1419), imported by
## tools/import_rsc_tank.gd.
const DEAD_PAINT_PATH: String = "res://assets/rsc_tank/dead.jpg"
## How long after the death the explosion plays and the wreck goes on: RSC's death effect `Nyf` waits
## `tankexpl_goffset`, 110 ms, before it acts (AS/obfuscation/fafiqu/Nyf.as:18, waited out at :43-46).
const DEATH_EFFECT_DELAY: float = 0.11
const DeathEffect: GDScript = preload("res://scenes/battle/tank_death_effect.gd")
const RespawnCameraFlight: GDScript = preload("res://scenes/battle/respawn_camera_flight.gd")

# --- Tank-versus-tank contact (docs/PHYSICS_SPEC.md "Tank-versus-tank contact") ---------------------------------

## The map probe of [method _contact_backed]: the tank box shrunk by this much on every side, metres, so a wall the box
## merely slides along is not "behind" it. ASSUMPTION (the reference needs no probe: its remote bodies collide with the
## static map themselves).
const CONTACT_PROBE_INSET: float = 0.05
## …with its bottom raised this much, metres, so the ground under a tank on a slope or a kerb is never read as a wall.
## ASSUMPTION.
const CONTACT_PROBE_LIFT: float = 0.25
## …swept this far along the push, metres: a box that cannot move this far is backed by the map. ASSUMPTION.
const CONTACT_PROBE_DISTANCE: float = 0.15
## Slack on top of the two tanks' footprint radii in the broad phase of [method _detect_tank_contacts], metres.
## ASSUMPTION (a cost bound: a pair further apart than the sum of their half diagonals cannot touch).
const CONTACT_REACH_MARGIN: float = 0.5
## A `battle.tank.separate` hint about a tank this one's own contact pass saw — or one of its wheels stood on — within
## this many physics ticks is ignored: the local pass is already resolving that pair, and a rider is not to be shoved
## sideways off its carrier ([method apply_separation_hint]). ASSUMPTION (a quarter second at 60 Hz; the reference has
## no server hint at all; the wheel half is ASSUMPTION A-15 of docs/RSC_PORT_SPEC.md §8.2).
const SEPARATION_HINT_BUSY_TICKS: int = 15
## The mass terms of a body a contact may not move (0 kg⁻¹ and a zero inverse inertia).
const ZERO_BASIS: Basis = Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)

@onready var _shape: CollisionShape3D = %Shape
@onready var _visual: Node3D = %Visual
@onready var _hull_root: Node3D = %HullRoot
@onready var _turret_root: Node3D = %TurretRoot
@onready var _camera_arm: Node3D = %CameraArm
@onready var _camera: Camera3D = %Camera

## The two inclined nose/tail chamfer plates of CollisionBoxesBuilder.as:59-72. They are built rather
## than declared in the scene because both their size and their lean follow the hull mesh (see
## [method _apply_chamfer_shapes]), so a hull swap has to rebuild them the way it rebuilds %Shape.
## Null until the first [method _apply_hull_geometry].
var _chamfer_front: CollisionShape3D = null
var _chamfer_rear: CollisionShape3D = null
## What the weapons of the nine RSC turrets hit ([constant TANK_HIT_LAYER], [method _build_hit_volume]): RSC's tank box
## and the turret's boxes on a body of their own, with the shapes of [method _apply_hull_geometry] and
## [method _rebuild_turret_hit_boxes]; [member _turret_hit_local] are the turret boxes in the turret's own frame.
var _hit_volume: StaticBody3D = null
var _hull_hit_shape: CollisionShape3D = null
var _turret_hit_shapes: Array[CollisionShape3D] = []
var _turret_hit_local: Array[Transform3D] = []
## The point the turret boxes turn about, body frame ([method _rebuild_turret_hit_boxes]), and the turret yaw they stand
## at (NAN: not placed yet).
var _turret_hit_pivot: Vector3 = Vector3.ZERO
var _turret_hit_yaw: float = NAN
## The upper of the source's two central boxes (CollisionBoxesBuilder.as:80-86); %Shape is the lower.
## Built for the same reason as the plates: its size follows the hull, so a hull swap rebuilds it.
var _central_upper: CollisionShape3D = null

## False while a top-bar dialog is open over the battle (BattleScreen._set_dialog_open: Settings, a
## placeholder, the leave confirmation): keyboard input is ignored (an override still applies).
var controls_enabled: bool = true
## m/s, the **target** of the speed cap's ramp: the hull's `speed` stat, times a supply boost while
## one is running. The cap itself is [method get_speed_cap] and ramps toward this.
var max_speed: float = DEFAULT_MAX_SPEED
## °/s, the **target** of the yaw-rate cap's ramp — the turn half of [member max_speed].
var turn_speed: float = DEFAULT_TURN_SPEED

## Hull stats in the units the physics uses (m/s², rad/s, rad/s², N per m/s).
var _acceleration: float = DEFAULT_ACCELERATION
var _reverse_acceleration: float = DEFAULT_REVERSE_ACCELERATION
var _side_acceleration: float = DEFAULT_SIDE_ACCELERATION
var _turn_rate: float = deg_to_rad(DEFAULT_TURN_SPEED)
var _turn_acceleration: float = deg_to_rad(DEFAULT_TURN_ACCELERATION)
var _reverse_turn_acceleration: float = deg_to_rad(DEFAULT_REVERSE_TURN_ACCELERATION)
var _damping: float = DEFAULT_DAMPING
var _turret_turn_rate: float = deg_to_rad(DEFAULT_TURRET_TURN_SPEED)
var _turret_turn_acceleration: float = deg_to_rad(DEFAULT_TURRET_TURN_ACCELERATION)

## Ramped caps (m/s and rad/s); spawning snaps them to max_speed / _turn_rate.
var _speed_cap: float = DEFAULT_MAX_SPEED
var _turn_cap: float = deg_to_rad(DEFAULT_TURN_SPEED)

## The hull's own `speed` / `turnSpeed`, before any supply boost — the ramp targets above are these
## times the boost factors while [member _boost_left] is running.
var _base_max_speed: float = DEFAULT_MAX_SPEED
var _base_turn_speed: float = DEFAULT_TURN_SPEED
var _boost_speed_factor: float = 1.0
var _boost_turn_factor: float = 1.0
var _boost_left: float = 0.0
## The running boost was applied immediate (a nitro): its end snaps the caps back down too ([method apply_speed_boost]).
var _boost_immediate: bool = false

## Health (BATTLE_HUD_SPEC §2 "Bottom centre"); the maximum is the hull's `armor` stat.
var _max_health: float = DEFAULT_ARMOR
var _health: float = DEFAULT_ARMOR
## The death state (docs/PROTOCOL.md "battle.killed"). While it is true the tank answers no input,
## fires nothing and takes no further damage — `Tank.as:912`'s own guard, which is why
## [method apply_weapon_hit] already refuses a knockback at zero health. It is a flag of its own and
## not a reading of [member _health], because the two are set by different owners: the server writes
## health through [method set_health] whenever it likes, while a death is an event with a clock.
var _is_dead: bool = false
## Garage in battle: true for the duration of [method rebuild_off_field]'s [method setup], so the new hull does not
## revive a tank that is off the field ([method apply_hull_stats]).
var _rebuilding_off_field: bool = false
## Seconds left of the respawn clock, 0 when none is running. Counted down on the idle clock beside
## the reload and the supply boost, because it is the same kind of state: a timer the HUD may draw
## that must keep its own time while a tool has frozen the integrator.
var _respawn_left: float = 0.0
## Online the server owns the life: `battle.respawned` starts one ([method apply_server_respawn]), `battle.activated`
## ends the phantom ([method activate]) and the clocks here are display-only. Offline (a dev tool, the offline preview)
## the tank runs the same sequence on its own clocks.
var authoritative_respawn: bool = false
## The phantom ("newcome") state: on the field, drivable, semi-transparent, not firing, not hittable
## (TankModel.setTransparentState, :1453-1490). [member _spawn_protection_left] counts the activation delay down.
var _phantom: bool = false
var _spawn_protection_left: float = 0.0
## Tank-versus-tank contact ([method _detect_tank_contacts]): the other tanks this one resolves its contacts against —
## every remote tank of the battle, handed over by [BattleScreen] ([method set_contact_tanks]) — and the scratch the
## pass reuses every step, so it allocates nothing once the pool has grown to the number of simultaneous contacts.
var _contact_tanks: Array[PlayerTank] = []
var _contact_self: TankContact.Body = TankContact.Body.new()
var _contact_hit: TankContact.Hit = TankContact.Hit.new()
var _contact_best: TankContact.Hit = TankContact.Hit.new()
## One [TankContact.Pair] per manifold point and one [TankContact.Partner] per other tank in contact this step (RSC
## solves each `ShapeContact` of a pair against the same two bodies, `ContactIsland.as:276-347`), pooled.
var _contact_pairs: Array[TankContact.Pair] = []
var _contact_point_count: int = 0
var _contact_partners: Array[TankContact.Partner] = []
var _contact_pair_tanks: Array[PlayerTank] = []
var _contact_pair_count: int = 0
## The generator of [method _shuffle_contact_points].
var _contact_rng: RandomNumberGenerator = RandomNumberGenerator.new()
## The physics tick each other tank (by [method get_contact_id]) was last in contact with this one: the server's
## separation hint defers to a contact the local pass is already resolving ([method apply_separation_hint]).
var _contact_tick_by_id: Dictionary = {}
## The physics tick a wheel of this tank last stood on each other tank (by [method get_contact_id]): a rider takes no
## separation hint about its carrier (ASSUMPTION A-15, [method apply_separation_hint]).
var _support_tick_by_id: Dictionary = {}
## What this tank answers another tank's pass with ([method get_contact_bodies]): its box as it stands.
var _contact_own_body: TankContact.Body = TankContact.Body.new()
var _contact_own_bodies: Array[TankContact.Body] = [_contact_own_body]
## The other tanks' boxes this step's wheel rays may stand on ([method _collect_supports]): at most one per other tank,
## the pose that tank offers ([method get_support_body]), with the tank itself beside it. Pooled.
var _support_bodies: Array[TankContact.Body] = []
var _support_tanks: Array[PlayerTank] = []
var _support_count: int = 0
var _support_hit: TankContact.RayHit = TankContact.RayHit.new()
var _support_best: TankContact.RayHit = TankContact.RayHit.new()
## The map probe of [method _contact_backed].
var _contact_probe_box: BoxShape3D = BoxShape3D.new()
var _contact_probe_query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
## A server separation hint being carried out ([method apply_separation_hint]): the distance still to go and which way.
var _separation_left: float = 0.0
var _separation_normal: Vector3 = Vector3.ZERO
## Tool statistics of the contact pass: steps with a contact, the deepest overlap met, the largest position correction
## applied in one step, and the hints taken.
var _tank_contact_steps: int = 0
var _tank_contact_max_depth: float = 0.0
var _tank_contact_max_shift: float = 0.0
var _separation_hints_taken: int = 0
## RSC's death kick ([method _advance_death_kick]): armed by [method apply_death], applied on the physics clock
## [constant DEATH_EFFECT_DELAY] after the death, counted and recorded for the tools.
var _death_kick_pending: bool = false
var _death_physics_age: float = 0.0
var _death_kick_count: int = 0
var _last_death_kick: Dictionary = {}
var _alive_collision_layer: int = 2
var _alive_collision_mask: int = 1
var _fall_reported: bool = false
var _death_age: float = 0.0
var _death_effect_played: bool = false
var _respawn_camera_flight: RefCounted = RespawnCameraFlight.new()
var _life_materials: Dictionary = {}
## The dead skin, per tank and keyed by the instance id of the part that is not a tread (the treads wear the hull
## body's, [method _wreck_material_for]): the opaque copy on the part's living shader, and its alpha twin for the
## corpse's last 0.5 s ([method _corpse_fade_material_for]). Both built by [method setup].
var _wreck_materials: Dictionary = {}
var _corpse_fade_materials: Dictionary = {}
## The parts wear the alpha twins now ([method _apply_life_presentation]); [method _advance_corpse_fade] writes their alpha.
var _corpse_fading: bool = false

# --- The three seams the weapon families asked for (docs/WEAPONS_SPEC.md §6.6, §6.8, §6.10) -----
#
# Each is a small typed setter with a neutral default, published by the weapon and applied here. The
# tank never asks a weapon for them: a turret that does not use one simply never writes it, so the
# integrator carries no branch for a weapon that is not mounted. All three are cleared on a death
# and on every respawn, because the weapon that was holding them has stopped.

## Vulcan's `weaponTurnDecelerationCoeff` while it is spun up: the turret's speed AND acceleration
## caps are multiplied by `coeff + (1 − state) × (1 − coeff)`, 1.0 at rest and 0.7 at full spin
## (MachineGunModel.as:509-519, spinup_weapon.gd `_update_speed`, which computes exactly that number
## and had nowhere to put it). 1.0 is "no weapon is slowing the turret".
var _turret_rate_multiplier: float = 1.0
## The freeze slow's factor on the turret's max SPEED only ([method apply_freeze_slow]): RSC's `change_spec_tank`
## multiplies `turretRotationSpeed` by 0.3 and sends `turretTurnAcceleration` unchanged
## (`K/battles/weapons/FreezeWeaponHandler.kt:38-40`; `K/client/Entities.kt:301-331`), and the client sets the
## turret's max speed immediately (`Rib.setMaxTurnSpeed(v, true)`, `AS/obfuscation/garud/Rib.as:382-393`;
## `TankModel.as:1412-1413`). The name is historical. 1.0 is "nothing is slowing the turret".
var _thermal_turret_multiplier: float = 1.0
## Shaft's aimed mode: `lockControls(true)` (BattlefieldModel.as:903-908, cited as missing in
## shaft_weapon.gd's class comment). Throttle and steer are dropped while it is set — the turret is
## deliberately NOT, because the original's sniper still traverses. False is "the chassis is free".
var _chassis_locked: bool = false
## What a freeze victim gets: the server's `change_spec_tank` ×0.3 on the hull's max speed and max turn speed
## (RSC `K/battles/weapons/FreezeWeaponHandler.kt:29-47,74-76`; [method apply_freeze_slow]). They are factors on
## the ramp's TARGET, like a supply boost, so the caps walk at the model's own rate instead of snapping — RSC's
## `TankModel.gace` sets both through the smoothers (`AS/alternativa/tanks/models/tank/TankModel.as:1403-1414`,
## `BC:1497-1513` passes `immediate = false`). 1.0 / 1.0 is "nothing is slowing this tank".
var _slow_speed_factor: float = 1.0
var _slow_turn_factor: float = 1.0
## The equipped turret's reload time and what is left of the current cycle, seconds.
var _reload_seconds: float = DEFAULT_RELOAD_SECONDS
var _reload_left: float = 0.0

## Hull-local wheel ray origins, left track first.
var _wheel_offsets: PackedVector3Array = PackedVector3Array()
## One ray query per wheel, built once (see [method _build_wheel_queries]) and reused every step.
var _wheel_queries: Array[PhysicsRayQueryParameters3D] = []
## Per wheel, refreshed every step. [member _wheel_points] are the ray ORIGINS (where RSC applies the spring and the drive,
## `Halibukyd.as:92`, `Havyra.as:455`), [member _wheel_hit_points] where each grounded ray hit (`fawevotoj.position`).
var _wheel_points: PackedVector3Array = PackedVector3Array()
var _wheel_grounded: PackedByteArray = PackedByteArray()
var _wheel_compression: PackedFloat64Array = PackedFloat64Array()
var _wheel_normal_up: PackedFloat64Array = PackedFloat64Array()
var _wheel_hit_points: PackedVector3Array = PackedVector3Array()
## Per wheel: 1 while it stands on another tank's box rather than on the map (spec §6.2 R1), and the velocity of the
## surface under it — `v_b + ω_b × (hit − com_b)` on a tank, exactly zero on the map (`AS/obfuscation/zuhelo/Tezy.as:96-128`,
## the gate `:106`).
var _wheel_on_tank: PackedByteArray = PackedByteArray()
var _wheel_surface_velocity: PackedVector3Array = PackedVector3Array()
## The surface frame of the last step (spec §6.2 R2, `Havyra.memuwabyc`, `AS/obfuscation/zuhelo/Havyra.as:330-422`): the
## mean contact velocity of every grounded wheel (`wigo`) and the angular velocity estimated from them (`kopelazo`).
## Zero on the map, so the chassis below works in the world frame there exactly as before.
var _surface_velocity: Vector3 = Vector3.ZERO
var _surface_angular_velocity: Vector3 = Vector3.ZERO
## Each track's mean surface velocity (`rumejehy`, `Halibukyd.as:93-95,107-112`): what its tread scrolls against
## ([method _advance_tracks]; `TracksAnimator.as:77-87`).
var _track_surface_left: Vector3 = Vector3.ZERO
var _track_surface_right: Vector3 = Vector3.ZERO
## Grounded wheels of the last step that stand on the map, not on a tank (`Halibukyd.coruziva`, `Halibukyd.as:60-71`).
var _static_wheel_count: int = 0
## Grounded wheels of the last step that stand on another tank.
var _tank_wheel_count: int = 0
## The tank this one RIDES in the last step (docs/RSC_PORT_SPEC.md §6.2 R6, owner decision O-C4): the one tank at least
## half of the grounded wheels stand on ([method _update_carrier]), or null — and that tank's box as the wheels saw it
## ([method get_support_body]): its pose, its two velocities and its centre of mass. What [method write_carrier_state]
## turns this tank's state into that tank's frame with, for the pose stream. Not RSC: its remote tanks are simulated
## bodies that ride by their own suspension (`AS/alternativa/tanks/models/tank/TankModel.as:393-416`).
var _carrier_tank: PlayerTank = null
var _carrier_pose: Transform3D = Transform3D.IDENTITY
var _carrier_velocity: Vector3 = Vector3.ZERO
var _carrier_angular_velocity: Vector3 = Vector3.ZERO
var _carrier_com: Vector3 = Vector3.ZERO
## Per support of the step ([member _support_bodies], the first [member _support_count]): the grounded wheels on it.
var _support_wheels: PackedInt32Array = PackedInt32Array()
## What [method get_carrier_frame] hands the copy of a tank that rides this one.
var _carrier_frame_body: TankContact.Body = TankContact.Body.new()

var _force_accumulator: Vector3 = Vector3.ZERO
var _torque_accumulator: Vector3 = Vector3.ZERO
var _center_of_mass_world: Vector3 = Vector3.ZERO

## The battle's gravity in m/s², positive downward (PHYSICS_SPEC §1). The map writes it through
## [method set_gravity]; every consumer — the suspension stiffness, the anti-creep force and the
## integrator — reads this and not [constant DEFAULT_GRAVITY].
var _gravity: float = DEFAULT_GRAVITY

## The ground's drive multipliers, from [method set_surface_profile] (SnowSurface.PHYSICS on a snow map). 1.0 / 0.0 is the
## plain ground and multiplies nothing, so a plain map's drive is arithmetically what it always was. Named `_terrain_…`
## because [member _surface_velocity] is the CARRIER's motion, which is another thing.
var _terrain_grip: float = 1.0
var _terrain_accel: float = 1.0
var _terrain_brake: float = 1.0
var _terrain_drag: float = 0.0
var _terrain_steer: float = 1.0

## Hull-up limiter state (PHYSICS_SPEC §2 "Hull-up limiter"), one member per TankBody field.
## `previousUpVelocity` (TankBody.as:27): the *sheared* hull-up speed the limiter left behind last
## step, which is what lets a legitimate flight keep its speed (TankPhysicsScene.as:101-103).
var _previous_up_velocity: float = 0.0
## `hasContactsWithStatic` (`coruziva`, `AS/obfuscation/kyre/TanksCollisionDetector.as:114-129`): a wheel standing on the
## map — NOT on a tank (`Tank.zafet` → `Halibukyd.coruziva`, `Halibukyd.as:60-71`; spec §6.2 R3) — OR any hull-box
## contact with the map, since the source counts both.
var _static_contact: bool = false
## `wasContactWithStatic` (`lurivih`, `TanksCollisionDetector.as:114`): the previous step's value of the above.
var _static_contact_prev: bool = false
## `hasContactsWithOtherBodies()` (TankBody.as:47-50): true while the tank box touched another ACTIVE tank's box in
## the last step — written by [method _detect_tank_contacts] and [method _tank_collision_phase] every step, so the
## limiter at the start of the next one judges the velocity that step produced with the contacts it produced it under,
## as the source's post-physics pass does. The Godot bodies themselves still never meet (layer 2 / mask 1, player_tank.tscn:12-13):
## the contact is this script's own (docs/PHYSICS_SPEC.md "Tank-versus-tank contact").
var _other_body_contact: bool = false
## `additionForcesSum` (`gib`, `AS/obfuscation/kyre/Vuwuci.as:11-29`; filled by `Tank.tyvedyz`, `Tank.as:421-429`): the
## weapon forces applied during the step the limiter is about to judge, which raise its ceiling instead of being
## sheared by it. A force here is the hit's impulse ÷ the Godot step it was spread over
## ([member _addition_forces_dt]), not RSC's force of one 33 ms step.
var _addition_forces_sum: Vector3 = Vector3.ZERO
## The Godot step [member _addition_forces_sum]'s forces were integrated over (spec §1.6, §3.1.8): the limiter's weapon
## allowance is `Σforce·up / m × this` = the up-velocity the step's hits gave — RSC's `(gib·up)·invMass·33/1000`
## (`Ziki.as:129-135`), whose force acts for exactly one 33 ms step.
var _addition_forces_dt: float = 0.0
## RSC's `slipperyMode` (`Tank.as:1035`): no wheel stands on the map and the hull is soaring, so the contacts with static
## geometry take friction 0 (`ShapeContact.as:107-110`; O-C3). Written to the body by [method _apply_map_friction].
var _slippery: bool = false
## Every map contact of the last step was the upper central box's ([method _read_contacts]): the body takes
## [constant UPPER_BOX_FRICTION] ([method _apply_map_friction]; A-P4).
var _upper_box_only: bool = false
## The friction [method _apply_map_friction] last wrote to the body; −1 before the first write.
var _friction_applied: float = -1.0
## The body's own friction against the map: the tank box's 0.2 (`Cuqubyci.as:16`; player_tank.tscn's material), read in
## [method _ready].
var _body_friction: float = 0.2
## [method _is_soaring]'s answer for one physics tick (the limiter and the slippery mode may both ask in one step).
var _soaring_tick: int = -1
var _soaring_value: bool = false
## RSC's `inverseBackDriving` setting (`AS/obfuscation/garud/Rocuva.as:31,105-116`; `TankModel.as:303-306`), the chassis'
## `gazop` flag (control bit 4, `AS/obfuscation/garud/Giwomo.as:18,79`): while reversing, the steering is mirrored
## ([method _apply_steering]; `Havyra.as:306-314,324-328`). O-C6, default off (ASSUMPTION A-21). This member is the flag
## of a tank driven through [method set_input_override] (a tool, a bot); the keyboard-driven tank takes the player's
## own setting, [method InputBindings.inverse_back_driving] ([method _inverse_back_active]).
var inverse_back_driving: bool = false
## The weapon knockback waiting for the next [method _integrate_forces], already resolved into a force
## and a torque about the centre of mass — which is exactly what `Body.addWorldForceScaled`
## (Body.as:265-280) does at apply time, so summing here loses nothing and the pair is bounded by
## construction: two Vector3s hold any number of hits, however long the tank is frozen. They are kept
## out of [member _force_accumulator] only because [method _integrate_forces] zeroes that at its top
## and may not run at all, and they are dropped wherever the source calls `clearAccumulators`
## (Tank.as:1346, `Tank.spawn()`) — see [method _clear_pending_hits].
var _pending_hit_force: Vector3 = Vector3.ZERO
var _pending_hit_torque: Vector3 = Vector3.ZERO
## The part of [member _pending_hit_force] the hull-up limiter counts: every [method apply_weapon_hit], and not this tank's
## own RSC recoil ([method apply_recoil]), which RSC adds to the body alone.
var _pending_counted_force: Vector3 = Vector3.ZERO
## A push RSC lands in one 33 ms step is waiting for the next step — a mine's blast ([method apply_mine_blast]), this
## tank's own RSC recoil ([method apply_recoil]), a server knockback at the victim-local point or the centre
## ([method apply_server_knockback]) — and that step gets the original's whole rise allowance ([method _integrate_velocity];
## CH-30, CI-03). A world-point hit (hammer, vulcan, striker) keeps the scaled one (lead ruling D3). Becomes
## [member _full_rise_this_step] when the push is drained.
var _pending_full_rise: bool = false
## The step being integrated carries such a push: its rise cap is [constant MAX_VERTICAL_SPEED_RISE] whole.
var _full_rise_this_step: bool = false
## The SoaringChecker probe (SoaringChecker.as:38-40): the hull box grown and swept by
## SOARING_PROBE_DEPTH, cast at most once per physics step by [method _is_soaring].
var _soaring_box: BoxShape3D = BoxShape3D.new()
var _soaring_query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
## Hull-local centre of the probe box, kept by [method _apply_hull_geometry]. Pre-built like the ten
## ray queries, so the cast only re-aims [member _soaring_query] and builds no Transform3D per step.
var _soaring_centre: Vector3 = Vector3.ZERO

## Grounded wheels of the last step, per track and in total.
var _grounded_left: int = 0
var _grounded_right: int = 0
var _contact_count: int = 0
## Mean ray travel of the grounded wheels last step; -1 while airborne.
var _ride_height: float = -1.0
var _wall_contact: bool = false
var _wall_normal: Vector3 = Vector3.ZERO

## Input of the current step, -1..1 (throttle / steer) and -1..1 (turret).
var _throttle: float = 0.0
var _steer: float = 0.0
var _turret_input: float = 0.0
var _center_turret: bool = false
## The left mouse button as an *event*, latched in [method _unhandled_input] — which only ever sees a
## click no Control consumed. Polling the button through [Input] instead (the way the keys below are
## polled) would fire the weapon on every click of the battle HUD, whose supply slots and top-bar
## buttons are live during play (BATTLE_HUD_SPEC §2). The keys need no such guard: every Button of
## the battle screen carries `focus_mode = FOCUS_NONE`, so none of them can answer Space.
var _fire_held: bool = false
## Whether the fire action was down on the previous idle frame, so [method _read_fire_input] can
## hand the weapon the two *edges* — `activateWeapon` on the press, `deactivateWeapon` on the
## release (WeaponCommonModel.as:275-314) — instead of a call per frame. A held gun then re-fires on
## its own clock, and a held stream (firebird, freeze, isida, vulcan) stays lit until the release.
var _trigger_was_held: bool = false

## Mouse control (docs/CONTROLS_SPEC.md §3). The left button while the mouse is captured — the
## original's hard-wired SHOT (BattleInputServiceImpl.as:45, :162-173) — written by [BattleMouseControl],
## ORed into the fire action by [method _read_fire_input] and ANDed with the raw button like the latch.
var mouse_shot_held: bool = false
## [BattleMouseControl]'s claims_click(): true for the click that captures the mouse, which must not
## also fire (onLeftMouseDown locks the mouse instead of shooting, :176-179). Invalid = no mouse control.
var mouse_click_claim: Callable = Callable()
## The capture as [BattleMouseControl] last reported it (the original's `stage.mouseLock`).
var _mouse_locked: bool = false
## LocalTurretController's `CAMERA_FOLLOWS_MOUSE`: the turret holds [member _mouse_look_yaw] (a WORLD
## yaw, `mouseLookDirection`) and the camera follows it. Set on the capture, cleared by a keyboard turret
## key, a death and Shaft's aim (LocalTurretController.as:83-124, :147-160); a lock that only releases
## the capture (a chat, a dialog, Esc) leaves it, as the original leaves its camera mode.
var _mouse_look_active: bool = false
var _mouse_look_yaw: float = 0.0
## The right button's LOOK_AROUND while captured: the turret holds the hull-local yaw it had on the press
## (`TARGET_ANGLE_LOCAL(getTurretPhysicsDirection())`, LocalTurretController.as:47-60) while the camera
## goes on following the mouse; in Shaft's aim it also pauses the elevation (LocalShaftController.as:179-187).
var _look_around_held: bool = false
var _look_around_yaw: float = 0.0
## FollowCameraController's `mouseLookShift` (:422-429): lives for the battle, never saved.
var _mouse_look_shift: float = 0.0
## The wheel's queued camera movement in seconds, signed: positive lowers the camera, negative raises
## it (`_mouseWheel` > 0 is FOLLOW_CAMERA_DOWN, :355-390; see MOUSE_WHEEL_UNIT_SECONDS).
var _mouse_wheel_seconds: float = 0.0
## Shaft's sniper mode with the mouse captured (LocalShaftController): the movement since the weapon
## last took it ([method consume_shaft_mouse_delta]), vertical already inverted by the Shaft option, and
## the hull-local angle the weapon asks the turret to turn to (TARGET_ANGLE_LOCAL, :267-279).
var _shaft_mouse_delta: Vector2 = Vector2.ZERO
var _turret_local_target_active: bool = false
var _turret_local_target: float = 0.0

## Hull heading in radians, refreshed once per physics step (see [method _update_hull_yaw]).
var _hull_yaw: float = 0.0
## Turret state: angle relative to the hull (radians, wrapped) and its own rate.
var _turret_yaw: float = 0.0
var _turret_rate: float = 0.0
## The hull basis [method _apply_gyroscope] saw on its last step.
var _gyroscope_basis: Basis = Basis.IDENTITY
## The tank's own engine and turret sounds — [TankAudio], the port of `sfx/EngineSounds` and
## `sfx/TankSounds`. Null when the resource-server folder has no engine clips on this machine.
var _tank_audio: TankAudio = null
var _turret_direction: float = 0.0

var _spawn_transform: Transform3D = Transform3D.IDENTITY
var _kill_height: float = -INF
var _map_kill_zones: Array[AABB] = []
var _has_spawn: bool = false
var _teleport_pending: bool = false
var _camera_teleport_frame: int = -3
var _teleport_transform: Transform3D = Transform3D.IDENTITY
var _override_active: bool = false
var _override_throttle: float = 0.0
var _override_steer: float = 0.0
var _override_turret: float = 0.0
## Last TankModel.build() result ({} before setup()).
var _model_info: Dictionary = {}
## The equipped turret's weapon (docs/WEAPONS_SPEC.md §2), built by setup() under %TurretRoot and
## rebuilt on every turret swap. Null before setup(), and on a machine whose catalog has no row for
## the equipped turret — every call site guards for it, because the tank drives and steers perfectly
## well without one.
var _weapon: Weapon = null
## The equipped turret's `muzzle*` markers in %TurretRoot-local metres, in object-name order, as
## TankModel.build() reported them. Empty until setup() runs, and on a machine without the model
## files — see [method get_muzzle_local].
var _muzzles: Array[Vector3] = []
var _hull_length: float = DEFAULT_HULL_LENGTH
var _hull_width: float = DEFAULT_HULL_WIDTH
var _hull_height: float = DEFAULT_HULL_HEIGHT
## The drawn hull's bounds centre, hull-local metres (TankModel.build()'s `hull_centre`): RSC centres the skin on it
## (`Tank.as:538-545`), see [method _apply_hull_geometry].
var _hull_centre: Vector3 = Vector3.ZERO
var _follow_camera: ClassicFollowCamera = ClassicFollowCamera.new()
var _camera_sphere: SphereShape3D = SphereShape3D.new()
var _camera_query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
## The camera height of CONTROLS_SPEC §1: the arm's pitch in degrees, between
## CAMERA_PITCH_HIGH_DEGREES and CAMERA_PITCH_LOW_DEGREES. Loaded from SettingsStore in _ready(),
## so a respawn (which never touches it), a new battle and every map start where the player left it.
var _camera_pitch: float = CAMERA_PITCH_DEGREES
## True while the angle has moved since it was last written to user://settings.cfg. The file is
## saved when the movement stops — on release or at a limit — and not on every frame of a held key,
## the same split the settings dialog's volume slider uses.
var _camera_pitch_unsaved: bool = false
var _camera_override_active: bool = false
var _camera_override: float = 0.0
## Dev tools that pose the camera for a render (tools/ui_shot.gd) set this to false: the height still
## moves and still renders, but user://settings.cfg is never written — the same promise
## GraphicsSettings.use_tool_defaults() and InputBindings.use_tool_defaults() make for their own
## settings, so no capture can change what the player sees next time they play.
## tools/battle_check.gd leaves it true deliberately: its camera phase measures the save-and-reload
## round trip and puts the player's own value back itself.
var persists_camera_height: bool = true

## The two track surfaces of the built hull (null until setup() found them) and their shared scroll
## ratio — see [method _advance_tracks] — and the tracks' half spacing, which a [RemoteTank] riding a carrier reads.
var _track_left: MeshInstance3D = null
var _track_right: MeshInstance3D = null
var _track_uv_per_metre: float = 0.0
var _track_half_width: float = 0.0
## Each tread's speed, m/s, forward positive (RSC's `mugylyvef`, `AS/obfuscation/zuhelo/Halibukyd.as:22`): what
## [method _advance_tracks] scrolls it by.
var _track_speed_left: float = 0.0
var _track_speed_right: float = 0.0
## Per wheel ray, left track first, as the tread animation and the track dust read them ([method _refresh_tread_contacts]):
## on the ground (1) or not, its world origin, and its speed over what it stands on — `|v_body − v_surface|` while down,
## 0 otherwise (`Halibukyd.as:96-104`).
var _tread_grounded: PackedByteArray = PackedByteArray()
var _tread_origins: PackedVector3Array = PackedVector3Array()
var _tread_ray_speeds: PackedFloat32Array = PackedFloat32Array()
## Per wheel ray: the world point where its ray met the ground, meaningful while it is on the ground. The snow's track marks
## read it ([method get_tread_contacts]); [RemoteTank] fills only its two middle rays.
var _tread_contacts: PackedVector3Array = PackedVector3Array()
## The hull's track-dust scale ([method TankDust.dust_scale], RSC `wilurip() / 600`), set by [method setup].
var _dust_scale: float = 0.0
## What each track has run under the tank, forward positive, as its UV image wrapped to [0, 1): after
## the last physics step, and after the one before it. Physics interpolation covers transforms only,
## so [method _draw_track_scroll] feeds the shader the two blended by the engine's interpolation
## fraction, the way the hull is drawn.
var _track_scroll_left: float = 0.0
var _track_scroll_right: float = 0.0
var _track_scroll_left_previous: float = 0.0
var _track_scroll_right_previous: float = 0.0
## What the two track shaders were last handed ([method _write_track_scroll]): a tank standing still is not written
## again every frame. NAN until the first write, and again whenever the track meshes are found anew.
var _track_scroll_left_written: float = NAN
var _track_scroll_right_written: float = NAN
## The vulcan's burn (see [method set_burning]): where its heat is heading (0 or 1), where it is, and
## the four surfaces of each root it — and the temperature tint, the supply highlight, the phantom and the wreck — is
## written to, found once per [method setup].
var _burn_target: float = 0.0
var _burn_amount: float = 0.0
var _burn_meshes: Array[MeshInstance3D] = []
## The fire itself — smoke, embers and the light (TankBurnEffect), rebuilt with the model.
var _burn_effect: TankBurnEffect = null
## The RSC temperature colour transform as shown now ([method _advance_temperature_tint]): the multipliers and the
## offsets (0..1 scale). Identity = neither hot nor cold.
var _temperature_tint_multiplier: Vector3 = Vector3.ONE
var _temperature_tint_offset: Vector3 = Vector3.ZERO
## Incremented on every (re)spawn so tools can tell a respawn happened during a phase.
var _respawn_count: int = 0


func _ready() -> void:
	add_to_group(TANK_GROUP)
	_alive_collision_layer = collision_layer
	_alive_collision_mask = collision_mask
	if physics_material_override != null:
		_body_friction = physics_material_override.friction
	_contact_rng.seed = TankContact.SHUFFLE_SEED
	_camera_sphere.radius = ClassicFollowCamera.COLLIDER_RADIUS
	_camera_query.shape = _camera_sphere
	_camera_query.collision_mask = RAY_COLLISION_MASK
	_camera_query.exclude = [get_rid()]
	_camera_query.margin = ClassicFollowCamera.COLLISION_CLEARANCE
	# The map probe of the tank-versus-tank contact ([method _contact_backed]): static geometry only, like the wheels.
	_contact_probe_query.shape = _contact_probe_box
	_contact_probe_query.collision_mask = RAY_COLLISION_MASK
	_contact_probe_query.exclude = [get_rid()]
	_build_soaring_query()
	_resize_wheel_state()
	_build_hit_volume()
	_apply_hull_geometry()
	# CONTROLS_SPEC §1 "persists through SettingsStore": the height is read back before the first
	# frame, so a battle the player rejoins — and every map — opens at the angle they left.
	_camera_pitch = _clamp_camera_pitch(SettingsStore.get_camera_pitch_degrees())
	_follow_camera.set_relative_height(ClassicFollowCamera.relative_height_for_pitch(_camera_pitch))
	# _apply_camera_arm() computes the follow camera in world space on every RENDERED frame, so the arm
	# — and the Camera3D under it, which inherits both settings — is taken out of the two things that
	# would re-derive its pose from the 60 Hz physics state:
	#   * top_level detaches it from this RigidBody's transform chain. A child is drawn at
	#     parent_as_drawn * local, and the parent is drawn INTERPOLATED, while `global_transform =`
	#     stores local against the parent's un-interpolated physics pose. The two differ by up to one
	#     tick of travel, so as a plain child the camera was drawn snapping back on every physics tick:
	#     2.2 px of 60 Hz sawtooth on the hull at 8 m/s, and the whole world with it. The scene tree
	#     reports the intended pose either way, so only rendered pixels show it
	#     (tools/motion_probe.gd --capture, which measures 0.04 px with this line).
	#   * interpolation OFF stops the arm's own transform being blended between physics ticks; it is
	#     never written on one.
	_camera_arm.top_level = true
	_camera_arm.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_apply_camera_arm()
	# Nothing moves (or falls) until the battle places the tank, and nothing reloads either — the
	# map preview and the dev tools instantiate this scene too.
	set_physics_process(false)
	set_process(false)


# --- Public API -------------------------------------------------------------------------------


## Builds the model and the collision box for [param hull_id] / [param turret_id] / [param paint]
## (catalog ids and paint object; unknown ids fall back like the garage) at the owned modification
## levels, and takes the hull and turret physics stats straight from the catalog — `speed` (m/s),
## `acceleration` / `reverseAcceleration` / `sideAcceleration` (m/s²), `turnSpeed` (°/s),
## `turnAcceleration` / `reverseTurnAcceleration` (°/s²), `damping`, `massKg` for the hull and
## `turnSpeed` (°/s) + `turnAcceleration` (°/s²) for the turret. Missing keys keep this script's
## defaults (hunter M0 / smoky M0); nothing is clamped. [param paint_id] is the catalog id of the
## paint, which the model builder needs to find its colour map ([param paint] alone only carries the
## flat colours). [param hull_skin] / [param turret_skin] are the mounted skins' ids ("" = the
## standard look; docs/GARAGE_2017_2019_SPEC.md §4.4, §7): the tank is drawn with the skin's mesh and its markers — the
## turret mount, the muzzles the weapon fires from, the flag mount — while the collision box, the mass and every number
## stay those of the owned modification (TankModel.build, ASSUMPTION A-SK-3; a skin changes the look only, rule S1).
func setup(hull_id: String, turret_id: String, paint: Dictionary, hull_stats: Dictionary,
		turret_stats: Dictionary = {}, hull_modification: int = 0, turret_modification: int = 0,
		paint_id: String = "", hull_skin: String = "", turret_skin: String = "") -> void:
	_model_info = TankModel.build(_hull_root, _turret_root, hull_id, turret_id, paint,
		hull_modification, turret_modification, paint_id, hull_skin, turret_skin)
	_hull_length = maxf(float(_model_info.get("length", DEFAULT_HULL_LENGTH)), 0.5)
	_hull_width = maxf(float(_model_info.get("width", DEFAULT_HULL_WIDTH)), 0.5)
	_hull_height = maxf(float(_model_info.get("height", DEFAULT_HULL_HEIGHT)), 0.3)
	_hull_centre = _model_info.get("hull_centre", Vector3.ZERO)
	# assign() rather than `=`, because the build result is an untyped Dictionary value and this
	# member is typed; it also copies, so nothing here can reach back into TankModel's own array.
	_muzzles.assign(_model_info.get("muzzles", []))
	apply_hull_stats(hull_stats)
	apply_turret_stats(turret_stats)
	_apply_hull_geometry()
	_rebuild_turret_hit_boxes()
	_apply_camera_arm()
	_bind_tracks()
	_build_weapon(turret_id, turret_modification)
	_apply_visual_layer()
	_bind_burn_meshes()
	_life_materials.clear()
	_wreck_materials.clear()
	_corpse_fade_materials.clear()
	_corpse_fading = false
	for mesh: MeshInstance3D in _burn_meshes:
		_life_materials[mesh.get_instance_id()] = mesh.material_override
	# The dead skin's copies and their alpha twins now, not on the death effect: a material first put on a shader
	# variant waits for that variant (measured on the first death of a session with the old wreck shaders, RTX 3070: a
	# 115 ms explosion frame instead of 44 ms warm, 0.26-1.7 s cold); paid here, while the tank is built, out of play.
	for mesh: MeshInstance3D in _burn_meshes:
		var _prebuilt: Material = _corpse_fade_material_for(mesh)
	_apply_life_presentation()
	_build_burn_effect()
	# RSC's `Dust.gema` takes the scale as the tank is added (AS/alternativa/tanks/battle/Dust.as:76-79).
	_dust_scale = TankDust.dust_scale(get_hull_size())
	_build_tank_audio()


## The hull half of [method setup], so a test harness can inject physics numbers without a model
## (PHYSICS_SPEC §4). Keys and units are the ones documented on [method setup].
func apply_hull_stats(hull_stats: Dictionary) -> void:
	_base_max_speed = maxf(_read_stat(hull_stats, "speed", DEFAULT_MAX_SPEED), 0.0)
	_acceleration = maxf(_read_stat(hull_stats, "acceleration", DEFAULT_ACCELERATION), 0.0)
	_reverse_acceleration = maxf(_read_stat(hull_stats, "reverseAcceleration", DEFAULT_REVERSE_ACCELERATION), 0.0)
	_side_acceleration = maxf(_read_stat(hull_stats, "sideAcceleration", DEFAULT_SIDE_ACCELERATION), 0.0)
	_base_turn_speed = maxf(_read_stat(hull_stats, "turnSpeed", DEFAULT_TURN_SPEED), 0.0)
	_turn_acceleration = deg_to_rad(maxf(_read_stat(hull_stats, "turnAcceleration", DEFAULT_TURN_ACCELERATION), 0.0))
	_reverse_turn_acceleration = deg_to_rad(maxf(_read_stat(hull_stats, "reverseTurnAcceleration", DEFAULT_REVERSE_TURN_ACCELERATION), 0.0))
	_damping = maxf(_read_stat(hull_stats, "damping", DEFAULT_DAMPING), 0.0)
	mass = maxf(_read_stat(hull_stats, "massKg", DEFAULT_MASS), 1.0)
	_apply_mass_properties()
	# A new hull arrives unboosted, with its caps snapped to its own numbers and at full health. A
	# boost that was running is *ended* here, so it is announced like every other end of one
	# (clear_speed_boost(), the expiry in _process()): a listener that heard speed_boost_changed(true)
	# must never be left believing the effect is still up while is_speed_boost_active() reads false.
	var had_boost: bool = _boost_left > 0.0
	_boost_left = 0.0
	_boost_immediate = false
	_boost_speed_factor = 1.0
	_boost_turn_factor = 1.0
	# A new hull is a new tank: no freeze is still slowing it, no shaft still holding its chassis and
	# no vulcan still slowing its turret. Cleared before the targets are written, so the caps snapped
	# below are the hull's own numbers.
	_slow_speed_factor = 1.0
	_slow_turn_factor = 1.0
	_chassis_locked = false
	_turret_rate_multiplier = 1.0
	# A new hull is a live tank — except while rebuild_off_field() re-dresses one that is off the field, whose death (and
	# the camera flight that death holds) must survive the rebuild.
	if not _rebuilding_off_field:
		_is_dead = false
		_respawn_left = 0.0
	# A rebuilt tank is placed afresh: no kick of the previous body's death may land on it.
	_death_kick_pending = false
	_write_cap_targets()
	_speed_cap = max_speed
	_turn_cap = _turn_rate
	if had_boost:
		speed_boost_changed.emit(false, 0.0)
	_max_health = maxf(_read_stat(hull_stats, "armor", DEFAULT_ARMOR), 1.0)
	_health = _max_health
	health_changed.emit(_health, _max_health)


## Builds the weapon of [param turret_id] modification [param modification] under %TurretRoot and binds it to this tank. Called from [method setup] after TankModel.build(), so the markers
## [method get_muzzle_local] hands the weapon are already the new turret's, and before
## [method _apply_visual_layer], so anything the weapon builds under the turret is stamped with the
## tank's own visual layer like the rest of the model. A turret swap frees the previous weapon.
func _build_weapon(turret_id: String, modification: int) -> void:
	if _weapon != null and is_instance_valid(_weapon):
		_weapon.stop_effects()
		_weapon.queue_free()
	_weapon = null
	if not WeaponCatalog.has_weapon(turret_id):
		return
	var weapon: Weapon = WeaponCatalog.create(turret_id, modification)
	if weapon == null:
		return
	weapon.name = "Weapon"
	_turret_root.add_child(weapon)
	weapon.setup(self, WeaponCatalog.stats_for(turret_id, modification))
	weapon.shot_fired.connect(_on_weapon_shot_fired)
	_weapon = weapon
	# The HUD cycle takes the weapon's own reload (`reloadMsec` of the weapon config), so
	# get_reload_seconds() and the bar's length are the number the gate actually runs on.
	_reload_seconds = weapon.stats.reload_seconds
	_reload_left = 0.0
	_trigger_was_held = false


## The weapon fired a shot: start the HUD's cycle from the weapon's own reload, so the yellow bar
## walks 0 → 1 over exactly the time the gate is closed. A held stream announces this once, when it
## opens, and then reports its gauge through get_reload_progress().
func _on_weapon_shot_fired(_origin: Vector3, _direction: Vector3, _muzzle_index: int) -> void:
	# RSC's shot dust (`Tank.fufyvi`, AS/alternativa/tanks/battle/objects/tank/Tank.as:438-447) on every shot, a salvo's
	# later ones included — local and replayed alike.
	if _weapon != null:
		TankDust.emit_shot(self, int(TankDust.SHOT_PUFF_CALLS.get(_weapon.stats.turret_id, 0)))
	# The later rockets of a striker's salvo are shots on the wire but not new reload cycles: the cycle started with the first.
	if _weapon != null and not _weapon.shot_starts_reload_cycle():
		return
	_reload_seconds = _weapon.reload_seconds_for_hud() if _weapon != null else _reload_seconds
	_reload_left = _reload_seconds
	# The clock is switched on by spawn_at(); a shot fired before the battle placed the tank still
	# gets a cycle that runs.
	set_process(true)
	reload_started.emit(_reload_seconds)
	if _reload_left <= 0.0:
		# A turret with no reload time at all is ready again in the same frame.
		reload_ready.emit()


## The turret half of [method setup] (`turnSpeed` °/s, `turnAcceleration` °/s², `reloadSeconds` s).
func apply_turret_stats(turret_stats: Dictionary) -> void:
	_turret_turn_rate = deg_to_rad(maxf(_read_stat(turret_stats, "turnSpeed", DEFAULT_TURRET_TURN_SPEED), 0.0))
	_turret_turn_acceleration = deg_to_rad(maxf(_read_stat(turret_stats, "turnAcceleration", DEFAULT_TURRET_TURN_ACCELERATION), 0.0))
	_turret_limits_saved = Vector2(-1.0, -1.0)
	_reload_seconds = maxf(_read_stat(turret_stats, "reloadSeconds", DEFAULT_RELOAD_SECONDS), 0.0)
	_reload_left = 0.0


## Sets the battle's gravity in m/s², positive downward — the map's `visual.gravity` × 0.01
## (PHYSICS_SPEC §1), which the battle screen reads the same way it reads `lowerDeathZone`. It is the
## Godot form of the scene gravity the original takes per battle (TankPhysicsScene.as:22) and re-reads
## every tick in both of its gravity-coupled terms (TrackedChassis.as:124-128 for the suspension
## stiffness, :455-479 for the anti-creep force). All three consumers here follow it from the next
## physics step, so the ride height stays 0.25 m on every map (k scales with g by construction).
## Negative values are ignored; the caller keeps whatever was set before.
##
## Named `…_gravity_strength`, not `…_gravity`: `PhysicsBody3D` already has `get_gravity() -> Vector3`
## (the engine's own per-body gravity vector), so a `get_gravity() -> float` here is a hard parse
## error, not a warning. This model does not use the engine's gravity at all — `custom_integrator` is
## on and [method _integrate_velocity] applies `-_gravity` itself.
func set_gravity_strength(metres_per_second_squared: float) -> void:
	_gravity = maxf(metres_per_second_squared, 0.0)


## The battle's gravity in m/s², positive downward ([constant DEFAULT_GRAVITY] until a map sets its
## own). Not `get_gravity()`: see [method set_gravity_strength].
func get_gravity_strength() -> float:
	return _gravity


## The ground this tank drives on (snow surface design notes): a dictionary of multipliers
## of RSC's own drive values, SnowSurface.PHYSICS on a snow map and `{}` (the plain ground) everywhere else. Keys:
## `lateral_grip` (the sideways bleed of [method _apply_lateral_grip]), `acceleration` (the throttle's rate), `brake` (the
## rate against the motion), `rolling_drag` (extra coasting deceleration as a fraction of the hull's own acceleration) and
## `steering` (the yaw rate's acceleration); a missing key is the plain 1.0 (0.0 for the drag). Top speed, the turn cap and
## the speed limiters are not reachable from here. Only the simulation that owns a tank calls it: the player's client for
## its own tank, the bot worker for a bot ([RemoteTank] replays its owner's stream and has no drive to change).
func set_surface_profile(profile: Dictionary) -> void:
	_terrain_grip = float(profile.get("lateral_grip", 1.0))
	_terrain_accel = float(profile.get("acceleration", 1.0))
	_terrain_brake = float(profile.get("brake", 1.0))
	_terrain_drag = float(profile.get("rolling_drag", 0.0))
	_terrain_steer = float(profile.get("steering", 1.0))


## The knockback half of a weapon hit: [param force] newtons, scaled by [param scale], applied at
## [param world_point] on the next physics step — and, at the same time, added to the accumulator the
## hull-up limiter reads, exactly as Tank.as:914-915 does both halves of `applyWeaponHit`. Without the
## second half TankPhysicsScene.as:105-111 cannot raise its 2 m/s ceiling for the hit, and a rocket
## jump that should reach 3.36 m/s would be sheared to 2.00 m/s — 2.8 × less height.
##
## Two things feed it: the local weapon's own kickback and impact ([method Weapon.apply_impulse_coeff]),
## and the knockback of the server's `battle.damaged` (and of a bot worker's impact), which
## [method apply_server_knockback] resolves into a force at its point. Ignored while the tank is dead (Tank.as:912) —
## the `_health <= 0` test below is that guard and is why [method apply_death] needs no second one. Returns whether
## the hit was summed.
##
## The hit is *summed*, not queued: `Body.addWorldForceScaled` (Body.as:265-280) resolves the point
## into a torque about the body's own centre at apply time and adds both to the body's accumulators, so
## doing the same here is both source-faithful and bounded — any number of hits, and any length of
## freeze, costs two Vector3s. It has to wait for the next step at all only because
## [method _integrate_forces] zeroes [member _force_accumulator] at its top and consumes it in the same
## callback. [method _clear_pending_hits] says where the sum is dropped again.
##
## A hit whose force or lever arm is not finite is dropped, and an absurd one is clamped (audit finding C3): the
## `point` and `direction` of a `battle.damaged` are the shooter's word, and one NaN summed into the two accumulators
## would stay in the body for good.
func apply_weapon_hit(world_point: Vector3, force: Vector3, scale: float = 1.0) -> bool:
	if _health <= 0.0 or is_spawn_protected():
		return false
	var scaled: Vector3 = force * scale
	var arm: Vector3 = world_point - global_transform * center_of_mass
	if not scaled.is_finite() or not arm.is_finite():
		return false
	# ASSUMPTION — technical bounds, not game values: the lever arm is clamped to the hull's diagonal plus the splash
	# reach, and the force to the impulse that takes the hull from rest to MAX_VERTICAL_SPEED within one step, which the
	# integrator's own speed ceilings shear to anyway: mass × 15 m/s, 20 640 N·s on the lightest hull (wasp M0, 1 376 kg,
	# GarageCatalog.Rsc.g.cs). The strongest catalogue impulse is the shaft's fully aimed M3 shot, aimingImpact 8.0 ×
	# 1 650 N·s = 13 200 N·s (D/shots-data.json:184, WeaponCatalogRsc.IMPULSE_PER_COEFF), about 1.56 times below it, so
	# no genuine hit is touched.
	var step: float = 1.0 / maxf(float(Engine.physics_ticks_per_second), 1.0)
	scaled = scaled.limit_length(mass * MAX_VERTICAL_SPEED / step)
	arm = arm.limit_length(get_hull_size().length() + HIT_SPLASH_REACH)
	_pending_hit_force += scaled
	_pending_hit_torque += arm.cross(scaled)
	_pending_counted_force += scaled
	return true


## The knockback of a server `battle.damaged` (and of a bot worker's impact), WC-2 of the server contract: RSC's victim
## client pushes its OWN body at the hit point the shooter took in the victim's frame (`BattleUtils.localToGlobal`:
## `AS/alternativa/tanks/models/weapon/smoky/Riqicuso.as:109-125`, `AS/obfuscation/jihadufef/Mihadiwo.as:157`,
## `AS/obfuscation/zoniseg/Nel.as:172`, `AS/alternativa/tanks/models/weapon/shaft/Fofewago.as:158`) — [param local_point],
## this body's own frame — a splash victim at its centre, no torque (`AS/obfuscation/buzoduhe/Lyfiqok.as:84`;
## [param at_centre]), and anything else (hammer, vulcan, striker, mines) at [param world_point]. [param impulse] N·s along
## [param direction], as one step's force — the conversion [method Weapon.apply_impulse_coeff] makes for a local shot — through
## [method apply_weapon_hit] and its guards (a dead or phantom tank takes nothing). The two RSC paths land in one RSC step
## with its whole rise allowance (`AS/alternativa/physics/Body.as:69,387-390`; CH-30, CI-03); the world point keeps the
## scaled one (lead ruling D3: hammer, vulcan and striker unchanged).
func apply_server_knockback(impulse: float, direction: Vector3, world_point: Vector3, local_point: Vector3,
		has_local_point: bool, at_centre: bool) -> void:
	if not is_finite(impulse) or impulse <= 0.0 or not direction.is_finite() or direction.length_squared() <= 0.0:
		return
	var at: Vector3 = world_point
	if has_local_point:
		at = global_transform * local_point
	elif at_centre:
		at = global_transform * center_of_mass
	if not at.is_finite():
		return
	var step: float = 1.0 / maxf(float(Engine.physics_ticks_per_second), 1.0)
	if apply_weapon_hit(at, direction.normalized() * impulse / step) and (has_local_point or at_centre):
		_pending_full_rise = true


## A mine's blast on THIS tank (docs/MINES_SPEC.md "Mine physics"): the original client's
## `tank.applyWeaponHit(mine.position, mine.groundNormal, BASE_IMPACT_FORCE × impactForce)`
## (BattleMinesModel.as:322-327 of the decompiled client, `Tank.applyWeaponHit` Tank.as:878-886) and nothing else:
## [param impulse] newton-seconds along [param surface_normal] from the mine's [param world_point], as the server sent it in
## `battle.mine.exploded`, through [method apply_weapon_hit] — the same door every weapon's knockback uses, one physics
## step's force at the mine's point, with the lever arm from the centre of mass tipping the hull as it does for a shell and
## the hull-up limiter's 2 m/s ceiling raised by exactly the velocity that force gives (TankPhysicsScene.as:105-111). A
## mine is therefore as physical as the original's: a hop whose height and tip are the hull's mass and the mine's
## [code]impactForce[/code] and nothing the port added. (From 2026-10-05 to 2026-10-14 a mine instead wrote a capped
## 7 m/s throw straight into the velocity; the owner asked for the original's physics back.) The same guards as a weapon
## hit: a dead or spawn-protected tank takes nothing, and a non-finite blast is dropped. Applied by the owning client
## only, like every knockback: a [RemoteTank] draws its owner's stream, which carries the throw to everybody.
func apply_mine_blast(world_point: Vector3, surface_normal: Vector3, impulse: float) -> void:
	if not world_point.is_finite() or not surface_normal.is_finite() or not is_finite(impulse) or impulse <= 0.0:
		return
	var direction: Vector3 = surface_normal.normalized() if surface_normal.length_squared() > 0.0001 else Vector3.UP
	# The wire carries an impulse in newton-seconds and apply_weapon_hit() a force that the integrator multiplies by the
	# step: the conversion apply_server_knockback() makes for every `battle.damaged` and Weapon.apply_impulse_coeff for a
	# local shot.
	var step: float = 1.0 / maxf(float(Engine.physics_ticks_per_second), 1.0)
	if _health <= 0.0 or is_spawn_protected():
		return
	apply_weapon_hit(world_point, direction * impulse / step)
	# The original lands the whole blast in ONE of its 33 ms steps, whose rise allowance is the full `maxZSpeedDelta`
	# 600 cm/s (Body.as:69, :387-390); this port's step is shorter and the allowance is scaled by it, which would shear a
	# blast of more than 3 m/s that the original passes up to 6. The step that integrates the blast gets the whole 6.
	_pending_full_rise = true


## The recoil of this tank's own RSC shot: [param force] newtons at [param world_point], applied on the next physics step
## like [method apply_weapon_hit] but NOT added to the hull-up limiter's accumulator. Every RSC weapon pushes its own
## body with `qiniwu().addWorldForceScaled(point, gunDirection, −recoil)` — straight on the body, never through
## `Tank.tyvedyz`, the only path that feeds `additionForcesSum` (`AS/alternativa/tanks/models/weapon/smoky/Fiwyge.as:126`;
## `AS/obfuscation/jihadufef/Masevyfe.as:139`; `AS/obfuscation/zoniseg/Gyly.as:163`; `AS/obfuscation/venu/Duq.as:147`;
## `AS/obfuscation/fatik/Docokesy.as:180`; `AS/alternativa/tanks/models/weapon/shaft/Hora.as:659`; `Tank.as:421-429`) —
## so a recoil never raises the limiter's ceiling ([method Weapon.apply_kickback] routes the RSC turrets here; hammer and
## vulcan keep [method apply_weapon_hit], decision D3). Same guards and technical bounds as [method apply_weapon_hit].
func apply_recoil(world_point: Vector3, force: Vector3) -> void:
	if _health <= 0.0:
		return
	var arm: Vector3 = world_point - global_transform * center_of_mass
	if not force.is_finite() or not arm.is_finite():
		return
	var step: float = 1.0 / maxf(float(Engine.physics_ticks_per_second), 1.0)
	var bounded: Vector3 = force.limit_length(mass * MAX_VERTICAL_SPEED / step)
	arm = arm.limit_length(get_hull_size().length() + HIT_SPLASH_REACH)
	_pending_hit_force += bounded
	_pending_hit_torque += arm.cross(bounded)
	# The step that integrates this recoil gets RSC's whole rise allowance: RSC lands it in ONE 33 ms step whose
	# `maxZSpeedDelta` is 600 cm/s (`AS/alternativa/physics/Body.as:69,387-390`); the allowance this port scales by
	# dt/0.033 would shear any throw above 3.03 m/s (CH-30, CI-03; an RSC path, lead ruling D3).
	_pending_full_rise = true


## OFFLINE round restart: places the tank [constant SPAWN_LIFT] above [param spawn] facing its -Z (yaw only), stops it
## and centres the turret. A battle with a server restarts a round through its own messages instead (the tanks are
## taken off the field and respawned by the ordinary sequence, docs/BATTLE_LIFECYCLE.md "Respawn").
func restart_round(spawn: Transform3D) -> void:
	_respawn_camera_flight.cancel()
	_spawn_transform = spawn
	_respawn()


## Remembers where the next OFFLINE respawn puts the tank. Online the server picks the point and says so in
## `battle.spawn.prepare` ([method prepare_spawn]) and `battle.respawned` ([method apply_server_respawn]).
func set_respawn_transform(spawn: Transform3D) -> void:
	_spawn_transform = spawn


## The kill height of [method spawn_at] for a tank the server places ([method apply_server_respawn]).
## Convert Tanki Z-up bounds to Godot Y-up metres once when a map loads.
func set_map_kill_zones(regions: Array[Dictionary], units: float = 0.01) -> void:
	_map_kill_zones.clear()
	for region: Dictionary in regions:
		var low: Vector3 = region["min"]
		var high: Vector3 = region["max"]
		var origin := Vector3(low.x, low.z, -high.y) * units
		var size := Vector3(high.x - low.x, high.z - low.z, high.y - low.y) * units
		_map_kill_zones.append(AABB(origin, size))


func is_in_map_kill_zone(point: Vector3) -> bool:
	for zone: AABB in _map_kill_zones:
		if zone.has_point(point):
			return true
	return false


func set_kill_height(kill_height: float) -> void:
	_kill_height = kill_height


# --- Respawn lifecycle (docs/BATTLE_LIFECYCLE.md "Respawn"; owner request of 2026-09-24: TankiVerse parity) -------


## Takes the tank off the field with no explosion: hidden, out of every collision, parked, the controls dead and the
## camera held where it is. Where a tank is before its first spawn (the reference creates it `newcome`, invisible,
## Tank.java:62 / TankModel.setSpawningState :1440-1451), and what a round restart does to every tank
## (BattlefieldModel.battleRestart → removeTankFromField, client-main BattlefieldModel.as:550-567). A later
## [method apply_server_respawn] (or offline [method apply_respawn]) puts it back.
func remove_from_field() -> void:
	if not _respawn_camera_flight.is_active():
		_respawn_camera_flight.begin(_camera_arm.global_transform)
	if _tank_audio != null and is_instance_valid(_tank_audio):
		_tank_audio.set_enabled(false)
	_is_dead = true
	# Past the corpse's lifetime at once: no explosion, no wreck, no kick — the tank simply is not there.
	_death_age = CORPSE_SECONDS
	_death_effect_played = true
	_death_kick_pending = false
	_phantom = false
	_spawn_protection_left = 0.0
	_respawn_left = 0.0
	_fire_held = false
	_trigger_was_held = false
	if _weapon != null and is_instance_valid(_weapon):
		_weapon.deactivate(Time.get_ticks_msec(), false)
		_weapon.stop_effects()
	_clear_pending_hits()
	clear_movement_multiplier()
	_thermal_turret_multiplier = 1.0
	# supplies port (docs/SUPPLIES_SPEC.md §4.8): a tank taken off the field (round restart) keeps no nitro.
	clear_speed_boost(true)
	set_chassis_locked(false)
	set_turret_rate_multiplier(1.0)
	clear_temperature()
	set_health(0.0)
	_apply_life_presentation()
	set_process(true)


## True while the tank is not on the field: before its first spawn, after a round restart took it off, and once a
## wreck has dissolved away until the respawn.
func is_off_field() -> bool:
	return _is_dead and _death_age >= CORPSE_SECONDS


## Garage in battle (docs/BATTLE_LIFECYCLE.md "Garage in battle"; owner request of 2026-09-24: TankiVerse parity): the
## tank of an equipment change is re-created with its new hull, turret and paint while it is OFF the field — the
## reference removes it (`res_user` → `objectUnloaded`) and builds the new one not yet in the world (`res1_user`,
## `state_null`, client-main BattleController.as:1101-1106, :1157-1213), 500 ms after the explosion. Here the same node is
## re-dressed in place ([method setup], which frees the old model and weapon) and then taken off the field
## ([method remove_from_field]): hidden, out of every collision, silent, health 0. Its death and the camera it holds stay
## as they are, so the next `battle.spawn.prepare` / `battle.respawned` of this life find the tank exactly as after any
## other death. Never a second tank node.
func rebuild_off_field(hull_id: String, turret_id: String, paint: Dictionary, hull_stats: Dictionary,
		turret_stats: Dictionary = {}, hull_modification: int = 0, turret_modification: int = 0,
		paint_id: String = "", hull_skin: String = "", turret_skin: String = "") -> void:
	var was_dead: bool = _is_dead
	_rebuilding_off_field = was_dead
	setup(hull_id, turret_id, paint, hull_stats, turret_stats, hull_modification, turret_modification, paint_id,
		hull_skin, turret_skin)
	_rebuilding_off_field = false
	remove_from_field()


## `battle.spawn.prepare` — `prepare_to_spawn` (`TankModel.prepareToSpawn`, TankModel.as:990-999): the server has
## picked [param spawn] for the next life, which comes in [constant RESPAWN_SPAWN_DELAY_SECONDS]. The camera flies from
## where it is to the follow view of the tank standing there ([method _respawn_placement]), in 3.0 s
## (`BattlefieldModel.as:171`).
func prepare_spawn(spawn: Transform3D) -> void:
	_spawn_transform = spawn
	if not _respawn_camera_flight.is_active():
		_respawn_camera_flight.begin(_camera_arm.global_transform)
	_respawn_camera_flight.start_flight(_respawn_camera_destination())


## `battle.respawned` about the local tank — `spawn` (`TankModel.spawn`, TankModel.as:1016-1065): back on the field at
## [param spawn] (its centre of mass [constant RESPAWN_LIFT] above it, zero velocity, [method _respawn_placement]), at
## full health, as a phantom whose display clock is [param activation_delay_seconds], on the server's
## [param incarnation] (which the pose stream then carries). The camera goes back to following the tank now, even if
## the flight has not finished. Emits [signal respawned].
##
## [param placed] false means the server sent no point (a map its spawn catalog does not cover): the caller has
## already put a marker of its own map into [param spawn] for the local tank; a [RemoteTank] then waits for its
## owner's first state instead.
func apply_server_respawn(spawn: Transform3D, incarnation: int, activation_delay_seconds: float,
		_placed: bool = true) -> void:
	_spawn_transform = spawn
	_has_spawn = true
	_respawn(true)
	_respawn_count = incarnation
	enter_phantom(activation_delay_seconds)
	set_physics_process(true)
	set_process(true)
	respawned.emit()


## The server's phantom ("newcome"): like [method set_spawn_protection], but a clock of 0 keeps the tank a phantom —
## online only `battle.activated` ends it; offline its own clock does ([method _advance_life_presentation]). A dead tank
## is never a phantom.
func enter_phantom(activation_seconds_left: float) -> void:
	if _is_dead:
		return
	var left: float = maxf(activation_seconds_left, 0.0) if is_finite(activation_seconds_left) else 0.0
	_phantom = true
	_spawn_protection_left = left
	if _weapon != null and is_instance_valid(_weapon):
		_weapon.deactivate(Time.get_ticks_msec(), false)
		_weapon.stop_effects()
	_apply_life_presentation()
	spawn_protection_changed.emit(true, left)


## `battle.activated` — `activateTank` → `setNormalState` (client-main TankModel.as:613-629, :1492-1513): the
## phantom becomes a normal tank — opaque, hittable, firing. A tank that is not a phantom ignores it.
func activate() -> void:
	if _is_dead or not _phantom:
		return
	_phantom = false
	_spawn_protection_left = 0.0
	_apply_life_presentation()
	spawn_protection_changed.emit(false, 0.0)
	activated.emit()


## The server's [param incarnation] for a tank on the field that this client did not place through
## [method apply_server_respawn] — a `battle.combat.states` entry saying "newcome" or "active": a late join, a
## `battle.respawned` that arrived before this client had the tank, a rebuilt tank. Without it the count stays where
## it was and the later `battle.activated` of that life would be taken for a message about another one
## (docs/BATTLE_LIFECYCLE.md "Respawn"). The count only moves forward: an older number changes nothing.
func adopt_incarnation(incarnation: int) -> void:
	if incarnation > _respawn_count:
		_respawn_count = incarnation


## How many times the death kick has been applied to this tank (tools).
func get_death_kick_count() -> int:
	return _death_kick_count


## The last death kick as `{ before_linear, after_linear, after_angular }` (tools).
func get_last_death_kick() -> Dictionary:
	return _last_death_kick.duplicate()


func spawn_at(spawn: Transform3D, kill_height: float) -> void:
	_respawn_camera_flight.cancel()
	_spawn_transform = spawn
	_kill_height = kill_height
	_has_spawn = true
	_respawn()
	set_physics_process(true)
	# The HUD clocks (reload, supply boost) and the fire key run on idle frames, not physics ones:
	# they are interface state, they must be smooth at the display's rate, and they must keep their
	# own time while a tool has frozen the integrator.
	set_process(true)


## Puts the tank at exactly [param placement] — full basis, no lift — stops it, clears the wheels'
## per-step results, the two static-contact flags and the pending weapon knockback, centres the turret
## and snaps the caps, the way a spawn does. What it does *not* clear by default is the suspension's
## damper history: ProTLVK's `Tank.spawn()` never resets `SuspensionRay.prevCompression` either, and
## zeroing it is worth about 1.66 m/s of upward velocity on the first frame back (see
## [method _reset_wheel_state]). That default is the gameplay contract, and it is the one
## [method _respawn] uses.
##
## [param keep_suspension] is the single lever over it and it exists for the **test harnesses**, not
## for the game: `false` starts the ten dampers at zero the way a newly built suspension does, so a
## check that places the tank twice really starts both runs from the same state
## (`tools/battle_check.gd` `_place()` — its determinism phase would otherwise compare a cold run
## against a warm one and stop testing determinism). Gameplay must never pass it: a respawn that empties
## the suspension hops on its first frame back.
##
## Spawn markers are yaw-only, so [method spawn_at] keeps that contract and this is what a test harness
## uses to set a tank down on a slope. The remembered spawn, the respawn counter and the
## physics-processing state are untouched — only [method _respawn] counts a placement.
func teleport_to(placement: Transform3D, keep_suspension: bool = true) -> void:
	_teleport_transform = placement
	_teleport_pending = true
	_camera_teleport_frame = Engine.get_physics_frames()
	# Set it on the node too, so a tool that reads the tank before the next physics step (or never
	# runs one at all) already sees it there; _integrate_forces repeats it on the body state.
	global_transform = placement
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_reset_wheel_state(keep_suspension)
	# `Tank.spawn()` clears the body's force accumulators (Tank.as:692-699), so a knockback that arrived
	# before the tank was moved must not still kick it afterwards — nor carry into the next life.
	_clear_pending_hits()
	# A placed tank is never kicked: an RSC death effect killed before its delay never kicks (`Nyf.kill` / `play`,
	# AS/obfuscation/fafiqu/Nyf.as:39-42, :52-55).
	_death_kick_pending = false
	# Nor carried on by a separation hint about where it was.
	_separation_left = 0.0
	_turret_yaw = 0.0
	_turret_rate = 0.0
	_turret_direction = 0.0
	_center_turret = false
	_turret_root.rotation = Vector3.ZERO
	_sync_turret_hit_boxes()
	_gyroscope_basis = placement.basis
	# Mouse control: a placement is the original's onAddToBattle — with the mouse captured the mouse look
	# re-seeds from the turret, which the placement has just centred on the hull (RotatingTurretModel.as:113-126
	# → LocalTurretController.enable / onMouseLock / onAddToBattle, :115-124, :136-170). A held look-around, the
	# wheel's queue and Shaft's turret target belong to the old place.
	_look_around_held = false
	_mouse_wheel_seconds = 0.0
	_turret_local_target_active = false
	_mouse_look_active = (_mouse_look_active or _mouse_locked) and not _is_dead
	if _mouse_look_active:
		_mouse_look_yaw = _flat_yaw(-placement.basis.z, _mouse_look_yaw)
	_reset_track_scroll()
	# Spawning snaps the caps.
	_speed_cap = max_speed
	_turn_cap = _turn_rate
	_update_hull_yaw()
	_apply_camera_arm()
	reset_physics_interpolation()


## Drives the tank with these axis values (each −1..1) instead of the keyboard.
func set_input_override(throttle: float, steer: float, turret: float) -> void:
	_override_active = true
	_override_throttle = clampf(throttle, -1.0, 1.0)
	_override_steer = clampf(steer, -1.0, 1.0)
	_override_turret = clampf(turret, -1.0, 1.0)


func clear_input_override() -> void:
	_override_active = false
	_override_throttle = 0.0
	_override_steer = 0.0
	_override_turret = 0.0


## ProTLVK's center action latches until alignment or a manual turret input.
## Returning uses the equipped weapon's own acceleration and maximum speed.
func request_turret_center() -> void:
	_center_turret = true


func is_turret_centering() -> bool:
	return _center_turret


func make_camera_current() -> void:
	_camera.make_current()


## Switches this tank's own camera off (or back on). The tank scene carries a [Camera3D] because the
## player who drives it needs one; a tank nobody drives must not hold the view. A [Viewport] makes
## the first camera that enters it current while none is, so a battle that builds and frees tanks as
## its roster changes ([RemoteTank]) would otherwise hand the picture to whichever tank happened to
## be next. This is the other half of [method make_camera_current], and the reason the subclass does
## not have to reach into this scene's nodes itself.
func set_camera_enabled(enabled: bool) -> void:
	_camera.current = enabled


# --- Camera height (CONTROLS_SPEC §1) ----------------------------------------------------------


## The nominal unobstructed look pitch in degrees, between CAMERA_PITCH_HIGH_DEGREES
## (steep, looking down) and CAMERA_PITCH_LOW_DEGREES (behind the hull).
func get_camera_pitch_degrees() -> float:
	return _camera_pitch


## The two limits as (high, low) in degrees — the ends the held action walks to and stops at.
func get_camera_pitch_limits() -> Vector2:
	return Vector2(CAMERA_PITCH_HIGH_DEGREES, CAMERA_PITCH_LOW_DEGREES)


## Puts the camera at [param degrees] (clamped to the two limits) at once, and remembers it the way
## a key does. The settings dialog and the dev tools set the height with this; nothing else needs to.
func set_camera_pitch_degrees(degrees: float) -> void:
	var wanted: float = _clamp_camera_pitch(degrees)
	if absf(wanted - _camera_pitch) <= 0.0:
		return
	_camera_pitch = wanted
	_follow_camera.set_relative_height(ClassicFollowCamera.relative_height_for_pitch(wanted))
	_camera_pitch_unsaved = true
	_apply_camera_arm()


func get_camera_relative_height() -> float:
	return _follow_camera.get_relative_height()


func set_camera_relative_height(value: float) -> void:
	_follow_camera.set_relative_height(value)
	_camera_pitch = ClassicFollowCamera.pitch_for_relative_height(_follow_camera.get_relative_height())
	_camera_pitch_unsaved = true
	_apply_camera_arm()


## Moves the camera height without the input map: +1 raises, −1 lowers, 0 holds — what the dev tools
## drive instead of pressing a physical key (CONTROLS_SPEC §2).
func set_camera_input_override(direction: float) -> void:
	_camera_override_active = true
	_camera_override = clampf(direction, -1.0, 1.0)


func clear_camera_input_override() -> void:
	_camera_override_active = false
	_camera_override = 0.0


## Where the camera really ended up, after the spring arm shortened itself around whatever is behind
## the tank. Tools check the hull box against this.
func get_camera_position() -> Vector3:
	return _camera.global_position


## The hull's own position as a sound listener — what [BattleAudio] measures from only when its
## [constant BattleAudio.LISTENER_IS_CAMERA] switch is turned off. It is on: the reference listens from its
## camera (`GameCamera.pos`, client-main `SoundManager.as:121`, client-to-original `:138`), and so does this
## port since 2026-09-25 (docs/BATTLE_AUDIO_SPEC.md §1a). The hull listener answered the owner's report of
## 2026-09-20 (*"lowered all the way down, sounds are heard fully; raised up, they are heard smoothly, from a
## distance"*), which the measurements of §1a trace to two faults of the first port rather than to the
## camera — Godot's attenuation high-shelf muffling every quiet or distant voice, and a clamp that kept the
## idle engine 15 dB under the reference — both gone now. Kept so the switch stays a one-line change.
func get_audio_listener_position() -> Vector3:
	return global_position


## Metres the arm is actually extended to right now — shorter than [method get_camera_spring_length]
## exactly while something (a wall) is in the way.
func get_camera_arm_length() -> float:
	return _follow_camera.actual_reach


## The full source-curve reach at the selected height, obstruction ignored.
func get_camera_spring_length() -> float:
	return _follow_camera.nominal_reach


# --- Battle HUD (BATTLE_HUD_SPEC §2) -----------------------------------------------------------


## The tank's own health. It starts at the hull's `armor` stat and from then on is whatever the
## server last said ([method set_health]) — or, offline only, whatever [method apply_damage] left.
## 0 on a dead tank, which is the test [WeaponTargetSystem] scores a target by.
func get_health() -> float:
	return _health


## Max health — the equipped hull modification's `armor` stat.
func get_max_health() -> float:
	return _max_health


## Health as 0..1, which is what a bar wants (0 when the hull has no armour at all).
func get_health_ratio() -> float:
	if _max_health <= 0.0:
		return 0.0
	return clampf(_health / _max_health, 0.0, 1.0)


## Sets the current health, clamped to 0..[method get_max_health]; emits [signal health_changed]
## when the value really moved.
##
## [b]This is where a server-sent health value lands[/b] — the `health` field of `battle.damaged`
## and of `battle.healed` (docs/PROTOCOL.md). Health is the server's: it rolls the damage, it
## subtracts it, and this client only ever draws the number it is told. Nothing in a battle with a
## server calls [method apply_damage].
##
## Setting it to 0 does NOT kill the tank. A death is `battle.killed`, a separate message with a
## killer and a respawn clock, and [method apply_death] is where that lands; a health of 0 with no
## kill message is a tank the server has not finished judging yet.
func set_health(value: float) -> void:
	if not is_finite(value) or (_is_dead and value > 0.0):
		return
	var clamped: float = clampf(value, 0.0, _max_health)
	if is_equal_approx(clamped, _health):
		return
	_health = clamped
	health_changed.emit(_health, _max_health)


## Sets the maximum (a double-armour supply, or a hull change outside [method setup]). The current
## health follows it down but never up; emits [signal health_changed] either way.
func set_max_health(value: float) -> void:
	_max_health = maxf(value, 1.0)
	_health = clampf(_health, 0.0, _max_health)
	health_changed.emit(_health, _max_health)


## Back to full — the repair kit, and what every respawn does.
func heal_to_full() -> void:
	if _is_dead:
		return
	set_health(_max_health)


# --- Combat (docs/PROTOCOL.md "battle.damaged" / "battle.killed") ------------------------------


## True while the tank can drive, fire and be hit: alive means health above zero and no death
## pending. [WeaponTargetSystem] scores a target by `get_health() <= 0` rather than by this, so the
## two agree by construction — a dead tank's health is 0.
func is_alive() -> bool:
	return not _is_dead and _health > 0.0


## Takes [param amount] HP off the tank and returns what was really taken (0 while it is dead or
## already empty). [param source_id] is the player id to credit the kill to, passed straight to
## [signal died]; "" for a suicide or a fall.
##
## [b]This is the OFFLINE path, and only that.[/b] In a battle with a server the damage roll,
## the subtraction and the kill are all the server's — the client is told the result through
## `battle.damaged` / `battle.killed`, which land in [method set_health] and [method apply_death]
## and never come through here. What does call it: the dev checks (tools/combat_check.gd resolves a
## weapon's own [signal Weapon.damage_dealt] against a target with it), and the local preview, where
## there is no server to ask. Keeping the two doors apart is what stops an offline experiment from
## quietly becoming a second, disagreeing authority on health.
##
## A NEGATIVE amount heals, because that is what [signal Weapon.damage_dealt] means by one
## (weapon.gd:36-38 — isida reports its heal as negative damage); the return value is then negative
## too. A heal never revives a dead tank: only the respawn does.
func apply_damage(amount: float, source_id: String = "") -> float:
	if not is_alive() or is_spawn_protected() or not is_finite(amount):
		return 0.0
	if amount < 0.0:
		var healed: float = minf(-amount, _max_health - _health)
		if healed <= 0.0:
			return 0.0
		set_health(_health + healed)
		return -healed
	var taken: float = minf(amount, _health)
	if taken <= 0.0:
		return 0.0
	set_health(_health - taken)
	if _health <= 0.0:
		apply_death(source_id)
	return taken


## The tank died: `battle.killed` from the server, or health reaching 0 on the offline path.
## [param killer_id] is credited on [signal died] and [param respawn_seconds] is how long the tank
## stays dead — the wire's own `respawnInMs` when the battle screen is passing a `battle.killed`
## through, [constant DEFAULT_RESPAWN_SECONDS] otherwise. A [param respawn_seconds] of 0 arms no clock at all and
## the tank stays down until something else revives it; nothing in the game passes it, but a harness
## that wants a corpse to stand still can.
##
## What dying is, exactly: health to 0, the controls dead (the [member _is_dead] gate in
## [method _read_input] and [method _read_fire_input], which is one owner for it — `controls_enabled`
## belongs to the battle screen's top-bar dialogs (BattleScreen._set_dialog_open) and must not be
## fought over), the weapon released without notifying the
## wire and its effects stopped, and the three weapon seams cleared. The pending knockback is kept: it lands on the next
## step, as RSC's `TankModel.die` / `Tank.kill` leave the body's accumulators alone (`TankModel.as:1072-1100` `die`;
## `Tank.kill`, `Tank.as:715-725`) — the killing hit pushes the corpse (S contract WC-4, TR-28).
## The hull keeps its suspension and rolls to a stop on the drive's own coast branch — after RSC's one physical response
## to a death, the kick ([method _advance_death_kick]: the summed forces cleared, +5 m/s up and a (2, 2, −2) rad/s spin,
## [constant DEATH_EFFECT_DELAY] after the death, applied by the owning client only; `Nyf.as:70-73`). The delayed death
## effect plays the kill sound and the blast and puts the dead skin on ([method _wreck_material_for]). Until
## [constant CORPSE_SECONDS] after the death the wreck stays solid — other tanks collide with it and stand on it, weapons
## stop on its hit volume ([method is_solid_tank]; RSC keeps a dead tank in groups 11, `TankModel.as:1094`, owner
## decision r5) — fading out over its last [constant CORPSE_FADE_SECONDS]; then it is hidden and parked out of every
## collision (RSC Nava.as:54-63, TankModel.as:1098).
##
## The camera is locked where it is (`followCameraController.setLocked(true)`, BattlefieldModel.as:1176-1179) until
## the next spawn's `battle.spawn.prepare` starts the fly camera ([method prepare_spawn]); an offline death starts it
## itself [constant RESPAWN_SPAWN_DELAY_SECONDS] before its respawn.
##
## Calling it on an already dead tank does nothing, so a `battle.killed` that arrives twice (or
## after the offline path has already killed the tank) costs one comparison.
func apply_death(killer_id: String = "", respawn_seconds: float = DEFAULT_RESPAWN_SECONDS) -> void:
	if _is_dead:
		return
	_is_dead = true
	_death_age = 0.0
	_death_effect_played = false
	_death_physics_age = 0.0
	_death_kick_pending = true
	_separation_left = 0.0
	# Keep the exact last rendered view while the explosion plays. In particular,
	# don't reset the follow spring or orbit around the drifting wreck.
	_respawn_camera_flight.begin(_camera_arm.global_transform)
	set_spawn_protection(0.0)
	# FIRST, before the tank is torn down: `Tank.kill()` sets `sounds.enabled = false` and only then
	# removes the effect (client-to-original/.../Tank.as:390-393). The TankiVerse fork reverses the two
	# and leaves a respawned tank mute, which is the bug [TankAudio] is written not to reproduce.
	if _tank_audio != null and is_instance_valid(_tank_audio):
		_tank_audio.set_enabled(false)
	_respawn_left = maxf(respawn_seconds, 0.0)
	set_health(0.0)
	_fire_held = false
	_trigger_was_held = false
	# Mouse control: LocalTurretController.disable() as the tank leaves the battle (RotatingTurretModel.as:128-137,
	# LocalTurretController.as:147-160) — the camera follows the turret again — and the camera lock of the death drops
	# the wheel's queue (FollowCameraController.setLocked, :246-252). ASSUMPTION: at the kill, the reference's removal
	# being later. The capture itself stays; the respawn's placement re-seeds from it (teleport_to).
	_mouse_look_active = false
	_look_around_held = false
	_mouse_wheel_seconds = 0.0
	mouse_shot_held = false
	if _weapon != null and is_instance_valid(_weapon):
		# notify = false: this is not the player letting go, so no `battle.shot.stop` is owed for it.
		_weapon.deactivate(Time.get_ticks_msec(), false)
		_weapon.stop_effects()
	clear_movement_multiplier()
	_thermal_turret_multiplier = 1.0
	# supplies port (docs/SUPPLIES_SPEC.md §4.3, G13): a death ends the nitro at once — the server clears every effect at
	# the kill (TankKillModel.java:231 clearEffects), and its `battle.effect.ended` would only come after this.
	clear_speed_boost(true)
	set_chassis_locked(false)
	set_turret_rate_multiplier(1.0)
	# A dead tank is not on fire: the vulcan's burn goes out at once. RSC's temperature tint holds until the delayed
	# death effect resets it (AS/obfuscation/fafiqu/Nyf.as:63-71 → TankSkin.qafubohy → womevuni, TankSkin.as:215-239;
	# [method _advance_life_presentation]).
	_put_out_burn()
	_apply_life_presentation()
	# The respawn clock runs on idle frames like the reload and the boost; a tank killed before the
	# battle placed it still gets one that runs.
	set_process(true)
	died.emit(killer_id, _respawn_left)


## Seconds until the respawn puts the tank back, 0 when it is alive (or when the clock has run out
## but the frame that acts on it has not come round yet).
func get_respawn_seconds_left() -> float:
	return _respawn_left


## A new life on the remembered spawn, for the OFFLINE paths and the tools: the tank is placed and made a phantom
## for [param protection_seconds] (0 = a normal tank at once). A tank that is not dead ignores it, so a repeated call
## cannot teleport a living tank. Online the server's `battle.respawned` goes through [method apply_server_respawn].
func apply_respawn(protection_seconds: float = ACTIVATION_DELAY_SECONDS) -> void:
	if not _is_dead:
		return
	_respawn()
	set_spawn_protection(protection_seconds)
	respawned.emit()


## Makes the tank a phantom ("newcome") whose activation clock is [param seconds]; 0 or less makes it a normal tank
## at once. A dead tank is never a phantom.
func set_spawn_protection(seconds: float) -> void:
	var left: float = maxf(seconds, 0.0) if is_finite(seconds) and not _is_dead else 0.0
	var was_phantom: bool = _phantom
	_phantom = left > 0.0
	_spawn_protection_left = left
	if _phantom and _weapon != null and is_instance_valid(_weapon):
		_weapon.deactivate(Time.get_ticks_msec(), false)
		_weapon.stop_effects()
	_apply_life_presentation()
	spawn_protection_changed.emit(is_spawn_protected(), _spawn_protection_left)
	if was_phantom and not _phantom and not _is_dead:
		activated.emit()


## True while the tank is a phantom: on the field, not firing and not hittable.
func is_spawn_protected() -> bool:
	return _phantom and not _is_dead


## Seconds left of the phantom's activation delay (0 once it may ask to be activated, and for a normal tank).
func get_spawn_protection_seconds_left() -> float:
	return _spawn_protection_left


func is_dead() -> bool:
	return _is_dead


## The life's collision: a phantom and a wreck keep map contact but leave the active tanks' layer (bonuses, mines,
## objectives: RSC's dead groups drop BONUS_WITH_TANK, `TankModel.as:1094`); the hit volume is on the weapons' layer
## while the tank is solid ([method is_solid_tank]: alive and active, or a standing wreck); a tank that is off the field
## ([method is_off_field]) collides with nothing at all — the removed corpse costs nothing until the respawn.
func _apply_life_presentation() -> void:
	collision_layer = 0 if _is_dead or is_spawn_protected() else _alive_collision_layer
	if is_off_field():
		collision_mask = 0
	else:
		collision_mask = (_alive_collision_mask & ~2) if _is_dead or is_spawn_protected() else _alive_collision_mask
	# The weapons' targets: an active tank's boxes are in group WEAPON (`bagubado`, `Tank.as:958-966`; the turret boxes
	# `& WEAPON`, `:807-815`), a phantom's are not (`jafipefy`, `:948-956`), and a dead tank keeps them until its corpse
	# is removed (`TankModel.as:1094,1098`).
	if _hit_volume != null:
		_hit_volume.collision_layer = TANK_HIT_LAYER if is_solid_tank() else 0
	if not is_instance_valid(_visual):
		return
	_visual.visible = not _is_dead or _death_age < CORPSE_SECONDS
	var wreck: bool = _is_dead and _death_effect_played
	# The corpse's last 0.5 s (Nava.as:54-63): the dead skin on its alpha twins. Until then it stays on the opaque
	# living shaders, so the wreck casts and takes shadows like a tank.
	_corpse_fading = wreck and corpse_alpha(_death_age) < 1.0
	# The phantom is half transparent, and that is its materials' own alpha (TankParts.phantom_material_for): the Mobile
	# renderer ignores GeometryInstance3D.transparency, so setting it to 0.5 drew the phantom as opaque as an active tank
	# (owner request of 2026-10-14, "fix player spawns without phantom").
	var phantom: bool = is_spawn_protected() and not wreck
	for mesh: MeshInstance3D in _burn_meshes:
		if not is_instance_valid(mesh):
			continue
		var life: Material = _life_materials.get(mesh.get_instance_id(), null) as Material
		mesh.transparency = 0.0
		if _corpse_fading:
			mesh.material_override = _corpse_fade_material_for(mesh)
		elif wreck:
			mesh.material_override = _wreck_material_for(mesh)
		elif phantom:
			mesh.material_override = TankParts.phantom_material_for(life)
		else:
			mesh.material_override = life
	if _corpse_fading:
		_write_corpse_alpha(corpse_alpha(_death_age))


## RSC `TankSkin.puqym()` for the weapon rules (`AS/alternativa/tanks/battle/objects/tank/tankskin/TankSkin.as:277-280`):
## 1 while the tank is not dead, the corpse's fade once it is ([method corpse_alpha], `Nava.as:54-63`). Read by shaft's
## aimed shot, which walks through a tank part whose skin is not fully opaque (`WP/shaft/Hora.as:559`).
func wreck_alpha() -> float:
	return corpse_alpha(_death_age) if _is_dead else 1.0


## RSC's corpse alpha [param death_age] seconds after the kill: 1 until the last [constant CORPSE_FADE_SECONDS] of
## [constant CORPSE_SECONDS], then linearly to 0 (`clamp((end − now) / 500, 0, 1)`,
## AS/alternativa/tanks/models/tank/spawn/Nava.as:54-63).
static func corpse_alpha(death_age: float) -> float:
	return clampf((CORPSE_SECONDS - death_age) / CORPSE_FADE_SECONDS, 0.0, 1.0)


## The dead skin of [param mesh] (RSC's `qafubohy`, AS/alternativa/tanks/battle/objects/tank/tankskin/TankSkin.as:215-221):
## the hull and the turret keep their own paint material with the dead colormap 97860 in place of the paint, their
## lightmap and details kept (`vifucuqir` → `getPaint(97860, part)`, AS/obfuscation/zosehicat/Now.as) — on the part's
## LIVING shader, so the wreck is drawn as opaquely as a tank — and BOTH treads wear the hull's own dead paint material
## (`besu(wala.cipic, wala.cipic)`): a paint, not a TrackMaterial, so a dead tread does not scroll. One copy per part,
## per tank, cached ([member _wreck_materials]); a part with no shader material (the fallback tank) is darkened.
func _wreck_material_for(mesh: MeshInstance3D) -> Material:
	var part: MeshInstance3D = _dead_skin_part(mesh)
	var key: int = part.get_instance_id()
	if _wreck_materials.has(key):
		return _wreck_materials[key] as Material
	var original: Material = _life_materials.get(key, null) as Material
	if original == null:
		original = part.get_active_material(0)
	var result: Material = original.duplicate() as Material if original != null else StandardMaterial3D.new()
	var paint: ShaderMaterial = result as ShaderMaterial
	if paint != null and paint.get_shader_parameter(&"colormap_texture") != null:
		var dead_paint: Texture2D = load(DEAD_PAINT_PATH) as Texture2D
		var details: Texture2D = paint.get_shader_parameter(&"details_texture") as Texture2D
		if dead_paint != null:
			paint.set_shader_parameter(&"colormap_texture", dead_paint)
			if details != null:
				paint.set_shader_parameter(&"colormap_uv_scale", details.get_size() / dead_paint.get_size())
	elif result is BaseMaterial3D:
		(result as BaseMaterial3D).albedo_color *= Color(0.3, 0.3, 0.3, 1.0)
	_wreck_materials[key] = result
	return result


## The dead skin's alpha twin for the corpse's fade ([member _corpse_fade_materials]): the part's dead copy
## ([method _wreck_material_for]) on its shader's alpha variant ([method TankParts.alpha_shader_for], the spawn
## phantom's), which [method _advance_corpse_fade] writes the corpse's alpha to; a plain material's copy is alpha
## blended. The treads share the hull body's twin, as they share its copy.
func _corpse_fade_material_for(mesh: MeshInstance3D) -> Material:
	var part: MeshInstance3D = _dead_skin_part(mesh)
	var key: int = part.get_instance_id()
	if _corpse_fade_materials.has(key):
		return _corpse_fade_materials[key] as Material
	var dead: Material = _wreck_material_for(part)
	var twin: Material = dead
	var dead_paint: ShaderMaterial = dead as ShaderMaterial
	var variant: Shader = TankParts.alpha_shader_for(dead_paint.shader) if dead_paint != null else null
	if variant != null:
		twin = dead_paint.duplicate() as ShaderMaterial
		(twin as ShaderMaterial).shader = variant
	elif dead is BaseMaterial3D:
		twin = dead.duplicate() as BaseMaterial3D
		(twin as BaseMaterial3D).transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_corpse_fade_materials[key] = twin
	return twin


## The part whose dead skin [param mesh] wears: the hull's body for the two treads (TankSkin.as:215-221), itself otherwise.
func _dead_skin_part(mesh: MeshInstance3D) -> MeshInstance3D:
	if _hull_root == null or mesh.get_parent() != _hull_root:
		return mesh
	if mesh.name != StringName(TankModel.TRACK_LEFT_NAME) and mesh.name != StringName(TankModel.TRACK_RIGHT_NAME):
		return mesh
	var body: MeshInstance3D = _hull_root.get_node_or_null(NodePath(TankModel.BODY_NAME)) as MeshInstance3D
	return body if body != null else mesh


func _advance_life_presentation(delta: float) -> void:
	if _phantom and not _is_dead:
		_spawn_protection_left = maxf(_spawn_protection_left - delta, 0.0)
		# Online only the server's `battle.activated` ends a phantom: RSC activates it 3 000 ms after the spawn on the
		# server's clock, whatever it overlaps (`K/commands/handlers/BattleHandler.kt:170-171`). Offline (the tools, the
		# preview) its own clock does the same.
		if _spawn_protection_left <= 0.0 and not authoritative_respawn:
			activate()
	if not _is_dead:
		return
	_death_age += delta
	if not _death_effect_played and _death_age >= DEATH_EFFECT_DELAY:
		_death_effect_played = true
		# RSC's delayed death effect (AS/obfuscation/fafiqu/Nyf.as:43-45, :63-76): the kill sound at the turret and the
		# blast (tank_death_effect.gd), the dead skin below.
		DeathEffect.play(self)
		# The dead skin wears no temperature (Nyf.as:63-71 → TankSkin.qafubohy → womevuni, TankSkin.as:215-239).
		clear_temperature()
		_apply_life_presentation()
	if _death_effect_played and _visual.visible:
		_advance_corpse_fade()
	if _death_age >= CORPSE_SECONDS and _visual.visible:
		# The corpse has faded out and is removed (Nava.as:54-63, TankModel.as:1098): hidden, and out of every collision until
		# the respawn.
		_apply_life_presentation()


## The corpse's fade this frame (AS/alternativa/tanks/models/tank/spawn/Nava.as:54-63): nothing while its alpha is 1;
## on the first frame below 1 the parts go onto their alpha twins ([method _apply_life_presentation]), and from then on
## the twins carry the alpha. RSC's `setAlpha` sets the hull's and the turret's alpha (TankSkin.as:270-275).
func _advance_corpse_fade() -> void:
	var alpha: float = corpse_alpha(_death_age)
	if alpha >= 1.0:
		return
	if not _corpse_fading:
		_apply_life_presentation()
		return
	_write_corpse_alpha(alpha)


## [param alpha] on every alpha twin of the dead skin: the phantom variant's `phantom_alpha`, or a plain twin's albedo.
func _write_corpse_alpha(alpha: float) -> void:
	for twin: Variant in _corpse_fade_materials.values():
		if twin is ShaderMaterial:
			(twin as ShaderMaterial).set_shader_parameter(&"phantom_alpha", alpha)
		elif twin is BaseMaterial3D:
			var plain: BaseMaterial3D = twin as BaseMaterial3D
			plain.albedo_color = Color(plain.albedo_color, alpha)


# --- The three seams the weapon families asked for ---------------------------------------------


## Scales the turret's speed and acceleration caps by [param factor] — published by [SpinupWeapon]
## (vulcan), which computes `weaponTurnDecelerationCoeff + (1 − state) × (1 − coeff)` every tick and
## until now had nowhere to put it (MachineGunModel.as:509-519). 1.0 is the neutral default and the
## value every other turret leaves in place; the factor is clamped to 0..1 because the original only
## ever *slows* a turret with it.
func set_turret_rate_multiplier(factor: float) -> void:
	_turret_rate_multiplier = clampf(factor, 0.0, 1.0)


func get_turret_rate_multiplier() -> float:
	return _turret_rate_multiplier


## The turret's own max speed and acceleration while a weapon holds absolute ones ([method set_turret_limits]), or
## x < 0 while none does.
var _turret_limits_saved: Vector2 = Vector2(-1.0, -1.0)


## Absolute turret limits, rad/s and rad/s², in place of the turret's own — published by [ShaftWeapon] while scoped:
## RSC sets the turret's max speed and acceleration outright there (`Rib.setMaxTurnSpeed` / `setTurnAcceleration`,
## `AS/obfuscation/garud/Rib.as:382-403`, from `O/gitepy/Pys.as:106-108` and `O/gitepy/Mafew.as:94,107-112`;
## docs/RSC_PORT_SPEC.md §3.10 SH12). The multipliers still apply on top. [method clear_turret_limits] restores them;
## a turret swap ([method apply_turret_stats]) drops the hold.
func set_turret_limits(max_speed: float, acceleration: float) -> void:
	if _turret_limits_saved.x < 0.0:
		_turret_limits_saved = Vector2(_turret_turn_rate, _turret_turn_acceleration)
	_turret_turn_rate = maxf(max_speed, 0.0)
	_turret_turn_acceleration = maxf(acceleration, 0.0)
	var cap: float = _turret_turn_rate * _turret_rate_multiplier * _thermal_turret_multiplier
	_turret_rate = clampf(_turret_rate, -cap, cap)


## The turret's own max speed and acceleration again (RSC `setMaxTurnSpeed(turretRotationSpeed, true)`,
## `O/gitepy/Pys.as:141-142`, `O/gitepy/Mafew.as:173-174`).
func clear_turret_limits() -> void:
	if _turret_limits_saved.x < 0.0:
		return
	_turret_turn_rate = _turret_limits_saved.x
	_turret_turn_acceleration = _turret_limits_saved.y
	_turret_limits_saved = Vector2(-1.0, -1.0)


## Locks the chassis CONTROLS: no throttle and no steer, the turret still turns (by its own keys, and by the
## steer keys as the original lets them, see [method _read_input]) — published by [ShaftWeapon]
## while its aimed mode is up. RSC's scope locks the controls only (owner decision r7, O-R7; it supersedes A-27):
## `Pys.enter` → `stopMovement()` + `finypa(true)` (`O/gitepy/Pys.as:104-105`; `WP/shaft/Hora.as:392-396`) sets the
## chassis' `pojiv` (`AS/alternativa/tanks/battle/objects/tank/Tank.as:682-685`), which zeroes the drive and turn
## controls (`O/zuhelo/Havyra.as:110-118,176-177`), and `legify` frees them (`Hora.as:425-435`). The body goes on being
## simulated: it coasts on the drive's brake, slides, rides a carrier, and takes knockback (`Tank.tyvedyz` has no lock
## test, `Tank.as:421-429`) and its own recoil (`Hora.as:655-661`).
##
## It is applied after the axes are read, so it holds against the keyboard AND against a tool's
## [method set_input_override] — a lock that an override could drive through would not be a lock. It
## does not touch the fire action: the whole point of the sniper mode is to shoot from it.
##
## Mouse control: the aim takes the turret from the mouse look (LocalShaftController.onAimingStart →
## LocalTurretController.disable(), :92-110) and its end gives it back, re-seeded from the turret when
## the mouse is captured (onAimingStop → enable() → addMouseLockListener → onMouseLock(true), :113-127;
## BattleInputServiceImpl.as:395-406). Shaft's own mouse state starts and ends with the aim.
func set_chassis_locked(locked: bool) -> void:
	if locked == _chassis_locked:
		return
	_chassis_locked = locked
	_shaft_mouse_delta = Vector2.ZERO
	_turret_local_target_active = false
	if locked:
		_mouse_look_active = false
	elif _mouse_locked and not _is_dead and is_inside_tree():
		_seed_mouse_look()


func is_chassis_locked() -> bool:
	return _chassis_locked


## The hull half of a speed effect: the speed and yaw-rate cap TARGETS are multiplied by these factors. The
## freeze slow writes it through [method apply_freeze_slow]; tools write it directly. 1.0 leaves an axis alone.
##
## Targets and not caps, exactly like [method apply_speed_boost]: the caps then ramp at the model's own
## SPEED_CAP_RISE / SPEED_CAP_FALL and TURN_CAP_RISE / TURN_CAP_FALL, which are RSC's own smoothers
## (`Myba(100, 1000)` cm/s² and `Myba(0.3, 10)` rad/s², `AS/alternativa/tanks/battle/objects/tank/Tank.as:244-245`,
## `Myba.as:26-59`, stepped in `runBeforePhysicsUpdate`, `Tank.as:1028-1038`). A slow therefore composes with a
## running nitro instead of overwriting it — the two factors multiply (ASSUMPTION A-20, docs/RSC_PORT_SPEC.md §8.2:
## RSC replaces the whole spec, which comes to the same caps while only one effect runs).
##
## Recovery is the server's: RSC restores ×1.0 3.5 s after the freezer stops (`FreezeWeaponHandler.kt:91-99`).
## Here the factor stays until somebody writes another one or the tank dies or respawns.
func set_movement_multiplier(speed_factor: float, turn_factor: float) -> void:
	_slow_speed_factor = maxf(speed_factor, 0.0)
	_slow_turn_factor = maxf(turn_factor, 0.0)
	_write_cap_targets()


## Back to 1.0 / 1.0 — the freeze wore off, the tank died, or it came back.
func clear_movement_multiplier() -> void:
	set_movement_multiplier(1.0, 1.0)


## The two factors as (speed, turn); (1, 1) while nothing is slowing the tank.
func get_movement_multiplier() -> Vector2:
	return Vector2(_slow_speed_factor, _slow_turn_factor)


## The freeze slow, the entry point of docs/RSC_PORT_SPEC.md §3.5 ST6 / §4.7: the server's `slowFactor` — 0.3 on a
## victim's first freeze hit, 1.0 when it wears off — standing in for RSC's `change_spec_tank`, which the freeze
## handler sends with the victim's own `speed`, `turnSpeed` and `turretRotationSpeed` × that factor and every other
## field unchanged (`K/battles/weapons/FreezeWeaponHandler.kt:29-47,74-76,96-99`). The RSC client applies it in
## `TankModel.gace` (`AS/alternativa/tanks/models/tank/TankModel.as:1403-1414`) with `immediate = false` whatever
## the server said (`BC:1497-1513`):
##   * hull max speed and max turn speed — through the smoothers, so they fall at 10 m/s² / 10 rad/s² and come
##     back at 1 m/s² / 0.3 rad/s² ([method set_movement_multiplier]; `Tank.as:244-245,768-800`);
##   * turret max speed — at once (`setMaxTurnSpeed(v, true)`, `AS/obfuscation/garud/Rib.as:382-393`), the turret's
##     current rate clamped to it now; its ACCELERATION is not touched.
## ASSUMPTION A-20: a multiplier on top of the hull's own numbers instead of RSC's whole-spec replacement; the caps
## it produces are the same. The temperature that comes with the slow is [method apply_temperature] and slows
## nothing. A dead tank takes no slow; a death and a respawn clear it (RSC's spawn applies the tank's own spec
## immediately, `TankModel.as:1057`).
func apply_freeze_slow(factor: float) -> void:
	var slow: float = clampf(factor, 0.0, 1.0) if not _is_dead else 1.0
	set_movement_multiplier(slow, slow)
	_thermal_turret_multiplier = slow
	var cap: float = _turret_turn_rate * _turret_rate_multiplier * _thermal_turret_multiplier
	_turret_rate = clampf(_turret_rate, -cap, cap)


## The freeze slow's turret factor ([method apply_freeze_slow]); 1.0 while nothing is slowing the turret.
func get_freeze_slow() -> float:
	return _thermal_turret_multiplier


## The equipped turret's reload time in seconds (`reloadSeconds` from the catalog).
func get_reload_seconds() -> float:
	return _reload_seconds


## The gauge the HUD's yellow bar draws (BATTLE_HUD_SPEC §2): 0 right after a shot, walking to 1
## over [method get_reload_seconds], and 1 while the weapon is ready. With a weapon mounted it is
## the weapon's own indicator — the same number for a gun, and the energy or heat gauge for the
## families that have one, which is what the original drew in this bar (docs/WEAPONS_SPEC.md §2.11).
func get_reload_progress() -> float:
	if _weapon != null:
		return _weapon.get_indicator(Time.get_ticks_msec())
	if _reload_seconds <= 0.0 or _reload_left <= 0.0:
		return 1.0
	return clampf(1.0 - _reload_left / _reload_seconds, 0.0, 1.0)


func is_reload_ready() -> bool:
	if _weapon != null:
		return _weapon.is_ready(Time.get_ticks_msec())
	return _reload_left <= 0.0


## The fire action as one tap (a call from a dev tool or the HUD; the player's own key goes through
## [method _read_fire_input] as press and release edges). Returns false and does nothing while the
## weapon is not ready, and true — after the weapon resolved its shot and [signal reload_started]
## went out — when the shot went off.
##
## The weapon is the only clock. Its `try_fire()` is the original's press-tick-release of a single
## tap (WeaponCommonModel.as:163), and the HUD cycle this screen keeps is started by the weapon's own
## [signal Weapon.shot_fired] (see [method _on_weapon_shot_fired]) from the weapon's own reload, so
## the bar and the gate can never disagree. The cycle below it runs only for a turret the weapon
## catalog does not know yet, which then keeps exactly the behaviour it had before weapons existed.
func fire() -> bool:
	if not is_alive() or is_spawn_protected():
		return false
	if _weapon != null:
		return _weapon.try_fire(Time.get_ticks_msec())
	if _reload_left > 0.0:
		return false
	_reload_left = _reload_seconds
	# The clock is switched on by spawn_at(); a caller that fires before the battle placed the tank
	# still gets a cycle that runs.
	set_process(true)
	reload_started.emit(_reload_seconds)
	if _reload_left <= 0.0:
		# A turret with no reload time at all is ready again in the same frame.
		reload_ready.emit()
	return true


## A supply effect (the speed boost) that raises the speed and turn caps by these factors for
## [param duration] seconds. Calling it again replaces the running effect; a factor of 1 leaves that
## axis alone.
##
## With [param immediate] (every nitro: the supply, a crate, the join snapshot) the two CAPS snap to
## the new targets at once — the reference's `setMaxSpeed(speed, immediate = true)` on
## `change_spec_tank {…, immediate: true}` (client-main alternativa/tanks/vehicles/tanks/Tank.as:839-850,
## TankModel.as:1661-1666; server-main json/JSONUtils.java:1065-1072, battles/effects/impl/NitroEffect.java:23-27).
## Owner request of 2026-09-24: TankiVerse parity — this reverses PHYSICS_SPEC §2's earlier "through the model's own
## ramp" (docs/SUPPLIES_SPEC.md D27). Without it only the ramp's *target* is written and the caps climb at the model's
## own 1 m/s² and 0.3 rad/s² (kept for the tools that drive the ramp itself).
##
## Online the server's `battle.effect.ended {nitro}` ends the boost ([method clear_speed_boost]); [param duration] is
## only the safety net that ends it if that message never comes.
##
## Both axes stay in the signature because the ramp model has both, but the game passes the
## original's nitro (`Tank.as:675`, NitroEffect.java:24 `speed + speed/100·30`): [constant BattleScreen.SUPPLY_SPEED_FACTOR]
## 1.5 (the reference's 1.3, raised by the owner on 2026-11-05) and [constant BattleScreen.SUPPLY_TURN_FACTOR] 1.0 (NitroEffect
## sends the hull's own turnSpeed back unchanged).
## A running freeze slow MULTIPLIES with it (combat_check proof 7); the reference's end of a nitro resets the speed and
## so wipes a freeze — a quirk not copied.
func apply_speed_boost(speed_factor: float, turn_factor: float, duration: float, immediate: bool = false) -> void:
	_boost_speed_factor = maxf(speed_factor, 0.0)
	_boost_turn_factor = maxf(turn_factor, 0.0)
	_boost_left = maxf(duration, 0.0)
	_boost_immediate = immediate
	_write_cap_targets()
	if immediate:
		_snap_caps_to_targets()
	set_process(true)
	speed_boost_changed.emit(_boost_left > 0.0, _boost_left)


## Ends a running speed boost now. With [param immediate] the caps snap back down to the hull's own numbers (the
## reference's nitro end, `setMaxSpeed(…, true)` with the hull speed, NitroEffect.java:40-57); otherwise they ramp back
## down at 10 m/s² / 10 rad/s².
func clear_speed_boost(immediate: bool = false) -> void:
	if _boost_left <= 0.0:
		return
	_boost_left = 0.0
	_boost_immediate = false
	_write_cap_targets()
	if immediate:
		_snap_caps_to_targets()
	speed_boost_changed.emit(false, 0.0)


## The two caps jump to their targets (an immediate speed change, `Tank.setMaxSpeed(…, true)`). A cap above its new
## target is lowered at once; one below it is raised at once. The velocity itself is clamped by the next step's
## [method _integrate_velocity], as the reference's `maxSpeed` clamps the next physics tick.
func _snap_caps_to_targets() -> void:
	_speed_cap = max_speed
	_turn_cap = _turn_rate


func is_speed_boost_active() -> bool:
	return _boost_left > 0.0


## Seconds left of the running speed boost, 0 when none is.
func get_speed_boost_seconds_left() -> float:
	return _boost_left


## Hull heading in degrees: the yaw of the hull's forward axis, pitch and roll ignored. Refreshed
## once per physics step (and on every spawn) so a tank standing exactly on its nose — where the
## heading is undefined — keeps the last one it had instead of snapping the camera around.
func get_hull_yaw_degrees() -> float:
	return rad_to_deg(_hull_yaw)


func get_turret_yaw_degrees() -> float:
	return rad_to_deg(_turret_yaw)


## The same angle in radians, hull-relative and wrapped to −π..π — the unit `battle.tank.state`'s
## `turretYaw` is sent in (docs/PROTOCOL.md), so the battle screen reads it without a round trip
## through degrees.
func get_turret_yaw() -> float:
	return _turret_yaw


## The drive and turn control of the current step, after the death gate and the chassis lock: x is
## the throttle and y the steer, each exactly −1, 0 or +1 (every binding is digital, [method _read_input]).
## `TankModel.setControlState` reads the same two numbers as `moveDir = FORWARD − BACK` and
## `turnDir = LEFT − RIGHT` (`TankModel.as:1783-1784`). It is what `battle.tank.state` carries as
## `throttle` / `steer`, and what [method _audio_drive_state] hands the engine sound.
func get_control_state() -> Vector2i:
	return Vector2i(int(signf(_throttle)), int(signf(_steer)))


## Signed speed along the hull's forward axis in m/s (negative = reversing).
func get_forward_speed() -> float:
	return linear_velocity.dot(-global_basis.z)


## Signed speed along the hull's right axis in m/s — the sideways component the lateral grip bleeds.
func get_lateral_speed() -> float:
	return linear_velocity.dot(global_basis.x)


## Speed over the ground in m/s (the horizontal plane the cap works in), whatever way it points.
func get_planar_speed() -> float:
	return Vector2(linear_velocity.x, linear_velocity.z).length()


## The drift, in degrees: the angle between the hull's forward axis and its velocity, both flattened
## onto the ground plane (BATTLE_HUD_SPEC §1.6). 0 while the tank is too slow for the angle to mean
## anything, and folded into 0..90 so reversing reads as the same slip as driving forward.
func get_slip_angle_degrees() -> float:
	var velocity: Vector2 = Vector2(linear_velocity.x, linear_velocity.z)
	if velocity.length() < SLIP_MIN_SPEED:
		return 0.0
	var forward: Vector3 = -global_basis.z
	var heading: Vector2 = Vector2(forward.x, forward.z)
	if heading.length_squared() < 0.000001:
		return 0.0
	var degrees: float = rad_to_deg(absf(velocity.angle_to(heading)))
	return 180.0 - degrees if degrees > 90.0 else degrees


## Yaw rate about the hull's own up axis, rad/s (PHYSICS_SPEC §4 "Turn rate and spin-up").
func get_yaw_rate() -> float:
	return angular_velocity.dot(global_basis.y)


## The ramped speed cap in m/s. It equals [member max_speed] except while a supply effect has just
## raised the target or just expired, and it snaps on every spawn (PHYSICS_SPEC §2 "Caps ramp").
func get_speed_cap() -> float:
	return _speed_cap


## The ramped yaw-rate cap in rad/s, the turn half of [method get_speed_cap].
func get_turn_cap() -> float:
	return _turn_cap


## Turret rate relative to the hull, rad/s.
func get_turret_yaw_rate() -> float:
	return _turret_rate


# --- Mouse control (docs/CONTROLS_SPEC.md §3) ---------------------------------------------------
# What [BattleMouseControl] hands the tank — the original's listener calls — and what the tools and
# ShaftWeapon read back. See the class comment and the members' comments for the sources.


## The capture began ([param locked] true) or ended. LocalTurretController.onMouseLock (:115-124): on
## the capture the mouse look starts from where the turret points now, unless it is already on (a
## relock after a chat or a dialog keeps its direction), the tank is dead (its controller is disabled)
## or Shaft's aim has the turret. The end of a capture changes nothing here: the turret goes on holding
## its world direction until a keyboard turret key takes it ([method exit_mouse_look]).
func on_mouse_lock(locked: bool) -> void:
	_mouse_locked = locked
	if locked and not _mouse_look_active and not _chassis_locked and not _is_dead and is_inside_tree():
		_seed_mouse_look()


## One captured mouse movement of [param movement] screen pixels (Flash's movementX / movementY).
## In Shaft's aim it is saved for the weapon, the vertical inverted by the Shaft option
## (LocalShaftController.onMouseRelativeMovement, :261-265). Otherwise the mouse look turns by
## `−dx × sensitivity × MOUSE_SENS_MUL` (LocalTurretController.onMouseRelativeMovement, :126-134) and the
## camera's height shift by `dy × MOUSE_LOOK_SHIFT_SENS`, inverted by "Mouse turn vertical inversion"
## (FollowCameraController.onMouseRelativeMovement, :422-429, :474-477). A dead tank takes neither: its
## turret controller is disabled and its camera locked.
##
## Every pixel of every event counts the same: no curve, no smoothing, no dead zone, no clamp on the yaw,
## and nothing here knows the frame time. The camera shows this yaw as it is (CONTROLS_SPEC §3.4), so
## anything else put on this path would be felt as mouse acceleration.
func on_mouse_relative(movement: Vector2) -> void:
	if _is_dead:
		return
	if _chassis_locked:
		_shaft_mouse_delta += Vector2(movement.x,
			movement.y * (-1.0 if InputBindings.mouse_y_inverse_shaft_aim() else 1.0))
		return
	if not _mouse_look_active and is_inside_tree():
		_seed_mouse_look()
	_mouse_look_yaw = wrapf(_mouse_look_yaw - movement.x * float(InputBindings.mouse_sensitivity()) * MOUSE_SENS_MUL,
		-PI, PI)
	if _respawn_camera_flight.is_active():
		return
	_mouse_look_shift = clampf(_mouse_look_shift + movement.y * MOUSE_LOOK_SHIFT_SENS * _mouse_move_multiplier(),
		-MOUSE_LOOK_SHIFT_LIMIT, MOUSE_LOOK_SHIFT_LIMIT)
	_follow_camera.set_mouse_look_shift(_mouse_look_shift)


## The right button while captured (LOOK_AROUND): on the press the turret holds the hull-local yaw it has
## (LocalTurretController.as:47-60; in Shaft's aim, LocalShaftController.handleLookaround, :179-187).
func set_look_around(held: bool) -> void:
	if held == _look_around_held:
		return
	_look_around_held = held
	if held:
		_look_around_yaw = _turret_yaw


## A keyboard turret key while mouse look is on (LocalTurretController.rotateLeft / rotateRight / center,
## :83-113, and LocalShaftController.setDirectionalAmingType, :235-240): the camera follows the turret
## again and the keys own it. [BattleMouseControl] releases the capture beside this.
func exit_mouse_look() -> void:
	_mouse_look_active = false
	_look_around_held = false
	_turret_local_target_active = false


## One wheel event of Flash [param delta] (positive = rolled away from the player). The original's
## onMouseWheel (FollowCameraController.as:431-459), quirks kept: the inversion option flips it, a notch
## REPLACES the queue instead of adding to it, and a delta of exactly 1 is ignored; the queue then moves
## the camera down (positive) or up (negative) for `|delta| × 2` units ([method _advance_camera_pitch]).
func add_camera_wheel(delta: int) -> void:
	if _is_dead or _chassis_locked:
		return
	var value: int = delta * int(_mouse_move_multiplier())
	if value == 1:
		return
	_mouse_wheel_seconds = float(value * 2) * MOUSE_WHEEL_UNIT_SECONDS


## True while the turret follows the mouse (CAMERA_FOLLOWS_MOUSE).
func is_mouse_look_active() -> bool:
	return _mouse_look_active


## The mouse look's world yaw, radians (0 = world −Z, positive to the left, like [method get_turret_yaw]).
func get_mouse_look_yaw() -> float:
	return _mouse_look_yaw


func is_look_around_held() -> bool:
	return _look_around_held


## The hull-local yaw a held look-around keeps the turret on.
func get_look_around_yaw() -> float:
	return _look_around_yaw


## FollowCameraController's `mouseLookShift`, −1..1.
func get_mouse_look_shift() -> float:
	return _mouse_look_shift


## Shaft's MOUSE aiming type: the aim is up and the mouse is captured (LocalShaftController.onMouseLock,
## :242-259).
func is_mouse_aiming() -> bool:
	return _chassis_locked and _mouse_locked


## The mouse movement saved for Shaft since the last call, and zero after it (runLogic, :267-279).
func consume_shaft_mouse_delta() -> Vector2:
	var movement: Vector2 = _shaft_mouse_delta
	_shaft_mouse_delta = Vector2.ZERO
	return movement


## Turns the turret to the hull-local [param yaw] and holds it there (TARGET_ANGLE_LOCAL) — Shaft's mouse
## aiming; only while its aim has the chassis locked (the lock's end clears it).
func set_turret_local_target(yaw: float) -> void:
	if not _chassis_locked:
		return
	_turret_local_target = wrapf(yaw, -PI, PI)
	_turret_local_target_active = true


func _seed_mouse_look() -> void:
	_mouse_look_yaw = _flat_yaw(-get_turret_transform_interpolated().basis.z, wrapf(_hull_yaw + _turret_yaw, -PI, PI))
	_mouse_look_active = true


## `getMouseMoveMultiplier` (FollowCameraController.as:474-477).
static func _mouse_move_multiplier() -> float:
	return -1.0 if InputBindings.mouse_y_inverse() else 1.0


## The yaw of [param direction] on the ground plane (0 = −Z, positive to the left); [param fallback] when
## it points straight up or down.
static func _flat_yaw(direction: Vector3, fallback: float) -> float:
	if absf(direction.x) < 0.0001 and absf(direction.z) < 0.0001:
		return fallback
	return atan2(-direction.x, -direction.z)


## `getLocalDirectionFromWorldDirection` (Turret.as:212-217): the world yaw [param world_yaw] as the
## angle of its direction projected into the hull's frame [param hull_basis].
static func _hull_local_yaw(world_yaw: float, hull_basis: Basis) -> float:
	var local: Vector3 = hull_basis.transposed() * Vector3(-sin(world_yaw), 0.0, -cos(world_yaw))
	return atan2(-local.x, -local.z)


# --- Sound (docs/BATTLE_AUDIO_SPEC.md §2) -------------------------------------------------------


## Builds the tank's engine and turret sounds and starts them. The idle loop begins the moment the
## tank joins the battlefield, which is `SoundManager.addEffect` setting `enabled = true` on
## insertion (`sound/SoundManager.as:73-82`) and then `TankSounds.updateSounds` applying the cached
## IDLE mode (`sfx/TankSounds.as:128-150`).
func _build_tank_audio() -> void:
	if _tank_audio != null and is_instance_valid(_tank_audio):
		return
	_tank_audio = TankAudio.create(self)
	if _tank_audio != null:
		_tank_audio.set_enabled(not _is_dead)


## `Tank.enableTurretSound` (client-to-original Tank.as:370-373): the local shaft switches its turret whine off
## for its aiming mode and back on after it (ShaftWeapon.as:226, :606). A spawn switches it back on by itself
## ([method TankAudio.set_enabled], `Tank.spawn`, Tank.as:381).
func enable_turret_sound(enabled: bool) -> void:
	if _tank_audio != null and is_instance_valid(_tank_audio):
		_tank_audio.set_turret_sound_enabled(enabled)


## Feeds [TankAudio] the two things it reads, once per rendered frame — which is where the original
## does it too: `TankSounds.play` runs from `BattlefieldModel.playSpecialEffects`
## (`BattlefieldModel.as:1612-1615`) and the turret decision is taken a few lines earlier, in
## `updateTanks`.
func _drive_tank_audio() -> void:
	if _tank_audio == null or not is_instance_valid(_tank_audio):
		return
	var drive: Vector2i = _audio_drive_state()
	_tank_audio.set_drive_state(drive.x, drive.y)
	# `playTurretSound(tank.turretTurnSpeed != 0)` — DefaultTurretController.as:118. The rate, not
	# the key: the original's `stopTurret()` snaps it to zero the frame the key is released, so the
	# two are the same thing for a local tank and the rate is the only one a remote tank has.
	_tank_audio.set_turret_turning(not is_zero_approx(_turret_rate))


## The control bits [TankAudio] needs, as `TankModel.setControlState` reads them
## (`TankModel.as:1783-1784`): `moveDir = FORWARD − BACK` and `turnDir = LEFT − RIGHT`, each −1, 0
## or +1. Only whether they are non-zero matters to the engine, and the SIGN of the movement is
## discarded — reversing sounds exactly like driving forward.
##
## A [RemoteTank] needs no override: its `_throttle` and `_steer` are written from the control bits
## `battle.tank.state` carries, exactly where the original gets a remote tank's bits from
## (`TankModel.as:651-664`).
func _audio_drive_state() -> Vector2i:
	return get_control_state()


## Grounded suspension wheels of the last step, 0..10.
func get_wheel_contact_count() -> int:
	return _contact_count


## Mean ray travel of the grounded wheels last step (SUSPENSION_REST_LENGTH at rest), −1 in the air.
func get_ride_height() -> float:
	return _ride_height


## Grounded wheels of the last step that stand on another tank's box (spec §6.2 R1; tools).
func get_tank_wheel_count() -> int:
	return _tank_wheel_count


## Grounded wheels of the last step that stand on the map — RSC's static ray contact (`Halibukyd.as:60-71`; tools).
func get_static_wheel_count() -> int:
	return _static_wheel_count


## The surface frame of the last step: the mean velocity under the wheels and its angular estimate (spec §6.2 R2;
## zero on the map; tools).
func get_surface_velocity() -> Vector3:
	return _surface_velocity


func get_surface_angular_velocity() -> Vector3:
	return _surface_angular_velocity


## True while RSC's `slipperyMode` holds ([method _apply_map_friction]; tools).
func is_slippery() -> bool:
	return _slippery


## True while any suspension wheel is grounded — the RigidBody3D stand-in for the CharacterBody3D
## method of the same name, which the battle tools call.
func is_on_floor() -> bool:
	return _contact_count > 0


## True while the hull box touches something steeper than 60°.
func is_on_wall() -> bool:
	return _wall_contact


func get_wall_normal() -> Vector3:
	return _wall_normal


## How many times the tank was placed on its spawn (spawn_at() and every kill-height respawn).
func get_respawn_count() -> int:
	return _respawn_count


## The spawn passed to spawn_at() (IDENTITY before the first spawn).
func get_spawn_transform() -> Transform3D:
	return _spawn_transform


## Hull box actually in use (metres, width × height × length) — re-derived from TankModel.build().
func get_hull_size() -> Vector3:
	return Vector3(_hull_width, _hull_height, _hull_length)


## How far over the hull's top the local title (the HP and reload bars, the effects row) hangs: the 0.5 m this port's bars
## have always had (docs/BATTLE_HUD_SPEC.md §6.2 "Anchor").
const TITLE_LIFT_OVER_HULL_METRES: float = 0.5


## Where the LOCAL tank's title hangs (owner request of 2026-10-15: "the player's reload and HP bar should be focused on
## the weapon's centre, not the hull"): over the DRAWN turret mount - %TurretRoot's origin, the point the weapon turns
## about, where the reference hangs its UserTitle (Tank.as:1091-1096) and where [method RemoteTank.get_title_anchor] puts
## every other tank's - and not over the hull's middle, which a hull whose mount is off its centre made a visible
## miss. The HEIGHT is the one the bars always had: on level ground the point is [member _hull_height] + 0.5 m over
## the body origin, as before; only its place across the hull moved. It uses the interpolated pose
## ([method get_turret_transform_interpolated]) so the bars do not judder against a tank the renderer interpolates.
func get_title_anchor() -> Vector3:
	var mount_height: float = (_visual.transform * _turret_root.position).y
	return get_turret_transform_interpolated().origin \
		+ Vector3.UP * (_hull_height + TITLE_LIFT_OVER_HULL_METRES - mount_height)


## The equipped turret's weapon, or null when the catalog has no row for it. Dev tools read it to
## drive a shot without an input event (client/game/tools/weapon_check.gd).
func get_weapon() -> Weapon:
	return _weapon


## How many `muzzle*` markers the equipped turret carries: one for every turret of the catalog but
## twins, which has two (docs/WEAPONS_SPEC.md §2). 0 only when the model files are not on this
## machine — [method get_muzzle_local] answers with [constant FALLBACK_MUZZLE_LOCAL] all the same,
## so a weapon never has to branch on it.
func get_muzzle_count() -> int:
	return _muzzles.size()


## The [param index]th muzzle in %TurretRoot-local metres. TankParts sorts the markers by object
## name, so index 0 is `muzzle01` — the barrel a single-barrelled gun fires from. An index out of
## range, and a tank whose model is not on this machine, both give [constant FALLBACK_MUZZLE_LOCAL].
func get_muzzle_local(index: int) -> Vector3:
	if index < 0 or index >= _muzzles.size():
		return FALLBACK_MUZZLE_LOCAL
	return _muzzles[index]


## The turret skin this tank is DRAWN with — "" for the standard look, and also for a skin whose package is missing on
## this machine, because [method TankModel.build] falls back to the standard part and reports the skin it really
## used. A weapon reads it to dress its own effects (the railgun's charge glow is white on the "railgun_xt" skin).
func get_turret_skin() -> String:
	return str(_model_info.get("turret_skin", ""))


## The [param index]th muzzle as a world frame: the turret's own basis at the marker's world
## position, so its −Z is the shot direction, its +X the elevation axis a vertical auto-aim fan
## turns about, and its +Z the recoil direction. It follows the turret's yaw with no extra work,
## because %TurretRoot is the node that carries that yaw.
func get_muzzle_transform(index: int) -> Transform3D:
	var frame: Transform3D = _turret_root.global_transform
	frame.origin = frame * get_muzzle_local(index)
	return frame


## %TurretRoot's world frame as it is DRAWN: the hull's turret mount at its origin, the turret's yaw in
## its basis (−Z is where the gun points). On a rendered frame that is the physics-interpolated pose —
## not [member Node3D.global_transform], which is the last physics step's and would make anything
## redrawn from it every frame step at 60 Hz under a turret the renderer is interpolating (the reason
## [method _apply_camera_arm] reads it the same way). Inside a physics step there is nothing to
## interpolate, so it is the physics pose.
func get_turret_transform_interpolated() -> Transform3D:
	if Engine.is_in_physics_frame():
		return _turret_root.global_transform
	return _turret_root.get_global_transform_interpolated()


## Objectives port (docs/OBJECTIVE_MODES.md "Flags"): the turret's `fmnt` marker in %TurretRoot-local metres — where a
## carried CTF flag is mounted (client-main CTFFlag.update :139-160 reads `turretDescriptor.flagMountPoint`, the `fmnt`
## object of the turret model, TankModel.as:1706). ZERO when the model files are not on this machine.
func get_flag_mount_local() -> Vector3:
	var mount: Variant = _model_info.get("flag_mount", Vector3.ZERO)
	return mount if mount is Vector3 else Vector3.ZERO


## True when the turret's model names a `laser` marker (the Striker's only; TankParts.Part.has_laser).
func has_laser_marker() -> bool:
	return bool(_model_info.get("has_laser", false))


## The turret's `laser` marker in %TurretRoot-local metres — where the Striker's sight beam leaves the turret
## (docs/STRIKER_SPEC.md section 3). ZERO when the model names none ([method has_laser_marker]); a weapon then falls back
## to its first muzzle.
func get_laser_local() -> Vector3:
	var point: Variant = _model_info.get("laser", Vector3.ZERO)
	return point if point is Vector3 else Vector3.ZERO


# --- Input and presentation -------------------------------------------------------------------


## The HUD's own clock (BATTLE_HUD_SPEC §2), switched on by [method spawn_at]: the reload cycle and
## the supply boost are interface state, so they run on idle frames and stay smooth at the display's
## rate. The two things drawn per rendered frame rather than per physics step — the follow camera and
## the track scroll — are written here too. Nothing here touches the physics — the boost only moves
## the ramp's target.
func _process(delta: float) -> void:
	_advance_respawn(delta)
	_advance_life_presentation(delta)
	_read_fire_input()
	_drive_tank_audio()
	# The weapon's own clock. Integer milliseconds and an idle frame, because that is what the
	# original's weapons tick on (WEAPONS_SPEC §2.6); the shot itself only ever queues force, which
	# lands on the next physics step through apply_weapon_hit().
	if _weapon != null:
		_weapon.tick(Time.get_ticks_msec(), int(roundf(delta * 1000.0)))
	_advance_camera_pitch(delta)
	_apply_camera_arm(delta)
	_draw_track_scroll()
	_advance_burn(delta)
	_advance_temperature_tint(delta)
	_advance_highlight(delta)
	if _reload_left > 0.0:
		_reload_left = maxf(_reload_left - delta, 0.0)
		if _reload_left <= 0.0:
			reload_ready.emit()
	if _boost_left > 0.0:
		_boost_left = maxf(_boost_left - delta, 0.0)
		if _boost_left <= 0.0:
			_write_cap_targets()
			# supplies port: an immediate boost (nitro) also ends with a jump, as its server end would.
			if _boost_immediate:
				_boost_immediate = false
				_snap_caps_to_targets()
			speed_boost_changed.emit(false, 0.0)


## Presentation only. The input is *not* read here: Godot calls [method _integrate_forces] before
## the nodes' `_physics_process` of the same step, so a throttle read here would only reach the
## forces one physics frame later — 16.7 ms of latency the original does not have
## (`Tank.runBeforePhysicsUpdate` reads the axes and applies the forces in the same tick).
func _physics_process(delta: float) -> void:
	_update_hull_yaw()
	_advance_tracks(delta)
	_apply_map_friction()
	if _has_spawn and is_alive() and not _fall_reported and (global_position.y < _kill_height - KILL_MARGIN or is_in_map_kill_zone(global_position)):
		_fall_reported = true
		if authoritative_respawn:
			kill_height_reached.emit()
		else:
			apply_death()


## RSC's `slipperyMode` (O-C3, docs/RSC_PORT_SPEC.md §5.2): while no wheel stands on the map and the hull is soaring
## ([member _slippery], set in [method _integrate_forces] — `Tank.as:1035`), a contact of this body with a NON-movable
## body — the map — takes friction 0 (`ShapeContact.calculatePersistentFrameData`, `AS/alternativa/physics/ShapeContact.as:107-110`).
## The engine's only contacts of a tank body are with the static map (tanks are layer 2 / mask 1 and never meet each
## other in the engine), so the body's own friction is that contact's: 0 while slippery, the tank box's 0.2
## ([member _body_friction], `Cuqubyci.as:16`) otherwise (Godot combines a pair by the smaller value, as RSC's
## `ShapeContact.as:101-106`). RSC gives each of the hull's boxes its own material — the upper central box 1.0
## (`Cuqubyci.as:14,85`), the lower one and the chamfers 0.2 (`:16`) — and Godot has one friction per body, so a step whose
## every map contact was the upper box ([member _upper_box_only]: a hull on its roof, a wall met at upper-box height only)
## gives the body [constant UPPER_BOX_FRICTION] (ASSUMPTION A-P4). Written through the physics server, per body, only when
## it changes — the shared PhysicsMaterial of player_tank.tscn is never touched — and here, in `_physics_process`, which
## runs after this step's force callback and before the engine's solve of the same step.
func _apply_map_friction() -> void:
	var friction: float = 0.0 if _slippery else (UPPER_BOX_FRICTION if _upper_box_only else _body_friction)
	if friction == _friction_applied:
		return
	_friction_applied = friction
	PhysicsServer3D.body_set_param(get_rid(), PhysicsServer3D.BODY_PARAM_FRICTION, friction)


## Finds the two track surfaces TankModel put under the hull root and takes the numbers that drive
## them; called once per setup(), so a rebuilt tank never scrolls a freed MeshInstance3D.
func _bind_tracks() -> void:
	_track_left = _hull_root.get_node_or_null(NodePath(TankModel.TRACK_LEFT_NAME)) as MeshInstance3D
	_track_right = _hull_root.get_node_or_null(NodePath(TankModel.TRACK_RIGHT_NAME)) as MeshInstance3D
	_track_scroll_left_written = NAN
	_track_scroll_right_written = NAN
	_track_uv_per_metre = float(_model_info.get("track_uv_per_metre", 0.0))
	_track_half_width = maxf(float(_model_info.get("track_half_width", 0.0)), 0.0)
	_size_tread_state()
	_reset_track_scroll()


## Puts every mesh TankModel just built on the tank's own visual layer
## (GraphicsSettings.PLAYER_TANK_VISUAL_LAYER). A drop zone's ground decal reads it
## (GraphicsSettings.DROP_ZONE_DECAL_CULL_MASK leaves it out, so the icon is never painted on the tank
## standing on the zone); it was also what kept the tank out of the map's ReflectionProbe bake, before
## the probe was deleted with the GRAPHICS page's Reflections row (2026-09-23). Cameras cull nothing
## (all twenty layers), so the picture is unchanged.
## Called from setup(), after the model is built — a rebuilt tank is rebuilt from new nodes.
func _apply_visual_layer() -> void:
	var stack: Array[Node] = [_visual]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		var instance: VisualInstance3D = node as VisualInstance3D
		if instance != null:
			instance.layers = GraphicsSettings.PLAYER_TANK_VISUAL_LAYER
		for child: Node in node.get_children():
			stack.append(child)


## Finds the tank's skin surfaces: the hull's body and two tracks and the turret's body and (the vulcan's) barrel —
## every one TankModel built, and nothing a weapon added. They carry the per-tank state of the shared materials: the RSC
## temperature colour transform, the vulcan's burn, the supply highlight, the phantom and the wreck. Called from setup()
## after the model exists, so a rebuilt tank never writes to a freed MeshInstance3D.
func _bind_burn_meshes() -> void:
	_burn_meshes.clear()
	for root: Node3D in [_hull_root, _turret_root]:
		if root == null:
			continue
		for node_name: String in [TankModel.BODY_NAME, TankModel.BARREL_NAME, TankModel.TRACK_LEFT_NAME, TankModel.TRACK_RIGHT_NAME]:
			var mesh: MeshInstance3D = root.get_node_or_null(NodePath(node_name)) as MeshInstance3D
			if mesh != null:
				_burn_meshes.append(mesh)
	# A per-tank offset of the burn's noise, so two burning tanks of one model do not wear the same patches.
	var burn_seed: float = float(get_instance_id() % 997) * 0.02
	for mesh: MeshInstance3D in _burn_meshes:
		mesh.set_instance_shader_parameter(&"burn_seed", burn_seed)
	_write_burn_amount()
	_write_temperature_tint()


## The fire for the model just built: a new [TankBurnEffect] on the new hull and turret, which takes the
## heat over from the old one (a turret swap while burning keeps burning).
func _build_burn_effect() -> void:
	if _burn_effect != null and is_instance_valid(_burn_effect):
		remove_child(_burn_effect)
		_burn_effect.queue_free()
	_burn_effect = TankBurnEffect.create(self, _hull_root, _turret_root, _model_info)
	if _burn_effect != null:
		_burn_effect.set_amount(_burn_amount)


## Sets the tank on fire or puts it out: the vulcan's overheat (`battle.heat.changed`), drawn as the paint scorching and
## glowing where it is hottest (the tank shaders, tank_burn.gdshaderinc) and as smoke, embers and a flickering light
## ([TankBurnEffect]). The heat builds over [constant BURN_HEAT_SECONDS] and cools over [constant BURN_COOL_SECONDS].
## The vulcan only (lead ruling B3/D1 of the RSC port: the vulcan is not in RSC and keeps this DEST look); a firebird's
## heat is RSC's colour transform ([method apply_temperature]).
## Applied to whichever tank the server says is burning — the local one and every [RemoteTank] alike.
## The burn itself (the damage) is the server's; this is only what it looks like.
var _vulcan_burning: bool = false
## The server's heat and cold (`battle.temperature`), exact: what the colour transform eases toward, and what Isida's
## priority and the checks read.
var _temperature_heat: float = 0.0
var _temperature_cold: float = 0.0

func set_burning(burning: bool) -> void:
	_vulcan_burning = burning and not _is_dead
	_burn_target = 1.0 if _vulcan_burning else 0.0


## Hot: a firebird's heat on it, or the vulcan's own burn.
func is_burning() -> bool:
	return _temperature_heat > 0.0 or _vulcan_burning


## The vulcan's burn's current heat, 0 (cold) .. 1 (a full fire).
func get_burn_amount() -> float:
	return _burn_amount


## Neither hot nor cold any more, at once: the temperature, its colour transform (back to identity) and the vulcan's
## fire. RSC resets the transform when the dead skin goes on (AS/obfuscation/fafiqu/Nyf.as:63-71 → TankSkin.qafubohy →
## womevuni, TankSkin.as:215-239) and when the tank spawns (Tank.as:692-700, with the temperature zeroed).
func clear_temperature() -> void:
	_temperature_heat = 0.0
	_temperature_cold = 0.0
	_temperature_tint_multiplier = Vector3.ONE
	_temperature_tint_offset = Vector3.ZERO
	_write_temperature_tint()
	_put_out_burn()


## The vulcan's fire out at once.
func _put_out_burn() -> void:
	_vulcan_burning = false
	_burn_target = 0.0
	_burn_amount = 0.0
	_write_burn_amount()
	if _burn_effect != null and is_instance_valid(_burn_effect):
		_burn_effect.clear()


## The fire, for the checks and tools; null before setup().
func get_burn_effect() -> TankBurnEffect:
	return _burn_effect if _burn_effect != null and is_instance_valid(_burn_effect) else null


func _advance_burn(delta: float) -> void:
	if is_equal_approx(_burn_amount, _burn_target):
		return
	var seconds: float = BURN_HEAT_SECONDS if _burn_target > _burn_amount else BURN_COOL_SECONDS
	_burn_amount = move_toward(_burn_amount, _burn_target, delta / maxf(seconds, 0.001))
	_write_burn_amount()


## RSC's colour transform for [param temperature] in [−1, 1] (TankSkin.tuzidy, TankSkin.as:241-261): identity +
## |temperature| × (X − identity), X the hot transform above 0, the cold one below, identity at 0. Returns
## [multiplier, offset] (offset on the 0..1 scale).
static func temperature_tint_target(temperature: float) -> PackedVector3Array:
	if temperature == 0.0:
		return PackedVector3Array([Vector3.ONE, Vector3.ZERO])
	var multiplier: Vector3 = TEMPERATURE_HOT_MULTIPLIER if temperature > 0.0 else TEMPERATURE_COLD_MULTIPLIER
	var offset: Vector3 = TEMPERATURE_HOT_OFFSET if temperature > 0.0 else TEMPERATURE_COLD_OFFSET
	var share: float = absf(temperature)
	return PackedVector3Array([Vector3.ONE + (multiplier - Vector3.ONE) * share, offset * share])


## The colour transform shown now, [multiplier, offset].
func get_temperature_tint() -> PackedVector3Array:
	return PackedVector3Array([_temperature_tint_multiplier, _temperature_tint_offset])


## Eases the shown transform toward the server's temperature: RSC moves it 3 % of the way every rendered frame at 60 Hz
## (TankSkin.as:262-267), i.e. `1 − 0.97^(60·dt)` of the way for a frame of dt seconds, so 30 Hz and 60 Hz agree. The
## dead skin wears none (reset by the death effect, [method clear_temperature]), until the respawn.
func _advance_temperature_tint(delta: float) -> void:
	if _is_dead and _death_effect_played:
		return
	var target: PackedVector3Array = temperature_tint_target(_temperature_heat - _temperature_cold)
	if _temperature_tint_multiplier == target[0] and _temperature_tint_offset == target[1]:
		return
	var share: float = 1.0 - pow(1.0 - TEMPERATURE_EASE_PER_FRAME, delta * REFERENCE_FRAME_RATE)
	_temperature_tint_multiplier = _eased_tint(_temperature_tint_multiplier, target[0], share)
	_temperature_tint_offset = _eased_tint(_temperature_tint_offset, target[1], share)
	_write_temperature_tint()


## [param current] moved [param share] of the way to [param target], or the target itself once every component is
## within [constant TEMPERATURE_TINT_SNAP].
static func _eased_tint(current: Vector3, target: Vector3, share: float) -> Vector3:
	var eased: Vector3 = current.lerp(target, share)
	var gap: Vector3 = (target - eased).abs()
	return target if maxf(gap.x, maxf(gap.y, gap.z)) <= TEMPERATURE_TINT_SNAP else eased


# --- Supply highlight (owner request of 2026-10-14) ---------------------------------------------------------------

## How long the highlight lasts, seconds: it comes in, breathes twice (tank_instance.gdshaderinc, tank_highlight) and goes.
const SUPPLY_HIGHLIGHT_SECONDS: float = 1.6
## Seconds it takes to come in, and the second from which it starts going (it is gone at [constant SUPPLY_HIGHLIGHT_SECONDS]).
const SUPPLY_HIGHLIGHT_FADE_IN_SECONDS: float = 0.10
const SUPPLY_HIGHLIGHT_FADE_OUT_FROM: float = 0.55

## Seconds into the running highlight; below 0 = none running.
var _highlight_clock: float = -1.0
## The running highlight's colour, linear.
var _highlight_rgb: Color = Color.BLACK


## The envelope of a highlight [param clock] seconds old, 0..1: a quick smooth rise, a hold, a long smooth fall.
static func supply_highlight_strength(clock: float) -> float:
	if clock < 0.0 or clock >= SUPPLY_HIGHLIGHT_SECONDS:
		return 0.0
	var rise: float = smoothstep(0.0, SUPPLY_HIGHLIGHT_FADE_IN_SECONDS, clock)
	var fall: float = 1.0 - smoothstep(SUPPLY_HIGHLIGHT_FADE_OUT_FROM, SUPPLY_HIGHLIGHT_SECONDS, clock)
	return rise * fall


## Plays the highlight on the hull, turret, tracks and barrel — the whole tank and its weapon model — in
## [param color] (a supply's own colour, sRGB: SplashController.rgb_of). A new one restarts the clock. A dead or
## off-field tank takes none.
func play_supply_highlight(color: Color) -> void:
	if _is_dead or is_off_field():
		return
	_highlight_rgb = color.srgb_to_linear()
	_highlight_clock = 0.0
	_write_highlight(supply_highlight_strength(0.0))


## Ends a running highlight at once.
func stop_supply_highlight() -> void:
	if _highlight_clock >= 0.0:
		_highlight_clock = -1.0
		_write_highlight(0.0)


## The running highlight for the checks and tools: { running, clock, strength, color } ([param color] linear).
func get_supply_highlight() -> Dictionary:
	return {
		"running": _highlight_clock >= 0.0,
		"clock": _highlight_clock,
		"strength": supply_highlight_strength(_highlight_clock),
		"color": _highlight_rgb,
	}


func _advance_highlight(delta: float) -> void:
	if _highlight_clock < 0.0:
		return
	if _is_dead:
		stop_supply_highlight()
		return
	_highlight_clock += delta
	if _highlight_clock >= SUPPLY_HIGHLIGHT_SECONDS:
		stop_supply_highlight()
		return
	_write_highlight(supply_highlight_strength(_highlight_clock))


## Per instance, like the burn: the materials are shared by every tank on the map.
func _write_highlight(strength: float) -> void:
	var packed: Color = Color(_highlight_rgb.r, _highlight_rgb.g, _highlight_rgb.b, strength)
	var phase: float = maxf(_highlight_clock, 0.0)
	for mesh: MeshInstance3D in _burn_meshes:
		if is_instance_valid(mesh):
			mesh.set_instance_shader_parameter(&"highlight_color", packed)
			mesh.set_instance_shader_parameter(&"highlight_phase", phase)


## Per instance, like the track scroll: the paint, track and barrel materials are cached and shared by
## every tank on the map, so the level lives on the MeshInstance3D and never on the material.
func _write_burn_amount() -> void:
	for mesh: MeshInstance3D in _burn_meshes:
		if is_instance_valid(mesh):
			mesh.set_instance_shader_parameter(&"burn_amount", _burn_amount)
	if _burn_effect != null and is_instance_valid(_burn_effect):
		_burn_effect.set_amount(_burn_amount)


## The shown colour transform on every skin surface (tank_instance.gdshaderinc), per instance like the burn: RSC's hull
## mesh (track faces included) and turret wear one transform (TankSkin.as:107-110, :312-320).
func _write_temperature_tint() -> void:
	for mesh: MeshInstance3D in _burn_meshes:
		if is_instance_valid(mesh):
			mesh.set_instance_shader_parameter(&"temperature_multiplier", _temperature_tint_multiplier)
			mesh.set_instance_shader_parameter(&"temperature_offset", _temperature_tint_offset)


## Rolls both treads one step of RSC's tread animation (`AS/alternativa/tanks/battle/objects/tank/tankskin/
## TracksAnimator.as:33-137`, run by `Tank.render`, Tank.as:553; TANK_MODELS.md §2). Per track (left `dufe = −1`,
## right `+1`, `AS/obfuscation/zuhelo/Havyra.as:74-77`):
##   * ON THE GROUND — the hull's up axis points up and at least one ray of that track is down (`puketu`, :57-60) — the
##     ground speed is the velocity of the track's MIDDLE ray origin, `v + ω × (p − com)`, less the track's mean
##     surface velocity (`rumejehy`, `Halibukyd.as:80-112`; a tank idling on a moving carrier shows still treads), along
##     the hull's forward axis (`pawum` / `duzodav`, :77-105). The tread runs at that speed, unless it is no faster than
##     0.8 m/s while the control drives it the way it rolls: then it is eased toward control × 1 m/s, so a tank pushing
##     against a wall still runs its treads (`nysodezo`, :107-111; :62-75);
##   * IN THE AIR, or upside down: eased toward control × the hull's max speed (`rofekypyr`, :133-137);
## both eased at the hull's acceleration (`domu()`, Havyra.as:105-108; `juwolyzys`, Halibukyd.as:115-127). The control
## mixes throttle and steer per side ([method tread_control]). Each tread's metres are turned into UV units with the
## hull's own ratio (`kogur`, TankSkin.as:327-331) and written per instance, so both tracks (and every other tank on the
## map) keep sharing the one cached material. Only the state is advanced here; the shader is written per rendered frame
## by [method _draw_track_scroll]. RSC runs this per rendered frame; here it is the physics step the contacts come from.
##
## Direction: the shader samples `details.png` at `UV.x + track_scroll`, which moves the pattern
## toward −u, and u decreases the way the tread travels (measured on all 7 hulls × 4 modifications
## and both tracks: du/dθ around the ribbon is −0.24 … −0.54, never positive), so a positive scroll
## is a forward-running track. The scroll wraps at 1.0 because the tread band spans the whole atlas
## width and the sampler repeats — a kilometre of driving must not eat the float's precision.
func _advance_tracks(delta: float) -> void:
	if _track_left == null and _track_right == null:
		return
	# Taken before the early return below, so a step that advances nothing leaves previous == current
	# and _draw_track_scroll() has nothing left to blend.
	_track_scroll_left_previous = _track_scroll_left
	_track_scroll_right_previous = _track_scroll_right
	if is_zero_approx(_track_uv_per_metre) or delta <= 0.0:
		return
	_refresh_tread_contacts()
	# `body.baseMatrix.m22 > 0` (TracksAnimator.as:59): the hull's up axis has an upward component.
	var upright: bool = global_basis.y.y > 0.0
	var control: Vector2i = get_control_state()
	_track_speed_left = _tread_step(0, -1, _track_speed_left, _track_surface_left, upright, control, delta)
	_track_speed_right = _tread_step(WHEELS_PER_TRACK, 1, _track_speed_right, _track_surface_right, upright, control, delta)
	_track_scroll_left = wrapf(_track_scroll_left + _track_speed_left * _track_uv_per_metre * delta, 0.0, 1.0)
	_track_scroll_right = wrapf(_track_scroll_right + _track_speed_right * _track_uv_per_metre * delta, 0.0, 1.0)
	# RSC's driving dust from the rays and treads of this step (`Dust.update`, AS/alternativa/tanks/battle/Dust.as:86-101);
	# TankDust decides whether this tank raises any ([method _dust_allowed]).
	TankDust.emit_drive(self)
	# The snow battles' track marks from the same contacts (nothing on a map that is not snow).
	TrackMarks.emit_drive(self)


## Whether this tank raises driving dust: RSC's `state == ClientTankState.neqahi` (ACTIVE, Dust.as:95) — its model
## built, alive and not a phantom. [RemoteTank] also asks for a pose and a drawn model.
func _dust_allowed() -> bool:
	return _track_left != null and is_alive() and not is_spawn_protected()


## The hull's track-dust scale ([method TankDust.dust_scale]).
func get_dust_scale() -> float:
	return _dust_scale


## One track's tread speed after this step ([method _advance_tracks]): the rays [param first] … + 4 of
## [member _tread_grounded], the track's [param side] (−1 left, +1 right), its [param current] speed and its mean
## [param surface] velocity.
func _tread_step(first: int, side: int, current: float, surface: Vector3, upright: bool, control: Vector2i, delta: float) -> float:
	var down: int = 0
	for index: int in range(first, first + WHEELS_PER_TRACK):
		down += 1 if _tread_grounded[index] != 0 else 0
	# `racycac[gavime >> 1]` (TracksAnimator.as:80): the middle ray, its origin where the last step put it.
	var middle: Vector3 = _tread_origins[first + (WHEELS_PER_TRACK >> 1)]
	var com: Vector3 = global_transform * center_of_mass
	var point_speed: float = (linear_velocity + angular_velocity.cross(middle - com) - surface).dot(-global_basis.z)
	return tread_speed_step(current, point_speed, tread_control(control.x, control.y, side), upright and down > 0,
		_acceleration, max_speed, delta)


## RSC's per-track control `kol` (TracksAnimator.as:113-131) for [param throttle] and [param steer] as
## [method get_control_state] gives them — steer is LEFT − RIGHT there as in RSC (`Giwomo.as:78`, A on bit 2,
## `AS/obfuscation/jewyti/Habobada.as:44`) — on the track of [param side] (−1 left, +1 right): steering on the spot
## runs each tread at half its throttle, the inner one backwards; driving while steering runs the inner one at half.
static func tread_control(throttle: int, steer: int, side: int) -> float:
	if throttle == 0:
		return float(side * steer) * 0.5
	if steer == 0:
		return float(throttle)
	return float(throttle) * float(3 + side * steer) / 4.0


## One step of one tread (TracksAnimator.as:62-75, :107-111, :133-137), m/s: on the ground ([param grounded]) the
## [param point_speed] when it is faster than [constant TREAD_FOLLOW_SPEED], when there is no [param control], or
## when it rolls against the control; otherwise [param current] eased toward control × [constant TREAD_BLOCKED_SPEED].
## In the air, eased toward control × [param max_speed] (`videdohy.vur()`, the speed smoother's TARGET,
## `AS/alternativa/tanks/battle/objects/tank/Myba.as:61-64` — [member max_speed] here). Both eased by
## [param acceleration] × [param dt], never past the target (`juwolyzys`, Halibukyd.as:115-127, is [method move_toward]).
static func tread_speed_step(current: float, point_speed: float, control: float, grounded: bool, acceleration: float,
		max_speed: float, dt: float) -> float:
	if not grounded:
		return move_toward(current, control * max_speed, acceleration * dt)
	if absf(point_speed) > TREAD_FOLLOW_SPEED or control == 0.0 or _tread_sign(point_speed) * signf(control) == -1.0:
		return point_speed
	return move_toward(current, control * TREAD_BLOCKED_SPEED, acceleration * dt)


## `MathUtils.numberSign(speed, 1 cm/s)` (MathUtils.as:114-125).
static func _tread_sign(speed: float) -> float:
	if speed < -TREAD_SIGN_DEADBAND:
		return -1.0
	if speed > TREAD_SIGN_DEADBAND:
		return 1.0
	return 0.0


## What each wheel ray of the last physics step stood on, for the tread animation and the track dust: copied from the
## suspension's own rays ([method _update_wheels]), with the ray origins where the body stands now. [RemoteTank], which
## has no suspension, finds its own.
func _refresh_tread_contacts() -> void:
	_size_tread_state()
	for index: int in WHEEL_COUNT:
		var down: bool = _wheel_grounded[index] != 0
		_tread_grounded[index] = 1 if down else 0
		_tread_origins[index] = global_transform * _wheel_offsets[index]
		_tread_ray_speeds[index] = (linear_velocity - _wheel_surface_velocity[index]).length() if down else 0.0
		_tread_contacts[index] = _wheel_hit_points[index]


## The per-ray tread state at [constant WHEEL_COUNT] entries (all zero when it is first sized).
func _size_tread_state() -> void:
	if _tread_grounded.size() == WHEEL_COUNT:
		return
	_tread_grounded.resize(WHEEL_COUNT)
	_tread_grounded.fill(0)
	_tread_origins.resize(WHEEL_COUNT)
	_tread_origins.fill(Vector3.ZERO)
	_tread_contacts.resize(WHEEL_COUNT)
	_tread_contacts.fill(Vector3.ZERO)
	_tread_ray_speeds.resize(WHEEL_COUNT)
	_tread_ray_speeds.fill(0.0)


## Both tracks back to 0, state and shader alike, with no step before it to blend from — a spawn, a
## teleport or a rebuilt model must not sweep the tread from where the old scroll stood. This is also
## the one write a tank that never processes (a tool that only instantiates the scene) gets. The treads
## stop with it (RSC's spawn builds the tank anew, `mugylyvef = 0`, Halibukyd.as:22).
func _reset_track_scroll() -> void:
	_track_scroll_left = 0.0
	_track_scroll_right = 0.0
	_track_scroll_left_previous = 0.0
	_track_scroll_right_previous = 0.0
	_track_speed_left = 0.0
	_track_speed_right = 0.0
	_write_track_scroll(0.0, 0.0)


## Every rendered frame: the scroll between the last two physics steps, by the same fraction the
## engine draws the hull with. A frozen tank (tools call `set_physics_process(false)`) or a tree
## without interpolation shows the last step as it is, because the fraction keeps cycling while
## nothing advances. The blend takes the shortest way round the [0, 1) wrap — a step never scrolls
## half the atlas (tools/battle_check.gd `_scroll_delta` relies on the same bound) — so the value
## written may leave [0, 1) by a fraction of a step, which the shader's repeating sampler absorbs.
func _draw_track_scroll() -> void:
	if _track_left == null and _track_right == null:
		return
	var fraction: float = 1.0
	if is_physics_processing() and is_physics_interpolated_and_enabled():
		fraction = Engine.get_physics_interpolation_fraction()
	_write_track_scroll(
		_track_scroll_left_previous + wrapf(_track_scroll_left - _track_scroll_left_previous, -0.5, 0.5) * fraction,
		_track_scroll_right_previous + wrapf(_track_scroll_right - _track_scroll_right_previous, -0.5, 0.5) * fraction)


func _write_track_scroll(left: float, right: float) -> void:
	if _track_left != null and left != _track_scroll_left_written:
		_track_scroll_left_written = left
		_track_left.set_instance_shader_parameter(&"track_scroll", left)
	if _track_right != null and right != _track_scroll_right_written:
		_track_scroll_right_written = right
		_track_right.set_instance_shader_parameter(&"track_scroll", right)


## Where the two tracks stand after the last physics step, in UV units, wrapped to [0, 1) (dev tools;
## the garage never moves them). x = left, y = right. This is the simulated state, not the blended
## value [method _draw_track_scroll] hands the shader.
func get_track_scroll() -> Vector2:
	return Vector2(_track_scroll_left, _track_scroll_right)


## Each tread's speed after the last step, m/s, forward positive; x = left, y = right ([method _advance_tracks]).
func get_track_speeds() -> Vector2:
	return Vector2(_track_speed_left, _track_speed_right)


## Per wheel ray, left track first ([method _refresh_tread_contacts]): 1 while it is on the ground.
func get_tread_grounded() -> PackedByteArray:
	return _tread_grounded


## Per wheel ray: its speed over what it stands on, m/s, 0 while it is in the air.
func get_tread_ray_speeds() -> PackedFloat32Array:
	return _tread_ray_speeds


## Per wheel ray: its world origin at the last step.
func get_tread_origins() -> PackedVector3Array:
	return _tread_origins


## Per wheel ray: the world point where it met the ground at the last step, valid where [method get_tread_grounded] is 1
## ([RemoteTank]: its two middle rays only). What the snow's track marks are stamped at.
func get_tread_contacts() -> PackedVector3Array:
	return _tread_contacts


## Whether the tread of wheel ray [param index] stands on the MAP: on the ground and not on another tank's roof (a mark
## belongs on the map only). [RemoteTank] answers for its own rays.
func is_tread_on_map(index: int) -> bool:
	return _tread_grounded[index] != 0 and _wheel_on_tank[index] == 0


## UV units a track advances per metre it runs — the hull's own ratio, 0 when it has no tracks.
func get_track_uv_per_metre() -> float:
	return _track_uv_per_metre


## The respawn clock of [method apply_death], on the idle clock beside the reload and the supply
## boost. When it runs out the tank goes back to its remembered spawn through the ordinary
## [method _respawn] — the same path the kill-height fall takes — so a death and a fall come back
## identically, and [method get_respawn_count] counts both.
##
## A tank that was never placed has no spawn to go back to (a unit harness, a garage preview): it
## simply comes back whole where it stands, which is the whole of what the respawn promises.
func _advance_respawn(delta: float) -> void:
	if not _is_dead or _respawn_left <= 0.0:
		return
	_respawn_left = maxf(_respawn_left - delta, 0.0)
	# Offline, the fly camera starts on this clock what `battle.spawn.prepare` starts online: RESPAWN_SPAWN_DELAY_SECONDS
	# (4 000 ms) before the spawn.
	if not authoritative_respawn and _has_spawn and _respawn_left <= RESPAWN_SPAWN_DELAY_SECONDS \
			and not _respawn_camera_flight.is_flying():
		prepare_spawn(_spawn_transform)
	if _respawn_left > 0.0:
		return
	if authoritative_respawn:
		return
	if _has_spawn:
		_respawn()
	else:
		_reset_life()
	respawned.emit()


## Heading of the hull's forward axis projected on the ground plane; left as it was while that
## projection is degenerate (the tank balancing on its nose or tail).
func _update_hull_yaw() -> void:
	var forward: Vector3 = -global_basis.z
	if absf(forward.x) < 0.0001 and absf(forward.z) < 0.0001:
		return
	_hull_yaw = atan2(-forward.x, -forward.z)


func _read_input() -> void:
	# Death is the outermost gate and it holds against an input override too: a dead tank answers
	# nobody, not the keyboard and not a dev tool (docs/PROTOCOL.md "battle.killed").
	if _is_dead:
		_throttle = 0.0
		_steer = 0.0
		_turret_input = 0.0
		_center_turret = false
		return
	if _override_active:
		_throttle = _override_throttle
		_steer = _override_steer
		_turret_input = _override_turret
		if not is_zero_approx(_turret_input):
			_center_turret = false
	elif not controls_enabled:
		_throttle = 0.0
		_steer = 0.0
		_turret_input = 0.0
		_center_turret = false
	else:
		# Actions, never key codes (docs/CONTROLS_SPEC.md §2): InputBindings owns the table, creates
		# every action before the first screen and rewrites the input map on a rebind, so a player who
		# moves Forward onto another key drives with it in the battle that is already running. The axes
		# stay the model's own −1 / 0 / +1 — every binding is digital, so no deadzone or strength curve
		# gets between the key and the force (PHYSICS_SPEC §3).
		_throttle = Input.get_axis(InputBindings.ACTION_MOVE_BACK, InputBindings.ACTION_MOVE_FORWARD)
		_steer = Input.get_axis(InputBindings.ACTION_TURN_RIGHT, InputBindings.ACTION_TURN_LEFT)
		var turret_left: bool = Input.is_action_pressed(InputBindings.ACTION_TURRET_LEFT)
		var turret_right: bool = Input.is_action_pressed(InputBindings.ACTION_TURRET_RIGHT)
		_turret_input = float(turret_left) - float(turret_right)
		# Either manual direction cancels centering, including both directions held together.
		_center_turret = not (turret_left or turret_right) and (
			_center_turret or Input.is_action_pressed(InputBindings.ACTION_TURRET_CENTER))
	# Shaft's aimed mode (see [method set_chassis_locked]): the drive axes go, the turret stays. Last,
	# so it holds whichever of the three branches above produced them.
	if _chassis_locked:
		# While the controls are locked the original turns the turret with the steer keys too, when the
		# turret keys themselves are idle (`turretRotationDirAddition`, TankModel.as:1346-1362): the
		# sniper who cannot drive still has a hand on the turret. Left steer is turret left.
		if is_zero_approx(_turret_input) and not is_zero_approx(_steer):
			_turret_input = signf(_steer)
			_center_turret = false
		_throttle = 0.0
		_steer = 0.0


## The mouse half of the fire action. [method _unhandled_input] is reached only by events the GUI did
## not take, so a click that pressed a supply slot or a top-bar button never arms this latch and never
## starts a reload cycle — which is the whole reason the button is not polled in
## [method _read_fire_input] the way the keys are.
##
## With mouse control on, the click that captures the mouse is [BattleMouseControl]'s and fires nothing
## ([member mouse_click_claim]); once captured, the left button is taken before the GUI as
## [member mouse_shot_held] and never gets here.
func _unhandled_input(event: InputEvent) -> void:
	var button_event: InputEventMouseButton = event as InputEventMouseButton
	if button_event == null or not InputMap.event_is_action(button_event, InputBindings.ACTION_FIRE):
		return
	if button_event.pressed and mouse_click_claim.is_valid() and bool(mouse_click_claim.call(button_event)):
		return
	_fire_held = button_event.pressed


## The fire action, on the idle clock so the signals it emits never fire from inside the physics
## callback. Held down it keeps firing the moment each cycle ends, the way the original does;
## [method fire] is a no-op while one is running, so a HUD that binds the same key cannot
## double-fire. Ignored while a top-bar dialog holds the battle (BattleScreen._set_dialog_open) or a
## tool is driving.
##
## The fire binding's KEYS are polled (no Button of this screen can hold focus, so none can answer
## them), its MOUSE BUTTONS are the latch of [method _unhandled_input] — and that latch is still
## ANDed with the raw button state, because a window that loses focus mid-click releases the button
## without ever sending the release event, and a stuck latch would then fire forever. Both halves ask
## InputBindings which devices the action is on, so a rebound Fire keeps the same split.
func _read_fire_input() -> void:
	if not is_alive() or is_spawn_protected() or _override_active:
		return
	if not controls_enabled:
		# A top-bar dialog (BattleScreen._set_dialog_open), a loading screen or a tool took the controls
		# while the trigger was down. The release edge never comes from a frozen input, and the weapon's
		# loop runs on `_process` regardless — so before this it went on firing behind the dialog until
		# the player closed it and let go. Release it here, as the player's own release (the held-fire turrets owe the
		# server a `battle.shot.stop` for it).
		if _trigger_was_held and _weapon != null:
			_weapon.on_controls_lost(Time.get_ticks_msec())
			fire_trigger_changed.emit(false)
			_trigger_was_held = false
			_fire_held = false
			mouse_shot_held = false
		return
	if _fire_held and not InputBindings.is_action_mouse_held(InputBindings.ACTION_FIRE):
		_fire_held = false
	# The captured left button is the same kind of latch (mouse control, docs/CONTROLS_SPEC.md §3).
	if mouse_shot_held and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		mouse_shot_held = false
	var held: bool = InputBindings.is_action_key_held(InputBindings.ACTION_FIRE) or _fire_held or mouse_shot_held
	if _weapon == null:
		# No weapon for this turret: the pre-weapon behaviour, a tap per frame while held.
		if held:
			fire()
		return
	# The weapon gets the two edges and runs its own loop in tick() (called from _process()): a gun
	# re-fires on its reload while the key stays down, a stream stays open until it comes up.
	var now_ms: int = Time.get_ticks_msec()
	if held and not _trigger_was_held:
		_weapon.activate(now_ms)
		fire_trigger_changed.emit(true)
	elif not held and _trigger_was_held:
		_weapon.deactivate(now_ms, true)
		# `notify = true` is the original's `sendServerCommand`: this release is the player's own and
		# is the one the four held-fire turrets owe a `battle.shot.stop` for (docs/PROTOCOL.md).
		fire_trigger_changed.emit(false)
	_trigger_was_held = held


## ProTLVK advances normalized cameraT at0.7/s. Height, backward distance and
## look angle follow the recovered curve. Persist only when the gesture ends.
## A queued mouse wheel ([method add_camera_wheel]) drives it like a held camera key until the queue is
## spent (updateCameraHeight, FollowCameraController.as:355-390).
func _advance_camera_pitch(delta: float) -> void:
	if _is_dead or _respawn_camera_flight.is_active():
		_store_camera_pitch()
		return
	var direction: float = _read_camera_input()
	var step: float = delta
	if not is_zero_approx(_mouse_wheel_seconds) and delta > 0.0:
		direction = -signf(_mouse_wheel_seconds)
		step = minf(delta, absf(_mouse_wheel_seconds))
		_mouse_wheel_seconds = move_toward(_mouse_wheel_seconds, 0.0, delta)
	if not is_zero_approx(direction) and step > 0.0:
		var previous: float = _follow_camera.get_relative_height()
		_follow_camera.advance_height(direction, step)
		if previous != _follow_camera.get_relative_height():
			_camera_pitch = ClassicFollowCamera.pitch_for_relative_height(_follow_camera.get_relative_height())
			_camera_pitch_unsaved = true
			return
	_store_camera_pitch()


## The camera half of [method _read_input]: +1 up, −1 down, 0 for neither or both. Read through the
## input map by action name only — never as a physical key — so the Controls page owns the binding
## (CONTROLS_SPEC §2). InputBindings creates both actions before the first screen and rewrites them
## on every rebind; the has_action() guard keeps a scene instantiated outside the game (a unit
## harness with no autoload table yet) from erroring instead of simply reading "not held".
func _read_camera_input() -> float:
	if _camera_override_active:
		return _camera_override
	if not controls_enabled:
		return 0.0
	var value: float = 0.0
	if InputMap.has_action(InputBindings.ACTION_CAMERA_UP) and Input.is_action_pressed(InputBindings.ACTION_CAMERA_UP):
		value += 1.0
	if InputMap.has_action(InputBindings.ACTION_CAMERA_DOWN) and Input.is_action_pressed(InputBindings.ACTION_CAMERA_DOWN):
		value -= 1.0
	return value


## Writes the height to user://settings.cfg, once, when it has moved since the last write. A tool
## that turned [member persists_camera_height] off still gets the movement, only not the write.
func _store_camera_pitch() -> void:
	if not _camera_pitch_unsaved:
		return
	_camera_pitch_unsaved = false
	if not persists_camera_height:
		return
	SettingsStore.set_camera_pitch_degrees(_camera_pitch)


static func _clamp_camera_pitch(degrees: float) -> float:
	return clampf(degrees, CAMERA_PITCH_HIGH_DEGREES, CAMERA_PITCH_LOW_DEGREES)


## Leaving a battle (or closing the game) with the key still down still keeps the height the player
## was holding; every other path already saved it when the movement stopped.
func _exit_tree() -> void:
	_respawn_camera_flight.cancel()
	if _camera_pitch_unsaved and is_instance_valid(SettingsStore):
		_store_camera_pitch()


## Original follow trajectory and lag, pivoting around the real turret mount.
## Explicit setters and teleports snap; ordinary rendered frames follow smoothly.
## With mouse look on, the view is the mouse look's own on every rendered frame and only the tank's
## travel is followed with a lag (the owner's request of 2026-10-13, CONTROLS_SPEC §3.4).
func _apply_camera_arm(delta: float = 0.0) -> void:
	# On a rendered frame the pivot must be the transform the turret is actually DRAWN at, which with
	# physics interpolation on (project.godot [physics]) is not global_transform — that one is the
	# last physics step's, and following it would step the camera at 60 Hz under a hull the renderer
	# is interpolating. On a snap (delta <= 0) there is no interpolated pose yet, so the physics
	# transform is the right and only answer.
	# The interpolated child can still cache the old life during the first idle
	# frame after teleport, even after reset_physics_interpolation(). Follow the
	# placed pose until the body and both interpolation samples have caught up.
	var teleporting: bool = _teleport_pending or Engine.get_physics_frames() <= _camera_teleport_frame + 1
	var turret: Transform3D = _turret_root.global_transform if delta <= 0.0 or teleporting \
		else _turret_root.get_global_transform_interpolated()
	var pivot: Vector3 = turret.origin + Vector3.UP * ClassicFollowCamera.TARGET_HEIGHT
	var forward: Vector3 = ClassicFollowCamera.target_forward(turret.basis)
	# Mouse look: the camera looks along the mouse's flat direction instead of the turret's axis
	# (Tank.getCameraParams, client-to-original Tank.as:312-343). Not at the original's faster gain
	# (FollowCameraController getAngularSpeed, :392-404) but as it is, on this very frame: the newest
	# _mouse_look_yaw — every movement the engine delivered before this frame is in it — goes to
	# ClassicFollowCamera.step()'s mouse mode, which puts no lag on it (CONTROLS_SPEC §3.4). The turret
	# goes on chasing the same yaw at its own speed (_advance_turret). Shaft's aim has its own camera.
	var mouse_mode: bool = _mouse_look_active and not _chassis_locked
	if mouse_mode:
		forward = Vector3(-sin(_mouse_look_yaw), 0.0, -cos(_mouse_look_yaw))
	if _respawn_camera_flight.is_active():
		var view: Transform3D = _respawn_camera_flight.advance(delta)
		_camera_arm.global_transform = view
		if not _is_dead:
			# The tank is on the field again: the follow camera takes over at once, even mid-flight — the reference
			# activates it in `setTransparentState` on the spawn (TankModel.as:1479-1488). teleport_to() also calls
			# this with delta=0; the current view is preserved through that call, and the follow camera eases from it
			# onto the spawned tank, so nothing jumps.
			_follow_camera.resume_from(view, pivot, forward, _cast_camera_sphere)
			_respawn_camera_flight.cancel()
		_camera.fov = _camera_field_of_view()
		return
	if delta <= 0.0:
		_camera_arm.global_transform = _follow_camera.reset(pivot, forward, _cast_camera_sphere)
	else:
		_camera_arm.global_transform = _follow_camera.step(delta, pivot, forward, _cast_camera_sphere, mouse_mode)
	_camera.fov = _camera_field_of_view()


## The follow camera's vertical field of view, degrees: the original's own for this window's shape
## (ClassicFollowCamera.vertical_fov_degrees) plus what the GRAPHICS page's "Field of view" row adds, 0 to 20
## (docs/GRAPHICS_SPEC.md §3.13; the owner's request of 2026-10-13 and a departure from the original, which has
## the one field). Read on every camera update, so the row moves the view on the next frame. Shaft's scope
## keeps its own field: it starts from this camera's and zooms to the weapon's (shaft_weapon.gd).
func _camera_field_of_view() -> float:
	return ClassicFollowCamera.vertical_fov_degrees(get_viewport().get_visible_rect().size) + GraphicsSettings.fov_bonus_degrees()


## The fly camera's destination: the follow view of the tank standing on its next spawn, collision sweep and this
## hull's turret mount included — `followCameraController.getCameraState(pivot, direction)`, the same placement the
## follow camera itself uses (client-main FollowCameraController.as:393-399, called from initFlyCamera,
## BattlefieldModel.as:884-894). RSC's pivot is the spawn point the server has already lifted 200 cm, facing the spawn's
## heading (`K/battles/BattleTank.kt:266`, sent by `prepareToSpawn` `:272-277` → `TankModel.prepareToSpawn`,
## TankModel.as:990-999); here it is the turret mount of the tank placed by [method _respawn_placement] — online its
## centre of mass at that same height — which is where the follow camera will pivot once the tank is there, so the
## hand-over has nothing to catch up. Moves nothing.
func _respawn_camera_destination() -> Transform3D:
	var placement: Transform3D = _respawn_placement(authoritative_respawn)
	var turret_offset: Vector3 = _visual.transform * _turret_root.position
	var pivot: Vector3 = placement * turret_offset + Vector3.UP * ClassicFollowCamera.TARGET_HEIGHT
	var resolver: ClassicFollowCamera = ClassicFollowCamera.new()
	resolver.set_relative_height(_follow_camera.get_relative_height())
	resolver.pitch_correction_enabled = _follow_camera.pitch_correction_enabled
	return resolver.reset(pivot, -placement.basis.z, _cast_camera_sphere)


## The follow view of a tank standing at [param placement] (its body transform), for a camera that has no tank to
## follow yet (the first frame of a battle). Moves nothing.
func follow_view_for(placement: Transform3D) -> Transform3D:
	var turret_offset: Vector3 = _visual.transform * _turret_root.position
	var pivot: Vector3 = placement * turret_offset + Vector3.UP * ClassicFollowCamera.TARGET_HEIGHT
	var resolver: ClassicFollowCamera = ClassicFollowCamera.new()
	resolver.set_relative_height(_follow_camera.get_relative_height())
	resolver.pitch_correction_enabled = _follow_camera.pitch_correction_enabled
	return resolver.reset(pivot, -placement.basis.z, _cast_camera_sphere)


## The first spawn of a stay, put in the camera's first frames (owner request of 2026-10-15: "when entering the map the
## camera should be where the server picks the player's spawn place"): the point [param spawn] is remembered and the camera
## is held at the follow view of the tank standing there, which is the view the follow camera pivots from once
## `battle.respawned` sets the tank down — nothing to catch up. DEVIATION from the reference, whose camera starts at the
## engine's origin and is flown to the point by `prepare_to_spawn` (FlyCameraController.init reads camera.position, :33).
## The tank stays off the field; only the camera moved.
func show_first_spawn_view(spawn: Transform3D) -> void:
	_spawn_transform = spawn
	hold_camera_at(_respawn_camera_destination())


## Holds the camera at [param view] (the tank is off the field and has nothing to follow): the reference's camera
## is wherever the engine put it until the first `prepare_to_spawn` flies it.
func hold_camera_at(view: Transform3D) -> void:
	_respawn_camera_flight.begin(view)
	if is_instance_valid(_camera_arm):
		_camera_arm.global_transform = view


## True while the fly camera (a hold or a flight) has the camera instead of the follow camera (tools).
func is_camera_flight_active() -> bool:
	return _respawn_camera_flight.is_active()


## Sphere sweep corresponding to the source ellipsoid's50cm radius. Godot's
## safe motion fraction includes the radius; only the extra1mm clearance is added.
func _cast_camera_sphere(origin: Vector3, direction: Vector3, distance: float, radius: float) -> Vector3:
	if distance <= 0.0 or not is_inside_tree():
		return origin
	_camera_sphere.radius = radius
	_camera_query.transform = Transform3D(Basis.IDENTITY, origin)
	_camera_query.motion = direction * distance
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var fractions: PackedFloat32Array = space.cast_motion(_camera_query)
	if fractions.size() < 2 or fractions[0] >= 1.0:
		return origin + direction * distance
	return origin + direction * maxf(0.0, distance * fractions[0] - ClassicFollowCamera.COLLISION_CLEARANCE)


# --- Tank-versus-tank contact (docs/PHYSICS_SPEC.md "Tank-versus-tank contact") ---------------------------------
#
# The Godot bodies of two tanks never meet (every tank is layer 2 / mask 1, player_tank.tscn:12-13, and a remote tank
# follows its pose stream), so the contact is this script's own, as in RSC, where TanksCollisionDetector tests the
# tanks' separate tank boxes against each other (`AS/obfuscation/kyre/TanksCollisionDetector.as:167-218`) and the
# ordinary solver resolves them — and where the same boxes are what another tank's suspension rays stand on
# (`:438-526`; [method _update_wheels], [method get_support_body]: a tank can drive or land onto another and ride it,
# docs/RSC_PORT_SPEC.md §6). Each client
# resolves its OWN tank against the others as it sees them, every physics step — the only tank whose position it is
# the authority for — and hands the other tank's share to that tank's contact shadow (RemoteTank), which each of the
# owner's packets pulls halfway back to the truth, the reference's 0.5 blend. The owner of the other tank does the same
# on its side, so the pair is resolved in both authoritative simulations.


## The other tanks this one resolves its tank-versus-tank contacts against ([method _detect_tank_contacts]):
## [BattleScreen] hands over every remote tank of the battle whenever its roster builds or frees one. This tank itself is left out. Each is told which tank's pass it is
## in ([method set_contact_local]).
func set_contact_tanks(tanks: Array[PlayerTank]) -> void:
	_contact_tanks.clear()
	for tank: PlayerTank in tanks:
		if tank != null and tank != self:
			_contact_tanks.append(tank)
			tank.set_contact_local(self)


## The local tank whose contact pass this tank is in ([method set_contact_tanks]). Nothing to keep here; a [RemoteTank]
## judges a silence of its stream against it.
func set_contact_local(_tank: PlayerTank) -> void:
	pass


## The tanks [method set_contact_tanks] handed over (tools).
func get_contact_tanks() -> Array[PlayerTank]:
	return _contact_tanks


## Solid for other tanks, their wheels and weapons: in the tree, not a phantom, not off the field — alive, or a standing
## wreck until [constant CORPSE_SECONDS] (RSC keeps a dead tank in groups 11 until the corpse is removed,
## `TankModel.as:1094,1098`; owner decision r5) — [method is_off_field] turns true at the corpse's removal, so from then
## until the respawn the dead tank is nothing (pinned through the real lifecycle by `lifecycle_sync_check`'s wreck
## phase). The tanks that take part in tank-versus-tank contacts and whose boxes
## wheels stand on: a phantom's contacts are counted and never resolved (`considerBodies` returns false,
## Tank.as:418-450). A [RemoteTank] adds "has a pose and is not awaiting its spawn pose".
func is_solid_tank() -> bool:
	return is_inside_tree() and not is_spawn_protected() and not is_off_field()


## The tank a ray or shape result belongs to: a tank's chassis body or its HitVolume ([constant HIT_VOLUME_NODE_NAME]) →
## that tank; anything else → null.
static func tank_of(collider: Object) -> PlayerTank:
	var tank: PlayerTank = collider as PlayerTank
	if tank != null:
		return tank
	var body: StaticBody3D = collider as StaticBody3D
	if body != null and body.name == HIT_VOLUME_NODE_NAME:
		return body.get_parent() as PlayerTank
	return null


## The RIDs a weapon of THIS tank excludes from its own rays and shells: the chassis body and its HitVolume.
func weapon_ray_exclude() -> Array[RID]:
	var exclude: Array[RID] = [get_rid()]
	if _hit_volume != null:
		exclude.append(_hit_volume.get_rid())
	return exclude


## The tank's weapon-hit volume ([method _build_hit_volume]): on [constant TANK_HIT_LAYER] while [method is_solid_tank].
func get_hit_volume() -> StaticBody3D:
	return _hit_volume


## The player id the server names this tank by in `battle.tank.separate` ("" for the local tank, which the server never
## names to its own client).
func get_contact_id() -> String:
	return ""


## Whether another tank's contact pass may move this one. False here: a tank that is not a [RemoteTank] is some client's
## own authoritative body and takes no reaction from anybody else's pass ([method receive_contact_reaction] drops it), so
## to the other tank it is as heavy as the map.
func is_contact_movable() -> bool:
	return false


## Half the diagonal of this hull's footprint, metres: the broad phase of the contact pass.
func get_footprint_radius() -> float:
	return 0.5 * Vector2(_hull_width, _hull_length).length()


## True when this tank may be within [param reach] metres of [param point] — the broad phase of another tank's contact
## pass, before any box is built.
func contact_near(point: Vector3, reach: float) -> bool:
	return global_position.distance_squared_to(point) <= reach * reach


## The boxes another tank's contact pass tests against in physics tick [param _tick]: here the one this body stands in
## now. A [RemoteTank] answers with its drawn and its dead-reckoned pose. The array and its bodies belong to this tank and
## are overwritten by the next call.
func get_contact_bodies(_tick: int) -> Array[TankContact.Body]:
	_contact_own_body.fill(global_transform, get_hull_size(), linear_velocity, angular_velocity, mass, inertia,
		center_of_mass)
	return _contact_own_bodies


## The box another tank's WHEELS may stand on in physics tick [param _tick] (docs/RSC_PORT_SPEC.md §6.2 R1), with the
## velocities its surface moves at: here the one this body stands in now, at its own velocities — an offline tank (a
## bot, a tool's) is its own live body, as RSC's is (`Tezy.as:105-121` reads the carrier's state). A [RemoteTank]
## answers with the pose it is DRAWN at and that pose's own sampled velocity. Null when there is none. The body belongs
## to this tank and is overwritten by the next call.
func get_support_body(_tick: int) -> TankContact.Body:
	_contact_own_body.fill(global_transform, get_hull_size(), linear_velocity, angular_velocity, mass, inertia,
		center_of_mass)
	return _contact_own_body


## The tank this one rides — at least half of its grounded wheels stood on it in the last physics step
## ([method _update_carrier]; docs/RSC_PORT_SPEC.md §6.2 R6) — or null.
func get_carrier_tank() -> PlayerTank:
	return _carrier_tank if _carrier_tank != null and is_instance_valid(_carrier_tank) else null


## The carrier-relative half of this tank's wire state (docs/PROTOCOL.md "carrier"; docs/RSC_PORT_SPEC.md §6.2 R6, owner
## decision O-C4), into [param state]: the player id of the tank it rides ([method get_carrier_tank]) and its own body
## origin, orientation and their rates in that tank's frame — the frame its wheels stood on in the last step, i.e. the
## carrier as THIS client draws it ([method get_support_body]) — or no carrier at all when it rides none, or one the
## server cannot name ([method get_contact_id] ""). The world pose in [param state] is not touched: it is still what
## the server stores and checks, and what a receiver falls back to.
##
## Read in `_physics_process`, where [BattleScreen], the bot worker and the tools read the rest of the state: this
## tank's node then holds the pose its force callback of the same tick has just left, and the carrier's box is the one
## that callback's rays were cast at, so the two belong to the same instant. The relative velocity is the rate of the
## relative place — this tank's ORIGIN velocity (its centre-of-mass velocity carried to the origin) less the carrier's
## surface velocity at that point, `v_b + ω_b × (p − com_b)` (the surface term of `AS/obfuscation/zuhelo/Tezy.as:105-121`)
## — so a receiver's Hermite spline in the carrier's frame has true tangents.
##
## Arena's own, not RSC: there every client simulates every tank, and a remote rider stands on its carrier by its own
## suspension rays (`AS/alternativa/tanks/models/tank/TankModel.as:393-416`, `:872-892`).
func write_carrier_state(state: TankSnapshot) -> void:
	state.clear_carrier()
	var carrier: PlayerTank = get_carrier_tank()
	if carrier == null:
		return
	var carrier_name: String = carrier.get_contact_id()
	if carrier_name.is_empty():
		return
	var own: Transform3D = global_transform
	var into: Basis = _carrier_pose.basis.orthonormalized().inverse()
	var origin_velocity: Vector3 = linear_velocity + angular_velocity.cross(own.origin - own * center_of_mass)
	var surface_velocity: Vector3 = _carrier_velocity + _carrier_angular_velocity.cross(own.origin - _carrier_com)
	state.carrier_id = carrier_name
	state.carrier_origin = into * (own.origin - _carrier_pose.origin)
	state.carrier_orientation = (into * own.basis.orthonormalized()).get_rotation_quaternion()
	state.carrier_linear_velocity = into * (origin_velocity - surface_velocity)
	state.carrier_angular_velocity = into * (angular_velocity - _carrier_angular_velocity)


## True while a tank that rides this one may be DRAWN in this tank's frame ([method RemoteTank._ride_step]): while it is
## solid ([method is_solid_tank]) — a standing wreck still carries (owner decision r5; its box stays in group 11 until
## the corpse is removed, `TankModel.as:1094,1098`). A [RemoteTank] also needs a pose (its own [method is_solid_tank]).
func is_carrier_ready() -> bool:
	return is_solid_tank()


## The frame a tank that rides this one is drawn in during physics tick [param _tick] (docs/RSC_PORT_SPEC.md §6.2 R6):
## where this body stands as the step begins, with the velocities that carry it through the step. Here the LIVE body,
## read from the physics server and not from the node: the rider's copy asks from its own force callback, which may run
## before this tank's own in the same flush, and the node would then still hold the pose of the step before — a whole
## step of travel behind (8 cm at 5 m/s) for as long as the two callbacks keep that order. A [RemoteTank] answers with
## the pose it is drawn at ([method RemoteTank.get_support_body]). The body belongs to this tank and is overwritten by
## the next call.
func get_carrier_frame(_tick: int) -> TankContact.Body:
	var body: RID = get_rid()
	var pose: Transform3D = PhysicsServer3D.body_get_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM)
	var linear: Vector3 = PhysicsServer3D.body_get_state(body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
	var angular: Vector3 = PhysicsServer3D.body_get_state(body, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY)
	_carrier_frame_body.fill(pose, get_hull_size(), linear, angular, mass, inertia, center_of_mass)
	return _carrier_frame_body


## What another tank's contact pass did to this one: a change of velocity [param _delta_velocity] and a displacement
## [param _displacement], world metres, pushed from the direction [param _toward] points to (a horizontal unit vector
## from this tank toward the one that pushed it, or zero for a push along the vertical). Dropped here (see
## [method is_contact_movable]); a [RemoteTank] carries the horizontal part in its contact shadow.
func receive_contact_reaction(_delta_velocity: Vector3, _displacement: Vector3, _toward: Vector3 = Vector3.ZERO) -> void:
	pass


## What this tank's own drive adds to its velocity in a step of [param _dt] seconds while another tank's pass solves a
## contact with it. Nothing here: a tank that is not a [RemoteTank] is not pushed by that pass at all
## ([method is_contact_movable]); a [RemoteTank] answers with its owner's throttle.
func contact_drive_velocity(_dt: float) -> Vector3:
	return Vector3.ZERO


## The map holds this tank against moving along [param _direction] (a horizontal unit vector): whatever another tank's
## pass has given it that way is taken back — with [param _with_offset], the displacement too. Nothing to take back
## here; a [RemoteTank] drops that part of its shadow.
func hold_contact_shadow(_direction: Vector3, _with_offset: bool = false) -> void:
	pass


## `battle.tank.separate` (docs/PROTOCOL.md): the server has seen this tank's stored pose and [param other_id]'s overlap
## by [param depth] metres for a while and asks this client to move its tank along [param normal] (from the other tank
## toward this one). A HINT, never a teleport: the tank is moved at most at the reference's separation speed
## ([constant TankContact.MAX_SEPARATION_SPEED]), by its share of the excess overlap by mass, and only when this tank's
## own contact pass does not already see the pair, and none of its wheels stood on that tank, within
## [constant SEPARATION_HINT_BUSY_TICKS] — the local pass knows the pair better than a pose the server stored up to a
## keepalive ago, and a rider must never be shoved sideways off its carrier (ASSUMPTION A-15, docs/RSC_PORT_SPEC.md
## §6.2 R5). Ignored while the tank is not solid ([method is_solid_tank]: a phantom, or off the field).
## ASSUMPTION, all of it: the reference server has no such message (BattlefieldPlayerController.java:308-349).
func apply_separation_hint(other_id: String, normal: Vector3, depth: float) -> void:
	if not is_solid_tank() or not is_finite(depth) or depth <= TankContact.ALLOWED_PENETRATION:
		return
	var last_seen: int = int(_contact_tick_by_id.get(other_id, -SEPARATION_HINT_BUSY_TICKS - 1))
	var last_stood_on: int = int(_support_tick_by_id.get(other_id, -SEPARATION_HINT_BUSY_TICKS - 1))
	if Engine.get_physics_frames() - maxi(last_seen, last_stood_on) <= SEPARATION_HINT_BUSY_TICKS:
		return
	var flat: Vector3 = Vector3(normal.x, 0.0, normal.z)
	if not flat.is_finite() or flat.length_squared() < 0.000001:
		return
	var other_mass: float = mass
	for tank: PlayerTank in _contact_tanks:
		if is_instance_valid(tank) and tank.get_contact_id() == other_id:
			other_mass = tank.mass
			break
	_separation_normal = flat.normalized()
	# Never more than half the narrower hull: two boxes cannot overlap across more than the narrower of them while their
	# centres have not crossed, and a stored pose older than that describes no overlap this move could undo.
	# ASSUMPTION (a bound on the server's number; its own depth is accepted up to NetClient's 20 m).
	var narrowest: float = minf(_hull_width, _hull_length)
	for tank: PlayerTank in _contact_tanks:
		if is_instance_valid(tank) and tank.get_contact_id() == other_id:
			narrowest = minf(narrowest, minf(tank.get_hull_size().x, tank.get_hull_size().z))
			break
	_separation_left = minf((depth - TankContact.ALLOWED_PENETRATION) * other_mass / (mass + other_mass), 0.5 * narrowest)
	_separation_hints_taken += 1


## The contact pass's numbers for the tools: `{ steps, max_depth, max_shift, hints, pairs, points }` — the steps that had
## a contact, the deepest overlap met, the largest position correction of one step, the separation hints taken, the
## tanks in contact in the last step and their contact points.
func get_tank_contact_stats() -> Dictionary:
	return {"steps": _tank_contact_steps, "max_depth": _tank_contact_max_depth, "max_shift": _tank_contact_max_shift,
		"hints": _separation_hints_taken, "pairs": _contact_pair_count, "points": _contact_point_count}


## The tank-versus-tank contact pass (docs/PHYSICS_SPEC.md "Tank-versus-tank contact"; docs/RSC_PORT_SPEC.md §6.2 R4),
## once per physics step, in RSC's own step order (`AS/alternativa/physics/PhysicsScene.as:76-92`: detect, the collision
## phase, integrate the velocities, the contact phase, integrate the positions with the pseudo velocities):
##   1. [method _detect_tank_contacts], on the velocities BEFORE this step's integration: broad phase over every solid
##      other tank within reach ([method is_solid_tank]: active, or a standing wreck; [method contact_near]) — none while
##      this one is not solid itself — and narrow phase, this tank's box against each of that tank's boxes
##      ([method get_contact_bodies]) by RSC's 3D separating-axis test and contact manifold
##      ([method TankContact.penetration]); the deeper hit is the pair's contact, and each of its manifold points is a
##      [TankContact.Pair] of its own, with its own depth, sharing that tank's state ([TankContact.Partner]) — RSC's
##      `ShapeContact`s of one `BodyContact`;
##   2. [method _tank_collision_phase], still before the integration: [constant TankContact.COLLISION_ROUNDS] rounds
##      (`collisionIterations`, `ContactIsland.resolveCollisions`, `AS/alternativa/physics/contactislands/
##      ContactIsland.as:104-120`) that mark every point satisfied and drive it to its `collisionSpeed`;
##   3. [method _integrate_velocity] (the caller), and each other tank's own drive ([member TankContact.Partner.drive]);
##   4. [method _tank_contact_phase]: [constant TankContact.CONTACT_ROUNDS] rounds (`processContacts` and the level pass,
##      4 + 4, `ContactIsland.as:122-166`) toward 0, in which a point that does not approach and is still satisfied is
##      skipped whole, friction included, and one that approaches is unsatisfied and solved (`ContactIsland.as:286-302`);
##      then the position correction: [constant TankContact.PSEUDO_ROUNDS] shuffled rounds of the pseudo velocity of
##      `ShapeContact.as:218-230` / `ContactIsland.as:372-387` along the 3D normal, applied as a displacement of this
##      step, `0.7 · min(depth − 5 cm, 10 cm) / 0.033 s × dt`, shared by inverse mass. ASSUMPTION: a translation only (no
##      pseudo angular part, A-P6).
## Every round runs over every point in a fresh shuffled order ([method _shuffle_contact_points]), friction then normal,
## each clamped on its accumulated impulse exactly as `ContactIsland.resolveContact` does ([method _solve_contact_pair];
## `ContactIsland.as:276-347`) — the normal impulse never pulls, the friction along the contact's TWO tangents
## (`ShapeContact.as:119-127`) stays within a circle of [constant TankContact.FRICTION] × the normal one
## (`ContactIsland.as:303-314`) — at the point, with both bodies' mass AND inertia (`ShapeContact.as:134-151`).
## The normal is fully 3D: a tank lying on another is pushed up, as in RSC (spec §6.1 item 6). The other tank's share of
## every impulse and of the correction goes to it through [method receive_contact_reaction] (a [RemoteTank] keeps the
## horizontal part in its shadow and drops the vertical one, ASSUMPTION A-14: the owner's own pass resolves the same pair
## on its own tank, whose vertical is its own suspension). A tank the map holds on the far side of a near-horizontal push
## ([method _contact_backed]) — and a tank that may not be moved at all ([method is_contact_movable]: not a remote, or a
## remote whose stream has gone silent) — takes no share: the whole of the contact goes to the other body. The reference
## needs no such rule, because its remote bodies collide with the map themselves; a contact shadow does not.
func _detect_tank_contacts(state: PhysicsDirectBodyState3D, dt: float) -> void:
	_other_body_contact = false
	_contact_pair_count = 0
	_contact_point_count = 0
	if _contact_tanks.is_empty() or not is_solid_tank():
		return
	var tick: int = Engine.get_physics_frames()
	var own_transform: Transform3D = state.transform
	_contact_self.fill(own_transform, get_hull_size(), state.linear_velocity, state.angular_velocity, mass, inertia,
		center_of_mass)
	var space: PhysicsDirectSpaceState3D = state.get_space_state()
	for other: PlayerTank in _contact_tanks:
		if not is_instance_valid(other) or other == self or not other.is_solid_tank():
			continue
		if not other.contact_near(own_transform.origin, _contact_self.radius + other.get_footprint_radius() + _hull_height
				+ other.get_hull_size().y + CONTACT_REACH_MARGIN):
			continue
		var chosen: TankContact.Body = null
		for body: TankContact.Body in other.get_contact_bodies(tick):
			if TankContact.penetration(_contact_self, body, _contact_hit) \
					and (chosen == null or _contact_hit.depth > _contact_best.depth):
				chosen = body
				_contact_best.copy_from(_contact_hit)
		if chosen != null:
			_add_contact_partner(space, other, chosen, dt)


## RSC's collision phase (`ContactIsland.resolveCollisions`, `AS/alternativa/physics/contactislands/ContactIsland.as:104-120`),
## on the velocities before this step's integration: [constant TankContact.COLLISION_ROUNDS] shuffled rounds of
## [method _solve_contact_pair] in COLLISION_MODE, written back to the body.
func _tank_collision_phase(state: PhysicsDirectBodyState3D) -> void:
	if _contact_pair_count == 0:
		return
	_other_body_contact = true
	_tank_contact_steps += 1
	for _iteration: int in TankContact.COLLISION_ROUNDS:
		_shuffle_contact_points()
		for index: int in _contact_point_count:
			_solve_contact_pair(_contact_pairs[index], true)
	state.linear_velocity = _contact_self.velocity
	state.angular_velocity = _contact_self.angular_velocity


## RSC's contact phase (`ContactIsland.resolveContacts`, `AS/alternativa/physics/contactislands/ContactIsland.as:122-166`),
## on the velocities this step has integrated — this tank's and, for each other tank, its own drive added
## ([member TankContact.Partner.drive]): [constant TankContact.CONTACT_ROUNDS] shuffled rounds of
## [method _solve_contact_pair] in CONTACT_MODE, then the position correction, the reactions handed to the other tanks
## and this tank's shift.
func _tank_contact_phase(state: PhysicsDirectBodyState3D, dt: float) -> void:
	if _contact_pair_count == 0:
		return
	var tick: int = Engine.get_physics_frames()
	_contact_self.velocity = state.linear_velocity
	_contact_self.angular_velocity = state.angular_velocity
	for index: int in _contact_pair_count:
		var drive_partner: TankContact.Partner = _contact_partners[index]
		drive_partner.velocity += drive_partner.drive
	for _iteration: int in TankContact.CONTACT_ROUNDS:
		_shuffle_contact_points()
		for index: int in _contact_point_count:
			_solve_contact_pair(_contact_pairs[index], false)
	state.linear_velocity = _contact_self.velocity
	state.angular_velocity = _contact_self.angular_velocity
	# The position correction: the pseudo velocities of `ContactIsland.calculatePseudoVelocities` (`:244-261`) — the same
	# rounds over every point toward each one's separation speed (`ShapeContact.as:218-230`; `resolveContactPseudoVelocity`,
	# `ContactIsland.as:372-387`, unclamped as there), so a tank pressed from two sides is moved as far as the two need
	# together and not by their sum.
	var pseudo: Vector3 = Vector3.ZERO
	for index: int in _contact_point_count:
		var pair: TankContact.Pair = _contact_pairs[index]
		var excess: float = pair.depth - TankContact.ALLOWED_PENETRATION
		pair.separation_speed = 0.0
		if excess > 0.0:
			pair.separation_speed = TankContact.PENETRATION_ERROR_CORRECTION \
				* minf(excess, TankContact.MAX_CORRECTABLE_PENETRATION) / TankContact.REFERENCE_STEP
	for _iteration: int in TankContact.PSEUDO_ROUNDS:
		_shuffle_contact_points()
		for index: int in _contact_point_count:
			var pair: TankContact.Pair = _contact_pairs[index]
			var partner: TankContact.Partner = pair.partner
			var movable_mass: float = pair.inverse_mass_a + partner.inverse_mass
			if pair.separation_speed <= 0.0 or movable_mass <= 0.0:
				continue
			var closing: float = (pseudo - partner.pseudo_velocity).dot(pair.normal)
			var impulse: float = (pair.separation_speed - closing) / movable_mass
			pseudo += pair.normal * (impulse * pair.inverse_mass_a)
			partner.pseudo_velocity -= pair.normal * (impulse * partner.inverse_mass)
	for index: int in _contact_pair_count:
		var partner: TankContact.Partner = _contact_partners[index]
		var other: PlayerTank = _contact_pair_tanks[index]
		other.receive_contact_reaction(partner.velocity - partner.initial_velocity, partner.pseudo_velocity * dt,
			_sideways(partner.normal))
		_contact_tick_by_id[other.get_contact_id()] = tick
		_tank_contact_max_depth = maxf(_tank_contact_max_depth, partner.depth)
	var shift: Vector3 = pseudo * dt
	if shift.length_squared() > 0.0:
		var moved: Transform3D = state.transform
		moved.origin += shift
		state.transform = moved
		_tank_contact_max_shift = maxf(_tank_contact_max_shift, shift.length())


## One `ContactIsland.resolveContact` (`AS/alternativa/physics/contactislands/ContactIsland.as:276-347`). [param collision]
## true: COLLISION_MODE — the contact is marked satisfied and driven to its `collisionSpeed`. False: CONTACT_MODE — target
## 0; an approaching contact is unsatisfied and solved, one that does not approach and is still satisfied is skipped
## whole, friction too (`:286-302`).
func _solve_contact_pair(pair: TankContact.Pair, collision: bool) -> void:
	var target: float = pair.target_speed
	if collision:
		pair.satisfied = true
	else:
		target = 0.0
		if _contact_relative_velocity(pair).dot(pair.normal) < 0.0:
			pair.satisfied = false
		elif pair.satisfied:
			return
	# Friction first, on the normal impulse accumulated so far, both tangents clamped together to the friction circle
	# (`ContactIsland.as:303-328`).
	var relative: Vector3 = _contact_relative_velocity(pair)
	var first: float = pair.tangent_impulse - relative.dot(pair.tangent) * pair.tangent_mass
	var second: float = pair.tangent_impulse_2 - relative.dot(pair.tangent_2) * pair.tangent_mass_2
	var friction_limit: float = TankContact.FRICTION * pair.normal_impulse
	var tangential: float = first * first + second * second
	if tangential > friction_limit * friction_limit:
		var shrink: float = friction_limit / sqrt(tangential)
		first *= shrink
		second *= shrink
	_apply_contact_impulse(pair, pair.tangent * (first - pair.tangent_impulse) \
		+ pair.tangent_2 * (second - pair.tangent_impulse_2))
	pair.tangent_impulse = first
	pair.tangent_impulse_2 = second
	# Then the normal, toward the target speed (`ContactIsland.as:329-346`).
	relative = _contact_relative_velocity(pair)
	var normal_impulse: float = maxf(pair.normal_impulse + (target - relative.dot(pair.normal)) * pair.normal_mass, 0.0)
	_apply_contact_impulse(pair, pair.normal * (normal_impulse - pair.normal_impulse))
	pair.normal_impulse = normal_impulse


## `ContactIsland.shuffleContacts` (`AS/alternativa/physics/contactislands/ContactIsland.as:209-223`), before every
## round: for i = 1 … n − 1, swap point i with point `int(i · random())` — so no corner of a face is always solved first,
## which would turn an even push into a spin. The generator is this tank's own ([constant TankContact.SHUFFLE_SEED]).
func _shuffle_contact_points() -> void:
	for index: int in range(1, _contact_point_count):
		var other_index: int = int(float(index) * _contact_rng.randf())
		var swap: TankContact.Pair = _contact_pairs[other_index]
		_contact_pairs[other_index] = _contact_pairs[index]
		_contact_pairs[index] = swap


## The horizontal unit direction of [param normal] when it is closer to horizontal than to vertical (`|n.y| < 0.5`, the
## same cos 60° as the wheels' gate), Vector3.ZERO for a contact along the vertical — a tank on top of another, or under
## it — where no wall can back either tank and no shadow (which is horizontal) has a side to push.
static func _sideways(normal: Vector3) -> Vector3:
	var flat: Vector3 = Vector3(normal.x, 0.0, normal.z)
	if absf(normal.y) >= GROUND_NORMAL_MIN_DOT or flat.length_squared() < 0.000001:
		return Vector3.ZERO
	return flat.normalized()


## Sets up this step's contact with [param other]'s [param body], from the hit in [member _contact_best]: the
## [TankContact.Partner] — which of the two bodies the contact may move, the other's scratch velocities — and one
## [TankContact.Pair] per manifold point, with its friction tangents (`ShapeContact.as:119-127`), effective masses
## (`:134-151`) and target separating speed (`:152-160`).
func _add_contact_partner(space: PhysicsDirectSpaceState3D, other: PlayerTank, body: TankContact.Body, dt: float) -> void:
	if _contact_pair_count == _contact_partners.size():
		_contact_partners.append(TankContact.Partner.new())
		_contact_pair_tanks.append(other)
	var partner: TankContact.Partner = _contact_partners[_contact_pair_count]
	_contact_pair_tanks[_contact_pair_count] = other
	_contact_pair_count += 1
	partner.body = body
	partner.depth = _contact_best.depth
	partner.normal = _contact_best.normal
	var self_free: bool = true
	var other_movable: bool = other.is_contact_movable()
	var other_free: bool = other_movable
	var push: Vector3 = _sideways(partner.normal)
	if other_free and push != Vector3.ZERO:
		# Whichever of the two the map holds on the far side of the push takes none of it; held on both sides, both
		# stay free and the engine's own map contacts settle it. Only for a push closer to horizontal than to vertical
		# (spec §6.2 R4): the probe stands in for a remote body's own map contacts, which a stacked pair does not have
		# across its normal.
		var other_backed: bool = _contact_backed(space, body, -push)
		var self_backed: bool = _contact_backed(space, _contact_self, push)
		if other_backed and not self_backed:
			other_free = false
		elif self_backed and not other_backed:
			self_free = false
		if other_backed:
			# Nor may what the other tank already carries move it into the map, nor keep it there: its owner's tank stands
			# against the same map and cannot have been pushed that way (RSC's remote body would collide with the map
			# itself, `TanksCollisionDetector.as:141-165`). Without the displacement half, a copy shadowed into a wall at the
			# first touch of a corner squeeze kept 0.13 m there until its idle owner's next keepalive, while each world
			# rested against the other's displaced copy — measured: tools/tank_contact_check.gd corner, 0.177 m of true
			# overlap held for the whole settled window in two runs of three.
			other.hold_contact_shadow(-push, true)
	elif other_free and push == Vector3.ZERO and partner.normal.y > 0.0:
		# This tank is coming down on the other one (a landing). The other's share of a vertical push is dropped on its
		# side (ASSUMPTION A-14: its own client resolves the pair), so a contact solved as if it took that share would
		# stop this tank by its mass share only — half, for two equal hulls — step after step, and it would sink that
		# much further into a box that never gave way (measured from 6 m: 0.46 m into the other's box, a third of it).
		# The other tank is therefore as firm as the map along this normal, which is also what RSC's contact levels
		# make of a carrier that has been pressed onto the ground (`ContactIsland.as:122-166`; `ContactLevels.as:33-62`).
		# ASSUMPTION, with A-14.
		other_free = false
	partner.inverse_mass = body.inverse_mass if other_free else 0.0
	partner.inverse_inertia = body.inverse_inertia if other_free else ZERO_BASIS
	# The other tank's own drive this step, as its body in the reference's world gets it at its integration, between the
	# collision phase and the contact phase (PhysicsScene.as:76-92; [method _tank_contact_phase] adds it): a tank pressing
	# into this one keeps pressing. A tank that may not be moved at all is as firm as the map and as still: whatever
	# velocity its held pose still carries would otherwise ram this one from a box that does not move (measured:
	# tools/e2e_multiplayer.ps1 -Collision with a blackout, both tanks thrown apart at 7 m/s the step the other went firm).
	partner.velocity = body.velocity if other_movable else Vector3.ZERO
	partner.drive = other.contact_drive_velocity(dt) if other_free and other_movable else Vector3.ZERO
	partner.angular_velocity = body.angular_velocity if other_movable else Vector3.ZERO
	partner.initial_velocity = body.velocity if other_movable else Vector3.ZERO
	partner.pseudo_velocity = Vector3.ZERO
	for point_index: int in _contact_best.count:
		if _contact_point_count == _contact_pairs.size():
			_contact_pairs.append(TankContact.Pair.new())
		var pair: TankContact.Pair = _contact_pairs[_contact_point_count]
		_contact_point_count += 1
		pair.partner = partner
		pair.depth = _contact_best.depths[point_index]
		pair.normal = partner.normal
		TankContact.friction_tangents(pair.normal, pair)
		pair.point = _contact_best.points[point_index]
		pair.arm_a = pair.point - _contact_self.com
		pair.arm_b = pair.point - body.com
		pair.inverse_mass_a = _contact_self.inverse_mass if self_free else 0.0
		pair.inverse_inertia_a = _contact_self.inverse_inertia if self_free else ZERO_BASIS
		var normal_delta: float = pair.inverse_mass_a + partner.inverse_mass \
			+ TankContact.angular_term(pair.normal, pair.arm_a, pair.inverse_inertia_a) \
			+ TankContact.angular_term(pair.normal, pair.arm_b, partner.inverse_inertia)
		var tangent_delta: float = pair.inverse_mass_a + partner.inverse_mass \
			+ TankContact.angular_term(pair.tangent, pair.arm_a, pair.inverse_inertia_a) \
			+ TankContact.angular_term(pair.tangent, pair.arm_b, partner.inverse_inertia)
		var tangent_delta_2: float = pair.inverse_mass_a + partner.inverse_mass \
			+ TankContact.angular_term(pair.tangent_2, pair.arm_a, pair.inverse_inertia_a) \
			+ TankContact.angular_term(pair.tangent_2, pair.arm_b, partner.inverse_inertia)
		pair.normal_mass = 1.0 / normal_delta if normal_delta > 0.000001 else 0.0
		pair.tangent_mass = 1.0 / tangent_delta if tangent_delta > 0.000001 else 0.0
		pair.tangent_mass_2 = 1.0 / tangent_delta_2 if tangent_delta_2 > 0.000001 else 0.0
		pair.normal_impulse = 0.0
		pair.tangent_impulse = 0.0
		pair.tangent_impulse_2 = 0.0
		pair.satisfied = false
		var approach: float = _contact_relative_velocity(pair).dot(pair.normal)
		pair.target_speed = -TankContact.RESTITUTION * approach if approach < 0.0 else 0.0


## `calculateRelativeVelocity` (`ContactIsland.as:349-370`): this body's velocity at the pair's point minus the other's.
func _contact_relative_velocity(pair: TankContact.Pair) -> Vector3:
	var partner: TankContact.Partner = pair.partner
	return _contact_self.velocity + _contact_self.angular_velocity.cross(pair.arm_a) \
		- partner.velocity - partner.angular_velocity.cross(pair.arm_b)


## `applyWorldImpulseAtLocalPoint` on both bodies (`ContactIsland.as:319-346`): [param impulse] on this one at the pair's
## point, its opposite on the other.
func _apply_contact_impulse(pair: TankContact.Pair, impulse: Vector3) -> void:
	var partner: TankContact.Partner = pair.partner
	_contact_self.velocity += impulse * pair.inverse_mass_a
	_contact_self.angular_velocity += pair.inverse_inertia_a * pair.arm_a.cross(impulse)
	partner.velocity -= impulse * partner.inverse_mass
	partner.angular_velocity -= partner.inverse_inertia * pair.arm_b.cross(impulse)


## True when the static map holds [param body] against being pushed along [param push] (a horizontal unit vector): its
## tank box — shrunk by [constant CONTACT_PROBE_INSET] on every side and raised [constant CONTACT_PROBE_LIFT] off its
## bottom, so the ground under it and a wall it slides along do not count — cannot be swept
## [constant CONTACT_PROBE_DISTANCE] that way. The stand-in for what the reference gets for free: its remote bodies are
## real bodies of the local world and collide with the map, so a tank pinned against a wall does not give way; a contact
## shadow would. ASSUMPTION (the three distances; see the constants).
func _contact_backed(space: PhysicsDirectSpaceState3D, body: TankContact.Body, push: Vector3) -> bool:
	var probe_height: float = TankContact.box_height(body.hull_size) - CONTACT_PROBE_LIFT
	if probe_height <= 0.05:
		return false
	_contact_probe_box.size = Vector3(maxf(body.hull_size.x - 2.0 * CONTACT_PROBE_INSET, 0.1), probe_height,
		maxf(body.hull_size.z - 2.0 * CONTACT_PROBE_INSET, 0.1))
	_contact_probe_query.transform = body.placement.translated_local(
		Vector3(0.0, CONTACT_PROBE_LIFT + probe_height * 0.5, 0.0))
	_contact_probe_query.motion = Vector3.ZERO
	# Already in the map (a pushed shadow can get there): held. A sweep ignores what it starts inside.
	if not space.intersect_shape(_contact_probe_query, 1).is_empty():
		return true
	_contact_probe_query.motion = push * CONTACT_PROBE_DISTANCE
	var fractions: PackedFloat32Array = space.cast_motion(_contact_probe_query)
	return not fractions.is_empty() and fractions[0] < 1.0


## Carries out a separation hint ([method apply_separation_hint]) at the reference's separation speed, after this step's
## own contact pass. A placement or a death ends it ([method teleport_to], [method apply_death]), and so does the map:
## a tank the static geometry holds on that side ([method _contact_backed], the contact pass's own probe) is not moved
## into it — the engine's map contacts would only fight the move every step.
func _advance_separation_hint(state: PhysicsDirectBodyState3D, dt: float) -> void:
	if _separation_left <= 0.0:
		return
	if not is_solid_tank():
		_separation_left = 0.0
		return
	_contact_self.fill(state.transform, get_hull_size(), state.linear_velocity, state.angular_velocity, mass, inertia,
		center_of_mass)
	if _contact_backed(state.get_space_state(), _contact_self, _separation_normal):
		_separation_left = 0.0
		return
	var distance: float = minf(_separation_left, TankContact.MAX_SEPARATION_SPEED * dt)
	_separation_left -= distance
	var moved: Transform3D = state.transform
	moved.origin += _separation_normal * distance
	state.transform = moved


# --- Physics ----------------------------------------------------------------------------------


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _teleport_pending:
		_teleport_pending = false
		state.transform = _teleport_transform
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
	if not is_physics_processing() or is_off_field():
		# Frozen by a tool (or not spawned yet), or off the field — before the first spawn, after a round restart,
		# and once the corpse is removed (parked, so it costs nothing until the respawn): hold the tank exactly
		# where it stands. A step that holds the tank still is a step the source would have run `clearAccumulators`
		# on, so the knockback of that interval is dropped here rather than saved up to fire at the unfreeze, and so
		# is a death kick that has not landed yet.
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		_clear_pending_hits()
		_death_kick_pending = false
		# A tank held still touches no other tank: nothing of a contact before the freeze may gate the limiter after it.
		_other_body_contact = false
		_slippery = false
		_upper_box_only = false
		# Nor rides one: its wheels are not cast, so the carrier of the step before says nothing about now (spec §6.2 R6).
		_carrier_tank = null
		return
	var dt: float = state.step
	if dt <= 0.0:
		# A zero-length step integrates nothing, so it is the same case as the frozen one above.
		_clear_pending_hits()
		_death_kick_pending = false
		_other_body_contact = false
		_slippery = false
		_upper_box_only = false
		return

	# Read here and not in _physics_process: this callback runs before the nodes' _physics_process of
	# the same step, so the axes read there would not reach a force until the next one.
	_read_input()
	_read_contacts(state)
	# The original's post-collision pass runs after the whole physics update returns
	# (TankPhysicsScene.as:70-71, i.e. after resolveContacts, integratePositions and postPhysics), so
	# it clamps the velocity a step has finished producing. With `custom_integrator` this callback is
	# the start of a step, and `state.linear_velocity` here is exactly that: the previous step's
	# post-solver velocity. Running it before anything else reads or rewrites the velocity — and after
	# _read_contacts, whose flags describe the configuration that produced it — is the same position
	# in the pipeline.
	_limit_hull_up_velocity(state)
	_advance_caps(dt)
	# After the limiter, before this step's forces: the reference writes the kick between two ticks, one whole step
	# integrates it, and the next step's limiter judges it (TankPhysicsScene.as:90-124 runs after the step).
	_advance_death_kick(state, dt)

	var body_transform: Transform3D = state.transform
	var up: Vector3 = body_transform.basis.y
	var forward: Vector3 = -body_transform.basis.z
	var right: Vector3 = body_transform.basis.x
	_center_of_mass_world = body_transform * state.center_of_mass_local
	_force_accumulator = Vector3.ZERO
	_torque_accumulator = Vector3.ZERO
	_drain_weapon_hits(dt)

	_update_wheels(state, dt)
	# RSC's `slipperyMode = !zafet() && soaring` (`Tank.as:1035`; O-C3), after this step's rays as there; written to the
	# body by [method _apply_map_friction] before the engine's solve of this same step.
	_slippery = _static_wheel_count == 0 and _is_soaring(state)
	var grounded: int = _grounded_left + _grounded_right
	if grounded > 0:
		var traction: float = _traction_factor(up)
		_apply_lateral_grip(state, right, traction, dt)
		_apply_drive(state, forward, grounded, dt)
		_apply_steering(state, up, traction, dt)
	_apply_anti_creep(up)
	# Tank-versus-tank contact in RSC's step order (`PhysicsScene.as:76-92`; docs/PHYSICS_SPEC.md "Tank-versus-tank
	# contact"): detect, the collision phase on the velocities before the integration, integrate, the contact phase and the
	# position correction — then a server separation hint the contact pass has not already answered.
	_detect_tank_contacts(state, dt)
	_tank_collision_phase(state)
	_integrate_velocity(state, dt)
	_tank_contact_phase(state, dt)
	_advance_separation_hint(state, dt)
	_advance_turret(dt, body_transform.basis)
	# After the turret (and the bot worker's own aim, which overrides _advance_turret): the weapon-hit boxes turn with it.
	_sync_turret_hit_boxes()


## The corpse's one physical response to a death, RSC's `Nyf.qav` (AS/obfuscation/fafiqu/Nyf.as:63-76, owner decision
## r5): [constant DEATH_EFFECT_DELAY] after the death (`tankexpl_goffset`, :18, waited out at :43-46) the body's summed
## forces are cleared (`clearAccumulators()`, :70), [constant DEATH_KICK_UP_SPEED] is ADDED to the world-up velocity
## (:72) and the angular velocity is SET to [constant DEATH_KICK_ANGULAR_VELOCITY] (:73), once. On the physics clock,
## so it lands `ceil(0.11 / step)` steps after the death whatever the frame rate (7 at 60 Hz), after this step's hull-up
## limiter: the next step's limiter judges it, and holds a wreck whose rays still touch the map to 2 m/s along its up
## axis (`Ziki.as:122-143`, [method _limit_hull_up_velocity]), as RSC's does. Applied by the owning client only: a
## [RemoteTank] draws its owner's stream, which carries the hop to everybody. A placement ([method teleport_to]), a
## rebuild, a revival or a freeze in between cancels it, as an effect killed before its delay never kicks (`Nyf.kill`,
## :52-55, checked by `play`, :39-42).
func _advance_death_kick(state: PhysicsDirectBodyState3D, dt: float) -> void:
	if not _death_kick_pending:
		return
	if not _is_dead:
		_death_kick_pending = false
		return
	_death_physics_age += dt
	if _death_physics_age < DEATH_EFFECT_DELAY:
		return
	_death_kick_pending = false
	# `clearAccumulators()` first (Nyf.as:70): nothing summed for this step lands on the kicked wreck.
	_clear_pending_hits()
	var before: Vector3 = state.linear_velocity
	state.linear_velocity = before + Vector3.UP * DEATH_KICK_UP_SPEED
	state.angular_velocity = DEATH_KICK_ANGULAR_VELOCITY
	_death_kick_count += 1
	_last_death_kick = {
		"before_linear": before,
		"after_linear": state.linear_velocity,
		"after_angular": state.angular_velocity,
	}


## PHYSICS_SPEC §2 "Hull-up limiter": `TankPhysicsScene.postPhysicsTankProcessor`
## (TankPhysicsScene.as:74-124; RSC's `Ziki.toqaco`, `AS/obfuscation/kyre/Ziki.as:98-148`, the same pass), transcribed
## line for line. It is **conditional** and it works on the
## **oriented hull up axis**, not on world up — copying its 2 m/s as an unconditional world-up clamp
## would be a different mechanism with a different effect, and the four clamps of
## [method _integrate_velocity] (which are Body.as:367-401, a separate and legitimate set) are not
## stand-ins for it either.
##
## A tank riding another purely on its suspension has no static contact ([method _read_contacts]: wheels on a tank do
## not count) and no box contact, and is soaring (the probe sees the map only), so the gate lets it through unclamped,
## as RSC's does (`Ziki.as:122`; spec §6.1 item 4, R3).
##
## Step by step:
## - `:90-91` the speed along the hull's own up axis;
## - `:92-96` if that axis has tipped past [constant HULL_UP_FLIP_DOT] — or is that flat and the tank
##   is moving down it — both the axis and the speed flip, so an overturned hull is limited away from
##   the surface it is lying on;
## - `:98` the gate. While the hull touches static geometry, touched it last step, touches another
##   body, **or** is not soaring, the limit applies. Fail all four — genuine free flight — and the
##   velocity is left alone, which is what keeps a real jump a real jump;
## - `:100-103` the ceiling is [constant MAX_UP_VELOCITY], raised to the previous step's own hull-up
##   speed while the tank is soaring with no static contact: a ratchet, so a flight that was already
##   fast is never re-clamped on the way up;
## - `:105-111` a weapon hit raises it further, by the velocity one source tick of that force would
##   give ([member _addition_forces_sum]; see [method apply_weapon_hit]) — and only if that is itself
##   over 2 m/s, otherwise it contributes nothing at all;
## - `:112-118` only the hull-up component is sheared; everything across it is untouched;
## - `:121-122` the sheared speed becomes the next step's ratchet input and the accumulator resets.
##
## The weapon term is "the up-velocity the step's hits gave": RSC's `(gib·up)·invMass·33/1000` (`Ziki.as:129-135`),
## whose force acts for exactly one 33 ms step. Here a hit's force is its impulse ÷ the Godot step it is integrated over
## ([method apply_weapon_hit]'s callers divide by `1 / physics_ticks_per_second`), so the term multiplies by that step,
## [member _addition_forces_dt] — not by REFERENCE_STEP, which over-counted by 0.033 / dt = 1.98× at 60 Hz
## (docs/RSC_PORT_SPEC.md §1.6, §3.1.8; this overrides the earlier "must not become dt" note, which assumed the sum held
## RSC's per-33 ms force).
##
## **What it does to a jump, with numbers, because this is easy to get wrong.** Take a hunter M0
## leaving a 30° crest at 8.0 m/s with the hull still lying along the ramp. Its velocity is
## `(0, +4.000, −6.928)` and its up axis is `(0, 0.866, 0.500)`, so `up_speed` is
## `4.000 · 0.866 − 6.928 · 0.500` = **0.000 m/s** against a 2.000 m/s ceiling: the shear at `:112`
## never runs, and the apex stays `4.000² / 2g` = **0.80 m**. The limiter does *nothing* to that jump.
## A *world*-up clamp would have cut 4.000 m/s to 2.000 and the apex to 0.20 m — four times lower —
## which is exactly the confusion this comment exists to stop. The limiter bites over that crest only
## once the velocity leads the hull's own pitch by `asin(2.0 / 8.0)` = **14.48°**, and a hull leaving a
## ramp lags by a fraction of a degree (rear-half support ≈ 10.3 kN·m against `I_x` ≈ 4860 kg·m² is
## ≈ 2.1 rad/s², so ≈ 0.15° over the three steps before the wheels leave). What it really limits is a
## suspension kick or a landing rebound *along the hull's own up axis* while the tank is still in
## contact — never ballistics it is flying through.
func _limit_hull_up_velocity(state: PhysicsDirectBodyState3D) -> void:
	var velocity: Vector3 = state.linear_velocity
	var up: Vector3 = state.transform.basis.y
	var up_speed: float = velocity.dot(up)
	if up.y < -HULL_UP_FLIP_DOT or (up.y < HULL_UP_FLIP_DOT and up_speed < 0.0):
		up_speed = -up_speed
		up = -up
	# `:97` updateSoaring(). The probe is the only shape cast this pass makes, and two independent
	# conditions make its answer provably unable to move any output of this pass, so it runs under
	# neither:
	#  - a hull that already has a static contact satisfies the gate on that term alone, and the
	#    ratchet at `:101` is itself behind `not hasContactsWithStatic`, so the value is never read;
	#  - a hull-up speed at or below MAX_UP_VELOCITY cannot be sheared whichever way the gate goes.
	#    Every branch of `:100-111` leaves `limit` at MAX_UP_VELOCITY or above (the ratchet only ever
	#    raises it, and the force term is either 0 or over MAX_UP_VELOCITY), so `up_speed > limit` is
	#    false; and `_previous_up_velocity` is then written the same unchanged `up_speed` down the
	#    clamped and the untouched path alike. Both outputs — the velocity and the ratchet input —
	#    are therefore identical for either answer.
	# False is both the cheap answer and the one that cannot change the outcome.
	var soaring: bool = false
	if not _static_contact and up_speed > MAX_UP_VELOCITY:
		soaring = _is_soaring(state)
	if _static_contact or _static_contact_prev or _other_body_contact or not soaring:
		var limit: float = MAX_UP_VELOCITY
		if not _static_contact and soaring and _previous_up_velocity > limit:
			limit = _previous_up_velocity
		var force_limit: float = _addition_forces_sum.dot(up) / mass * _addition_forces_dt
		if force_limit < MAX_UP_VELOCITY:
			force_limit = 0.0
		limit = maxf(force_limit, limit)
		if up_speed > limit:
			state.linear_velocity = velocity - up * (up_speed - limit)
			up_speed = limit
	_previous_up_velocity = up_speed
	_addition_forces_sum = Vector3.ZERO


## SoaringChecker.as:45-70: true while no static surface within the probe box faces world up to
## within 60°. The probe is the hull box grown by [constant SOARING_PROBE_DEPTH] of half-height and
## swept the same distance down the hull's own up axis (SoaringChecker.as:38-40, :74-80), i.e.
## reaching 0.25 m below the hull box with its top unmoved — the frames are mixed in the original
## too, the sweep in hull axes and the normal test in world axes (SoaringChecker.as:54-64).
##
## The ten wheel rays are deliberately *not* reused for this: they reach 0.40 m below the hull box
## from ten points, where the probe is a box reaching 0.25 m, and they are the source's own separate
## `hasContactsWithStatic` signal. Standing in for the probe with them would hold the clamp about
## 75 ms (0.15 m) too long at the 2 m/s the limiter allows.
##
## **It is a maximum, not a sample.** SoaringChecker.as:52-69 (RSC `Kysusufyk.wuqevylov`,
## `AS/obfuscation/kyre/Kysusufyk.as:42-66`) asks for *every* contact its box makes and keeps `max(normal · world up)`
## over all of them, so one floor contact anywhere in the box makes the tank not-soaring however many steeper faces are
## in there with it. Godot's `get_rest_info` reports the single **deepest** contact, which inverts the verdict whenever
## the box overlaps a steep face deeply and a floor shallowly — and a DEST map is ONE `StaticBody3D` holding every plane,
## box and the triangle mesh (`map_loader.gd`), so no per-body exclusion can separate them (CH-27). The probe therefore
## asks `collide_shape` for the contact pairs themselves — per shape, and per triangle of a concave shape — up to
## [constant SOARING_MAX_CONTACTS] of them, and stops at the first floor-facing one: a real maximum over the contacts.
##
## **Normal convention**, because the whole verdict hangs on its sign: each pair `collide_shape` returns is (the point on
## the query shape, the point on the static shape), so the second minus the first points *out of the static shape,
## towards the probe* — RSC's `normal · Z` for a contact whose shape1 is the probe (`Kysusufyk.as:53-56`): a floor under
## the probe box gives `y ≈ +1`, and `y >= GROUND_NORMAL_MIN_DOT` is "this contact is floor-facing", the `>= cos 60°` of
## `Nun.as:10-12`. A pair closer than [constant SOARING_MIN_DEPTH_SQUARED] is a touch, not a penetration, and gives no
## direction (RSC makes no `ShapeContact` for it). `tools/battle_check.gd` `_physics_soaring_probe` proves the sign and
## the maximum on four cases: a floor alone, a floor under a deep wall of the same body, the wall alone, and the floor
## and the wall as one triangle mesh.
func _is_soaring(state: PhysicsDirectBodyState3D) -> bool:
	# One answer per physics tick: the limiter and the slippery mode ([method _integrate_forces]) may both ask, about the
	# same entry pose (RSC evaluates it once per step for every tank, `Ziki.as:121`).
	var tick: int = Engine.get_physics_frames()
	if tick != _soaring_tick:
		_soaring_tick = tick
		_soaring_value = _probe_soaring(state)
	return _soaring_value


## The probe of [method _is_soaring], uncached.
func _probe_soaring(state: PhysicsDirectBodyState3D) -> bool:
	_soaring_query.transform = state.transform.translated_local(_soaring_centre)
	var points: Array[Vector3] = state.get_space_state().collide_shape(_soaring_query, SOARING_MAX_CONTACTS)
	# `Kysusufyk.wuqevylov` (`:42-63`): the largest `normal · Z` over every contact; soaring while it is under cos 60°.
	# Each pair is (point on the probe, point on the static shape): the second minus the first points out of the static
	# shape toward the probe — the contact's normal, per triangle of a concave shape too. No pair at all keeps the maximum
	# at 0 (`pokeh = contacts.length > 0` false), which is soaring.
	for index: int in range(0, points.size() - 1, 2):
		var out: Vector3 = points[index + 1] - points[index]
		if out.length_squared() <= SOARING_MIN_DEPTH_SQUARED:
			continue
		if out.normalized().y >= GROUND_NORMAL_MIN_DOT:
			return false
	return true


## Applies the weapon knockback [method apply_weapon_hit] summed since the last step and records it in
## the hull-up limiter's accumulator, the two halves of Tank.as:914-915. It runs *after* the limiter,
## which is what keeps the accumulator in step with the source: the limiter judges the velocity a
## step has already produced, so the forces it must know about are the ones that step integrated —
## the ones drained here one step earlier.
##
## [member _addition_forces_sum] is deliberately *not* cleared here — it has just been filled for the
## next step's limiter, and [method _limit_hull_up_velocity] is what resets it (`:122`).
func _drain_weapon_hits(dt: float) -> void:
	_force_accumulator += _pending_hit_force
	_torque_accumulator += _pending_hit_torque
	_addition_forces_sum += _pending_counted_force
	# The step these forces are integrated over: the limiter's weapon allowance multiplies by it (spec §1.6).
	_addition_forces_dt = dt
	_pending_hit_force = Vector3.ZERO
	_pending_hit_torque = Vector3.ZERO
	_pending_counted_force = Vector3.ZERO
	_full_rise_this_step = _pending_full_rise
	_pending_full_rise = false


## Drops the summed knockback that has not been integrated yet, and with it the limiter's own
## accumulator. This is `Body.clearAccumulators()` (Body.as:310-314), and it is called from the three
## places that correspond to the source's own calls: `Tank.spawn()` (Tank.as:1346), which
## [method teleport_to] is, and the two steps of [method _integrate_forces] that integrate nothing.
## [member _addition_forces_sum] goes with them because it is the same hit seen by the limiter one step
## later (TankPhysicsScene.as:122 resets it every tick), and a stale one would raise the 2 m/s ceiling
## for a hit the tank never actually took.
func _clear_pending_hits() -> void:
	_pending_hit_force = Vector3.ZERO
	_pending_hit_torque = Vector3.ZERO
	_pending_counted_force = Vector3.ZERO
	_pending_full_rise = false
	_full_rise_this_step = false
	_addition_forces_sum = Vector3.ZERO


## Raycasts the ten wheels, pushes each grounded one along the hull's up axis with a spring +
## damper and refreshes the per-track grounded counts, the ride height and the surface frame.
##
## RSC's `Halibukyd.lejokohyr` → `Tezy.update` (`AS/obfuscation/zuhelo/Halibukyd.as:73-105`; `AS/obfuscation/zuhelo/Tezy.as:50-128`).
## A ray is `TanksCollisionDetector.raycast` (`AS/obfuscation/kyre/TanksCollisionDetector.as:256-281`; spec §6.2 R1): the
## map as before (`intersect_ray` on [constant RAY_COLLISION_MASK]) AND every other ACTIVE tank's box
## ([method _collect_supports], [method TankContact.raycast_box]); the tank's hit wins only when it is STRICTLY nearer
## (`:264-272`, a tie keeps the map), and the winner alone must pass the 60° gate (`Tezy.as:78-81`) — so a carrier's
## roof is ground and its side is not, whatever the map below says. A wheel on a tank stands on a moving surface:
## its contact velocity is `v_b + ω_b × (hit − com_b)` (`Tezy.as:105-121`), a wheel on the map stands still
## (`:122-127`), and only the map wheels make static contact (`Halibukyd.as:60-71`; [member _static_wheel_count]). The
## spring and its damper act on THIS body only, at the ray origin (`Halibukyd.as:92`): RSC's carrier never feels its
## rider's suspension (spec §6.1 item 5). Then [method _update_surface_frame].
func _update_wheels(state: PhysicsDirectBodyState3D, dt: float) -> void:
	var body_transform: Transform3D = state.transform
	var up: Vector3 = body_transform.basis.y
	var down: Vector3 = -up
	var space: PhysicsDirectSpaceState3D = state.get_space_state()
	# k = |gravity| · mass / (2 · 5 · (0.50 − 0.25)) is `Havyra.juwina`'s
	# `scene.gravity.length() · mass / (2 · pehehi · (qagipi − hopatyf))` (`Havyra.as:134-138`): 2 · WHEELS_PER_TRACK ·
	# (SUSPENSION_RAY_LENGTH − SUSPENSION_REST_LENGTH) is that 250 source units by construction, so keep the expression
	# rather than the constant. It comes to 0.4 · g · mass (4 · mass at the default 10 m/s²), which makes the ride
	# height independent of both mass and gravity. Recomputed every step because both inputs move: the mass with the
	# loadout, and the gravity with the map (PHYSICS_SPEC §1) — which is why RSC re-reads the scene gravity every tick.
	var stiffness: float = _gravity * mass / (2.0 * float(WHEELS_PER_TRACK) * (SUSPENSION_RAY_LENGTH - SUSPENSION_REST_LENGTH))
	_collect_supports(body_transform.origin)
	if _support_wheels.size() < _support_count:
		_support_wheels.resize(_support_count)
	for candidate: int in _support_count:
		_support_wheels[candidate] = 0
	var tick: int = Engine.get_physics_frames()
	_grounded_left = 0
	_grounded_right = 0
	_static_wheel_count = 0
	_tank_wheel_count = 0
	var travel_sum: float = 0.0
	for index: int in WHEEL_COUNT:
		var origin: Vector3 = body_transform * _wheel_offsets[index]
		_wheel_points[index] = origin
		var previous_compression: float = _wheel_compression[index]

		# The query object is this wheel's own and is only re-aimed: the mask and the exclusion were
		# set once in _build_wheel_queries().
		var query: PhysicsRayQueryParameters3D = _wheel_queries[index]
		query.from = origin
		query.to = origin + down * SUSPENSION_RAY_LENGTH
		var hit: Dictionary = space.intersect_ray(query)
		var found: bool = false
		var distance: float = SUSPENSION_RAY_LENGTH
		var normal: Vector3 = Vector3.UP
		var point: Vector3 = origin
		if not hit.is_empty():
			point = hit.get("position", origin)
			normal = hit.get("normal", Vector3.UP)
			distance = clampf(origin.distance_to(point), 0.0, SUSPENSION_RAY_LENGTH)
			found = true
		# The nearest other tank's box (`qeriwi`, `TanksCollisionDetector.as:480-524`: the smallest `t` in [0, 0.50]).
		var support: int = -1
		for candidate: int in _support_count:
			if TankContact.raycast_box(_support_bodies[candidate], origin, down, SUSPENSION_RAY_LENGTH, _support_hit) \
					and (support < 0 or _support_hit.t < _support_best.t):
				support = candidate
				_support_best.t = _support_hit.t
				_support_best.normal = _support_hit.normal
				_support_best.point = _support_hit.point
		if support >= 0 and (not found or _support_best.t < distance):
			found = true
			distance = _support_best.t
			normal = _support_best.normal
			point = _support_best.point
		else:
			support = -1
		var normal_up: float = normal.y if found else 1.0
		var is_grounded: bool = found and normal_up > GROUND_NORMAL_MIN_DOT

		_wheel_grounded[index] = 1 if is_grounded else 0
		_wheel_normal_up[index] = normal_up
		_wheel_on_tank[index] = 1 if is_grounded and support >= 0 else 0
		if not is_grounded:
			# The suspension retains its last contact compression across airtime (`Tezy.as:73-76`).
			_wheel_surface_velocity[index] = Vector3.ZERO
			continue

		_wheel_hit_points[index] = point
		if support >= 0:
			var carrier: TankContact.Body = _support_bodies[support]
			_wheel_surface_velocity[index] = carrier.velocity + carrier.angular_velocity.cross(point - carrier.com)
			_tank_wheel_count += 1
			_support_wheels[support] += 1
			_support_tick_by_id[_support_tanks[support].get_contact_id()] = tick
		else:
			_wheel_surface_velocity[index] = Vector3.ZERO
			_static_wheel_count += 1
		var compression: float = SUSPENSION_RAY_LENGTH - distance
		_wheel_compression[index] = compression
		# `Tezy.wuvikizym` (`Tezy.as:84-94`): spring plus damper, the damper from the compression this ray had the
		# last step it was grounded (zero for a newly built ray), so a landing is damped.
		var force: float = stiffness * compression + (compression - previous_compression) / dt * _damping
		if force < 0.0:
			# Springs push, never pull.
			force = 0.0
		_add_force_at(up * force, origin)
		travel_sum += distance
		if index < WHEELS_PER_TRACK:
			_grounded_left += 1
		else:
			_grounded_right += 1

	_contact_count = _grounded_left + _grounded_right
	_ride_height = travel_sum / float(_contact_count) if _contact_count > 0 else -1.0
	_update_surface_frame()
	_update_carrier()


## Which tank this one RIDES this step (docs/RSC_PORT_SPEC.md §6.2 R6): the one tank at least half of the grounded
## wheels stand on — the spec's rule; with fewer the tank is on the map, or astride two tanks, and its world pose is the
## whole truth — into [member _carrier_tank], with that tank's box as the rays of this step saw it. Arena's own (owner
## decision O-C4): RSC needs no such notion, a remote tank there being a simulated body that stands on its carrier by
## its own rays (`AS/obfuscation/zuhelo/Tezy.as:77`; `AS/alternativa/tanks/models/tank/TankModel.as:393-416`).
func _update_carrier() -> void:
	_carrier_tank = null
	if _tank_wheel_count == 0 or _contact_count == 0:
		return
	var best: int = -1
	for candidate: int in _support_count:
		if _support_wheels[candidate] > 0 and (best < 0 or _support_wheels[candidate] > _support_wheels[best]):
			best = candidate
	if best < 0 or _support_wheels[best] * 2 < _contact_count:
		return
	var body: TankContact.Body = _support_bodies[best]
	_carrier_tank = _support_tanks[best]
	_carrier_pose = body.placement
	_carrier_velocity = body.velocity
	_carrier_angular_velocity = body.angular_velocity
	_carrier_com = body.com


## The other tanks' boxes this step's wheel rays test (spec §6.2 R1), into [member _support_bodies]: every tank of
## [member _contact_tanks] that takes part in contacts ([method is_solid_tank]: RSC's active tank box, group TANK |
## ACTIVE_TRACK | WEAPON, is the only shape an active tank's rays — group ACTIVE_TRACK — can hit, `Tank.as:948-966`; a
## standing wreck too (group 11, `TankModel.as:1094`); phantoms never) within reach of this one ([method contact_near]),
## at the pose it offers a rider ([method get_support_body]). None at all while THIS tank is a phantom: a phantom's
## rays are INACTIVE_TRACK and see no tank (`Tank.as:953`); a wreck's see tanks as an active tank's do (its rays keep
## ACTIVE_TRACK).
func _collect_supports(at: Vector3) -> void:
	_support_count = 0
	if _contact_tanks.is_empty() or not is_solid_tank():
		return
	var tick: int = Engine.get_physics_frames()
	var own_reach: float = get_footprint_radius() + _hull_height
	for other: PlayerTank in _contact_tanks:
		if not is_instance_valid(other) or other == self or not other.is_solid_tank():
			continue
		if not other.contact_near(at, own_reach + other.get_footprint_radius() + other.get_hull_size().y + CONTACT_REACH_MARGIN):
			continue
		var body: TankContact.Body = other.get_support_body(tick)
		if body == null:
			continue
		if _support_count == _support_bodies.size():
			_support_bodies.append(body)
			_support_tanks.append(other)
		else:
			_support_bodies[_support_count] = body
			_support_tanks[_support_count] = other
		_support_count += 1


## RSC's surface frame, `Havyra.memuwabyc` / `zypoca` (`AS/obfuscation/zuhelo/Havyra.as:330-422`; spec §6.2 R2), over the
## n grounded wheels of both tracks: [member _surface_velocity] = Σ v_c / n (`wigo`), and
## [member _surface_angular_velocity] = (1/n) · Σ (r × v_c) / |r|² over the wheels whose hit lies more than 1 cm from the
## hits' centroid (`r = hit − centroid`, `|r|² > 1` cm², [constant SURFACE_ARM_MIN_SQUARED]) (`kopelazo`). Map wheels
## count in n with a velocity of zero. Plus each track's own mean (`rumejehy`, `Halibukyd.as:93-95,107-112`) for the
## tread. On the map alone every contact velocity is zero, so the frame is exactly zero and nothing below changes.
func _update_surface_frame() -> void:
	_surface_velocity = Vector3.ZERO
	_surface_angular_velocity = Vector3.ZERO
	_track_surface_left = Vector3.ZERO
	_track_surface_right = Vector3.ZERO
	var grounded: int = _grounded_left + _grounded_right
	if _tank_wheel_count == 0 or grounded == 0:
		return
	var centroid: Vector3 = Vector3.ZERO
	for index: int in WHEEL_COUNT:
		if _wheel_grounded[index] != 0:
			centroid += _wheel_hit_points[index]
	var share: float = 1.0 / float(grounded)
	centroid *= share
	for index: int in WHEEL_COUNT:
		if _wheel_grounded[index] == 0:
			continue
		var contact_velocity: Vector3 = _wheel_surface_velocity[index]
		_surface_velocity += contact_velocity
		if index < WHEELS_PER_TRACK:
			_track_surface_left += contact_velocity
		else:
			_track_surface_right += contact_velocity
		var arm: Vector3 = _wheel_hit_points[index] - centroid
		var arm_squared: float = arm.length_squared()
		if arm_squared > SURFACE_ARM_MIN_SQUARED:
			_surface_angular_velocity += arm.cross(contact_velocity) / arm_squared
	_surface_velocity *= share
	_surface_angular_velocity *= share
	if _grounded_left > 0:
		_track_surface_left /= float(_grounded_left)
	if _grounded_right > 0:
		_track_surface_right /= float(_grounded_right)


## 1 while the hull's up axis is within 45° of world up, fading linearly to 0 between 45° and 60°.
static func _traction_factor(up: Vector3) -> float:
	var cosine: float = clampf(up.y, -1.0, 1.0)
	if cosine >= cos(TRACTION_FULL_ANGLE):
		return 1.0
	if cosine < cos(GROUND_NORMAL_MAX_ANGLE):
		return 0.0
	return (GROUND_NORMAL_MAX_ANGLE - acos(cosine)) / (GROUND_NORMAL_MAX_ANGLE - TRACTION_FULL_ANGLE)


## Bleeds the sideways component of the velocity RELATIVE TO THE SURFACE toward zero at
## `sideAcceleration · slope · GRIP`, never past zero, and writes the result straight into the body's velocity; forward
## and vertical are untouched. `Havyra.zujyj` (`AS/obfuscation/zuhelo/Havyra.as:205-240`): `v_rel = v − wigo`, its
## right component reduced by `dyhi · s · dt`, `v = wigo + v_rel` — i.e. only the right component of `v` moves, by
## the same amount (spec §6.2 R2; [member _surface_velocity] is zero on the map). [constant LATERAL_GRIP] is 1.0,
## preserving the original hull-specific lateral inertia.
func _apply_lateral_grip(state: PhysicsDirectBodyState3D, right: Vector3, traction: float, dt: float) -> void:
	var velocity: Vector3 = state.linear_velocity
	var lateral: float = (velocity - _surface_velocity).dot(right)
	if is_zero_approx(lateral):
		return
	var bleed: float = _side_acceleration * LATERAL_GRIP * _terrain_grip * traction * dt
	var reduced: float = 0.0
	if absf(lateral) > bleed:
		reduced = lateral - signf(lateral) * bleed
	state.linear_velocity = velocity + right * (reduced - lateral)


## PHYSICS_SPEC §2 "Drive", `Havyra.zujyj` (`AS/obfuscation/zuhelo/Havyra.as:245-289`): the throttle picks an
## acceleration (coast at `acceleration`, never past zero; against the motion `reverseAcceleration`), the target speed
## is clamped to the current cap, the step is tapered while accelerating and floored at DRIVE_MIN_ACCELERATION past
## half the nominal top speed; the resulting force is multiplied by the traction term and split over the grounded
## wheels, each faded by its own ground normal (the hull-tilt factor does not enter here — in RSC only the lateral grip
## and the steering are scaled by it; `cejigof`, `:424-459`).
##
## The speed the drive works on is the forward speed RELATIVE TO THE SURFACE (`_local_28 = v_rel · forward`, `:211`;
## spec §6.2 R2), so a rider idling on a moving carrier is braked toward the carrier's speed, not toward rest; the force
## itself is a world force on this body only (`:455`).
##
## Which of the two speed limits each of those three reads is not interchangeable: the clamp and the
## taper use the ramped cap, the floor's threshold uses the nominal [member max_speed]. That is how
## the original splits them and it only becomes visible while the cap is ramping, i.e. as soon as
## anything writes `max_speed` after the tank has been set up.
func _apply_drive(state: PhysicsDirectBodyState3D, forward: Vector3, grounded: int, dt: float) -> void:
	var cap: float = _speed_cap
	if cap <= 0.0:
		return
	var speed: float = (state.linear_velocity - _surface_velocity).dot(forward)
	var speed_sign: float = _sign_of(speed)
	var step: float = 0.0
	if is_zero_approx(_throttle):
		# The ground's rolling drag only acts here, while coasting, so it never touches the top speed.
		step = -speed_sign * _acceleration * (1.0 + _terrain_drag) * dt
		if not is_equal_approx(speed_sign, _sign_of(speed + step)):
			# Coasting never drags the tank past zero into a reverse.
			step = -speed
	else:
		var rate: float = _acceleration * _terrain_accel
		if speed_sign * _sign_of(_throttle) < 0.0:
			# Throttle against the current direction: this is the braking / direction-flip rate.
			rate = _reverse_acceleration * _terrain_brake
		step = _throttle * rate * dt

	var target: float = clampf(speed + step, -cap, cap)
	var change: float = target - speed
	var taper: float = clampf(1.0 - absf(speed / cap), 0.0, 1.0)
	if taper < 1.0 and _throttle * speed_sign > 0.0:
		change *= taper
	var demand: float = change / dt
	if absf(demand) < DRIVE_MIN_ACCELERATION and absf(target) > 0.5 * max_speed:
		demand = _sign_with_epsilon(demand, DRIVE_SIGN_EPSILON) * DRIVE_MIN_ACCELERATION
	if is_zero_approx(demand):
		return

	var total: float = demand * mass * (float(grounded) + TRACTION_TERM * (TRACTION_REFERENCE - float(grounded))) / TRACTION_DIVISOR
	var per_wheel: float = total / float(grounded)
	for index: int in WHEEL_COUNT:
		if _wheel_grounded[index] == 0:
			continue
		var angle: float = absf(acos(clampf(_wheel_normal_up[index], -1.0, 1.0)))
		if angle >= GROUND_NORMAL_MAX_ANGLE:
			continue
		var fade: float = 1.0
		if angle > TRACTION_FULL_ANGLE:
			fade = (GROUND_NORMAL_MAX_ANGLE - angle) / (GROUND_NORMAL_MAX_ANGLE - TRACTION_FULL_ANGLE)
		_add_force_at(forward * (per_wheel * fade), _wheel_points[index])


## PHYSICS_SPEC §2 "Steering", `Havyra.zujyj` (`AS/obfuscation/zuhelo/Havyra.as:290-320`): the yaw rate RELATIVE TO THE
## SURFACE (`(ω − kopelazo) · up`, `:212`; spec §6.2 R2) integrates at `turnAcceleration` — `reverseTurnAcceleration`
## while counter-steering (`naj`, `:306-309`, `:324-328`) — scaled by the slope factor, clamped to the ramped cap,
## halved while one track has no wheel down (`:290-294`, `:316`), and written back as `ω = kopelazo + ω_rel` with only
## the up component replaced (`:317-320`): pitch and roll stay whatever the suspension produced, and a rider turns with
## its carrier.
##
## With the steering released the yaw is braked at **`turnAcceleration`** (O-C1, docs/RSC_PORT_SPEC.md §8.1: RSC reads
## `hodylaqi` = turnAcceleration into `_local_35` and only the counter-steer branch swaps in `riwiq`, `Havyra.as:244`,
## `:296-303`, p-code `Havyra.pcode:1499-1502`, `:1832`; this port braked at `reverseTurnAcceleration`, ProTLVK's rate,
## before). One departure stays, at the owner's request (2026-09-24, PHYSICS_SPEC §3 "Found while measuring"): that
## brake is suspended while the hull box touches a wall ([member _wall_contact]). Pressed against a wall 20°-45° off its
## normal, the brake is about as strong as the yaw the wall's reaction can add, so the nose was never turned along the
## wall and the tank ground to a stop; with the brake off the wall swings the nose along itself and the tank glides on.
## The yaw is still clamped to the ramped turn cap, and the brake is back the step the wall is gone, so nothing spins on.
##
## [member inverse_back_driving] (RSC's `gazop`, O-C6): while the throttle is reversing, the steering step is negated
## (`:311-314`) and the counter-steer test looks at the mirrored input (`naj`, `:324-328`).
func _apply_steering(state: PhysicsDirectBodyState3D, up: Vector3, traction: float, dt: float) -> void:
	var angular: Vector3 = state.angular_velocity
	var yaw_rate: float = (angular - _surface_angular_velocity).dot(up)
	var yaw_sign: float = _sign_of(yaw_rate)
	var step: float = 0.0
	if is_zero_approx(_steer):
		if not _wall_contact:
			step = -yaw_sign * _turn_acceleration * _terrain_steer * traction * dt
			if not is_equal_approx(yaw_sign, _sign_of(yaw_rate + step)):
				step = -yaw_rate
	else:
		var mirrored: bool = _throttle < 0.0 and _inverse_back_active()
		var rate: float = _turn_acceleration * _terrain_steer
		if _steer * yaw_sign * (-1.0 if mirrored else 1.0) < 0.0:
			rate = _reverse_turn_acceleration
		step = _steer * rate * traction * dt
		if mirrored:
			step = -step
	var limit: float = _turn_cap
	if _grounded_left == 0 or _grounded_right == 0:
		limit *= 0.5
	var target: float = clampf(yaw_rate + step, -limit, limit)
	state.angular_velocity = angular + up * (target - yaw_rate)


## RSC's `gazop` for this step (`Havyra.as:311`, control bit 4, `AS/obfuscation/garud/Giwomo.as:18,79`): the player's
## setting while the keyboard drives this tank (`Rocuva.as:105-116` writes the bit from the setting), else
## [member inverse_back_driving].
func _inverse_back_active() -> bool:
	if controls_enabled and not _override_active:
		return InputBindings.inverse_back_driving()
	return inverse_back_driving


## PHYSICS_SPEC §2 "Anti-creep", `Havyra.munav` (`AS/obfuscation/zuhelo/Havyra.as:461-486`): with at least half of one
## track down — wheels on another tank count, as RSC's `legugequp` does (spec §6.1 item 4) — and the hull within 45° of
## level, `mass · (up · (gravity · up) − gravity)` cancels the tangential part of gravity. Without
## it tanks slide down every ramp.
func _apply_anti_creep(up: Vector3) -> void:
	if _grounded_left < ANTI_CREEP_MIN_WHEELS and _grounded_right < ANTI_CREEP_MIN_WHEELS:
		return
	var gravity_vector: Vector3 = Vector3(0.0, -_gravity, 0.0)
	var along: float = gravity_vector.dot(up)
	if absf(along) <= _gravity * LEVEL_MIN_DOT:
		return
	_force_accumulator += (up * along - gravity_vector) * mass


## PHYSICS_SPEC §2 "Clamps": gravity, the accumulated forces, the 0.997 damping and the four
## velocity limits, all written back into the body state (custom_integrator does none of it) —
## `Body.integrateLinearVelocity` / `integrateAngularVelocity` (`AS/alternativa/physics/Body.as:367-414`). The
## horizontal cap is the WORLD-frame one even for a tank riding another (`setMaxSpeedXY`, `Tank.as:1033`; spec §6.1
## item 3): a rider slower than its carrier is held to its own cap and slides off the back.
func _integrate_velocity(state: PhysicsDirectBodyState3D, dt: float) -> void:
	var acceleration: Vector3 = _force_accumulator / mass + Vector3(0.0, -_gravity, 0.0)
	acceleration.y = maxf(acceleration.y, MIN_VERTICAL_ACCELERATION)
	var previous: Vector3 = state.linear_velocity
	var decay: float = pow(VELOCITY_DAMPING, dt / REFERENCE_STEP)
	var velocity: Vector3 = (previous + acceleration * dt) * decay
	if absf(velocity.y) > MAX_VERTICAL_SPEED:
		velocity.y = signf(velocity.y) * MAX_VERTICAL_SPEED
	var rise_limit: float = MAX_VERTICAL_SPEED_RISE * (dt / REFERENCE_STEP)
	if _full_rise_this_step:
		# A step that integrates a mine's blast, an RSC recoil or an RSC server knockback (_pending_full_rise): the original's
		# one step takes the whole allowance.
		rise_limit = MAX_VERTICAL_SPEED_RISE
		_full_rise_this_step = false
	if velocity.y - previous.y > rise_limit:
		velocity.y = previous.y + rise_limit
	var horizontal: float = Vector2(velocity.x, velocity.z).length()
	if horizontal > _speed_cap:
		var scale: float = _speed_cap / horizontal
		velocity.x *= scale
		velocity.z *= scale
	state.linear_velocity = velocity

	var angular: Vector3 = (state.angular_velocity + state.inverse_inertia_tensor * _torque_accumulator * dt) * decay
	if angular.length() > MAX_ANGULAR_SPEED:
		angular = angular.normalized() * MAX_ANGULAR_SPEED
	state.angular_velocity = angular


## Caps ramp, they do not jump: the speed cap rises at 1 m/s² and falls at 10 m/s², the turn cap
## rises at 0.3 rad/s² and falls at 10 rad/s².
func _advance_caps(dt: float) -> void:
	_speed_cap = _ramp(_speed_cap, max_speed, SPEED_CAP_RISE, SPEED_CAP_FALL, dt)
	_turn_cap = _ramp(_turn_cap, _turn_rate, TURN_CAP_RISE, TURN_CAP_FALL, dt)


## Writes the two ramp targets from the hull's own numbers, the running supply boost and the freeze
## slow. The caps themselves are untouched — they ramp toward these in [method _advance_caps], which
## is the whole point of a supply effect (and of a slow) going through the model instead of around it.
##
## The boost and the slow MULTIPLY: a nitro taken while frozen is 1.5 × 0.5, which is what the
## original's two independent effect objects came to.
func _write_cap_targets() -> void:
	var active: bool = _boost_left > 0.0
	max_speed = _base_max_speed * (_boost_speed_factor if active else 1.0) * _slow_speed_factor
	turn_speed = _base_turn_speed * (_boost_turn_factor if active else 1.0) * _slow_turn_factor
	_turn_rate = deg_to_rad(turn_speed)


## PHYSICS_SPEC §2 "Turret": reversing direction zeroes the rate, otherwise it integrates at the
## turret's own acceleration, clamps to its own speed and wraps. It applies no torque to the hull.
##
## Mouse control (docs/CONTROLS_SPEC.md §3) turns it toward a target angle instead: the mouse look's
## WORLD yaw projected into the hull frame [param hull_basis] every step (TARGET_ANGLE_WORLD, Turret.as:
## 154-157), the yaw a held look-around keeps, or Shaft's mouse-aim target (TARGET_ANGLE_LOCAL). A tool's
## input override and a death keep the keyboard path. While the battle input is locked ([member controls_enabled]
## false: the chat, a dialog, the finish window) the turret stands still, the mouse look's target included — RSC's
## `Rib.lock` (docs/CONTROLS_SPEC.md §3.3).
func _advance_turret(dt: float, hull_basis: Basis = Basis.IDENTITY) -> void:
	_apply_gyroscope(hull_basis)
	# RSC `Rib.lock` on the battle input lock (`O/cawutare/Kipycuzed.as:27-31` → `TankModel.as:655-659` → `O/garud/Rib.as:
	# 122-130`): the speed and the bits go and `Rib.rotate` turns nothing while locked (`:212`) — the mouse look's target too.
	if not _is_dead and not _override_active and not controls_enabled:
		_turret_rate = 0.0
		_turret_direction = 0.0
		return
	if not _is_dead and not _override_active:
		if _chassis_locked and _turret_local_target_active:
			_rotate_turret_to_local(_turret_local_target, dt)
			return
		if _mouse_look_active and not _chassis_locked:
			_rotate_turret_to_local(_look_around_yaw if _look_around_held else _hull_local_yaw(_mouse_look_yaw, hull_basis), dt)
			return
	if _center_turret and is_zero_approx(_turret_yaw):
		_turret_yaw = 0.0
		_turret_rate = 0.0
		_center_turret = false
		return
	var direction: float = -_sign_of(_turret_yaw) if _center_turret else _sign_of(_turret_input)
	if not is_equal_approx(direction, _turret_direction):
		_turret_rate = 0.0
		_turret_direction = direction
	if is_zero_approx(direction):
		_turret_rate = 0.0
		return
	# Both caps take the weapon's multiplier ([method set_turret_rate_multiplier]): the original
	# multiplies `maxTurretTurnSpeed` and `turretTurnAcceleration` by the same number
	# (MachineGunModel.as:512-516), so a spun-up vulcan is slower to start turning as well as slower
	# at the top. It is 1.0 unless a weapon is writing it, which is why there is no branch here. The freeze slow
	# scales the cap alone ([method apply_freeze_slow]: RSC sends `turretTurnAcceleration` unchanged).
	var rate_cap: float = _turret_turn_rate * _turret_rate_multiplier * _thermal_turret_multiplier
	_turret_rate = clampf(_turret_rate + direction * _turret_turn_acceleration * _turret_rate_multiplier * dt, -rate_cap, rate_cap)
	var next_yaw: float = _turret_yaw + _turret_rate * dt
	if _center_turret and _sign_of(next_yaw) != _sign_of(_turret_yaw):
		_turret_yaw = 0.0
		_turret_rate = 0.0
		_center_turret = false
	else:
		_turret_yaw = wrapf(next_yaw, -PI, PI)
	_turret_root.rotation = Vector3(0.0, _turret_yaw, 0.0)


## `Tank.applyGyroscopeEffect` (client-main Tank.as:711-727, the first thing `beforePhysicsStep` does): with the gyroscope
## on, the turret's hull-relative angle takes back the hull's yaw of the last step times the gyroscope's power, so the
## turret keeps that share of its WORLD aim while the hull turns (docs/WEAPONS_SPEC.md §3.3 "Vulcan"). The power is the
## weapon's: `MachineGunModel.updateSpeed` calls `Tank.setGyroscopePower(state / 2)` (MachineGunModel.as:517), which
## [SpinupWeapon] publishes as `gyroscope_power()` — its GYROSCOPE_POWER_DIVISOR is 1 in this build (HOTFIX_0_2_3.md), so a
## spun-up vulcan keeps its whole aim. The other weapons have no such method and the turret is left alone. Read here,
## on the local tank only: a [RemoteTank] takes its turret angle from its owner's stream and never gets this far.
##
## The step's yaw is measured as the source does it — from the hull's forward axis of the last step to this one, about the
## last step's up axis. [member _gyroscope_basis] is refreshed on EVERY call, so a gyroscope that switches on measures one
## step and not everything since it was last on; [method teleport_to] sets it with the tank.
func _apply_gyroscope(hull_basis: Basis) -> void:
	var previous: Basis = _gyroscope_basis
	_gyroscope_basis = hull_basis
	if _is_dead or _weapon == null or not _weapon.has_method(&"gyroscope_power"):
		return
	var power: float = float(_weapon.call(&"gyroscope_power"))
	if power <= 0.0:
		return
	var before: Vector3 = -previous.z
	var after: Vector3 = -hull_basis.z
	var yaw_step: float = atan2(after.cross(before).dot(previous.y), before.dot(after))
	if not is_finite(yaw_step):
		return
	_turret_yaw = wrapf(_turret_yaw + yaw_step * power, -PI, PI)
	_turret_root.rotation = Vector3(0.0, _turret_yaw, 0.0)


## `Turret.rotateToLocalDirection` (client-to-original Turret.as:180-204) with `calculateTurnSpeed`
## (:206-210), line for line: within TURRET_TARGET_EPSILON the turret snaps onto [param target] and
## stops; a speed that points away from the target is zeroed; the step is taken at the speed the turret
## had, snapping when it would pass the target; then the speed walks toward `sign(delta) × max` at the
## acceleration. The speed and the acceleration are the TURRET's own, with the weapon's multiplier
## (`turnSpeedNumber / TURN_SPEED_COUNT` is 3 / 3) — not TankiVerse's copy, which turned it at the hull's
## maxTurnSpeed (client-main Tank.as:994-998).
func _rotate_turret_to_local(target: float, dt: float) -> void:
	# A keyboard key after this starts its own ramp from rest (PHYSICS_SPEC §2 "Turret").
	_turret_direction = 0.0
	var delta_angle: float = wrapf(target - _turret_yaw, -PI, PI)
	if absf(delta_angle) < TURRET_TARGET_EPSILON:
		_turret_yaw = wrapf(target, -PI, PI)
		_turret_rate = 0.0
	else:
		if delta_angle * _turret_rate <= 0.0:
			_turret_rate = 0.0
		var step: float = _turret_rate * dt
		if absf(step) > absf(delta_angle):
			_turret_yaw = wrapf(target, -PI, PI)
		else:
			_turret_yaw = wrapf(_turret_yaw + step, -PI, PI)
		_turret_rate = move_toward(_turret_rate, signf(delta_angle) * _turret_turn_rate * _turret_rate_multiplier * _thermal_turret_multiplier,
			_turret_turn_acceleration * _turret_rate_multiplier * dt)
	_turret_root.rotation = Vector3(0.0, _turret_yaw, 0.0)


## Records whether the hull box itself is against something too steep to be floor, takes the
## hull-up limiter's two static-contact flags, and whether every map contact was the upper central box's
## ([member _upper_box_only], [method _apply_map_friction]; A-P4) — the contact names the body's own shape
## (`get_contact_local_shape`), the shape owner its CollisionShape3D.
##
## `hasContactsWithStatic` (`coruziva`) is the OR of two halves in RSC and of the same two here (spec §6.2 R3): the
## wheels — `Tank.zafet()` → `Halibukyd.coruziva`, a grounded ray whose hit is NOT on a tank body
## (`AS/obfuscation/kyre/TanksCollisionDetector.as:116`; `AS/obfuscation/zuhelo/Halibukyd.as:60-71`;
## `BattleUtils.pote`, `BattleUtils.as:128-131`), which is [member _static_wheel_count]: wheels standing on another
## tank do not count — and the hull's map boxes touching static geometry (`TanksCollisionDetector.as:124-129`), which is
## `state.get_contact_count()`, live because the body is a contact monitor on mask 1 (the engine never pairs two tanks).
## So a tank riding another purely on its suspension has no static contact, as in RSC (spec §6.1 item 4).
## `wasContactWithStatic` (`lurivih`) is last step's value (`TanksCollisionDetector.as:114`).
##
## The timing is why this sits here and not after [method _update_wheels]: the source computes both
## flags at the *start* of the tick whose velocity the limiter then judges. At this point
## [member _static_wheel_count] still holds the rays of the previous step — cast at the entry transform of
## the step that produced the velocity — and `state.get_contact_count()` reports that step's solver
## contacts. Refreshing them after the wheels run would describe a later configuration than the
## velocity being clamped.
##
## [b]The budget this walks is `max_contacts_reported`, and the scene owns it[/b]
## (player_tank.tscn:18; nothing in this script writes it, so changing it here would be a second,
## losing owner). It is 24 rather than the 8 a single hull box needs because of the chamfer plates of
## [method _apply_chamfer_shapes], for three reasons that only bite together. The four-shape set is
## roughly twice the manifolds at a wall — the plates share the hull's full width, so a wall flush
## against the hull is overlapped by the central box and by whichever plate reaches it, and Godot
## caps each shape-pair at four solver contacts, so the map body alone can produce more than 8. The
## reported list is then not ordered by usefulness: once it is full a new contact evicts the
## *shallowest* stored one, and a glancing wall normal is exactly the shallow contact that loses to a
## deeper floor or ledge contact. The loop below takes the first wall-like normal it finds, so a
## wall contact that never reached the list makes [method is_on_wall] read false while the hull is
## genuinely against a wall. It is a reporting budget only — it does not change the solve — and the
## source has no per-body cap at all (TanksCollisionDetector.as:165-173 folds every ShapeContact the
## four shapes generate into one BodyContact).
func _read_contacts(state: PhysicsDirectBodyState3D) -> void:
	_wall_contact = false
	_wall_normal = Vector3.ZERO
	var count: int = state.get_contact_count()
	_static_contact_prev = _static_contact
	_static_contact = _static_wheel_count > 0 or count > 0
	_upper_box_only = count > 0 and _central_upper != null
	for index: int in count:
		var normal: Vector3 = state.get_contact_local_normal(index)
		if not _wall_contact and absf(normal.y) < WALL_NORMAL_MAX_DOT:
			_wall_contact = true
			_wall_normal = normal
		if _upper_box_only and shape_owner_get_owner(shape_find_owner(state.get_contact_local_shape(index))) != _central_upper:
			_upper_box_only = false


func _add_force_at(force: Vector3, world_point: Vector3) -> void:
	_force_accumulator += force
	_torque_accumulator += (world_point - _center_of_mass_world).cross(force)


## A new life on the remembered spawn: the life reset ([method _reset_life]) around the placement.
## The two halves of the reset sit on either side of the teleport, in the order they always did, so
## the local tank's respawn is exactly what it was before the split. [param server_spawn]: the server's point
## ([method _respawn_placement]).
func _respawn(server_spawn: bool = false) -> void:
	var placement: Transform3D = _respawn_placement(server_spawn)
	_clear_life_state()
	teleport_to(placement)
	_restore_life()


## RSC's server lifts the point 200 cm (`K/battles/BattleTank.kt:266`) and every client sets the body POSITION — its
## centre of mass — there (`TankModel.as:1016-1065` → `gakawa` `:405-416` → `Tank.lymyfedyh`, `Tank.as:900-911`), so a
## server spawn ([param server_spawn]) puts the centre of mass RESPAWN_LIFT above the point; an offline placement keeps
## the tools' seat, the body origin SPAWN_LIFT above it.
func _respawn_placement(server_spawn: bool = false) -> Transform3D:
	var spawn_forward: Vector3 = -_spawn_transform.basis.z
	spawn_forward.y = 0.0
	var yaw: float = 0.0
	if spawn_forward.length_squared() > 0.000001:
		yaw = atan2(-spawn_forward.x, -spawn_forward.z)
	var lift: float = RESPAWN_LIFT - center_of_mass.y if server_spawn else SPAWN_LIFT
	return Transform3D(Basis(Vector3.UP, yaw), _spawn_transform.origin + Vector3.UP * lift)


## Everything a respawn does EXCEPT put the tank anywhere: alive again, the weapon's holds released,
## full health, a ready weapon, the engine sound back on, and the respawn counted. It is what a
## [RemoteTank] runs when its clock runs out — that tank's position comes from the pose stream, and
## teleporting it to a marker this client guessed would put it where nobody is.
func _reset_life() -> void:
	_clear_life_state()
	_restore_life()


## The first half of a respawn, before the placement. Nothing a weapon was holding on this tank
## survives its life: the freeze slow, the shaft's chassis lock and the vulcan's turret slow all go.
## Cleared BEFORE the placement, because teleport_to() snaps the two caps to their targets and those
## targets must already be the hull's own numbers when it does — a tank that respawned still slowed
## would then ramp back up from a cap it should never have been snapped to.
func _clear_life_state() -> void:
	_is_dead = false
	_fall_reported = false
	_death_age = 0.0
	_death_effect_played = false
	_respawn_left = 0.0
	_death_kick_pending = false
	_fire_held = false
	_trigger_was_held = false
	clear_movement_multiplier()
	_thermal_turret_multiplier = 1.0
	# supplies port (G13): no nitro survives into a new life (the server cleared it with the death).
	clear_speed_boost(true)
	set_chassis_locked(false)
	set_turret_rate_multiplier(1.0)
	# RSC's spawn zeroes the temperature and resets the transform (Tank.as:692-700).
	clear_temperature()


## The second half of a respawn, after the placement.
func _restore_life() -> void:
	# A tank that comes back comes back whole and with its weapon ready; a running supply effect
	# survives, exactly as in the original, where a spawn only snaps the caps to their target.
	heal_to_full()
	_reload_left = 0.0
	if _weapon != null:
		_weapon.reset()
	# `TankModel.spawn` calls `sounds.setIdleMode()` (`:774`) and the effect is re-added to the manager
	# on TankEvent.SPAWNED, which is what starts the idle loop again.
	if _tank_audio != null and is_instance_valid(_tank_audio):
		_tank_audio.set_enabled(true)
	# Counted here and not in teleport_to(): get_respawn_count() means "placed on its spawn", and a
	# harness that only repositions the tank (teleport_to() on a slope) must not read a respawn.
	_respawn_count += 1
	# Every spawn is a phantom first (`setTransparentState`, TankModel.as:1453-1490) for ACTIVATION_DELAY_SECONDS;
	# online the server's battle.respawned re-arms the clock with its own number and its battle.activated ends it.
	set_spawn_protection(ACTIVATION_DELAY_SECONDS)


# --- Geometry ---------------------------------------------------------------------------------


## Hull box, wheel lines, model offset and camera arm for the hull size TankModel.build() reported.
## The body's origin is the hull's bottom as the physics sees it: the wheel lines sit
## WHEEL_LINE_HEIGHT above it, TRACK_INSET inside the hull's sides, with the five wheels of a track
## spread over WHEEL_SPAN_FACTOR of the hull length, and at rest that leaves the origin
## TRACK_CLEARANCE over the ground. The hull model is therefore hung TRACK_CLEARANCE lower, so its
## tracks meet the floor instead of floating, and shifted so the drawn hull is centred on the box; the
## collision box runs from the origin to the top of the model — everything but the tracks, which the
## ten rays already are.
##
## [method _apply_chamfer_shapes] then adds the source's two inclined nose/tail plates to the same
## body, so the static shape set is rebuilt as one whenever the hull changes.
func _apply_hull_geometry() -> void:
	var box_height: float = maxf(_hull_height - TRACK_CLEARANCE, 0.2)
	_apply_central_shapes(box_height)
	# RSC draws the skin shifted by minus the hull mesh's bounds centre in X and Y (`Tank.puboh`, `Tank.as:538-545`;
	# `Budukaby.update`, `Budukaby.as:27-35`): the box, the wheels, the centre of mass and the inertia stay on the body
	# origin — RSC's are centred on that same point — and the drawn hull moves onto them (CH-32).
	_visual.position = Vector3(-_hull_centre.x, -TRACK_CLEARANCE, -_hull_centre.z)
	_apply_chamfer_shapes(box_height)
	# The weapons' tank box: RSC's `paqu`, W × (meshZ − 15) × L, the full length, standing on the box bottom — the body
	# origin (`Cuqubyci.byhory`, `Cuqubyci.as:90-98`; its height `Tank.as:502-507`).
	var hit_height: float = TankContact.box_height(get_hull_size())
	(_hull_hit_shape.shape as BoxShape3D).size = Vector3(_hull_width, hit_height, _hull_length)
	_hull_hit_shape.position = Vector3(0.0, hit_height * 0.5, 0.0)
	# Last, and only once the shape set is final: adding or removing a shape marks a RigidBody3D's
	# mass properties dirty, so the explicit inertia and centre of mass are re-asserted after the
	# plates exist rather than before them.
	_apply_mass_properties()
	# The soaring probe is built from the same box (SoaringChecker.as:38-40 clones the hull box's half
	# extents): grown SOARING_PROBE_DEPTH in half-height and hung the same distance lower, so its top
	# is the hull box's top and its bottom is 0.25 m below the hull box's bottom.
	_soaring_box.size = Vector3(_hull_width, box_height + 2.0 * SOARING_PROBE_DEPTH, _hull_length)
	_soaring_centre = Vector3(0.0, box_height * 0.5 - SOARING_PROBE_DEPTH, 0.0)

	# `±0.5·(meshWidth − 40)` with no minimum (`Havyra.as:75-77`; O-C7).
	var half_track: float = (_hull_width - TRACK_INSET) * 0.5
	var span: float = _hull_length * WHEEL_SPAN_FACTOR
	for side: int in 2:
		var x: float = -half_track if side == 0 else half_track
		for wheel: int in WHEELS_PER_TRACK:
			var ratio: float = float(wheel) / float(WHEELS_PER_TRACK - 1) - 0.5
			_wheel_offsets[side * WHEELS_PER_TRACK + wheel] = Vector3(x, WHEEL_LINE_HEIGHT, ratio * span)
	# This is the `createTracks` of TrackedChassis.as:83-89: the wheel line just moved, so the ten rays
	# are new rays and their damper history starts at zero (SuspensionRay.as:35). It is the only path
	# besides construction that may clear it — see [method _reset_wheel_state].
	_reset_wheel_state(false)


## The source's two CENTRAL boxes (PHYSICS_SPEC §3 "Hull collision geometry", table rows 3 and 4,
## CollisionBoxesBuilder.as:73-86), which replace the single full-size box this body used to carry.
## Both are the hull's full width and [constant CHAMFER_LENGTH_RATIO] of its length, and
## [constant CENTRAL_BOX_HEIGHT_RATIO] of [param collision_height] tall: the lower one is %Shape, from
## the belly up, and the upper one hangs from the top. Because they stop at 0.82 · half-length the
## nose and tail are the inclined plates of [method _apply_chamfer_shapes] and nothing else at belly
## height, which is what lets a hull ride up onto a low ledge instead of meeting it with a square face.
##
## Source `(x, y, z)` half extents `(param1.x, 0.82 · L, 3H/8)` are a [BoxShape3D] `size` of
## `(hull width, 3H/4, 0.82 · length)` here (PHYSICS_SPEC §3 "Axes"). The friction differs between the
## two in the source (0.2 and 1.0, `Cuqubyci.as:16,14`); Godot has no per-shape material: [method _apply_map_friction]
## gives the body the upper box's 1.0 while only that box touches the map (A-P4), the body-wide 0.2 otherwise.
func _apply_central_shapes(collision_height: float) -> void:
	if _central_upper != null:
		remove_child(_central_upper)
		_central_upper.queue_free()
		_central_upper = null
	var box_size: Vector3 = Vector3(_hull_width, collision_height * CENTRAL_BOX_HEIGHT_RATIO,
			_hull_length * CHAMFER_LENGTH_RATIO)
	var lower: BoxShape3D = BoxShape3D.new()
	lower.size = box_size
	_shape.shape = lower
	_shape.position = Vector3(0.0, box_size.y * 0.5, 0.0)
	var upper: BoxShape3D = BoxShape3D.new()
	upper.size = box_size
	_central_upper = CollisionShape3D.new()
	_central_upper.name = "ShapeUpper"
	_central_upper.shape = upper
	_central_upper.position = Vector3(0.0, collision_height - box_size.y * 0.5, 0.0)
	add_child(_central_upper)


## The source's two INCLINED front/rear chamfer plates (PHYSICS_SPEC §3 "Hull collision geometry"),
## transcribed variable for variable from CollisionBoxesBuilder.as:22-72. They are two more boxes on
## this same body: `TankBody.staticShapes` is one body's shape list, filled through
## `body.addCollisionShape` at CollisionBoxesBuilder.as:66 and :71, and
## TanksCollisionDetector.as:158-162 tests exactly that list against the map's kd-tree.
##
## [b]Units and axes[/b] (PHYSICS_SPEC §1 and §3 "Axes"). The source is centimetre-like, Z-up, +Y
## forward; this project is metres, Y-up, −Z forward. A source half extent `(x, y, z)` is therefore a
## [BoxShape3D] `size` of `(2x, 2z, 2y)`, and a source offset `(0, Y, Z)` is an origin of
## `(0, Z, −Y)`. The source's body origin is the hull's mid height (`param1.z`) while this body's
## origin is the hull's bottom, which is exactly what turns :64's `… − (param1.z − Hc/2)` into a plain
## height above the belly. `setRotationMatrix(−θ, 0, 0)` (:62) is a right-handed rotation about the
## source's +X (`alternativa/math/Matrix4.as:374-394`), and +X is this project's +X too, so the front
## plate is `Basis(Vector3.RIGHT, −θ)` and the rear plate is its mirror.
##
## [param collision_height] is `param2` of Tank.as:752-756 already in metres — the hull height less
## [constant TRACK_CLEARANCE], i.e. the very height the central box was just given. Its caller clamps
## it to at least 0.2 m, so `hh` below is at least 0.05 m and nothing here divides by zero.
##
## [b]Both branches are ported, literally.[/b] All seven shipped hulls take the `sqrt` of :31-34 and,
## with it, the `t == u` case of :43-47: the `else` at :37 needs `0.18 · half-length ≥ hh`, i.e. a
## hull no taller than `0.18 · length + 0.25` m, and viking comes closest at 1.250 m against 1.224 m
## and still clears it. The two branches are not interchangeable, which is why neither is folded away:
## the closed forms that hold after the `sqrt` rest on `(1 − k)²L² = hh²(1 − s²)`, which is false
## at :37, and past :37 the `p`/`q` choice can also land on :50-51 (it does whenever `0.18 · L / hh`
## is between 1 and 2; above 2 the `1 + s` in `t` turns negative and :45-46 comes back). A hull that
## reached any of that under the reduced forms would be given a silently wrong plate rather than none.
func _apply_chamfer_shapes(collision_height: float) -> void:
	# remove_child() before queue_free(), the pattern TankModel._clear_children() uses on the meshes:
	# queue_free() alone would leave the previous hull's plates on the body for the rest of the frame,
	# so a hull swap would collide against both sets.
	if _chamfer_front != null:
		remove_child(_chamfer_front)
		_chamfer_front.queue_free()
		_chamfer_front = null
	if _chamfer_rear != null:
		remove_child(_chamfer_rear)
		_chamfer_rear.queue_free()
		_chamfer_rear = null

	# CollisionBoxesBuilder.as:26-58 in order, one statement per source statement, under the names the
	# transcription in PHYSICS_SPEC §3 uses:
	#   :26 Hc = param2 − 10   :27 L = param1.y   :28 hh = Hc/2   :29 k = 0.82   :30 the radicand
	#   :31-38 s   :39 a   :40 b   :41 t   :42 u   :43-52 p and q   :53-55 hY   :56-58 hZ
	var inner_height: float = collision_height - CHAMFER_HEIGHT_INSET
	var half_length: float = _hull_length * 0.5
	var hh: float = inner_height * 0.5
	var k: float = CHAMFER_LENGTH_RATIO
	var radicand: float = 1.0 - (1.0 - k) * (1.0 - k) * half_length * half_length / (hh * hh)
	var s: float = sqrt(radicand) if radicand > 0.0 else 1.0 - (1.0 - k) * half_length / hh
	var a: float = (k - 1.0) * half_length / ((1.0 + s) * hh)
	var b: float = s * hh - a * half_length
	var t: float = (1.0 - k) * half_length / ((1.0 + s) * hh)
	var u: float = (1.0 - s) * hh / ((1.0 - k) * half_length)
	var p: float = 0.0
	var q: float = 0.0
	if absf(t - u) < CHAMFER_EPSILON or t < u:
		p = k * half_length
		q = a * p + b
	else:
		p = (1.0 - s) * hh / a + half_length
		q = hh
	var side_up: float = q - s * hh
	var side_forward: float = half_length - p
	var half_y: float = sqrt(side_up * side_up + side_forward * side_forward) * 0.5
	side_up = (1.0 + s) * hh
	side_forward = (1.0 - k) * half_length
	var half_z: float = sqrt(side_up * side_up + side_forward * side_forward) * 0.5
	var lean: float = atan(t)
	# :63 and :64. On the sqrt branch these reduce exactly to `k · half_length` and `hh`; they are left
	# unreduced because that reduction is the identity the else branch does not satisfy.
	var centre_forward: float = k * half_length + half_z * sin(lean) - half_y * cos(lean)
	var centre_up: float = half_z * cos(lean) + half_y * sin(lean)
	# :59 — a CollisionBox is constructed from HALF extents (CollisionBox.as:14-18).
	var box_size: Vector3 = Vector3(_hull_width, 2.0 * half_z, 2.0 * half_y)
	_chamfer_front = _add_chamfer_shape("ChamferFront", box_size,
		Vector3(0.0, centre_up, -centre_forward), -lean)
	_chamfer_rear = _add_chamfer_shape("ChamferRear", box_size,
		Vector3(0.0, centre_up, centre_forward), lean)


## The weapon-hit volume, once, from [method _ready]: a [StaticBody3D] named [constant HIT_VOLUME_NODE_NAME] that
## collides with nothing (mask 0) and is found only by weapon rays and shells cast on [constant TANK_HIT_LAYER]; its layer
## is [method _apply_life_presentation]'s. Shape 0, `HullHitBox`, is RSC's tank box ([method _apply_hull_geometry] sizes
## it); the turret's boxes follow ([method _rebuild_turret_hit_boxes]).
func _build_hit_volume() -> void:
	_hit_volume = StaticBody3D.new()
	_hit_volume.name = HIT_VOLUME_NODE_NAME
	_hit_volume.collision_layer = 0
	_hit_volume.collision_mask = 0
	_hull_hit_shape = CollisionShape3D.new()
	_hull_hit_shape.name = "HullHitBox"
	_hull_hit_shape.shape = BoxShape3D.new()
	_hit_volume.add_child(_hull_hit_shape)
	add_child(_hit_volume)


## The turret's weapon-hit boxes for the turret [method setup] just built: one `TurretHitBox<i>` per box of the OWNED
## turret (TankModel.build `turret_hit_boxes` / `turret_hit_box_sizes`, RSC's `Jybupow`s, `Tank.fobydyniv`,
## `Tank.as:476-488`), the previous turret's removed first, then put where the turret points.
func _rebuild_turret_hit_boxes() -> void:
	for shape: CollisionShape3D in _turret_hit_shapes:
		_hit_volume.remove_child(shape)
		shape.queue_free()
	_turret_hit_shapes.clear()
	_turret_hit_local.clear()
	var transforms: Array = _model_info.get("turret_hit_boxes", [])
	var sizes: PackedVector3Array = _model_info.get("turret_hit_box_sizes", PackedVector3Array())
	for index: int in mini(transforms.size(), sizes.size()):
		var box: BoxShape3D = BoxShape3D.new()
		box.size = sizes[index]
		var shape: CollisionShape3D = CollisionShape3D.new()
		shape.name = "TurretHitBox%d" % index
		shape.shape = box
		_hit_volume.add_child(shape)
		_turret_hit_shapes.append(shape)
		_turret_hit_local.append(transforms[index])
	# `Tank.syhys` turns the boxes about `mount − paqu.translation + bilofydur` (`Tank.as:829-848`): the mount in the
	# centred hull frame ([method _apply_hull_geometry] has just placed the hull), (H − h)/2 = 7.5 cm above it because
	# `paqu.m23 = h/2 − halfZ` (`Cuqubyci.as:93-96`).
	var mount: Vector3 = _model_info.get("mount", TankModel.FALLBACK_HULL_MOUNT)
	var lift: float = (_hull_height - TankContact.box_height(get_hull_size())) * 0.5
	_turret_hit_pivot = _visual.position + mount + Vector3(0.0, lift, 0.0)
	_turret_hit_yaw = NAN
	_sync_turret_hit_boxes()


## The turret boxes follow the turret about [member _turret_hit_pivot] whenever it turns (`Tank.rotateTurret` →
## `syhys`, `Tank.as:822-848`); a yaw they already stand at writes nothing (every tank calls this every physics step).
func _sync_turret_hit_boxes() -> void:
	if _turret_hit_shapes.is_empty() or _turret_yaw == _turret_hit_yaw:
		return
	_turret_hit_yaw = _turret_yaw
	var pivot: Transform3D = Transform3D(Basis(Vector3.UP, _turret_yaw), _turret_hit_pivot)
	for index: int in _turret_hit_shapes.size():
		_turret_hit_shapes[index].transform = pivot * _turret_hit_local[index]


## One chamfer plate: its own [BoxShape3D], because the source builds a second [code]CollisionBox[/code]
## for the rear plate rather than sharing the front one's (CollisionBoxesBuilder.as:68), and a
## [param lean] about this body's local X.
func _add_chamfer_shape(node_name: String, box_size: Vector3, centre: Vector3,
		lean: float) -> CollisionShape3D:
	var box: BoxShape3D = BoxShape3D.new()
	box.size = box_size
	var node: CollisionShape3D = CollisionShape3D.new()
	node.name = node_name
	node.shape = box
	node.transform = Transform3D(Basis(Vector3.RIGHT, lean), centre)
	add_child(node)
	return node


## Tank.as creates inertia from the full mesh bounds, independently of its
## collision box shortened by15cm. Its centre is7.5cm above that box's centre.
##
## Both values stay explicit now that the body carries three shapes, and that is the whole point of
## setting them: a [RigidBody3D] re-infers its inertia from the shape set only while [member inertia]
## is `Vector3.ZERO`, and re-infers its centre of mass only under
## `CENTER_OF_MASS_MODE_AUTO` — the two lines below leave neither door open, so the chamfer plates
## cannot perturb either. [method _apply_hull_geometry] calls this last, after the plates are on the
## body, so the explicit values are also the *last* thing written after a shape change dirties them.
## This mirrors Tank.as:749, where the inertia comes from the full mesh bounds and the four collision
## boxes are built afterwards (Tank.as:752-756) without touching it.
func _apply_mass_properties() -> void:
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0.0, _hull_height * 0.5, 0.0)
	var width_squared: float = _hull_width * _hull_width
	var height_squared: float = _hull_height * _hull_height
	var length_squared: float = _hull_length * _hull_length
	inertia = mass / 12.0 * Vector3(height_squared + length_squared,
		width_squared + length_squared, width_squared + height_squared)


func _resize_wheel_state() -> void:
	_wheel_offsets.resize(WHEEL_COUNT)
	_wheel_points.resize(WHEEL_COUNT)
	_wheel_grounded.resize(WHEEL_COUNT)
	_wheel_compression.resize(WHEEL_COUNT)
	_wheel_normal_up.resize(WHEEL_COUNT)
	_wheel_hit_points.resize(WHEEL_COUNT)
	_wheel_on_tank.resize(WHEEL_COUNT)
	_wheel_surface_velocity.resize(WHEEL_COUNT)
	_build_wheel_queries()
	# Construction: this is where `prevCompression = 0` (SuspensionRay.as:35, the field initialiser)
	# belongs, and the only other place is a hull change.
	_reset_wheel_state(false)


## The one shape query [method _is_soaring] reuses. `cagijep` is the static geometry only (`Kysusufyk.as:48-49`), so
## the probe takes the wheel rays' own mask and excludes the tank, exactly as they do. Called from [method _ready], where
## get_rid() is already valid — building it per step would be the allocation [method _build_wheel_queries] exists to
## avoid.
func _build_soaring_query() -> void:
	_soaring_query.shape = _soaring_box
	_soaring_query.collision_mask = RAY_COLLISION_MASK
	_soaring_query.exclude = [get_rid()]


## The ten ray queries [method _update_wheels] reuses. They are plain mutable objects whose mask and
## exclusion (this body, so a wheel ray never sees the tank itself) never change after this, and
## [method _update_wheels] is the tank's only per-frame code path — building them per step would
## allocate 660 identical objects a second. Called from [method _ready] through
## [method _resize_wheel_state], where get_rid() is already valid.
func _build_wheel_queries() -> void:
	var exclude: Array[RID] = [get_rid()]
	_wheel_queries.resize(WHEEL_COUNT)
	for index: int in WHEEL_COUNT:
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()
		query.collision_mask = RAY_COLLISION_MASK
		query.exclude = exclude
		_wheel_queries[index] = query


## Clears the per-step wheel results, and with them the two static-contact flags of the hull-up
## limiter. [member _static_contact] is *derived* from [member _static_wheel_count] (see
## [method _read_contacts]), so leaving it set while the count it reads is zeroed would state that a
## tank which has just been put down somewhere else is still touching what it was touching before —
## and [member _static_contact_prev], the previous step's copy, would then gate the limiter on a step
## that has no previous step. A freshly placed tank has neither flag, exactly as it has no wheels down.
##
## [param keep_compression] keeps the damper history, and that is
## the default because ProTLVK keeps it: `SuspensionRay.prevCompression` (SuspensionRay.as:35) is
## written only by `raycast()` (SuspensionRay.as:73-76) and is reset by nothing — not
## `TrackedChassis.reset()` (TrackedChassis.as:482-486), which touches only the two cap smoothers, and
## not `Tank.spawn()` (Tank.as:1340-1362), which clears the accumulators, the chassis and the turret
## controller and never the tracks. Only building new rays starts one at zero, so the two callers that
## correspond to that — construction, and the hull change in [method _apply_hull_geometry] — pass
## false. The third and last caller that may is [method teleport_to]'s `keep_suspension`, which no
## gameplay path passes and `tools/battle_check.gd` `_place()` does: a check needs a stated starting
## state more than it needs this particular piece of parity, and it says so where it asks.
##
## It matters on the first frame back: a hunter M0 respawning at SPAWN_LIFT compresses 0.20 m, and
## with a zeroed history the damper reads that as 0.20 m of travel in one frame — +1.49 m/s of upward
## velocity, where the retained 0.25 m of a tank that died standing still gives a negative spring
## force, clamped to zero, and −0.17 m/s. That 1.66 m/s difference is a visible hop, and ProTLVK has it
## only on a cold first spawn.
func _reset_wheel_state(keep_compression: bool = true) -> void:
	for index: int in WHEEL_COUNT:
		_wheel_grounded[index] = 0
		_wheel_normal_up[index] = 1.0
		_wheel_on_tank[index] = 0
		_wheel_surface_velocity[index] = Vector3.ZERO
		if not keep_compression:
			_wheel_compression[index] = 0.0
	_grounded_left = 0
	_grounded_right = 0
	_contact_count = 0
	_static_wheel_count = 0
	_tank_wheel_count = 0
	_carrier_tank = null
	_surface_velocity = Vector3.ZERO
	_surface_angular_velocity = Vector3.ZERO
	_track_surface_left = Vector3.ZERO
	_track_surface_right = Vector3.ZERO
	_static_contact = false
	_static_contact_prev = false
	_ride_height = -1.0
	_wall_contact = false
	_wall_normal = Vector3.ZERO
	_upper_box_only = false
	# A tank that has just been put down somewhere else touches no tank it was touching (the limiter gate, like the two
	# static flags above).
	_other_body_contact = false


# --- Helpers ----------------------------------------------------------------------------------


## Moves [param value] towards [param target] at [param rise] per second while it has to grow and
## [param fall] per second while it has to shrink.
static func _ramp(value: float, target: float, rise: float, fall: float, dt: float) -> float:
	var rate: float = rise if target > value else fall
	return move_toward(value, target, rate * dt)


static func _sign_of(value: float) -> float:
	if value > 0.0:
		return 1.0
	if value < 0.0:
		return -1.0
	return 0.0


static func _sign_with_epsilon(value: float, epsilon: float) -> float:
	if value > epsilon:
		return 1.0
	if value < -epsilon:
		return -1.0
	return 0.0


## Numeric stat (JSON float / int) or [param fallback].
static func _read_stat(stats: Dictionary, key: String, fallback: float) -> float:
	var value: Variant = stats.get(key, null)
	if typeof(value) == TYPE_FLOAT or typeof(value) == TYPE_INT:
		return float(value)
	return fallback


## The server's temperature for this tank (`battle.temperature`, the combat state), PRESENTATION ONLY (docs/RSC_PORT_SPEC.md
## §3.5 ST6). RSC's `change_temperature_tank` (`BC:789-792`) only stores the value (`Tank.setTemperature`,
## `AS/alternativa/tanks/battle/objects/tank/Tank.as:780-783`), which the skin's colour transform reads every frame
## (`Tank.as:552`) and isida's team priority reads; it slows nothing — the freeze slow is its own message
## ([method apply_freeze_slow]). The values RSC sends are +0.7 per firebird tick and 0 when that firebird stops
## (`K/battles/weapons/FlamethrowerWeaponHandler.kt:32,48-49,62,81`), −0.8 on a victim's first freeze hit and −0.6 /
## −0.3 / 0 as it thaws (`FreezeWeaponHandler.kt:77,122-126`). Here, as in RSC, both are the skin's colour transform
## ([method _advance_temperature_tint], tank_instance.gdshaderinc); the vulcan's own burn is [method set_burning].
## A dead tank is neither hot nor cold (RSC's spawn zeroes it, `Tank.as:696`).
func apply_temperature(temperature: float) -> void:
	_temperature_heat = clampf(temperature, 0.0, 1.0) if not _is_dead else 0.0
	_temperature_cold = clampf(-temperature, 0.0, 1.0) if not _is_dead else 0.0
