using System.Text.Json.Serialization;
using Arena.Contracts.Battles;
using Arena.Contracts.Chat;
using Arena.Contracts.Players;

namespace Arena.Contracts.Realtime;

/// <summary>
/// Server → client payload records (PROTOCOL.md → WebSocket → Server → Client), and — from the combat layer down —
/// the client → server request records of the in-battle messages as well (WEAPONS_SPEC.md §5.3). The lobby's
/// request records sit next to their domain (<see cref="Battles.CreateBattleRequest"/>, <see cref="Chat.SendChatRequest"/>);
/// the combat ones are kept here with the answers they produce because the two halves of §5.3/§5.4 only make sense read
/// together, and every one of them needs <see cref="Vector3Dto"/>.
/// </summary>
public sealed record WelcomePayload(PlayerProfileDto Player, DateTime ServerTimeUtc);

public sealed record EmptyPayload
{
    public static EmptyPayload Instance { get; } = new();
}

/// <summary>
/// <c>heartbeat</c>: the round-trip probe the client answers with <c>heartbeat.ack</c> carrying the same
/// <paramref name="Id"/> (BATTLE_HUD_SPEC.md §3). <paramref name="PingMs"/> is the value the server currently publishes
/// for this player (null until the first answer, and again once the session goes stale), so a client always knows its
/// own ping — the same number everyone else sees in the scoreboard. <paramref name="IntervalMs"/> is how often the next
/// one is due.
/// </summary>
public sealed record HeartbeatPayload(int Id, int? PingMs, int IntervalMs);

public sealed record ChatHistoryPayload(IReadOnlyList<ChatMessageDto> Messages);

public sealed record ChatMessagePayload(ChatMessageDto Message);

public sealed record BattlesSnapshotPayload(IReadOnlyList<BattleDto> Battles);

public sealed record BattleUpsertedPayload(BattleDto Battle);

public sealed record BattleRemovedPayload(string BattleId);

public sealed record BattleCreatedPayload(BattleDto Battle);

/// <summary>
/// <c>battle.joined</c>. For a player: <c>{ battleId, team }</c>, unchanged since 0.1.0. For a spectator (0.2.1,
/// docs/BATTLE_SPEC.md §8.9): <c>{ battleId, spectator: true }</c> with NO <c>team</c> key — the reference's
/// <c>init_battle_model</c> with <c>"spectator": true</c> carries no team either (server-main JSONUtils.java:699-707).
/// <see cref="ArenaJson"/> omits nulls, so a player's frame is byte-identical to before.
/// </summary>
public sealed record BattleJoinedPayload(string BattleId, Team? Team, bool? Spectator = null);

public sealed record BattleLeftPayload(string BattleId, string? Reason = null);

public sealed record ProfileUpdatedPayload(PlayerProfileDto Player);

/// <summary>
/// <c>garage.updated</c> (Server → that player alone; owner request of 2026-10-25): the garage changed without the player asking —
/// the Premium paint granted by <c>/addprem</c>, or taken back (and the default paint mounted in its place) when the Premium ran
/// out. <paramref name="Garage"/> is the whole state, the same one <c>GET /api/garage/me</c> answers. The garage is REST-only
/// otherwise; this is the one server-initiated push of it.
/// </summary>
public sealed record GarageUpdatedPayload(Arena.Contracts.Garage.GarageStateDto Garage);

/// <summary>
/// <c>profile.rank.up</c> (docs/EXPERIENCE_2015.md §7): <paramref name="Player"/> is the profile after the change (the same
/// one the preceding <c>profile.updated</c> carried), <paramref name="RankBefore"/> / <paramref name="RankAfter"/> the rank
/// indexes 1..31, <paramref name="Ranks"/> every rank reached on the way, ascending (one award can cross several),
/// <paramref name="RewardCrystals"/> the rank-up crystals already credited (included in <c>player.crystals</c>), and
/// <paramref name="Source"/> what raised the experience: <c>battle</c>, <c>addscore</c> or <c>promo</c>.
/// </summary>
public sealed record ProfileRankUpPayload(
    PlayerProfileDto Player,
    int RankBefore,
    int RankAfter,
    IReadOnlyList<RankDto> Ranks,
    int RewardCrystals,
    string Source);

// ── combat (WEAPONS_SPEC.md §5.3 / §5.4) ─────────────────────────────────────────

/// <summary>
/// A world-space vector on the wire: three named <see cref="double"/> fields serialised as <c>x</c>, <c>y</c>, <c>z</c>
/// by the shared camelCase policy (WEAPONS_SPEC.md §5.4). Deliberately not a converter over an array — nothing else on
/// this wire carries a vector, and three named fields keep <see cref="ArenaJson.Options"/> as it is.
/// <para>Godot metres, Godot axes (+Y up): the client does the axis swap, never the server.</para>
/// <para>
/// Every component is required on the wire (<see cref="JsonRequiredAttribute"/>): <c>{"x":5,"y":6}</c> fails to decode
/// — and so is <c>invalid_payload</c> wherever a vector is read — instead of arriving as <c>z = 0</c> and putting a tank
/// or a shot on the ground plane with no error anywhere.
/// </para>
/// </summary>
public sealed record Vector3Dto(
    [property: JsonRequired] double X,
    [property: JsonRequired] double Y,
    [property: JsonRequired] double Z);

/// <summary>
/// <c>battle.shot</c>: the trigger's press edge. <c>Modification</c>, <c>Muzzle</c> and <c>ClientTimeMs</c> tolerate an
/// integral JSON float the way <see cref="HeartbeatAckRequest"/> does, because the Godot client stores every JSON number
/// as a float. <c>ClientTimeMs</c> is the shooter's own <c>Time.get_ticks_msec()</c> and is logged, never trusted: the
/// reload gate runs on the server's clock (WEAPONS_SPEC.md §5.6).
/// <para>
/// <c>Dummy</c> (optional, RSC port, docs/RSC_PORT_SPEC.md §3.1.3, §4.10): the shot of a turret whose barrel is under the map —
/// RSC's <c>fire_dummy</c> (railgun, twins, ricochet: <c>O/zoniseg/Gyly.as:165,176-179</c>; <c>O/venu/Duq.as:150-176</c>;
/// <c>O/fatik/Docokesy.as:168-194</c>) — which spends the reload and shows its muzzle but launches nothing and hits nothing.
/// The server relays it on <see cref="BattleShotFiredPayload.Dummy"/> and no <c>battle.hit</c> may spend it.
/// </para>
/// <para>
/// <c>Aimed</c> (optional, shaft only, docs/RSC_PORT_SPEC.md §4.9): false says the shot is a quick one — a tap, or a release
/// during the 500 ms scope activation (<c>O/fonu/Fepiwe.as</c>) — whatever the server's aim clock says; true or absent leaves
/// it to that clock, which never upgrades a quick shot. It only ever lowers the damage, so it needs no check.
/// </para>
/// <para>
/// <c>RocketId</c>, <c>TargetId</c> and <c>SalvoIndex</c> (optional, striker only, docs/STRIKER_SPEC.md section 6): every striker
/// rocket is its own shot. <c>RocketId</c> is the shooter's own id for it (1, 2, 3 ...), which the rocket's <c>battle.hit</c>
/// names, so a hit spends exactly that rocket and never another. <c>SalvoIndex</c> (0..3) says the rocket belongs to a guided
/// salvo, <c>TargetId</c> the tank it homes on; both are absent on the single unguided rocket a tap fires.
/// </para>
/// </summary>
public sealed record BattleShotRequest(
    string? TurretId,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Modification,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Muzzle,
    Vector3Dto? Origin,
    Vector3Dto? Direction,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? ClientTimeMs,
    bool? Dummy = null,
    bool? Aimed = null,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? RocketId = null,
    string? TargetId = null,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? SalvoIndex = null);

/// <summary><c>battle.shot.stop</c>: the release edge. A duplicate release is a no-op, never an error.</summary>
public sealed record BattleShotStopRequest(string? TurretId);

/// <summary>
/// <c>battle.charge</c>: the railgun's press edge (the reference's <c>battle;start_fire</c>, client-main
/// RailgunModel.as:292-295). <c>Modification</c> tolerates an integral JSON float like <see cref="BattleShotRequest"/>'s.
/// No origin and no direction: every receiver draws the charge from the firing tank's own turret, as the reference does
/// (RailgunModel.as:118-121).
/// </summary>
public sealed record BattleChargeRequest(
    string? TurretId,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Modification);

/// <summary>
/// <c>battle.lock</c>: the striker's laser acquisition (docs/STRIKER_SPEC.md section 6). <c>TargetId</c> is the player the laser
/// has just acquired — or acquired again after losing it — and null says the acquisition ended (the laser lost the target, the
/// trigger came up, a salvo was started). The server keeps how long the laser held each target, which is what the salvo's first
/// rocket is checked against. <c>Modification</c> tolerates an integral JSON float like <see cref="BattleChargeRequest"/>'s.
/// </summary>
public sealed record BattleLockRequest(
    string? TurretId,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Modification,
    string? TargetId);

/// <summary>
/// One victim inside a <c>battle.hit</c>. <c>PierceIndex</c> is 0 for the first body a railgun beam went through, 1 for the
/// second and so on; it is required and validated, but the server counts the bodies of the message itself — the railgun's
/// i-th listed victim takes <c>weakeningCoeff^i</c> (docs/RSC_PORT_SPEC.md §4.4) — and does not read it. <c>Distance</c> is the
/// client's own measure that the RSC weakening reads (spec §4.1.2). <c>Direction</c> (optional, a unit vector) is the shell's
/// direction at the hit — twins' shell heading, ricochet's last bounce segment — which its knockback follows (spec §4.1.4);
/// left out, the direction of the shot the hit spends is used.
/// <para>
/// <c>LocalPoint</c> (optional, metres; WC-1): the hit point in the victim tank's own body frame as the shooter drew it,
/// <c>victimBody.global_transform.affine_inverse() * worldHitPoint</c>, sent on every DIRECT entry of smoky, twins, ricochet,
/// railgun (each listed body), thunder (its direct target) and shaft — RSC's <c>BattleUtils.globalToLocal</c> on the victim's body
/// (smoky <c>AS/alternativa/tanks/models/weapon/smoky/Riqicuso.as:175</c>, thunder <c>O/jihadufef/Mihadiwo.as:177</c>, railgun
/// <c>O/zoniseg/Nel.as:261</c>, shaft <c>AS/alternativa/tanks/models/weapon/shaft/Fofewago.as:107</c>). Every component must be
/// finite and within ±10 m (<c>CombatService.MaxHitLocalPointMetres</c>), else the whole <c>battle.hit</c> is
/// <c>invalid_payload</c>. The server relays it on <see cref="BattleDamagedPayload.LocalPoint"/>.
/// </para>
/// <para>
/// <c>Pellets</c> (optional, hammer only): how many of the volley's twenty pellets this victim took, 1 to
/// <c>CombatService.HammerPelletCount</c> (anything else is <c>invalid_payload</c>). The server rolls the row's damage for a whole
/// volley and gives the victim <c>Pellets / 20</c> of it, and of the row's impulse; left out, the victim took them all. The
/// pellets of one message are shared out in order — the total never exceeds twenty — so no report is worth more than a volley.
/// </para>
/// </summary>
public sealed record BattleHitTargetDto(
    string? PlayerId,
    Vector3Dto? Point,
    double? Distance,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? PierceIndex,
    Vector3Dto? Direction = null,
    Vector3Dto? LocalPoint = null,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Pellets = null);

/// <summary>
/// <c>battle.hit</c>: one message for every weapon. A hitscan sends one target; railgun sends the whole pierce line in order
/// and shaft its one target; thunder sends the main target first and then its splash victims; the stream weapons send
/// everything their cone found and set <c>TickPeriod</c>. <c>StaticPoint</c> is the terminal point when the shot ended on the
/// map instead of on a tank — thunder's explosion there (docs/RSC_PORT_SPEC.md §4.5); the server draws no decals, which are
/// the client's business. <c>Aimed</c> (optional, shaft only): false scores the shot as a quick one whatever the server's aim
/// clock says (spec §4.9). <c>RocketId</c> (optional, striker only): the rocket that exploded — the id its
/// <c>battle.shot</c> carried. The explosion spends that rocket and no other, once; the target list is thunder's (the tank the
/// rocket struck first, then the splash victims), or only splash victims with <c>StaticPoint</c> set (docs/STRIKER_SPEC.md section 6).
/// </summary>
public sealed record BattleHitRequest(
    string? TurretId,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Modification,
    IReadOnlyList<BattleHitTargetDto>? Targets,
    Vector3Dto? StaticPoint,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? TickPeriod,
    bool? Aimed = null,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? RocketId = null);

/// <summary><c>battle.aim</c>: shaft's zoom mode and its 0..1 scope charge. A negative charge is <c>invalid_payload</c>. The
/// zoom edge only: RSC draws no laser pointer and relays no aim direction (owner decision r8, O-R8).</summary>
public sealed record BattleAimRequest(string? TurretId, bool? Aiming, double? Energy);

/// <summary><c>battle.heat</c>: the vulcan's overheat edge — <c>Burning</c> true when its pool has run dry with the trigger held, false when the trigger comes up.</summary>
public sealed record BattleHeatRequest(string? TurretId, bool? Burning);

/// <summary>
/// <c>battle.shot.fired</c>: the accepted shot, relayed to every member of the battle including the sender. <c>Dummy</c> is true
/// for RSC's <c>fire_dummy</c> (<see cref="BattleShotRequest"/>) and absent otherwise: a receiver shows the muzzle and no shell
/// or beam. <c>RocketId</c>, <c>TargetId</c> and <c>SalvoIndex</c> are the striker's (<see cref="BattleShotRequest"/>), relayed
/// as sent and absent otherwise: a receiver flies its copy of the rocket homing on that tank.
/// </summary>
public sealed record BattleShotFiredPayload(
    string PlayerId,
    string TurretId,
    int Modification,
    int Muzzle,
    Vector3Dto Origin,
    Vector3Dto Direction,
    bool? Dummy = null,
    int? RocketId = null,
    string? TargetId = null,
    int? SalvoIndex = null);

/// <summary><c>battle.shot.stopped</c>.</summary>
public sealed record BattleShotStoppedPayload(string PlayerId, string TurretId);

/// <summary><c>battle.charge.started</c>: the accepted charge, relayed to every member of the battle including the sender.</summary>
public sealed record BattleChargeStartedPayload(string PlayerId, string TurretId, int Modification);

/// <summary>
/// <c>battle.lock.changed</c>: the striker's laser of that player acquired <c>TargetId</c>, or — null, hence absent — let go of
/// it. Relayed to every member of the battle, the sender included, so every client shows the beam and the aiming sound on that
/// tank's turret.
/// </summary>
public sealed record BattleLockChangedPayload(string PlayerId, string TurretId, string? TargetId);

/// <summary>
/// <c>battle.damaged</c>: one victim's resolved hit. <c>Health</c> lands in the client's <c>PlayerTank.set_health()</c>;
/// <c>Impulse</c>, <c>Point</c> and <c>Direction</c> land in <c>PlayerTank.apply_weapon_hit()</c>.
/// <para>
/// <c>Impulse</c> is in <b>newton-seconds</b>, ready to apply. For the nine RSC turrets it is the RSC point formula of
/// docs/RSC_PORT_SPEC.md §4.1.4 × <b>1 650 N·s</b> per point (<c>CombatService.RscImpulseNewtonSecondsPerCoeff</c>, spec §1.6):
/// smoky / twins / ricochet <c>impactForce · W(d)</c>, railgun <c>impactForce · weakeningCoeff^i</c>, thunder
/// <c>impactForce · W(d_shot)</c> on the direct target and <c>splash impactForce · W(d_shot) · S(d)</c> on a splash victim,
/// shaft <c>impactForce</c> or the aimed lerp, and 0 for firebird, freeze and isida. Hammer and vulcan keep
/// <c>impactCoeff × 1 500 N·s</c> (<c>CombatService.ImpulseNewtonSecondsPerCoeff</c>). The server scales it because the receiver
/// cannot: this payload names a <c>SourcePlayerId</c> and no turret, so the client has no coefficient to multiply by, and its
/// <c>battle.gd::_on_event_bus_weapon_damaged</c> divides the field by the physics step and applies it as it stands — the
/// same newton-seconds a local shot delivers through <c>Weapon.apply_impulse_coeff</c>. The coefficient never reaches the
/// garage wire.
/// </para>
/// <c>Direction</c> is the direction of the shot that hit (its <c>battle.shot</c>) — for smoky and thunder's direct target the
/// winning ray, that shot's barrel origin → the hit point (spec §4.1.4) — the target's own shell direction when the hit named
/// one, or — a thunder splash victim — radial from the explosion to the victim's centre, which is then <c>Point</c>. <c>Critical</c> is true on smoky's critical hit (spec §4.2) and absent otherwise: the shooter's yellow number
/// (every other client draws the critical from <see cref="BattleCriticalPayload"/>).
/// <para>
/// Audience (WC-5): the victim, the source, every spectator and, in a team mode, every member of the victim's team — RSC's
/// <c>change_health</c> to the tank, the spectators and its teammates (<c>K/battles/BattleTank.kt:340-357</c>) and
/// <c>damage_tank</c> to the source (<c>K/battles/DamageProcessor.kt:92-94</c>). Another member learns nothing of that tank's
/// health; <see cref="BattleHealedPayload"/> goes to the same audience.
/// </para>
/// <para>
/// Where the victim's own client applies the push (WC-2), first rule that holds:
/// <list type="number">
/// <item><c>LocalPoint</c> present — a direct hit of smoky, twins, ricochet, railgun, thunder or shaft: the shooter's point in the
/// victim's own body frame, relayed from <see cref="BattleHitTargetDto.LocalPoint"/>; applied at
/// <c>tank.global_transform * localPoint</c>, as RSC's receivers turn it back with <c>BattleUtils.localToGlobal</c> on their own
/// body (<c>Riqicuso.as:120</c>, <c>O/jihadufef/Mihadiwo.as:157</c>, <c>O/zoniseg/Nel.as:172</c>, <c>Fofewago.as:158</c>).</item>
/// <item><c>AtCentre</c> true — a thunder splash victim: at the tank's own centre of mass, no lever arm, no torque (RSC pushes at
/// <c>body.state.position</c>, <c>O/buzoduhe/Lyfiqok.as:84</c>).</item>
/// <item>Otherwise at the world <c>Point</c>: hammer, vulcan, the striker and the mines, unchanged (decision D3).</item>
/// </list>
/// Both are absent unless set. <c>Point</c> stays the world point either way (the damage number's anchor, the effects). The
/// message whose <c>Health</c> is 0 still carries the whole impulse, for the victim's client to apply before the death (WC-4;
/// RSC pushes at the contact while the tank is alive, <c>AS/alternativa/tanks/battle/objects/tank/Tank.as:421-429</c>).
/// </para>
/// </summary>
public sealed record BattleDamagedPayload(
    string PlayerId,
    double Health,
    double MaxHealth,
    string SourcePlayerId,
    double Damage,
    double Impulse,
    Vector3Dto Point,
    Vector3Dto Direction,
    bool? Critical = null,
    Vector3Dto? LocalPoint = null,
    bool? AtCentre = null);

/// <summary>
/// <c>battle.critical</c> (WC-6): smoky's critical hit on <c>PlayerId</c> by <c>SourcePlayerId</c>, an enemy hit or a teammate's
/// push alike, to every audience member of the battle but the shooter, who draw the critical-hit effect at the victim — RSC
/// relays the <c>ShotTarget</c> with <c>isCritical</c> to everyone but the shooter (<c>K/battles/weapons/SmokyWeaponHandler.kt:59-60</c>)
/// and the remote smoky draws it at the struck body (<c>AS/alternativa/tanks/models/weapon/smoky/Tujepeku.as:83-86</c>). The
/// shooter's own yellow number comes from <see cref="BattleDamagedPayload.Critical"/>.
/// </summary>
public sealed record BattleCriticalPayload(string PlayerId, string SourcePlayerId);

/// <summary>
/// <c>battle.healed</c>: isida. Separate from <see cref="BattleDamagedPayload"/> so the HUD can colour it and so a heal
/// never triggers a hit reaction.
/// </summary>
public sealed record BattleHealedPayload(
    string PlayerId,
    double Health,
    double MaxHealth,
    string SourcePlayerId,
    double Amount);

/// <summary>
/// <c>battle.killed</c>. <c>KillerId</c> is null — and therefore absent — for a self-destruct, a fall, a vulcan burn and the
/// striker's own burst; it is the victim's own id for a self-kill by one of the nine RSC turrets (thunder's own splash, a
/// ricochet rebound), as RSC's <c>killBy(self)</c> names it (<c>K/battles/BattleTank.kt:113-119</c>; WC-7).
/// </summary>
public sealed record BattleKilledPayload(string VictimId, string? KillerId, string TurretId, int RespawnInMs);

// ── respawn lifecycle (docs/BATTLE_LIFECYCLE.md "Respawn"; owner request of 2026-09-24: TankiVerse parity) ─────────────

/// <summary>
/// The four life states a tank is in, as <see cref="BattleCombatStatePayload.State"/> spells them. The reference's
/// <c>TankState</c> has three (server-main/.../battles/tanks/TankState.java:4-6): <c>suicide</c> is
/// <see cref="Dead"/>, <c>newcome</c> is <see cref="Newcome"/> (on the field, semi-transparent, cannot fire, cannot be
/// hit) and <c>active</c> is <see cref="Active"/>. <see cref="Joining"/> is the port's name for the reference's
/// initial <c>newcome</c> before the first spawn (Tank.java:62): in the battle, not yet on the field.
/// </summary>
public static class TankLifeStates
{
    public const string Joining = "joining";
    public const string Dead = "dead";
    public const string Newcome = "newcome";
    public const string Active = "active";
}

/// <summary>
/// One member's authoritative health and life state, including tanks that died before this client joined — the
/// reference's <c>init_tank.state</c> (BattlefieldModel.java:469-482). <c>Alive</c> is <c>State</c> newcome or active.
/// <c>Incarnation</c> is the life the state is about (the pose stream's own number; the next life's while dead).
/// <c>RespawnInMs</c> is how long a dead tank has until its spawn (0 when not scheduled — a dead tank during a round's
/// intermission, or one waiting for its <c>battle.ready</c>); <c>ActivationInMs</c> how long a newcome tank has before
/// the server activates it (0 otherwise; WC-8). <c>SlowFactor</c> (RSC port, docs/RSC_PORT_SPEC.md §4.7) is the freeze slow
/// (0.3) from a freeze's first tick until 3.5 s after the last freeze let go, and absent — 1.0 — otherwise, as
/// <c>battle.temperature</c> carries it.
/// </summary>
public sealed record BattleCombatStatePayload(
    string PlayerId,
    double Health,
    double MaxHealth,
    bool Alive,
    string State,
    int Incarnation,
    int RespawnInMs,
    int ActivationInMs,
    double Temperature = 0,
    bool Burning = false,
    double? SlowFactor = null);

public sealed record BattleCombatStatesPayload(IReadOnlyList<BattleCombatStatePayload> States);

/// <summary>
/// <c>battle.respawned</c>: <c>spawn</c> + <c>change_health</c> (TankRespawnScheduler.java:135-137,
/// JSONUtils.parseSpawnCommand :244-260). <c>Position</c> is the server-picked spawn point in metres, on the ground —
/// the client adds the reference's 2 m lift (TankModel.as:769) — and <c>Yaw</c> its heading; the hub always sets both
/// (a map for which the spawn catalog yields no point retries the prepare and never spawns, as RSC; SD-28), and a client that
/// meets one without them picks a marker of its own map. <c>ActivationDelayMs</c>
/// is how long the tank stays a phantom: 3 000 ms, after which the server itself sends <c>battle.activated</c> (RSC
/// <c>delay(3000)</c> → <c>activate()</c>, <c>K/commands/handlers/BattleHandler.kt:170-171</c>; owner decision r11, WC-8).
/// <c>Loadout</c> is what the tank is built from, so a client can check it against the roster row.
/// </summary>
public sealed record BattleRespawnedPayload(
    string PlayerId,
    int Incarnation,
    double Health,
    double MaxHealth,
    Vector3Dto? Position,
    double? Yaw,
    int ActivationDelayMs,
    TankLoadoutDto? Loadout);

/// <summary>
/// <c>battle.spawn.prepare</c>, to the dead player only: <c>prepare_to_spawn;&lt;id&gt;;x@y@z@rot</c>
/// (TankRespawnScheduler.java:96, :102). The same point <see cref="BattleRespawnedPayload"/> will carry 4 000 ms later
/// (RSC's fly camera 3 000 ms and <c>delay(1000)</c>: <c>AS/alternativa/tanks/models/tank/spawn/Pipujic.as:30-32</c>,
/// <c>K/commands/handlers/BattleHandler.kt:167</c>).
/// </summary>
public sealed record BattleSpawnPreparePayload(int Incarnation, Vector3Dto? Position, double? Yaw);

/// <summary>
/// <c>battle.activated</c>: the <c>activate_tank;&lt;id&gt;</c> broadcast (<c>K/battles/BattleTank.kt:64-77</c>), sent by the
/// server on its own clock 3 000 ms after the tank's <c>battle.respawned</c> (<c>K/commands/handlers/BattleHandler.kt:170-171</c>;
/// WC-8). No client asks for it.
/// </summary>
public sealed record BattleActivatedPayload(string PlayerId, int Incarnation);

/// <summary><c>battle.aim.changed</c>: other clients start (or stop) the shaft's zoom loop on that tank's turret,
/// as the original's <c>RemoteShaftWeapon.startManualTargeting</c> does; the hull stays drawn (docs/WEAPONS_SPEC.md §2.13).
/// The player and the zoom edge only — RSC relays no aim direction (<c>laserPointerBlueColor</c> / <c>laserPointerRedColor</c>,
/// <c>D/shots-data.json:57-58</c>, have no reader; owner decision r8, O-R8).</summary>
public sealed record BattleAimChangedPayload(string PlayerId, bool Aiming);

/// <summary><c>battle.heat.changed</c>: every client paints that tank red (or stops).</summary>
public sealed record BattleHeatChangedPayload(string PlayerId, bool Burning);

// ── tank state (PROTOCOL.md → battle.tank.state) ─────────────────────────────────

/// <summary>
/// An orientation on the wire: four named <see cref="double"/> fields (<c>x</c>, <c>y</c>, <c>z</c>, <c>w</c>), the
/// same shape and the same reasoning as <see cref="Vector3Dto"/>. It is the hull's <em>global basis</em> as Godot
/// reports it, in Godot axes; the server never composes or normalises it, it only checks that it is close enough to a
/// unit quaternion to be one (<c>TankStateService.MinQuaternionLengthSquared</c> .. <c>MaxQuaternionLengthSquared</c>).
/// Every component is required on the wire, as on <see cref="Vector3Dto"/>: a missing <c>w</c> must not decode as 0.
/// </summary>
public sealed record QuaternionDto(
    [property: JsonRequired] double X,
    [property: JsonRequired] double Y,
    [property: JsonRequired] double Z,
    [property: JsonRequired] double W);

/// <summary>
/// <c>battle.tank.state</c>, client → server: one sample of the sender's own tank. Every member is nullable in the
/// record and required on the wire, so that a missing one is <c>invalid_payload</c> instead of a silent zero.
/// <c>Seq</c>, <c>Incarnation</c>, <c>SentMs</c>, <c>Throttle</c> and <c>Steer</c> tolerate an integral JSON float the
/// way <see cref="BattleShotRequest"/> does, because the Godot client stores every JSON number as a float.
/// <para>
/// <c>Seq</c> is a per-sender counter, strictly increasing inside one battle, that a <c>Snap</c> message may restart.
/// <c>Incarnation</c> is the sender's respawn count (the original's <c>Tank.incarnation</c>). <c>Snap</c> marks a
/// teleport — the first state after joining or spawning and the first after every respawn — which receivers must not
/// interpolate into. <c>SentMs</c> is the sender's own <c>Time.get_ticks_msec() &amp; 0x7FFFFFFF</c>: receivers use it
/// for clock alignment, and the server never trusts, checks or rewrites it beyond "is an integer".
/// <c>Position</c> is the body origin in world metres, <c>Rotation</c> the hull's global orientation,
/// <c>LinearVelocity</c> is m/s and <c>AngularVelocity</c> rad/s. <c>TurretYaw</c> is hull-relative radians wrapped to
/// −π..π, <c>TurretRate</c> rad/s (its sign drives the turret-motor sound), and <c>Throttle</c> and <c>Steer</c> are the
/// drive controls after every lock, each −1, 0 or 1 (the engine sound).
/// </para>
/// <para>
/// <c>Carrier</c> is the one OPTIONAL member (<see cref="TankCarrierDto"/>): present only while the sender's tank rides
/// another tank. A message without it is the message of every earlier client.
/// </para>
/// </summary>
public sealed record BattleTankStateRequest(
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Seq,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Incarnation,
    bool? Snap,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? SentMs,
    Vector3Dto? Position,
    QuaternionDto? Rotation,
    Vector3Dto? LinearVelocity,
    Vector3Dto? AngularVelocity,
    double? TurretYaw,
    double? TurretRate,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Throttle,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Steer,
    TankCarrierDto? Carrier = null);

/// <summary>
/// The optional <c>carrier</c> member of <c>battle.tank.state</c> (docs/RSC_PORT_SPEC.md §6.2 R6, owner decision O-C4):
/// the tank the sender's tank is RIDING — at least half of its grounded wheels stand on it — and the sender's pose and
/// velocities in that tank's frame, as the sender's client sees that tank. <c>PlayerId</c> is the carrier's player;
/// <c>Position</c> (metres) and <c>Rotation</c> are the rider's body origin and orientation in the carrier's frame,
/// <c>LinearVelocity</c> (m/s) and <c>AngularVelocity</c> (rad/s) their rates in that frame. Receivers draw the rider at
/// the carrier's drawn pose × this pose, so it looks attached; the absolute pose beside it is unchanged and is still what
/// the server stores, checks and bounds.
/// <para>
/// ASSUMPTION, all of it: this is NOT in RSC, which simulates every remote tank locally and so needs no such frame
/// (<c>AS/alternativa/tanks/models/tank/TankModel.as:393-416,872-892</c>); it is Arena's way to make a rider look attached
/// with pose streams. The server relays it unchanged when it agrees with the server's own pose of the carrier, and relays
/// the state without it when it does not — the carrier has no pose in this battle, or the rider's world position is more
/// than 5 m plus 0.5 s of the carrier's speed from where the frame puts it (<c>TankStateService.WithCheckedCarrier</c>); a
/// receiver given no carrier draws the absolute pose. Every member is required on the wire when the object is present
/// (<see cref="JsonRequiredAttribute"/>), like a vector's components.
/// </para>
/// </summary>
public sealed record TankCarrierDto(
    [property: JsonRequired] string PlayerId,
    [property: JsonRequired] Vector3Dto Position,
    [property: JsonRequired] QuaternionDto Rotation,
    [property: JsonRequired] Vector3Dto LinearVelocity,
    [property: JsonRequired] Vector3Dto AngularVelocity);

/// <summary>
/// <c>battle.tank.state</c>, server → every other member of the battle: exactly the request's members plus the
/// <c>PlayerId</c> of the tank they belong to. The values are relayed untouched — nothing is re-quantised and
/// <c>SentMs</c> is not rewritten — and the sender is deliberately not among the recipients (the original echoes to
/// everybody and filters on the client, TankModel.as:651-656; here the sender simply does not receive it). It is also the
/// element of <see cref="BattleTankStatesPayload"/>, and the record <c>TankStateService</c> stores. <c>Carrier</c> is the
/// request's optional <see cref="TankCarrierDto"/>, relayed as sent and omitted from the JSON when the sender sent none
/// (<c>ArenaJson</c> never writes a null), so a state without one has exactly the thirteen members it always had.
/// </summary>
public sealed record BattleTankStatePayload(
    string PlayerId,
    int Seq,
    int Incarnation,
    bool Snap,
    int SentMs,
    Vector3Dto Position,
    QuaternionDto Rotation,
    Vector3Dto LinearVelocity,
    Vector3Dto AngularVelocity,
    double TurretYaw,
    double TurretRate,
    int Throttle,
    int Steer,
    TankCarrierDto? Carrier = null);

/// <summary>
/// <c>battle.tank.states</c>: the late-join snapshot, to the joiner only — the latest stored state of every other member
/// of the battle. Never sent empty.
/// </summary>
public sealed record BattleTankStatesPayload(IReadOnlyList<BattleTankStatePayload> States);

/// <summary>
/// <c>battle.tank.separate</c>, server → the owner of one of two tanks whose stored poses have overlapped by at least
/// 0.25 m for a second: move out along <c>Normal</c> (horizontal, unit, from <c>OtherPlayerId</c>'s tank toward the
/// receiver's; <c>y</c> is always 0) of an overlap of <c>Depth</c> metres, for the receiver's life <c>Incarnation</c>. A hint,
/// never a teleport (docs/PROTOCOL.md "battle.tank.separate").
/// </summary>
public sealed record BattleTankSeparatePayload(string OtherPlayerId, Vector3Dto Normal, double Depth, int Incarnation);
