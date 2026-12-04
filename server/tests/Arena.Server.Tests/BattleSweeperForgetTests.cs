using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Options;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// What <see cref="BattleSweeper.SweepOnceAsync"/> forgets when it removes a battle: the combat state
/// (<see cref="CombatService.ForgetBattle"/>, which nothing called before) and the stored tank poses
/// (<see cref="TankStateService.ForgetBattle"/>) — and only that battle's.
/// </summary>
public sealed class BattleSweeperForgetTests
{
    private const int EmptyTtlSeconds = 60;
    private static readonly PlayerRefDto Alice = new("p-alice", "Alice");

    private readonly FakeTimeProvider _clock = new();
    private readonly BattleService _battles;
    private readonly CombatService _combat;
    private readonly TankStateService _tankStates;
    private readonly BattleSweeper _sweeper;

    public BattleSweeperForgetTests()
    {
        _battles = new BattleService(TestMaps.Catalog(), new BattlesOptions { EmptyTtlSeconds = EmptyTtlSeconds }, _clock);
        _combat = new CombatService(new GarageCatalog(), new FixedLoadouts(), logger: null, timeProvider: _clock);
        _tankStates = new TankStateService(_clock);
        _sweeper = new BattleSweeper(
            _battles, new ConnectionRegistry(), NullLogger<BattleSweeper>.Instance, _clock, _combat, _tankStates);
    }

    [Fact]
    public async Task SweepOnce_ForgetsTheCombatStateAndTheTankStatesOfTheBattleItRemoves_AndNothingElse()
    {
        var doomed = _battles.Create("p-host", "polygon_summer", "TDM", 4).Battle!.Id;
        var survivor = _battles.Create("p-host", "polygon_summer", "TDM", 4).Battle!.Id;

        // Alice fought in the doomed battle and left it (its sweep clock starts); Bob still sits in the other.
        _battles.Join(Alice, doomed, Team.Red);
        _combat.SeedCombatant(doomed, Alice.Id, new CombatLoadout("smoky", 0, "wasp", 0, 200.0, "green"));
        _tankStates.TryStore(doomed, TankStateTestData.Payload(Alice.Id));
        _battles.Leave(Alice.Id);
        _battles.Join(new PlayerRefDto("p-bob", "Bob"), survivor, Team.Blue);
        _combat.SeedCombatant(survivor, "p-bob", new CombatLoadout("smoky", 0, "wasp", 0, 200.0, "green"));
        _tankStates.TryStore(survivor, TankStateTestData.Payload("p-bob"));

        // A stray combatant and pose still tagged with the doomed id — the leak the sweeper closes: a player who left
        // by a path that never reached Forget, or a race with the sweep itself.
        _combat.SeedCombatant(doomed, "p-stray", new CombatLoadout("smoky", 0, "wasp", 0, 200.0, "green"));
        _tankStates.TryStore(doomed, TankStateTestData.Payload("p-stray"));

        _clock.AdvanceSeconds(EmptyTtlSeconds + 1);
        await _sweeper.SweepOnceAsync(CancellationToken.None);

        Assert.Null(_battles.TryGet(doomed));
        Assert.NotNull(_battles.TryGet(survivor));
        Assert.Null(_combat.TryGetCombatant(Alice.Id));
        Assert.Null(_combat.TryGetCombatant("p-stray"));
        Assert.NotNull(_combat.TryGetCombatant("p-bob"));
        Assert.Empty(_tankStates.Snapshot(doomed, "nobody"));
        Assert.Equal("p-bob", Assert.Single(_tankStates.Snapshot(survivor, "nobody")).PlayerId);
    }

    [Fact]
    public async Task SweepOnce_WithNothingToRemove_ForgetsNothing()
    {
        var battle = _battles.Create("p-host", "polygon_summer", "TDM", 4).Battle!.Id;
        _battles.Join(Alice, battle, Team.Red);
        _combat.SeedCombatant(battle, Alice.Id, new CombatLoadout("smoky", 0, "wasp", 0, 200.0, "green"));
        _tankStates.TryStore(battle, TankStateTestData.Payload(Alice.Id));

        _clock.AdvanceSeconds(EmptyTtlSeconds + 1);
        await _sweeper.SweepOnceAsync(CancellationToken.None);

        Assert.NotNull(_battles.TryGet(battle));
        Assert.NotNull(_combat.TryGetCombatant(Alice.Id));
        Assert.Single(_tankStates.Snapshot(battle, "nobody"));
    }

    [Fact]
    public async Task SweepOnce_WithoutTheOptionalServices_StillRemovesTheBattle()
    {
        var sweeper = new BattleSweeper(_battles, new ConnectionRegistry(), NullLogger<BattleSweeper>.Instance, _clock);
        var battle = _battles.Create("p-host", "polygon_summer", "TDM", 4).Battle!.Id;
        _clock.AdvanceSeconds(EmptyTtlSeconds + 1);

        await sweeper.SweepOnceAsync(CancellationToken.None);

        Assert.Null(_battles.TryGet(battle));
    }

    /// <summary>
    /// Spectator mode (0.2.1, docs/BATTLE_SPEC.md §8.9): a battle nobody plays in but somebody watches is never swept —
    /// the reference's <c>battlesGC.cancelRemoving</c> on <c>addSpectator</c> (SpectatorModel.java:27-30); its clock starts
    /// only when the last spectator leaves too (:45-47).
    /// </summary>
    [Fact]
    public async Task SweepOnce_KeepsASpectatedEmptyBattle()
    {
        var watched = _battles.Create("p-host", "polygon_summer", "TDM", 4).Battle!.Id;
        var idle = _battles.Create("p-host", "polygon_summer", "TDM", 4).Battle!.Id;
        Assert.True(_battles.Spectate("p-admin", watched).IsSuccess);

        _clock.AdvanceSeconds(EmptyTtlSeconds + 1);
        await _sweeper.SweepOnceAsync(CancellationToken.None);

        Assert.NotNull(_battles.TryGet(watched));
        Assert.Null(_battles.TryGet(idle));

        Assert.NotNull(_battles.StopSpectating("p-admin"));
        _clock.AdvanceSeconds(EmptyTtlSeconds + 1);
        await _sweeper.SweepOnceAsync(CancellationToken.None);

        Assert.Null(_battles.TryGet(watched));
    }

    private sealed class FixedLoadouts : ICombatLoadoutSource
    {
        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(new CombatLoadout("smoky", 0, "wasp", 0, 200.0, "green"));
    }
}
