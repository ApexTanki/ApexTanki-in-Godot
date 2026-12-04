using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// WEAPONS_SPEC.md §5.6 — the authoritative combat layer: the reload and tick clocks, the damage roll, the pierce
/// falloff, thunder's splash, isida's heal, kills and respawn. The damage roll is injected, so every number below is
/// exact; the clock is a <see cref="FakeTimeProvider"/>, so nothing sleeps.
/// </summary>
public sealed class CombatServiceTests : IDisposable
{
    private const string BattleId = "b-1";
    private const string OtherBattleId = "b-2";
    private const string Shooter = "p-shooter";
    private const string Victim = "p-victim";
    private const string Bystander = "p-bystander";

    // The numbers below are RSC's (owner decision of 2026-10-18, docs/RSC_PORT_SPEC.md D6), the M0 row unless a test says
    // otherwise: W/ = RSC Server/src/main/resources/data/garage/items/weapons/default/<rscId>.json, SD = …/data/shots-data.json.
    // They are typed here on purpose: data that drifts must break these tests, not be followed by them.
    //
    // smoky m0: damage.range 210–330 (W/smoky.json:53-54), reload 1 848 ms (SD:662).
    private const double SmokyMaxDamage = 330.0;
    private const double SmokyReloadSeconds = 1.848;

    /// <summary>
    /// What an unpierced smoky m0 hit inside its weakening's <c>from</c> (44.35 m, W/smoky.json:57) puts on
    /// <c>battle.damaged.impulse</c>: <c>physics.impactForce</c> 1.75 points (W/smoky.json:65) × W = 1 × 1 650 N·s per point
    /// (CombatService.RscImpulseNewtonSecondsPerCoeff, docs/RSC_PORT_SPEC.md §1.6, §4.1.4). The literal is here on purpose —
    /// restating the multiplication would pin nothing.
    /// </summary>
    private const double SmokyImpulseNewtonSeconds = 2887.5;

    /// <summary>railgun m0: <c>physics.impactForce</c> 3.6958 points (W/railgun.json:65) × 1 650 = 6 098.07 N·s. Damage 420–810
    /// (W/railgun.json:58-59).</summary>
    private const double RailgunImpulseNewtonSeconds = 6098.07;

    private const double RailgunMaxDamage = 810.0;

    /// <summary>railgun m0 reload 5 846 ms (SD:367).</summary>
    private const double RailgunReloadSeconds = 5.846;

    /// <summary>railgun m0 charge: <c>special_entity.chargingTimeMsec</c> 1 160 ms (SD:371; docs/RSC_PORT_SPEC.md §4.4).</summary>
    private const int RailgunChargeMs = 1160;

    /// <summary>railgun m0 pierce coefficient: <c>special_entity.weakeningCoeff</c> 0.3536 (SD:372).</summary>
    private const double RailgunPierceCoeff = 0.3536;

    /// <summary>twins m0 reload 250 ms (SD:607), the same on every modification.</summary>
    private const int TwinsReloadMs = 250;

    /// <summary>thunder m0 damage.range 360–510 (W/thunder.json:60-74).</summary>
    private const double ThunderMaxDamage = 510.0;

    // shaft m0: arcade damage 480–540 (W/shaft.json:63-64), SHAFT_AIMING_MODE_MAX_DAMAGE 1 650 (W/shaft.json:25), reload
    // 3 590 ms (SD:28), special_entity charge_rate 124.08 / discharge_rate 254.4 eng/s, fastShotEnergy 443.28, max_energy 1 000
    // (SD:35-54).
    private const double ShaftArcadeMaxDamage = 540.0;
    private const double ShaftAimedMaxDamage = 1650.0;
    private const int ShaftReloadMs = 3590;

    /// <summary>
    /// The shaft's aim drain, eng/s over the 1 000 pool: <c>special_entity.discharge_rate</c> 254.4 (SD:37), 3.93 s from a full
    /// pool.
    /// </summary>
    private const double ShaftDrainPerSecond = 254.4;

    private static readonly CombatLoadout RailgunLoadout = new("railgun", 0, "titan", 0, 420.0);

    private static readonly Vector3Dto Origin = new(0.0, 1.0, 0.0);
    private static readonly Vector3Dto Direction = new(0.0, 0.0, -1.0);
    private static readonly Vector3Dto Point = new(3.0, 1.0, 0.0);

    private readonly FakeTimeProvider _clock = new();
    private readonly FakeLoadouts _loadouts = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private readonly CombatService _combat;

    public CombatServiceTests()
    {
        // The shipped catalog: these tests are about the combat rules, and the numbers they read are the real ones.
        // The roll is pinned to its maximum so a "damage" assertion is an equality, not a range.
        _combat = new CombatService(new GarageCatalog(), _loadouts, logger: null, timeProvider: _clock,
            damageRoll: (_, max) => max);
    }

    private CancellationToken Ct => _timeout.Token;

    // ── the schedule gate of the RSC turrets (CombatService.BurstCreditMs; review of 2026-10-03) ─────────────────────

    [Fact]
    public async Task Twins_TwoShotsANetworkStallDeliversTogether_AreBothAccepted_AndTheRateStaysOnePerPeriod()
    {
        // Twins fires every 250 ms on every modification (RSC reload, SD:607 / :573 / :590 / :537). Shots the client fired at
        // about 289 and 578 ms arrive together at 578 ms: the arrival gate refused the second one (0 ms after the first), the
        // schedule gate takes both — and a third in the same instant is one period ahead of the schedule plus more than the
        // allowance (BurstCreditMs 250 + ClockToleranceMs 50 = 300 ms), so it is refused.
        _loadouts.Set(Shooter, new CombatLoadout("twins", 3, "titan", 0, 420.0));
        Assert.True((await ShootAsync(turretId: "twins", modification: 3)).IsSuccess);
        _clock.AdvanceMilliseconds(578);

        var held = await ShootAsync(turretId: "twins", modification: 3);
        var behind = await ShootAsync(turretId: "twins", modification: 3);
        var third = await ShootAsync(turretId: "twins", modification: 3);

        Assert.True(held.IsSuccess, held.ErrorCode);
        Assert.True(behind.IsSuccess, behind.ErrorCode);
        Assert.Equal(ErrorCodes.TooSoon, third.ErrorCode);
    }

    [Fact]
    public async Task AnRscGun_FiredEveryPeriodLessTheTolerance_IsRefusedOnceTheAllowanceIsSpent()
    {
        // The arrival gate took a shot every (reload − 50 ms) for good: 25 % more twins shells (250 ms, RSC reload SD:607). The
        // schedule moves one period per accepted shot whatever the arrivals do, so shots 50 ms early spend the 300 ms allowance
        // in six shots and the seventh is too soon.
        _loadouts.Set(Shooter, new CombatLoadout("twins", 0, "titan", 0, 420.0));
        Assert.True((await ShootAsync(turretId: "twins")).IsSuccess);
        for (var shot = 1; shot <= 6; shot++)
        {
            _clock.AdvanceMilliseconds(TwinsReloadMs - CombatService.ClockToleranceMs);
            Assert.True((await ShootAsync(turretId: "twins")).IsSuccess, $"shot {shot}");
        }

        _clock.AdvanceMilliseconds(TwinsReloadMs - CombatService.ClockToleranceMs);
        Assert.Equal(ErrorCodes.TooSoon, (await ShootAsync(turretId: "twins")).ErrorCode);
    }

    [Fact]
    public async Task Hammer_KeepsTheArrivalGate_NoAllowance()
    {
        // Decision D3: hammer's gate is an arrival gate — a period after the ARRIVAL of the shot before, 50 ms of tolerance, no burst
        // allowance. The period is the clip's: 800 ms between its three rounds (TLVK Reload's ShotgunWeapon.reloadTime), the row's
        // reload — 2.5 s at M0 — after the third (its drum).
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, 420.0));
        const int drumMs = 2500;
        var roundGapMs = (int)CombatService.HammerRoundGapMs;
        Assert.True((await ShootAsync(turretId: "hammer")).IsSuccess);
        _clock.AdvanceMilliseconds(roundGapMs - CombatService.ClockToleranceMs - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await ShootAsync(turretId: "hammer")).ErrorCode);
        _clock.AdvanceMilliseconds(1);
        Assert.True((await ShootAsync(turretId: "hammer")).IsSuccess);
        _clock.AdvanceMilliseconds(roundGapMs);
        Assert.True((await ShootAsync(turretId: "hammer")).IsSuccess); // the third round
        _clock.AdvanceMilliseconds(drumMs - CombatService.ClockToleranceMs - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await ShootAsync(turretId: "hammer")).ErrorCode);
        _clock.AdvanceMilliseconds(1);
        Assert.True((await ShootAsync(turretId: "hammer")).IsSuccess);
    }

    public void Dispose() => _timeout.Dispose();

    // ── loadout and health ───────────────────────────────────────────────────────

    [Fact]
    public async Task EnsureCombatant_StartsAliveAtTheHullsArmour()
    {
        _loadouts.Set(Shooter, new CombatLoadout("smoky", 0, "titan", 0, 420.0));

        var combatant = await _combat.EnsureCombatantAsync(BattleId, Shooter, Ct);

        Assert.True(combatant.IsAlive);
        Assert.Equal(420.0, combatant.MaxHealth);
        Assert.Equal(420.0, combatant.Health);
        Assert.Equal("smoky", combatant.TurretId);
        Assert.Equal(0, combatant.Kills);
    }

    [Fact]
    public async Task EnsureCombatant_ReadsTheLoadoutOncePerBattle()
    {
        await _combat.EnsureCombatantAsync(BattleId, Shooter, Ct);
        await _combat.EnsureCombatantAsync(BattleId, Shooter, Ct);

        Assert.Equal(1, _loadouts.Reads(Shooter));
    }

    // ── the reload clock (§5.6) ──────────────────────────────────────────────────

    [Fact]
    public async Task Shot_BeforeTheReloadClockAllowsIt_IsTooSoon()
    {
        var first = await ShootAsync();
        _clock.AdvanceMilliseconds(500);
        var second = await ShootAsync();

        Assert.True(first.IsSuccess, first.ErrorCode);
        Assert.False(second.IsSuccess);
        Assert.Equal(ErrorCodes.TooSoon, second.ErrorCode);
    }

    [Fact]
    public async Task Shot_OnceTheReloadClockHasRun_IsAccepted()
    {
        await ShootAsync();
        _clock.Advance(TimeSpan.FromSeconds(SmokyReloadSeconds));

        var second = await ShootAsync();

        Assert.True(second.IsSuccess, second.ErrorCode);
    }

    [Fact]
    public async Task Shot_WithinTheClockTolerance_IsAccepted()
    {
        await ShootAsync();
        _clock.AdvanceMilliseconds((int)Math.Round(SmokyReloadSeconds * 1000) - CombatService.ClockToleranceMs + 1);

        var second = await ShootAsync();

        Assert.True(second.IsSuccess, second.ErrorCode);
    }

    [Fact]
    public async Task Shot_WithATurretTheyHaveNotEquipped_IsWrongTurret()
    {
        var result = await ShootAsync(turretId: "railgun");

        Assert.Equal(ErrorCodes.WrongTurret, result.ErrorCode);
    }

    [Fact]
    public async Task Shot_WithAnotherModificationOfTheEquippedTurret_IsWrongTurret()
    {
        var result = await ShootAsync(modification: 3);

        Assert.Equal(ErrorCodes.WrongTurret, result.ErrorCode);
    }

    [Fact]
    public async Task Shot_FromADeadShooter_IsNotAlive()
    {
        await KillVictimAsync();

        var result = await ShootAsync(playerId: Victim);

        Assert.Equal(ErrorCodes.NotAlive, result.ErrorCode);
    }

    // ── the railgun charge (battle.charge, WEAPONS_SPEC.md §2.13) ────────────────

    [Theory]
    [InlineData(0, 1160)] // special_entity.chargingTimeMsec, SD:371
    [InlineData(1, 1127)] // SD:417
    [InlineData(2, 1093)] // SD:284
    [InlineData(3, 1060)] // SD:310
    public void ChargeMs_IsTheRailgunsRscChargingTimePerModification_AndNoOtherTurretHasOne(int modification, int expected)
    {
        // docs/RSC_PORT_SPEC.md §4.4: the charge is read from the catalog row of the modification, never a 1 200 ms constant.
        Assert.Equal(expected, _combat.ChargeMsOf("railgun", modification));
        Assert.True(CombatService.HasCharge("railgun"));
        Assert.Null(_combat.ChargeMsOf("smoky", modification));
        Assert.Null(_combat.ChargeMsOf("shaft", modification)); // RSC's shaft has no charging time (BC:338-362)
        Assert.Null(_combat.ChargeMsOf("vulcan", modification));
        Assert.False(CombatService.HasCharge("shaft"));
    }

    [Fact]
    public async Task Charge_IsRelayedAtMostOncePerChargeTime_LessTheClockTolerance()
    {
        _loadouts.Set(Shooter, RailgunLoadout);

        var first = await ChargeAsync();
        _clock.AdvanceMilliseconds(1000);
        var flood = await ChargeAsync();
        _clock.AdvanceMilliseconds(RailgunChargeMs - CombatService.ClockToleranceMs - 1000);
        var next = await ChargeAsync();

        Assert.True(first.IsSuccess, first.ErrorCode);
        Assert.Equal(ErrorCodes.TooSoon, flood.ErrorCode);
        Assert.True(next.IsSuccess, next.ErrorCode); // 1 110 ms after the first: the refused one stamped nothing
    }

    [Fact]
    public async Task Charge_EarlierThanTheChargeOfTheNextAcceptableShot_IsTooSoon()
    {
        // The earliest shot the shot gate takes is one reload after the last; its charge began chargingTimeMsec before it.
        _loadouts.Set(Shooter, RailgunLoadout);
        Assert.True((await ShootAsync(turretId: "railgun")).IsSuccess);

        var earliest = (int)Math.Round(RailgunReloadSeconds * 1000) - RailgunChargeMs - CombatService.ClockToleranceMs;
        _clock.AdvanceMilliseconds(earliest - 100);
        var early = await ChargeAsync();
        _clock.AdvanceMilliseconds(100);
        var onTime = await ChargeAsync();

        Assert.Equal(ErrorCodes.TooSoon, early.ErrorCode);
        Assert.True(onTime.IsSuccess, onTime.ErrorCode);
    }

    [Fact]
    public async Task Charge_OfAHeldTrigger_WhoseShotFrameArrivedLate_IsAccepted()
    {
        // A held railgun charges again the moment its reload ends (beam_weapon.gd tick stamps the reload at the shot), so
        // the charge frame leaves one reload after the shot frame. The shot frame 300 ms slower than the charge frame
        // behind it puts the two 300 ms closer on the server's clock (review of 2026-09-26: refused at 50 ms of slack).
        _loadouts.Set(Shooter, RailgunLoadout);
        Assert.True((await ShootAsync(turretId: "railgun")).IsSuccess);

        _clock.AdvanceMilliseconds((int)Math.Round(RailgunReloadSeconds * 1000) - 300);
        var recharge = await ChargeAsync();

        Assert.True(recharge.IsSuccess, recharge.ErrorCode);
    }

    [Fact]
    public async Task Charge_NeitherGatesNorStampsTheShotClock()
    {
        // The reference's railgun `fire` needs no start_fire before it (RailgunModel.java:35-48): a shot with no charge is
        // accepted, and a charge right before a shot changes nothing about it.
        _loadouts.Set(Shooter, RailgunLoadout);
        Assert.True((await ShootAsync(turretId: "railgun")).IsSuccess);
        _clock.Advance(TimeSpan.FromSeconds(RailgunReloadSeconds));

        Assert.True((await ChargeAsync()).IsSuccess);
        Assert.True((await ShootAsync(turretId: "railgun")).IsSuccess);
    }

    [Fact]
    public async Task Charge_WithATurretOrModificationTheyHaveNotEquipped_IsWrongTurret()
    {
        _loadouts.Set(Shooter, RailgunLoadout);
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 420.0));

        var otherModification = await ChargeAsync(modification: 3);
        var notARailgun = await ChargeAsync(playerId: Bystander);

        Assert.Equal(ErrorCodes.WrongTurret, otherModification.ErrorCode);
        Assert.Equal(ErrorCodes.WrongTurret, notARailgun.ErrorCode);
    }

    [Fact]
    public async Task Charge_OfATurretWithNoCharge_IsInvalidPayload()
    {
        var result = await _combat.TryChargeAsync(BattleId, Shooter, "smoky", 0, Ct);

        Assert.Equal(ErrorCodes.InvalidPayload, result.ErrorCode);
    }

    [Fact]
    public async Task Charge_FromADeadTank_AndFromAPhantom_IsNotAlive()
    {
        // The reference relays start_fire only for an "active" tank (BattlefieldPlayerController.java:184-186).
        _loadouts.Set(Victim, new CombatLoadout("railgun", 0, "wasp", 0, 200.0));
        await ShootAsync();
        Assert.Single((await HitAsync([Target(Victim)])).Killed);

        var dead = await ChargeAsync(playerId: Victim);
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        Assert.Single(_combat.TickRespawns().Respawns);
        var phantom = await ChargeAsync(playerId: Victim);

        Assert.Equal(ErrorCodes.NotAlive, dead.ErrorCode);
        Assert.Equal(TankLifeState.Newcome, _combat.TryGetCombatant(Victim)!.State);
        Assert.Equal(ErrorCodes.NotAlive, phantom.ErrorCode);
    }

    // ── damage (recon 05 §2.3, decision D-12) ────────────────────────────────────

    [Fact]
    public async Task Hit_SubtractsTheRolledDamageAndReportsBothHealthValues()
    {
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 420.0));
        await ShootAsync();

        var result = await HitAsync([Target(Victim)]);

        Assert.True(result.IsSuccess, result.ErrorCode);
        var damage = Assert.Single(result.Damaged);
        Assert.Equal(Victim, damage.PlayerId);
        Assert.Equal(Shooter, damage.SourcePlayerId);
        Assert.Equal(SmokyMaxDamage, damage.Damage);
        Assert.Equal(420.0 - SmokyMaxDamage, damage.Health);
        Assert.Equal(420.0, damage.MaxHealth);
        Assert.Equal(SmokyImpulseNewtonSeconds, damage.Impulse, 10);
        Assert.Equal(Point, damage.Point);
        // The push follows the winning ray — the shot's barrel origin (0, 1, 0) → the hit point (3, 1, 0) — not the gun axis
        // battle.shot carried (WP/smoky/Fiwyge.as:136-137; docs/RSC_PORT_SPEC.md §4.1.4).
        Assert.Equal(new Vector3Dto(1.0, 0.0, 0.0), damage.Direction);
        Assert.Empty(result.Killed);
    }

    [Fact]
    public async Task Hit_ThatEmptiesTheHealthBar_ReachesZeroAndKillsExactlyOnce()
    {
        // 200 HP against two 330 HP entries in one message: the first empties the bar, the second finds a dead tank.
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "wasp", 0, 200.0));
        await ShootAsync();

        var result = await HitAsync([Target(Victim), Target(Victim)]);

        Assert.True(result.IsSuccess, result.ErrorCode);
        var damage = Assert.Single(result.Damaged);
        Assert.Equal(0.0, damage.Health);
        var kill = Assert.Single(result.Killed);
        Assert.Equal(Victim, kill.VictimId);
        Assert.Equal(Shooter, kill.KillerId);
        Assert.Equal("smoky", kill.TurretId);
        Assert.Equal(CombatService.RespawnDelayMs, kill.RespawnInMs);
    }

    [Fact]
    public async Task Kill_IncrementsTheKillersCountersAndTheVictimsDeaths()
    {
        var kill = await KillVictimAsync();

        var killer = _combat.GetCounters(Shooter);
        var victim = _combat.GetCounters(Victim);

        Assert.Equal(1, killer.Kills);
        Assert.Equal(0, killer.Deaths);
        // 2015 experience (docs/EXPERIENCE_2015.md §3): the kill's points are the hub's split, not this layer's; the kill
        // carries what the split needs — credited, and the health the shooter took in the window.
        Assert.Equal(0, killer.Score);
        Assert.True(kill.Credited);
        var contributor = Assert.Single(kill.Contributors);
        Assert.Equal(Shooter, contributor.PlayerId);
        Assert.Equal(200.0, contributor.Damage, 6);
        Assert.Equal(0, victim.Kills);
        Assert.Equal(1, victim.Deaths);
        Assert.Equal(0, victim.Score);
    }

    [Fact]
    public async Task Hit_OnADeadVictim_ChangesNothing()
    {
        await KillVictimAsync();
        _clock.Advance(TimeSpan.FromSeconds(SmokyReloadSeconds));
        await ShootAsync();

        var result = await HitAsync([Target(Victim)]);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Empty(result.Damaged);
        Assert.Empty(result.Killed);
        Assert.Equal(1, _combat.GetCounters(Shooter).Kills);
    }

    // ── pierce falloff (docs/RSC_PORT_SPEC.md §4.4) ──────────────────────────────

    [Fact]
    public async Task Pierce_DoesNotApplyToAWeaponThatDoesNotPierce_WhateverPositionTheClientListsAVictimAt()
    {
        // Only the railgun pierces (its weakeningCoeff^i is pinned by Railgun_TargetIOfTheLine_TakesWeakeningCoeffToTheI). The
        // client's list position is meaningless for any other weapon, so it must not weaken the second and third victims.
        _loadouts.Set(Shooter, new CombatLoadout("smoky", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 420.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 420.0));

        await ShootAsync();
        var result = await HitAsync(
        [
            Target(Victim, pierceIndex: 0),
            Target(Bystander, pierceIndex: 1),
            Target(Shooter, pierceIndex: 2),
        ]);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(3, result.Damaged.Length);
        Assert.All(result.Damaged, damage =>
        {
            Assert.Equal(SmokyMaxDamage, damage.Damage);
            Assert.Equal(SmokyImpulseNewtonSeconds, damage.Impulse, 10);
        });
    }

    // ── the impulse unit: newton-seconds (docs/RSC_PORT_SPEC.md §1.6, §4.1.4) ──

    [Fact]
    public async Task Impulse_OfAnUnpiercedSmokyHit_IsTheRscImpactForceTimesSixteenFiftyNewtonSeconds()
    {
        // battle.damaged carries sourcePlayerId and no turretId, so the client cannot recover the impact and applies the
        // field as it stands. The server therefore publishes 1.75 (smoky m0 physics.impactForce, W/smoky.json:65) × 1650 =
        // 2 887.5 N·s — 5e6 (WP/WeaponConst.as:9) × one 33 ms step (BattleRunner.as:28,30) × 0.01 (A-1) — never the bare falloff
        // factor.
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 420.0));
        await ShootAsync();

        var result = await HitAsync([Target(Victim)]);

        var damage = Assert.Single(result.Damaged);
        Assert.Equal(SmokyImpulseNewtonSeconds, damage.Impulse, 10);
        Assert.Equal(1.75 * CombatService.RscImpulseNewtonSecondsPerCoeff, damage.Impulse, 10);
        Assert.Equal(1650.0, CombatService.RscImpulseNewtonSecondsPerCoeff);
        Assert.Equal(1500.0, CombatService.ImpulseNewtonSecondsPerCoeff, 10); // hammer, vulcan and the mines keep it (D3)
    }

    [Fact]
    public async Task Railgun_TargetIOfTheLine_TakesWeakeningCoeffToTheI_OnItsOwnRollAndItsImpulse()
    {
        // docs/RSC_PORT_SPEC.md §4.4, owner decision O-W3: damage_i = R_i · k^i and impulse I · k^i, with railgun m0's
        // k = special_entity.weakeningCoeff 0.3536 (SD:372; the client's pierce factor, O/zoniseg/Gyly.as:182-196).
        // Each target rolls its own R (RailgunWeaponHandler.kt:34-36, A-5); the pinned roll makes both the maximum.
        _loadouts.Set(Shooter, new CombatLoadout("railgun", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "mammoth", 0, 5200.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "mammoth", 0, 5200.0));
        await ShootAsync(turretId: "railgun");

        var result = await HitAsync(
            [Target(Victim, pierceIndex: 0), Target(Bystander, pierceIndex: 1)],
            turretId: "railgun");

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(2, result.Damaged.Length);
        Assert.Equal(RailgunImpulseNewtonSeconds, result.Damaged[0].Impulse, 6);                     // 3.6958 × 1650
        Assert.Equal(RailgunImpulseNewtonSeconds * RailgunPierceCoeff, result.Damaged[1].Impulse, 6); // × k
        Assert.Equal(RailgunMaxDamage, result.Damaged[0].Damage, 6);
        Assert.Equal(RailgunMaxDamage * RailgunPierceCoeff, result.Damaged[1].Damage, 6);
    }

    [Fact]
    public async Task Railgun_M3_PiercesWithItsOwnWeakeningCoeff_NotM0s()
    {
        // The pierce factor is read from the row of the modification: railgun m3's weakeningCoeff is 1 (SD:311), "no loss", so
        // the second body takes the whole of its own roll and of the push — where M0's 0.3536 would have taken two thirds away.
        _loadouts.Set(Shooter, new CombatLoadout("railgun", 3, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "mammoth", 0, 5200.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "mammoth", 0, 5200.0));
        await ShootAsync(turretId: "railgun", modification: 3);

        var result = await HitAsync(
            [Target(Victim, pierceIndex: 0), Target(Bystander, pierceIndex: 1)], turretId: "railgun", modification: 3);

        Assert.Equal(1414.0, result.Damaged[0].Damage, 6);           // railgun m3 damage.range.to (W/railgun.json:545)
        Assert.Equal(1414.0, result.Damaged[1].Damage, 6);           // × M3 pierce 1
        Assert.Equal(7.0 * 1650.0, result.Damaged[0].Impulse, 6);    // physics.impactForce 7 (W/railgun.json:551)
        Assert.Equal(7.0 * 1650.0, result.Damaged[1].Impulse, 6);    // × k = 1
    }

    [Fact]
    public async Task Railgun_AStandingWreckOnTheLine_IsAPiercedBody_ForTheTankBehindIt()
    {
        // r5: a wreck stands for DeathPresentationMs and keeps its WEAPON collision group (RSC_PORT_SPEC O-C2 row;
        // AS/alternativa/tanks/models/tank/TankModel.as:1094,1098), so the penetrating ray goes through it as through any body
        // and the pierce factor multiplies over it (O/zoniseg/Gyly.as:182-196): the tank behind takes R · k¹ and I · k¹ (railgun
        // m0 R 810, W/railgun.json:59; I 3.6958 × 1 650, :65; k 0.3536, SD:372). The wreck itself takes nothing (WC-12). Once it
        // is gone the same line is k⁰.
        const string railgunner = "p-railgunner";
        _loadouts.Set(Shooter, RailgunLoadout);
        _loadouts.Set(railgunner, RailgunLoadout);
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "mammoth", 0, 5200.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "mammoth", 0, 5200.0));
        await _combat.EnsureCombatantAsync(BattleId, Victim, Ct);
        await _combat.EnsureCombatantAsync(BattleId, Bystander, Ct);
        CombatHitTarget[] line = [Target(Victim, pierceIndex: 0), Target(Bystander, distance: 9.0, pierceIndex: 1)];
        Assert.NotNull(_combat.SelfDestruct(Victim));

        _clock.AdvanceMilliseconds(1_000);
        Assert.True((await ShootAsync(turretId: "railgun")).IsSuccess);
        var throughTheWreck = await HitAsync(line, turretId: "railgun");
        _clock.AdvanceMilliseconds(CombatService.DeathPresentationMs - 1_000);
        Assert.True((await ShootAsync(playerId: railgunner, turretId: "railgun")).IsSuccess);
        var wreckGone = await HitAsync(line, shooterId: railgunner, turretId: "railgun");

        var behind = Assert.Single(throughTheWreck.Damaged);
        Assert.Equal(Bystander, behind.PlayerId);
        Assert.Equal(286.416, behind.Damage, 6);          // 810 × 0.3536
        Assert.Equal(2156.277552, behind.Impulse, 6);     // 6 098.07 × 0.3536
        var clear = Assert.Single(wreckGone.Damaged);
        Assert.Equal(Bystander, clear.PlayerId);
        Assert.Equal(RailgunMaxDamage, clear.Damage, 6);
        Assert.Equal(RailgunImpulseNewtonSeconds, clear.Impulse, 6);
    }

    [Fact]
    public async Task Impulse_OfATurretWhoseCatalogRowHasNoImpactCoeff_IsZero()
    {
        // All twelve shipped turrets carry an impactCoeff, so this pins the fallback rather than a shipped row: a
        // GarageModification built without one defaults to 0, and 0 × 1500 is no knockback at all — the damage is untouched.
        var stats = new Dictionary<string, double>(StringComparer.Ordinal)
        {
            ["damageMin"] = 100.0,
            ["damageMax"] = 100.0,
            ["reloadSeconds"] = 1.0,
        };
        var coeffless = new GarageCatalogItem(
            "coeffless",
            GarageCategories.Turret,
            new LocalizedTextDto("Coeffless", "Без коэффициента"),
            new LocalizedTextDto("A turret row with no impactCoeff.", "Ряд пушки без impactCoeff."),
            [new GarageModification(0, 0, "recruit", stats)],
            null);

        var loadouts = new FakeLoadouts();
        loadouts.Set(Shooter, new CombatLoadout("coeffless", 0, "titan", 0, 420.0));
        loadouts.Set(Victim, new CombatLoadout("coeffless", 0, "titan", 0, 420.0));
        var combat = new CombatService(
            new GarageCatalog([coeffless]), loadouts, logger: null, timeProvider: _clock, damageRoll: (_, max) => max);

        await combat.TryShootAsync(BattleId, Shooter, "coeffless", 0, Origin, Direction, Ct);
        var result = await combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "coeffless", 0, [Target(Victim)], null), Ct);

        Assert.True(result.IsSuccess, result.ErrorCode);
        var damage = Assert.Single(result.Damaged);
        Assert.Equal(100.0, damage.Damage);
        Assert.Equal(0.0, damage.Impulse);
    }

    [Fact]
    public async Task Impulse_OfAnIsidaTickAgainstAnEnemy_IsZero()
    {
        // RSC's isida applies no force anywhere in its client classes (O/beteg/*; docs/RSC_PORT_SPEC.md §2.5, §4.8): the
        // 2.5 × 1 500 N·s the 0.2.3 hotfix sent is replaced by 0, whatever the row's (P-PHYS) impactForce says.
        _loadouts.Set(Shooter, new CombatLoadout("isida", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 420.0));
        await ShootAsync(turretId: "isida");

        var result = await HitAsync(
            [Target(Victim, sameTeam: false)],
            turretId: "isida",
            tickPeriodMs: CombatService.StreamTickPeriodMs);

        var damage = Assert.Single(result.Damaged);
        Assert.Equal(0.0, damage.Impulse);
    }

    [Fact]
    public async Task Hit_IntoTheShootersOwnFace_NamesTheShooterAsItsOwnKiller_AndCostsAKill()
    {
        // RSC's self-kill is killBy(self): kill_tank names the tank as its own killer (K/battles/BattleTank.kt:113-119), and the
        // killer's kills drop by one while it has any (:141-145). No credit, no contributors: nothing is paid for it.
        _loadouts.Set(Shooter, new CombatLoadout("smoky", 0, "wasp", 0, 100.0));
        await KillVictimAsync();
        Assert.Equal(1, _combat.GetCounters(Shooter).Kills);
        _clock.Advance(TimeSpan.FromSeconds(SmokyReloadSeconds));
        await ShootAsync();

        var result = await HitAsync([Target(Shooter)]);

        var kill = Assert.Single(result.Killed);
        Assert.Equal((Shooter, Shooter), (kill.VictimId, kill.KillerId));
        Assert.False(kill.Credited);
        Assert.True(kill.Contributors.IsDefaultOrEmpty);
        var counters = _combat.GetCounters(Shooter);
        Assert.Equal((0, 1), (counters.Kills, counters.Deaths));
    }

    [Fact]
    public async Task Hit_IntoTheShootersOwnFace_NeverTakesTheKillsBelowZero()
    {
        // `id == killer.id && killer.player.kills > 0 -> kills - 1`, else unchanged (K/battles/BattleTank.kt:141-145).
        _loadouts.Set(Shooter, new CombatLoadout("smoky", 0, "wasp", 0, 100.0));
        await ShootAsync();

        var result = await HitAsync([Target(Shooter)]);

        Assert.Equal(Shooter, Assert.Single(result.Killed).KillerId);
        var counters = _combat.GetCounters(Shooter);
        Assert.Equal((0, 1), (counters.Kills, counters.Deaths));
    }

    [Fact]
    public async Task Hit_IntoTheStrikersOwnSplash_StaysASuicideWithNoKiller()
    {
        // Decision 1 / ruling B10: the striker is no RSC turret, so its own burst keeps today's suicide — no killer named, no kill
        // taken back. Its rocket bursts on the map 0.5 m from its own tank, inside the full-damage metre (docs/STRIKER_SPEC.md §6).
        _loadouts.Set(Shooter, new CombatLoadout("striker", 0, "titan", 0, 420.0));
        await _combat.EnsureCombatantAsync(BattleId, Shooter, Ct);
        await _combat.EnsureCombatantAsync(BattleId, Victim, Ct);
        var burst = new Vector3Dto(0.0, 1.0, -12.0);
        _combat.SetHealthForTests(BattleId, Victim, 1.0);
        var first = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "striker", 0,
            [new CombatHitTarget(Victim, burst, 3.0, 0, false)], null), Ct);
        Assert.Equal(Shooter, Assert.Single(first.Killed).KillerId);
        Assert.Equal(1, _combat.GetCounters(Shooter).Kills);
        _combat.SetHealthForTests(BattleId, Shooter, 1.0);

        var own = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "striker", 0,
            [new CombatHitTarget(Shooter, burst, 0.5, 0, false)], null, EndedOnMap: true, StaticPoint: burst), Ct);

        var kill = Assert.Single(own.Killed);
        Assert.Equal(Shooter, kill.VictimId);
        Assert.Null(kill.KillerId);
        var counters = _combat.GetCounters(Shooter);
        Assert.Equal((1, 1), (counters.Kills, counters.Deaths));
    }

    // ── thunder splash (docs/RSC_PORT_SPEC.md §4.5) ──────────────────────────────

    [Fact]
    public async Task Splash_IsRollTimesShotWeakeningTimesFalloff_AndOnlyInsideTheTwelveMetreSphere()
    {
        // Direct target: R · W(d_shot); each splash victim: its own R_j · W(d_shot) · S(d_j). S is RSC's single straight line
        // from 100 % at radiusOfMaxSplashDamage 0 to minSplashDamagePercent 25 at splashDamageRadius 12 m (SD:251-254;
        // O/buzoduhe/Luvidiki.as:31-50), so S(9) = 0.25 + 0.75 · (12 − 9) / 12. W(d_shot) = 1 for an explosion 3 m from the
        // barrel (thunder m0 weakening from 56.93 m, SD:246).
        const double s9 = 0.25 + (0.75 * (12.0 - 9.0) / 12.0);
        _loadouts.Set(Shooter, new CombatLoadout("thunder", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(turretId: "thunder");

        var result = await HitAsync(
            [
                Target(Victim, distance: 2.0),       // main target: the full roll, its distance ignored (d_shot is the server's)
                Target(Bystander, distance: 9.0),    // inside the sphere: S(9) = 0.4375
                Target(Shooter, distance: 12.1),     // outside the 12 m sphere: dropped
            ],
            turretId: "thunder");

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(2, result.Damaged.Length);
        Assert.Equal(ThunderMaxDamage, result.Damaged[0].Damage, 6);            // thunder m0 damage.range.to 510
        Assert.Equal(ThunderMaxDamage * s9, result.Damaged[1].Damage, 6);
        Assert.DoesNotContain(result.Damaged, d => d.PlayerId == Shooter);
        // Impulses: I · W on the main target (IMPACT_FORCE 169 / 100 = 1.69 × 1650, P-PHYS: thunder m0 has no physics block,
        // W/thunder.json:35), the splash's own impactForce 3.3858 (SD:251) · W · S on the other.
        Assert.Equal(1.69 * 1650.0, result.Damaged[0].Impulse, 6);
        Assert.Equal(3.3858 * s9 * 1650.0, result.Damaged[1].Impulse, 6);
    }

    [Theory]
    [InlineData(0.0, 1.0)]       // the centre: radiusOfMaxSplashDamage 0 (SD:252)
    [InlineData(0.5, 0.96875)]
    [InlineData(3.0, 0.8125)]
    [InlineData(6.0, 0.625)]     // halfway to the edge: halfway between 100 % and 25 %
    [InlineData(8.5, 0.46875)]
    [InlineData(12.0, 0.25)]     // the edge: minSplashDamagePercent 25 at splashDamageRadius 12 m (SD:253-254)
    public async Task Splash_FallsInOneStraightLine_FromTheCentreToAQuarterAtTwelveMetres(double distance, double fraction)
    {
        // RSC's thunder splash (SD:251-254; O/buzoduhe/Luvidiki.as:31-50): one straight line from 100 % at the centre to 25 % at
        // 12 m, S(d) = 0.25 + 0.75 · (12 − d) / 12 — no middle point (the 2018 profile's 5 m / 90 % point is the striker's
        // alone since 2026-10-18, D6).
        _loadouts.Set(Shooter, new CombatLoadout("thunder", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(turretId: "thunder");

        var result = await HitAsync([Target(Victim, distance: 2.0), Target(Bystander, distance: distance)], turretId: "thunder");

        Assert.Equal(2, result.Damaged.Length);
        Assert.Equal(ThunderMaxDamage * fraction, result.Damaged[1].Damage, 6);
        Assert.Equal(3.3858 * fraction * 1650.0, result.Damaged[1].Impulse, 6);
    }

    [Fact]
    public async Task Splash_AtTheSpheresEdge_IsAQuarter_AndAFarShotWeakensEveryVictim()
    {
        // d_shot = |explosion − barrel origin| = 85.39 m, halfway between thunder m0's 56.93 and 113.85 m (SD:246-247), floor 0.5
        // (minDamagePercent 50, SD:248): W = 0.5 + 0.5 · 0.5 = 0.75. A splash victim at exactly 12 m takes S = 0.25
        // (minSplashDamagePercent 25, Luvidiki.as:36-50).
        _loadouts.Set(Shooter, new CombatLoadout("thunder", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(turretId: "thunder");
        var far = new Vector3Dto(0.0, 1.0, -85.39);

        var result = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "thunder", 0,
                [new CombatHitTarget(Victim, far, 0.5, 0, false), new CombatHitTarget(Bystander, far, 12.0, 0, false)], null), Ct);

        Assert.Equal(ThunderMaxDamage * 0.75, result.Damaged[0].Damage, 6);
        Assert.Equal(ThunderMaxDamage * 0.75 * 0.25, result.Damaged[1].Damage, 6);
        Assert.Equal(3.3858 * 0.75 * 0.25 * 1650.0, result.Damaged[1].Impulse, 6);
    }

    [Fact]
    public async Task Splash_OfAShellThatEndedOnTheMap_HasNoMainTarget_AndPushesEachVictimRadiallyFromTheExplosion()
    {
        _loadouts.Set(Shooter, new CombatLoadout("thunder", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(turretId: "thunder");
        var explosion = new Vector3Dto(0.0, 1.0, -10.0);
        var victimCentre = new Vector3Dto(0.0, 1.0, -16.0); // 6 m beyond the explosion, along the shot

        // battle.hit with a staticPoint: the client lists only the tanks the explosion reached, nobody is the main target, and
        // every victim is pushed at its centre, explosion → centre (Lyfiqok.as:82-84), never along the shot.
        var result = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "thunder", 0,
                [new CombatHitTarget(Victim, explosion, 6.0, 0, false, Centre: victimCentre),
                 new CombatHitTarget(Bystander, explosion, 12.1, 0, false)],
                null, EndedOnMap: true, StaticPoint: explosion), Ct);

        Assert.True(result.IsSuccess, result.ErrorCode);
        var damage = Assert.Single(result.Damaged); // the victim outside the sphere is dropped, as a splash victim
        Assert.Equal(Victim, damage.PlayerId);
        // S(6) = 0.25 + 0.75 · (12 − 6) / 12 = 0.625 on RSC's line (SD:251-254); W(d_shot 10 m) = 1 — not the direct hit's full
        // roll.
        Assert.Equal(ThunderMaxDamage * (0.25 + (0.75 * (12.0 - 6.0) / 12.0)), damage.Damage, 6);
        Assert.Equal(victimCentre, damage.Point);
        Assert.Equal(new Vector3Dto(0.0, 0.0, -1.0), damage.Direction);
    }

    [Fact]
    public async Task Thunder_WhoseStruckTankIsNotActive_DealsNothing_NotEvenSplash()
    {
        // RSC's fireTarget returns as soon as the struck tank is not active — before the direct damage, the splash and the relay
        // (K/battles/weapons/ThunderWeaponHandler.kt:44, before :47, :49 and :51): a shell that bursts on a wreck (WC-12) or on a
        // spawn phantom ends the whole shot, and the shot is spent.
        const string thunderer = "p-thunderer";
        _loadouts.Set(Shooter, new CombatLoadout("thunder", 0, "titan", 0, 420.0));
        _loadouts.Set(thunderer, new CombatLoadout("thunder", 0, "titan", 0, 420.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await _combat.EnsureCombatantAsync(BattleId, Victim, Ct);
        await _combat.EnsureCombatantAsync(BattleId, Bystander, Ct);
        CombatHitTarget[] shell =
        [
            Target(Victim),                                                                        // the struck tank
            new(Bystander, Point, 3.0, 0, false, Centre: new Vector3Dto(3.0, 1.0, 3.0)),           // 3 m from the burst
        ];

        Assert.NotNull(_combat.SelfDestruct(Victim));
        Assert.True((await ShootAsync(turretId: "thunder")).IsSuccess);
        var onAWreck = await HitAsync(shell, turretId: "thunder", requireShot: true);
        var again = await HitAsync(shell, turretId: "thunder", requireShot: true);
        _combat.SetLifeStateForTests(BattleId, Victim, TankLifeState.Newcome);
        Assert.True((await ShootAsync(playerId: thunderer, turretId: "thunder")).IsSuccess);
        var onAPhantom = await HitAsync(shell, shooterId: thunderer, turretId: "thunder", requireShot: true);

        Assert.True(onAWreck.IsSuccess, onAWreck.ErrorCode);
        Assert.Empty(onAWreck.Damaged);
        Assert.Empty(onAWreck.Killed);
        Assert.Equal(ErrorCodes.TooSoon, again.ErrorCode); // the shot was spent
        Assert.True(onAPhantom.IsSuccess, onAPhantom.ErrorCode);
        Assert.Empty(onAPhantom.Damaged);
        var bystander = _combat.TryGetCombatant(Bystander);
        Assert.Equal(bystander!.MaxHealth, bystander.Health);
    }

    // ── the knockback point: the victim's own frame, a splash at the centre, the fatal push (WC-1, WC-2, WC-4) ──────

    [Fact]
    public async Task Knockback_OfADirectHit_CarriesTheShootersVictimLocalPoint()
    {
        // RSC pushes a direct hit at the hit point in the VICTIM's own frame: the shooter sends BattleUtils.globalToLocal of it
        // (smoky AS/alternativa/tanks/models/weapon/smoky/Riqicuso.as:175, thunder O/jihadufef/Mihadiwo.as:177, railgun
        // O/zoniseg/Nel.as:261, shaft AS/alternativa/tanks/models/weapon/shaft/Fofewago.as:107) and the victim's client turns it
        // back on its own body (Riqicuso.as:120, Mihadiwo.as:157, Nel.as:172, Fofewago.as:158). The server relays what it was
        // given, every entry of a railgun line its own.
        const string twinner = "p-twinner";
        const string thunderer = "p-thunderer";
        const string railgunner = "p-railgunner";
        const string shafter = "p-shafter";
        var smokyPoint = new Vector3Dto(0.4, 0.9, -1.2);
        var twinsPoint = new Vector3Dto(-0.2, 0.8, 1.9);
        var thunderPoint = new Vector3Dto(1.1, 0.7, 0.0);
        var firstBody = new Vector3Dto(-0.5, 0.6, 2.0);
        var secondBody = new Vector3Dto(0.7, 1.1, -0.3);
        var shaftPoint = new Vector3Dto(0.0, 1.4, 2.5);
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        _loadouts.Set(twinner, new CombatLoadout("twins", 0, "titan", 0, 420.0));
        _loadouts.Set(thunderer, new CombatLoadout("thunder", 0, "titan", 0, 420.0));
        _loadouts.Set(railgunner, new CombatLoadout("railgun", 0, "titan", 0, 420.0));
        _loadouts.Set(shafter, new CombatLoadout("shaft", 0, "titan", 0, 420.0));

        await ShootAsync();
        var smoky = Assert.Single((await HitAsync([new CombatHitTarget(Victim, Point, 5.0, 0, false, LocalPoint: smokyPoint)])).Damaged);
        await ShootAsync(playerId: twinner, turretId: "twins");
        var twins = Assert.Single((await HitAsync([new CombatHitTarget(Victim, Point, 5.0, 0, false, LocalPoint: twinsPoint)],
            shooterId: twinner, turretId: "twins")).Damaged);
        await ShootAsync(playerId: thunderer, turretId: "thunder");
        var thunder = Assert.Single((await HitAsync([new CombatHitTarget(Victim, Point, 5.0, 0, false, LocalPoint: thunderPoint)],
            shooterId: thunderer, turretId: "thunder")).Damaged);
        await ShootAsync(playerId: railgunner, turretId: "railgun");
        var railgun = (await HitAsync(
            [new CombatHitTarget(Victim, Point, 5.0, 0, false, LocalPoint: firstBody),
             new CombatHitTarget(Bystander, Point, 9.0, 1, false, LocalPoint: secondBody)],
            shooterId: railgunner, turretId: "railgun")).Damaged;
        await ShootAsync(playerId: shafter, turretId: "shaft");
        var shaft = Assert.Single((await HitAsync([new CombatHitTarget(Victim, Point, 5.0, 0, false, LocalPoint: shaftPoint)],
            shooterId: shafter, turretId: "shaft")).Damaged);

        Assert.Equal(smokyPoint, smoky.LocalPoint);
        Assert.Equal(twinsPoint, twins.LocalPoint);
        Assert.Equal(thunderPoint, thunder.LocalPoint);
        Assert.Equal([firstBody, secondBody], railgun.Select(d => d.LocalPoint));
        Assert.Equal(shaftPoint, shaft.LocalPoint);
        Assert.All(new[] { smoky, twins, thunder, railgun[0], railgun[1], shaft }, d => Assert.False(d.AtCentre));
    }

    [Fact]
    public async Task Knockback_OfAThunderSplashVictim_IsAtItsCentre_WithNoLocalPoint()
    {
        // RSC pushes a splash victim at its own body position (`body.state.position`, O/buzoduhe/Lyfiqok.as:84): no lever arm,
        // no torque. The server says so with atCentre and drops whatever local point the client listed for it. The shell ended
        // on the map at the barrel origin, so d_shot = 0 and W = 1; S(6) = 0.01 × (25 + (12 − 6) × 75 / 12) = 0.625 (SD:251-254;
        // O/buzoduhe/Luvidiki.as:31-50), so the push is 3.3858 (SD:251) × 0.625 × 1 650.
        _loadouts.Set(Shooter, new CombatLoadout("thunder", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await ShootAsync(turretId: "thunder");

        var result = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "thunder", 0,
                [new CombatHitTarget(Victim, Point, 6.0, 0, false, Centre: new Vector3Dto(6.0, 1.0, 0.0),
                    LocalPoint: new Vector3Dto(1.0, 1.0, 1.0))],
                null, EndedOnMap: true, StaticPoint: Origin), Ct);

        var damage = Assert.Single(result.Damaged);
        Assert.True(damage.AtCentre);
        Assert.Null(damage.LocalPoint);
        Assert.Equal(3491.60625, damage.Impulse, 6);
    }

    [Fact]
    public async Task Knockback_OfHammerOrStriker_NeverCarriesALocalPoint()
    {
        // Decision 1 / D3: hammer, vulcan and the striker keep their world-point push (WC-2 rule 3), the striker's splash too.
        const string striker = "p-striker";
        var localPoint = new Vector3Dto(0.4, 0.9, -1.2);
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, 420.0));
        _loadouts.Set(striker, new CombatLoadout("striker", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await ShootAsync(turretId: "hammer");

        var hammer = Assert.Single((await HitAsync([new CombatHitTarget(Victim, Point, 5.0, 0, false, LocalPoint: localPoint)],
            turretId: "hammer")).Damaged);
        var rocket = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, striker, "striker", 0,
            [new CombatHitTarget(Victim, Point, 5.0, 0, false, LocalPoint: localPoint),
             new CombatHitTarget(Bystander, Point, 3.0, 0, false, Centre: new Vector3Dto(3.0, 1.0, 3.0), LocalPoint: localPoint)],
            null), Ct);

        Assert.Null(hammer.LocalPoint);
        Assert.False(hammer.AtCentre);
        Assert.Equal(2, rocket.Damaged.Length);
        Assert.All(rocket.Damaged, d => Assert.Null(d.LocalPoint));
        Assert.All(rocket.Damaged, d => Assert.False(d.AtCentre));
    }

    [Fact]
    public async Task TheKillingHit_StillCarriesItsFullKnockback()
    {
        // RSC pushes at the contact while the tank is still alive (AS/alternativa/tanks/battle/objects/tank/Tank.as:421-429): the
        // battle.damaged whose health is 0 carries the whole impulse, 1.75 × 1 650 (W/smoky.json:65), for the victim's client to
        // apply before the death (WC-4).
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "wasp", 0, 200.0));
        await ShootAsync();

        var result = await HitAsync([Target(Victim)]);

        Assert.Single(result.Killed);
        var damage = Assert.Single(result.Damaged);
        Assert.Equal(0.0, damage.Health);
        Assert.Equal(SmokyImpulseNewtonSeconds, damage.Impulse, 6);
    }

    // ── smoky, twins, ricochet (docs/RSC_PORT_SPEC.md §4.2, §4.3, §4.1.4) ────────

    [Fact]
    public async Task Smoky_IsWeakenedByTheReportedDistance_AndItsPushWithIt()
    {
        // smoky m0 weakening 44.35 → 133.04 m, floor 0.1 (W/smoky.json:57-59, SD:664-666): at 88.695 m, halfway,
        // W = 0.1 + 0.9 · 0.5 = 0.55 (K/battles/DamageCalculator.kt:64-76; O/cefivofyh/DistanceWeakening.as:23-38). The push is
        // I · W (Fiwyge.as:133-137).
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync();

        var damage = Assert.Single((await HitAsync([Target(Victim, distance: 88.695)])).Damaged);
        var beyond = await HitAfterReloadAsync(Victim, 500.0);

        Assert.Equal(SmokyMaxDamage * 0.55, damage.Damage, 6);
        Assert.Equal(SmokyImpulseNewtonSeconds * 0.55, damage.Impulse, 6);
        Assert.Equal(SmokyMaxDamage * 0.1, beyond.Damage, 6); // the floor beyond `to`
    }

    // ── smoky critical (RSC server: K/battles/weapons/SmokyWeaponHandler.kt:44-57, owner decision r2) ──────────────

    [Fact]
    public async Task Smoky_Critical_IsRscFiftyPercentTimesTwo_NeverTwiceInARow_AndDoesNotScaleThePush()
    {
        // RSC's server: `(1..100).random() <= 50 && !lastIsCritical`, damage × 2.0 (SmokyWeaponHandler.kt:44-48,52-53) — here a
        // uniform roll below 0.5. The roll is drawn on every resolved hit, also while the memory forbids a crit (:44 draws
        // before :46 tests), so the queue is spent one roll per hit: hits 1-4 read 0.0 (crit, memory, crit, memory), hit 5
        // reads 0.5 (not below the chance) and hit 6 reads 0.4999 (a crit).
        var combat = CritService([0.0, 0.0, 0.0, 0.0, 0.5, 0.4999]);
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        var hits = new List<CombatDamage>();
        for (var i = 0; i < 6; i++)
        {
            hits.Add(await SmokyHitAsync(combat));
            _clock.Advance(TimeSpan.FromSeconds(SmokyReloadSeconds));
        }

        Assert.Equal(new[] { true, false, true, false, false, true }, hits.Select(h => h.Critical));
        // The max roll 330 (W/smoky.json:54) at 5 m, inside the weakening's 44.35 m "from" (W = 1, :57), × 2.0 on a crit.
        Assert.Equal(new[] { 660.0, 330.0, 660.0, 330.0, 330.0, 660.0 }, hits.Select(h => Math.Round(h.Damage, 6)));
        // The crit never scales the push (AS/alternativa/tanks/models/weapon/smoky/Fiwyge.as:137): 1.75 × 1 650 on all six.
        Assert.All(hits, h => Assert.Equal(SmokyImpulseNewtonSeconds, h.Impulse, 6));
    }

    [Fact]
    public async Task Smoky_Critical_IsFiftyPercent_WhateverTheModificationsDisplayChance()
    {
        // smoky m3 shows CRITICAL_HIT_CHANCE 20 % in the garage (W/smoky.json:364); the RSC server never reads it. A roll of 0.5
        // is no crit (574, the m3 max roll, W/smoky.json:375), the next of 0.4999 is one (574 × 2) although it lies far above
        // 20 %. The plain hit comes first so the memory cannot be what refuses it.
        var combat = CritService([0.5, 0.4999]);
        _loadouts.Set(Shooter, new CombatLoadout("smoky", 3, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));

        var plain = await SmokyHitAsync(combat, modification: 3);
        _clock.AdvanceMilliseconds(1300); // smoky m3 reload 1 300 ms (SD:505)
        var critical = await SmokyHitAsync(combat, modification: 3);

        Assert.False(plain.Critical);
        Assert.Equal(574.0, plain.Damage, 6);
        Assert.True(critical.Critical);
        Assert.Equal(1148.0, critical.Damage, 6);
    }

    [Fact]
    public async Task Smoky_CriticalMemory_StartsAfreshEveryLife()
    {
        // RSC builds a new SmokyWeaponHandler (lastIsCritical = false) for every spawn (K/commands/handlers/BattleHandler.kt:163
        // → K/battles/BattlePlayer.kt:410-437): a crit on the last hit of one life does not forbid one on the first of the next.
        var combat = CritService([0.0, 0.0]);
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        Assert.True((await SmokyHitAsync(combat)).Critical);

        Assert.NotNull(combat.SelfDestruct(Shooter));
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        Assert.Single(combat.TickRespawns((_, _) => new SpawnPoint(new Vector3Dto(0.0, 0.0, 0.0), 0.0)).Respawns);
        combat.SetLifeStateForTests(BattleId, Shooter, TankLifeState.Active);

        Assert.True((await SmokyHitAsync(combat)).Critical);
    }

    /// <summary>A service of its own whose smoky critical rolls are <paramref name="rolls"/>, in order, the damage roll at its maximum.</summary>
    private CombatService CritService(double[] rolls)
    {
        var queue = new Queue<double>(rolls);
        return new CombatService(new GarageCatalog(), _loadouts, logger: null, timeProvider: _clock,
            damageRoll: (_, max) => max, critRoll: queue.Dequeue);
    }

    /// <summary>One accepted smoky shot of the shooter and its hit on the victim at 5 m, through <paramref name="combat"/>.</summary>
    private async Task<CombatDamage> SmokyHitAsync(CombatService combat, int modification = 0)
    {
        Assert.True((await combat.TryShootAsync(BattleId, Shooter, "smoky", modification, Origin, Direction, Ct)).IsSuccess);
        return Assert.Single((await combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "smoky", modification, [Target(Victim)], null), Ct)).Damaged);
    }

    [Fact]
    public async Task Twins_IsWeakenedByTheShellsTravel_AndDropsAHitBeyondItsFlight()
    {
        // twins m0 weakening 15 → 65.03 m, floor 0.0578 (SD:609-611): at 40.015 m, halfway, W = 0.0578 + 0.9422 · 0.5 = 0.5289.
        // The shell flies 65.03 m (special_entity.distance, SD:614); a hit reported beyond that plus the A-11 slack (two titan
        // half-diagonals) is dropped.
        const double w = 0.0578 + (0.9422 * 0.5);
        _loadouts.Set(Shooter, new CombatLoadout("twins", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(turretId: "twins");
        var near = Assert.Single((await HitAsync([Target(Victim, distance: 40.015)], turretId: "twins")).Damaged);
        _clock.AdvanceMilliseconds(TwinsReloadMs);
        await ShootAsync(turretId: "twins");
        var slack = 2 * HullGeometry.Of("titan").BoundingRadius;
        var far = await HitAsync([Target(Victim, distance: 65.03 + slack + 0.01)], turretId: "twins");

        Assert.Equal(120.0 * w, near.Damage, 6);                       // twins m0 damage.range.to 120 (W/twins.json:59)
        Assert.Equal(0.97 * w * 1650.0, near.Impulse, 6);              // IMPACT_FORCE 97 / 100 (P-PHYS, W/twins.json:35)
        Assert.Empty(far.Damaged);
    }

    [Fact]
    public async Task Ricochet_IsWeakenedAlongItsWholePath_AndPushesAlongTheReportedLastSegment()
    {
        // ricochet m0 weakening 67.38 → 81.06 m with floor 0 (W/ricochet.json:72-74, SD:776-778): a path of 74.22 m, halfway,
        // leaves half of the roll, and the shell's whole flight (81.06 m, special_entity.shotDistance, SD:785) leaves nothing.
        // A hit that names its shell's last segment is pushed along it (Pizafi.as:334-342, spec §4.1.4).
        _loadouts.Set(Shooter, new CombatLoadout("ricochet", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(turretId: "ricochet");
        var segment = new Vector3Dto(1.0, 0.0, 0.0);

        var spent = Assert.Single((await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "ricochet", 0,
            [new CombatHitTarget(Victim, Point, 74.22, 0, false, Direction: segment)], null), Ct)).Damaged);
        _clock.AdvanceMilliseconds(565); // ricochet m0 reload 565 ms (SD:774)
        await ShootAsync(turretId: "ricochet");
        var fresh = Assert.Single((await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "ricochet", 0,
            [new CombatHitTarget(Victim, Point, 10.0, 0, false, Direction: segment)], null), Ct)).Damaged);
        _clock.AdvanceMilliseconds(565);
        await ShootAsync(turretId: "ricochet");
        var end = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "ricochet", 0,
            [new CombatHitTarget(Victim, Point, 81.06, 0, false, Direction: segment)], null), Ct);

        Assert.Equal(210.0 * 0.5, spent.Damage, 6);             // ricochet m0's roll 159–210 (W/ricochet.json:68-69) × W
        Assert.Equal(1.6425 * 0.5 * 1650.0, spent.Impulse, 6);  // the push weakens with it: physics.impactForce 1.6425 (W/ricochet.json:80)
        Assert.Equal(210.0, fresh.Damage, 6);                   // inside 67.38 m: the full roll
        Assert.Equal(1.6425 * 1650.0, fresh.Impulse, 6);
        Assert.Equal(segment, fresh.Direction);
        Assert.True(end.IsSuccess, end.ErrorCode);
        var spentOut = Assert.Single(end.Damaged);                       // the hit is still resolved and reported …
        Assert.Equal(Victim, spentOut.PlayerId);
        Assert.Equal(0.0, spentOut.Damage);                              // … at the floor 0 at the end of the flight,
        Assert.Equal(0.0, spentOut.Impulse, 6);                          // and the push weakened with it
    }

    // ── the reported-distance check (ASSUMPTION A-10) ────────────────────────────

    [Fact]
    public async Task ReportedDistance_ShorterThanTheServerPosesAllow_IsRaisedToThem_AndTheHitIsNotDropped()
    {
        // A smoky hit claiming 1 m between tanks whose server poses are 100 m apart is weakened as the poses say — at
        // |shooter − victim| − (the two titan half-diagonals) — and not dropped: a drop also took honest hits on a tank
        // driving away (review of 2026-10-03). The same claim from 5 m away is inside the slack and stands.
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        var shooterCentre = new Vector3Dto(0.0, 1.0, 0.0);
        await _combat.TryShootAsync(BattleId, Shooter, "smoky", 0, Origin, Direction, Ct, shooterCentre);

        var lie = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "smoky", 0,
            [new CombatHitTarget(Victim, Point, 1.0, 0, false, Centre: new Vector3Dto(0.0, 1.0, -100.0))], null,
            ShooterCentre: shooterCentre), Ct);
        _clock.Advance(TimeSpan.FromSeconds(SmokyReloadSeconds));
        await _combat.TryShootAsync(BattleId, Shooter, "smoky", 0, Origin, Direction, Ct, shooterCentre);
        var honest = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "smoky", 0,
            [new CombatHitTarget(Victim, Point, 1.0, 0, false, Centre: new Vector3Dto(0.0, 1.0, -5.0))], null,
            ShooterCentre: shooterCentre), Ct);

        // The pose bound: 100 m less the two titan half-diagonals, past smoky m0's 44.35 m "from" and inside its 133.04 m "to"
        // (W/smoky.json:57-58): W = 0.1 + 0.9 · (133.04 − bounded) / (133.04 − 44.35) (floor 0.1, W/smoky.json:59).
        var bounded = 100.0 - (2.0 * HullGeometry.Of("titan").BoundingRadius);
        Assert.InRange(bounded, 44.35, 133.04);
        var weakening = 0.1 + (0.9 * (133.04 - bounded) / (133.04 - 44.35));
        Assert.Equal(SmokyMaxDamage * weakening, Assert.Single(lie.Damaged).Damage, 6);
        Assert.Equal(SmokyMaxDamage, Assert.Single(honest.Damaged).Damage, 6);
    }

    [Fact]
    public async Task ReportedDistance_OnATankDrivingAway_KeepsTheHonestTick_ThePoseLagIsAllowed()
    {
        // The reviewer's chase: a firebird tick the client measured at 7.34 m (muzzle → hit) with the tanks 12 m apart on
        // its screen, and the server's poses 15 m apart because both drove on at 8 m/s since the frame the client aimed in.
        // Two hunters' half-diagonals are 6.37 m of slack, so the pose bound alone is 8.63 m — over the report, which was a
        // dropped tick before the review. The speeds of the two poses × PoseLagSeconds widen the slack, and the reported
        // distance stands.
        _loadouts.Set(Shooter, new CombatLoadout("firebird", 0, "hunter", 0, 1500.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "hunter", 0, 1500.0));
        await ShootAsync(turretId: "firebird");

        var tick = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "firebird", 0,
            [new CombatHitTarget(Victim, Point, 7.34, 0, false, Centre: new Vector3Dto(0.0, 1.0, -15.0), Speed: 8.0)],
            CombatService.StreamTickPeriodMs, ShooterCentre: new Vector3Dto(0.0, 1.0, 0.0), ShooterSpeed: 8.0), Ct);

        // 15 m apart − 6.37 m − (8 + 8) m/s × 0.5 s is under the reported 7.34 m, so the tick is weakened at 7.34 m: firebird m0
        // weakens 5 → 23.74 m to a floor of 0.5 (W/flamethrower.json:72-74, SD:206-208), so
        // W = 1 − 0.5 · (7.34 − 5) / (23.74 − 5) = 0.93757, on the tick of 380 (damage.fixed, W/flamethrower.json:69).
        Assert.Equal(380.0 * (1.0 - (0.5 * (7.34 - 5.0) / (23.74 - 5.0))), Assert.Single(tick.Damaged).Damage, 6);
    }

    [Fact]
    public async Task ReportedDistance_OnATankThePosesPutOutOfReach_IsStillDropped()
    {
        // The one drop left of A-10 (A-11): a firebird (reach 18.74 m, special_entity.range, SD:212) claiming 1 m on a standing
        // tank 100 m away.
        _loadouts.Set(Shooter, new CombatLoadout("firebird", 0, "hunter", 0, 1500.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "hunter", 0, 1500.0));
        await ShootAsync(turretId: "firebird");

        var lie = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "firebird", 0,
            [new CombatHitTarget(Victim, Point, 1.0, 0, false, Centre: new Vector3Dto(0.0, 1.0, -100.0))],
            CombatService.StreamTickPeriodMs, ShooterCentre: new Vector3Dto(0.0, 1.0, 0.0)), Ct);

        Assert.True(lie.IsSuccess, lie.ErrorCode);
        Assert.Empty(lie.Damaged);
    }

    [Fact]
    public async Task ReportedDistance_OfAShell_IsCheckedFromWhereItsGunStoodWhenTheShotItSpendsWasFired()
    {
        // A twins shell flies about a second (distance = speed, SD:614,616) while its gun drives on: A-10 takes the nearer of
        // the shooter's pose at the spent shot and its pose now, so an honest hit from a gun that has since driven 30 m back
        // still counts (71 m − slack against the 40 m flown would refuse it).
        _loadouts.Set(Shooter, new CombatLoadout("twins", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await _combat.TryShootAsync(BattleId, Shooter, "twins", 0, Origin, Direction, Ct, new Vector3Dto(0.0, 1.0, 0.0));

        var result = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "twins", 0,
            [new CombatHitTarget(Victim, Point, 40.0, 0, false, Centre: new Vector3Dto(0.0, 1.0, -41.0))], null,
            RequireShot: true, ShooterCentre: new Vector3Dto(0.0, 1.0, 30.0)), Ct);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Single(result.Damaged);
    }

    [Fact]
    public async Task DummyShot_SpendsTheReload_ButNoHitMaySpendIt()
    {
        // RSC's fire_dummy (O/venu/Duq.as:150-176; docs/RSC_PORT_SPEC.md §3.1.3, §4.10): a twins barrel under the map fires no
        // shell, so the shot is accepted and gates the reload, and a battle.hit that claims it is refused.
        _loadouts.Set(Shooter, new CombatLoadout("twins", 0, "titan", 0, 420.0));
        var dummy = await _combat.TryShootAsync(BattleId, Shooter, "twins", 0, Origin, Direction, Ct, dummy: true);
        var hit = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "twins", 0, [Target(Victim)], null,
            RequireShot: true), Ct);
        // The dummy moved the schedule like any shot: twins' period is 250 ms (SD:607) and the allowance 300 (BurstCreditMs +
        // ClockToleranceMs), so the frame right behind the dummy is let through by the allowance and the next one in the same
        // instant is too soon — without the dummy both would have passed (the first frame sets the schedule, the second is one
        // period ahead of it). One more period less the allowance later, the next frame is due again.
        var immediately = await ShootAsync(turretId: "twins");
        var tooSoon = await ShootAsync(turretId: "twins");
        _clock.AdvanceMilliseconds((2 * TwinsReloadMs) - CombatService.BurstCreditMs - CombatService.ClockToleranceMs);
        var behind = await ShootAsync(turretId: "twins");

        Assert.True(dummy.IsSuccess, dummy.ErrorCode);
        Assert.Equal(ErrorCodes.TooSoon, hit.ErrorCode);
        Assert.True(immediately.IsSuccess, immediately.ErrorCode);
        Assert.Equal(ErrorCodes.TooSoon, tooSoon.ErrorCode);
        Assert.True(behind.IsSuccess, behind.ErrorCode);
    }

    // ── shaft (docs/RSC_PORT_SPEC.md §4.9) ──────────────────────────────────────

    [Fact]
    public async Task Shaft_QuickShot_IsTheRoll_AndOnlyItsFirstTargetIsHit()
    {
        // Quick shot: R = the roll of shaft m0's damage.range 480 – 540 (W/shaft.json:63-64, pinned to its maximum) and push
        // I = IMPACT_FORCE 199 / 100 = 1.99 points (P-PHYS, W/shaft.json:44). One target per shot (Hora.as:500-542;
        // TG/Tirufyne.as:12-16): the second entry is dropped.
        _loadouts.Set(Shooter, new CombatLoadout("shaft", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(turretId: "shaft");

        var result = await HitAsync([Target(Victim, pierceIndex: 0), Target(Bystander, pierceIndex: 1)], turretId: "shaft");

        var damage = Assert.Single(result.Damaged);
        Assert.Equal(Victim, damage.PlayerId);
        Assert.Equal(ShaftArcadeMaxDamage, damage.Damage, 6);
        Assert.Equal(1.99 * 1650.0, damage.Impulse, 6);
    }

    [Theory]
    [InlineData(5.0)]
    [InlineData(50.0)]
    [InlineData(100.0)]
    [InlineData(300.0)]
    public async Task Shaft_QuickShot_IsNotWeakenedByDistance(double distance)
    {
        // RSC's shaft rows carry damage.weakening {100, 100, 1} (W/shaft.json:67-69): no weakening at any distance (correction
        // C3). The 2018 profile's 40 → 50 m falloff of Update 441 left with it on 2026-10-18 (D6).
        _loadouts.Set(Shooter, new CombatLoadout("shaft", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await ShootAsync(turretId: "shaft");

        var damage = Assert.Single((await HitAsync([Target(Victim, distance: distance)], turretId: "shaft")).Damaged);

        Assert.Equal(ShaftArcadeMaxDamage, damage.Damage, 6);
        Assert.Equal(1.99 * 1650.0, damage.Impulse, 6);
    }

    [Fact]
    public async Task Shaft_AimedShot_IsNotWeakenedByDistance()
    {
        // Nor is the aimed shot: a fully aimed shot 300 m away deals its whole 1 650 (SHAFT_AIMING_MODE_MAX_DAMAGE,
        // W/shaft.json:25) and pushes with its whole aimingImpact 5.0396 (SD:47).
        _loadouts.Set(Shooter, new CombatLoadout("shaft", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await _combat.EnsureCombatantAsync(BattleId, Shooter, Ct);
        _combat.SetAiming(Shooter, true);
        _clock.AdvanceMilliseconds(10_000);
        await ShootAsync(turretId: "shaft");

        var damage = Assert.Single((await HitAsync([Target(Victim, distance: 300.0)], turretId: "shaft")).Damaged);

        Assert.Equal(ShaftAimedMaxDamage, damage.Damage, 6);
        Assert.Equal(5.0396 * 1650.0, damage.Impulse, 6);
    }

    [Fact]
    public async Task Shaft_AimedShot_LerpsToTheTargetedDamageAndTheAimingImpactByTheServerClocksDrain()
    {
        // Aimed: R + (AIM_MAX − R)·f and I + (aimingImpact − I)·f (Hora.as:671-675; A-3), f = t · discharge_rate / max_energy on
        // the server clock: 500 / 254.4 s × 254.4 / 1000 per s (the RSC data's drain over the 1 000 pool, see
        // ShaftDrainPerSecond) = 0.5. R = 540 (the quick shot's maximum), AIM_MAX = SHAFT_AIMING_MODE_MAX_DAMAGE 1 650
        // (W/shaft.json:25), the push lerps 1.99 → 5.0396 points (IMPACT_FORCE 199 / 100, W/shaft.json:44; aimingImpact, SD:47).
        _loadouts.Set(Shooter, new CombatLoadout("shaft", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await _combat.EnsureCombatantAsync(BattleId, Shooter, Ct);
        Assert.True(_combat.SetAiming(Shooter, true));
        _clock.AdvanceMilliseconds(1000);
        Assert.True(_combat.SetAiming(Shooter, true)); // the client's repeated frame does not restart the drain
        _clock.Advance(TimeSpan.FromTicks((long)Math.Round(500.0 / ShaftDrainPerSecond * TimeSpan.TicksPerSecond)) - TimeSpan.FromSeconds(1));
        await ShootAsync(turretId: "shaft");
        Assert.True(_combat.SetAiming(Shooter, false)); // the scope closes after the shot frame, before the hit's

        var damage = Assert.Single((await HitAsync([Target(Victim)], turretId: "shaft")).Damaged);

        Assert.Equal(540.0 + ((1650.0 - 540.0) * 0.5), damage.Damage, 3);           // 1 095
        Assert.Equal((1.99 + ((5.0396 - 1.99) * 0.5)) * 1650.0, damage.Impulse, 3); // 3.5148 points
    }

    [Fact]
    public async Task Shaft_AimedShot_CapsAtTheFullDrain_AndAHitThatSaysQuickIsScoredQuick()
    {
        _loadouts.Set(Shooter, new CombatLoadout("shaft", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await _combat.EnsureCombatantAsync(BattleId, Shooter, Ct);
        _combat.SetAiming(Shooter, true);
        _clock.AdvanceMilliseconds(10_000); // past the 3.93 s full drain (1000 / 254.4)
        await ShootAsync(turretId: "shaft");
        var full = Assert.Single((await HitAsync([Target(Victim)], turretId: "shaft")).Damaged);
        _clock.AdvanceMilliseconds(ShaftReloadMs); // the reload: shaft m0 3 590 ms (SD:28)
        await ShootAsync(turretId: "shaft");
        var quick = Assert.Single((await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "shaft", 0, [Target(Victim)], null, Aimed: false), Ct)).Damaged);

        Assert.Equal(ShaftAimedMaxDamage, full.Damage, 6); // SHAFT_AIMING_MODE_MAX_DAMAGE (W/shaft.json:25)
        Assert.Equal(5.0396 * 1650.0, full.Impulse, 6);    // aimingImpact (SD:47)
        Assert.Equal(ShaftArcadeMaxDamage, quick.Damage, 6);
    }

    [Fact]
    public async Task Shaft_OneAim_ScoresOneShot_TheNextIsQuickUntilANewAim()
    {
        // The aim was never consumed: one `aiming = true`, a 4 s wait, and every shot at the reload dealt the full 1 650 (review of
        // 2026-10-03). A shot consumes the aim; with no new battle.aim the next shot is a quick one. At the 3.59 s reload (SD:28)
        // the pool the aimed shot emptied has refilled 3.59 × 124.08 = 445.4 (charge_rate, SD:36), at least the 443.28 a quick
        // shot costs (fastShotEnergy, SD:48), so each quick shot is paid for.
        _loadouts.Set(Shooter, new CombatLoadout("shaft", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await _combat.EnsureCombatantAsync(BattleId, Shooter, Ct);
        _combat.SetAiming(Shooter, true);
        _clock.AdvanceMilliseconds(4000);
        await ShootAsync(turretId: "shaft");
        var aimed = Assert.Single((await HitAsync([Target(Victim)], turretId: "shaft")).Damaged);
        _clock.AdvanceMilliseconds(ShaftReloadMs);
        await ShootAsync(turretId: "shaft");
        var second = Assert.Single((await HitAsync([Target(Victim)], turretId: "shaft")).Damaged);
        _clock.AdvanceMilliseconds(ShaftReloadMs);
        await ShootAsync(turretId: "shaft");
        var third = Assert.Single((await HitAsync([Target(Victim)], turretId: "shaft")).Damaged);

        Assert.Equal(ShaftAimedMaxDamage, aimed.Damage, 6);
        Assert.Equal(ShaftArcadeMaxDamage, second.Damage, 6);
        Assert.Equal(ShaftArcadeMaxDamage, third.Damage, 6);
    }

    [Fact]
    public async Task Shaft_AnAimBegunBeforeThePoolIsFullAgain_IsAQuickShot_AndOneBegunAfterItIsAimed()
    {
        // RSC opens the scope only with a full pool (O/gitepy/Cawejew.as:27-37), and an aimed shot that drained the whole aim
        // (4 s, past the 3.93 s full drain) leaves it empty (Hora.as:497): full again 1000 / 124.08 = 8.06 s later (shaft m0
        // charge_rate 124.08 /s over max_energy 1 000, SD:35-36). An aim the server sees begin 3.59 s after that shot (one
        // reload) cannot have happened on an honest client, so its shot is scored quick.
        _loadouts.Set(Shooter, new CombatLoadout("shaft", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await _combat.EnsureCombatantAsync(BattleId, Shooter, Ct);
        _combat.SetAiming(Shooter, true);
        _clock.AdvanceMilliseconds(4000);
        await ShootAsync(turretId: "shaft");
        _combat.SetAiming(Shooter, false);

        _clock.AdvanceMilliseconds(ShaftReloadMs);
        _combat.SetAiming(Shooter, true); // 4.47 s before the pool is full
        _clock.AdvanceMilliseconds(4000);
        await ShootAsync(turretId: "shaft");
        var early = Assert.Single((await HitAsync([Target(Victim)], turretId: "shaft")).Damaged);
        _combat.SetAiming(Shooter, false);

        // That quick shot took the 443.28 of a quick shot (fastShotEnergy, SD:48) off a pool that had refilled 7.59 s × 124.08 =
        // 941.8: it left 498.5, full again (1000 − 498.5) / 124.08 = 4.04 s later. An aim that begins after that, held 2 s, is
        // f = 2 × 254.4 / 1000.
        _clock.AdvanceMilliseconds(6100);
        _combat.SetAiming(Shooter, true);
        _clock.AdvanceMilliseconds(2000);
        await ShootAsync(turretId: "shaft");
        var honest = Assert.Single((await HitAsync([Target(Victim)], turretId: "shaft")).Damaged);

        Assert.Equal(ShaftArcadeMaxDamage, early.Damage, 6);
        Assert.Equal(ShaftArcadeMaxDamage + ((ShaftAimedMaxDamage - ShaftArcadeMaxDamage) * (2.0 * ShaftDrainPerSecond / 1000.0)),
            honest.Damage, 3);
    }

    [Fact]
    public async Task Shaft_AShotThatSaysItIsQuick_IsScoredQuick_WhateverTheAimClockSays()
    {
        // A release 450 ms into the 500 ms scope activation is a QUICK shot (O/fonu/Fepiwe.as; Hora.as:562-601), but the
        // server's aim clock has run since the scope opened: without battle.shot's `aimed = false` it scored f = 0.45 × 0.2544
        // = 0.11448 — 667.07 damage for 540, 3 859.5 N·s for 3 283.5.
        _loadouts.Set(Shooter, new CombatLoadout("shaft", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await _combat.EnsureCombatantAsync(BattleId, Shooter, Ct);
        _combat.SetAiming(Shooter, true);
        _clock.AdvanceMilliseconds(450);
        Assert.True((await _combat.TryShootAsync(BattleId, Shooter, "shaft", 0, Origin, Direction, Ct, aimed: false)).IsSuccess);

        var damage = Assert.Single((await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "shaft", 0, [Target(Victim)], null, RequireShot: true), Ct)).Damaged);

        Assert.Equal(ShaftArcadeMaxDamage, damage.Damage, 6);
        Assert.Equal(1.99 * 1650.0, damage.Impulse, 6);
    }

    // ── isida (docs/RSC_PORT_SPEC.md §4.8) ──────────────────────────────────────

    [Fact]
    public async Task Heal_OnAWoundedAlly_RaisesTheirHealthAndEmitsNoDamage()
    {
        _loadouts.Set(Shooter, new CombatLoadout("isida", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 420.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 420.0));

        // Wound the ally first, with somebody else's smoky.
        await ShootAsync(playerId: Bystander);
        await HitAsync([Target(Victim)], shooterId: Bystander);

        await ShootAsync(turretId: "isida");
        var result = await HitAsync(
            [Target(Victim, sameTeam: true)],
            turretId: "isida",
            tickPeriodMs: CombatService.StreamTickPeriodMs);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Empty(result.Damaged);
        var heal = Assert.Single(result.Healed);
        Assert.Equal(Victim, heal.PlayerId);
        Assert.Equal(Shooter, heal.SourcePlayerId);
        Assert.Equal(60.0, heal.Amount);                            // isida m0 damage.heal.fixed per tick (W/isida.json:68), O-W8
        Assert.Equal(420.0 - SmokyMaxDamage + 60.0, heal.Health, 6);
    }

    [Theory]
    [InlineData("freeze", -1)]   // a frozen teammate stays frozen
    [InlineData("firebird", 1)]  // a burning teammate stays burning
    public async Task Heal_OnATeammate_LeavesItsTemperatureAlone_SinceUpdate515(string heater, int sign)
    {
        // Update 515 (2018-06-23): "Isida - removed ability to unfreeze and deflame tanks". Before it an isida tick on a frozen or
        // burning teammate also thawed / extinguished it (the owner's same-team cleanse, kept through the RSC port); now the heal
        // heals and nothing else. The victim is hit by an enemy freeze or firebird first (which wounds it, so the heal lands).
        _loadouts.Set(Shooter, new CombatLoadout("isida", 0, "titan", 0, 420.0));
        _loadouts.Set(Bystander, new CombatLoadout(heater, 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(playerId: Bystander, turretId: heater);
        await HitAsync([Target(Victim)], shooterId: Bystander, turretId: heater, tickPeriodMs: CombatService.StreamTickPeriodMs);
        var before = _combat.TryGetCombatant(Victim)!;
        Assert.Equal(sign, Math.Sign(before.Temperature));
        _combat.TakeTemperatureEvents();

        await ShootAsync(turretId: "isida");
        var result = await HitAsync([Target(Victim, sameTeam: true)], turretId: "isida",
            tickPeriodMs: CombatService.StreamTickPeriodMs);

        var heal = Assert.Single(result.Healed);
        // The heal itself still lands: a tick of 60 (damage.heal.fixed, W/isida.json:68), at most the wound the heater left.
        Assert.Equal(Math.Min(60.0, before.MaxHealth - before.Health), heal.Amount, 6);
        Assert.Empty(result.Damaged);
        Assert.Equal(before.Temperature, _combat.TryGetCombatant(Victim)!.Temperature);
        Assert.Empty(_combat.TakeTemperatureEvents());   // and no battle.temperature is published for it
    }

    [Fact]
    public async Task Heal_IsTheModificationsHealFixed_NotItsDamage()
    {
        // isida m3: damage.fixed 480 per tick (W/isida.json:940) against damage.heal.fixed 380 (W/isida.json:944) — RSC's server
        // heals by the damage (IsidaWeaponHandler.kt:80), a defect; the data value is what heals (O-W8, P-DATA).
        _loadouts.Set(Shooter, new CombatLoadout("isida", 3, "titan", 0, 420.0));
        _loadouts.Set(Bystander, new CombatLoadout("railgun", 3, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        // Wound the ally by more than one heal first: a railgun m3 shot (1 414 at the pinned maximum, W/railgun.json:545).
        await ShootAsync(playerId: Bystander, turretId: "railgun", modification: 3);
        await HitAsync([Target(Victim)], shooterId: Bystander, turretId: "railgun", modification: 3);

        var heal = Assert.Single((await HitAsync([Target(Victim, sameTeam: true)], turretId: "isida", modification: 3,
            tickPeriodMs: CombatService.StreamTickPeriodMs)).Healed);

        Assert.Equal(380.0, heal.Amount, 6);
    }

    [Fact]
    public async Task Isida_BeyondItsRadiusPlusTheSlack_DoesNothing()
    {
        // isida m0 radius 16.78 m (special_entity.radius, SD:565) + the A-11 slack (two titan half-diagonals).
        _loadouts.Set(Shooter, new CombatLoadout("isida", 0, "titan", 0, 420.0));
        var slack = 2 * HullGeometry.Of("titan").BoundingRadius;

        var inside = await HitAsync([Target(Victim, distance: 16.78 + slack)], turretId: "isida",
            tickPeriodMs: CombatService.StreamTickPeriodMs);
        _clock.AdvanceMilliseconds(CombatService.StreamTickPeriodMs);
        var result = await HitAsync([Target(Victim, distance: 16.78 + slack + 0.01)], turretId: "isida",
            tickPeriodMs: CombatService.StreamTickPeriodMs);

        Assert.Single(inside.Damaged);
        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Empty(result.Damaged);
    }

    [Fact]
    public async Task Heal_OnAnAllyAtFullHealth_EmitsNothing()
    {
        _loadouts.Set(Shooter, new CombatLoadout("isida", 0, "titan", 0, 420.0));
        await ShootAsync(turretId: "isida");

        var result = await HitAsync(
            [Target(Victim, sameTeam: true)],
            turretId: "isida",
            tickPeriodMs: CombatService.StreamTickPeriodMs);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Empty(result.Healed);
        Assert.Empty(result.Damaged);
    }

    [Fact]
    public async Task Heal_AgainstAnEnemy_DealsDamageFixed_AndTheHealerGetsItsSelfHealPercentBack()
    {
        // Isida's self-heal is RSC's data again (owner decision 4 of 2026-10-18: data heal and self-heal percent): the healer
        // gets back ISIS_SELF_HEALING_PERCENT 35.97 % (W/isida.json:40) of the tick's damage.fixed 120 (W/isida.json:64) —
        // RSC's server gives back the whole tick (IsidaWeaponHandler.kt:60-61). The healer is wounded first, so the self-heal
        // has somewhere to go.
        _loadouts.Set(Shooter, new CombatLoadout("isida", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 420.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 420.0));

        await ShootAsync(playerId: Bystander);
        await HitAsync([Target(Shooter)], shooterId: Bystander);
        var woundedTo = _combat.TryGetCombatant(Shooter)!.Health;

        await ShootAsync(turretId: "isida");
        var result = await HitAsync(
            [Target(Victim, sameTeam: false)],
            turretId: "isida",
            tickPeriodMs: CombatService.StreamTickPeriodMs);

        var damage = Assert.Single(result.Damaged);
        Assert.Equal(120.0, damage.Damage, 6);                      // damage.fixed per 500 ms tick (A-3)
        Assert.Equal(0.0, damage.Impulse);
        Assert.Equal(420.0 - SmokyMaxDamage, woundedTo, 6);
        var selfHeal = Assert.Single(result.Healed);
        Assert.Equal((Shooter, Shooter), (selfHeal.PlayerId, selfHeal.SourcePlayerId));
        Assert.Equal(120.0 * 35.97 / 100.0, selfHeal.Amount, 6);    // 43.164
        Assert.Equal(woundedTo + (120.0 * 35.97 / 100.0), _combat.TryGetCombatant(Shooter)!.Health, 6);
    }

    // ── firebird and freeze (docs/RSC_PORT_SPEC.md §4.6, §4.7) ───────────────────

    [Fact]
    public async Task Firebird_TickIsDamageFixedTimesWeakening_WithNoPush_AndHeatsTheVictimToPointSeven()
    {
        // firebird m0: damage.fixed 380 per tick (W/flamethrower.json:69; A-3, O-W9), weakening 5 → 23.74 m floor 0.5
        // (W/flamethrower.json:72-74, SD:206-208): at 14.37 m W = 0.5 + (23.74 − 14.37) × 0.5 / 18.74 = 0.75, inside the cone's
        // 18.74 m reach (SD:212). Temperature 0.7 on the hit (FlamethrowerWeaponHandler.kt:32,48-49); impulse 0.
        _loadouts.Set(Shooter, new CombatLoadout("firebird", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(turretId: "firebird");

        var damage = Assert.Single((await HitAsync([Target(Victim, distance: 14.37)], turretId: "firebird",
            tickPeriodMs: CombatService.StreamTickPeriodMs)).Damaged);

        Assert.Equal(285.0, damage.Damage, 6); // 380 × 0.75
        Assert.Equal(0.0, damage.Impulse);
        Assert.Equal(0.7, _combat.TryGetCombatant(Victim)!.Temperature);
        Assert.Equal(0.7, CombatService.FirebirdHitTemperature);
    }

    [Fact]
    public async Task Firebird_HeatsAVictimUntilItsStop_ThenZeroAtOnce_AndNoBurnFollows()
    {
        // A tick hit sets 0.7 (FlamethrowerWeaponHandler.kt:32,48-49) and the stream holds it until the shooter's stop (or its
        // longest burst, 5 000 + 1 000 ms, A-8); stop_fire sends 0 at once (:62,81). There is no afterburn: RSC's loop is dead
        // code (:68,85-87) and decision O-W10 is "none" again (O-R3, 2026-10-18).
        _loadouts.Set(Shooter, new CombatLoadout("firebird", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(turretId: "firebird");
        await HitAsync([Target(Victim)], turretId: "firebird", tickPeriodMs: CombatService.StreamTickPeriodMs);
        Assert.Equal(CombatService.FirebirdHitTemperature, _combat.TryGetCombatant(Victim)!.Temperature);
        _combat.TakeTemperatureEvents();

        _clock.AdvanceMilliseconds(2000);
        Assert.Empty(_combat.TickClocks().Burns);
        Assert.Equal(CombatService.FirebirdHitTemperature, _combat.TryGetCombatant(Victim)!.Temperature);

        Assert.True(_combat.Stop(Shooter, "firebird"));

        Assert.Equal(0.0, _combat.TryGetCombatant(Victim)!.Temperature);
        Assert.Equal(0.0, Assert.Single(_combat.TakeTemperatureEvents()).Temperature);
        var burns = new List<CombatBurnTick>();
        for (var elapsed = 0; elapsed < 10_000; elapsed += 50)
        {
            _clock.AdvanceMilliseconds(50);
            burns.AddRange(_combat.TickClocks().Burns);
        }

        Assert.Empty(burns);
        Assert.Equal(0.0, _combat.TryGetCombatant(Victim)!.Temperature);
    }

    // RSC's freeze (K/battles/weapons/FreezeWeaponHandler.kt): the first tick on a tank no freeze holds sets × 0.3 on its speed,
    // turn speed and turret speed (:38-40,74-76) and temperature −0.8 (:77); later ticks only damage. When the last freeze lets
    // go, × 1.0 after 3 500 ms (:91,96-99), then −0.6 / −0.3 / 0 after sequential delays of 500 / 1 000 / 1 500 ms
    // (:100,122-126). Every number is typed here on purpose.

    [Fact]
    public async Task Freeze_FirstTickSlowsToPointThree_AndChillsToMinusPointEight_LaterTicksSendNothing()
    {
        // Damage 440 per tick (freeze m0 damage.fixed, W/freeze.json:60) and no push.
        Freezer(Shooter);
        Assert.True((await ShootAsync(turretId: "freeze")).IsSuccess);

        var hit = Assert.Single((await StreamTickAsync("freeze")).Damaged);
        var frozen = Assert.Single(_combat.TakeTemperatureEvents());
        _clock.AdvanceMilliseconds(CombatService.StreamTickPeriodMs);
        var second = Assert.Single((await StreamTickAsync("freeze")).Damaged);

        Assert.Equal((440.0, 0.0), (hit.Damage, hit.Impulse));
        Assert.Equal((Victim, -0.8, 0.3), (frozen.PlayerId, frozen.Temperature, frozen.SlowFactor));
        Assert.Equal(440.0, second.Damage, 6);
        Assert.Empty(_combat.TakeTemperatureEvents());
        Assert.Equal((-0.8, 0.3), ThermalOf(Victim)); // late joiners see it too
        Assert.Equal((-0.8, 0.3), (CombatService.FreezeTemperature, CombatService.FreezeSlowFactor));
    }

    [Fact]
    public async Task Freeze_Release_HoldsThreeAndAHalfSeconds_ThenRestoresSpeed_ThenThawsInThreeSteps()
    {
        // Each step is published on the first 50 ms pass at or after it.
        Freezer(Shooter);
        await ShootAsync(turretId: "freeze");
        await StreamTickAsync("freeze");
        _combat.TakeTemperatureEvents();
        Assert.True(_combat.Stop(Shooter, "freeze"));

        var events = await RunThermalClockAsync(_clock.UtcNow, 8000);

        Assert.Equal(new (int, double, double)[] { (3500, -0.8, 1.0), (4000, -0.6, 1.0), (5000, -0.3, 1.0), (6500, 0.0, 1.0) }, events);
        Assert.Equal((3500, 6500), (CombatService.FreezeHoldMs, CombatService.FreezeThawEndMs));
    }

    [Fact]
    public async Task Freeze_IsReferenceCountedOverTheFreezers_TheLastReleaseStartsTheSchedule()
    {
        // O-W11 (kept): RSC keeps the slow per shooter, so one freezer's stop restored a victim another still held; here the
        // schedule starts only when the last freezer holding the victim lets go.
        Freezer(Shooter);
        Freezer(Bystander);
        await ShootAsync(turretId: "freeze");
        await ShootAsync(playerId: Bystander, turretId: "freeze");
        await StreamTickAsync("freeze");
        await StreamTickAsync("freeze", shooterId: Bystander);
        _combat.TakeTemperatureEvents();

        Assert.True(_combat.Stop(Shooter, "freeze"));
        var held = await RunThermalClockAsync(_clock.UtcNow, 8000);
        var stillFrozen = ThermalOf(Victim);
        Assert.True(_combat.Stop(Bystander, "freeze"));
        var thaw = await RunThermalClockAsync(_clock.UtcNow, 6500);

        Assert.Empty(held);
        Assert.Equal((-0.8, 0.3), stillFrozen);
        Assert.Equal((6500, 0.0, 1.0), thaw[^1]);
        Assert.Equal((0.0, 1.0), ThermalOf(Victim));
    }

    [Fact]
    public async Task Freeze_WhoseShooterDies_StartsTheScheduleFromItsLastTick()
    {
        // ASSUMPTION A-8: a freezer that can no longer send its stop (here: destroyed) lets go from its last tick on the victim.
        _loadouts.Set(Shooter, new CombatLoadout("freeze", 0, "wasp", 0, 100.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await ShootAsync(turretId: "freeze");
        await StreamTickAsync("freeze");
        var lastTick = _clock.UtcNow;
        _combat.TakeTemperatureEvents();
        Assert.NotNull(_combat.SelfDestruct(Shooter));

        var events = await RunThermalClockAsync(lastTick, 8000);

        Assert.Equal(new (int, double, double)[] { (3500, -0.8, 1.0), (4000, -0.6, 1.0), (5000, -0.3, 1.0), (6500, 0.0, 1.0) }, events);
    }

    [Fact]
    public async Task Freeze_ATickDuringTheThaw_FreezesAgain()
    {
        // RSC's speedReduced is false again once the restore ran (:96-98), so the next tick freezes the tank afresh (:74-77);
        // here a tick also cancels the schedule it falls into, so a tank under the stream is never restored.
        Freezer(Shooter);
        await ShootAsync(turretId: "freeze");
        await StreamTickAsync("freeze");
        Assert.True(_combat.Stop(Shooter, "freeze"));
        _combat.TakeTemperatureEvents();
        await RunThermalClockAsync(_clock.UtcNow, 4200);
        var thawing = ThermalOf(Victim);

        Assert.True((await ShootAsync(turretId: "freeze")).IsSuccess); // the next press
        await StreamTickAsync("freeze");
        var refrozen = Assert.Single(_combat.TakeTemperatureEvents());
        var later = await RunThermalClockAsync(_clock.UtcNow, 8000);

        Assert.Equal((-0.6, 1.0), thawing);
        Assert.Equal((-0.8, 0.3), (refrozen.Temperature, refrozen.SlowFactor));
        Assert.Empty(later);
        Assert.Equal((-0.8, 0.3), ThermalOf(Victim));
    }

    [Fact]
    public async Task Freeze_ThawSteps_AreNotPublishedWhileAFirebirdHoldsTheTank_TheSlowStillRestores()
    {
        // P2: RSC sends the firebird's 0.7 on every one of its ticks (FlamethrowerWeaponHandler.kt:32,48-49) and the freeze's
        // steps on the freeze's own clock (FreezeWeaponHandler.kt:122-126), so on a heated tank the heat is what stays drawn.
        // Here a firebird's heat stands while it holds the tank: the restore at +3 500 ms goes out with 0.7, the thaw steps do
        // not; when the firebird lets go (+5 200) the tank shows the freeze's temperature of that moment, −0.3, then 0 at +6 500.
        Freezer(Shooter);
        _loadouts.Set(Bystander, new CombatLoadout("firebird", 0, "titan", 0, 420.0));
        await ShootAsync(turretId: "freeze");
        await ShootAsync(playerId: Bystander, turretId: "firebird");
        await StreamTickAsync("freeze");
        await StreamTickAsync("firebird", shooterId: Bystander);
        var heated = ThermalOf(Victim);
        _combat.TakeTemperatureEvents();
        Assert.True(_combat.Stop(Shooter, "freeze"));

        // The firebird keeps ticking every 500 ms until its stop (its press is 5 200 ms old then, inside its 5 s burst + 1 s slack).
        var events = await RunThermalClockAsync(_clock.UtcNow, 8000, async at =>
        {
            if (at < 5200 && at % CombatService.StreamTickPeriodMs == 0) await StreamTickAsync("firebird", shooterId: Bystander);
            if (at == 5200) Assert.True(_combat.Stop(Bystander, "firebird"));
        });

        Assert.Equal((0.7, 0.3), heated);
        Assert.Equal(new (int, double, double)[] { (3500, 0.7, 1.0), (5200, -0.3, 1.0), (6500, 0.0, 1.0) }, events);
    }

    [Fact]
    public async Task Freeze_FirstTickOnAHeatedTank_ShowsColdOnce_TheFirebirdsNextTickShowsHeat()
    {
        // RSC: the freeze sends −0.8 once, on its first tick (:77); the firebird sends 0.7 on every tick (:48-49).
        Freezer(Shooter);
        _loadouts.Set(Bystander, new CombatLoadout("firebird", 0, "titan", 0, 420.0));
        await ShootAsync(playerId: Bystander, turretId: "firebird");
        await ShootAsync(turretId: "freeze");
        await StreamTickAsync("firebird", shooterId: Bystander);
        _combat.TakeTemperatureEvents();

        await StreamTickAsync("freeze");
        var cold = Assert.Single(_combat.TakeTemperatureEvents());
        _clock.AdvanceMilliseconds(CombatService.StreamTickPeriodMs);
        await StreamTickAsync("firebird", shooterId: Bystander);
        var heat = Assert.Single(_combat.TakeTemperatureEvents());

        Assert.Equal((-0.8, 0.3), (cold.Temperature, cold.SlowFactor));
        Assert.Equal((0.7, 0.3), (heat.Temperature, heat.SlowFactor));
    }

    [Fact]
    public async Task Firebird_StopOnAFrozenTank_LeavesItsFrost()
    {
        // O5 (kept): a firebird's stop touches only the tanks it held, and one a freeze still holds goes back to the freeze's
        // −0.8 — not to 0 (RSC's stop_fire sends "0", FlamethrowerWeaponHandler.kt:62,81, over a slow that is still on).
        Freezer(Shooter);
        _loadouts.Set(Bystander, new CombatLoadout("firebird", 0, "titan", 0, 420.0));
        await ShootAsync(turretId: "freeze");
        await ShootAsync(playerId: Bystander, turretId: "firebird");
        await StreamTickAsync("freeze");
        await StreamTickAsync("firebird", shooterId: Bystander);
        _combat.TakeTemperatureEvents();

        Assert.True(_combat.Stop(Bystander, "firebird"));

        var frost = Assert.Single(_combat.TakeTemperatureEvents());
        Assert.Equal((-0.8, 0.3), (frost.Temperature, frost.SlowFactor));
    }

    [Fact]
    public async Task RepairKit_StopsItsUsersFreezeAndHeat_AndKeepsThemOffWhileItRuns()
    {
        // Owner request of 2026-11-05 ("repair kit: stops freezing/burning effects", replacing r9's no-cleanse): a frozen or
        // heated tank that uses a kit is free at once and stays free for the kit's 2.5 s; after it a stream takes hold again.
        const string heater = "p-heater";
        Freezer(Shooter);
        _loadouts.Set(heater, new CombatLoadout("firebird", 0, "titan", 0, 420.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await ShootAsync(turretId: "freeze");
        await ShootAsync(playerId: heater, turretId: "firebird");
        await StreamTickAsync("freeze");
        await StreamTickAsync("firebird", shooterId: heater, victimId: Bystander);
        _combat.TakeTemperatureEvents();

        Assert.True(_combat.ApplyDropEffect(BattleId, Victim, EffectIds.RepairKit));
        Assert.True(_combat.ApplyDropEffect(BattleId, Bystander, EffectIds.RepairKit));

        Assert.Equal(2, _combat.TakeTemperatureEvents().Length);
        Assert.Equal((0.0, 1.0), ThermalOf(Victim));
        Assert.Equal((0.0, 1.0), ThermalOf(Bystander));

        // The streams keep hitting while the kit runs: damage lands, no cold and no heat.
        await StreamTickAsync("freeze");
        await StreamTickAsync("firebird", shooterId: heater, victimId: Bystander);
        Assert.Empty(_combat.TakeTemperatureEvents());
        Assert.Equal((0.0, 1.0), ThermalOf(Victim));
        Assert.Equal((0.0, 1.0), ThermalOf(Bystander));

        // The kit's 2.5 s are over: the next tick freezes the tank again.
        _clock.AdvanceMilliseconds(2_500);
        _combat.TickClocks();
        _combat.TakeTemperatureEvents();
        await StreamTickAsync("freeze");
        Assert.Equal((-0.8, 0.3), ThermalOf(Victim));
    }

    [Fact]
    public async Task RepairKit_OfAFreezer_ReleasesTheVictimsItHolds_AtOnce_AtFullSpeed()
    {
        // ASSUMPTION A-7: RSC's repair kit runs its freeze user's Repair() (RepairKitEffect.kt:49-52 → FreezeWeaponHandler.kt:107-120):
        // every tank that freeze holds goes to temperature 0 at once, its slow restored. RSC multiplies by 0.0 there (:114), a
        // bug the running RSC jar does not have (runtime.verify.md RT-01); here × 1.0. A tank another freeze still holds stays
        // frozen (O-W11), and nothing is scheduled afterwards.
        const string otherFreezer = "p-freezer";
        Freezer(Shooter);
        Freezer(otherFreezer);
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await ShootAsync(turretId: "freeze");
        await ShootAsync(playerId: otherFreezer, turretId: "freeze");
        await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "freeze", 0,
            [Target(Victim, distance: 3.0), Target(Bystander, distance: 3.0)], CombatService.StreamTickPeriodMs), Ct);
        await StreamTickAsync("freeze", shooterId: otherFreezer, victimId: Bystander);
        _combat.TakeTemperatureEvents();

        Assert.True(_combat.ApplyDropEffect(BattleId, Shooter, EffectIds.RepairKit));

        var released = Assert.Single(_combat.TakeTemperatureEvents());
        Assert.Equal((Victim, 0.0, 1.0), (released.PlayerId, released.Temperature, released.SlowFactor));
        Assert.Equal((-0.8, 0.3), ThermalOf(Bystander));
        Assert.Empty(await RunThermalClockAsync(_clock.UtcNow, 8000));
    }

    [Fact]
    public async Task FriendlyFireOff_StreamsLeaveATeammatesTemperatureAlone()
    {
        // r9 / O4: RSC's streams skip a teammate whole unless friendly fire is on (FlamethrowerWeaponHandler.kt:40-41;
        // FreezeWeaponHandler.kt:68) — no damage and no temperature; the owner's same-team cleanse (a firebird thawing a frozen
        // teammate, a freeze putting out a burning one) is gone.
        const string gunner = "p-gunner";
        Freezer(Shooter);
        _loadouts.Set(Bystander, new CombatLoadout("firebird", 0, "titan", 0, 420.0));
        _loadouts.Set(gunner, new CombatLoadout("vulcan", 0, "titan", 0, 42000.0));
        await ShootAsync(turretId: "freeze");
        await ShootAsync(playerId: Bystander, turretId: "firebird");
        await StreamTickAsync("freeze");                                   // the victim's enemy freezes it
        await _combat.EnsureCombatantAsync(BattleId, gunner, Ct);
        Assert.True(_combat.SetBurning(gunner, true));                      // the gunner's own vulcan overheat
        _combat.TakeTemperatureEvents();

        var firebirdOnTeammate = await StreamTickAsync("firebird", shooterId: Bystander, sameTeam: true);
        _clock.AdvanceMilliseconds(CombatService.StreamTickPeriodMs);
        var freezeOnTeammate = await StreamTickAsync("freeze", victimId: gunner, sameTeam: true);

        Assert.Empty(firebirdOnTeammate.Damaged);
        Assert.Empty(freezeOnTeammate.Damaged);
        Assert.Empty(_combat.TakeTemperatureEvents());
        Assert.Equal((-0.8, 0.3), ThermalOf(Victim));
        Assert.True(Assert.Single(_combat.SnapshotBattle(BattleId, [gunner])).Burning);
        Assert.Equal((0.0, 1.0), ThermalOf(gunner));
    }

    [Fact]
    public async Task FriendlyFireOn_AFreezeTreatsATeammateAsAnEnemy_AndPutsNoBurnOut()
    {
        // With friendly fire on RSC's freeze treats the teammate as an enemy (FreezeWeaponHandler.kt:68): 440 and the first
        // tick's −0.8 / × 0.3. The vulcan's own burn flag stays up (no cleanse, r9).
        const string gunner = "p-gunner";
        Freezer(Shooter);
        _loadouts.Set(gunner, new CombatLoadout("vulcan", 0, "titan", 0, 42000.0));
        await ShootAsync(turretId: "freeze");
        await _combat.EnsureCombatantAsync(BattleId, gunner, Ct);
        Assert.True(_combat.SetBurning(gunner, true));
        _combat.TakeTemperatureEvents();

        var hit = await StreamTickAsync("freeze", victimId: gunner, sameTeam: true, friendlyFire: true);

        Assert.Equal(440.0, Assert.Single(hit.Damaged).Damage, 6);
        var thermal = Assert.Single(_combat.TakeTemperatureEvents());
        Assert.Equal((gunner, -0.8, true, 0.3), (thermal.PlayerId, thermal.Temperature, thermal.Burning, thermal.SlowFactor));
    }

    /// <summary>The shooter-side freeze m0 on titan, and the victim on a 42 000 HP titan, for the thermal tests.</summary>
    private void Freezer(string playerId)
    {
        _loadouts.Set(playerId, new CombatLoadout("freeze", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
    }

    /// <summary>One stream tick of <paramref name="shooterId"/>'s <paramref name="turretId"/> on one tank at 3 m (W = 1).</summary>
    private Task<CombatHitResult> StreamTickAsync(string turretId, string shooterId = Shooter, string victimId = Victim,
        bool sameTeam = false, bool friendlyFire = false)
        => _combat.ResolveHitAsync(new CombatHitRequest(BattleId, shooterId, turretId, 0,
            [Target(victimId, distance: 3.0, sameTeam: sameTeam)], CombatService.StreamTickPeriodMs, FriendlyFire: friendlyFire), Ct);

    /// <summary>What a joiner is told of <paramref name="playerId"/>'s temperature and slow (<c>battle.combat.states</c>).</summary>
    private (double Temperature, double Slow) ThermalOf(string playerId)
    {
        var state = Assert.Single(_combat.SnapshotBattle(BattleId, [playerId]));
        return (state.Temperature, state.SlowFactor ?? 1.0);
    }

    /// <summary>
    /// Runs the 50 ms combat clock for <paramref name="durationMs"/> and returns the thermal events it published for
    /// <paramref name="playerId"/>, each stamped with its time in ms after <paramref name="since"/>; <paramref name="beforePass"/>
    /// runs before every pass with that time (a stream that keeps ticking, a stop).
    /// </summary>
    private async Task<List<(int AtMs, double Temperature, double Slow)>> RunThermalClockAsync(
        DateTime since, int durationMs, Func<int, Task>? beforePass = null, string playerId = Victim)
    {
        var events = new List<(int AtMs, double Temperature, double Slow)>();
        var end = _clock.UtcNow.AddMilliseconds(durationMs);
        while (_clock.UtcNow < end)
        {
            _clock.AdvanceMilliseconds(50);
            var at = (int)Math.Round((_clock.UtcNow - since).TotalMilliseconds);
            if (beforePass is not null) await beforePass(at);
            _combat.TickClocks();
            foreach (var e in _combat.TakeTemperatureEvents())
            {
                if (e.PlayerId == playerId) events.Add((at, e.Temperature, e.SlowFactor));
            }
        }

        return events;
    }

    [Fact]
    public async Task Stream_BeyondItsRangePlusTheSlack_DoesNothing()
    {
        // freeze m0 reach 19.75 m (special_entity.damageAreaRange, SD:480) + the A-11 slack: the 0.2.3 hotfix's flat 20 m is
        // gone.
        _loadouts.Set(Shooter, new CombatLoadout("freeze", 0, "titan", 0, 420.0));
        var slack = 2 * HullGeometry.Of("titan").BoundingRadius;

        var inside = await HitAsync([Target(Victim, distance: 19.75 + slack)], turretId: "freeze",
            tickPeriodMs: CombatService.StreamTickPeriodMs);
        _clock.AdvanceMilliseconds(CombatService.StreamTickPeriodMs);
        var outside = await HitAsync([Target(Victim, distance: 19.75 + slack + 0.01)], turretId: "freeze",
            tickPeriodMs: CombatService.StreamTickPeriodMs);

        Assert.Single(inside.Damaged);
        Assert.Empty(outside.Damaged);
    }

    [Fact]
    public async Task DoubleDamage_OfAFrozenShooter_StillDoubles()
    {
        // Decision D4: RSC applies DoubleDamage unconditionally (K/battles/DamageProcessor.kt:77-81); the hotfix rule that a
        // frozen shooter lost it is gone.
        _loadouts.Set(Shooter, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        _loadouts.Set(Bystander, new CombatLoadout("freeze", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        await ShootAsync(playerId: Bystander, turretId: "freeze");
        await HitAsync([Target(Shooter)], shooterId: Bystander, turretId: "freeze", tickPeriodMs: CombatService.StreamTickPeriodMs);
        Assert.True(_combat.TryGetCombatant(Shooter)!.Temperature < 0);
        _combat.ApplyDropEffect(BattleId, Shooter, EffectIds.DoubleDamage);
        await ShootAsync();

        var damage = Assert.Single((await HitAsync([Target(Victim)])).Damaged);

        Assert.Equal(SmokyMaxDamage * 2.0, damage.Damage, 6);
    }

    // ── the roll (docs/RSC_PORT_SPEC.md §4.1.1) ─────────────────────────────────

    [Fact]
    public void GaussianRoll_IsClampedAroundTheMiddle_WithASixthOfTheRangeAsSigma()
    {
        // K/extensions/Random.kt:6-10: clamp((from + to)/2 + (to − from)/6 · N(0,1), from, to); a fixed value stays itself.
        var random = new Random(12345);
        var rolls = Enumerable.Range(0, 20_000).Select(_ => CombatService.GaussianRoll(210.0, 330.0, random)).ToArray();
        var mean = rolls.Average();
        var sigma = Math.Sqrt(rolls.Select(r => (r - mean) * (r - mean)).Average());

        Assert.All(rolls, r => Assert.InRange(r, 210.0, 330.0));
        Assert.InRange(mean, 269.0, 271.0);
        Assert.InRange(sigma, 19.0, 20.5); // (330 − 210)/6 = 20, a hair under it from the ±3σ clamp
        Assert.Equal(380.0, CombatService.GaussianRoll(380.0, 380.0, random));
    }

    [Fact]
    public async Task Hammer_KeepsItsTankiVerseImpulseScale()
    {
        // Decision D3: hammer is not in RSC and keeps impactCoeff × 1 500 N·s and the uniform roll. It has a distance falloff of its
        // own (GarageModification.Weakening: profile range_of_max_damage_m 40 → range_of_min_damage_m 50 m at M0, weak_damage
        // 25 %), so the roll is read inside the full-damage range and the floor is pinned apart below.
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(turretId: "hammer");
        var hammer = new GarageCatalog().ByCategory("turret").Single(t => t.Id == "hammer").Modifications[0];

        var damage = Assert.Single((await HitAsync([Target(Victim)], turretId: "hammer")).Damaged);
        var far = Assert.Single((await HitAsync([Target(Victim, distance: 500.0)], turretId: "hammer")).Damaged);

        Assert.Null(hammer.Mechanics);
        Assert.Equal(540.0, hammer.Stats["damageMax"], 6); // profile hammer damage_per_shot_hp: the whole nine-pellet shot
        Assert.Equal(540.0, damage.Damage, 6);
        Assert.Equal(3.15 * CombatService.ImpulseNewtonSecondsPerCoeff, damage.Impulse, 6); // profile impact_force 315 / 100
        Assert.Equal(hammer.ImpactCoeff * CombatService.ImpulseNewtonSecondsPerCoeff, damage.Impulse, 6);
        Assert.Equal(540.0 * 0.25, far.Damage, 6); // beyond 50 m: the 25 % floor; the push is not weakened (D3)
        Assert.Equal(damage.Impulse, far.Impulse, 6);
    }

    [Fact]
    public async Task Vulcan_PushesItsVictimWithAQuarterOfItsRowsImpulse()
    {
        // The row's impactCoeff stays the garage's number; the push a hit tick delivers is VulcanImpulseScale of it.
        _loadouts.Set(Shooter, new CombatLoadout("vulcan", 3, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await ShootAsync(turretId: "vulcan", modification: 3);
        var vulcan = new GarageCatalog().ByCategory("turret").Single(t => t.Id == "vulcan").Modifications[3];

        var damage = Assert.Single((await HitAsync([Target(Victim)], turretId: "vulcan", modification: 3,
            tickPeriodMs: CombatService.VulcanTickPeriodMs)).Damaged);

        Assert.Equal(0.25, CombatService.VulcanImpulseScale);
        Assert.Equal(vulcan.ImpactCoeff * CombatService.ImpulseNewtonSecondsPerCoeff * CombatService.VulcanImpulseScale, damage.Impulse, 6);
    }

    // ── the tick clock (§5.6) ────────────────────────────────────────────────────

    [Fact]
    public async Task Hit_WithATickPeriodOtherThanTheConfiguredOne_IsInvalidPayload()
    {
        _loadouts.Set(Shooter, new CombatLoadout("firebird", 0, "titan", 0, 420.0));
        await ShootAsync(turretId: "firebird");

        var result = await HitAsync([Target(Victim)], turretId: "firebird", tickPeriodMs: 100);

        Assert.Equal(ErrorCodes.InvalidPayload, result.ErrorCode);
    }

    [Fact]
    public async Task Hit_TickingFasterThanItsPeriod_IsTooSoon()
    {
        _loadouts.Set(Shooter, new CombatLoadout("vulcan", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 420.0));
        await ShootAsync(turretId: "vulcan");

        var first = await HitAsync([Target(Victim)], turretId: "vulcan", tickPeriodMs: CombatService.VulcanTickPeriodMs);
        _clock.AdvanceMilliseconds(100);
        var second = await HitAsync([Target(Victim)], turretId: "vulcan", tickPeriodMs: CombatService.VulcanTickPeriodMs);
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);
        var third = await HitAsync([Target(Victim)], turretId: "vulcan", tickPeriodMs: CombatService.VulcanTickPeriodMs);

        Assert.True(first.IsSuccess, first.ErrorCode);
        Assert.Equal(ErrorCodes.TooSoon, second.ErrorCode);
        Assert.True(third.IsSuccess, third.ErrorCode);
    }

    [Theory]
    [InlineData("firebird", CombatService.StreamTickPeriodMs)]
    [InlineData("freeze", CombatService.StreamTickPeriodMs)]
    [InlineData("isida", CombatService.StreamTickPeriodMs)]
    [InlineData("vulcan", CombatService.VulcanTickPeriodMs)]
    [InlineData("smoky", null)]
    public void ExpectedTickPeriod_MatchesTheFourContinuousWeapons(string turretId, int? expected)
        => Assert.Equal(expected, CombatService.ExpectedTickPeriodMs(turretId));

    // ── unknown target and a dead shooter ────────────────────────────────────────

    [Fact]
    public async Task Hit_NamingSomebodyFightingInAnotherBattle_IsUnknownTarget()
    {
        await _combat.EnsureCombatantAsync(OtherBattleId, Victim, Ct);
        await ShootAsync();

        var result = await HitAsync([Target(Victim)]);

        Assert.Equal(ErrorCodes.UnknownTarget, result.ErrorCode);
        Assert.Empty(result.Damaged);

        // The victim is untouched: still in their own battle, still at full health.
        var snapshot = _combat.TryGetCombatant(Victim);
        Assert.NotNull(snapshot);
        Assert.Equal(OtherBattleId, snapshot!.BattleId);
        Assert.Equal(snapshot.MaxHealth, snapshot.Health);
    }

    [Fact]
    public async Task Hit_FromADeadShooter_IsNotAlive()
    {
        await KillVictimAsync();
        _clock.Advance(TimeSpan.FromSeconds(SmokyReloadSeconds));

        var result = await HitAsync([Target(Shooter)], shooterId: Victim);

        Assert.Equal(ErrorCodes.NotAlive, result.ErrorCode);
    }

    // ── posthumous hits (owner decision r10 of 2026-10-18) ──────────────────────
    // RSC checks no source state: a hit names its target and is dealt (K/battles/weapons/SmokyWeaponHandler.kt:35-60 checks
    // the TARGET's state only, K/battles/DamageProcessor.kt:40-95 none), and the client's shells and hit batches outlive their
    // shooter (WC-10). The server spends a shot it accepted while the shooter was active (CombatService.MayResolveAfterDeath).

    [Fact]
    public async Task PosthumousHit_OfAShotAcceptedWhileAlive_IsResolved_AndItsKillIsCredited()
    {
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "wasp", 0, 200.0));
        Assert.True((await ShootAsync()).IsSuccess);
        Assert.NotNull(_combat.SelfDestruct(Shooter));

        var result = await HitAsync([Target(Victim)], requireShot: true);

        Assert.True(result.IsSuccess, result.ErrorCode);
        var kill = Assert.Single(result.Killed);
        Assert.Equal((Victim, Shooter, true), (kill.VictimId, kill.KillerId, kill.Credited));
        Assert.Equal(SmokyMaxDamage, Assert.Single(result.Damaged).Damage, 6);
        var counters = _combat.GetCounters(Shooter);
        Assert.Equal((1, 1), (counters.Kills, counters.Deaths));
    }

    [Fact]
    public async Task PosthumousHit_WithNoShotAcceptedBeforeTheDeath_IsNotAlive()
    {
        await _combat.EnsureCombatantAsync(BattleId, Shooter, Ct);
        await _combat.EnsureCombatantAsync(BattleId, Victim, Ct);
        Assert.NotNull(_combat.SelfDestruct(Shooter));

        var shot = await ShootAsync();
        var hit = await HitAsync([Target(Victim)], requireShot: true);

        Assert.Equal(ErrorCodes.NotAlive, shot.ErrorCode);
        Assert.Equal(ErrorCodes.NotAlive, hit.ErrorCode);
    }

    [Fact]
    public async Task PosthumousHit_AfterTheShotWindow_IsNotAlive()
    {
        await _combat.EnsureCombatantAsync(BattleId, Victim, Ct);
        Assert.True((await ShootAsync()).IsSuccess);
        Assert.NotNull(_combat.SelfDestruct(Shooter));
        _clock.AdvanceMilliseconds(CombatService.ShotHitWindowMs + 1);

        var hit = await HitAsync([Target(Victim)], requireShot: true);

        Assert.Equal(ErrorCodes.NotAlive, hit.ErrorCode);
    }

    [Fact]
    public async Task PosthumousHit_CannotSpendTheShotOfAPreviousLife()
    {
        // The spawn empties the queue (ResetWeaponClocks): a phantom refuses the hit as not alive, and once active the shot of
        // the life before is not there to spend.
        await _combat.EnsureCombatantAsync(BattleId, Victim, Ct);
        Assert.True((await ShootAsync()).IsSuccess);
        Assert.NotNull(_combat.SelfDestruct(Shooter));
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        Assert.Single(_combat.TickRespawns((_, _) => new SpawnPoint(new Vector3Dto(0.0, 0.0, 0.0), 0.0)).Respawns);

        var asNewcome = await HitAsync([Target(Victim)], requireShot: true);
        _combat.SetLifeStateForTests(BattleId, Shooter, TankLifeState.Active);
        var asActive = await HitAsync([Target(Victim)], requireShot: true);

        Assert.Equal(ErrorCodes.NotAlive, asNewcome.ErrorCode);
        Assert.Equal(ErrorCodes.TooSoon, asActive.ErrorCode);
    }

    [Fact]
    public async Task PosthumousHit_AfterAnEquipmentChange_IsNotAlive_InsideTheShotWindow()
    {
        // The queue reset itself (ResetWeaponClocks), which the spawn above cannot isolate (RespawnDelayMs > ShotHitWindowMs): a
        // dead shooter that changes its hull keeps its turret, so only the emptied queue refuses a hit well inside the window.
        await _combat.EnsureCombatantAsync(BattleId, Victim, Ct);
        Assert.True((await ShootAsync()).IsSuccess);
        Assert.NotNull(_combat.SelfDestruct(Shooter));
        Assert.NotNull(_combat.ChangeLoadout(BattleId, Shooter, new CombatLoadout("smoky", 0, "wasp", 0, 200.0)));

        var hit = await HitAsync([Target(Victim)], requireShot: true);

        Assert.Equal(ErrorCodes.NotAlive, hit.ErrorCode);
    }

    [Fact]
    public async Task PosthumousTwinsShells_EachSpendTheirOwnShot()
    {
        // twins m0: reload 250 ms (SD:607), roll 90-120 (W/twins.json:58-59) pinned at 120, W = 1 inside 15 m (SD:609).
        _loadouts.Set(Shooter, new CombatLoadout("twins", 0, "titan", 0, 420.0));
        Assert.True((await ShootAsync(turretId: "twins")).IsSuccess);
        _clock.AdvanceMilliseconds(TwinsReloadMs);
        Assert.True((await ShootAsync(turretId: "twins")).IsSuccess);
        Assert.NotNull(_combat.SelfDestruct(Shooter));

        var first = await HitAsync([Target(Victim)], turretId: "twins", requireShot: true);
        var second = await HitAsync([Target(Victim)], turretId: "twins", requireShot: true);
        var third = await HitAsync([Target(Victim)], turretId: "twins", requireShot: true);

        Assert.Equal(120.0, Assert.Single(first.Damaged).Damage, 6);
        Assert.Equal(120.0, Assert.Single(second.Damaged).Damage, 6);
        Assert.Equal(ErrorCodes.NotAlive, third.ErrorCode);
    }

    [Fact]
    public async Task PosthumousDummyShot_IsNeverSpent()
    {
        // A dummy (barrel under the map, RSC fire_dummy: O/samona/Qozyrolej.as:81-87) queues no shell, alive or dead.
        _loadouts.Set(Shooter, new CombatLoadout("twins", 0, "titan", 0, 420.0));
        await _combat.EnsureCombatantAsync(BattleId, Victim, Ct);
        Assert.True((await _combat.TryShootAsync(BattleId, Shooter, "twins", 0, Origin, Direction, Ct, dummy: true)).IsSuccess);
        Assert.NotNull(_combat.SelfDestruct(Shooter));

        var hit = await HitAsync([Target(Victim)], turretId: "twins", requireShot: true);

        Assert.Equal(ErrorCodes.NotAlive, hit.ErrorCode);
    }

    [Fact]
    public async Task PosthumousHammerVulcanAndStrikerHits_StayRefused()
    {
        // Decision 1 / D3: hammer, vulcan and the striker keep their rules — a dead shooter's hit is refused as before. The
        // striker's rocket was accepted while it was alive and is still in the air (a death clears no rocket; the spawn does,
        // CombatStriker.cs ResetStriker), so only the liveness rule refuses its burst.
        const string striker = "p-striker";
        await _combat.EnsureCombatantAsync(BattleId, Victim, Ct);
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, 420.0));
        Assert.True((await ShootAsync(turretId: "hammer")).IsSuccess);
        Assert.NotNull(_combat.SelfDestruct(Shooter));
        var hammer = await HitAsync([Target(Victim)], turretId: "hammer", requireShot: true);

        _loadouts.Set(Bystander, new CombatLoadout("vulcan", 0, "titan", 0, 420.0));
        Assert.True((await ShootAsync(playerId: Bystander, turretId: "vulcan")).IsSuccess);
        Assert.NotNull(_combat.SelfDestruct(Bystander));
        _clock.AdvanceMilliseconds(100);
        var vulcan = await HitAsync([Target(Victim)], shooterId: Bystander, turretId: "vulcan",
            tickPeriodMs: CombatService.VulcanTickPeriodMs, requireShot: true);

        _loadouts.Set(striker, new CombatLoadout("striker", 0, "titan", 0, 420.0));
        Assert.True((await _combat.TryShootAsync(BattleId, striker, "striker", 0, Origin, Direction, Ct, rocketId: 1)).IsSuccess);
        Assert.NotNull(_combat.SelfDestruct(striker));
        var rocket = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, striker, "striker", 0,
            [Target(Victim)], null, RequireShot: true, RocketId: 1), Ct);

        Assert.Equal(ErrorCodes.NotAlive, hammer.ErrorCode);
        Assert.Equal(ErrorCodes.NotAlive, vulcan.ErrorCode);
        Assert.Equal(ErrorCodes.NotAlive, rocket.ErrorCode);
        var victim = _combat.TryGetCombatant(Victim);
        Assert.Equal(victim!.MaxHealth, victim.Health);
    }

    [Fact]
    public async Task PosthumousFreezeTick_InsideTheWindow_IsResolved_ALaterOneIsNot()
    {
        // The tick due at the death plus the tick gate's network allowance (PosthumousTickWindowMs, A-S28) still counts: 500 ms
        // after the death it is dealt (freeze m0 damage.fixed 440, W/freeze.json:60; W = 1 inside 5 m), 1 000 ms after it is not.
        _loadouts.Set(Shooter, new CombatLoadout("freeze", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 42000.0));
        Assert.True((await ShootAsync(turretId: "freeze")).IsSuccess);
        var alive = await HitAsync([Target(Victim)], turretId: "freeze", tickPeriodMs: CombatService.StreamTickPeriodMs,
            requireShot: true);
        _clock.AdvanceMilliseconds(500);
        Assert.NotNull(_combat.SelfDestruct(Shooter));

        _clock.AdvanceMilliseconds(500);
        var inside = await HitAsync([Target(Victim)], turretId: "freeze", tickPeriodMs: CombatService.StreamTickPeriodMs,
            requireShot: true);
        _clock.AdvanceMilliseconds(500);
        var later = await HitAsync([Target(Victim)], turretId: "freeze", tickPeriodMs: CombatService.StreamTickPeriodMs,
            requireShot: true);

        Assert.True(alive.IsSuccess, alive.ErrorCode);
        Assert.Equal(800, CombatService.PosthumousTickWindowMs);
        Assert.True(inside.IsSuccess, inside.ErrorCode);
        Assert.Equal(440.0, Assert.Single(inside.Damaged).Damage, 6);
        Assert.Equal(ErrorCodes.NotAlive, later.ErrorCode);
    }

    [Fact]
    public async Task PosthumousIsidaTick_HealsTheAlly_ButNotTheDeadHealer()
    {
        // isida m0: heal 60 per tick (W/isida.json:68) on the ally, 120 (W/isida.json:64) on an enemy. The dead healer gets no
        // self-heal (TryHeal needs an active target) and its heal tick opens no heal session (2015 ruleset, H1): with one tick
        // worth a whole point here, a session would pay that point once the idle timeout ran out.
        var experience = new Arena.Server.Options.ExperienceOptions { HealCentiPointsPerTick = 100 };
        var combat = new CombatService(new GarageCatalog(), _loadouts, logger: null, timeProvider: _clock,
            damageRoll: (_, max) => max, experience: experience);
        _loadouts.Set(Shooter, new CombatLoadout("isida", 0, "titan", 0, 420.0));
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "titan", 0, 2000.0));
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 420.0));
        await combat.EnsureCombatantAsync(BattleId, Victim, Ct);
        await combat.EnsureCombatantAsync(BattleId, Bystander, Ct);
        combat.SetHealthForTests(BattleId, Victim, 1000.0);
        Assert.True((await combat.TryShootAsync(BattleId, Shooter, "isida", 0, Origin, Direction, Ct)).IsSuccess);
        _clock.AdvanceMilliseconds(200);
        Assert.NotNull(combat.SelfDestruct(Shooter));

        _clock.AdvanceMilliseconds(100);
        var heal = await combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "isida", 0,
            [Target(Victim, sameTeam: true)], CombatService.StreamTickPeriodMs, RequireShot: true), Ct);
        _clock.AdvanceMilliseconds(500);
        var drain = await combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "isida", 0,
            [Target(Bystander)], CombatService.StreamTickPeriodMs, RequireShot: true), Ct);
        _clock.AdvanceMilliseconds(experience.IsidaIdleTimeoutMs);
        combat.TickClocks();

        Assert.True(heal.IsSuccess, heal.ErrorCode);
        var healed = Assert.Single(heal.Healed);
        Assert.Equal((Victim, Shooter, 60.0), (healed.PlayerId, healed.SourcePlayerId, healed.Amount));
        Assert.True(drain.IsSuccess, drain.ErrorCode);
        Assert.Equal(120.0, Assert.Single(drain.Damaged).Damage, 6);
        Assert.Empty(drain.Healed);
        Assert.Equal(0, combat.GetCounters(Shooter).Score);
    }

    // ── respawn ──────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Respawn_BringsTheTankBackAtFullHealthOnceTheDelayHasPassed()
    {
        await KillVictimAsync();

        // The hosted lifecycle clock is the authority now (CombatLifecycle.cs): nothing is revived lazily by a read.
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs - 1);
        Assert.Empty(_combat.TickRespawns().Respawns);
        var stillDead = _combat.TryGetCombatant(Victim);
        _clock.AdvanceMilliseconds(1);
        Assert.Single(_combat.TickRespawns().Respawns);
        var back = _combat.TryGetCombatant(Victim);

        Assert.NotNull(stillDead);
        Assert.False(stillDead!.IsAlive);
        Assert.Equal(0.0, stillDead.Health);
        Assert.NotNull(back);
        Assert.True(back!.IsAlive);
        Assert.Equal(TankLifeState.Newcome, back.State);
        Assert.Equal(back.MaxHealth, back.Health);
        Assert.Equal(1, back.Deaths);
    }

    // ── bookkeeping ──────────────────────────────────────────────────────────────

    [Fact]
    public async Task Forget_DropsTheCombatantAndTheirCounters()
    {
        await KillVictimAsync();

        Assert.True(_combat.Forget(Shooter));
        Assert.Equal(CombatCounters.Empty, _combat.GetCounters(Shooter));
        Assert.Null(_combat.TryGetCombatant(Shooter));
    }

    [Fact]
    public async Task ForgetBattle_DropsEveryCombatantOfThatBattleOnly()
    {
        await KillVictimAsync();
        await _combat.EnsureCombatantAsync(OtherBattleId, Bystander, Ct);

        var dropped = _combat.ForgetBattle(BattleId);

        Assert.Equal(2, dropped);
        Assert.NotNull(_combat.TryGetCombatant(Bystander));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private Task<CombatShotResult> ShootAsync(string playerId = Shooter, string turretId = "smoky", int modification = 0)
        => _combat.TryShootAsync(BattleId, playerId, turretId, modification, Origin, Direction, Ct);

    private Task<CombatShotResult> ChargeAsync(string playerId = Shooter, string turretId = "railgun", int modification = 0)
        => _combat.TryChargeAsync(BattleId, playerId, turretId, modification, Ct);

    private Task<CombatHitResult> HitAsync(
        CombatHitTarget[] targets,
        string shooterId = Shooter,
        string turretId = "smoky",
        int modification = 0,
        int? tickPeriodMs = null,
        bool requireShot = false)
        => _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, shooterId, turretId, modification, targets, tickPeriodMs, RequireShot: requireShot), Ct);

    private static CombatHitTarget Target(string playerId, double distance = 5.0, int pierceIndex = 0, bool sameTeam = false)
        => new(playerId, Point, distance, pierceIndex, sameTeam);

    /// <summary>One more smoky shot after the reload, at <paramref name="victimId"/> from <paramref name="distance"/> metres.</summary>
    private async Task<CombatDamage> HitAfterReloadAsync(string victimId, double distance)
    {
        _clock.Advance(TimeSpan.FromSeconds(SmokyReloadSeconds));
        Assert.True((await ShootAsync()).IsSuccess);
        return Assert.Single((await HitAsync([Target(victimId, distance: distance)])).Damaged);
    }

    /// <summary>The shooter's smoky (330 max, W/smoky.json:54) empties a 200 HP wasp victim in one hit.</summary>
    private async Task<CombatKill> KillVictimAsync()
    {
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "wasp", 0, 200.0));
        await ShootAsync();
        var result = await HitAsync([Target(Victim)]);
        return Assert.Single(result.Killed);
    }

    /// <summary>In-memory <see cref="ICombatLoadoutSource"/>: no SQLite, and it counts its reads.</summary>
    private sealed class FakeLoadouts : ICombatLoadoutSource
    {
        private static readonly CombatLoadout Default = new("smoky", 0, "titan", 0, 420.0);

        private readonly Dictionary<string, CombatLoadout> _byPlayer = new(StringComparer.Ordinal);
        private readonly Dictionary<string, int> _reads = new(StringComparer.Ordinal);

        public void Set(string playerId, CombatLoadout loadout) => _byPlayer[playerId] = loadout;

        public int Reads(string playerId) => _reads.TryGetValue(playerId, out var count) ? count : 0;

        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
        {
            _reads[playerId] = Reads(playerId) + 1;
            return Task.FromResult(_byPlayer.TryGetValue(playerId, out var loadout) ? loadout : Default);
        }
    }
}
