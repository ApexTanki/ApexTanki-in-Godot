namespace Arena.Contracts.Realtime;

/// <summary>Envelope <c>type</c> values (PROTOCOL.md → WebSocket).</summary>
public static class MessageTypes
{
    // Client → Server
    public const string Ping = "ping";
    public const string HeartbeatAck = "heartbeat.ack";
    public const string ChatSend = "chat.send";
    public const string BattleCreate = "battle.create";
    public const string BattleJoin = "battle.join";
    public const string BattleLeave = "battle.leave";

    // Client → Server, in-battle combat (WEAPONS_SPEC.md §5.3)

    /// <summary>The trigger's press edge: one shot, or the start of a held-fire burst.</summary>
    public const string BattleShot = "battle.shot";

    /// <summary>The release edge of the four held-fire weapons (firebird, freeze, isida, vulcan).</summary>
    public const string BattleShotStop = "battle.shot.stop";

    /// <summary>
    /// Railgun only: the charge's press edge, sent when the 1 200 ms charge starts and before its <c>battle.shot</c> —
    /// the reference's <c>battle;start_fire</c> (client-main RailgunModel.as:288, :292-295). The only weapon whose
    /// pre-shot phase no other message carries.
    /// </summary>
    public const string BattleCharge = "battle.charge";

    /// <summary>
    /// Striker only: the laser acquired a target (<c>targetId</c>) or let go of it (null). The press behind the salvo's first
    /// rocket: the server keeps how long each target was held (docs/STRIKER_SPEC.md section 6).
    /// </summary>
    public const string BattleLock = "battle.lock";

    /// <summary>What the shooter's client resolved it hit: one message for every weapon.</summary>
    public const string BattleHit = "battle.hit";

    /// <summary>The player blew up their own tank — <c>battle;suicide</c> in the original.</summary>
    public const string BattleSelfDestruct = "battle.selfdestruct";

    /// <summary>Shaft only: enter / leave zoom mode and report the 0..1 scope charge.</summary>
    public const string BattleAim = "battle.aim";

    /// <summary>
    /// Vulcan only: the pool ran dry with the trigger still held (<c>burning</c> true) or the trigger came up
    /// (false) — <c>battle;start_heat_effect</c> / <c>battle;stop_heat_effect</c> in the original
    /// (MachineGunModel.as:325-355, BattlefieldPlayerController.java:230-235).
    /// </summary>
    public const string BattleHeat = "battle.heat";

    /// <summary>
    /// The pose stream: the sender's own tank state (position, orientation, velocities, turret, control bits), sent by
    /// the owning client at about 20 Hz. The same type name goes back out with a <c>playerId</c> added, to every other
    /// member of the battle. Client-authoritative, like <c>move</c> in the original
    /// (BattlefieldPlayerController.java:308-349, relayed by BattlefieldModel.java:349-352).
    /// </summary>
    public const string BattleTankState = "battle.tank.state";

    // Server → Client
    public const string Welcome = "welcome";
    public const string Pong = "pong";
    public const string Heartbeat = "heartbeat";
    public const string ChatHistory = "chat.history";
    public const string ChatMessage = "chat.message";
    public const string BattlesSnapshot = "battles.snapshot";
    public const string BattleUpserted = "battle.upserted";
    public const string BattleRemoved = "battle.removed";
    public const string BattleCreated = "battle.created";
    public const string BattleJoined = "battle.joined";
    public const string BattleLeft = "battle.left";
    public const string ProfileUpdated = "profile.updated";

    /// <summary>
    /// The player reached one or more new ranks (docs/EXPERIENCE_2015.md §7): sent to that player alone, right after the
    /// <see cref="ProfileUpdated"/> that carries the new totals. <see cref="ProfileRankUpPayload"/> lists every rank crossed.
    /// </summary>
    public const string ProfileRankUp = "profile.rank.up";

    /// <summary>
    /// The player's garage changed on the server's initiative (owner request of 2026-10-25: the Premium paint granted by
    /// <c>/addprem</c> or removed when the Premium ran out): <see cref="GarageUpdatedPayload"/>, to that player alone, right after
    /// the <see cref="ProfileUpdated"/> that carries the new Premium state.
    /// </summary>
    public const string GarageUpdated = "garage.updated";

    public const string Error = "error";

    // Server → Client, in-battle combat (WEAPONS_SPEC.md §5.4). Every one of these goes to every member of the
    // battle, the sender included, the way chat.message goes to everyone (PROTOCOL.md → chat.send).

    /// <summary>A shot the server accepted; a remote client plays the flash, the sound and the recoil.</summary>
    public const string BattleShotFired = "battle.shot.fired";

    /// <summary>The held-fire burst ended.</summary>
    public const string BattleShotStopped = "battle.shot.stopped";

    /// <summary>
    /// A railgun charge the server accepted — the reference's relayed <c>start_fire &lt;tankId&gt;</c>
    /// (BattlefieldModel.java:244-246); every other client plays the charge glow, its light and the charge-and-bang
    /// sample on that player's tank (client-main RailgunModel.as:97-137).
    /// </summary>
    public const string BattleChargeStarted = "battle.charge.started";

    /// <summary>
    /// A striker's laser acquired a target or let go of it (an accepted <see cref="BattleLock"/>): every other client shows
    /// the beam and the aiming sound on that player's turret.
    /// </summary>
    public const string BattleLockChanged = "battle.lock.changed";

    /// <summary>
    /// One victim's new health after a resolved hit: to the victim, the source, the spectators and, in a team mode, the
    /// victim's team (WC-5).
    /// </summary>
    public const string BattleDamaged = "battle.damaged";

    /// <summary>
    /// Smoky's critical hit, to every audience member but the shooter, who draw it at the victim (WC-6; RSC
    /// <c>K/battles/weapons/SmokyWeaponHandler.kt:59-60</c>, <c>Tujepeku.as:83-86</c>).
    /// </summary>
    public const string BattleCritical = "battle.critical";

    /// <summary>Isida: one target's new health after a heal, to the audience of <see cref="BattleDamaged"/>. Never a hit reaction.</summary>
    public const string BattleHealed = "battle.healed";

    /// <summary>A tank reached zero health; carries the respawn delay.</summary>
    public const string BattleKilled = "battle.killed";

    /// <summary>
    /// The reference's <c>spawn</c> + <c>change_health</c> (TankRespawnScheduler.java:135-137): a tank is back on the
    /// field at a server-picked point, at full health, in the semi-transparent "newcome" state, to every member of the
    /// battle (docs/BATTLE_LIFECYCLE.md "Respawn").
    /// </summary>
    public const string BattleRespawned = "battle.respawned";

    /// <summary>
    /// Every member's health and life state (<see cref="TankLifeStates"/>): to a joiner after the join snapshot, and to
    /// the whole battle at a round restart — the reference's <c>init_tank.state</c> and <c>battle_restart</c>.
    /// </summary>
    public const string BattleCombatStates = "battle.combat.states";

    // ── respawn lifecycle (docs/BATTLE_LIFECYCLE.md "Respawn"; owner decision r11 of 2026-10-18: RSC's timeline) ─────────

    /// <summary>
    /// Client → Server, once per battle stay: the client has loaded the map and wants its first spawn — the reference's
    /// <c>battle;get_init_data_local_tank</c> (BattlefieldModel.as:606-609), which ends in
    /// <c>TankRespawnScheduler.startRespawn(player, onlySpawn = true)</c> (BattlefieldModel.java:354-363). Empty payload. The
    /// lifecycle's only request: the activation is the server's own (<see cref="BattleActivated"/>), and an old client's
    /// <c>battle.activate</c> is an unknown type.
    /// </summary>
    public const string BattleReady = "battle.ready";

    /// <summary>
    /// Server → the dead player ONLY: where the next spawn will be, 4 000 ms before it — <c>prepare_to_spawn</c>
    /// (TankRespawnScheduler.java:94-106). The client starts the fly camera to that point (RSC's 3 000 ms camera,
    /// <c>AS/alternativa/tanks/models/tank/spawn/Pipujic.as:30-32</c>, then the server's <c>delay(1000)</c>,
    /// <c>K/commands/handlers/BattleHandler.kt:167</c>).
    /// </summary>
    public const string BattleSpawnPrepare = "battle.spawn.prepare";

    /// <summary>
    /// Server → every member: a phantom tank became a normal one — the <c>activate_tank</c> broadcast
    /// (<c>K/battles/BattleTank.kt:64-77</c>), sent by the server on its own clock 3 000 ms after the spawn
    /// (<c>K/commands/handlers/BattleHandler.kt:170-171</c>).
    /// </summary>
    public const string BattleActivated = "battle.activated";

    /// <summary>Shaft: a player entered or left zoom mode.</summary>
    public const string BattleAimChanged = "battle.aim.changed";

    /// <summary>
    /// Vulcan: a player's tank caught fire or was put out — <c>change_temperature_tank &lt;id&gt; 0.5 | 0</c> in the
    /// original (VulcanModel.java:66, :89). Every client paints that tank red; the health it costs arrives as
    /// ordinary <c>battle.damaged</c>.
    /// </summary>
    public const string BattleHeatChanged = "battle.heat.changed";

    /// <summary>
    /// Late-join snapshot, sent to the joiner only, right after <c>battle.joined</c> and the <c>battle.upserted</c> that
    /// publishes them: the latest stored <see cref="BattleTankState"/> of every other member, in full. Only sent when at
    /// least one exists. (The original's equivalent, <c>sendAllTanks</c>, loses orientation, turret and velocity —
    /// BattlefieldModel.java:469-482.)
    /// </summary>
    public const string BattleTankStates = "battle.tank.states";

    /// <summary>
    /// Server → one member: the stored poses of its tank and another active tank have stayed embedded — a HINT to move its
    /// own tank out along the given horizontal normal (docs/PROTOCOL.md "battle.tank.separate"). Never a teleport and never a
    /// rewrite of the stored pose; repeated while the overlap lasts. Not in the reference, whose server has no
    /// tank-versus-tank logic (BattlefieldPlayerController.java:308-349).
    /// </summary>
    public const string BattleTankSeparate = "battle.tank.separate";

    // ── notifications (docs/BATTLE_HUD_SPEC.md §2 "Battle messages"; owner request of 2026-09-24: TankiVerse parity) ──

    /// <summary>
    /// Server → every member of the battle: one battle-wide notice line (<see cref="BattleNoticeKinds"/>) — the
    /// reference's <c>battle;gold_spawn</c> (BattleController.as:999-1004), the gold <c>user_log</c> lines
    /// (StatisticsModel.as:375-388) and <c>has changed equipment</c> (BattleController.as:1212). Live only: never part of
    /// a join snapshot, because the reference replays nothing to a late joiner. Sent by
    /// <c>WebSocketHub.PublishBattleNoticeAsync</c>.
    /// </summary>
    public const string BattleNotice = "battle.notice";

    // ── objectives + round end (docs/OBJECTIVE_MODES.md, docs/PROTOCOL.md; owner request of 2026-09-24: TankiVerse
    // parity, DECISIONS O1-O8) ────────────────────────────────────────────────────────────────────────────────────

    /// <summary>
    /// Server → every member of a CTF / CP battle, 10 Hz, and to a joiner: the flags, the points, the team scores and the
    /// numbered objective events (<c>ObjectiveService</c>). A client never sends it (<c>unknown_type</c>).
    /// </summary>
    public const string BattleObjectives = "battle.objectives";

    /// <summary>
    /// Client → Server, the F key: drop the carried enemy flag — <c>battle;flag_drop</c>, or <c>battle;suicide_flag</c>
    /// with <c>overGround</c> false (client-main CTFModel.as:674-706). The next <see cref="BattleObjectives"/> carries the result.
    /// </summary>
    public const string BattleFlagDrop = "battle.flag.drop";

    /// <summary>
    /// Client → Server: the local hull touched a flag's trigger box — <c>battle;attempt_to_take_flag</c>
    /// (client-main CTFModel.as:595-620). Validated against the stored pose; take, return or delivery follow the reference's
    /// <c>attemptToTakeFlag</c> (server-main CTFModel.java:38-119). Never answered; the next objectives snapshot shows it.
    /// </summary>
    public const string BattleFlagTouch = "battle.flag.touch";

    /// <summary>
    /// Server → a joiner, and → every member on each change: the round clock, the limits, the battle fund and the team
    /// scores for every mode (<see cref="BattleRoundStatePayload"/>).
    /// </summary>
    public const string BattleRoundState = "battle.round.state";

    /// <summary>
    /// Server → every member (and a joiner during the finish window): the round is over; the results table with each
    /// player's reward and the 10 000 ms restart countdown (<see cref="BattleFinishedPayload"/>).
    /// </summary>
    public const string BattleFinished = "battle.finished";

    // ── garage in battle + equipment change (docs/BATTLE_LIFECYCLE.md "Garage in battle"; owner request of 2026-09-24:
    // TankiVerse parity, DECISIONS G1-G5) ──────────────────────────────────────────────────────────────────────────

    /// <summary>
    /// Client → Server: the player closed the in-battle garage — the reference's <c>battle;request_suicide</c>
    /// (client-main PanelModel.as:382-386, sent by the return arrow, Esc and a click on the dim). The server compares
    /// the garage's mounts with the tank's combat loadout (BattlefieldPlayerController.java:127-148) and answers
    /// <see cref="BattleGarageClosed"/>. Carries a client <c>seq</c> the answer echoes (ASSUMPTION: the reference has none).
    /// </summary>
    public const string BattleGarageClose = "battle.garage.close";

    /// <summary>
    /// Client → Server: the garage countdown ran out (or the tank was not controllable) — the reference's
    /// <c>battle;before_garage_change</c> and, 500 ms later, <c>battle;suicide1</c> (TankModel.as:1408-1416,
    /// :1620-1628), merged into one request. The server takes the tank off the field WITHOUT a death and gives it the
    /// garage's loadout (BattlefieldPlayerController.java:149-171, BattlefieldModel.java:283-296, :328-346).
    /// </summary>
    public const string BattleEquipmentApply = "battle.equipment.apply";

    /// <summary>
    /// Server → the closing player only: <c>{ battleId, seq, changed }</c> — the reference's <c>close_garage</c> plus,
    /// when <c>changed</c>, <c>init_suicide_garage</c> (BattlefieldPlayerController.java:128, :145). Also the answer to a
    /// <see cref="BattleEquipmentApply"/> that changed nothing (<c>changed</c> false), so the client never waits on it.
    /// </summary>
    public const string BattleGarageClosed = "battle.garage.closed";

    /// <summary>
    /// Server → every member of the battle: a player's tank took the garage's equipment — the reference's
    /// <c>kill_tank1 &lt;id&gt; suicide</c> + <c>res_user</c> + <c>res1_user</c> (BattlefieldModel.java:202-204, :293,
    /// :336-339) as one message. It carries the new loadout and the tank's new life state; the roster and the
    /// <c>battle.notice</c> "has changed equipment" follow it.
    /// </summary>
    public const string BattleEquipmentChanged = "battle.equipment.changed";

    // ── gold box (docs/DROP_ZONES_SPEC.md "Gold box", docs/PROTOCOL.md; owner request of 2026-09-24: TankiVerse parity,
    // DECISIONS X1-X3). The server owns every gold box: the fund threshold or the Gold Box supply announces one, it drops
    // 28 000 ms later into a free gold region picked at random (the reference takes the first free one), and the first
    // valid pickup wins it. ─────────────────────────────

    /// <summary>
    /// Server → every member: a gold box is on its way — the region's gold drop-zone icon is painted and the box falls
    /// in <c>dropInMs</c> — the reference's <c>create_graffiti;droppzone_gold</c> plus the <c>GoldSchedule</c> it starts
    /// (server-main BonusesSpawnService.java:199-217, GoldSchedule.java:7). The "soon" / "dropped" line and the siren
    /// travel separately as <see cref="BattleNotice"/>, sent just before this.
    /// </summary>
    public const string BattleGoldAnnounced = "battle.gold.announced";

    /// <summary>
    /// Server → every member: the bonus is in the air at <c>position</c> — <c>spawn_bonus</c>
    /// (BattlefieldModel.java:273-281, JSONUtils.java:921-929). Carries its lifetime and its age (0 when fresh).
    /// </summary>
    public const string BattleBonusSpawned = "battle.bonus.spawned";

    /// <summary>
    /// Client → Server: the local tank touched the bonus — <c>battle;attempt_to_take_bonus</c>
    /// (client-main BattlefieldModel.as:486-505). The server validates it against the sender's stored pose and life state
    /// and answers with <see cref="BattleBonusTaken"/> to everyone, or <see cref="BattleBonusRefused"/> to the sender.
    /// </summary>
    public const string BattleBonusTake = "battle.bonus.take";

    /// <summary>
    /// Server → every member: a player took the bonus — <c>take_bonus_by</c> (BattlefieldModel.java:256-271). The taker's
    /// crystals follow as <see cref="ProfileUpdated"/> to the taker alone (<c>set_cry</c>, BonusTakeModel.java:49-58).
    /// </summary>
    public const string BattleBonusTaken = "battle.bonus.taken";

    /// <summary>
    /// Server → every member: the bonus, or a gold box still being announced, is gone without a taker — its lifetime ran
    /// out (<c>remove_bonus</c>, BonusesScheduler.java:33-43) or the round finished (<c>battleFinish</c> clears
    /// <c>activeBonuses</c>, BattlefieldModel.java:212-214).
    /// </summary>
    public const string BattleBonusRemoved = "battle.bonus.removed";

    /// <summary>
    /// Server → the sender only: its <see cref="BattleBonusTake"/> was refused (<c>code</c>). Not an <c>error</c>, so it
    /// never becomes a toast; the client re-arms the box's trigger. ASSUMPTION: the reference answers nothing (it
    /// validates nothing, BattlefieldModel.java:256-271).
    /// </summary>
    public const string BattleBonusRefused = "battle.bonus.refused";

    /// <summary>
    /// Server → a joiner only, before <see cref="BattleCombatStates"/>: every gold box still
    /// being announced (with the time left to its drop) and every bonus in the air or landed (with its age) —
    /// <c>sendAlreadyDroppedBonuses</c> + its gold <c>create_graffiti</c> (BonusesSpawnService.java:469-485), plus the
    /// announced-but-not-dropped golds the reference forgets. Only sent when there is something in it.
    /// </summary>
    public const string BattleBonusState = "battle.bonus.state";

    // ── chat commands + battle chat (docs/CHAT_COMMANDS_SPEC.md; owner request of 2026-09-24: TankiVerse server commands,
    // battle chat as the decompiled original) ─────────────────────────────────────────────────────────────────────────

    /// <summary>Server → the sender only: the reply to a lobby chat command — the reference's <c>lobby_chat;system;&lt;text&gt;</c> (ChatLobby.java:91, :522).</summary>
    public const string ChatSystem = "chat.system";

    /// <summary>Client → Server: one battle chat line or command — the original's <c>sendMessage(message, teamOnly)</c> (client-to-original BattleChatModel.as:116-119, BattleChatModelServer.as:42-47).</summary>
    public const string BattleChatSend = "battle.chat.send";

    /// <summary>Server → every member (team-only: the sender's team only): one battle chat line — the original's <c>addMessage</c> / <c>addTeamMessage</c> (client-to-original BattleChatModel.as:74-84).</summary>
    public const string BattleChatMessage = "battle.chat.message";

    /// <summary>Server → the sender only: the reply to a battle chat command — <c>sendSystemMessage(text, player)</c> (BattlefieldChatModel.java:335-340).</summary>
    public const string BattleChatSystem = "battle.chat.system";

    // ── supplies: the in-battle inventory and its effects (docs/SUPPLIES_SPEC.md; owner request of 2026-09-24:
    // "rebuild entire supplies system", TankiVerse parity). The server owns every count, cooldown and effect; the client
    // only asks and draws. ─────────────────────────────────────────────────────────────────────────────────────────

    /// <summary>
    /// Client → Server: the player pressed a supply slot — <c>battle;activate_item;&lt;id&gt;;x;y;z</c>
    /// (client-main InventoryItemModel.as:81-84 → BattlefieldPlayerController.java:246-254). Carries the item id and a client
    /// <c>seq</c> the answer echoes; NO position (the server uses the sender's stored pose, SUPPLIES_SPEC.md §2.2). Answered
    /// with <see cref="BattleSupplyUsed"/> or <see cref="BattleSupplyRefused"/> to the sender only.
    /// </summary>
    public const string BattleSupplyUse = "battle.supply.use";

    /// <summary>
    /// Server → the sender only: the use was accepted — the reference's <c>activate_item;&lt;id&gt;</c> (InventoryController.java:122-125)
    /// plus what the reference client derives from it (the cooldown table of ServerInventoryModel.as:85-118 and the slot's
    /// effect time, :128-148): the units left, the slot effect in ms and the cooldowns to start, own first.
    /// </summary>
    public const string BattleSupplyUsed = "battle.supply.used";

    /// <summary>
    /// Server → the sender only: the use was refused with a code. Not an <c>error</c>, so it never becomes a toast — the
    /// reference refuses silently (InventoryController.java:64-84). ASSUMPTION: the reference sends nothing.
    /// </summary>
    public const string BattleSupplyRefused = "battle.supply.refused";

    /// <summary>
    /// Server → every member: a supply effect (repair / armour / damage / nitro) started on a tank, from the inventory or a
    /// crate — <c>enable_effect;&lt;nick&gt;;&lt;id&gt;;&lt;ms&gt;</c> (InventoryController.java:124, BonusTakeModel.java:78-86).
    /// Re-sent with the new duration when a same-type effect replaces a running one (Effect.java:19-42).
    /// </summary>
    public const string BattleEffectStarted = "battle.effect.started";

    /// <summary>
    /// Server → every member: an effect ended — <c>disnable_effect;&lt;nick&gt;;&lt;id&gt;</c> (Effect.java:44-49); reason
    /// <c>expired</c> or <c>cleared</c> (death, round restart, equipment change, joining — clearEffects,
    /// BattlefieldPlayerController.java:351-358).
    /// </summary>
    public const string BattleEffectEnded = "battle.effect.ended";

    /// <summary>
    /// Server → a joiner only, after <see cref="BattleMineState"/> and before <see cref="BattleCombatStates"/>: every running
    /// effect of the battle with its remaining time, and the joiner's own running supply cooldowns — <c>init_effects</c>
    /// (EffectsVisualizationModel.java:25-43, whose fixed 60 000 ms this port replaces by the time left). Only when non-empty.
    /// </summary>
    public const string BattleEffectState = "battle.effect.state";

    // ── mines (docs/SUPPLIES_SPEC.md §1.7, docs/MINES_SPEC.md; owner request of 2026-09-24: TankiVerse parity). Placed by
    // the Mine supply at the owner's stored pose, armed by the server's clock, triggered by the victim's client and
    // validated here (DECISIONS P5). ─────────────────────────────────────────────────────────────────────────────────

    /// <summary>
    /// Client → Server: the local tank touched a mine — <c>battle;mine_hit;&lt;mineId&gt;</c> (client-main BattleMinesModel.as:345-348 →
    /// BattlefieldPlayerController.java:263-266). Validated against the stored pose, the mine's arming and the teams; a win is
    /// <see cref="BattleMineExploded"/> to every member, a refusal <see cref="BattleMineRefused"/> to the sender only.
    /// </summary>
    public const string BattleMineTouch = "battle.mine.touch";

    /// <summary>Server → every member: a mine was laid, unarmed — <c>put_mine</c> (MineActivator.java:24-26, JSONUtils.java:101-109).</summary>
    public const string BattleMinePlaced = "battle.mine.placed";

    /// <summary>Server → every member: the mine armed <c>activationTimeMsec</c> 2 000 ms after it was laid — <c>activate_mine</c> (MineActivator.java:28-35).</summary>
    public const string BattleMineArmed = "battle.mine.armed";

    /// <summary>Server → every member: a mine blew up under a tank — <c>hit_mine;&lt;mineId&gt;;&lt;victim&gt;</c> (BattleMinesModel.java:92-108). Sent only for a valid touch.</summary>
    public const string BattleMineExploded = "battle.mine.exploded";

    /// <summary>
    /// Server → every member: an owner's mines are gone (death, leave, equipment change, team switch) —
    /// <c>remove_mines;&lt;owner&gt;</c> (BattleMinesModel.java:84-90). Only when at least one mine went.
    /// </summary>
    public const string BattleMineRemoved = "battle.mine.removed";

    /// <summary>Server → the sender only: its <see cref="BattleMineTouch"/> was refused with a code. ASSUMPTION: the reference answers nothing.</summary>
    public const string BattleMineRefused = "battle.mine.refused";

    /// <summary>
    /// Server → a joiner only, after <see cref="BattleBonusState"/>: every mine of the battle with its arming state —
    /// <c>init_mines</c> (BattleMinesModel.java:46-48), plus the armed flag the reference loses. Only when non-empty.
    /// </summary>
    public const string BattleMineState = "battle.mine.state";

    // ── spectator mode (docs/BATTLE_SPEC.md §8.9, docs/PROTOCOL.md; owner request of 2026-09-26: the reference's admin
    // spectator, TankiVerse parity). Admin only: the reference ignores `enter_battle_spectator` from a TypeUser.DEFAULT
    // (server-main/.../lobby/LobbyManager.java:279-284). ──────────────────────────────────────────────────────────────

    /// <summary>
    /// Client → Server, <c>{ battleId }</c>: watch a battle without a seat — <c>lobby;enter_battle_spectator;&lt;battleId&gt;</c>
    /// (LobbyManager.java:662-673 <c>enterInBattleBySpectator</c>). Answered with <see cref="BattleJoined"/> carrying
    /// <c>spectator: true</c> and no <c>team</c> (the reference's <c>init_battle_model</c> with <c>"spectator": true</c>,
    /// JSONUtils.java:699-707), then <see cref="BattleUpserted"/> of that battle to the spectator alone, then the same
    /// late-join snapshot sequence a <see cref="BattleJoin"/> gets. Refusals: <c>forbidden</c> (not an admin),
    /// <c>battle_not_found</c>, <c>already_in_battle</c> (seated or already spectating — ASSUMPTION S2).
    /// </summary>
    public const string BattleSpectate = "battle.spectate";

    /// <summary>
    /// Server → every player AND spectator of the battle: one chat line typed by a spectator — the reference's
    /// <c>spectator_message</c> (<c>CHAT_SPECTATOR_COMAND</c>, SpectatorChatModel.java:172, sent through
    /// <c>sendToAllPlayers</c>, BattlefieldModel.java:508-518; rendered by client-main ChatModel.as:181-184). Payload
    /// <see cref="Arena.Contracts.Chat.BattleSpectatorMessagePayload"/>.
    /// </summary>
    public const string BattleSpectatorMessage = "battle.spectator.message";
}
