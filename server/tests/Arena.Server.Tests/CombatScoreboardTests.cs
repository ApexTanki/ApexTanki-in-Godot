using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Options;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// WEAPONS_SPEC.md §5.4 — <c>battle.upserted</c>'s <c>PlayerRef</c> carries <c>kills</c> / <c>deaths</c> / <c>score</c>,
/// the three keys <c>scoreboard_table.gd</c> already reads. The counters come from an
/// <see cref="ICombatScoreSource"/> stamped on every roster the service publishes, exactly as <c>pingMs</c> does.
/// </summary>
public sealed class CombatScoreboardTests
{
    private static readonly PlayerRefDto Alice = new("p-alice", "Alice");
    private static readonly PlayerRefDto Bob = new("p-bob", "Bob");

    private readonly FakeTimeProvider _clock = new();
    private readonly FakeScores _scores = new();
    private readonly BattleService _service;

    public CombatScoreboardTests()
        => _service = new BattleService(TestMaps.Catalog(), new BattlesOptions { EmptyTtlSeconds = 120 }, _clock,
            pings: null, scores: _scores);

    [Fact]
    public void Roster_StampsTheLiveCountersOnEveryPlayerRef()
    {
        _scores.Set(Alice.Id, new CombatCounters(Kills: 3, Deaths: 1, Score: 30));
        _scores.Set(Bob.Id, new CombatCounters(Kills: 0, Deaths: 3, Score: 0));
        var battleId = Fill();

        var battle = _service.TryGet(battleId);

        Assert.NotNull(battle);
        var alice = Assert.Single(battle!.Red);
        var bob = Assert.Single(battle.Blue);
        Assert.Equal(3, alice.Kills);
        Assert.Equal(1, alice.Deaths);
        Assert.Equal(30, alice.Score);
        Assert.Equal(0, bob.Kills);
        Assert.Equal(3, bob.Deaths);
        Assert.Equal(0, bob.Score);
    }

    [Fact]
    public void Roster_RereadsTheCountersOnEveryPublish()
    {
        var battleId = Fill();
        Assert.Equal(0, Assert.Single(_service.TryGet(battleId)!.Red).Kills);

        _scores.Set(Alice.Id, new CombatCounters(1, 0, CombatService.KillScore));

        var listed = Assert.Single(_service.Snapshot());
        var alice = Assert.Single(listed.Red);
        Assert.Equal(1, alice.Kills);
        Assert.Equal(CombatService.KillScore, alice.Score);
    }

    [Fact]
    public void Roster_WithNoScoreSource_PublishesZeros()
    {
        var bare = new BattleService(TestMaps.Catalog(), new BattlesOptions { EmptyTtlSeconds = 120 }, _clock);
        var created = bare.Create("p-host", "polygon_summer", "TDM", 8);
        bare.Join(Alice, created.Battle!.Id, Team.Red);

        var battle = bare.TryGet(created.Battle.Id);

        var alice = Assert.Single(battle!.Red);
        Assert.Equal(0, alice.Kills);
        Assert.Equal(0, alice.Deaths);
        Assert.Equal(0, alice.Score);
        Assert.Null(alice.PingMs);
    }

    [Fact]
    public void Roster_ShowsOnlyTheCountersEarnedInThatBattle_NeverThoseOfTheBattleThePlayerCameFrom()
    {
        // The real score source: combat state is tagged with its battle. Alice dies once in the first battle and then
        // switches straight to the second — BattleService.Join builds the second's roster before anybody has had the
        // chance to reset her combat state, and that roster must already read zero.
        var combat = new CombatService(new GarageCatalog(), new FixedLoadouts(), logger: null, timeProvider: _clock);
        var service = new BattleService(TestMaps.Catalog(), new BattlesOptions { EmptyTtlSeconds = 120 }, _clock, pings: null, scores: combat);
        var first = service.Create("p-host", "polygon_summer", "TDM", 8).Battle!.Id;
        var second = service.Create("p-host", "polygon_summer", "TDM", 8).Battle!.Id;
        service.Join(Alice, first, Team.Red);
        combat.SeedCombatant(first, Alice.Id, FixedLoadouts.Smoky);
        Assert.NotNull(combat.SelfDestruct(Alice.Id));
        Assert.Equal(1, Assert.Single(service.TryGet(first)!.Red).Deaths);

        var switched = service.Join(Alice, second, Team.Red);

        Assert.Equal(0, Assert.Single(switched.Joined!.Red).Deaths);
        Assert.Equal(0, Assert.Single(service.TryGet(second)!.Red).Deaths);
    }

    [Fact]
    public void CombatService_GetCountersForABattle_IsEmptyForAnyOtherBattle()
    {
        var combat = new CombatService(new GarageCatalog(), new FixedLoadouts(), logger: null, timeProvider: _clock);
        combat.SeedCombatant("b-1", Alice.Id, FixedLoadouts.Smoky);
        combat.SelfDestruct(Alice.Id);

        Assert.Equal(1, combat.GetCounters(Alice.Id, "b-1").Deaths);
        Assert.Equal(CombatCounters.Empty, combat.GetCounters(Alice.Id, "b-2"));
        Assert.Equal(CombatCounters.Empty, combat.GetCounters("p-nobody", "b-1"));
        Assert.Equal(1, combat.GetCounters(Alice.Id).Deaths); // the battle-blind read is unchanged
    }

    [Fact]
    public void MemberIds_ListsBothTeamsRedFirst()
    {
        var battleId = Fill();

        var members = _service.MemberIds(battleId);

        Assert.Equal<string>([Alice.Id, Bob.Id], members.ToArray());
        Assert.Empty(_service.MemberIds("no-such-battle"));
        Assert.Empty(_service.MemberIds(null));
    }

    [Fact]
    public void TryGetTeam_AnswersForMembersOnly()
    {
        var battleId = Fill();

        Assert.True(_service.TryGetTeam(battleId, Alice.Id, out var aliceTeam));
        Assert.True(_service.TryGetTeam(battleId, Bob.Id, out var bobTeam));
        Assert.False(_service.TryGetTeam(battleId, "p-nobody", out _));
        Assert.False(_service.TryGetTeam("no-such-battle", Alice.Id, out _));
        Assert.Equal(Team.Red, aliceTeam);
        Assert.Equal(Team.Blue, bobTeam);
    }

    [Fact]
    public void ModeOf_AndIsTeamMode_DecideWhetherIsidaCanHeal()
    {
        var battleId = Fill();

        Assert.Equal(BattleMode.TDM, _service.ModeOf(battleId));
        Assert.Null(_service.ModeOf("no-such-battle"));
        Assert.True(BattleService.IsTeamMode(BattleMode.TDM));
        Assert.True(BattleService.IsTeamMode(BattleMode.CTF));
        Assert.False(BattleService.IsTeamMode(BattleMode.DM));
    }

    /// <summary>A TDM battle with Alice on red and Bob on blue.</summary>
    private string Fill()
    {
        var created = _service.Create("p-host", "polygon_summer", "TDM", 8);
        Assert.True(created.IsSuccess, created.ErrorCode);
        var battleId = created.Battle!.Id;
        Assert.True(_service.Join(Alice, battleId, Team.Red).IsSuccess);
        Assert.True(_service.Join(Bob, battleId, Team.Blue).IsSuccess);
        return battleId;
    }

    /// <summary>A garage that always has smoky m0 on wasp m0 equipped.</summary>
    private sealed class FixedLoadouts : ICombatLoadoutSource
    {
        public static readonly CombatLoadout Smoky = new("smoky", 0, "wasp", 0, 200.0, "green");

        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken) => Task.FromResult(Smoky);
    }

    private sealed class FakeScores : ICombatScoreSource
    {
        private readonly Dictionary<string, CombatCounters> _byPlayer = new(StringComparer.Ordinal);

        public void Set(string playerId, CombatCounters counters) => _byPlayer[playerId] = counters;

        public CombatCounters GetCounters(string playerId)
            => _byPlayer.TryGetValue(playerId, out var counters) ? counters : CombatCounters.Empty;
    }
}
