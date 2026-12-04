using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The striker on the server (docs/STRIKER_SPEC.md section 6, <c>CombatStriker.cs</c>): the laser's lock, the salvo's gates,
/// the rocket ids a <c>battle.hit</c> spends and the splash of a burst. The damage roll is pinned to its maximum and the
/// clock is a <see cref="FakeTimeProvider"/>, so every number is exact. The rows are the PROVISIONAL ones of
/// <see cref="StrikerProfileData"/> — what these tests pin is the rules around them, not that the numbers are historical.
/// </summary>
public sealed class StrikerCombatTests : IDisposable
{
    private const string BattleId = "b-striker";
    private const string Shooter = "p-striker";
    private const string Victim = "p-victim";
    private const string Bystander = "p-bystander";
    private const string Edge = "p-edge";
    private const string Outside = "p-outside";

    private static readonly StrikerModificationData M0 = StrikerProfileData.Modifications[0];
    private static readonly StrikerCommon Common = StrikerProfileData.Common;

    private static readonly Vector3Dto Origin = new(0.0, 1.0, 0.0);
    private static readonly Vector3Dto Direction = new(0.0, 0.0, -1.0);
    private static readonly Vector3Dto ShooterCentre = new(0.0, 1.0, 0.0);
    private static readonly Vector3Dto NearCentre = new(0.0, 1.0, -50.0);
    private static readonly Vector3Dto ReachCentre = new(0.0, 1.0, -380.0);
    private static readonly Vector3Dto FarCentre = new(0.0, 1.0, -520.0);

    private readonly FakeTimeProvider _clock = new();
    private readonly Loadouts _loadouts = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private readonly CombatService _combat;

    public StrikerCombatTests()
    {
        _loadouts.Set(Shooter, new CombatLoadout("striker", 0, "titan", 0, 4_200.0));
        _combat = new CombatService(new GarageCatalog(), _loadouts, logger: null, timeProvider: _clock,
            damageRoll: (_, max) => max);
    }

    private CancellationToken Ct => _timeout.Token;

    public void Dispose() => _timeout.Dispose();

    /// <summary>The reload after a lock-on salvo: 5 s on every modification (the owner's instruction, P-SALVO-RELOAD).</summary>
    private const int AfterSalvoReloadMs = 5_000;

    /// <summary>The gate allowance a schedule gate gives a frame: the clock tolerance plus the burst credit.</summary>
    private static int EarlyAllowanceMs => CombatService.ClockToleranceMs + CombatService.BurstCreditMs;

    // ── the rocket id and the tap ────────────────────────────────────────────────

    [Fact]
    public async Task ATap_IsOneUnguidedRocket_PaidFromTheReloadClock()
    {
        Assert.True((await TapAsync(1)).IsSuccess);

        // The schedule gate takes a frame the allowance early and not a millisecond more.
        _clock.AdvanceMilliseconds(M0.ReloadMs - EarlyAllowanceMs - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await TapAsync(2)).ErrorCode);
        _clock.AdvanceMilliseconds(1);
        Assert.True((await TapAsync(2)).IsSuccess);
    }

    [Fact]
    public async Task ARocketWithoutAnId_OrWithAnIdStillInTheAir_IsRefused()
    {
        Assert.Equal(ErrorCodes.InvalidPayload,
            (await _combat.TryShootAsync(BattleId, Shooter, "striker", 0, Origin, Direction, Ct)).ErrorCode);
        Assert.Equal(ErrorCodes.InvalidPayload, (await TapAsync(0)).ErrorCode);
        Assert.Equal(ErrorCodes.InvalidPayload, (await TapAsync(-3)).ErrorCode);

        Assert.True((await TapAsync(5)).IsSuccess);
        _clock.AdvanceMilliseconds(M0.ReloadMs);
        // The id is the rocket's own: while that rocket is in the air no other carries it.
        Assert.Equal(ErrorCodes.TooSoon, (await TapAsync(5)).ErrorCode);
        Assert.True((await TapAsync(6)).IsSuccess);
    }

    [Fact]
    public async Task ARocketIdThatLanded_MayBeUsedAgain()
    {
        await SeedAsync(Victim);
        Assert.True((await TapAsync(5)).IsSuccess);
        Assert.True((await HitAsync(5, Victim)).IsSuccess); // landed: spent, and the server forgets it

        // The server keeps no list of spent ids: what a hit can spend is the rockets in the air, and each of those paid its
        // own cycle. (A client that rebuilt its weapon in the same battle restarts its counter; it must not lose its rockets.)
        _clock.AdvanceMilliseconds(M0.ReloadMs);
        Assert.True((await TapAsync(5)).IsSuccess);
        Assert.True((await HitAsync(5, Victim)).IsSuccess);
        Assert.Equal(ErrorCodes.TooSoon, (await HitAsync(5, Victim)).ErrorCode); // but a landed rocket lands once
    }

    [Fact]
    public async Task ATarget_BelongsToASalvoAndASalvoToATarget()
    {
        await SeedAsync(Victim);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);

        var targetWithoutIndex = await _combat.TryShootAsync(
            BattleId, Shooter, "striker", 0, Origin, Direction, Ct, rocketId: 1, targetId: Victim);
        var indexWithoutTarget = await _combat.TryShootAsync(
            BattleId, Shooter, "striker", 0, Origin, Direction, Ct, rocketId: 2, salvoIndex: 0);
        var indexBeyondTheSalvo = await _combat.TryShootAsync(
            BattleId, Shooter, "striker", 0, Origin, Direction, Ct, rocketId: 3, targetId: Victim, salvoIndex: Common.SalvoRockets);

        Assert.Equal(ErrorCodes.InvalidPayload, targetWithoutIndex.ErrorCode);
        Assert.Equal(ErrorCodes.InvalidPayload, indexWithoutTarget.ErrorCode);
        Assert.Equal(ErrorCodes.InvalidPayload, indexBeyondTheSalvo.ErrorCode);
    }

    [Fact]
    public async Task AnotherTurretsRocketFields_AreNotTheStrikersBusiness()
    {
        // A smoky shot that carries a rocket id and a salvo is still an ordinary smoky shot: the fields are the striker's alone.
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 420.0));

        var result = await _combat.TryShootAsync(
            BattleId, Bystander, "smoky", 0, Origin, Direction, Ct, rocketId: 9, targetId: Victim, salvoIndex: 2);

        Assert.True(result.IsSuccess, result.ErrorCode);
    }

    // ── the laser's lock ─────────────────────────────────────────────────────────

    [Fact]
    public async Task TheLock_NamesAnEnemyInsideTheLasersReach_AndSaysWhenItChanged()
    {
        await SeedAsync(Victim);

        var first = await LockAsync(Victim);
        var again = await LockAsync(Victim);
        var atTheReach = await LockAsync(Victim, ReachCentre);
        var farther = await LockAsync(Victim, FarCentre);

        Assert.True(first.IsSuccess);
        Assert.True(first.Changed);
        Assert.True(again.IsSuccess);
        Assert.False(again.Changed); // already held: nothing to relay
        // The wiki's Striker "Range" (2018-10-15): 400 m on M0. 380 m is inside it, 520 m is beyond it (the poses are the server's).
        Assert.True(atTheReach.IsSuccess);
        Assert.Equal(ErrorCodes.UnknownTarget, farther.ErrorCode);
        Assert.False(farther.Changed);
    }

    [Fact]
    public async Task TheLock_RefusesATeamMate_ADeadTank_OneselfAndAStranger()
    {
        await SeedAsync(Victim);
        await KillAsync(Bystander);

        var teamMate = await _combat.TrySetLockAsync(BattleId, Shooter, "striker", 0, Victim, targetSameTeam: true,
            ShooterCentre, 0.0, NearCentre, 0.0, Ct);
        var wreck = await LockAsync(Bystander);
        var oneself = await LockAsync(Shooter);
        var stranger = await LockAsync("p-nobody");

        Assert.Equal(ErrorCodes.UnknownTarget, teamMate.ErrorCode);
        Assert.Equal(ErrorCodes.UnknownTarget, wreck.ErrorCode);
        Assert.Equal(ErrorCodes.UnknownTarget, oneself.ErrorCode);
        Assert.Equal(ErrorCodes.UnknownTarget, stranger.ErrorCode);
    }

    [Fact]
    public async Task TheLock_IsOnlyForTheEquippedStriker()
    {
        await SeedAsync(Victim);

        var wrongModification = await _combat.TrySetLockAsync(BattleId, Shooter, "striker", 3, Victim, false,
            ShooterCentre, 0.0, NearCentre, 0.0, Ct);
        var wrongTurret = await _combat.TrySetLockAsync(BattleId, Shooter, "smoky", 0, Victim, false,
            ShooterCentre, 0.0, NearCentre, 0.0, Ct);

        Assert.Equal(ErrorCodes.WrongTurret, wrongModification.ErrorCode);
        Assert.Equal(ErrorCodes.WrongTurret, wrongTurret.ErrorCode);

        // A tank with no laser has no lock to set, even when it says so about the turret it really has.
        _loadouts.Set(Bystander, new CombatLoadout("smoky", 0, "titan", 0, 420.0));
        var noLaser = await _combat.TrySetLockAsync(BattleId, Bystander, "smoky", 0, Victim, false,
            ShooterCentre, 0.0, NearCentre, 0.0, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, noLaser.ErrorCode);
    }

    [Fact]
    public async Task TheLock_FreezesWhileLost_KeepsItsProgressWithinTheGrace_AndStartsOverAfterIt()
    {
        await SeedAsync(Victim);
        var needed = M0.AcquisitionMs - CombatService.ClockToleranceMs - CombatService.AcquisitionSlackMs;

        // 2 000 ms held, lost for 900 ms (inside the 1 000 ms grace), taken up again: the progress goes on from 2 000.
        Assert.True((await LockAsync(Victim)).Changed);
        _clock.AdvanceMilliseconds(2_000);
        Assert.True((await LockAsync(null)).Changed);
        _clock.AdvanceMilliseconds(900);
        Assert.True((await LockAsync(Victim)).Changed);
        _clock.AdvanceMilliseconds(needed - 2_000 - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(1, Victim, 0)).ErrorCode); // one ms short of the acquisition
        _clock.AdvanceMilliseconds(1);
        Assert.True((await SalvoRocketAsync(2, Victim, 0)).IsSuccess);

        // The same again, but lost for longer than the grace and its slack: the target is acquired from zero.
        _clock.AdvanceMilliseconds(M0.ReloadMs);
        Assert.True((await LockAsync(Victim)).Changed);
        _clock.AdvanceMilliseconds(2_000);
        Assert.True((await LockAsync(null)).Changed);
        _clock.AdvanceMilliseconds(Common.LockRecoveryGraceMs + CombatService.AcquisitionSlackMs + 1);
        Assert.True((await LockAsync(Victim)).Changed);
        _clock.AdvanceMilliseconds(needed - 2_000);
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(3, Victim, 0)).ErrorCode); // only needed - 2 000 ms of new progress
    }

    [Fact]
    public async Task ANewTarget_StartsFromZero_AndTheOldOnesProgressDoesNotFireAtIt()
    {
        await SeedAsync(Victim);
        await SeedAsync(Bystander);

        await LockAsync(Victim);
        _clock.AdvanceMilliseconds(M0.AcquisitionMs); // Victim is fully acquired…
        Assert.True((await LockAsync(Bystander)).Changed); // …and the laser moves on to Bystander
        var atTheNewOne = await SalvoRocketAsync(1, Bystander, 0);
        var atTheOldOne = await SalvoRocketAsync(2, Victim, 0);

        Assert.Equal(ErrorCodes.TooSoon, atTheNewOne.ErrorCode);
        Assert.Equal(ErrorCodes.TooSoon, atTheOldOne.ErrorCode);
    }

    [Fact]
    public async Task TheLaser_CountsOnlyOnceTheCyclesReloadIsOut()
    {
        await SeedAsync(Victim);
        Assert.True((await TapAsync(1)).IsSuccess); // the cycle starts: the reload clock owns the next M0.ReloadMs

        // An honest client acquires after its reload. A modified one holds the laser on through it and reports the lock at
        // once; the lock counts from the reload's end (less the two slacks every gate has), so the cycle is reload + acquisition.
        Assert.True((await LockAsync(Victim)).Changed);
        var needed = M0.AcquisitionMs - CombatService.ClockToleranceMs - CombatService.AcquisitionSlackMs;
        _clock.AdvanceMilliseconds(M0.ReloadMs - EarlyAllowanceMs + needed - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(2, Victim, 0)).ErrorCode); // acquisition-time old, but mostly reload
        _clock.AdvanceMilliseconds(1);
        Assert.True((await SalvoRocketAsync(3, Victim, 0)).IsSuccess);
    }

    [Fact]
    public async Task ALockReportedWhileTheLaserWasOnFromTheStart_CountsFromNowWhenNothingIsReloading()
    {
        // The first cycle of a life has no reload to wait out: the lock counts from the message (nothing moved by the rule above).
        await SeedAsync(Victim);
        Assert.True((await LockAsync(Victim)).Changed);
        _clock.AdvanceMilliseconds(M0.AcquisitionMs - CombatService.ClockToleranceMs - CombatService.AcquisitionSlackMs);
        Assert.True((await SalvoRocketAsync(1, Victim, 0)).IsSuccess);
    }

    [Fact]
    public async Task ALostLock_IsKeptForTheGraceOnly()
    {
        await SeedAsync(Victim);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await LockAsync(null)).Changed); // the laser let go of a complete lock

        // Inside the grace a salvo started now still finds it (the key was released after the lock completed).
        _clock.AdvanceMilliseconds(Common.LockRecoveryGraceMs);
        Assert.True((await SalvoRocketAsync(1, Victim, 0)).IsSuccess);

        // Past the grace and its slack the progress is gone: thirty seconds later nothing of it is left to fire a salvo with.
        _clock.AdvanceMilliseconds(M0.ReloadMs);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await LockAsync(null)).Changed);
        _clock.AdvanceMilliseconds(Common.LockRecoveryGraceMs + CombatService.AcquisitionSlackMs + 1);
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(2, Victim, 0)).ErrorCode);
        _clock.AdvanceMilliseconds(30_000);
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(3, Victim, 0)).ErrorCode);
    }

    [Fact]
    public async Task ALock_IsOnTheLifeItWasTakenOn_ATargetThatDiedAndCameBackIsAnotherTank()
    {
        await SeedAsync(Victim);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);

        Assert.NotNull(_combat.SelfDestruct(Victim));
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(1, Victim, 0)).ErrorCode); // a wreck is no target

        // The target respawns and is active again; the shooter's laser — by its own word still on — holds the old life.
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        var spawn = Assert.Single(_combat.TickRespawns((_, _) => new SpawnPoint(new Vector3Dto(0.0, 1.0, -50.0), 0.0)).Respawns);
        _clock.AdvanceMilliseconds(CombatService.ActivationDelayMs);
        Assert.Equal(spawn.State.Incarnation, Assert.Single(_combat.TickRespawns().Activations).Payload.Incarnation);
        Assert.Equal(TankLifeState.Active, _combat.LifeStateOf(BattleId, Victim));
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(2, Victim, 0)).ErrorCode);

        // Acquired again, it is a lock like any other.
        Assert.True((await LockAsync(Victim)).Changed);
        _clock.AdvanceMilliseconds(M0.AcquisitionMs);
        Assert.True((await SalvoRocketAsync(3, Victim, 0)).IsSuccess);
    }

    // ── the salvo ────────────────────────────────────────────────────────────────

    [Fact]
    public async Task TheSalvosFirstRocket_NeedsTheAcquisitionTime_LessTheSlack()
    {
        await SeedAsync(Victim);
        await LockAsync(Victim);

        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(1, Victim, 0)).ErrorCode); // a lock of 0 ms
        _clock.AdvanceMilliseconds(M0.AcquisitionMs - CombatService.ClockToleranceMs - CombatService.AcquisitionSlackMs - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(2, Victim, 0)).ErrorCode);
        _clock.AdvanceMilliseconds(1);
        Assert.True((await SalvoRocketAsync(3, Victim, 0)).IsSuccess);
    }

    [Fact]
    public async Task TheSalvosOtherRockets_FollowItsScheduleAndNoFifthRocketExists()
    {
        await SeedAsync(Victim);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await SalvoRocketAsync(1, Victim, 0)).IsSuccess);

        for (var index = 1; index < Common.SalvoRockets; index++)
        {
            _clock.AdvanceMilliseconds(Common.SalvoIntervalMs);
            Assert.True((await SalvoRocketAsync(index + 1, Victim, index)).IsSuccess, $"rocket {index}");
        }

        _clock.AdvanceMilliseconds(Common.SalvoIntervalMs);
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(5, Victim, Common.SalvoRockets - 1)).ErrorCode); // the salvo is over
        Assert.Equal(ErrorCodes.InvalidPayload, (await SalvoRocketAsync(6, Victim, Common.SalvoRockets)).ErrorCode);
    }

    [Fact]
    public async Task TheSalvosRockets_NeverComeFasterThanOnePerInterval_OverAStretch()
    {
        await SeedAsync(Victim);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await SalvoRocketAsync(1, Victim, 0)).IsSuccess);

        // A stalled link delivers rockets 2 and 3 together: one interval early is inside the allowance, two are not.
        Assert.True((await SalvoRocketAsync(2, Victim, 1)).IsSuccess);
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(3, Victim, 2)).ErrorCode);

        // The refusal moved nothing: the next one is due on the schedule.
        _clock.AdvanceMilliseconds(Common.SalvoIntervalMs);
        Assert.True((await SalvoRocketAsync(3, Victim, 2)).IsSuccess);
    }

    [Fact]
    public async Task ARocketOfASalvo_OutOfOrder_ForAnotherTarget_OrAfterTheSalvoWentStale_IsRefused()
    {
        await SeedAsync(Victim);
        await SeedAsync(Bystander);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await SalvoRocketAsync(1, Victim, 0)).IsSuccess);
        _clock.AdvanceMilliseconds(Common.SalvoIntervalMs);

        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(2, Victim, 2)).ErrorCode);      // index 2 before index 1
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(3, Bystander, 1)).ErrorCode);   // another target
        Assert.True((await SalvoRocketAsync(4, Victim, 1)).IsSuccess);

        // A salvo is open for the stall of a link and no longer: seconds after its first rocket the rest is not part of it.
        _clock.AdvanceMilliseconds(CombatService.SalvoOpenMs);
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(5, Victim, 2)).ErrorCode);
    }

    [Fact]
    public async Task AStalledLink_DeliveringTheRestOfASalvoTogether_LosesNoRocket()
    {
        await SeedAsync(Victim);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await SalvoRocketAsync(1, Victim, 0)).IsSuccess);

        // The three rockets that follow were held back for 1.2 s and arrive in one burst: each is on or past its place on the
        // salvo's own schedule, so none is refused for coming with the others (the gate does not re-anchor on arrivals).
        _clock.AdvanceMilliseconds(1_200);
        Assert.True((await SalvoRocketAsync(2, Victim, 1)).IsSuccess);
        Assert.True((await SalvoRocketAsync(3, Victim, 2)).IsSuccess);
        Assert.True((await SalvoRocketAsync(4, Victim, 3)).IsSuccess);
    }

    [Fact]
    public async Task ASalvo_ConsumesTheLock_AndIsPaidFromTheReloadClockOnce()
    {
        await SeedAsync(Victim);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await SalvoRocketAsync(1, Victim, 0)).IsSuccess);
        for (var index = 1; index < Common.SalvoRockets; index++)
        {
            _clock.AdvanceMilliseconds(Common.SalvoIntervalMs);
            Assert.True((await SalvoRocketAsync(index + 1, Victim, index)).IsSuccess);
        }

        // The lock was spent by the salvo: holding the laser on (no new message) is not a second acquisition.
        _clock.AdvanceMilliseconds(M0.ReloadMs);
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(10, Victim, 0)).ErrorCode);
        // A tap is paid from the reload clock alone: the salvo's first rocket paid for the whole cycle. The reload after a
        // lock-on salvo is the longer one (5 s, P-SALVO-RELOAD): 750 ms of salvo + one single-shot reload is not enough, the
        // cycle opens 5 000 ms after the first rocket (less the gate's allowance).
        Assert.Equal(ErrorCodes.TooSoon, (await TapAsync(11)).ErrorCode);
        var sinceTheFirstRocket = (Common.SalvoRockets - 1) * Common.SalvoIntervalMs + M0.ReloadMs;
        _clock.AdvanceMilliseconds(AfterSalvoReloadMs - EarlyAllowanceMs - sinceTheFirstRocket - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await TapAsync(12)).ErrorCode);
        _clock.AdvanceMilliseconds(1);
        Assert.True((await TapAsync(13)).IsSuccess);
    }

    [Fact]
    public async Task TheReloadAfterALockOnSalvo_IsLongerThanAfterASingleShot()
    {
        // The wiki's reload (2 500 ms on M0) is the single shot's; the cycle that began with a guided salvo waits 5 s (the
        // owner's "use 5 seconds"). The figure is the profile's SalvoReloadMs, a policy: the Hunter alteration's "Reloading after
        // salvo -40 %" shows the game had a separate figure, no source gives it (docs/STRIKER_SPEC.md P-SALVO-RELOAD).
        Assert.Equal(AfterSalvoReloadMs, Common.SalvoReloadMs);
        await SeedAsync(Victim);

        // After a single shot the next one is due after the reload.
        Assert.True((await TapAsync(1)).IsSuccess);
        _clock.AdvanceMilliseconds(M0.ReloadMs - EarlyAllowanceMs);
        Assert.True((await TapAsync(2)).IsSuccess);

        // After a lock-on salvo it is not: at the single shot's reload it is still too soon, and it opens at 5 s.
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        _clock.AdvanceMilliseconds(M0.ReloadMs);
        Assert.True((await SalvoRocketAsync(3, Victim, 0)).IsSuccess);
        _clock.AdvanceMilliseconds(M0.ReloadMs - EarlyAllowanceMs);
        Assert.Equal(ErrorCodes.TooSoon, (await TapAsync(4)).ErrorCode);
        _clock.AdvanceMilliseconds(AfterSalvoReloadMs - M0.ReloadMs - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await TapAsync(5)).ErrorCode); // one ms short of the 5 s
        _clock.AdvanceMilliseconds(1);
        Assert.True((await TapAsync(6)).IsSuccess);

        // And the reload after THAT tap is the short one again: the schedule gate had it due at the end of the long wait, so a
        // single reload from there (less the allowance) opens the next, and not a millisecond before.
        _clock.AdvanceMilliseconds(M0.ReloadMs - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await TapAsync(7)).ErrorCode);
        _clock.AdvanceMilliseconds(1);
        Assert.True((await TapAsync(8)).IsSuccess);
    }

    [Fact]
    public async Task TheReloadAfterASalvo_IsFiveSeconds_OnTheBestModificationToo()
    {
        // M3's single-shot reload is 1 965 ms; a lock-on salvo still costs the same 5 s as on M0, and a tap after it the 1 965 ms.
        var m3 = StrikerProfileData.Modifications[3];
        _loadouts.Set(Shooter, new CombatLoadout("striker", 3, "titan", 0, 4_200.0));
        await SeedAsync(Victim);
        Assert.True((await _combat.TrySetLockAsync(BattleId, Shooter, "striker", 3, Victim, targetSameTeam: false,
            ShooterCentre, 0.0, NearCentre, 0.0, Ct)).IsSuccess);
        _clock.AdvanceMilliseconds(m3.AcquisitionMs);
        Assert.True((await _combat.TryShootAsync(BattleId, Shooter, "striker", 3, Origin, Direction, Ct,
            rocketId: 1, targetId: Victim, salvoIndex: 0)).IsSuccess);

        _clock.AdvanceMilliseconds(m3.ReloadMs + 1_000); // a single shot's reload and a second more: still the salvo's wait
        Assert.Equal(ErrorCodes.TooSoon, (await TapAsync(2, modification: 3)).ErrorCode);
        _clock.AdvanceMilliseconds(AfterSalvoReloadMs - EarlyAllowanceMs - m3.ReloadMs - 1_000 - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await TapAsync(3, modification: 3)).ErrorCode);
        _clock.AdvanceMilliseconds(1);
        Assert.True((await TapAsync(4, modification: 3)).IsSuccess);

        // And after that tap the wait is M3's own single-shot reload.
        _clock.AdvanceMilliseconds(m3.ReloadMs - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await TapAsync(5, modification: 3)).ErrorCode);
        _clock.AdvanceMilliseconds(1);
        Assert.True((await TapAsync(6, modification: 3)).IsSuccess);
    }

    [Fact]
    public async Task TheLaser_CountsOnlyOnceTheSalvosLongerReloadIsOut()
    {
        await SeedAsync(Victim);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await SalvoRocketAsync(1, Victim, 0)).IsSuccess); // a salvo: its reload is twice a single shot's

        // A laser held on through the reload counts from the reload's end (less the two slacks), and this one is the long one:
        // the cycle is 5 s + acquisition.
        Assert.True((await LockAsync(Victim)).Changed);
        var needed = M0.AcquisitionMs - CombatService.ClockToleranceMs - CombatService.AcquisitionSlackMs;
        _clock.AdvanceMilliseconds(AfterSalvoReloadMs - EarlyAllowanceMs + needed - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(2, Victim, 0)).ErrorCode);
        _clock.AdvanceMilliseconds(1);
        Assert.True((await SalvoRocketAsync(3, Victim, 0)).IsSuccess);
    }

    [Fact]
    public async Task ASalvoStartedBeforeTheReloadClockAllows_IsTooSoon()
    {
        await SeedAsync(Victim);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await TapAsync(1)).IsSuccess); // a tap just now owns the reload clock — and spends the acquisition

        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(2, Victim, 0)).ErrorCode);
        _clock.AdvanceMilliseconds(M0.ReloadMs);
        // An honest client held no laser through its tap, so a lock the server still holds is stale: it did not survive the tap.
        Assert.Equal(ErrorCodes.TooSoon, (await SalvoRocketAsync(3, Victim, 0)).ErrorCode);

        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await SalvoRocketAsync(4, Victim, 0)).IsSuccess);
    }

    // ── the explosion ────────────────────────────────────────────────────────────

    [Fact]
    public async Task AnExplosion_SpendsExactlyItsRocket_Once()
    {
        await SeedAsync(Victim);
        Assert.True((await TapAsync(7)).IsSuccess);

        var first = await HitAsync(7, Victim);
        var duplicate = await HitAsync(7, Victim);
        var unknown = await HitAsync(8, Victim);
        var unnamed = await HitAsync(null, Victim);

        Assert.True(first.IsSuccess, first.ErrorCode);
        Assert.Equal(M0.DamageMax, Assert.Single(first.Damaged).Damage, 6); // the roll, no weakening of a rocket
        Assert.Equal(M0.ImpactForce * 1_650.0, first.Damaged[0].Impulse, 6);
        Assert.Equal(ErrorCodes.TooSoon, duplicate.ErrorCode);
        Assert.Equal(ErrorCodes.TooSoon, unknown.ErrorCode);
        Assert.Equal(ErrorCodes.TooSoon, unnamed.ErrorCode);
    }

    [Fact]
    public async Task SeveralRocketsInTheAir_LandInAnyOrder_EachOnce()
    {
        await SeedAsync(Victim);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await SalvoRocketAsync(1, Victim, 0)).IsSuccess);
        for (var index = 1; index < Common.SalvoRockets; index++)
        {
            _clock.AdvanceMilliseconds(Common.SalvoIntervalMs);
            Assert.True((await SalvoRocketAsync(index + 1, Victim, index)).IsSuccess);
        }

        var dealt = 0.0;
        foreach (var id in new[] { 3, 1, 4, 2 })
        {
            var hit = await HitAsync(id, Victim);
            Assert.True(hit.IsSuccess, $"rocket {id}: {hit.ErrorCode}");
            dealt += Assert.Single(hit.Damaged).Damage;
        }

        Assert.Equal(4 * M0.DamageMax, dealt, 6);
        Assert.Equal(ErrorCodes.TooSoon, (await HitAsync(2, Victim)).ErrorCode);
        Assert.Equal(4_200.0 - (4 * M0.DamageMax), _combat.TryGetCombatant(Victim)!.Health, 6);
    }

    [Fact]
    public async Task AMissOnTheMap_SpendsTheRocketToo()
    {
        Assert.True((await TapAsync(1)).IsSuccess);

        var miss = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "striker", 0, [], null, RequireShot: true, EndedOnMap: true,
                StaticPoint: new Vector3Dto(0.0, 1.0, -40.0), RocketId: 1), Ct);
        var again = await HitAsync(1, Victim);

        Assert.True(miss.IsSuccess, miss.ErrorCode);
        Assert.Empty(miss.Damaged);
        Assert.Equal(ErrorCodes.TooSoon, again.ErrorCode);
    }

    [Fact]
    public async Task ARocketNobodyReports_IsForgottenAfterTheHitWindow()
    {
        await SeedAsync(Victim);
        Assert.True((await TapAsync(1)).IsSuccess);

        _clock.AdvanceMilliseconds(CombatService.ShotHitWindowMs + 1);

        Assert.Equal(ErrorCodes.TooSoon, (await HitAsync(1, Victim)).ErrorCode);
    }

    [Fact]
    public async Task TheBurst_HurtsTheShootersOwnTankToo_AndTheSplashIsTheRulesOfTheGuide()
    {
        await SeedAsync(Victim);
        await SeedAsync(Bystander);
        Assert.True((await TapAsync(1)).IsSuccess);
        var explosion = new Vector3Dto(0.0, 1.0, -12.0);
        var splash = StrikerProfileData.Modifications[0];

        // The direct target, a bystander 5.5 m from the burst, the shooter's own tank 0.5 m from it (inside the full-damage
        // metre). The wiki's three points (2018-10-15): 100 % inside 1 m, 90 % at 5 m, 25 % at 8 m, straight lines between.
        var result = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "striker", 0,
                [
                    new CombatHitTarget(Victim, explosion, 3.0, 0, false),
                    new CombatHitTarget(Bystander, explosion, 5.5, 0, false),
                    new CombatHitTarget(Shooter, explosion, 0.5, 0, false),
                ],
                null, RequireShot: true, RocketId: 1), Ct);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(3, result.Damaged.Length);
        var byId = result.Damaged.ToDictionary(d => d.PlayerId);
        Assert.Equal(splash.DamageMax, byId[Victim].Damage, 6);
        // S(5.5 m) = 0.01 · (25 + (8 − 5.5) · (90 − 25) / (8 − 5)) = 0.79167 past the 5 m point; 1.0 inside the first metre.
        var expected = 0.01 * (25.0 + (8.0 - 5.5) * (90.0 - 25.0) / (8.0 - 5.0));
        Assert.Equal(splash.DamageMax * expected, byId[Bystander].Damage, 6);
        Assert.Equal(splash.SplashImpactForce * expected * 1_650.0, byId[Bystander].Impulse, 6);
        Assert.Equal(splash.DamageMax, byId[Shooter].Damage, 6);
        Assert.Equal(4_200.0 - splash.DamageMax, _combat.TryGetCombatant(Shooter)!.Health, 6);
    }

    [Fact]
    public async Task ABurst_FartherFromTheBarrelThanARocketCanFly_IsDropped()
    {
        await SeedAsync(Victim);
        await SeedAsync(Bystander);
        // The longest path any row can fly: the launch speed rising to the top speed over the 3 s of acceleration, then 4 s of
        // life (the policy) at the top speed. M4 (the page's M3+, owner 2026-10-25): 25 -> 700 m/s.
        var flown = StrikerProfileData.Modifications.Max(m => (0.5 * (m.RocketInitialSpeedMps + m.RocketMaxSpeedMps) * Common.AccelerationPhaseSeconds)
            + (m.RocketMaxSpeedMps * (Common.MaxFlightSeconds - Common.AccelerationPhaseSeconds)));
        Assert.Equal((0.5 * (25.0 + 700.0) * 3.0) + (700.0 * 1.0), flown, 6);

        // A rocket cannot be 230 m out: whoever it names — directly, with its point there, or by a point reported next to the
        // barrel for a tank that is really out there (the poses bound that from below) — takes nothing.
        Assert.True((await TapAsync(1)).IsSuccess);
        var beyond = new Vector3Dto(0.0, 1.0, -(flown + 25.0));
        var farRocket = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "striker", 0, [new CombatHitTarget(Victim, beyond, 3.0, 0, false)],
                null, RequireShot: true, RocketId: 1), Ct);
        Assert.True(farRocket.IsSuccess, farRocket.ErrorCode);
        Assert.Empty(farRocket.Damaged);

        // The same rocket as an honest one: inside what it can fly, the whole report stands.
        _clock.AdvanceMilliseconds(M0.ReloadMs);
        Assert.True((await TapAsync(2)).IsSuccess);
        var inside = new Vector3Dto(0.0, 1.0, -(flown - 25.0));
        var honest = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "striker", 0, [new CombatHitTarget(Victim, inside, 3.0, 0, false)],
                null, RequireShot: true, RocketId: 2), Ct);
        Assert.Equal(Victim, Assert.Single(honest.Damaged).PlayerId);
    }

    [Fact]
    public async Task TheSplashAt_FiveMetres_IsNinetyPercent_TheEdgeTwentyFive_AndBeyondItNobodyIsHurt()
    {
        await SeedAsync(Victim);
        await SeedAsync(Bystander);
        await SeedAsync(Edge);
        await SeedAsync(Outside);
        Assert.True((await TapAsync(1)).IsSuccess);
        var explosion = new Vector3Dto(0.0, 1.0, -20.0);

        var result = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "striker", 0,
                [
                    new CombatHitTarget(Victim, explosion, 1.0, 0, false),
                    new CombatHitTarget(Bystander, explosion, 5.0, 0, false),
                    new CombatHitTarget(Edge, explosion, 8.0, 0, false),
                    new CombatHitTarget(Outside, explosion, 8.1, 0, false),
                ],
                null, RequireShot: true, RocketId: 1), Ct);

        Assert.True(result.IsSuccess, result.ErrorCode);
        var byId = result.Damaged.ToDictionary(d => d.PlayerId);
        Assert.Equal(3, byId.Count); // the bystander outside the 8 m sphere is dropped
        Assert.Equal(M0.DamageMax, byId[Victim].Damage, 6);
        Assert.Equal(M0.DamageMax * 0.90, byId[Bystander].Damage, 6);
        Assert.Equal(M0.DamageMax * 0.25, byId[Edge].Damage, 6);
        Assert.False(byId.ContainsKey(Outside));
    }

    [Fact]
    public async Task TheSplashOfAStrikerM3_IsItsOwnRows_NotM0s()
    {
        _loadouts.Set(Shooter, new CombatLoadout("striker", 3, "titan", 0, 4_200.0));
        await SeedAsync(Victim);
        var m3 = StrikerProfileData.Modifications[3];

        Assert.True((await _combat.TryShootAsync(BattleId, Shooter, "striker", 3, Origin, Direction, Ct, rocketId: 1)).IsSuccess);
        var result = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "striker", 3, [new CombatHitTarget(Victim, NearCentre, 2.0, 0, false)],
                null, RequireShot: true, RocketId: 1), Ct);

        var damage = Assert.Single(result.Damaged);
        Assert.Equal(m3.DamageMax, damage.Damage, 6);
        Assert.Equal(m3.ImpactForce * 1_650.0, damage.Impulse, 6);
    }

    // ── a life ends ──────────────────────────────────────────────────────────────

    [Fact]
    public async Task WhenTheShooterDies_ItsLockSalvoAndRocketsDie_WithIt()
    {
        await SeedAsync(Victim);
        await LockHeldForAsync(Victim, M0.AcquisitionMs);
        Assert.True((await SalvoRocketAsync(1, Victim, 0)).IsSuccess);
        Assert.NotNull(_combat.SelfDestruct(Shooter));

        var hit = await HitAsync(1, Victim);
        var shot = await TapAsync(2);
        var lockResult = await LockAsync(Victim);

        Assert.False(hit.IsSuccess);
        Assert.Equal(ErrorCodes.NotAlive, shot.ErrorCode);
        Assert.Equal(ErrorCodes.NotAlive, lockResult.ErrorCode);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private Task<CombatShotResult> TapAsync(int rocketId, int modification = 0)
        => _combat.TryShootAsync(BattleId, Shooter, "striker", modification, Origin, Direction, Ct, rocketId: rocketId);

    private Task<CombatShotResult> SalvoRocketAsync(int rocketId, string targetId, int salvoIndex)
        => _combat.TryShootAsync(BattleId, Shooter, "striker", 0, Origin, Direction, Ct,
            rocketId: rocketId, targetId: targetId, salvoIndex: salvoIndex);

    /// <summary><c>battle.lock</c> from the shooter at <paramref name="targetCentre"/> (50 m away unless said otherwise).</summary>
    private Task<CombatLockResult> LockAsync(string? targetId, Vector3Dto? targetCentre = null)
        => _combat.TrySetLockAsync(BattleId, Shooter, "striker", 0, targetId, targetSameTeam: false,
            ShooterCentre, 0.0, targetCentre ?? NearCentre, 0.0, Ct);

    /// <summary>Takes the lock on <paramref name="targetId"/> and lets the laser hold it for <paramref name="milliseconds"/>.</summary>
    private async Task LockHeldForAsync(string targetId, int milliseconds)
    {
        Assert.True((await LockAsync(targetId)).IsSuccess);
        _clock.AdvanceMilliseconds(milliseconds);
    }

    private Task<CombatHitResult> HitAsync(int? rocketId, string victimId)
        => _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "striker", 0, [new CombatHitTarget(victimId, NearCentre, 3.0, 0, false)],
                null, RequireShot: true, RocketId: rocketId), Ct);

    private async Task SeedAsync(string playerId)
    {
        if (playerId != Shooter)
        {
            _loadouts.Set(playerId, new CombatLoadout("smoky", 0, "titan", 0, 4_200.0));
        }

        await _combat.EnsureCombatantAsync(BattleId, playerId, Ct);
    }

    /// <summary>A victim the shooter's striker empties: a wasp with 100 hit points, killed by one rocket.</summary>
    private async Task KillAsync(string playerId)
    {
        _loadouts.Set(playerId, new CombatLoadout("smoky", 0, "wasp", 0, 100.0));
        await _combat.EnsureCombatantAsync(BattleId, playerId, Ct);
        Assert.True((await TapAsync(900)).IsSuccess);
        var result = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "striker", 0, [new CombatHitTarget(playerId, NearCentre, 3.0, 0, false)],
                null, RequireShot: true, RocketId: 900), Ct);
        Assert.Single(result.Killed);
        _clock.AdvanceMilliseconds(M0.ReloadMs);
    }

    /// <summary>In-memory <see cref="ICombatLoadoutSource"/>.</summary>
    private sealed class Loadouts : ICombatLoadoutSource
    {
        private readonly Dictionary<string, CombatLoadout> _byPlayer = new(StringComparer.Ordinal);

        public void Set(string playerId, CombatLoadout loadout) => _byPlayer[playerId] = loadout;

        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(_byPlayer.TryGetValue(playerId, out var loadout)
                ? loadout
                : new CombatLoadout("smoky", 0, "titan", 0, 420.0));
    }
}
