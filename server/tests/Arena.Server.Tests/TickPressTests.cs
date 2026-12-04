using System.Text.Json;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Audit of 2026-10-13 (finding T1): the four held-fire weapons' <c>battle.hit</c> ticks were bound to nothing but their tick
/// clock — a tick needed no <c>battle.shot</c> before it, a vulcan or isida tick could name any number of victims, and the
/// hammer and vulcan falloff read the client's distance unchecked. Covered here: the press rule
/// (<see cref="TickPressMode"/>), the one victim of a vulcan / isida tick, and the pose bound on the hammer and vulcan
/// distance. Every rule has its control: an honest press, tick and release still land.
/// </summary>
public sealed class TickPressTests
{
    private const string BattleId = "b-tick";
    private const string Shooter = "p-shooter";
    private const string Victim = "p-victim";
    private const string Other = "p-other";
    private const double Armour = 50_000.0;

    private static readonly Vector3Dto Origin = new(0.0, 1.0, 0.0);
    private static readonly Vector3Dto Direction = new(0.0, 0.0, -1.0);
    private static readonly Vector3Dto Point = new(0.0, 1.0, -5.0);
    private static readonly Vector3Dto ShooterCentre = new(0.0, 1.0, 0.0);

    private readonly FakeTimeProvider _clock = new();
    private readonly Loadouts _loadouts = new();

    // ── the press rule, enforced ─────────────────────────────────────────────

    [Fact]
    public async Task AVulcanTick_WithNoPress_IsRefusedTooSoonAndDealsNothing()
    {
        var combat = Combat("vulcan", TickPressMode.Enforce);

        var result = await TickAsync(combat, "vulcan", Target(Victim));

        Assert.Equal(ErrorCodes.TooSoon, result.ErrorCode);
        Assert.Equal(Armour, await HealthOfAsync(combat, Victim));
    }

    [Theory]
    [InlineData("vulcan")]
    [InlineData("firebird")]
    [InlineData("freeze")]
    [InlineData("isida")]
    public async Task ATick_AfterItsPress_Lands(string turretId)
    {
        var combat = Combat(turretId, TickPressMode.Enforce);
        Assert.True((await PressAsync(combat, turretId)).IsSuccess);
        _clock.AdvanceMilliseconds(PeriodOf(turretId));

        var result = await TickAsync(combat, turretId, Target(Victim));

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Single(result.Damaged);
    }

    [Fact]
    public async Task TheTickRightBehindTheRelease_StillLands_AndTheOneAfterItIsRefused()
    {
        // battle.gd flushes a tick's hit at the end of the frame, and the release of the same frame is sent at once: the last
        // honest tick reaches the server behind its own battle.shot.stop.
        var combat = Combat("vulcan", TickPressMode.Enforce);
        await PressAsync(combat, "vulcan");
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);
        Assert.True((await TickAsync(combat, "vulcan", Target(Victim))).IsSuccess);
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);

        Assert.True(combat.Stop(Shooter, "vulcan"));
        var trailing = await TickAsync(combat, "vulcan", Target(Victim));
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);
        var late = await TickAsync(combat, "vulcan", Target(Victim));

        Assert.True(trailing.IsSuccess, trailing.ErrorCode);
        Assert.Single(trailing.Damaged);
        Assert.Equal(ErrorCodes.TooSoon, late.ErrorCode);
    }

    [Fact]
    public async Task ATrailingTick_LongAfterTheRelease_IsRefused()
    {
        var combat = Combat("vulcan", TickPressMode.Enforce);
        await PressAsync(combat, "vulcan");
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);
        combat.Stop(Shooter, "vulcan");
        _clock.AdvanceMilliseconds(CombatService.ShotHitWindowMs + 1);

        var result = await TickAsync(combat, "vulcan", Target(Victim));

        Assert.Equal(ErrorCodes.TooSoon, result.ErrorCode);
    }

    [Theory]
    [InlineData("firebird", CombatService.FirebirdMaxBurstMs)]
    [InlineData("freeze", CombatService.FreezeMaxBurstMs)]
    public async Task AStreamTick_PastItsLongestBurst_IsRefused_UntilTheNextPress(string turretId, int burstMs)
    {
        var combat = Combat(turretId, TickPressMode.Enforce);
        await PressAsync(combat, turretId);
        _clock.AdvanceMilliseconds(burstMs);
        var atTheEnd = await TickAsync(combat, turretId, Target(Victim));
        _clock.AdvanceMilliseconds(CombatService.HoldTimeoutSlackMs + 1);

        var past = await TickAsync(combat, turretId, Target(Victim));
        Assert.True((await PressAsync(combat, turretId)).IsSuccess);
        _clock.AdvanceMilliseconds(CombatService.StreamTickPeriodMs);
        var again = await TickAsync(combat, turretId, Target(Victim));

        Assert.True(atTheEnd.IsSuccess, atTheEnd.ErrorCode);
        Assert.Equal(ErrorCodes.TooSoon, past.ErrorCode);
        Assert.True(again.IsSuccess, again.ErrorCode);
    }

    [Fact]
    public void TheBurstBounds_CoverEveryRscStreamPool()
    {
        // The longest burst is the RSC pool over its drain (energyCapacity / energyDischargeSpeed; the pool only drains while
        // firing, O/vynoq/Luzim.as:289-293), read from the rows the catalog is generated from (server/tools/rsc/rsc_items.json).
        // Freeze: 1 000 / 111 on M0 and M3, 100 000 / 11 100 on M1 and M2 = 9.009 s (SD:481,483,448,450,402,404,356,358): the
        // bound covers it and is less than a millisecond above it, so a full honest burst is never released early. Firebird:
        // 100 000 / 20 000 on M0-M2 and 10 000 / 2 000 on M3 = 5 s exactly (SD:213-214,233-234,17-18,76-77).
        using var rsc = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Rsc", "rsc_items.json")));
        double PoolMs(string turretId, int modification)
        {
            var pool = rsc.RootElement.GetProperty("turrets").GetProperty(turretId).GetProperty("modifications")[modification]
                .GetProperty("shotsData").GetProperty("specialEntity");
            return 1000.0 * pool.GetProperty("energyCapacity").GetDouble() / pool.GetProperty("energyDischargeSpeed").GetDouble();
        }

        for (var modification = 0; modification < 4; modification++)
        {
            var freezeMs = PoolMs("freeze", modification);
            Assert.True(freezeMs <= CombatService.FreezeMaxBurstMs, $"freeze m{modification}: {freezeMs} ms > {CombatService.FreezeMaxBurstMs}");
            Assert.True(CombatService.FreezeMaxBurstMs - freezeMs < 1.0, $"freeze m{modification}: {freezeMs} ms");
            Assert.Equal((double)CombatService.FirebirdMaxBurstMs, PoolMs("firebird", modification));
        }
    }

    [Fact]
    public async Task APressThePressGateRefuses_StillOpensThePress()
    {
        // A quick release and re-press inside one tick period: the second battle.shot is not relayed (too_soon), but the
        // client is firing again and its ticks are honest.
        var combat = Combat("vulcan", TickPressMode.Enforce);
        await PressAsync(combat, "vulcan");
        _clock.AdvanceMilliseconds(10);
        combat.Stop(Shooter, "vulcan");
        _clock.AdvanceMilliseconds(10);

        var refusedPress = await PressAsync(combat, "vulcan");
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);
        var tick = await TickAsync(combat, "vulcan", Target(Victim));
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);
        // Two in a row: the release's one trailing tick could pay for the first, only an open press pays for both.
        var next = await TickAsync(combat, "vulcan", Target(Victim));

        Assert.Equal(ErrorCodes.TooSoon, refusedPress.ErrorCode);
        Assert.True(tick.IsSuccess, tick.ErrorCode);
        Assert.True(next.IsSuccess, next.ErrorCode);
    }

    [Fact]
    public async Task ANewLife_ClosesThePress()
    {
        var combat = Combat("vulcan", TickPressMode.Enforce);
        await PressAsync(combat, "vulcan");
        Assert.NotNull(combat.SelfDestruct(Shooter));
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        Assert.Single(combat.TickRespawns((_, _) => new SpawnPoint(new Vector3Dto(0.0, 1.0, 0.0), 0.0)).Respawns);
        combat.SetLifeStateForTests(BattleId, Shooter, TankLifeState.Active);

        var result = await TickAsync(combat, "vulcan", Target(Victim));

        Assert.Equal(ErrorCodes.TooSoon, result.ErrorCode);
    }

    [Fact]
    public async Task AnInProcessTick_IsNotBoundToAPress()
    {
        var combat = Combat("vulcan", TickPressMode.Enforce);

        var result = await combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "vulcan", 0, [Target(Victim)], CombatService.VulcanTickPeriodMs),
            CancellationToken.None);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Single(result.Damaged);
    }

    // ── the press rule, not enforced ─────────────────────────────────────────

    [Theory]
    [InlineData(TickPressMode.Off)]
    [InlineData(TickPressMode.Log)]
    public async Task ATickWithNoPress_Lands_WhileTheRuleIsNotEnforced(TickPressMode mode)
    {
        var combat = Combat("vulcan", mode);

        var result = await TickAsync(combat, "vulcan", Target(Victim));

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Single(result.Damaged);
    }

    [Fact]
    public async Task TheDefault_IsToLog_NotToRefuse()
    {
        _loadouts.Set(Shooter, new CombatLoadout("vulcan", 0, "titan", 0, Armour));
        var combat = new CombatService(new GarageCatalog(), _loadouts, timeProvider: _clock, damageRoll: (_, max) => max);

        var result = await TickAsync(combat, "vulcan", Target(Victim));

        Assert.True(result.IsSuccess, result.ErrorCode);
    }

    [Theory]
    [InlineData(null, TickPressMode.Log)]
    [InlineData("Enforce", TickPressMode.Enforce)]
    [InlineData("Off", TickPressMode.Off)]
    public async Task RealStartup_HandsTheConfiguredRuleToTheCombatService(string? configured, TickPressMode expected)
    {
        var settings = configured is null ? null : new Dictionary<string, string> { ["Battles:TickPress"] = configured };
        await using var host = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true, Settings = settings };
        using var _ = host.CreateClient();

        Assert.Equal(expected, host.Services.GetRequiredService<CombatService>().TickPress);
    }

    // ── one victim a tick (every mode) ───────────────────────────────────────

    [Theory]
    [InlineData("vulcan")]
    [InlineData("isida")]
    public async Task ATickOfASingleTargetWeapon_NamingTwoVictims_HitsOnlyTheFirst(string turretId)
    {
        var combat = Combat(turretId, TickPressMode.Off);
        await PressAsync(combat, turretId);
        _clock.AdvanceMilliseconds(PeriodOf(turretId));

        var result = await TickAsync(combat, turretId, Target(Victim), Target(Other));

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(Victim, Assert.Single(result.Damaged).PlayerId);
        Assert.Equal(Armour, await HealthOfAsync(combat, Other));
    }

    [Theory]
    [InlineData("firebird")]
    [InlineData("freeze")]
    public async Task AConeTick_NamingTwoVictims_HitsBoth(string turretId)
    {
        var combat = Combat(turretId, TickPressMode.Off);
        await PressAsync(combat, turretId);
        _clock.AdvanceMilliseconds(CombatService.StreamTickPeriodMs);

        var result = await TickAsync(combat, turretId, Target(Victim), Target(Other));

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(2, result.Damaged.Length);
    }

    // ── the hammer and vulcan distance against the poses (every mode) ────────

    [Fact]
    public async Task AVulcanTick_ReportingZeroDistance_IsWeakenedLikeAnHonestFarOne()
    {
        var combat = Combat("vulcan", TickPressMode.Off);
        await PressAsync(combat, "vulcan");
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);
        var near = Assert.Single((await TickAsync(combat, "vulcan", Posed(Victim, metresAway: 5.0, reported: 5.0))).Damaged);
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);
        var honestFar = Assert.Single((await TickAsync(combat, "vulcan", Posed(Victim, metresAway: 300.0, reported: 300.0))).Damaged);
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);

        var claimed = Assert.Single((await TickAsync(combat, "vulcan", Posed(Victim, metresAway: 300.0, reported: 0.0))).Damaged);

        Assert.True(honestFar.Damage < near.Damage, "the test needs a distance the falloff has reached");
        Assert.Equal(honestFar.Damage, claimed.Damage, 6);
    }

    [Fact]
    public async Task AHammerHit_ReportingZeroDistance_IsWeakenedLikeAnHonestFarOne()
    {
        var combat = Combat("hammer", TickPressMode.Off);
        var reloadMs = (int)Math.Ceiling(new GarageCatalog().ByCategory("turret").Single(t => t.Id == "hammer")
            .Modifications[0].Stats["reloadSeconds"] * 1000.0);
        await PressAsync(combat, "hammer");
        var near = Assert.Single((await GunHitAsync(combat, "hammer", Posed(Victim, metresAway: 5.0, reported: 5.0))).Damaged);
        _clock.AdvanceMilliseconds(reloadMs);
        await PressAsync(combat, "hammer");
        var honestFar = Assert.Single((await GunHitAsync(combat, "hammer", Posed(Victim, metresAway: 300.0, reported: 300.0))).Damaged);
        _clock.AdvanceMilliseconds(reloadMs);
        await PressAsync(combat, "hammer");

        var claimed = Assert.Single((await GunHitAsync(combat, "hammer", Posed(Victim, metresAway: 300.0, reported: 0.0))).Damaged);

        Assert.True(honestFar.Damage < near.Damage, "the test needs a distance the falloff has reached");
        Assert.Equal(honestFar.Damage, claimed.Damage, 6);
    }

    [Fact]
    public async Task AVulcanTick_WithNoPoseOnEitherSide_KeepsItsReportedDistance()
    {
        // No pose, no bound (CombatHitTarget.Centre): an in-process caller, a tank that has not reported one yet.
        var combat = Combat("vulcan", TickPressMode.Off);
        await PressAsync(combat, "vulcan");
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);
        var near = Assert.Single((await TickAsync(combat, "vulcan", Target(Victim))).Damaged);
        _clock.AdvanceMilliseconds(CombatService.VulcanTickPeriodMs);

        var again = Assert.Single((await TickAsync(combat, "vulcan", Target(Victim))).Damaged);

        Assert.Equal(near.Damage, again.Damage, 6);
    }

    // ── harness ──────────────────────────────────────────────────────────────

    private CombatService Combat(string turretId, TickPressMode mode)
    {
        _loadouts.Set(Shooter, new CombatLoadout(turretId, 0, "titan", 0, Armour));
        return new CombatService(new GarageCatalog(), _loadouts, logger: null, timeProvider: _clock, damageRoll: (_, max) => max,
            tickPress: mode);
    }

    private static int PeriodOf(string turretId) => CombatService.ExpectedTickPeriodMs(turretId) ?? 0;

    private static Task<CombatShotResult> PressAsync(CombatService combat, string turretId)
        => combat.TryShootAsync(BattleId, Shooter, turretId, 0, Origin, Direction, CancellationToken.None);

    /// <summary>A held-fire weapon's <c>battle.hit</c> off the wire, with its own tick period.</summary>
    private static Task<CombatHitResult> TickAsync(CombatService combat, string turretId, params CombatHitTarget[] targets)
        => combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, turretId, 0, targets, PeriodOf(turretId), RequireShot: true,
                ShooterCentre: ShooterCentre),
            CancellationToken.None);

    /// <summary>A gun's <c>battle.hit</c> off the wire.</summary>
    private static Task<CombatHitResult> GunHitAsync(CombatService combat, string turretId, params CombatHitTarget[] targets)
        => combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, turretId, 0, targets, null, RequireShot: true, ShooterCentre: ShooterCentre),
            CancellationToken.None);

    private static async Task<double> HealthOfAsync(CombatService combat, string playerId)
        => (await combat.EnsureCombatantAsync(BattleId, playerId, CancellationToken.None)).Health;

    /// <summary>A victim 5 m off with no server pose behind it.</summary>
    private static CombatHitTarget Target(string playerId) => new(playerId, Point, 5.0, 0, SameTeam: false);

    /// <summary>A victim whose server pose stands <paramref name="metresAway"/> from the shooter's, reported at <paramref name="reported"/>.</summary>
    private static CombatHitTarget Posed(string playerId, double metresAway, double reported)
        => new(playerId, new Vector3Dto(0.0, 1.0, -metresAway), reported, 0, SameTeam: false,
            Centre: new Vector3Dto(0.0, 1.0, -metresAway));

    /// <summary>Every player on a titan with <see cref="Armour"/> HP; the shooter's turret is the test's.</summary>
    private sealed class Loadouts : ICombatLoadoutSource
    {
        private readonly Dictionary<string, CombatLoadout> _byPlayer = new(StringComparer.Ordinal);

        public void Set(string playerId, CombatLoadout loadout) => _byPlayer[playerId] = loadout;

        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(_byPlayer.TryGetValue(playerId, out var loadout) ? loadout : new CombatLoadout("smoky", 0, "titan", 0, Armour));
    }
}
