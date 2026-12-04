using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The join-time loadout: <see cref="CombatService.SeedCombatant"/> installs the snapshot the hub just published on the
/// roster row as the player's combat loadout, and <see cref="CombatService.TryGetLoadout"/> hands it back on a team
/// switch — so what other clients draw and what <c>wrong_turret</c> accepts come from one read. Also the wire form of a
/// <see cref="CombatLoadout"/> and the sweep of a removed battle (<see cref="CombatService.ForgetBattle"/>).
/// </summary>
public sealed class CombatLoadoutSeedingTests
{
    private const string BattleId = "b-1";
    private const string OtherBattleId = "b-2";
    private const string Player = "p-1";

    private static readonly Vector3Dto Origin = new(0.0, 1.0, 0.0);
    private static readonly Vector3Dto Direction = new(0.0, 0.0, -1.0);

    private static readonly CombatLoadout Railgun = new("railgun", 2, "viking", 1, 480.0, "cobalt");
    private static readonly CombatLoadout Smoky = new("smoky", 0, "wasp", 0, 200.0, "green");

    private readonly FakeTimeProvider _clock = new();
    private readonly CountingLoadouts _garage = new(Smoky);
    private readonly CombatService _combat;

    public CombatLoadoutSeedingTests()
    {
        _combat = new CombatService(new GarageCatalog(), _garage, logger: null, timeProvider: _clock, damageRoll: (_, max) => max);
    }

    [Fact]
    public void ToWire_CarriesTheFiveLookDecidingValues()
    {
        var wire = Railgun.ToWire();

        Assert.Equal("viking", wire.HullId);
        Assert.Equal(1, wire.HullModification);
        Assert.Equal("railgun", wire.TurretId);
        Assert.Equal(2, wire.TurretModification);
        Assert.Equal("cobalt", wire.PaintId);
    }

    [Fact]
    public async Task SeedCombatant_InstallsTheLoadout_SoTheFirstShotNeverReadsTheGarage()
    {
        _combat.SeedCombatant(BattleId, Player, Railgun);

        var accepted = await _combat.TryShootAsync(BattleId, Player, "railgun", 2, Origin, Direction, CancellationToken.None);

        Assert.True(accepted.IsSuccess, accepted.ErrorCode);
        Assert.Equal(0, _garage.Reads); // the seed was the read
        var state = _combat.TryGetCombatant(Player);
        Assert.NotNull(state);
        Assert.Equal("railgun", state.TurretId);
        Assert.Equal(480.0, state.MaxHealth);
        Assert.True(state.IsAlive);
        Assert.Equal(480.0, state.Health);
    }

    [Fact]
    public async Task SeedCombatant_TheSeededLoadoutWins_OverWhatTheGarageSaysLater()
    {
        // Published at join: railgun. The garage then changes to smoky (an equip made in a second window).
        _combat.SeedCombatant(BattleId, Player, Railgun);
        _garage.Loadout = Smoky;

        var railgun = await _combat.TryShootAsync(BattleId, Player, "railgun", 2, Origin, Direction, CancellationToken.None);
        _clock.AdvanceSeconds(30);
        var smoky = await _combat.TryShootAsync(BattleId, Player, "smoky", 0, Origin, Direction, CancellationToken.None);

        // What other clients were told the tank carries is what the server accepts: the look and the check cannot disagree.
        Assert.True(railgun.IsSuccess, railgun.ErrorCode);
        Assert.Equal(ErrorCodes.WrongTurret, smoky.ErrorCode);
    }

    [Fact]
    public async Task SeedCombatant_ForABattleThePlayerAlreadyHoldsStateIn_KeepsThatStateUntouched()
    {
        // A team switch is a second battle.join of the same battle: health, counters and clocks must survive it.
        _combat.SeedCombatant(BattleId, Player, Smoky);
        await _combat.TryShootAsync(BattleId, Player, "smoky", 0, Origin, Direction, CancellationToken.None);

        _combat.SeedCombatant(BattleId, Player, Railgun);

        Assert.Equal("smoky", _combat.TryGetCombatant(Player)!.TurretId);
        Assert.Equal(Smoky, _combat.TryGetLoadout(Player, BattleId));
        var tooSoon = await _combat.TryShootAsync(BattleId, Player, "smoky", 0, Origin, Direction, CancellationToken.None);
        Assert.Equal(ErrorCodes.TooSoon, tooSoon.ErrorCode); // the reload clock was not reset either
    }

    [Fact]
    public async Task SeedCombatant_ForADifferentBattle_ReplacesTheOldStateLikeEnsureCombatantDoes()
    {
        _combat.SeedCombatant(BattleId, Player, Smoky);
        await _combat.TryShootAsync(BattleId, Player, "smoky", 0, Origin, Direction, CancellationToken.None);

        _combat.SeedCombatant(OtherBattleId, Player, Railgun);

        var state = _combat.TryGetCombatant(Player);
        Assert.NotNull(state);
        Assert.Equal(OtherBattleId, state.BattleId);
        Assert.Equal("railgun", state.TurretId);
        Assert.Null(_combat.TryGetLoadout(Player, BattleId));
    }

    [Fact]
    public void SeedCombatant_UsesTheFallbackHealthForALoadoutWithNoArmour()
    {
        _combat.SeedCombatant(BattleId, Player, new CombatLoadout("smoky", 0, "wasp", 0, 0.0, "green"));

        Assert.Equal(CombatService.FallbackMaxHealth, _combat.TryGetCombatant(Player)!.MaxHealth);
    }

    [Fact]
    public void SeedCombatant_WithABlankBattleOrPlayer_Throws()
    {
        Assert.Throws<ArgumentException>(() => _combat.SeedCombatant("", Player, Smoky));
        Assert.Throws<ArgumentException>(() => _combat.SeedCombatant(BattleId, " ", Smoky));
    }

    [Fact]
    public void TryGetLoadout_IsNullWithoutStateForThatBattle()
    {
        Assert.Null(_combat.TryGetLoadout(Player, BattleId));

        _combat.SeedCombatant(BattleId, Player, Railgun);

        Assert.Equal(Railgun, _combat.TryGetLoadout(Player, BattleId));
        Assert.Null(_combat.TryGetLoadout(Player, OtherBattleId));
        Assert.Null(_combat.TryGetLoadout("nobody", BattleId));
    }

    [Fact]
    public void Forget_DropsTheSeededLoadout()
    {
        _combat.SeedCombatant(BattleId, Player, Railgun);

        Assert.True(_combat.Forget(Player));

        Assert.Null(_combat.TryGetLoadout(Player, BattleId));
    }

    [Fact]
    public void ForgetBattle_DropsEveryCombatantOfThatBattleOnly()
    {
        _combat.SeedCombatant(BattleId, "a", Smoky);
        _combat.SeedCombatant(BattleId, "b", Railgun);
        _combat.SeedCombatant(OtherBattleId, "c", Smoky);

        // What BattleSweeper now calls for every battle it removes: nothing outside that battle is touched.
        Assert.Equal(2, _combat.ForgetBattle(BattleId));

        Assert.Equal(1, _combat.Count);
        Assert.NotNull(_combat.TryGetCombatant("c"));
        Assert.Null(_combat.TryGetCombatant("a"));
    }

    /// <summary>A garage that counts its reads and can be edited after the fact.</summary>
    private sealed class CountingLoadouts : ICombatLoadoutSource
    {
        public CountingLoadouts(CombatLoadout loadout) => Loadout = loadout;

        public CombatLoadout Loadout { get; set; }

        public int Reads { get; private set; }

        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
        {
            Reads++;
            return Task.FromResult(Loadout);
        }
    }
}
