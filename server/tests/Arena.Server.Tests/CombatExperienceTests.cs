using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Options;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The 2015 experience half of <see cref="CombatService"/> (docs/EXPERIENCE_2015.md §3-§4, CombatExperience.cs): the damage
/// log that shares a kill (window, health actually removed, enemies only), the Isida heal sessions, the self-destruct
/// penalties, and every positive point reaching the <see cref="ExperienceLedger"/> — bots and switched-off sources apart.
/// </summary>
public sealed class CombatExperienceTests : IDisposable
{
    private const string BattleId = "b-xp";
    private const string Shooter = "p-shooter";
    private const string Second = "p-second";
    private const string Victim = "p-victim";
    private const string Mate = "p-mate";
    private const string Healer = "p-healer";

    private static readonly Vector3Dto Origin = new(0.0, 1.0, 0.0);
    private static readonly Vector3Dto Direction = new(0.0, 0.0, -1.0);
    private static readonly Vector3Dto Point = new(3.0, 1.0, 0.0);

    private readonly FakeTimeProvider _clock = new();
    private readonly Loadouts _loadouts = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private readonly ExperienceLedger _ledger;
    private CombatService _combat;

    public CombatExperienceTests()
    {
        _ledger = new ExperienceLedger(_clock);
        // Rolls pinned to the maximum: smoky m0 deals 220.
        _combat = Build((_, max) => max);
    }

    private CombatService Build(Func<double, double, double> roll)
        => new(new GarageCatalog(), _loadouts, logger: null, timeProvider: _clock, damageRoll: roll, ledger: _ledger,
            experience: new ExperienceOptions());

    /// <summary>
    /// The heal tests: the mate is a 100 000 HP tank and a smoky hit takes 20 000, so an Isida's ticks never fill it up.
    /// </summary>
    private void UseHealHeadroom()
    {
        _combat = Build((_, _) => 20_000.0);
        _loadouts.Set(Mate, new CombatLoadout("smoky", 0, "titan", 0, 100_000.0));
    }

    private CancellationToken Ct => _timeout.Token;

    public void Dispose() => _timeout.Dispose();

    // ── the damage that shares a kill ─────────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task AKillCarriesEveryEnemysDamageOfTheLastTenSeconds_AsHealthActuallyRemoved()
    {
        // A 420 HP titan: a full smoky hit from the second shooter, then one from the shooter, of which only the rest was left.
        var dealt = Assert.Single((await HitAsync(Second, Victim)).Damaged).Damage;
        _clock.AdvanceSeconds(3);
        var result = await HitAsync(Shooter, Victim);

        var kill = Assert.Single(result.Killed);
        Assert.True(kill.Credited);
        Assert.Equal(Shooter, kill.KillerId);
        Assert.Equal(2, kill.Contributors.Length);
        Assert.Equal(dealt, kill.Contributors.Single(c => c.PlayerId == Second).Damage, 6);
        Assert.Equal(420.0 - dealt, kill.Contributors.Single(c => c.PlayerId == Shooter).Damage, 6);
        // The kill count is the final blow's; the points are the hub's split, so nothing is scored here.
        Assert.Equal(1, _combat.GetCounters(Shooter, BattleId).Kills);
        Assert.Equal(0, _combat.GetCounters(Second, BattleId).Kills);
        Assert.Equal(0, _combat.GetCounters(Shooter, BattleId).Score);
    }

    [Fact]
    public async Task DamageOlderThanTheWindowDoesNotShareTheKill()
    {
        await HitAsync(Second, Victim);
        _clock.AdvanceMilliseconds(8_500); // + the 2 s reload in HitAsync: the second shooter's hit is 10.5 s old
        var kill = Assert.Single((await HitAsync(Shooter, Victim)).Killed);

        Assert.Equal(Shooter, Assert.Single(kill.Contributors).PlayerId);
    }

    [Fact]
    public async Task ATeammateKilledUnderFriendlyFire_IsNotCredited_AndHasNoContributors()
    {
        _loadouts.Set(Mate, new CombatLoadout("smoky", 0, "wasp", 0, 200.0));
        await _combat.TryShootAsync(BattleId, Shooter, "smoky", 0, Origin, Direction, Ct);
        var result = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "smoky", 0, [new(Mate, Point, 5.0, 0, true)], null, FriendlyFire: true), Ct);

        var kill = Assert.Single(result.Killed);
        Assert.False(kill.Credited);
        Assert.True(kill.Contributors.IsDefaultOrEmpty);
    }

    [Fact]
    public async Task ASelfDestructionPaysNobody_EvenWithRecentAttackers()
    {
        // en.tankiwiki 2015: a self-destruction gives the enemy nothing.
        await HitAsync(Second, Victim);
        var kill = _combat.SelfDestruct(Victim);
        Assert.NotNull(kill);
        Assert.Null(kill!.KillerId);
        Assert.False(kill.Credited);
        Assert.True(kill.Contributors.IsDefaultOrEmpty);
        Assert.Empty(_ledger.Snapshot());
    }

    // ── points into the ledger ────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task KillSharesAreBattleScoreAndExperience_ButABotEarnsNoExperience()
    {
        await HitAsync(Shooter, Victim); // gives both players combat state in the battle
        await _combat.EnsureCombatantAsync(BattleId, "bot:1", Ct);

        var paid = _combat.AddKillScore(BattleId,
            [new PointShare(Shooter, 9), new PointShare("bot:1", 6), new PointShare("p-gone", 4)], ExperienceReason.SharedKill);

        Assert.Equal(15, paid); // the share of a player who left is dropped
        Assert.Equal(9, _combat.GetCounters(Shooter, BattleId).Score);
        Assert.Equal(6, _combat.GetCounters("bot:1", BattleId).Score);
        var pending = Assert.Single(_ledger.Snapshot());
        Assert.Equal(Shooter, pending.PlayerId);
        var award = Assert.Single(Assert.Single(pending.Battles).Events);
        Assert.Equal((9, ExperienceReason.SharedKill, BattleId), (award.Points, award.Reason, award.BattleKey));
    }

    [Fact]
    public async Task PointsMarkedNoExperienceStayOnTheScoreboard()
    {
        await HitAsync(Shooter, Victim);
        _combat.AddKillScore(BattleId, [new PointShare(Shooter, 10)], ExperienceReason.Kill, giveXp: false);
        Assert.Equal(10, _combat.GetCounters(Shooter, BattleId).Score);
        Assert.Empty(_ledger.Snapshot());
    }

    [Fact]
    public async Task ObjectivePointsReachTheLedgerWithTheirReason()
    {
        await HitAsync(Shooter, Victim);
        _combat.AddObjectiveScore(BattleId, Shooter, 25, ExperienceReason.FlagDelivery);
        _combat.AddObjectiveScore("another-battle", Shooter, 99, ExperienceReason.FlagDelivery); // not their battle
        var award = Assert.Single(Assert.Single(Assert.Single(_ledger.Snapshot()).Battles).Events);
        Assert.Equal((25, ExperienceReason.FlagDelivery), (award.Points, award.Reason));
        Assert.Equal(25, _combat.GetCounters(Shooter, BattleId).Score);
    }

    // ── self-destruction ──────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task SelfDestructTakesTheModesPenalty_NeverBelowZero_AndNoExperience()
    {
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "wasp", 0, 200.0));
        await HitAsync(Shooter, Victim); // a kill: 1 kill for the shooter
        await HitAsync(Second, Mate);
        _combat.AddKillScore(BattleId, [new PointShare(Shooter, 12), new PointShare(Second, 3)], ExperienceReason.Kill);
        var recorded = _ledger.Snapshot().Sum(p => p.Battles.Sum(b => b.Events.Count));

        Assert.NotNull(_combat.SelfDestruct(Shooter, killPenalty: 1, scorePenalty: 5));
        Assert.Equal(7, _combat.GetCounters(Shooter, BattleId).Score);
        Assert.Equal(0, _combat.GetCounters(Shooter, BattleId).Kills);

        Assert.NotNull(_combat.SelfDestruct(Second, killPenalty: 1, scorePenalty: 5));
        Assert.Equal(0, _combat.GetCounters(Second, BattleId).Score); // 3 − 5, floored
        Assert.Equal(0, _combat.GetCounters(Second, BattleId).Kills); // no kill to take
        Assert.Equal(1, _combat.GetCounters(Second, BattleId).Deaths);
        Assert.Equal(recorded, _ledger.Snapshot().Sum(p => p.Battles.Sum(b => b.Events.Count))); // nothing taken back
    }

    [Fact]
    public async Task ASelfDestructWithCountDeathOff_RespawnsTheTankButCountsNoDeathAndTakesNothing()
    {
        // Death zones are disabled (owner request of 2026-10-16): a fall under the map is passed with no penalties.
        _loadouts.Set(Victim, new CombatLoadout("smoky", 0, "wasp", 0, 200.0));
        await HitAsync(Shooter, Victim);
        _combat.AddKillScore(BattleId, [new PointShare(Shooter, 12)], ExperienceReason.Kill);
        var before = _combat.GetCounters(Shooter, BattleId);

        var kill = _combat.SelfDestruct(Shooter, killPenalty: 0, scorePenalty: 0, countDeath: false);

        Assert.NotNull(kill);
        Assert.True(kill!.RespawnInMs > 0);
        Assert.Equal(before, _combat.GetCounters(Shooter, BattleId));
    }

    // ── Isida heal sessions ───────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task AHealSessionPaysAfterTheReleaseAndItsGrace_034PerTick_TheRestDropped()
    {
        UseHealHeadroom();
        await PrepareHealAsync();
        for (var tick = 0; tick < 12; tick++)
        {
            await HealTickAsync();
        }

        Assert.Equal(0, _combat.GetCounters(Healer, BattleId).Score); // nothing until the session closes
        _combat.Stop(Healer, "isida");
        _clock.AdvanceMilliseconds(500);
        _combat.TickClocks();
        Assert.Equal(0, _combat.GetCounters(Healer, BattleId).Score); // still inside the 600 ms grace
        _clock.AdvanceMilliseconds(200);
        _combat.TickClocks();

        Assert.Equal(4, _combat.GetCounters(Healer, BattleId).Score); // 12 × 0.34 = 4.08 → 4
        var award = Assert.Single(Assert.Single(Assert.Single(_ledger.Snapshot().Where(p => p.PlayerId == Healer)).Battles).Events);
        Assert.Equal((4, ExperienceReason.Heal), (award.Points, award.Reason));
        Assert.Contains(BattleId, _combat.TakeScoreChangedBattles());
    }

    [Fact]
    public async Task AHealSessionPaysAfterASecondWithNoHeal_EvenWithoutARelease()
    {
        UseHealHeadroom();
        await PrepareHealAsync();
        for (var tick = 0; tick < 6; tick++)
        {
            await HealTickAsync();
        }

        _clock.AdvanceMilliseconds(1_000);
        _combat.TickClocks();
        Assert.Equal(2, _combat.GetCounters(Healer, BattleId).Score); // 6 × 0.34 = 2.04
    }

    [Fact]
    public async Task AHealSessionIsLostWhenTheHealerDies_ButPaidWhenTheyLeaveOrTheRoundEnds()
    {
        UseHealHeadroom();
        var dies = await PrepareHealAsync("p-healer-dies");
        for (var tick = 0; tick < 3; tick++) await HealTickAsync(dies);
        _combat.SelfDestruct(dies);
        Assert.Equal(0, _combat.GetCounters(dies, BattleId).Score); // the 2015 Isida guide: no release, no points

        var leaves = await PrepareHealAsync("p-healer-leaves");
        for (var tick = 0; tick < 3; tick++) await HealTickAsync(leaves);
        Assert.True(_combat.Forget(leaves));

        var stays = await PrepareHealAsync("p-healer-stays");
        for (var tick = 0; tick < 3; tick++) await HealTickAsync(stays);
        Assert.True(_combat.FinishBattle(BattleId));
        Assert.Equal(1, _combat.GetCounters(stays, BattleId).Score);

        var heals = _ledger.Snapshot().ToDictionary(p => p.PlayerId,
            p => p.Battles.SelectMany(b => b.Events).Where(e => e.Reason == ExperienceReason.Heal).Sum(e => e.Points));
        Assert.False(heals.ContainsKey(dies));
        Assert.Equal(1, heals[leaves]); // paid before the state was dropped
        Assert.Equal(1, heals[stays]);
    }

    [Fact]
    public async Task WithTheReferenceServersRule_ADeadHealersSessionIsPaid()
    {
        _combat = new CombatService(new GarageCatalog(), _loadouts, logger: null, timeProvider: _clock,
            damageRoll: (_, _) => 20_000.0, ledger: _ledger, experience: new ExperienceOptions { IsidaHealLostOnDeath = false });
        _loadouts.Set(Mate, new CombatLoadout("smoky", 0, "titan", 0, 100_000.0));
        await PrepareHealAsync();
        for (var tick = 0; tick < 3; tick++) await HealTickAsync();
        _combat.SelfDestruct(Healer);
        Assert.Equal(1, _combat.GetCounters(Healer, BattleId).Score); // 3 × 0.34 = 1.02
    }

    [Fact]
    public async Task HealingAnAllyAtFullHealthIsNoTick()
    {
        _loadouts.Set(Healer, new CombatLoadout("isida", 0, "titan", 0, 420.0));
        await _combat.TryShootAsync(BattleId, Healer, "isida", 0, Origin, Direction, Ct);
        await _combat.EnsureCombatantAsync(BattleId, Mate, Ct); // full health
        for (var tick = 0; tick < 10; tick++) await HealTickAsync();
        _clock.AdvanceSeconds(2);
        _combat.TickClocks();
        Assert.Equal(0, _combat.GetCounters(Healer, BattleId).Score);
        Assert.Empty(_ledger.Snapshot());
    }

    // ── helpers ───────────────────────────────────────────────────────────────────────────────────────────────

    private async Task<CombatHitResult> HitAsync(string shooter, string victim)
    {
        _clock.AdvanceSeconds(2); // past smoky's reload
        await _combat.TryShootAsync(BattleId, shooter, "smoky", 0, Origin, Direction, Ct);
        return await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, shooter, "smoky", 0, [new(victim, Point, 5.0, 0, false)], null), Ct);
    }

    /// <summary>An Isida on <paramref name="healer"/> and a mate down to 200 of 420 by an enemy, ready to be healed.</summary>
    private async Task<string> PrepareHealAsync(string healer = Healer)
    {
        _loadouts.Set(healer, new CombatLoadout("isida", 0, "titan", 0, 420.0));
        await HitAsync(Shooter, Mate);
        await _combat.TryShootAsync(BattleId, healer, "isida", 0, Origin, Direction, Ct);
        return healer;
    }

    private async Task HealTickAsync(string healer = Healer)
    {
        _clock.AdvanceMilliseconds(CombatService.StreamTickPeriodMs);
        var result = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, healer, "isida", 0,
            [new(Mate, Point, 5.0, 0, true)], CombatService.StreamTickPeriodMs), Ct);
        Assert.True(result.IsSuccess, result.ErrorCode);
    }

    /// <summary>In-memory loadouts: smoky on a 420 HP titan unless a test sets otherwise.</summary>
    private sealed class Loadouts : ICombatLoadoutSource
    {
        private static readonly CombatLoadout Default = new("smoky", 0, "titan", 0, 420.0);
        private readonly Dictionary<string, CombatLoadout> _byPlayer = new(StringComparer.Ordinal);

        public void Set(string playerId, CombatLoadout loadout) => _byPlayer[playerId] = loadout;

        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(_byPlayer.TryGetValue(playerId, out var loadout) ? loadout : Default);
    }
}
