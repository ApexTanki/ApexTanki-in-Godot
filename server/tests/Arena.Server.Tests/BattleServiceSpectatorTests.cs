using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Options;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Spectator mode, the <see cref="BattleService"/> half (docs/BATTLE_SPEC.md §8.9; owner request of 2026-09-26: the
/// reference's admin spectator): a spectator is in the battle's audience and never on its roster, refusals
/// (<c>battle_not_found</c>, <c>already_in_battle</c>), and the sweep rule — a battle with a spectator is not removed
/// (SpectatorModel.java:27-30 <c>cancelRemoving</c>), the clock starts when the last player or spectator leaves (:45-47).
/// </summary>
public sealed class BattleServiceSpectatorTests
{
    private const int EmptyTtlSeconds = 20;
    private static readonly PlayerRefDto Alice = new("p-alice", "Alice");
    private static readonly PlayerRefDto Bob = new("p-bob", "Bob");
    private const string Watcher = "p-admin";

    private readonly FakeTimeProvider _clock = new();
    private readonly BattleService _battles;

    public BattleServiceSpectatorTests()
    {
        _battles = new BattleService(TestMaps.Catalog(), new BattlesOptions { EmptyTtlSeconds = EmptyTtlSeconds }, _clock);
    }

    private string CreateBattle() => _battles.Create("p-host", "polygon_summer", "TDM", 4).Battle!.Id;

    [Fact]
    public void Spectate_UnknownBattle_IsBattleNotFound()
    {
        Assert.Equal(ErrorCodes.BattleNotFound, _battles.Spectate(Watcher, "no-such-battle").ErrorCode);
        Assert.Equal(ErrorCodes.BattleNotFound, _battles.Spectate(Watcher, null).ErrorCode);
        Assert.Null(_battles.SpectatedBattleIdOf(Watcher));
    }

    [Fact]
    public void Spectate_WhileSeated_IsAlreadyInBattle()
    {
        var a = CreateBattle();
        var b = CreateBattle();
        _battles.Join(Alice, a, Team.Red);

        Assert.Equal(ErrorCodes.AlreadyInBattle, _battles.Spectate(Alice.Id, a).ErrorCode);
        Assert.Equal(ErrorCodes.AlreadyInBattle, _battles.Spectate(Alice.Id, b).ErrorCode);
        Assert.Equal(a, _battles.GetBattleIdOf(Alice.Id));
        Assert.Null(_battles.SpectatedBattleIdOf(Alice.Id));
    }

    [Fact]
    public void Spectate_Twice_IsAlreadyInBattle()
    {
        var a = CreateBattle();
        var b = CreateBattle();
        Assert.True(_battles.Spectate(Watcher, a).IsSuccess);

        Assert.Equal(ErrorCodes.AlreadyInBattle, _battles.Spectate(Watcher, a).ErrorCode);
        Assert.Equal(ErrorCodes.AlreadyInBattle, _battles.Spectate(Watcher, b).ErrorCode);
        Assert.Equal(a, _battles.SpectatedBattleIdOf(Watcher));
    }

    [Fact]
    public void Join_WhileSpectating_IsAlreadyInBattle()
    {
        var a = CreateBattle();
        var b = CreateBattle();
        Assert.True(_battles.Spectate(Watcher, a).IsSuccess);

        var same = _battles.Join(new PlayerRefDto(Watcher, "Admin"), a, Team.Red);
        var other = _battles.Join(new PlayerRefDto(Watcher, "Admin"), b, Team.Blue);

        Assert.Equal(ErrorCodes.AlreadyInBattle, same.ErrorCode);
        Assert.Equal(ErrorCodes.AlreadyInBattle, other.ErrorCode);
        Assert.Null(_battles.GetBattleIdOf(Watcher));
        Assert.Empty(_battles.MemberIds(a));
        // An unknown battle is still battle_not_found first.
        Assert.Equal(ErrorCodes.BattleNotFound, _battles.Join(new PlayerRefDto(Watcher, "Admin"), "nope", Team.Red).ErrorCode);
    }

    [Fact]
    public void Spectate_PutsThePlayerInTheAudience_NotOnTheRoster()
    {
        var id = CreateBattle();
        _battles.Join(Alice, id, Team.Red);
        _battles.Join(Bob, id, Team.Blue);

        var result = _battles.Spectate(Watcher, id);

        Assert.True(result.IsSuccess);
        Assert.Equal(id, result.Battle!.Id);
        Assert.Equal(new[] { Alice.Id, Bob.Id }, _battles.MemberIds(id).ToArray());
        Assert.Equal(new[] { Alice.Id, Bob.Id, Watcher }, _battles.AudienceIds(id).ToArray());
        var dto = _battles.TryGet(id)!;
        Assert.DoesNotContain(dto.Red.Concat(dto.Blue), p => p.Id == Watcher);
        Assert.False(_battles.TryGetTeam(id, Watcher, out _));
        Assert.Null(_battles.GetBattleIdOf(Watcher));
        Assert.Equal(id, _battles.SpectatedBattleIdOf(Watcher));
        Assert.Equal(id, _battles.AudienceBattleIdOf(Watcher));
        Assert.Equal(id, _battles.AudienceBattleIdOf(Alice.Id));
        Assert.Null(_battles.AudienceBattleIdOf("p-nobody"));
        Assert.Empty(_battles.AudienceIds(null));
        Assert.Empty(_battles.AudienceIds("no-such-battle"));
    }

    [Fact]
    public void StopSpectating_ReturnsTheBattle_AndClearsIt()
    {
        var id = CreateBattle();
        Assert.True(_battles.Spectate(Watcher, id).IsSuccess);

        var stopped = _battles.StopSpectating(Watcher);

        Assert.NotNull(stopped);
        Assert.Equal(id, stopped!.BattleId);
        Assert.Equal(id, stopped.Battle.Id);
        Assert.Null(_battles.SpectatedBattleIdOf(Watcher));
        Assert.Empty(_battles.AudienceIds(id));
        Assert.Null(_battles.StopSpectating(Watcher));
        Assert.Null(_battles.StopSpectating("p-nobody"));
        // Spectating again afterwards is allowed.
        Assert.True(_battles.Spectate(Watcher, id).IsSuccess);
    }

    [Fact]
    public void Remove_ClearsSpectators()
    {
        var id = CreateBattle();
        Assert.True(_battles.Spectate(Watcher, id).IsSuccess);

        Assert.True(_battles.Remove(id));

        Assert.Null(_battles.SpectatedBattleIdOf(Watcher));
        Assert.Null(_battles.AudienceBattleIdOf(Watcher));
        Assert.Null(_battles.StopSpectating(Watcher));
    }

    [Fact]
    public void RemoveEmptyOlderThan_KeepsABattleWithOnlyASpectator()
    {
        var id = CreateBattle();
        Assert.True(_battles.Spectate(Watcher, id).IsSuccess);

        _clock.AdvanceSeconds(EmptyTtlSeconds * 10);
        var removed = _battles.RemoveEmptyOlderThan(_battles.EmptyTtl, _clock.UtcNow);

        Assert.Empty(removed);
        Assert.NotNull(_battles.TryGet(id));
    }

    [Fact]
    public void RemoveEmptyOlderThan_RemovesItTtlAfterTheLastSpectatorLeft()
    {
        var id = CreateBattle();
        Assert.True(_battles.Spectate(Watcher, id).IsSuccess);
        _clock.AdvanceSeconds(EmptyTtlSeconds * 10);
        Assert.NotNull(_battles.StopSpectating(Watcher));

        _clock.AdvanceSeconds(EmptyTtlSeconds - 1);
        Assert.Empty(_battles.RemoveEmptyOlderThan(_battles.EmptyTtl, _clock.UtcNow));

        _clock.AdvanceSeconds(1);
        Assert.Equal(new[] { id }, _battles.RemoveEmptyOlderThan(_battles.EmptyTtl, _clock.UtcNow).ToArray());
        Assert.Null(_battles.TryGet(id));
    }

    [Fact]
    public void APlayerLeaving_WhileASpectatorWatches_DoesNotStartTheClock()
    {
        var id = CreateBattle();
        _battles.Join(Alice, id, Team.Red);
        Assert.True(_battles.Spectate(Watcher, id).IsSuccess);
        Assert.NotNull(_battles.Leave(Alice.Id));

        _clock.AdvanceSeconds(EmptyTtlSeconds + 1);
        Assert.Empty(_battles.RemoveEmptyOlderThan(_battles.EmptyTtl, _clock.UtcNow));
        Assert.NotNull(_battles.TryGet(id));

        // The clock starts only when the spectator leaves too.
        Assert.NotNull(_battles.StopSpectating(Watcher));
        _clock.AdvanceSeconds(EmptyTtlSeconds + 1);
        Assert.Equal(new[] { id }, _battles.RemoveEmptyOlderThan(_battles.EmptyTtl, _clock.UtcNow).ToArray());
    }
}
