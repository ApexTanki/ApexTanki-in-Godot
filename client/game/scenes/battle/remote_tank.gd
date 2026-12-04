class_name RemoteTank
extends PlayerTank
## Another player's tank in this battle (docs/PROTOCOL.md; 00_PORT_SPEC §5.4, gap G-11; docs/BATTLE_SPEC.md
## §4.7): the thing a weapon aims at, hits and kills, and — since `battle.tank.state` — a tank that
## drives where its owner drives it. One per other member of the battle roster, built and freed by
## [BattleScreen].
##
## It is a [PlayerTank] subclass and that is the whole design. Everything the weapons already do to a
## tank — a weapon's cast resolving its collider with [method PlayerTank.tank_of] (the nine RSC turrets
## meet the tank's `HitVolume` on layer 4, hammer, vulcan and the striker its chassis on layer 2),
## [BeamWeapon]'s pierce line reading the `team` meta, [HealWeapon] choosing between a heal and a hit,
## the 61-ray cone of the stream families, [method Weapon.apply_impulse_coeff] shoving a victim — is
## written against `PlayerTank` and gets a remote tank for free. Building a separate body instead would
## mean either a second type in eleven weapons' signatures or a duck-typed `Node3D`, and the auto-aim
## would silently score every remote tank 0 because its tank lookup would fail. The scene is
## `player_tank.tscn` itself, so the hull box, the collision layer (2) that
## [constant Weapon.HIT_COLLISION_MASK] looks for, the weapon-hit volume (layer 4) that
## [constant Weapon.RSC_HIT_COLLISION_MASK] looks for, the `%TurretRoot` a weapon hangs off and the
## `muzzle*` markers [method PlayerTank.get_muzzle_local] hands it are the same nodes, the same
## numbers and the same [method TankModel.build] call as the local tank's. There is no
## `remote_tank.tscn`: the script is swapped onto the instantiated root before it enters the tree
## ([method create]), which is the only way to reuse a scene under a subclass without duplicating it.
##
## [b]How it moves.[/b] Its owner is authoritative and sends the tank's full state about 20 times a
## second (`battle.tank.state`, [TankStateSender]); [BattleScreen] hands each one to
## [method push_snapshot]. [TankSnapshotBuffer] holds them and, for a render clock 100 ms behind the
## newest, blends the two around it. Every physics step [method _integrate_forces] asks the buffer
## for the pose one step BEFORE the one that should be on screen and writes it, with the sampled
## linear and angular velocity, into the body state; the engine then advances the position by that
## velocity (a `custom_integrator` body is integrated after its callback — measured in-engine by
## tools/remote_tank_check.gd on GodotPhysics3D, Godot 4.7.2, where the body enters the next callback at
## the written pose plus velocity × step), and the step lands on the pose. The step's time is a
## [PhysicsStepClock] — exactly one physics step per step, never ahead of the wall clock — so the two
## ticks a slow frame runs back to back sample two instants 16.7 ms apart and not the same one. Because
## the velocities are real, [method PlayerTank.get_forward_speed] and [method PlayerTank.get_yaw_rate]
## keep meaning what they mean on the local tank, and the track scroll
## ([method PlayerTank._advance_tracks]) reads them unchanged; the engine sound reads the real control
## bits the state carries (`throttle`, `steer`), which is where the original gets a remote tank's from
## (client-main `TankModel.as:651-664`, `move` → `setTankState(…, control, …)`).
##
## [b]A deliberate deviation from the original, not a port.[/b] The original simulates a remote tank
## with the same physics model as the local one, driven by the last received control bits, and
## corrects it by a 0.5 blend of position, velocity and orientation on every packet
## (client-to-original `TankModel.as:577-591`, `adjustIncomingMovementCommand`, run from `move` at
## `:543-562`; client-main `TankModel.as:651-681`). Arena's remote body carries no wheel model —
## [method _integrate_forces] is replaced whole — so it cannot diverge and needs no correction, and a lost
## packet degrades to a bounded extrapolation and not to a simulation that has drifted. The rules,
## and which of their numbers are the original's and which are assumptions, are in
## [TankSnapshotBuffer]'s header.
##
## What the body is, in physics terms: `collision_layer` 2 once it has a pose (so a weapon ray hits
## it and casts the collider as a [PlayerTank]) and 0 before, `collision_mask` 0 and
## `contact_monitor` off, so the ENGINE never makes a contact between it and anything — the local tank ignores
## layer 2 (mask 1) and its wheel rays use mask 1 too; the local tank's own passes find this tank's box analytically
## instead (below). It is [b]hidden until its first snapshot[/b]: nobody has said
## where it is, and a ghost on a marker somebody guessed is exactly the bug this class replaced.
##
## [b]A tank can stand on this one[/b] (docs/RSC_PORT_SPEC.md §6): the local tank's wheel rays test this tank's box
## ([method get_support_body], the DRAWN pose with its own sampled velocity — ASSUMPTION A-13) as RSC's suspension rays
## test every tank body, and ride it in the surface frame its velocity gives ([method PlayerTank._update_wheels]).
## Nothing of the rider's weight reaches this tank, as in RSC, whose carrier never feels a rider's springs.
##
## [b]And this one is drawn ON the tank it rides[/b] (docs/RSC_PORT_SPEC.md §6.2 R6, owner decision O-C4): a state whose
## owner stands on another tank names that tank and gives its pose in that tank's frame beside its world pose, and
## this tank is then written at the carrier's drawn pose × that pose instead of at the world pose, which trails the
## carrier by the carrier's travel over the two streams' delays ([method _ride_step]). The world pose is the fallback:
## no carrier named, one this client does not know, one that is dead. Not RSC — a deviation the pose-stream design
## needs to show what RSC's simulated remote tanks show by themselves.
##
## [b]Tank-versus-tank contact[/b] (docs/PHYSICS_SPEC.md "Tank-versus-tank contact") is the local tank's own pass
## ([method PlayerTank._detect_tank_contacts]), which tests its box against this tank's two boxes
## ([method get_contact_bodies]): the DRAWN pose, and the PRESENT one — the newest state carried forward by its own
## velocities, about one path latency behind the owner, which is where the reference's locally simulated remote body
## is ([method TankSnapshotBuffer.sample_present]). What that pass does to this tank lands in a contact SHADOW
## ([method receive_contact_reaction]): an offset and a velocity on top of the stream, drawn and collided with, which
## every accepted packet pulls halfway back toward what the owner says — the reference's 0.5 blend of position and
## velocity (client-to-original TankModel.as:585-589) applied to the difference between the shadowed body and the
## stream ([method _blend_contact_shadow]). Only the horizontal part is shadowed, though the contact itself is fully 3D
## and tanks do stack ([TankContact]): the vertical part of a push — a tank landing on or lying on this one — is
## dropped, because the vertical is the owner's suspension and the owner's own pass resolves the same pair on its own
## tank (ASSUMPTION A-14, docs/RSC_PORT_SPEC.md §6.2 R4). The owner resolves the same contact on its own tank, so the stream itself carries the push a moment later
## and the shadow melts into it. A tank that was moving when its stream fell silent, on a path that meets the local
## tank's, is carried on in the shadow under its last throttle, as the reference keeps simulating its remote body
## ([method _update_contact_continuation]); a tank whose owner stops answering otherwise ([method is_contact_movable])
## cannot be pushed at all — nothing would ever pull it back.
##
## The knockback of a hit ([method PlayerTank.apply_weapon_hit], from the local weapon and from
## `battle.damaged`) is dropped on every step: the victim's own client simulates the real shove and
## its next states carry the result to everybody.
##
## [b]Its life, online[/b] (docs/BATTLE_LIFECYCLE.md "Respawn"): the server's messages alone — `battle.killed` plays
## the explosion and the wreck, `battle.respawned` puts the tank down at the server's spawn point as a phantom
## ([method apply_server_respawn]), `battle.activated` makes it normal ([method PlayerTank.activate]) and a
## `battle.combat.states` "dead" it did not see die (a late join, a round restart) takes it off the field with no
## explosion ([method remove_from_field]). RSC's death kick (`Nyf.qav`, +5 m/s up, `AS/obfuscation/fafiqu/Nyf.as:70-73`)
## is not simulated here: the owner's stream carries it. The wreck stays solid on this screen until its corpse is
## removed ([method is_solid_tank]; owner decision r5).
##
## [b]Offline (the tools)[/b] the older rules still hold: a death's own countdown resets the life
## ([method _respawn] does not move the tank), the PLACE a tank comes back at is the incarnation change of its next
## state, which snaps it there (see [TankSnapshotBuffer]), and that change also ends a death this client is still
## counting down. The kill-height respawn of a local tank never runs on a remote one: its `_physics_process` is not
## the base's.
##
## [b]How it shoots.[/b] The weapon [method PlayerTank.setup] builds on every tank hangs off this
## one's `%TurretRoot` too, and [method _build_weapon] marks it not local ([member Weapon.is_local]):
## it can show a shot, and it can do nothing to a body. [BattleScreen] routes `battle.shot.fired`,
## `battle.shot.stopped`, `battle.aim.changed` and `battle.charge.started` here ([method schedule_replay_shot],
## [method schedule_replay_stop], [method schedule_replay_aim], [method schedule_replay_charge]); each waits
## [constant TankSnapshotBuffer.RENDER_DELAY_MS] — the same delay the pose is drawn behind its owner
## by, so the flash and the turret it comes out of agree — and then plays through
## [method replay_shot], [method replay_stop], [method replay_aim] or [method replay_charge]. Whether the tank can show it (it
## is alive and has a pose) is asked when the event comes DUE, not when it arrives: a press made on the
## owner's first frame alive can reach this client before its own countdown of that death has run out.
## A held press whose release never arrives still ends: on a death, a respawn, the tank being freed, the
## weapon's own gauge, or the owner's stream falling silent ([method _release_if_owner_silent]). A railgun's
## charge rides the same FIFO ahead of its shot, so the two keep the owner's charge apart (RSC `chargingTimeMsec` 1160 … 1060 ms, `SD:371,417,284,310`). Which turret does what,
## and what is not shown, is docs/WEAPONS_SPEC.md §2.13.
##
## What else is NOT here, so a reader does not go looking: critical hits and any SFX bus work. (The explosion and the
## wreck are the base's, [method PlayerTank.apply_death]; mines are [MineField]'s; supply effects are never applied to a
## remote tank — its nitro reaches this client through the owner's pose stream, docs/SUPPLIES_SPEC.md §2.8 — and its
## effect icons are the user title's, [method get_title_anchor].)

## The scene every tank in this project is: the local one and this one, with only the script
## differing. Guarded at [method create] the way docs/CONVENTIONS.md rule 11 asks.
const TANK_SCENE_PATH: String = "res://scenes/battle/player_tank.tscn"
## This script, loaded by path rather than `preload`-ed: a script cannot preload itself without a
## cyclic dependency, and the load is once per remote tank.
const SCRIPT_PATH: String = "res://scenes/battle/remote_tank.gd"
## The meta key the weapons read a tank's side from — [method WeaponTargetSystem._priority],
## [BeamWeapon]'s `_team_of` and [method HealWeapon.team_of] all use this exact name. There is no
## team model in the client yet (00_PORT_SPEC G-11), so the meta IS the model.
const TEAM_META: StringName = &"team"
## What a remote tank is built from ONLY when the roster row carries no loadout — a server that
## predates `PlayerRef.loadout`, or a garage the server could not read (docs/PROTOCOL.md: a null
## loadout is legal). Every other tank is built from the hull, turret, modifications and paint the
## server published for that player.
const DEFAULT_HULL_ID: String = "hunter"
const DEFAULT_TURRET_ID: String = "smoky"
## How many replayed events may wait for their render delay at once. A legitimate owner produces a
## handful in 100 ms (a held weapon's press and release, a shot or two); past this a new press or shot
## is refused, so a peer that floods the stream cannot grow the queue without bound. A RELEASE is never
## refused for the bound — it makes room instead ([method _evict_for_release]). ASSUMPTION.
const REPLAY_QUEUE_LIMIT: int = 32
## How long the owner's pose stream may stay silent before a replayed press that is still held (a stream,
## a vulcan, an isida beam, a shaft's aim) is let go, milliseconds: [constant TankSnapshotBuffer.MAX_GAP_MS],
## past which this client already treats the stream as broken, plus one [constant TankStateSender.KEEPALIVE_MS],
## so a single keepalive the server's skip-if-busy relay dropped from a tank at rest never ends a burst.
## ASSUMPTION — two existing numbers combined, not a number of the source: the original ends a remote
## stream only on `stopFire`, `disable` and `destroy` (client-to-original RemoteFlamethrower.as:29-69) and
## has no such bound.
const HELD_REPLAY_SILENCE_MS: float = TankSnapshotBuffer.MAX_GAP_MS + TankStateSender.KEEPALIVE_MS
## How far over the turret mount this tank's user title is anchored ([method get_title_anchor]): `_pos.z += local ? 0 :
## 200` (client-main vehicles/tanks/Tank.as:1095, `updateSkin`), 200 cm, straight up in the world.
const TITLE_HEIGHT_OVER_TURRET_METRES: float = 2.0
## The contact shadow never moves the tank further than this from its stream, metres. ASSUMPTION: a safety bound, not a
## number of the reference (whose remote body has none) — a packet halves the shadow long before a push gets near it.
const CONTACT_SHADOW_MAX_OFFSET_M: float = 2.0
## How long a contact shadow may go without a packet from the tank's owner before the tank stops giving way
## ([method is_contact_movable]), milliseconds: a push is answered within a round trip plus a send interval, and this is
## several of those. ASSUMPTION.
const CONTACT_ANSWER_MS: float = 750.0
## A newest state faster than this is a tank that must still be sending, m/s: the sender's position epsilon
## ([constant TankStateSender.EPSILON_POSITION_M], 1 cm) crossed within one 20 Hz send interval. Derived from two
## ASSUMPTIONS of [TankStateSender].
const CONTACT_MOVING_SPEED: float = 0.2
## A tank driving along its throttle slower than this, m/s, is held up — by the tank it presses against — and its drive
## acts on the contact ([method contact_drive_velocity]). ASSUMPTION (measured with tools/tank_contact_check.gd: a hornet
## out-pushing a wasp head-on moves at about 0.45 m/s; a free tank at full throttle is past it within 0.1 s).
const CONTACT_STALL_SPEED: float = 1.0
## A contact within this many physics ticks still counts as the current one for the blend's guard, and a shadow fed within
## this many still takes the full blend rather than dying out ([method _blend_contact_shadow]): a few send intervals.
## ASSUMPTION.
const CONTACT_RECENT_TICKS: int = 30
## A silence is carried on ([method _update_contact_continuation]) only for a tank whose straight path through it comes
## within this much of touching the local tank on the local tank's own straight path, metres on top of the two
## footprint radii: the tanks a contact can need it for. Every other tank keeps the stream's own rule, 250 ms and then
## held (docs/BATTLE_SPEC.md §4.7). ASSUMPTION (room for the local player's steering over the window; the reference
## carries every remote body on, having no stream to hold).
const CONTINUATION_REACH_M: float = 3.0
## The most physics ticks one call of [method _advance_contact_shadow] carries the shadow forward by, when steps were
## skipped (a hitch): a stall longer than this moves the shadow no further. ASSUMPTION (a safety bound, 133 ms at 60 Hz).
const CONTACT_MAX_ADVANCE_TICKS: int = 8
## How long a change of the frame this tank is drawn in is eased over, milliseconds ([method _ride_step]; docs/RSC_PORT_SPEC.md
## §6.2 R6): mounting a carrier, leaving it, changing carriers, a carrier that dies. The world pose and the pose on the
## carrier differ by the carrier's travel over the two streams' delays — 0.6 to 1.2 m at 5 m/s — and that difference is
## walked, not jumped. ASSUMPTION: RSC has no such frame; the length is the time RSC's own visual smoother takes to
## close 95 % of a gap — 0.3 of it per frame (`gapokowyg = π / 10.4719`, `AS/alternativa/tanks/battle/objects/tank/
## Fufyzyky.as:18`, applied at `:47-66`), 0.7⁸ ≈ 0.06 after eight frames, 133 ms at 60 Hz — rounded to nine physics steps.
const CARRIER_BLEND_MS: float = 150.0
## A pose on a carrier that would draw this tank farther than this from where its own world pose puts it is not
## believed, and the world pose is drawn ([method _ride_step]), metres: [constant TankSnapshotBuffer.SNAP_DISTANCE_M],
## the distance past which the stream itself teleports (`MAX_DISTANCE = 500` cm, client-to-original
## `ChassisStateCorrectionTask.as:33`; RSC's `rynivitoq = 500`, `AS/alternativa/tanks/models/tank/Bez.as:33`, tested
## by `qiwo`, `:157-160`) — plus [constant CARRIER_DEVIATION_SECONDS] of the carrier's own speed
## ([method _carrier_reach]). The server relays the carrier unjudged (it has no geometry), so this is what keeps a
## made-up one from drawing a tank where the server's checks — which read the world pose — do not have it. ASSUMPTION.
const CARRIER_MAX_DEVIATION_M: float = TankSnapshotBuffer.SNAP_DISTANCE_M
## An honest rider is off its world pose by its carrier's TRAVEL over the streams' delays, so the bound grows with the
## carrier's speed on this screen, by this many seconds of it. On the carrier's own screen the two poses are twice a
## render delay and a one-way latency apart, plus a send interval (measured, tools/tank_contact_check.gd
## ride_remote_view --no-carrier-frame: 1.19 m at 5 m/s with no latency — 0.24 s — and 2.42 m at 120 ms + jitter —
## 0.48 s); a third screen sees half of it. With the 5 m on top this admits a wasp M3 on nitro (16.9 m/s) up to about
## 275 ms of one-way latency and anything slower beyond that; a carrier at rest is held to the 5 m alone. ASSUMPTION.
const CARRIER_DEVIATION_SECONDS: float = 0.5

## Which of its poses this tank offers a tank-versus-tank contact ([method get_contact_bodies]).
enum ContactPoses {
	DRAWN,    ## the pose it is drawn at, [constant TankSnapshotBuffer.RENDER_DELAY_MS] behind its newest state
	PRESENT,  ## the newest state carried forward to now ([method TankSnapshotBuffer.sample_present])
	BOTH,     ## both, the deeper overlap winning
}

## The poses every remote tank offers the contact pass. BOTH, measured against the other two by tools/tank_contact_check.gd
## (docs/PHYSICS_SPEC.md "Tank-versus-tank contact"): PRESENT alone keeps the authoritative overlap smallest but lets the
## local tank drive into where the remote is still DRAWN when it follows one; DRAWN alone lets the authoritative overlap
## grow by the render delay's travel. ASSUMPTION (the reference draws where it collides and has no such choice). A static
## so a tool can compare the three; nothing in the game writes it.
static var contact_poses: int = ContactPoses.BOTH
## Whether a silent moving tank may be carried on at all ([method _update_contact_continuation]). A static so a tool can
## measure the stream's plain hold against it (tools/tank_contact_check.gd --no-continuation); nothing in the game
## writes it.
static var contact_continuation: bool = true
## Whether a tank that rides another is drawn in its carrier's frame at all ([method _ride_step]). A static so a tool can
## measure the world pose alone against it (tools/tank_contact_check.gd --no-carrier-frame); nothing in the game writes
## it.
static var carrier_frames: bool = true

## What a queued replay is.
enum ReplayKind {
	SHOT,  ## `battle.shot.fired` → [method replay_shot]
	STOP,  ## `battle.shot.stopped` → [method replay_stop]
	AIM,   ## `battle.aim.changed` → [method replay_aim]
	CHARGE,  ## `battle.charge.started` → [method replay_charge]
	LOCK,  ## `battle.lock.changed` → [method replay_lock] (the striker's laser)
}

## One replayed event waiting for its render delay: when it is due (on [method Time.get_ticks_msec]'s
## clock) and what the wire said.
class ReplayEvent extends RefCounted:
	## A [enum ReplayKind] value.
	var kind: int = 0
	var due_ms: float = 0.0
	var origin: Vector3 = Vector3.ZERO
	var direction: Vector3 = Vector3.ZERO
	var muzzle: int = 0
	var aiming: bool = false
	## The striker's optional wire fields of a SHOT (the rocket's id, the salvo index, the tank node its `targetId` named)
	## and the laser target of a LOCK (null: let go).
	var rocket_id: int = 0
	var salvo_index: int = -1
	var target: PlayerTank = null
	## RSC's `fire_dummy` on a SHOT (`battle.shot.fired.dummy`, WC-11): the copy plays the shot with no shell and no line.
	var dummy: bool = false

## The player this tank belongs to — the `id` of the roster row, and the `playerId` every combat
## message names it by.
var _player_id: String = ""
## "red" or "blue" ("" in a mode with no teams). Kept as a member as well as in the meta so a reader
## of this class does not have to know about the meta at all.
var _team: String = ""
## Scratch geometry for title visibility. Packed arrays preserve value semantics if a caller
## retains the result, while the frame-local LOS consumer reuses this allocation next frame.
var _title_visibility_points: PackedVector3Array = PackedVector3Array()
## What the owner has said about this tank, and the scratch [TankSnapshot] the buffer samples into
## every step (one object, so a step allocates nothing). A tank that has to be rebuilt (its roster
## look changed) hands the buffer to its successor ([method adopt_pose_stream]).
var _buffer: TankSnapshotBuffer = TankSnapshotBuffer.new()
var _sample: TankSnapshot = TankSnapshot.new()
## The newest snapshot the stream accepted: its arrival is what [method _release_if_owner_silent] reads
## the owner's silence from, and its incarnation what a death is measured against.
var _last_snapshot: TankSnapshot = null
## False until the first accepted snapshot: hidden, collision layer 0, engine silent.
var _has_pose: bool = false
## Whether the last tread step found this tank riding another tank ([method _refresh_tread_contacts]): its rays then see the
## map under the carrier, so [method is_tread_on_map] is false for it.
var _tread_riding: bool = false
## The physics steps' clock on the receiver's wall clock ([method Time.get_ticks_usec] / 1000): one step
## per step exactly, never ahead of the wall. Handed on to a successor with the buffer
## ([method adopt_pose_stream]).
var _clock: PhysicsStepClock = PhysicsStepClock.new()
## The receiver-clock time (milliseconds) the LATEST physics step is aimed at — the pose the physics
## server holds once that step has run — and NAN when there is none yet (before the first state, and for
## the step that carried out a teleport).
var _step_clock_ms: float = NAN
## The incarnation the owner's stream was on when this tank died, −1 while it is alive (or before any
## state said one): a state on another incarnation is the owner back on its spawn, and ends the death
## ([method _end_death_by_stream]).
var _death_incarnation: int = -1
var _awaiting_spawn_pose: bool = false
## The incarnation the server last placed this tank in ([method apply_server_respawn]); states of an older life are
## refused. −1 before any server placement.
var _server_incarnation: int = -1
## Replayed events waiting for their render delay, oldest first — one FIFO, so a press, its shot and its
## release can never play out of the order the wire delivered them in.
var _replays: Array[ReplayEvent] = []
## The contact shadow (see the class comment): the horizontal offset and velocity the local tank's contact pass has
## given this tank on top of its stream, and the physics tick they were last carried forward to.
var _contact_offset: Vector3 = Vector3.ZERO
var _contact_velocity: Vector3 = Vector3.ZERO
var _contact_shadow_tick: int = -1
## When (Time.get_ticks_msec()) the current shadow began: a push the owner has not answered since makes the tank firm.
var _contact_shadow_since_ms: float = 0.0
## Which way (a horizontal unit vector from this tank) the local tank last pushed it from, and on which physics tick.
var _contact_toward: Vector3 = Vector3.ZERO
var _contact_toward_tick: int = -1000000
## The last physics tick anything fed the shadow — a contact's reaction, or a silence being carried on
## ([method _blend_contact_shadow] lets a shadow nothing feeds any more die out).
var _contact_fed_tick: int = -1000000
## What [method get_contact_bodies] hands out, rebuilt once per physics tick, and the scratch samples it builds them from.
var _contact_bodies_tick: int = -1
var _contact_bodies: Array[TankContact.Body] = []
var _contact_body_drawn: TankContact.Body = TankContact.Body.new()
var _contact_body_present: TankContact.Body = TankContact.Body.new()
var _contact_drawn_sample: TankSnapshot = TankSnapshot.new()
var _contact_present_sample: TankSnapshot = TankSnapshot.new()
## What [method get_support_body] hands a rider's wheels, rebuilt once per physics tick, and the scratch sample it is
## built from: the DRAWN pose with that pose's own sampled velocity (docs/RSC_PORT_SPEC.md §6.2 R1, ASSUMPTION A-13).
var _support_body: TankContact.Body = TankContact.Body.new()
var _support_sample: TankSnapshot = TankSnapshot.new()
var _support_body_tick: int = -1
## The step clock of one physics tick, read once for that tick ([method _contact_clock_ms]).
var _contact_clock_tick: int = -1
var _contact_clock_value_ms: float = 0.0
## True while the stream is silent on a tank its newest state has MOVING and the shadow carries it on
## ([method _update_contact_continuation]); the horizontal velocity it went silent at, which the drawn pose still owes its
## render delay ([method _contact_render_offset]); and the box the continuation probes the map with.
var _contact_continuing: bool = false
var _contact_continue_velocity: Vector3 = Vector3.ZERO
var _contact_continue_body: TankContact.Body = TankContact.Body.new()
## Until when (the contact sample clock, ms) the newest state is fresh enough that no silence can have begun: set by every
## accepted packet, so a step of a tank that is streaming checks one number ([method _update_contact_continuation]).
var _contact_fresh_until_ms: float = -INF
## The local tank whose contact pass this tank takes part in ([method set_contact_local]), which a silence is judged
## against; and whether the current silence has been judged ([method _update_contact_continuation] decides once).
var _contact_local: PlayerTank = null
var _contact_silence_judged: bool = false
## Who a carrier's player id is on this client (docs/RSC_PORT_SPEC.md §6.2 R6): a callable `(player_id: String) ->
## PlayerTank`, null for a player this client has built no tank for. Set by whoever builds the tank — [BattleScreen]
## (the local tank for the player's own id, a [RemoteTank] for anybody else), the bot worker, a tool. Left unset, this
## tank is drawn by its world pose alone, as before R6.
var carrier_lookup: Callable = Callable()
## The carrier frame ([method _ride_step]). [member _ride_possible]: a state that names a carrier has arrived and none
## has yet shown the tank off it — the one test a tank that rides nothing pays per step. [member _ride_active]: the body
## is being written off its world pose (on a carrier, or easing out of one). [member _ride_mode]: the carrier the tank
## is drawn on now, "" for the world pose. [member _ride_offset] / [member _ride_turn]: how far the drawn pose stood
## from the world pose when the last step ended — `drawn.origin − world.origin` and `drawn.rotation × world.rotation⁻¹`,
## world axes. [member _ride_residual_offset] / [member _ride_residual_turn]: what a change of mode left between the
## pose drawn until then and the new mode's, eased out as [member _ride_residual] runs from 1 to 0 over
## [constant CARRIER_BLEND_MS].
var _ride_possible: bool = false
var _ride_active: bool = false
var _ride_mode: String = ""
var _ride_offset: Vector3 = Vector3.ZERO
var _ride_turn: Quaternion = Quaternion.IDENTITY
var _ride_residual_offset: Vector3 = Vector3.ZERO
var _ride_residual_turn: Quaternion = Quaternion.IDENTITY
var _ride_residual: float = 0.0
## What [method _ride_step] worked out for physics tick [member _ride_tick], once, for this tank's own callback and for
## every tank that asks where it stands: whether the carrier frame applies at all, the pose the body is written at as
## the step begins and the two velocities that carry it to the pose the step ends on. The two samples are its scratch.
var _ride_tick: int = -1
var _ride_applies: bool = false
var _ride_pose: Transform3D = Transform3D.IDENTITY
var _ride_linear: Vector3 = Vector3.ZERO
var _ride_angular: Vector3 = Vector3.ZERO
var _ride_from: TankSnapshot = TankSnapshot.new()
var _ride_to: TankSnapshot = TankSnapshot.new()


## Builds one remote tank for [param player_id] on [param team] ("red" / "blue" / ""), or null when
## the tank scene is not on this machine. It is NOT in a tree yet and has no model: the caller adds
## it and then calls [method setup_remote].
static func create(player_id: String, team: String) -> RemoteTank:
	if not ResourceLoader.exists(TANK_SCENE_PATH) or not ResourceLoader.exists(SCRIPT_PATH):
		push_error("RemoteTank: %s or %s is missing; no remote tank built." % [TANK_SCENE_PATH, SCRIPT_PATH])
		return null
	var packed: PackedScene = load(TANK_SCENE_PATH) as PackedScene
	var script: GDScript = load(SCRIPT_PATH) as GDScript
	if packed == null or script == null:
		push_error("RemoteTank: %s did not load as a PackedScene and a GDScript." % TANK_SCENE_PATH)
		return null
	var node: Node = packed.instantiate()
	# Before add_child(), so _ready() has never run under the base script: an @onready member is
	# resolved on NOTIFICATION_READY, which is still ahead of this node.
	node.set_script(script)
	var tank: RemoteTank = node as RemoteTank
	if tank == null:
		node.free()
		push_error("RemoteTank: %s did not accept the RemoteTank script." % TANK_SCENE_PATH)
		return null
	# validate_node_name() because a player id is a server string and a node name may not hold
	# `.`, `:`, `@`, `/`, `"` or `%`; Godot would strip them anyway, silently.
	tank.name = ("RemoteTank_" + player_id).validate_node_name() if not player_id.is_empty() else "RemoteTank"
	tank._player_id = player_id
	tank.set_team(team)
	# Not the local player's: no keyboard, no camera keys, and nothing written to user://settings.cfg
	# by a tank the player is not driving.
	tank.controls_enabled = false
	tank.persists_camera_height = false
	return tank


func _ready() -> void:
	super()
	# A tank scene carries a Camera3D for the player who drives it. This one is nobody's viewpoint,
	# and the base class owns that node — see [method PlayerTank.set_camera_enabled] for what goes
	# wrong when a tank nobody drives keeps a live camera.
	set_camera_enabled(false)
	# PlayerTank latches the fire mouse button in _unhandled_input(), and every node with the
	# callback enabled is offered every event — so a click in a battle with seven other players would
	# arm the latch on all seven of their tanks. Nothing reads it here (this class's _process() does
	# not call _read_fire_input), but an event handler that can only ever be wrong is switched off.
	set_process_unhandled_input(false)
	# The base _ready() switched both callbacks off: nothing of a local tank moves until the battle
	# places it, and PlayerTank.spawn_at() switches them on. A remote tank is never placed that way,
	# and both run from the first frame — the idle clock for the life, the sound and the track
	# drawing, the physics clock for the pose stream.
	set_physics_process(true)
	set_process(true)
	# Nothing pushes it and it pushes nothing: no solver contacts to report, no layer to collide
	# with. The body is moved by the pose stream alone.
	collision_mask = 0
	_alive_collision_mask = 0
	contact_monitor = false
	# Hidden until the first snapshot says where it is.
	collision_layer = 0
	visible = false


## The idle clock: the respawn after a `battle.killed`, the vulcan's burn, the temperature tint, the engine and turret
## sounds, the track scroll, the replayed shots that have come due and the weapon's own tick.
##
## It deliberately does NOT call the base [method PlayerTank._process]. That one reads the fire
## action, walks the camera height and re-solves the follow camera — a sphere sweep per tank per
## rendered frame — and none of it applies to a tank with no local input and no camera. What it does
## that this needs, it does here: [method _drive_tank_audio] feeds [TankAudio] the control bits and
## the turret rate the stream carries, and [method _draw_track_scroll] writes the tread scroll
## [method PlayerTank._advance_tracks] accumulated from the velocities the body was given.
func _process(delta: float) -> void:
	_advance_respawn(delta)
	_advance_life_presentation(delta)
	_advance_burn(delta)
	_advance_temperature_tint(delta)
	_advance_highlight(delta)
	_drive_tank_audio()
	_draw_track_scroll()
	# Before the weapon's own tick, so a held weapon a replay has just pressed runs its first frame now.
	flush_replays(float(Time.get_ticks_msec()))
	_release_if_owner_silent(float(Time.get_ticks_msec()))
	if _weapon != null:
		_weapon.tick(Time.get_ticks_msec(), int(roundf(delta * 1000.0)))


## The base's physics step minus its kill-height respawn: a remote tank is never "below the map" by
## its own reckoning — it is wherever its owner says — and the respawn that test would trigger would
## be the local one's, on a marker this client guessed.
func _physics_process(delta: float) -> void:
	_update_hull_yaw()
	_advance_tracks(delta)


## The tread animation's contacts for a tank with no suspension of its own (its body follows the owner's pose stream,
## O-C5): ASSUMPTION A-V1-3 — one map ray per physics step down the hull from each track's MIDDLE wheel, as long as a
## suspension ray (the 60° gate of `AS/obfuscation/zuhelo/Tezy.as:78-81` included), decides for all five rays of that
## track whether it is on the ground (RSC's `legugequp > 0`, TracksAnimator.as:59); a state that names a carrier puts
## both down (the ray sees the map only). The surface under a track is the carrier's velocity there while this tank is
## drawn on it ([method _ride_step]), zero otherwise. Nothing is cast before the first pose.
func _refresh_tread_contacts() -> void:
	_size_tread_state()
	var left_down: bool = false
	var right_down: bool = false
	_tread_riding = false
	if _has_pose:
		var riding: bool = _sample.has_carrier()
		_tread_riding = riding
		left_down = riding or _tread_ray_down(WHEELS_PER_TRACK >> 1)
		right_down = riding or _tread_ray_down(WHEELS_PER_TRACK + (WHEELS_PER_TRACK >> 1))
	for index: int in WHEEL_COUNT:
		var left: bool = index < WHEELS_PER_TRACK
		var down: bool = left_down if left else right_down
		var surface: Vector3 = _track_surface_left if left else _track_surface_right
		_tread_grounded[index] = 1 if down else 0
		_tread_origins[index] = global_transform * _wheel_offsets[index]
		_tread_ray_speeds[index] = (linear_velocity - surface).length() if down else 0.0


## Driving dust (TankDust.emit_drive) only once the tank has a pose to stand on: a remote with no pose casts no tread
## ray ([method _refresh_tread_contacts]), so it has no dust to raise.
func _dust_allowed() -> bool:
	return super() and _has_pose


## The map under the tread, not a carrier: a remote tank that is drawn on another tank is a rider, and the ray it casts
## sees the map under the carrier, not the ground it stands on, so it stamps no snow mark ([method _refresh_tread_contacts]).
func is_tread_on_map(index: int) -> bool:
	return _tread_grounded[index] != 0 and not _tread_riding


## Whether the suspension ray of wheel [param index] (its own query, built in [method PlayerTank._ready]: the map's
## mask, this body excluded) finds ground within [constant SUSPENSION_RAY_LENGTH] down the hull.
func _tread_ray_down(index: int) -> bool:
	var query: PhysicsRayQueryParameters3D = _wheel_queries[index]
	var origin: Vector3 = global_transform * _wheel_offsets[index]
	query.from = origin
	query.to = origin - global_basis.y * SUSPENSION_RAY_LENGTH
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return false
	_tread_contacts[index] = hit.get("position", origin)
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	return normal.y > GROUND_NORMAL_MIN_DOT


## Replaces the whole of [method PlayerTank._integrate_forces]: there is no wheel model to run, only
## the pose stream to follow.
##
## The pose is sampled for the step's clock MINUS one step and written together with its velocities;
## the engine integrates a `custom_integrator` body's position by its velocity after this callback, so
## the step ends on the pose that belongs to the step's clock. tools/remote_tank_check.gd measures
## exactly that. The sampled velocities are what the getters an engine sound and the track scroll
## read return from the next step on.
##
## Every step also drops the summed knockback ([method _clear_pending_hits]): with this callback the
## base's own call never happens, and a hit that landed on a remote tank would otherwise be summed
## for as long as the tank lives.
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	_clear_pending_hits()
	# The death kick is the OWNER's (PlayerTank._advance_death_kick): its stream carries the hop here, so a remote
	# tank never kicks itself — every client then draws the one simulation that happened.
	_death_kick_pending = false
	# Every step reads the clock, followed or not, so its bias is settled by the time a stream starts.
	var tick: int = Engine.get_physics_frames()
	var clock_ms: float = _physics_clock_ms(tick)
	_advance_contact_shadow(tick)
	if _teleport_pending:
		# A placement through teleport_to() — the stream's own snap, or a tool — wins over this
		# step's sample.
		_teleport_pending = false
		state.transform = _teleport_transform
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		_step_clock_ms = NAN
		return
	var dt: float = state.step
	if dt <= 0.0 or _buffer.is_empty():
		# Nothing to follow yet (or a zero-length step): stand where it is, like the frozen branch of the
		# base callback does, so a tank a tool put down without a stream neither drifts nor falls.
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		return
	# The step's own time, one step per step (see [PhysicsStepClock]): sampling at the wall clock of the
	# callback instead would put the two ticks a 30 fps frame runs back to back on the same instant.
	_step_clock_ms = clock_ms
	if not _buffer.sample(_step_clock_ms - dt * 1000.0, _sample):
		return
	if _ride_step(tick):
		# On another tank (docs/RSC_PORT_SPEC.md §6.2 R6): written where that tank is drawn, at the place the owner's
		# stream gives on it, with the velocities that land the step on the same place of where the carrier will be.
		state.transform = _ride_pose
		state.linear_velocity = _ride_linear
		state.angular_velocity = _ride_angular
	else:
		# The contact shadow on top of the stream (zero unless the local tank has pushed this one, or its stream has gone
		# silent while it moved): drawn where it is collided with, as the reference draws its locally simulated remote body.
		state.transform = Transform3D(Basis(_sample.orientation), _sample.origin + _contact_render_offset(_step_clock_ms - dt * 1000.0))
		state.linear_velocity = _sample.linear_velocity + _contact_velocity
		state.angular_velocity = _sample.angular_velocity
	_apply_sampled_state()


## The parts of a sample that are not the body's transform: the turret (yaw and rate, so the barrel
## points where the owner's does and the turret-motor sound follows) and the two control bits the
## engine sound is driven from. Written straight into the members [method PlayerTank._advance_turret]
## and [method PlayerTank._read_input] would have written on a local tank.
func _apply_sampled_state() -> void:
	_turret_yaw = _sample.turret_yaw
	_turret_rate = _sample.turret_rate
	_turret_root.rotation = Vector3(0.0, _turret_yaw, 0.0)
	_sync_turret_hit_boxes()
	_throttle = float(_sample.throttle)
	_steer = float(_sample.steer)


## Builds the model, the collision box and the weapon for this tank, exactly as
## [method PlayerTank.setup] does for the local one. Separate only so the defaults of this class are
## in one place and so the life clock can be armed: a caller with no loadout (a roster row without one)
## would otherwise repeat the defaults, and [method PlayerTank._advance_respawn] only reaches
## [method _respawn] on a tank that has been placed.
func setup_remote(hull_id: String, turret_id: String, paint: Dictionary, hull_stats: Dictionary,
		turret_stats: Dictionary = {}, hull_modification: int = 0, turret_modification: int = 0,
		paint_id: String = "", hull_skin: String = "", turret_skin: String = "") -> void:
	var hull: String = hull_id if not hull_id.is_empty() else DEFAULT_HULL_ID
	var turret: String = turret_id if not turret_id.is_empty() else DEFAULT_TURRET_ID
	setup(hull, turret, paint, hull_stats, turret_stats, hull_modification, turret_modification, paint_id,
		hull_skin, turret_skin)
	# setup() runs apply_hull_stats(), which puts the tank at the new hull's full armour — the state
	# a tank that has just joined is in until the first `battle.damaged` about it arrives.
	#
	# Armed, not placed: the respawn clock of a death goes through _respawn() only for a tank that
	# has a spawn (see PlayerTank._advance_respawn). The spawn itself is never used — _respawn() below
	# does not teleport — and the kill-height test that shares the flag is not in this class's
	# _physics_process.
	_has_spawn = true
	_apply_presence()


## Hands this tank one relayed state. The first one shows the tank; a snap (the flag, a new
## incarnation, a jump of more than [constant TankSnapshotBuffer.SNAP_DISTANCE_M], a gap in the
## stream) teleports it, resets its physics interpolation and clears the buffer — [method teleport_to]
## is the same door a spawn goes through; everything else is interpolated by [method _integrate_forces].
##
## [param snapshot] must carry its own arrival time ([member TankSnapshot.arrival_ms]); NetClient
## stamps it. The snapshot is kept by reference and must not be edited afterwards.
func push_snapshot(snapshot: TankSnapshot) -> void:
	if snapshot == null:
		return
	# A state of a life before the one the server has just placed this tank in (a corpse's packet still on its way):
	# taking it would put the tank back where it died.
	if snapshot.incarnation < _server_incarnation:
		return
	# A contact shadow is blended against the present pose as it stood just BEFORE this packet
	# ([method _blend_contact_shadow]), at the instant the contact bodies are sampled at.
	var shadowed: bool = _has_contact_shadow() and not is_nan(_step_clock_ms) \
		and _buffer.sample_present(_contact_sample_ms(), _contact_present_sample)
	var before_origin: Vector3 = _contact_present_sample.origin
	var before_velocity: Vector3 = _contact_present_sample.linear_velocity
	if not _buffer.push(snapshot, float(snapshot.arrival_ms)):
		return
	_last_snapshot = snapshot
	if snapshot.has_carrier():
		_ride_possible = true
	_contact_fresh_until_ms = _buffer.offset_ms() + float(_buffer.newest().sent_ms) + TankSnapshotBuffer.EXTRAPOLATION_CAP_MS
	_contact_silence_judged = false
	_end_death_by_stream(snapshot.incarnation)
	if _buffer.take_snap():
		_snap_to(snapshot)
	elif shadowed:
		_blend_contact_shadow(before_origin, before_velocity)
	_reveal()


## Takes over [param buffer] — another tank's stream, or the one [BattleScreen] kept for this player
## while no tank existed — and with it [param clock], the physics clock the stream was being played on
## (null keeps this tank's own). The tank is put at once where the stream says it is NOW, not at its
## newest packet (which is a render delay and the path's latency ahead of it), and goes on following the
## stream from there: no snap, no hold, no second render delay. That is what a tank rebuilt for a new look
## (the garage catalog arriving after it was built) needs to carry on where its predecessor was drawn, and
## what a tank built after its first states arrived needs to start where its owner already is.
##
## An empty or null [param buffer] changes nothing.
func adopt_pose_stream(buffer: TankSnapshotBuffer, clock: PhysicsStepClock = null) -> void:
	if buffer == null or buffer.is_empty():
		return
	_buffer = buffer
	if clock != null:
		_clock = clock
	_last_snapshot = buffer.newest()
	# Whatever the stream holds: the first step looks for a carrier in it ([method _ride_step]).
	_ride_possible = true
	_contact_fresh_until_ms = -INF
	_contact_silence_judged = false
	_end_death_by_stream(_last_snapshot.incarnation)
	# A snap the stream still owed its old tank is answered by the placement below.
	var _owed_snap: bool = buffer.take_snap()
	var now_ms: float = _clock.at_tick(Engine.get_physics_frames(), float(Time.get_ticks_usec()) * 0.001)
	if buffer.sample(now_ms, _sample):
		_snap_to(_sample)
	_reveal()


## The first state (or an adopted stream) shows the tank: visible, on its collision layer, engine on.
func _reveal() -> void:
	if _has_pose:
		return
	_has_pose = true
	visible = true
	# Offline (a tool) a tank that appears is a phantom for the activation delay and then activates itself
	# ([method PlayerTank._advance_life_presentation]); online its life state comes from the server (battle.combat.states / respawned / activated).
	if not authoritative_respawn:
		set_spawn_protection(ACTIVATION_DELAY_SECONDS)
	_apply_life_presentation()
	_apply_presence()


## The pose stream's teleport: the body, the turret and the controls go to [param snapshot] at once.
## The physics interpolation is reset AFTER the turret is written: [method PlayerTank.teleport_to] zeroes
## the turret and resets the interpolation itself, so a yaw written after it would otherwise be drawn
## blended from yaw 0 until the next physics tick — a turret flick on every appearance and respawn.
##
## A state that names a carrier this client can draw (docs/RSC_PORT_SPEC.md §6.2 R6) lands ON that carrier, at the place
## the state gives in its frame, and is drawn there from the first step on — a tank that appears riding (a late join,
## a rebuilt tank) is never shown trailing its carrier first. Otherwise the world pose, as before.
func _snap_to(snapshot: TankSnapshot) -> void:
	_clear_contact_shadow()
	_end_ride()
	var placement: Transform3D = Transform3D(Basis(snapshot.orientation), snapshot.origin)
	var carrier: PlayerTank = _resolve_carrier(snapshot.carrier_id)
	if carrier != null:
		var frame: Transform3D = carrier.global_transform
		var on_carrier: Transform3D = Transform3D(frame.basis.orthonormalized(), frame.origin) \
			* Transform3D(Basis(snapshot.carrier_orientation), snapshot.carrier_origin)
		if on_carrier.origin.distance_to(snapshot.origin) <= _carrier_reach(carrier.linear_velocity.length()):
			_ride_mode = snapshot.carrier_id
			_ride_active = true
			_ride_possible = true
			_ride_offset = on_carrier.origin - snapshot.origin
			_ride_turn = (on_carrier.basis.get_rotation_quaternion() * snapshot.orientation.inverse()).normalized()
			placement = on_carrier
	teleport_to(placement)
	_turret_yaw = snapshot.turret_yaw
	_turret_rate = 0.0
	_turret_root.rotation = Vector3(0.0, _turret_yaw, 0.0)
	_sync_turret_hit_boxes()
	_throttle = float(snapshot.throttle)
	_steer = float(snapshot.steer)
	_step_clock_ms = NAN
	reset_physics_interpolation()


## A tank this client is counting a death down for comes back the moment its owner's stream is on
## another incarnation than the one it died on: the owner has respawned (the incarnation is its respawn
## count, protocol.md), and the life reset runs now instead of when this client's own clock runs out. A
## state on the dying incarnation — the corpse still rolling — changes nothing; one that arrives on a
## dead tank that has not heard a state since it died (a kill before the first state) sets the baseline.
func _end_death_by_stream(incarnation: int) -> void:
	if _awaiting_spawn_pose:
		if incarnation != _death_incarnation:
			_awaiting_spawn_pose = false
			_death_incarnation = -1
			_apply_life_presentation()
			_apply_presence()
		return
	if authoritative_respawn:
		return
	if not _is_dead:
		_death_incarnation = -1
		return
	if _death_incarnation < 0:
		_death_incarnation = incarnation
		return
	if incarnation == _death_incarnation:
		return
	_death_incarnation = -1
	_respawn_left = 0.0
	_respawn()
	respawned.emit()


## `battle.respawned` about this player — `spawn` (`TankModel.spawn`, TankModel.as:1016-1065, run for every tank): the
## tank is put down at once where the server says, its centre of mass [constant PlayerTank.RESPAWN_LIFT] above
## [param spawn] ([method PlayerTank._respawn_placement]), at full health, as a phantom, on [param incarnation]. It needs no pose for that, so it is never shown standing on its corpse and never
## waits for its owner's first state; that state, when it comes, snaps it to where the owner's tank really is. Every
## buffered state of the previous life is dropped, and later ones refused ([member _server_incarnation]).
##
## [param placed] false (the server sent no point: a map its spawn catalog does not cover): the tank is revived but
## stays hidden until its owner's first state of the new life says where it is (ASSUMPTION, the pre-port behaviour).
func apply_server_respawn(spawn: Transform3D, incarnation: int, activation_delay_seconds: float,
		placed: bool = true) -> void:
	_spawn_transform = spawn
	_server_incarnation = incarnation
	_buffer.clear()
	_clear_contact_shadow()
	_end_ride()
	_ride_possible = false
	_last_snapshot = null
	_death_incarnation = -1
	_awaiting_spawn_pose = false
	_clear_life_state()
	if placed:
		teleport_to(_respawn_placement(true))
	_step_clock_ms = NAN
	_restore_life()
	_respawn_count = incarnation
	enter_phantom(activation_delay_seconds)
	_has_pose = placed
	visible = placed
	_apply_life_presentation()
	_apply_presence()
	respawned.emit()


## A remote tank has no camera to fly: it only remembers the point (a tool's offline death reaches here through
## [method PlayerTank._advance_respawn]).
func prepare_spawn(spawn: Transform3D) -> void:
	_spawn_transform = spawn


## The base's removal, without the camera hold a remote tank has no use for.
func remove_from_field() -> void:
	super()
	_respawn_camera_flight.cancel()
	_clear_contact_shadow()
	_apply_presence()


## The base's death, plus the incarnation it happened on (see [method _end_death_by_stream]). Whatever the local tank had
## pushed onto the living tank goes: the stream draws the wreck from its kick on, and the wreck's own contacts start
## afresh (it stays solid, [method is_solid_tank]).
func apply_death(killer_id: String = "", respawn_seconds: float = DEFAULT_RESPAWN_SECONDS) -> void:
	var was_dead: bool = _is_dead
	_clear_contact_shadow()
	super(killer_id, respawn_seconds)
	if _is_dead and not was_dead:
		_death_incarnation = _last_snapshot.incarnation if _last_snapshot != null else -1


## The life reset of a respawn — alive, whole, weapon ready, sound on, counted — WITHOUT the
## teleport the base does. This tank's position comes from the pose stream; the marker the base would
## put it on is one this client guessed, and the owner's real spawn arrives as the next state's
## incarnation change (which snaps the tank there). A server spawn does not come here: [method apply_server_respawn]
## places the tank itself.
func _respawn(_server_spawn: bool = false) -> void:
	_awaiting_spawn_pose = authoritative_respawn and _has_pose and _death_incarnation >= 0
	_reset_life()
	_apply_presence()


func _apply_life_presentation() -> void:
	super()
	if not _has_pose or _awaiting_spawn_pose:
		collision_layer = 0
	if _awaiting_spawn_pose and is_instance_valid(_visual):
		_visual.visible = false


## The base's rule, and only once the stream has placed the tank: before its first state (or while it waits for the
## spawn pose of a new life) it is at a place this client guessed, and no weapon or tank may meet it there.
func is_solid_tank() -> bool:
	return super() and _has_pose and not _awaiting_spawn_pose


## [b]Not a placement here.[/b] A remote tank is placed by the pose stream ([method push_snapshot]),
## never by a spawn marker, and this refuses to pretend otherwise: the call would only arm the respawn
## clock and leave the tank standing wherever it was, which is worse than an error nobody reads. It
## keeps [method PlayerTank.spawn_at]'s signature so anything that holds a [PlayerTank] still compiles.
func spawn_at(_placement: Transform3D, _fall_limit: float) -> void:
	push_warning("RemoteTank.spawn_at(): a remote tank is placed by push_snapshot(), not by a spawn marker; ignored.")


## The engine sound plays for a tank that has a pose and is alive; before its first state it is at
## the map origin by accident and must be silent, and a dead one is silent by the base's own rule
## ([method PlayerTank.apply_death]).
func _apply_presence() -> void:
	if _tank_audio != null and is_instance_valid(_tank_audio):
		_tank_audio.set_enabled(_has_pose and not _is_dead and not _awaiting_spawn_pose)


## The base builds the weapon; this marks it as a copy that only shows another player's shots
## ([member Weapon.is_local] false: it pushes nobody and its reports go to no listener). Done here and
## not once after [method setup_remote], so a weapon the base ever rebuilds on this tank (a turret swap
## through [method PlayerTank.setup]) is marked the same way.
func _build_weapon(turret_id: String, modification: int) -> void:
	super(turret_id, modification)
	if _weapon != null and is_instance_valid(_weapon):
		_weapon.is_local = false


## True while the owner's shaft is scoped, as the wire last said. Nothing about the tank's own sound or
## look changes for it: the original's remote shaft shows only the zoom loop on its turret and slows its
## turret (client-to-original `RemoteShaftWeapon.as:100-108`, `TurnSpeedModificationTask.as:47-60`) — the
## slow is already in the yaw the stream carries — and the turret motor is driven by the base's
## [method PlayerTank._drive_tank_audio] from the turret rate, scoped or not.
func _is_aim_replayed() -> bool:
	var shaft: ShaftWeapon = _weapon as ShaftWeapon
	return shaft != null and shaft.is_replay_aiming()


# --- Another player's shots (docs/WEAPONS_SPEC.md §2.13) -------------------------------------------
#
# `battle.shot.fired` / `.stopped` / `battle.aim.changed` / `battle.charge.started` reach this tank through the
# four schedule_* methods, which validate and queue; the queue is flushed on this tank's own idle clock after the
# render delay, and each due event plays through the four replay_* methods, which are the ones a
# tool calls directly. Nothing here ever touches the LOCAL tank: the weapon is not local (see
# [method _build_weapon]) and so pushes nobody, and its damage and hit reports have no listener.


## True when a replayed SHOT would be shown: the tank has a pose (it is drawn and hittable), it is
## alive and it has a weapon. A hidden tank has nowhere to play a flash from, a dead one has nothing
## to fire with; both ignore replays that would START something. A release (`replay_stop`, an aim edge
## to false) is always let through — it can only end what is running. Asked when a queued replay comes
## due ([method flush_replays]), never when it arrives.
func can_replay() -> bool:
	return _has_pose and not _awaiting_spawn_pose and is_alive() and not is_spawn_protected() \
		and _weapon != null and is_instance_valid(_weapon)


## True when [param turret_id] at [param modification] is the weapon this tank was built with. A shot
## message about another turret means the roster's picture of this player is stale or wrong (a
## loadout the server published later, a garbled message), and playing it would show a turret the model
## does not carry.
func matches_loadout(turret_id: String, modification: int) -> bool:
	if _weapon == null or not is_instance_valid(_weapon) or _weapon.stats == null:
		return false
	return _weapon.stats.turret_id == turret_id.strip_edges().to_lower() \
		and _weapon.stats.modification == modification


## Queues `battle.shot.fired` for [param delay_ms] later — by default the pose stream's own render delay
## ([constant TankSnapshotBuffer.RENDER_DELAY_MS]: the tank is DRAWN that far behind its owner, so a
## flash shown at once would come out of a barrel that has not turned yet). Returns false, and queues
## nothing, for a shot this tank refuses: another turret or modification than its own, a non-finite
## vector, a full queue.
##
## A tank that is dead or has no pose yet still QUEUES the shot: whether it can show it is asked when it
## comes due ([method flush_replays]). The owner's respawn and this client's countdown of the same death
## each start from their own arrival of `battle.killed`, and a player who holds fire through the respawn
## presses on the first frame alive — `battle.shot` leaves before the owner's new-incarnation state — so
## the press can reach this client before its own clock has let the tank live again. Refused here, a
## held burst would never show at all (nothing presses again); queued, it plays once the tank is back —
## by then the stream's new incarnation has ended the death ([method _end_death_by_stream]) — and is
## dropped only if it is still dead when it is due.
##
## [param muzzle] is the barrel index, [param origin] / [param direction] the wire's (see
## [method Weapon.replay_shot] for which turrets read them); [param extras] the wire's optional fields
## ([method Weapon.replay_shot_ex]: the striker's rocket, RSC's `dummy`).
func schedule_replay_shot(turret_id: String, modification: int, muzzle: int, origin: Vector3,
		direction: Vector3, delay_ms: float = TankSnapshotBuffer.RENDER_DELAY_MS, extras: Dictionary = {}) -> bool:
	if not matches_loadout(turret_id, modification):
		return false
	if not origin.is_finite() or not direction.is_finite():
		return false
	var event: ReplayEvent = _enqueue(ReplayKind.SHOT, delay_ms)
	if event == null:
		return false
	event.muzzle = muzzle
	event.origin = origin
	event.direction = direction
	# The striker's rocket fields (`rocket_id`, `salvo_index`, and `target`: the tank node `targetId` named, resolved by
	# the battle screen) and RSC's `dummy` (twins, ricochet, railgun; WC-11), carried to the flush untouched; a plain
	# shot of any other turret passes `{}`.
	event.rocket_id = int(extras.get("rocket_id", 0))
	event.salvo_index = int(extras.get("salvo_index", -1))
	event.target = extras.get("target") as PlayerTank
	event.dummy = bool(extras.get("dummy", false))
	return true


## Queues `battle.shot.stopped`. The turret is checked like a shot's; the dead-or-hidden gate is not
## applied, because a release can only end something.
func schedule_replay_stop(turret_id: String, modification: int = -1,
		delay_ms: float = TankSnapshotBuffer.RENDER_DELAY_MS) -> bool:
	if _weapon == null or not is_instance_valid(_weapon) or _weapon.stats == null:
		return false
	# `battle.shot.stopped` carries no modification (event_bus.gd), so -1 means "the turret alone".
	if modification < 0:
		if _weapon.stats.turret_id != turret_id.strip_edges().to_lower():
			return false
	elif not matches_loadout(turret_id, modification):
		return false
	return _enqueue(ReplayKind.STOP, delay_ms, true) != null


## Queues `battle.aim.changed`. It carries no turret, so the weapon decides: only a shaft has an aim
## mode and every other weapon ignores it. An aim that STARTS on a dead or hidden tank is queued like a
## shot ([method schedule_replay_shot]) and dropped at its due time if the tank still cannot show it.
func schedule_replay_aim(aiming: bool, delay_ms: float = TankSnapshotBuffer.RENDER_DELAY_MS) -> bool:
	if not (_weapon is ShaftWeapon):
		return false
	var event: ReplayEvent = _enqueue(ReplayKind.AIM, delay_ms, not aiming)
	if event == null:
		return false
	event.aiming = aiming
	return true


## Queues `battle.charge.started` (railgun). The turret and modification are checked like a shot's, and only a weapon
## that charges takes one ([method BeamWeapon.has_charge]; shaft does not). It goes into the one FIFO with the same
## delay as the shot that follows it, so the charge and the beam are drawn as far apart as the owner's were — its
## RSC `chargingTimeMsec` (1160 / 1127 / 1093 / 1060 ms, `SD:371,417,284,310`) plus the network's jitter — and the charge can never overtake its shot. A charge that arrives on a
## dead or hidden tank is queued like a shot and dropped if it is still one when due.
func schedule_replay_charge(turret_id: String, modification: int,
		delay_ms: float = TankSnapshotBuffer.RENDER_DELAY_MS) -> bool:
	if not matches_loadout(turret_id, modification):
		return false
	var beam: BeamWeapon = _weapon as BeamWeapon
	if beam == null or not beam.has_charge():
		return false
	return _enqueue(ReplayKind.CHARGE, delay_ms) != null


## Queues `battle.lock.changed` (striker): the owner's laser holds [param target] (a tank node) or let go (null). Only a
## striker's copy takes one, and only for its own turret. Queued behind the same render delay as the shots, in the one FIFO,
## so a lock and the salvo it leads to are drawn in the order the owner made them. A release (null) is never refused to the
## queue bound.
func schedule_replay_lock(turret_id: String, target: PlayerTank,
		delay_ms: float = TankSnapshotBuffer.RENDER_DELAY_MS) -> bool:
	if _weapon == null or not is_instance_valid(_weapon) or not (_weapon is StrikerWeapon):
		return false
	if _weapon.stats == null or _weapon.stats.turret_id != turret_id.strip_edges().to_lower():
		return false
	var event: ReplayEvent = _enqueue(ReplayKind.LOCK, delay_ms, target == null)
	if event == null:
		return false
	event.target = target
	return true


## How many replays are waiting for their delay.
func pending_replay_count() -> int:
	return _replays.size()


## Plays every queued replay that is due at [param now_ms] ([method Time.get_ticks_msec]'s clock), oldest
## first, and stops at the first that is not: the queue is a FIFO on purpose, so a release scheduled
## after a press can never overtake it. The gate is asked again HERE — the tank may have died, or been
## rebuilt, during the delay — and an event that starts something on a tank that can no longer show it
## is dropped.
func flush_replays(now_ms: float) -> void:
	while not _replays.is_empty():
		var event: ReplayEvent = _replays[0]
		if event.due_ms > now_ms:
			return
		_replays.pop_front()
		match event.kind:
			ReplayKind.SHOT:
				if can_replay():
					replay_shot(event.origin, event.direction, event.muzzle, {
						"rocket_id": event.rocket_id, "salvo_index": event.salvo_index, "target": event.target,
						"dummy": event.dummy})
			ReplayKind.LOCK:
				if event.target == null or can_replay():
					replay_lock(event.target)
			ReplayKind.STOP:
				replay_stop()
			ReplayKind.AIM:
				if not event.aiming or can_replay():
					replay_aim(event.aiming)
			ReplayKind.CHARGE:
				if can_replay():
					replay_charge()


## Plays one shot of this tank's weapon NOW — the immediate half of [method schedule_replay_shot],
## with no turret check and no queue, for the queue's own flush and for tools. Refused on a tank that
## [method can_replay] refuses.
func replay_shot(origin: Vector3, direction: Vector3, muzzle: int, extras: Dictionary = {}) -> void:
	if not can_replay():
		return
	_weapon.replay_shot_ex(Time.get_ticks_msec(), origin, direction, muzzle, extras)


## The owner's striker laser on this tank's copy NOW: the beam from the turret's `laser` marker to [param target]'s centre
## (null: let go). Refused for a start on a tank [method can_replay] refuses; a release is always let through.
func replay_lock(target: PlayerTank) -> void:
	var striker: StrikerWeapon = _weapon as StrikerWeapon
	if striker == null or not is_instance_valid(striker):
		return
	if target != null and not can_replay():
		return
	striker.replay_lock(target)


## Ends what a replayed press started (firebird, freeze, vulcan, isida). Always allowed.
func replay_stop() -> void:
	if _weapon != null and is_instance_valid(_weapon):
		_weapon.replay_stop(Time.get_ticks_msec())


## The owner's zoom mode edge (shaft). Always allowed for `false`; refused for `true` on a tank that
## [method can_replay] refuses.
func replay_aim(aiming: bool) -> void:
	if _weapon == null or not is_instance_valid(_weapon):
		return
	if aiming and not can_replay():
		return
	_weapon.replay_aim(aiming)


## The owner's railgun charge (the glow, its light and the sample on this tank's turret) NOW — the immediate half of
## [method schedule_replay_charge], for the queue's own flush and for tools. Refused on a tank that [method can_replay]
## refuses.
func replay_charge() -> void:
	if not can_replay():
		return
	_weapon.replay_charge(Time.get_ticks_msec())


## Appends one event due [param delay_ms] from now. A full queue refuses a press or a shot (null), and makes
## room for a release ([param is_release]: a stop, an aim edge to false) — see [method _evict_for_release].
func _enqueue(kind: ReplayKind, delay_ms: float, is_release: bool = false) -> ReplayEvent:
	if _replays.size() >= REPLAY_QUEUE_LIMIT and not (is_release and _evict_for_release()):
		return null
	var event: ReplayEvent = ReplayEvent.new()
	event.kind = kind
	event.due_ms = float(Time.get_ticks_msec()) + maxf(delay_ms, 0.0)
	_replays.append(event)
	return event


## Frees one slot of a full queue for a release, which must never be lost to the bound: a burst whose
## `battle.shot.stopped` was refused here would play on until the tank died or left. The oldest event that
## would START something goes first — the release queued behind it ends whatever that started, so the queue
## plays out to the same final state, less a flash a flooding peer did not need. With none left the queue
## holds only releases, of at most two kinds (a stop, an aim edge to false), so in a queue that is full one
## of them is repeated later on; the oldest such copy goes, and its later twin does the same thing. True
## when a slot was freed.
func _evict_for_release() -> bool:
	for index: int in _replays.size():
		if _starts_something(_replays[index]):
			_replays.remove_at(index)
			return true
	for index: int in _replays.size():
		for later: int in range(index + 1, _replays.size()):
			if _replays[later].kind == _replays[index].kind:
				_replays.remove_at(index)
				return true
	return false


## True for a queued event that would start something (a shot or a press, a charge, an aim edge to true) rather
## than end it.
static func _starts_something(event: ReplayEvent) -> bool:
	return event.kind == ReplayKind.SHOT or event.kind == ReplayKind.CHARGE \
		or (event.kind == ReplayKind.AIM and event.aiming) \
		or (event.kind == ReplayKind.LOCK and event.target != null)


## The last recovery of a release that never came (docs/WEAPONS_SPEC.md §2.13). A replayed press ends on
## `battle.shot.stopped`, on a death ([method PlayerTank.apply_death] releases the weapon and stops its
## effects), on a respawn ([method Weapon.reset]) and when the tank is freed because its player left — the
## original's own three (`stopFire`, `disable`, `destroy`: client-to-original RemoteFlamethrower.as:66-69,
## :47-50, :29-32). A shooter's gauge letting go on its own — firebird's overheat, freeze's empty pool,
## isida's spent charge — is a `battle.shot.stopped` too, because the shooter sends the release for it
## exactly as the original does (`deactivateWeapon(time, true)` → `stopFireCommand`, client-main
## FlamethrowerModel.as:152-156, :240-250; [signal Weapon.released_by_weapon]); the copy's own gauge
## only agrees with the shooter's when it has seen every burst since both were full. The server relays a
## release reliably (an awaited broadcast, not the pose stream's skip-if-busy relay) and this class never
## refuses one to its queue bound ([method _evict_for_release]).
##
## What is left is an owner who has stopped saying anything at all — a client that froze or lost its
## socket before the server noticed — while the press is still held here. Once the pose stream has been
## silent for [constant HELD_REPLAY_SILENCE_MS] the press and a replayed aim are let go. The stream carries
## no fire bit (docs/PROTOCOL.md "battle.tank.state"), so a stop lost while the owner keeps streaming
## cannot be seen, and is not guessed at: as in the original, the burst then runs until the next of the
## ends above.
func _release_if_owner_silent(now_ms: float) -> void:
	if _weapon == null or not is_instance_valid(_weapon):
		return
	var held: bool = _weapon.is_trigger_pressed()
	var aimed: bool = _is_aim_replayed()
	if not held and not aimed:
		return
	if _last_snapshot != null and now_ms - float(_last_snapshot.arrival_ms) <= HELD_REPLAY_SILENCE_MS:
		return
	if held:
		replay_stop()
	if aimed:
		replay_aim(false)


## True once a snapshot has arrived: the tank is shown, on its collision layer, and following the
## stream.
func has_pose() -> bool:
	return _has_pose


## The newest snapshot accepted, or null before the first.
func get_last_snapshot() -> TankSnapshot:
	return _last_snapshot


## The buffer this tank follows — what [BattleScreen] hands to the tank that replaces this one, and what
## tools read to know what pose the body should be at.
func get_pose_buffer() -> TankSnapshotBuffer:
	return _buffer


## The physics clock this tank plays its stream on, handed on with the buffer.
func get_step_clock() -> PhysicsStepClock:
	return _clock


## The receiver-clock time (milliseconds) the LATEST physics step is aimed at, NAN before the tank has
## followed a stream. Once that step has run, the physics server holds the pose the buffer gives at
## exactly this time — the written pose plus one step of the written velocity — which is what a weapon
## ray hits and what tools/remote_tank_check.gd measures. (The NODE's transform is one step behind it,
## as it is for every rigid body: it holds the pose the callback wrote, i.e. the buffer at this time
## minus one step.)
func get_step_clock_ms() -> float:
	return _step_clock_ms


## The player id every combat message names this tank by ("" only on a tank built without one).
func get_player_id() -> String:
	return _player_id


## "red", "blue", or "" in a mode with no teams.
func get_team() -> String:
	return _team


# --- Tank-versus-tank contact (docs/PHYSICS_SPEC.md "Tank-versus-tank contact") -----------------------------------
#
# The local tank's contact pass (PlayerTank._detect_tank_contacts and its two phases) reads this tank's boxes and hands
# back what it did to it; the shadow those reactions build is blended back toward the stream by every packet (push_snapshot).


## The player id — what `battle.tank.separate` names this tank by.
func get_contact_id() -> String:
	return _player_id


## The local tank whose contact pass this tank takes part in ([method PlayerTank.set_contact_tanks] hands itself over):
## what a silence of this tank's stream is judged against ([method _update_contact_continuation]).
func set_contact_local(tank: PlayerTank) -> void:
	_contact_local = tank


## True while a contact may push this tank: its owner is still answering, or its silence is being carried on. A tank at
## rest says nothing but its keepalive ([constant TankStateSender.KEEPALIVE_MS]), so silence alone is not the test. A
## tank whose newest state has it MOVING and whose stream falls silent is carried on under its last control bits
## ([method _update_contact_continuation]) — the reference's locally simulated body — and stays pushable while that
## lasts. Otherwise: a stream silent past [constant TankSnapshotBuffer.MAX_GAP_MS] is broken, and a PUSH must be
## answered: once the local tank has shadowed this one, its owner — who sees the same contact — moves it and streams
## again within a round trip, so a shadow no packet has followed for [constant CONTACT_ANSWER_MS] means the owner has
## gone quiet. Either makes the tank as firm as the map, at rest, until the stream answers: nothing would pull a shadow
## pushed on meanwhile back, and the local tank would drive on into where the tank really is. ASSUMPTION (the reference's
## remote body stays pushable and is pulled back by the packets after the silence).
func is_contact_movable() -> bool:
	if _buffer.is_empty() or _last_snapshot == null:
		return false
	var overrun: float = _buffer.newest_overrun_ms(_physics_clock_ms(Engine.get_physics_frames()) - _physics_step_ms())
	if overrun > TankSnapshotBuffer.MAX_GAP_MS:
		return false
	if _contact_continuing:
		return true
	if not _has_contact_shadow():
		return true
	var answered_ms: float = maxf(_contact_shadow_since_ms, float(_last_snapshot.arrival_ms))
	return float(Time.get_ticks_msec()) - answered_ms <= CONTACT_ANSWER_MS


## The base's broad phase, and also round the newest state: the present pose runs up to
## [constant TankSnapshotBuffer.EXTRAPOLATION_CAP_MS] of its velocity ahead of it.
func contact_near(point: Vector3, reach: float) -> bool:
	if super(point, reach):
		return true
	var last: TankSnapshot = _buffer.newest()
	if last == null:
		return false
	var lead: float = reach + last.linear_velocity.length() * TankSnapshotBuffer.EXTRAPOLATION_CAP_MS * 0.001
	return (last.origin + _contact_offset).distance_squared_to(point) <= lead * lead


## The boxes the local tank's contact pass tests in physics tick [param tick] ([member contact_poses]): the DRAWN pose and
## the PRESENT one ([method TankSnapshotBuffer.sample_present]), each at the step clock minus one step — where the body
## stands when the step begins, as the local tank's own box is — and each carrying the contact shadow. Built once per
## tick; the array and its bodies belong to this tank.
func get_contact_bodies(tick: int) -> Array[TankContact.Body]:
	if tick == _contact_bodies_tick:
		return _contact_bodies
	_contact_bodies_tick = tick
	_contact_bodies.clear()
	_advance_contact_shadow(tick)
	var hull: Vector3 = get_hull_size()
	if _buffer.is_empty():
		# Placed by the server with no state of its own yet: where the body stands.
		_contact_body_drawn.fill(global_transform, hull, Vector3.ZERO, Vector3.ZERO, mass, inertia, center_of_mass)
		_contact_bodies.append(_contact_body_drawn)
		return _contact_bodies
	var at_ms: float = _physics_clock_ms(tick) - _physics_step_ms()
	var has_present: bool = _buffer.sample_present(at_ms, _contact_present_sample)
	if contact_poses != ContactPoses.PRESENT and _buffer.sample(at_ms, _contact_drawn_sample):
		# The drawn pose moves as the tank moves NOW: its own spline velocity is a render delay old, and a tank that has
		# meanwhile stopped against this one would otherwise still ram it from the past (measured:
		# tools/tank_contact_check.gd head-on, a 2.2 m/s rebound).
		if has_present and contact_poses == ContactPoses.BOTH:
			_contact_drawn_sample.linear_velocity = _contact_present_sample.linear_velocity
			_contact_drawn_sample.angular_velocity = _contact_present_sample.angular_velocity
		if _ride_step(tick):
			# A tank drawn on its carrier (docs/RSC_PORT_SPEC.md §6.2 R6) is collided with where it is drawn, as every
			# drawn pose is. The present pose below stays the owner's world pose: that is where its authoritative body is.
			_contact_body_drawn.fill(_ride_pose, hull, _contact_drawn_sample.linear_velocity + _contact_velocity,
				_contact_drawn_sample.angular_velocity, mass, inertia, center_of_mass)
		else:
			_fill_contact_body(_contact_body_drawn, _contact_drawn_sample, hull, _contact_render_offset(at_ms))
		_contact_bodies.append(_contact_body_drawn)
	if contact_poses != ContactPoses.DRAWN and has_present:
		_fill_contact_body(_contact_body_present, _contact_present_sample, hull, _contact_offset)
		_contact_bodies.append(_contact_body_present)
	return _contact_bodies


## The box the local tank's WHEELS stand on in physics tick [param tick] (docs/RSC_PORT_SPEC.md §6.2 R1): the pose this
## tank is DRAWN at — the stream sampled at the step clock minus one step, as [method get_contact_bodies] does, so it is
## where the body stands when the local tank's step begins — with that sample's OWN velocities plus the contact shadow's,
## so the surface a rider stands on moves exactly as the hull the player sees under it. Not the drawn body of
## [method get_contact_bodies], whose velocity BOTH mode replaces with the present one: a rider on it would slide along
## the drawn hull whenever the carrier speeds up or slows down. ASSUMPTION A-13 (RSC draws what it simulates and has no
## such choice; spec §6.1 item 8). A tank that itself rides another (spec §6.2 R6) offers the pose it is drawn at ON its
## carrier, with the velocities its body is given ([method _ride_step]) — the hull the player sees, for a third tank on
## top of it as for the first. Built once per tick; the body belongs to this tank.
func get_support_body(tick: int) -> TankContact.Body:
	if tick == _support_body_tick:
		return _support_body
	_support_body_tick = tick
	_advance_contact_shadow(tick)
	var hull: Vector3 = get_hull_size()
	if _buffer.is_empty():
		_support_body.fill(global_transform, hull, Vector3.ZERO, Vector3.ZERO, mass, inertia, center_of_mass)
		return _support_body
	if _ride_step(tick):
		_support_body.fill(_ride_pose, hull, _ride_linear, _ride_angular, mass, inertia, center_of_mass)
		return _support_body
	var at_ms: float = _physics_clock_ms(tick) - _physics_step_ms()
	if not _buffer.sample(at_ms, _support_sample):
		_support_body.fill(global_transform, hull, Vector3.ZERO, Vector3.ZERO, mass, inertia, center_of_mass)
		return _support_body
	_support_body.fill(Transform3D(Basis(_support_sample.orientation), _support_sample.origin + _contact_render_offset(at_ms)),
		hull, _support_sample.linear_velocity + _contact_velocity, _support_sample.angular_velocity, mass, inertia,
		center_of_mass)
	return _support_body


## What the local tank's contact pass did to this tank — a change of velocity and a displacement — added to the contact
## shadow, horizontally, the offset held within [method _contact_offset_limit] of the stream. The vertical part is
## dropped (ASSUMPTION A-14, docs/RSC_PORT_SPEC.md §6.2 R4): a tank landing on or lying on this one is resolved along the
## vertical by its owner's own pass on the owner's own tank, whose vertical is its own suspension.
func receive_contact_reaction(delta_velocity: Vector3, displacement: Vector3, toward: Vector3 = Vector3.ZERO) -> void:
	if not is_contact_movable():
		return
	if not _has_contact_shadow():
		_contact_shadow_since_ms = float(Time.get_ticks_msec())
	_contact_fed_tick = Engine.get_physics_frames()
	if toward != Vector3.ZERO:
		_contact_toward = Vector3(toward.x, 0.0, toward.z).normalized()
		_contact_toward_tick = Engine.get_physics_frames()
	_contact_velocity += Vector3(delta_velocity.x, 0.0, delta_velocity.z)
	_contact_offset = (_contact_offset + Vector3(displacement.x, 0.0, displacement.z)).limit_length(_contact_offset_limit())


## The owner's drive during a step of [param dt] seconds of a contact: the throttle its newest state carries, along the
## hull's forward axis, at the hull's own acceleration ([method PlayerTank._apply_drive]). The reference's remote body
## is driven by its control bits (client-to-original TankModel.as:543-562, setChassisState … control), so two tanks
## pressing into each other both keep pressing in either client's world, and neither sees the other give way for
## nothing. Only inside a contact: out of one the stream already carries what the drive does. ASSUMPTION: the hull's
## acceleration stands in for the drive (no traction term, no speed taper; the full [method _owner_drive_rate] was
## measured too — tools/tank_contact_check.gd three-tank cluster, 3.05 sign flips a second against 2.04 — and is not used).
func contact_drive_velocity(dt: float) -> Vector3:
	# A silent tank carried on already has its drive in the shadow's own chassis ([method _advance_contact_shadow]).
	if _last_snapshot == null or _last_snapshot.throttle == 0 or _contact_continuing:
		return Vector3.ZERO
	var forward: Vector3 = -global_basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.000001:
		return Vector3.ZERO
	var drive: Vector3 = forward.normalized() * float(_last_snapshot.throttle)
	# A tank its owner reports MOVING the way it drives already shows what its drive does, in the stream; only one held up
	# (a pressing contest, a tank pushing against this one) has a drive the stream cannot show.
	if _last_snapshot.linear_velocity.dot(drive) > CONTACT_STALL_SPEED:
		return Vector3.ZERO
	return drive * (_acceleration * dt)


## The map holds this tank against [param direction] (the local tank's pass found it backed by a wall that way): the
## part of the shadow's velocity that would carry it into the map is dropped — the reference's remote body would stop
## against the wall itself. With [param with_offset] the part of the shadow's displacement that way goes too
## ([method PlayerTank._add_contact_partner]): the owner's own tank stands against the same wall, so no push can have
## moved it there, and RSC's remote body would be pushed back out of the map by its own contacts
## (`AS/obfuscation/kyre/TanksCollisionDetector.as:141-165`). A silence carried on keeps its travel (it holds only the
## velocity, [method _advance_contact_shadow]).
func hold_contact_shadow(direction: Vector3, with_offset: bool = false) -> void:
	var into: float = _contact_velocity.dot(direction)
	if into > 0.0:
		_contact_velocity -= direction * into
	if with_offset and not _contact_continuing:
		var pushed: float = _contact_offset.dot(direction)
		if pushed > 0.0:
			_contact_offset -= direction * pushed


## The contact shadow's offset from the stream, world metres (tools).
func get_contact_shadow_offset() -> Vector3:
	return _contact_offset


## The contact shadow's velocity on top of the stream's, m/s (tools).
func get_contact_shadow_velocity() -> Vector3:
	return _contact_velocity


## True while a silence of this tank's stream is being carried on by the shadow ([method _update_contact_continuation]) (tools).
func is_contact_continuing() -> bool:
	return _contact_continuing


## How far past its stamp the newest state is at the contact bodies' instant of the latest step, ms (tools).
func get_contact_overrun_ms() -> float:
	return _buffer.newest_overrun_ms(_contact_sample_ms()) if not is_nan(_step_clock_ms) else 0.0


## The shadow's pose moved on to physics tick [param tick] by its own velocity — once per tick, whichever of this tank's
## callback and the local tank's contact pass asks first. A silent stream stops it where it is (see
## [method is_contact_movable]).
func _advance_contact_shadow(tick: int) -> void:
	var elapsed: int = tick - _contact_shadow_tick
	_contact_shadow_tick = tick
	if elapsed <= 0:
		return
	_update_contact_continuation(tick)
	if _contact_continuing:
		_contact_fed_tick = tick
	if not _has_contact_shadow():
		return
	if not is_contact_movable():
		_contact_velocity = Vector3.ZERO
		return
	var seconds: float = float(mini(elapsed, CONTACT_MAX_ADVANCE_TICKS)) / float(maxi(Engine.physics_ticks_per_second, 1))
	if _contact_continuing and _contact_velocity.length_squared() > 0.000001:
		# A tank carried on stops at the map as its owner's would (the reference's body collides with it): the part of
		# the velocity into a wall the box cannot move along is dropped, with the probe of the contact pass.
		var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state if is_inside_tree() else null
		if space != null and _buffer.sample_present(_physics_clock_ms(tick) - _physics_step_ms(), _contact_present_sample):
			_fill_contact_body(_contact_continue_body, _contact_present_sample, get_hull_size(), _contact_offset)
			var heading: Vector3 = _contact_velocity.normalized()
			if _contact_backed(space, _contact_continue_body, heading):
				hold_contact_shadow(heading)
	_contact_offset = (_contact_offset + _contact_velocity * seconds).limit_length(_contact_offset_limit())
	# The tank's own chassis pulls its body back to the speed its owner drives it at: along the tracks at the hull's
	# acceleration (its drive, or with no throttle its brake — PlayerTank._apply_drive coasts at the same rate), across
	# them at its side grip (PlayerTank._apply_lateral_grip). The reference simulates a remote tank with its own chassis
	# and control bits (client-to-original TankModel.as:543-562, setChassisState … control), so a pushed remote body resists
	# and recovers by these; a shadow with no chassis would be a free block that a push slides away for nothing, each packet
	# then pulling it back into the tank that pushed it. ASSUMPTION: the two hull rates stand in for the whole chassis (the
	# reverse acceleration of a tank pushed back against its throttle was measured too — tools/tank_contact_check.gd
	# head-on, two hunters pressing: 0.12 m of settled overlap against 0.09 m — and is not used). While a silence is carried
	# on there is no stream to recover toward: the shadow is the whole motion, and the owner's drive moves it
	# ([method _owner_drive_rate]) toward the speed its last throttle asks for — the hull's cap, or the speed it was
	# reported at if that was more (a nitro) — as the reference's body under the same control bits.
	var forward: Vector3 = -global_basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.000001 else Vector3.FORWARD
	var side: Vector3 = Vector3(-forward.z, 0.0, forward.x)
	var along_speed: float = _contact_velocity.dot(forward)
	var target_along: float = 0.0
	var along_rate: float = _acceleration
	if _contact_continuing and _last_snapshot != null:
		along_rate = _owner_drive_rate(along_speed, forward)
		if _last_snapshot.throttle != 0:
			var reported: float = absf(Vector3(_last_snapshot.linear_velocity.x, 0.0, _last_snapshot.linear_velocity.z).dot(forward))
			target_along = float(signi(_last_snapshot.throttle)) * maxf(get_speed_cap(), reported)
	var along: float = move_toward(along_speed, target_along, along_rate * seconds)
	var across: float = move_toward(_contact_velocity.dot(side), 0.0, _side_acceleration * seconds)
	_contact_velocity = forward * along + side * across


## The rate, m/s², at which a silence carried on ([method _advance_contact_shadow]) drives the tank along its tracks at
## [param along_speed]: what [method PlayerTank._apply_drive] gives its owner under its last throttle on ten grounded wheels — the hull's
## acceleration (its reverse acceleration against the direction of travel), times the traction formula's 1.21, tapered
## by `1 − speed / cap` while speeding up — so the tank it presses against in this world pushes exactly as hard as that
## tank's own client does, and neither side of a pressing contest creeps into the other (measured with
## tools/tank_contact_check.gd: with the hull's bare acceleration, 21 % short, two hunters head-on through a 3.5 s
## blackout drove right through each other). Without throttle it coasts at the hull's acceleration, as the owner's does.
## ASSUMPTION: all ten wheels on flat ground, and no minimum acceleration near the cap.
func _owner_drive_rate(along_speed: float, forward: Vector3) -> float:
	var traction: float = (float(WHEEL_COUNT) + TRACTION_TERM * (TRACTION_REFERENCE - float(WHEEL_COUNT))) / TRACTION_DIVISOR
	var throttle: float = float(signi(_last_snapshot.throttle))
	if throttle == 0.0:
		return _acceleration * traction
	if along_speed * throttle < 0.0:
		return _reverse_acceleration * traction
	var reported: float = absf(Vector3(_last_snapshot.linear_velocity.x, 0.0, _last_snapshot.linear_velocity.z).dot(forward))
	var cap: float = maxf(get_speed_cap(), reported)
	var taper: float = clampf(1.0 - absf(along_speed) / cap, 0.0, 1.0) if cap > 0.0 else 0.0
	return _acceleration * traction * taper


## The silence of a MOVING tank (docs/PHYSICS_SPEC.md "Tank-versus-tank contact"): once its newest state is more than
## [constant TankSnapshotBuffer.EXTRAPOLATION_CAP_MS] old, the stream holds it at rest, and a tank that is still driving
## would be left standing where it was a quarter of a second after the link went — the local tank would drive into where
## it really is (measured: tools/tank_contact_check.gd head-on with a blackout on the way in, the two tanks drove right
## through each other). The reference keeps simulating a remote body under its last control bits (client-to-original
## TankModel.as:543-562), so this carries the tank on: at the hold, its reported horizontal velocity moves into the shadow,
## whose chassis then keeps it going ([method _advance_contact_shadow]), pushable by a contact and stopped by the map, and
## drawn where it is. The packets after the silence blend it back ([method _blend_contact_shadow]); past
## [constant TankSnapshotBuffer.MAX_GAP_MS] the stream is broken and the tank is held where the continuation left it.
## A tank at rest (a keepalive stream) is never carried on, and neither is one whose path cannot meet the local tank's
## ([method _continuation_meets_local]): every other tank keeps the stream's own hold, so a network stall changes how a
## tank far from any contact is drawn not at all. Judged once per silence, the moment the stream holds, so a
## continuation always starts from where the stream stopped the tank. ASSUMPTION: no steering — it carries on along its
## heading, and horizontally (a slope is not followed).
func _update_contact_continuation(tick: int) -> void:
	if not _contact_continuing and _physics_clock_ms(tick) - _physics_step_ms() <= _contact_fresh_until_ms:
		return
	# Only a tank that takes part in contacts: a phantom keeps the stream's own hold.
	if not is_solid_tank():
		_contact_continuing = false
		return
	var newest: TankSnapshot = _buffer.newest()
	var overrun: float = _buffer.newest_overrun_ms(_physics_clock_ms(tick) - _physics_step_ms()) if newest != null else 0.0
	if newest == null or overrun <= TankSnapshotBuffer.EXTRAPOLATION_CAP_MS:
		_contact_continuing = false
		_contact_silence_judged = false
		return
	# Past MAX_GAP_MS a continuation stays where it got to ([method is_contact_movable] stops it) until the stream answers;
	# none starts on a stream already that silent.
	if _contact_continuing or _contact_silence_judged or overrun > TankSnapshotBuffer.MAX_GAP_MS:
		return
	_contact_silence_judged = true
	var flat: Vector3 = Vector3(newest.linear_velocity.x, 0.0, newest.linear_velocity.z)
	if flat.length() <= CONTACT_MOVING_SPEED or not contact_continuation or not _continuation_meets_local(newest, flat):
		return
	if not _has_contact_shadow():
		_contact_shadow_since_ms = float(Time.get_ticks_msec())
	_contact_continuing = true
	_contact_continue_velocity = flat
	_contact_velocity += flat


## True when this tank, carried straight on at [param flat] from where the stream holds [param newest], comes within
## contact reach of the local tank ([method set_contact_local]) carried straight on at its own velocity, before the
## stream counts as broken: the closest approach of the two paths over the window, against both footprint radii plus
## [constant CONTINUATION_REACH_M]. False with no local tank, or one that takes part in no contact.
func _continuation_meets_local(newest: TankSnapshot, flat: Vector3) -> bool:
	if _contact_local == null or not is_instance_valid(_contact_local) or not _contact_local.is_solid_tank():
		return false
	var apart: Vector3 = newest.origin + flat * (TankSnapshotBuffer.EXTRAPOLATION_CAP_MS * 0.001) + _contact_offset \
		- _contact_local.global_position
	var closing: Vector3 = flat - _contact_local.linear_velocity
	apart.y = 0.0
	closing.y = 0.0
	var window: float = (TankSnapshotBuffer.MAX_GAP_MS - TankSnapshotBuffer.EXTRAPOLATION_CAP_MS) * 0.001
	var when: float = 0.0
	if closing.length_squared() > 0.000001:
		when = clampf(-apart.dot(closing) / closing.length_squared(), 0.0, window)
	var reach: float = get_footprint_radius() + _contact_local.get_footprint_radius() + CONTINUATION_REACH_M
	return (apart + closing * when).length_squared() <= reach * reach


## The shadow offset the DRAWN pose carries at the sample instant [param at_ms]: the whole of it, less — while a silence is
## carried on — the travel the drawn pose still makes by itself. The drawn pose runs [constant
## TankSnapshotBuffer.RENDER_DELAY_MS] behind the present one and holds that much later, so without this it would move
## twice as fast for a render delay and then draw the tank where it will be, not where it was.
func _contact_render_offset(at_ms: float) -> Vector3:
	if not _contact_continuing:
		return _contact_offset
	var owed: float = clampf(_buffer.newest_overrun_ms(at_ms) - TankSnapshotBuffer.EXTRAPOLATION_CAP_MS, 0.0,
		TankSnapshotBuffer.RENDER_DELAY_MS)
	return _contact_offset - _contact_continue_velocity * (owed * 0.001)


## How far the shadow may take the tank from its stream: [constant CONTACT_SHADOW_MAX_OFFSET_M], and while a silence is
## carried on, also as far as the tank can drive until the stream counts as broken.
func _contact_offset_limit() -> float:
	if not _contact_continuing:
		return CONTACT_SHADOW_MAX_OFFSET_M
	return CONTACT_SHADOW_MAX_OFFSET_M + maxf(get_speed_cap(), _contact_continue_velocity.length()) \
		* (TankSnapshotBuffer.MAX_GAP_MS - TankSnapshotBuffer.EXTRAPOLATION_CAP_MS) * 0.001


## The reference's per-packet blend (client-to-original TankModel.as:577-591: position, velocity and orientation of the
## local body moved [constant TankContact.SHADOW_BLEND] of the way to the packet's), on the shadow: the shadowed present
## pose as it stood before the packet — [param before_origin] / [param before_velocity] plus the shadow — is moved halfway
## to the present pose the packet gives, and the shadow becomes what is left of the difference. When the packet only
## confirms what the stream already said, that halves the shadow; when the owner has meanwhile resolved the contact on
## its own tank (it stopped, or it gave way), the packet carries that and the shadow shrinks by exactly as much, so a
## push is never counted twice. Horizontal only (the class comment); the orientation is not shadowed. ASSUMPTION: the
## blend is taken against the present pose, the one the reference's local body corresponds to.
func _blend_contact_shadow(before_origin: Vector3, before_velocity: Vector3) -> void:
	if not _buffer.sample_present(_contact_sample_ms(), _contact_present_sample):
		_clear_contact_shadow()
		return
	var keep: float = 1.0 - TankContact.SHADOW_BLEND
	# What is left once nothing has fed the shadow for a while — no contact, no silence carried on — is the stream's own
	# prediction error, which the difference below keeps re-absorbing: a tank that turns never lets it reach zero, and it
	# would be drawn off its stream, and cost a shadow's upkeep every step, for good (measured: tools/perf_battle.gd, 31
	# remote tanks circling, every one still shadowed long after the map load's stall, +20 % frame time). Such a remnant
	# is only halved. ASSUMPTION: the reference's body carries its whole blend for ever; it has no shadow to retire.
	if Engine.get_physics_frames() - _contact_fed_tick > CONTACT_RECENT_TICKS:
		_contact_offset *= keep
		_contact_velocity *= keep
		if _contact_offset.length_squared() < 0.000001 and _contact_velocity.length_squared() < 0.000001:
			_clear_contact_shadow()
		return
	var offset: Vector3 = (before_origin + _contact_offset - _contact_present_sample.origin) * keep
	var velocity: Vector3 = (before_velocity + _contact_velocity - _contact_present_sample.linear_velocity) * keep
	velocity.y = 0.0
	# While the tank is in contact with the local one, a packet that still describes it driving INTO the local tank — sent
	# before its owner saw the contact, i.e. a path latency stale — does not bring that approach back: the tank's own
	# answer to the contact is on its way. The reference's blend would (it pulls the local body toward the stale state
	# too), and at 150 ms each way that shoved two hunters meeting head-on apart at 5.2 m/s (tools/tank_contact_check.gd
	# head-on, --latency-ms=150). ASSUMPTION: a guard on the blend, not a number of the reference.
	if Engine.get_physics_frames() - _contact_toward_tick <= CONTACT_RECENT_TICKS:
		var approach_before: float = maxf((before_velocity + _contact_velocity).dot(_contact_toward), 0.0)
		var approach_after: float = (_contact_present_sample.linear_velocity + velocity).dot(_contact_toward)
		if approach_after > approach_before:
			velocity -= _contact_toward * (approach_after - approach_before)
	_contact_offset = Vector3(offset.x, 0.0, offset.z).limit_length(_contact_offset_limit())
	_contact_velocity = velocity
	# Below a millimetre and a millimetre a second there is nothing left to draw.
	if _contact_offset.length_squared() < 0.000001 and _contact_velocity.length_squared() < 0.000001:
		_clear_contact_shadow()


func _has_contact_shadow() -> bool:
	return _contact_offset != Vector3.ZERO or _contact_velocity != Vector3.ZERO


## No shadow: a snap, a respawn, a death, the tank leaving the field.
func _clear_contact_shadow() -> void:
	_contact_offset = Vector3.ZERO
	_contact_velocity = Vector3.ZERO
	_contact_continuing = false
	_contact_bodies_tick = -1
	_support_body_tick = -1


## One of [method get_contact_bodies]' boxes: [param sample]'s pose moved by [param offset] (the shadow), its velocities plus the
## shadow's, this body's mass.
func _fill_contact_body(body: TankContact.Body, sample: TankSnapshot, hull: Vector3, offset: Vector3) -> void:
	body.fill(Transform3D(Basis(sample.orientation), sample.origin + offset), hull,
		sample.linear_velocity + _contact_velocity, sample.angular_velocity, mass, inertia, center_of_mass)


## One physics step, milliseconds.
func _physics_step_ms() -> float:
	return 1000.0 / float(maxi(Engine.physics_ticks_per_second, 1))


## The instant the latest physics step sampled its contact bodies at — its clock less one step, as
## [method get_contact_bodies] — so a packet's blend compares the poses the contact pass saw.
func _contact_sample_ms() -> float:
	return _step_clock_ms - _physics_step_ms()


## The step clock of physics tick [param tick] ([PhysicsStepClock]), read from the wall clock once per tick and shared by
## this tank's own callback and the local tank's contact pass, so both sample the stream at the same instant.
func _physics_clock_ms(tick: int) -> float:
	if tick != _contact_clock_tick:
		_contact_clock_tick = tick
		_contact_clock_value_ms = _clock.at_tick(tick, float(Time.get_ticks_usec()) * 0.001)
	return _contact_clock_value_ms


# --- The carrier frame (docs/RSC_PORT_SPEC.md §6.2 R6, owner decision O-C4; docs/PROTOCOL.md "carrier") -------------------
#
# A tank that rides another is two streams on this client, its own and its carrier's, each drawn its own delay behind
# its owner — and the rider's own client stands it on its DRAWN copy of the carrier, a third delay. Drawn by its world
# pose a rider therefore trails its carrier by the carrier's travel over those delays: 0.6 m at 5 m/s with no latency,
# 1.2 m at 120 ms (measured, tools/tank_contact_check.gd ride_straight). So the owner also streams where it stands ON
# the carrier ([method PlayerTank.write_carrier_state]), and this client draws it there: the carrier's drawn pose × the
# pose on it. NOT RSC — its remote tanks are simulated bodies that stand on a carrier by their own suspension rays
# (`AS/alternativa/tanks/models/tank/TankModel.as:393-416`, corrected by half toward each packet, `:872-892`), which is
# exactly why a rider looks attached there; this is the pose-stream design's way to the same picture (spec §6.1 item 8).


## The frame a tank that rides this one is drawn in: the pose THIS tank is drawn at this tick, with the velocities its
## body is given — [method get_support_body], the same box a local rider's wheels stand on.
func get_carrier_frame(tick: int) -> TankContact.Body:
	return get_support_body(tick)


## The tank [param carrier_name] is on this client, when this tank may be drawn on it: known ([member carrier_lookup]),
## solid and placed ([method PlayerTank.is_carrier_ready]: alive, or a standing wreck — owner decision r5) and not this
## tank itself. Null otherwise — an empty name, a player this client has no tank for, a phantom, a removed corpse — and
## the tank is drawn by its world pose (spec §6.2 R6: "falling back to the absolute stream when the carrier is unknown,
## dead, or the field is absent"; dead there means the corpse is gone).
func _resolve_carrier(carrier_name: String) -> PlayerTank:
	if carrier_name.is_empty() or not carrier_frames or not carrier_lookup.is_valid():
		return null
	var found: Variant = carrier_lookup.call(carrier_name)
	if not is_instance_valid(found):
		return null
	var tank: PlayerTank = found as PlayerTank
	if tank == null or tank == self or not tank.is_carrier_ready():
		return null
	return tank


## One physics tick of the carrier frame, worked out once per tick (whichever asks first: this tank's own callback, a
## tank that stands on this one, the local tank's contact pass). True when this tank is to be written off its world pose
## this step — at [member _ride_pose], moving at [member _ride_linear] / [member _ride_angular] — false when the world
## pose stands, which is every tank that rides nothing.
##
## [b]The pose.[/b] With the stream sampled at the step's start `t0` and its end `t1` (the step clock less one step, and
## the step clock — the two instants [method _integrate_forces] works between) and the carrier's frame `C` at both
## ([method PlayerTank.get_carrier_frame] for where it stands as the step begins; that pose carried on by its own
## velocities for where the engine will put it, [method _advanced_pose]):
##   on the carrier:  `C(t) × relative(t)`, the relative pose interpolated in the carrier's frame ([TankSnapshotBuffer]);
##   in the world:    the stream's world pose, as ever.
## What is kept is the DIFFERENCE between the two — an offset and a turn on top of the world pose — so the contact
## shadow, which moves the world pose, moves the tank on its carrier too.
##
## [b]Changing frames.[/b] The two poses differ by the carrier's travel over the streams' delays, so a tank that mounts
## a carrier, leaves it, changes carriers or loses it (the carrier dies, or leaves) would jump by that much. Instead
## the difference between what was drawn and the new frame's pose at that moment is kept as a residual and eased out
## linearly over [constant CARRIER_BLEND_MS]: the drawn pose is continuous through every change, and exact on the
## carrier once the residual is gone. ASSUMPTION (see the constant).
##
## [b]The bound.[/b] A pose on a carrier farther from the world pose than [method _carrier_reach] allows at the
## carrier's speed is not drawn (the two constants say why).
##
## [b]The velocities[/b] are the ones that carry the body from the pose at `t0` to the pose at `t1` under the engine's
## own integration — the centre of mass moved by the linear velocity, the body turned about it by the angular one
## (GodotPhysics3D `GodotBody3D::integrate_velocities`; [method _integrate_forces] relies on the same, measured by
## tools/remote_tank_check.gd) — so the step lands on the carrier where the carrier lands. The treads run against the
## carrier's surface under each track, not against the world (`AS/alternativa/tanks/battle/objects/tank/tankskin/
## TracksAnimator.as:77-87`, as [method PlayerTank._advance_tracks] does for a local rider): a tank idling on a moving
## carrier shows still tracks on every screen.
func _ride_step(tick: int) -> bool:
	if not _ride_possible and not _ride_active:
		return false
	if tick == _ride_tick:
		# Also the answer inside a ring of carriers (a state naming a tank whose state names this one): the tank that
		# is asked while it is still working answers with its world pose.
		return _ride_applies
	_ride_tick = tick
	_ride_applies = false
	var step_ms: float = _physics_step_ms()
	var from_ms: float = _physics_clock_ms(tick) - step_ms
	if _buffer.is_empty() or not _buffer.sample(from_ms, _ride_from):
		_end_ride()
		return false
	var carrier: PlayerTank = _resolve_carrier(_ride_from.carrier_id)
	if carrier == null and not _ride_active:
		# Nothing to draw it on, nothing to ease out: the world pose, and no second look until a state names a carrier.
		var newest: TankSnapshot = _buffer.newest()
		_ride_possible = _ride_from.has_carrier() or (newest != null and newest.has_carrier())
		return false
	var dt: float = step_ms * 0.001
	if not _buffer.sample(from_ms + step_ms, _ride_to):
		_end_ride()
		return false
	var mode: String = ""
	var offset_from: Vector3 = Vector3.ZERO
	var turn_from: Quaternion = Quaternion.IDENTITY
	var offset_to: Vector3 = Vector3.ZERO
	var turn_to: Quaternion = Quaternion.IDENTITY
	_track_surface_left = Vector3.ZERO
	_track_surface_right = Vector3.ZERO
	var frame: TankContact.Body = carrier.get_carrier_frame(tick) if carrier != null else null
	if frame != null:
		var frame_from: Transform3D = Transform3D(frame.placement.basis.orthonormalized(), frame.placement.origin)
		var on_from: Transform3D = frame_from * Transform3D(Basis(_ride_from.carrier_orientation), _ride_from.carrier_origin)
		if on_from.origin.distance_to(_ride_from.origin) <= _carrier_reach(frame.velocity.length()):
			mode = _ride_from.carrier_id
			offset_from = on_from.origin - _ride_from.origin
			turn_from = (on_from.basis.get_rotation_quaternion() * _ride_from.orientation.inverse()).normalized()
			# The step's end: the carrier where its own velocities take it, the place on it from the stream — or, when the
			# stream leaves this carrier inside the step, the place it had, carried on (the change is next step's).
			var frame_to: Transform3D = _advanced_pose(frame_from, frame.velocity, frame.angular_velocity, frame.com, dt)
			var seat: Transform3D = Transform3D(Basis(_ride_from.carrier_orientation),
				_ride_from.carrier_origin + _ride_from.carrier_linear_velocity * dt)
			if _ride_to.carrier_id == _ride_from.carrier_id:
				seat = Transform3D(Basis(_ride_to.carrier_orientation), _ride_to.carrier_origin)
			var on_to: Transform3D = frame_to * seat
			offset_to = on_to.origin - _ride_to.origin
			turn_to = (on_to.basis.get_rotation_quaternion() * _ride_to.orientation.inverse()).normalized()
			_track_surface_left = frame.velocity + frame.angular_velocity.cross(
				on_from * Vector3(-_track_half_width, 0.0, 0.0) - frame.com)
			_track_surface_right = frame.velocity + frame.angular_velocity.cross(
				on_from * Vector3(_track_half_width, 0.0, 0.0) - frame.com)
	if mode != _ride_mode:
		# A change of frame: what was drawn until now, less the new frame's pose at this instant, is what is eased out.
		_ride_residual_offset = _ride_offset - offset_from
		_ride_residual_turn = (_ride_turn * turn_from.inverse()).normalized()
		_ride_residual = 1.0
		_ride_mode = mode
	var left_from: float = _ride_residual
	var left_to: float = maxf(left_from - step_ms / CARRIER_BLEND_MS, 0.0)
	var applied_from: Quaternion = Quaternion.IDENTITY.slerp(_ride_residual_turn, left_from) * turn_from
	var applied_to: Quaternion = Quaternion.IDENTITY.slerp(_ride_residual_turn, left_to) * turn_to
	# The contact shadow rides along, as on the world pose: where it stands now, and where its velocity takes it.
	var shadow_from: Vector3 = _contact_render_offset(from_ms)
	var shadow_to: Vector3 = _contact_render_offset(from_ms + step_ms) + _contact_velocity * dt
	_ride_pose = Transform3D(Basis((applied_from * _ride_from.orientation).normalized()),
		_ride_from.origin + shadow_from + offset_from + _ride_residual_offset * left_from)
	var pose_to: Transform3D = Transform3D(Basis((applied_to * _ride_to.orientation).normalized()),
		_ride_to.origin + shadow_to + offset_to + _ride_residual_offset * left_to)
	_ride_linear = (pose_to * center_of_mass - _ride_pose * center_of_mass) / dt
	_ride_angular = _spin_between(_ride_pose.basis, pose_to.basis, dt)
	_ride_offset = offset_to + _ride_residual_offset * left_to
	_ride_turn = applied_to
	_ride_residual = left_to
	_ride_active = not mode.is_empty() or left_to > 0.0
	if not _ride_active:
		# Back on the world pose, with nothing left to ease: the next step is the plain stream's again.
		_ride_offset = Vector3.ZERO
		_ride_turn = Quaternion.IDENTITY
	_ride_applies = true
	return true


## How far the pose on a carrier that moves at [param carrier_speed] m/s may be from the world pose and still be drawn,
## metres: [constant CARRIER_MAX_DEVIATION_M] plus [constant CARRIER_DEVIATION_SECONDS] of that speed.
static func _carrier_reach(carrier_speed: float) -> float:
	return CARRIER_MAX_DEVIATION_M + maxf(carrier_speed, 0.0) * CARRIER_DEVIATION_SECONDS


## Off every carrier frame at once, with nothing eased: a snap, a respawn, an empty stream.
func _end_ride() -> void:
	_ride_active = false
	_ride_mode = ""
	_ride_offset = Vector3.ZERO
	_ride_turn = Quaternion.IDENTITY
	_ride_residual_offset = Vector3.ZERO
	_ride_residual_turn = Quaternion.IDENTITY
	_ride_residual = 0.0
	_ride_tick = -1
	_ride_applies = false
	_track_surface_left = Vector3.ZERO
	_track_surface_right = Vector3.ZERO


## The carrier this tank is drawn on now ("" while it is drawn by its world pose) (tools).
func get_ride_carrier_id() -> String:
	return _ride_mode


## What is left of the last change of frame, 1 at the change down to 0 once the tank is exactly where its frame puts
## it (tools).
func get_ride_residual() -> float:
	return _ride_residual


## [param pose] one step of [param dt] seconds on, as the engine integrates a body that moves at [param linear] (its
## centre of mass) and turns at [param angular] about its centre of mass [param com] (world): GodotPhysics3D
## `GodotBody3D::integrate_velocities` — the rotation about the centre of mass first, then the travel.
static func _advanced_pose(pose: Transform3D, linear: Vector3, angular: Vector3, com: Vector3, dt: float) -> Transform3D:
	var moved: Transform3D = pose
	var rate: float = angular.length()
	if rate > 0.000001:
		var turn: Basis = Basis(angular / rate, rate * dt)
		moved.basis = (turn * pose.basis).orthonormalized()
		moved.origin = com + turn * (pose.origin - com)
	moved.origin += linear * dt
	return moved


## The angular velocity that turns [param from] into [param to] in [param dt] seconds, rad/s, world axes. From the
## vector part of the turn's quaternion and not its scalar part: a step's turn is a few milliradians, where `acos(w)`
## has lost every digit.
static func _spin_between(from: Basis, to: Basis, dt: float) -> Vector3:
	var turn: Quaternion = (to * from.inverse()).get_rotation_quaternion()
	if turn.w < 0.0:
		turn = -turn
	var axis: Vector3 = Vector3(turn.x, turn.y, turn.z)
	var sine: float = axis.length()
	if sine < 0.000000001 or dt <= 0.0:
		return Vector3.ZERO
	return axis * (2.0 * atan2(sine, turn.w) / (sine * dt))


# --- User titles (docs/SUPPLIES_SPEC.md §4.3, §5.3; owner request of 2026-09-24: TankiVerse parity) ------------------

## Where this tank's user title (name, rank, effect row, an ally's health bar) is anchored: the reference's `updateSkin`
## (Tank.as:1091-1096) takes the turret mesh's origin — the hull's turret mount, `turretMesh.matrix.transformVectors`
## of (0, 0, 0) — and lifts it 2 m for every tank but the local one. Here the DRAWN %TurretRoot (the interpolated pose,
## so the title never judders against the renderer); the title's bottom edge sits on this point (UserTitle originY 1).
func get_title_anchor() -> Vector3:
	return get_turret_transform_interpolated().origin + Vector3.UP * TITLE_HEIGHT_OVER_TURRET_METRES


## The points the reference tests for a title's line of sight (`DefaultUserTitlesRender.isTankInvisible`, :77-101: a tank
## is titled when any of them is seen from the camera past the static map). The six `visibilityPoints` of Tank.as:1343,
## :1368-1373, all on the body-centre plane: (±sizeX, sizeY, 0), (±sizeX, 0, 0), (±sizeX, −sizeY, 0), sizeX / sizeY the
## hull's half width / half length (`hs = dimensions × 0.5`, :1322-1325), moved by the body's matrix and position
## (`isTankPointVisible`, :93-100). The body centre here is half the hull height over the tank's origin (the box stands
## on it, PlayerTank._apply_mass_properties); interpolated pose, world metres.
func get_visibility_points() -> PackedVector3Array:
	var placement: Transform3D = get_global_transform_interpolated()
	var hull_size: Vector3 = get_hull_size()
	var half_x: float = hull_size.x * 0.5
	var half_z: float = hull_size.z * 0.5
	var centre_y: float = hull_size.y * 0.5
	if _title_visibility_points.size() != 6:
		_title_visibility_points.resize(6)
	_title_visibility_points[0] = placement * Vector3(-half_x, centre_y, -half_z)
	_title_visibility_points[1] = placement * Vector3(half_x, centre_y, -half_z)
	_title_visibility_points[2] = placement * Vector3(-half_x, centre_y, 0.0)
	_title_visibility_points[3] = placement * Vector3(half_x, centre_y, 0.0)
	_title_visibility_points[4] = placement * Vector3(-half_x, centre_y, half_z)
	_title_visibility_points[5] = placement * Vector3(half_x, centre_y, half_z)
	return _title_visibility_points


## Puts the tank on [param team] — at build time, and again whenever the roster re-publishes a
## player on the other side. The member and the meta are written together, so the two can never
## disagree and the auto-aim follows at once. An empty team REMOVES the meta rather than storing "":
## [method WeaponTargetSystem._priority] tests `has_meta` first, and an empty string there would read
## as "a team called nothing" to any future consumer.
func set_team(team: String) -> void:
	_team = team
	if team.is_empty():
		if has_meta(TEAM_META):
			remove_meta(TEAM_META)
		return
	set_meta(TEAM_META, team)
