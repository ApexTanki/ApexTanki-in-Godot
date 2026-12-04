using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The vulcan's burn (docs/WEAPONS_SPEC.md §2.8): the client says its gauge ran dry with the trigger held
/// (<c>battle.heat</c>), and the server takes <see cref="CombatService.BurnDamagePerTick"/> health every
/// <see cref="CombatService.BurnTickPeriodMs"/> until the trigger comes up, the tank dies, or the battle ends. The
/// clock is a <see cref="FakeTimeProvider"/>, so nothing sleeps.
/// </summary>
public sealed class VulcanBurnTests : IDisposable
{
    private const string BattleId = "b-burn";
    private const string Burner = "p-burner";
    private const string Bystander = "p-bystander";

    private readonly FakeTimeProvider _clock = new();
    private readonly Dictionary<string, CombatLoadout> _loadouts = new(StringComparer.Ordinal);
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private readonly CombatService _combat;

    public VulcanBurnTests()
    {
        _loadouts[Burner] = new CombatLoadout("vulcan", 0, "hunter", 0, 1440.0);
        _loadouts[Bystander] = new CombatLoadout("smoky", 0, "hunter", 0, 1440.0);
        _combat = new CombatService(new GarageCatalog(), new Loadouts(_loadouts), logger: null, timeProvider: _clock,
            damageRoll: (_, max) => max);
    }

    private CancellationToken Ct => _timeout.Token;

    public void Dispose() => _timeout.Dispose();

    [Fact]
    public async Task Burning_TakesTheBurnDamageEveryTickPeriod_FirstTickAtOnce()
    {
        await _combat.EnsureCombatantAsync(BattleId, Burner, Ct);

        Assert.True(_combat.SetBurning(Burner, true));

        // The original's timer is scheduled with a delay of 0 (VulcanModel.java:70-84): the first tick is immediate.
        var first = Assert.Single(_combat.TickBurns());
        Assert.Equal(BattleId, first.BattleId);
        Assert.Equal(Burner, first.Damage.PlayerId);
        Assert.Equal(CombatService.BurnDamagePerTick, first.Damage.Damage);
        Assert.Equal(1440.0 - CombatService.BurnDamagePerTick, first.Damage.Health);
        Assert.Equal(1440.0, first.Damage.MaxHealth);
        Assert.Null(first.Kill);
        // No shooter's shove: the client applies the health and no knockback when the impulse is 0.
        Assert.Equal(0.0, first.Damage.Impulse);

        // Nothing is due again until a whole period has passed.
        _clock.AdvanceMilliseconds(CombatService.BurnTickPeriodMs - 1);
        Assert.Empty(_combat.TickBurns());

        _clock.AdvanceMilliseconds(1);
        var second = Assert.Single(_combat.TickBurns());
        Assert.Equal(1440.0 - 2 * CombatService.BurnDamagePerTick, second.Damage.Health);
    }

    [Fact]
    public async Task Burning_StopsTheMomentTheTriggerComesUp_WithNoPostHeatTicks()
    {
        await _combat.EnsureCombatantAsync(BattleId, Burner, Ct);
        _combat.SetBurning(Burner, true);
        _combat.TickBurns();

        Assert.True(_combat.SetBurning(Burner, false));

        // The original adds five more ticks of 80 after a release (VulcanModel.java:93-115); the owner asked for
        // the burn to last "until the player stops firing", so there are none.
        _clock.AdvanceSeconds(5);
        Assert.Empty(_combat.TickBurns());
        Assert.Equal(1440.0 - CombatService.BurnDamagePerTick, _combat.TryGetCombatant(Burner)!.Health);
    }

    [Fact]
    public async Task SetBurning_ReportsOnlyChanges()
    {
        await _combat.EnsureCombatantAsync(BattleId, Burner, Ct);

        Assert.False(_combat.SetBurning(Burner, false));
        Assert.True(_combat.SetBurning(Burner, true));
        // The original starts a second timer on a second start; this does not.
        Assert.False(_combat.SetBurning(Burner, true));
        Assert.True(_combat.SetBurning(Burner, false));
        Assert.False(_combat.SetBurning(Burner, false));
    }

    [Fact]
    public async Task SetBurning_IsRefusedForAnyTurretButTheVulcan()
    {
        await _combat.EnsureCombatantAsync(BattleId, Bystander, Ct);

        Assert.False(_combat.SetBurning(Bystander, true));
        _clock.AdvanceSeconds(1);
        Assert.Empty(_combat.TickBurns());
        Assert.Equal(1440.0, _combat.TryGetCombatant(Bystander)!.Health);
    }

    [Fact]
    public void SetBurning_IsRefusedForAPlayerWithNoCombatState()
    {
        Assert.False(_combat.SetBurning("p-nobody", true));
        Assert.False(_combat.SetBurning(string.Empty, true));
    }

    [Fact]
    public async Task Burning_KillsWithNoKillerAndTheSuicideDeathPath()
    {
        // Exactly three ticks of burn.
        _loadouts[Burner] = new CombatLoadout("vulcan", 0, "wasp", 0, 3 * CombatService.BurnDamagePerTick);
        await _combat.EnsureCombatantAsync(BattleId, Burner, Ct);
        _combat.SetBurning(Burner, true);

        Assert.Null(Assert.Single(_combat.TickBurns()).Kill);
        _clock.AdvanceMilliseconds(CombatService.BurnTickPeriodMs);
        Assert.Null(Assert.Single(_combat.TickBurns()).Kill);
        _clock.AdvanceMilliseconds(CombatService.BurnTickPeriodMs);
        var last = Assert.Single(_combat.TickBurns());

        Assert.Equal(0.0, last.Damage.Health);
        var kill = Assert.IsType<CombatKill>(last.Kill);
        Assert.Equal(Burner, kill.VictimId);
        Assert.Null(kill.KillerId);
        Assert.Equal(CombatService.RespawnDelayMs, kill.RespawnInMs);
        var snapshot = _combat.TryGetCombatant(Burner)!;
        Assert.False(snapshot.IsAlive);
        Assert.Equal(1, snapshot.Deaths);
        // A burn death credits nobody: no kill, no score anywhere.
        Assert.Equal(0, snapshot.Kills);
        Assert.Equal(0, snapshot.Score);

        // And a dead tank does not keep burning.
        _clock.AdvanceSeconds(2);
        Assert.Empty(_combat.TickBurns());
    }

    [Fact]
    public async Task Burning_EndsWhenSomeoneElseKillsTheTank_AndDoesNotResumeAfterTheRespawn()
    {
        await _combat.EnsureCombatantAsync(BattleId, Burner, Ct);
        _combat.SetBurning(Burner, true);
        Assert.NotNull(_combat.SelfDestruct(Burner));

        _clock.AdvanceSeconds(1);
        Assert.Empty(_combat.TickBurns());

        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        // The respawn is the hosted lifecycle clock's (CombatService.TickRespawns), never a lazy side effect of a read.
        Assert.Single(_combat.TickRespawns().Respawns);
        Assert.True(_combat.TryGetCombatant(Burner)!.IsAlive);
        Assert.Empty(_combat.TickBurns());
        Assert.Equal(1440.0, _combat.TryGetCombatant(Burner)!.Health);
    }

    [Fact]
    public async Task Burning_CatchesUpALateClockButNotWithoutLimit()
    {
        await _combat.EnsureCombatantAsync(BattleId, Burner, Ct);
        _combat.SetBurning(Burner, true);
        _combat.TickBurns();

        // A stalled host: ten periods late. The fixed-rate timer would owe every missed tick; this owes at most
        // MaxBurnTicksPerCall per call and then forgets the rest.
        _clock.AdvanceMilliseconds(CombatService.BurnTickPeriodMs * 10);
        var ticks = _combat.TickBurns();

        Assert.Equal(CombatService.MaxBurnTicksPerCall, ticks.Length);
        _clock.AdvanceMilliseconds(CombatService.BurnTickPeriodMs - 1);
        Assert.Empty(_combat.TickBurns());
    }

    [Fact]
    public async Task Forget_StopsTheBurn()
    {
        await _combat.EnsureCombatantAsync(BattleId, Burner, Ct);
        _combat.SetBurning(Burner, true);

        Assert.True(_combat.Forget(Burner));

        _clock.AdvanceSeconds(3);
        Assert.Empty(_combat.TickBurns());
    }

    private sealed class Loadouts : ICombatLoadoutSource
    {
        private readonly Dictionary<string, CombatLoadout> _byPlayer;

        public Loadouts(Dictionary<string, CombatLoadout> byPlayer) => _byPlayer = byPlayer;

        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(_byPlayer[playerId]);
    }
}
