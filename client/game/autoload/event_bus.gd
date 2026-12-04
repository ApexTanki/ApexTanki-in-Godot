extends Node

## EventBus — global signal hub. Signals only, no logic (docs/ARCHITECTURE.md).
## Producers emit here; consumers connect here. Nobody references the other side directly.

## Current UI locale changed ("en" | "ru").
signal locale_changed(locale: String)
## Session obtained (true) or cleared (false).
signal auth_state_changed(is_authenticated: bool)
## PlayerProfile (PROTOCOL.md) replaced.
signal profile_updated(profile: Dictionary)
## Server "profile.rank.up" (PROTOCOL.md), sent to the player alone right after the matching profile.updated: the raw
## payload `{ player, rankBefore, rankAfter, ranks: [{ id, name, legendLevel }] (every rank crossed, ascending),
## rewardCrystals, source }`. NetClient applied its `player` (profile_updated) before this fires. RankUpPopup shows it.
signal rank_up_received(payload: Dictionary)
## Premium account (owner request of 2026-10-25; docs/UI_SPEC.md "Premium account"): this player's premium started
## (true) or ended (false), judged on the server's clock (AppState.has_premium). AppState emits it when a profile
## brings or drops `premiumUntilUtc` and, through its own 1 s clock, at the expiry moment itself.
signal premium_changed(active: bool)
## NetClient.ConnectionState value.
signal connection_state_changed(state: int)
## From WS "error" envelopes or REST failures surfaced to UI.
signal server_error(code: String, message: String)
## Already-translated text for the toast layer (main.gd).
signal toast_requested(text: String)
## Already-translated text for the toast layer that waits for the toasts before it instead of replacing them (a small
## FIFO in main.gd, so a burst is not lost). [signal toast_requested] keeps replacing.
signal toast_queued(text: String)
## Array[Dictionary] of ChatMessage, oldest first. Consumers replace their list.
signal chat_history_received(messages: Array)
## Single ChatMessage.
signal chat_message_received(message: Dictionary)
## Array[Dictionary] of Battle. Consumers replace their list.
signal battles_snapshot_received(battles: Array)
## Single Battle inserted or updated.
signal battle_upserted(battle: Dictionary)
## Battle removed by id.
signal battle_removed(battle_id: String)
## {} means "no selection"; emitted by BattleListPanel for row selection or clearing.
signal battle_selected(battle: Dictionary)
## battle_create (docs/BATTLE_SPEC.md §8.8): OUR battle.create succeeded — server "battle.created", sent to the creator
## only, after the "battle.upserted" every client gets and after NetClient mirrored it into AppState. BattleListPanel
## selects it, as the reference selects the creator's new battle (BattleSelectModel.as:367-371).
signal battle_created(battle: Dictionary)
## This player joined a team ("red" | "blue") in a battle.
signal battle_joined(battle_id: String, team: String)
## This player left a battle (server "battle.left", or NetClient when the socket closes while
## the player is in a battle - the server removes them from the team on disconnect).
signal battle_left(battle_id: String)
## Map catalog (Array[Dictionary] of MapInfo, docs/BATTLE_SPEC.md §1.1) replaced in AppState.
signal map_catalog_updated(maps: Array)
## Garage catalog (Array[Dictionary] of GarageItem, docs/GARAGE_SPEC.md §1) replaced in AppState.
signal garage_catalog_updated(items: Array)
## This player's GarageState (docs/GARAGE_SPEC.md §1) replaced in AppState.
signal garage_updated(state: Dictionary)

# --- In-battle combat (docs/PROTOCOL.md "Client dispatch table") -------------------------------
#
# NetClient emits these after it has mirrored AppState, the rule stated above its envelope
# dispatch: a handler that re-reads AppState already sees the new number. The wire carries a vector
# as three named doubles ("x", "y", "z") because nothing on it carried a vector before and three
# fields need no JSON converter; NetClient decodes them at the dispatch, so every parameter below
# is already a Vector3 in world metres and no consumer ever unpacks a Dictionary of coordinates.
#
# What is deliberately NOT here, because this phase does not define it: the tank explosion VFX,
# critical hits, and any SFX bus routing (mines have their own block below). Another player's position IS here now
# ([signal tank_state_received]), and so is another player's shot: BattleScreen routes the shot
# signals below (and the railgun's charge before its shot) to that player's RemoteTank, which replays
# them (docs/WEAPONS_SPEC.md §2.13).

## A tank fired: server "battle.shot.fired", broadcast to every member of the battle including the
## shooter, the way "chat.message" is echoed back to its sender.
##
## [param turret_id] is the garage item id ("smoky", "railgun", …) and [param modification] its
## 0..3 modification: together they are the row of the stat table the receiver draws this shot
## from. [param muzzle] is which barrel fired — 0 for the ten single-barrelled turrets, 0 or 1 for
## twins. [param origin] is the barrel origin in world metres and [param direction] the unit gun
## axis. A receiver plays the muzzle flash, the shot sound and the recoil from these, and for a
## projectile weapon spawns a shell it then simulates itself. Damage is never inferred from a shot:
## it arrives separately in [signal weapon_damaged].
##
## [param extras] is `{"dummy": true}` for RSC's `fire_dummy` (`battle.shot.fired.dummy`, WC-11; twins, ricochet and the
## railgun whose hull-centre → barrel-origin segment was in the map: the receiver shows the shot and launches nothing,
## `AS/BattleController.as:1709-1731`), `{}` otherwise.
##
## A striker's rocket does NOT come through here: it rides [signal weapon_rocket_fired], so a listener of this signal
## never sees one.
signal weapon_shot_fired(player_id: String, turret_id: String, modification: int, muzzle: int, origin: Vector3, direction: Vector3, extras: Dictionary)
## A striker's rocket left its barrel: server "battle.shot.fired" carrying `rocketId` (docs/STRIKER_SPEC.md section 6). The six
## fields of [signal weapon_shot_fired] and [param extras]: `rocket_id` (int, `rocketId`), `target_id` (String, `targetId`, ""
## for a tap's unguided rocket) and `salvo_index` (int, `salvoIndex`, −1 for a tap). BattleScreen routes it to the shooter's
## RemoteTank like every other shot.
signal weapon_rocket_fired(player_id: String, turret_id: String, modification: int, muzzle: int, origin: Vector3, direction: Vector3, extras: Dictionary)
## A striker's laser took a target or let go of it: server "battle.lock.changed", broadcast to every member of the battle
## including the shooter. [param target_id] is "" when the laser holds nothing. A receiver draws the beam on its copy of that
## tank's turret (docs/STRIKER_SPEC.md section 6).
signal weapon_lock_changed(player_id: String, turret_id: String, target_id: String)
## A held-fire weapon released: server "battle.shot.stopped". Only the four continuous turrets
## (firebird, freeze, isida, vulcan) have a release edge. A duplicate release is a no-op on the
## server and is forwarded all the same, so a consumer must tolerate a stop for a stream it never
## saw start — a player who joined mid-burst is exactly that case.
signal weapon_shot_stopped(player_id: String, turret_id: String)
## A railgun's charge started on [param player_id]'s tank: server "battle.charge.started", broadcast to every member
## of the battle including the charging player (whose own weapon already shows it). [param turret_id] and
## [param modification] name the row, as for a shot. Other clients play the charge glow, its light and the
## charge-and-bang sample on that tank; the shot itself follows as [signal weapon_shot_fired] (docs/WEAPONS_SPEC.md §2.13).
signal weapon_charge_started(player_id: String, turret_id: String, modification: int)
## Somebody took damage: the whole "battle.damaged" payload, passed through under the names the
## protocol gives it — { playerId, health, maxHealth (HP), sourcePlayerId, damage (HP),
## impulse (N·s), point, direction, localPoint?, atCentre? }, with the vectors still the wire's { x, y, z } objects
## inside the Dictionary.
##
## It is the payload rather than separate parameters because the battle screen splits it two ways that
## have nothing to do with each other: `health` lands in PlayerTank.set_health() while `impulse`,
## `point`, `direction`, `localPoint` and `atCentre` land in PlayerTank.apply_server_knockback() (S contract WC-2…WC-4),
## before the health. When the payload is about us, AppState.player_health already holds the new value by the time
## this fires.
signal weapon_damaged(payload: Dictionary)
## Authoritative Smoky critical impact for observers (the shooter receives battle.damaged).
signal weapon_critical(payload: Dictionary)
## Somebody was healed by an isida: the whole "battle.healed" payload — { playerId, health,
## maxHealth (HP), sourcePlayerId, amount (HP) }. Kept apart from [signal weapon_damaged] so the
## HUD can colour it and so a heal never plays a hit reaction or a hull knock.
signal weapon_healed(payload: Dictionary)
## A tank was destroyed: server "battle.killed". [param killer_id] is "" for a suicide or a fall —
## the wire sends null there. [param turret_id] is the turret that landed the killing hit, "" when
## nothing fired it.
##
## [param respawn_in_ms] is the wire's own `respawnInMs` — the server owns the clock (3 s prepare +
## 5 s spawn, CombatService.RespawnDelayMs) and the screen counts the same milliseconds down rather
## than a number of its own, so the two can never drift. 0 means the server sent none.
## AppState's kill and death counters are already bumped when this fires; the authoritative numbers
## follow in the next "battle.upserted".
signal weapon_killed(victim_id: String, killer_id: String, turret_id: String, respawn_in_ms: int)
## A shaft entered ([param aiming] true) or left zoom mode: server "battle.aim.changed". Shaft is
## the only turret that sends it. Other clients use it to start and stop the zoom loop on that tank's
## turret (the original's `RemoteShaftWeapon.startManualTargeting`; the hull stays drawn — docs/WEAPONS_SPEC.md
## §2.13); the 0..1 scope charge travels to the server but is not broadcast, so it is not here.
signal weapon_aim_changed(player_id: String, aiming: bool)

## A vulcan's tank caught fire ([param burning] true) or was put out: server "battle.heat.changed". The
## server owns the burn — the damage ticks arrive as ordinary "battle.damaged" — and this only tells every
## client to paint that tank red, the original's `change_temperature_tank` (VulcanModel.java:66, :89).
signal weapon_heat_changed(player_id: String, burning: bool)
## Another player's tank pose: server "battle.tank.state" (one state) or "battle.tank.states" (the
## late-join snapshot, one emission per member), docs/PROTOCOL.md. [param player_id] is the sender and
## is never our own — the server does not echo a state to its sender and NetClient drops one that came
## back anyway. [param snapshot] is the decoded, finite, normalised state with its arrival time
## already stamped (see [TankSnapshot]); a consumer keeps the reference and must not edit it. It
## goes to the [RemoteTank] of that player, or waits in BattleScreen's pending table until the tank
## exists. Nothing is mirrored into AppState: a pose is 20 messages a second per player.
signal tank_state_received(player_id: String, snapshot: TankSnapshot)
## The server has seen our tank's stored pose overlap [param other_player_id]'s by [param depth] metres for a while:
## server "battle.tank.separate" (docs/PROTOCOL.md) — a HINT to move our tank along [param normal] (horizontal, from the
## other tank toward ours), for our tank's life [param incarnation]. Never a teleport: BattleScreen hands it to
## [method PlayerTank.apply_separation_hint], which moves the tank at the reference's separation speed and only when its
## own contact pass does not see that pair already.
signal tank_separation_requested(other_player_id: String, normal: Vector3, depth: float, incarnation: int)

## Authoritative health and life state of one player: server "battle.combat.states" (per entry), and the AppState
## record NetClient keeps for every life message — `{ playerId, health, maxHealth, alive, state ("joining" | "dead" |
## "newcome" | "active"), incarnation, respawnInMs, activationInMs }`, the clocks aged by AppState.combat_state().
## Cached before emission.
signal combat_state_updated(state: Dictionary)

# --- Respawn lifecycle (docs/BATTLE_LIFECYCLE.md "Respawn"; owner request of 2026-09-24: TankiVerse parity) ---------

## OUR next spawn has been picked: server "battle.spawn.prepare" (to the dead player only, 5 000 ms before the spawn —
## the reference's `prepare_to_spawn`). [param payload] is decoded: `{ incarnation: int, hasPosition: bool,
## position: Vector3, yaw: float }` (position/yaw only meaningful when hasPosition). The fly camera starts on it.
signal spawn_prepared(payload: Dictionary)
## A tank is back on the field as a phantom: server "battle.respawned" (the reference's `spawn`). [param payload] is
## decoded: `{ playerId, incarnation: int, health, maxHealth, hasPosition: bool, position: Vector3, yaw: float,
## activationDelayMs: int }`. The combat-state record is already updated.
signal tank_respawned(payload: Dictionary)
## A phantom became a normal tank: server "battle.activated" (the reference's `activate_tank`).
signal tank_activated(player_id: String, incarnation: int)

# --- Notifications (docs/BATTLE_HUD_SPEC.md §2 "Battle messages"; owner request of 2026-09-24: TankiVerse parity) -----

## One battle-wide notice line for the battle this client is in: server "battle.notice" — `{ battleId, id (rising),
## kind ("gold_soon" | "gold_taken" | "gold_dropped" | "equipment_changed" | "container_soon" | "container_taken"),
## playerId?, playerName? }`. The two container kinds are the owner's request of 2026-10-14 (docs/DROP_ZONES_SPEC.md §11):
## "container_soon" is `gold_soon` for a container (the same siren), "container_taken" names its taker. Live only (no
## AppState copy, no replay on a late join); BattleScreen hands it to BattleNotifications, which shows each id once.
signal battle_notice(payload: Dictionary)
## battle.chat.message for the battle this client is in (docs/CHAT_COMMANDS_SPEC.md §4).
signal battle_chat_message(payload: Dictionary)
## battle.chat.system for the battle this client is in: the reply to this client's own command.
signal battle_chat_system(payload: Dictionary)
## battle.spectator.message for the battle this client is in or watches (spectator mode, 0.2.1; docs/CHAT_COMMANDS_SPEC.md
## §6.3, docs/PROTOCOL.md): one chat line typed by a SPECTATOR, `{ battleId, id, from, text, sentAtUtc }`, sent to every
## player and every spectator of the battle — the reference's `spectator_message` (server-main
## SpectatorChatModel.java:172), drawn by BattleChat as the yellow "[Spectator]:" line (client-main SpectatorMessageLine.as).
## Live only, like `battle_chat_message`: nothing is mirrored into AppState and nothing is replayed on a late join.
signal battle_spectator_message(payload: Dictionary)

# --- Objectives + round end (docs/OBJECTIVE_MODES.md, docs/PROTOCOL.md; owner request of 2026-09-24: TankiVerse parity,
# DECISIONS O1-O8) ---------------------------------------------------------------------------------------------------

## The CTF / CP state of the battle this client is in: server "battle.objectives" (10 Hz, and a joiner's snapshot) — flags,
## points with their occupants, team scores and the numbered events. AppState.objective_state holds the newest one (its
## revision only rises).
signal objectives_updated(state: Dictionary)
## The round of the battle this client is in, for every mode: server "battle.round.state" — `{ battleId, round, phase
## ("running" | "finished"), timeLimitSec, remainingMs, scoreLimit, fund, redScore, blueScore }`. AppState.round_state
## holds it with a `receivedMs` tick, so the time left can be aged (AppState.round_remaining_ms()).
signal round_state_updated(state: Dictionary)
## The round is over: server "battle.finished" — `{ battleId, round, winner, restartInMs, redScore, blueScore, players:
## [{ id, username, team, rank, kills, deaths, score, reward }] }`. AppState.battle_results holds it with `receivedMs`
## until the next round starts.
signal battle_finished(results: Dictionary)

# --- Garage in battle + equipment change (docs/BATTLE_LIFECYCLE.md "Garage in battle"; owner request of 2026-09-24:
# TankiVerse parity, DECISIONS G1-G5) --------------------------------------------------------------------------------

## The server's answer to OUR `battle.garage.close` (or to a `battle.equipment.apply` that changed nothing): server
## "battle.garage.closed" — the reference's `close_garage` and, when [param changed], `init_suicide_garage`
## (BattlefieldPlayerController.java:128, :145). [param seq] is the close it answers. Only for the battle we are in.
signal garage_close_answered(battle_id: String, seq: int, changed: bool)
## A player's tank took the garage's equipment: server "battle.equipment.changed" (`kill_tank1` + `res_user` +
## `res1_user`). [param payload] is decoded: `{ playerId, loadout: Dictionary ({ hullId, hullModification, turretId,
## turretModification, paintId }), destroyed: bool, health, maxHealth, alive: bool, state, incarnation: int,
## respawnInMs: int }`. The combat-state record is already updated; the roster with the new loadout follows as
## "battle.upserted".
signal equipment_changed(payload: Dictionary)

# --- Gold box (docs/DROP_ZONES_SPEC.md "Gold box", docs/PROTOCOL.md; owner request of 2026-09-24: TankiVerse parity,
# DECISIONS X2-X3) ---------------------------------------------------------------------------------------------------
#
# The server owns every gold box. NetClient records each message in AppState (AppState.record_gold_*) BEFORE it emits,
# only for the battle this client is in, so a box announced or dropped while the battle screen is still loading is
# replayed from there once its ServerBonusField is installed; these signals are the live path after that. Positions
# are decoded to Vector3 (`position`, `regionMin`, `regionMax`), times to int.

## A gold box is on its way: server "battle.gold.announced" — `{ battleId, bonusId, regionIndex, position, regionMin,
## regionMax, dropInMs, source ("fund" | "supply" | "command"), playerId?, playerName?, kind ("gold" | "container";
## absent = gold) }`. Its region's gold icon shows from now, for a container too (docs/DROP_ZONES_SPEC.md §11).
signal gold_announced(payload: Dictionary)
## A bonus is released: server "battle.bonus.spawned" — `{ battleId, bonusId, kind ("gold" | "health" | "double_armor" |
## "double_damage" | "nitro" | "container"), regionIndex, position, regionMin, regionMax, lifetimeMs, ageMs }`. Supply
## crates (docs/SUPPLIES_SPEC.md §1.8) share the gold path: ids `health_N`, `armor_N`, `damage_N`, `nitro_N`, `crystals` 0;
## the container is announced and dropped like a gold box (id `container_N`, `crystals` 0, docs/DROP_ZONES_SPEC.md §11).
signal bonus_spawned(payload: Dictionary)
## A player took a bonus: server "battle.bonus.taken" — `{ battleId, bonusId, kind, playerId, playerName?, crystals }`.
## The taker's own crystals follow as "profile.updated".
signal bonus_taken(payload: Dictionary)
## A bonus (or an announced gold box) is gone without a taker: server "battle.bonus.removed" — `{ battleId, bonusId,
## reason ("expired" | "finish") }`.
signal bonus_removed(payload: Dictionary)
## The join snapshot: server "battle.bonus.state" — `{ battleId, pending: [announced…], bonuses: [spawned…] }`. AppState
## already holds it; the signal only tells an installed field to re-read it.
signal bonus_state(payload: Dictionary)
## The server refused OUR `battle.bonus.take` (to the sender only, never a toast): server "battle.bonus.refused".
signal bonus_refused(bonus_id: String, code: String)

# --- Supplies + effects (docs/SUPPLIES_SPEC.md; owner request of 2026-09-24: TankiVerse parity) ----------------------
#
# The server owns every supply: activation (`battle.supply.use`), cooldown locks, effects and their clocks. NetClient
# patches AppState (the supply count, the effect table) BEFORE it emits, only for the battle this client is in, so a
# handler that re-reads AppState already sees the new state. Refusals are silent (never a toast, SUPPLIES_SPEC §2.1):
# the reference answers nothing at all.

## OUR `battle.supply.use` was accepted: server "battle.supply.used" (sender only; the reference's `activate_item;<id>`,
## InventoryController.java:122-125). [param payload] is decoded: `{ itemId, seq: int, count: int (units left after the
## spend, already written to AppState.garage), effectMs: int, cooldowns: [{ itemId, durationMs: int, depended: bool }] }`
## — the first cooldown is the own one (`depended` false); the list is already filtered by the server (dependents only
## on held ids, none in PARKOUR; ServerInventoryModel.as:85-118).
signal supply_used(payload: Dictionary)
## The server refused OUR `battle.supply.use` (sender only, never a toast): server "battle.supply.refused". [param code]
## is the ErrorCodes value ("too_soon", "health_full", "no_supplies", "not_alive", "mine_near_base", "stale_pose", …).
signal supply_refused(item_id: String, seq: int, code: String)
## A tank's effect started or was replaced: server "battle.effect.started" (the reference's `enable_effect`,
## InventoryController.java:124, BonusTakeModel.java:85). [param payload] is decoded: `{ playerId, effect ("repair_kit" |
## "double_armor" | "double_damage" | "nitro"), durationMs: int, source ("supply" | "bonus") }`. A started for a running
## effect restarts its clock (the reference replace, Effect.java:19-42). AppState.battle_effects already holds it.
signal effect_started(payload: Dictionary)
## A tank's effect ended: server "battle.effect.ended" (the reference's `disnable_effect`, Effect.java:44-49). An end for
## an effect this client does not have is a no-op. AppState.battle_effects no longer holds it.
signal effect_ended(player_id: String, effect: String)
## The same, only when the effect ran OUT (reason "expired": its time was up, or the repair kit's heal stopped) and not when a death, a
## restart or a new tank cleared it: what the deactivation sounds follow (owner request of 2026-11-05).
signal effect_expired(player_id: String, effect: String)
## The join snapshot: server "battle.effect.state" — `{ effects: [{ playerId, effect, remainingMs, durationMs, source }],
## cooldowns: [{ itemId, remainingMs }] }` (the reference's `init_effects`, with the remaining time — P3). AppState
## already holds it aged by its arrival tick (AppState.recorded_effects / own_supply_cooldowns); the signal only tells an
## installed screen to re-read it.
signal effect_state(payload: Dictionary)

# --- Mines (docs/MINES_SPEC.md; owner request of 2026-09-24: TankiVerse parity) -------------------------------------
#
# The server owns every mine: placement anchor, arming clock, touch validation, damage. NetClient records each message
# in AppState (AppState.record_mine_*) BEFORE it emits, only for the battle this client is in, so a mine placed while
# the battle screen is still loading is replayed from there once its MineField is installed. Positions are Vector3.

## A mine was put down: server "battle.mine.placed" (the reference's `put_mine`, MineActivator.java:24-26) —
## `{ mineId, ownerId, position: Vector3 (the owner's body centre; the client rays down from it), armInMs: int }`.
signal mine_placed(payload: Dictionary)
## A mine is armed: server "battle.mine.armed" (the reference's `activate_mine`, MineActivator.java:28-35).
signal mine_armed(mine_id: String)
## A mine went off under a tank: server "battle.mine.exploded" (the reference's `hit_mine`, BattleMinesModel.java:103) —
## `{ mineId, ownerId, playerId (the victim), position: Vector3 (anchor), impulse: float (N·s) }`. The damage follows as
## an ordinary "battle.damaged" from the mine's owner.
signal mine_exploded(payload: Dictionary)
## An owner's mines were taken off the field: server "battle.mine.removed" (the reference's `remove_mines`,
## BattleMinesModel.java:84-90) — `{ ownerId, mineIds: PackedStringArray, reason ("death" | "leave" | "equipment" |
## "team") }`.
signal mines_removed(payload: Dictionary)
## The join snapshot: server "battle.mine.state" — `{ mines: [{ mineId, ownerId, position, armed, armInMs }] }` (the
## reference's `init_mines`, with the armed flag — P3). AppState already holds it; the signal only tells an installed
## field to re-read it.
signal mine_state(payload: Dictionary)
## The server refused OUR `battle.mine.touch` (sender only, never a toast): server "battle.mine.refused".
signal mine_refused(mine_id: String, code: String)

signal temperature_changed(player_id: String, temperature: float)

signal overdrive_charge(charge: float)
signal overdrive_activated(player_id: String)
