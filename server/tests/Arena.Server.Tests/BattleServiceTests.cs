using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>PROTOCOL.md → battle.create / battle.join / battle.leave rules and the empty-battle sweep.</summary>
public sealed class BattleServiceTests
{
    private const int EmptyTtlSeconds = 120;
    private const string HostId = "p-host";

    private static readonly PlayerRefDto Alice = new("p-alice", "Alice");
    private static readonly PlayerRefDto Bob = new("p-bob", "Bob");
    private static readonly PlayerRefDto Carol = new("p-carol", "Carol");

    private readonly FakeTimeProvider _clock = new();
    private readonly BattleService _service;

    public BattleServiceTests()
    {
        // TestMaps, not the shipped catalog: these tests are about battle.create's rules, not about which maps ship.
        _service = new BattleService(TestMaps.Catalog(), new BattlesOptions { EmptyTtlSeconds = EmptyTtlSeconds }, _clock);
    }

    // ── create ───────────────────────────────────────────────────────────────────

    [Fact]
    public void Create_WithValidRequest_ReturnsAnEmptyBattleAndListsIt()
    {
        var result = _service.Create(HostId, "polygon_summer", "TDM", 8);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Null(result.ErrorCode);
        var battle = result.Battle!;
        Assert.True(Guid.TryParse(battle.Id, out _));
        Assert.Equal("polygon_summer", battle.MapId);
        Assert.Equal("Polygon", battle.MapName);
        Assert.Equal(BattleMode.TDM, battle.Mode);
        Assert.Equal(8, battle.MaxPlayers);
        Assert.Equal(HostId, battle.HostPlayerId);
        Assert.Equal(_clock.UtcNow, battle.CreatedAtUtc);
        Assert.Empty(battle.Red);
        Assert.Empty(battle.Blue);

        Assert.Equal(1, _service.Count);
        var listed = Assert.Single(_service.Snapshot());
        Assert.Equal(battle.Id, listed.Id);
        Assert.NotNull(_service.TryGet(battle.Id));
    }

    [Fact]
    public void Create_DoesNotAutoJoinTheCreator()
    {
        var battle = CreateBattle(host: Alice.Id);

        Assert.Null(_service.GetBattleIdOf(Alice.Id));
        Assert.Empty(battle.Red);
        Assert.Empty(battle.Blue);
    }

    [Fact]
    public void Create_AcceptsLowercaseModeAndPaddedMapId()
    {
        var result = _service.Create(HostId, " canyon_summer ", "ctf", 4);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal("canyon_summer", result.Battle!.MapId);
        Assert.Equal("Canyon", result.Battle.MapName);
        Assert.Equal(BattleMode.CTF, result.Battle.Mode);
    }

    [Theory]
    [InlineData("arena_01")] // old placeholder id
    [InlineData("map_zone")] // map key, not a catalog id
    [InlineData("Zone_Winter")] // ids are case-sensitive
    [InlineData("")]
    [InlineData(null)]
    public void Create_WithUnknownMap_ReturnsMapNotFound(string? mapId)
    {
        var result = _service.Create(HostId, mapId, "DM", 4);

        Assert.False(result.IsSuccess);
        Assert.Equal(ErrorCodes.MapNotFound, result.ErrorCode);
        Assert.Null(result.Battle);
        Assert.Equal(0, _service.Count);
    }

    [Theory]
    [InlineData("arena_summer", "CTF")] // Arena offers DM/TDM/CP only
    [InlineData("canyon_summer", "CP")] // Canyon offers DM/TDM/CTF only
    [InlineData("madness_space", "CTF")] // Madness offers DM/TDM only
    [InlineData("polygon_summer", "RACE")]
    [InlineData("polygon_summer", "1")]
    [InlineData("polygon_summer", "")]
    [InlineData("polygon_summer", null)]
    public void Create_WithUnsupportedOrUnknownMode_ReturnsInvalidMode(string mapId, string? mode)
    {
        var result = _service.Create(HostId, mapId, mode, 4);

        Assert.False(result.IsSuccess);
        Assert.Equal(ErrorCodes.InvalidMode, result.ErrorCode);
        Assert.Equal(0, _service.Count);
    }

    // Owner request of 2026-09-24 (TankiVerse parity, BATTLE_SPEC.md §8.2): an out-of-range player count is CLAMPED the
    // way the reference server clamps it (LobbyManager.java:1049-1051, :1056-1058) instead of refused; only a missing
    // count is still invalid_max_players. The clamp table itself is BattleCreationTests'.
    [Theory]
    [InlineData(7, 7)] // odd: a DM may hold an odd number of players (CreateBattleForm.as:763-765)
    [InlineData(1, 2)]
    [InlineData(0, 2)]
    [InlineData(-2, 2)]
    [InlineData(18, 16)] // polygon_summer holds 16
    public void Create_WithAnOutOfRangeDmPlayerCount_ClampsItLikeTheReference(int maxPlayers, int expected)
    {
        var result = _service.Create(HostId, "polygon_summer", "DM", maxPlayers);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(expected, result.Battle!.MaxPlayers);
    }

    [Fact]
    public void Create_WithoutAPlayerCount_ReturnsInvalidMaxPlayers()
    {
        var result = _service.Create(HostId, "polygon_summer", "DM", maxPlayers: null);

        Assert.False(result.IsSuccess);
        Assert.Equal(ErrorCodes.InvalidMaxPlayers, result.ErrorCode);
        Assert.Equal(0, _service.Count);
    }

    [Theory]
    [InlineData("arena_summer", 8)] // exactly the map maximum
    [InlineData("polygon_summer", 16)]
    [InlineData("polygon_summer", 2)] // smallest allowed
    [InlineData("duel_summer", 2)] // Duel holds exactly 2
    [InlineData("dusseldorf_summer", 40)] // largest map
    public void Create_WithMaxPlayersInsideTheMapLimit_Succeeds(string mapId, int maxPlayers)
    {
        var result = _service.Create(HostId, mapId, "DM", maxPlayers);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(maxPlayers, result.Battle!.MaxPlayers);
    }

    [Fact]
    public void Create_ChecksMapThenModeThenMaxPlayers()
    {
        Assert.Equal(ErrorCodes.MapNotFound, _service.Create(HostId, "nope", "RACE", 7).ErrorCode);
        Assert.Equal(ErrorCodes.InvalidMode, _service.Create(HostId, "polygon_summer", "RACE", 7).ErrorCode);
        Assert.Equal(ErrorCodes.InvalidMaxPlayers, _service.Create(HostId, "polygon_summer", "DM", null).ErrorCode);
    }

    // ── battle name ──────────────────────────────────────────────────────────────

    [Fact]
    public void Create_WithoutAName_NamesTheBattleAfterTheMapAndTheMode()
    {
        // Same shape as the original form's auto name, "Monte Carlo DM" (CreateBattleForm.as:578-600).
        Assert.Equal("Polygon TDM", _service.Create(HostId, "polygon_summer", "TDM", 8).Battle!.Name);
        Assert.Equal("Canyon CTF", _service.Create(HostId, "canyon_summer", "ctf", 8).Battle!.Name);
        Assert.Equal("Arena CP", _service.Create(HostId, "arena_summer", "cp", 8).Battle!.Name);
    }

    [Fact]
    public void Create_WithAName_KeepsIt_AndPublishesItOnEverySnapshotOfTheBattle()
    {
        var result = _service.Create(HostId, "polygon_summer", "DM", 8, name: "Cannon Fodder");

        Assert.True(result.IsSuccess, result.ErrorCode);
        var battle = result.Battle!;
        Assert.Equal("Cannon Fodder", battle.Name);
        Assert.Equal("Cannon Fodder", _service.TryGet(battle.Id)!.Name);
        Assert.Equal("Cannon Fodder", Assert.Single(_service.Snapshot()).Name);
        Assert.Equal("Cannon Fodder", _service.Join(Alice, battle.Id, Team.Red).Joined!.Name);
        Assert.Equal("Cannon Fodder", _service.Leave(Alice.Id)!.Battle.Name);
    }

    [Fact]
    public void Create_WithAName_DoesNotChangeTheMapNameOrTheRules()
    {
        var battle = _service.Create(HostId, "polygon_summer", "TDM", 8, name: "Anything").Battle!;

        Assert.Equal("Polygon", battle.MapName);
        Assert.Equal("polygon_summer", battle.MapId);
        Assert.Equal(BattleMode.TDM, battle.Mode);
        Assert.Equal(ErrorCodes.InvalidMode, _service.Create(HostId, "arena_summer", "CTF", 4, name: "Anything").ErrorCode);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    public void Create_WithAMissingOrEmptyName_UsesTheDefault(string? name)
    {
        var battle = _service.Create(HostId, "polygon_summer", "DM", 8, name: name).Battle!;

        Assert.Equal("Polygon DM", battle.Name);
    }

    [Theory]
    [InlineData(" ")]
    [InlineData("      ")]
    [InlineData("\t\r\n")]
    [InlineData("  　")] // no-break, em and ideographic spaces are whitespace too
    [InlineData(" ")] // control characters only
    public void Create_WithANameOfOnlyWhitespace_UsesTheDefault(string name)
    {
        var battle = _service.Create(HostId, "polygon_summer", "CTF", 8, name: name).Battle!;

        Assert.Equal("Polygon CTF", battle.Name);
    }

    [Fact]
    public void Create_WithATooLongName_TruncatesItToTheLimit_AndDoesNotRefuseTheBattle()
    {
        var result = _service.Create(HostId, "polygon_summer", "DM", 8, name: new string('x', 60));

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(25, CreateBattleRequest.MaxNameLength);
        Assert.Equal(new string('x', 25), result.Battle!.Name);
    }

    [Fact]
    public void Create_WithANameOfExactlyTheLimit_KeepsItWhole()
    {
        var exact = new string('y', CreateBattleRequest.MaxNameLength);

        Assert.Equal(exact, _service.Create(HostId, "polygon_summer", "DM", 8, name: exact).Battle!.Name);
        Assert.Equal(exact[..24], _service.Create(HostId, "polygon_summer", "DM", 8, name: exact[..24]).Battle!.Name);
    }

    [Fact]
    public void Create_TrimsTheNameAndCollapsesEveryRunOfWhitespaceToOneSpace()
    {
        var battle = _service.Create(HostId, "polygon_summer", "DM", 8, name: "  \tMonte   Carlo\r\n  DM   ").Battle!;

        Assert.Equal("Monte Carlo DM", battle.Name);
    }

    [Fact]
    public void Create_TurnsControlCharactersInsideTheNameIntoASpace()
    {
        var battle = _service.Create(HostId, "polygon_summer", "DM", 8, name: "a bcd").Battle!;

        Assert.Equal("a b c d", battle.Name);
    }

    [Fact]
    public void Create_NeverLeavesATrailingSpaceWhereTheNameIsCut()
    {
        // 24 letters, a space, then more: the space would be the 25th character and the next letter the 26th.
        var battle = _service.Create(HostId, "polygon_summer", "DM", 8, name: new string('z', 24) + " tail").Battle!;

        Assert.Equal(new string('z', 24), battle.Name);
    }

    [Fact]
    public void Create_CountsCharactersNotUtf16Units_SoNoNameIsCutThroughASurrogatePair()
    {
        var georgian = _service.Create(HostId, "polygon_summer", "DM", 8, name: new string('ა', 40)).Battle!.Name;
        var emoji = _service.Create(HostId, "polygon_summer", "DM", 8, name: string.Concat(Enumerable.Repeat("\U0001F600", 40))).Battle!.Name;

        Assert.Equal(25, georgian.Length);
        Assert.Equal(25, emoji.EnumerateRunes().Count());
        Assert.Equal(50, emoji.Length); // 25 code points, two UTF-16 units each
        Assert.DoesNotContain('�', emoji);
    }

    [Fact]
    public void Create_KeepsNamesThatAreNotUnique_BecauseTheBattleIdIsTheIdentity()
    {
        var first = _service.Create(HostId, "polygon_summer", "DM", 8, name: "Same").Battle!;
        var second = _service.Create(HostId, "polygon_summer", "DM", 8, name: "Same").Battle!;

        Assert.NotEqual(first.Id, second.Id);
        Assert.Equal("Same", first.Name);
        Assert.Equal("Same", second.Name);
    }

    [Theory]
    [InlineData(null, "")]
    [InlineData("", "")]
    [InlineData("   ", "")]
    [InlineData("Duel", "Duel")]
    [InlineData("  Duel  ", "Duel")]
    [InlineData("A  B", "A B")]
    public void NormalizeName_CleansWhatTheHostTyped(string? raw, string expected)
    {
        Assert.Equal(expected, Battle.NormalizeName(raw));
    }

    // ── join ─────────────────────────────────────────────────────────────────────

    [Fact]
    public void Join_RedThenBlue_PlacesEachPlayerOnTheirTeam()
    {
        var battle = CreateBattle();

        var red = _service.Join(Alice, battle.Id, Team.Red);
        var blue = _service.Join(Bob, battle.Id, Team.Blue);

        Assert.True(red.IsSuccess, red.ErrorCode);
        Assert.Null(red.ErrorCode);
        Assert.Equal(Team.Red, red.Team);
        Assert.Null(red.LeftBattle);
        Assert.Equal(battle.Id, red.Joined!.Id);
        Assert.Equal(Alice, Assert.Single(red.Joined.Red));
        Assert.Empty(red.Joined.Blue);

        Assert.True(blue.IsSuccess, blue.ErrorCode);
        Assert.Equal(Team.Blue, blue.Team);
        Assert.Null(blue.LeftBattle);
        Assert.Equal(Alice, Assert.Single(blue.Joined!.Red));
        Assert.Equal(Bob, Assert.Single(blue.Joined.Blue));

        Assert.Equal(battle.Id, _service.GetBattleIdOf(Alice.Id));
        Assert.Equal(battle.Id, _service.GetBattleIdOf(Bob.Id));

        var current = _service.TryGet(battle.Id)!;
        Assert.Equal(Alice, Assert.Single(current.Red));
        Assert.Equal(Bob, Assert.Single(current.Blue));
    }

    [Fact]
    public void Join_ReturnsSnapshots_ThatDoNotChangeWithLaterJoins()
    {
        var battle = CreateBattle();

        var first = _service.Join(Alice, battle.Id, Team.Red);
        _service.Join(Bob, battle.Id, Team.Red);

        Assert.Single(first.Joined!.Red);
        Assert.Equal(2, _service.TryGet(battle.Id)!.Red.Count);
    }

    [Fact]
    public void Join_WhenTeamIsFull_ReturnsTeamFull_AndLeavesThePlayerOutside()
    {
        var battle = CreateBattle(maxPlayers: 2); // one slot per team
        _service.Join(Alice, battle.Id, Team.Red);

        var result = _service.Join(Bob, battle.Id, Team.Red);

        Assert.False(result.IsSuccess);
        Assert.Equal(ErrorCodes.TeamFull, result.ErrorCode);
        Assert.Null(result.Joined);
        Assert.Null(result.LeftBattle);
        Assert.Null(_service.GetBattleIdOf(Bob.Id));
        Assert.Equal(Alice, Assert.Single(_service.TryGet(battle.Id)!.Red));
    }

    [Fact]
    public void Join_WhenTeamIsFull_TheOtherTeamStillAcceptsPlayers()
    {
        var battle = CreateBattle(maxPlayers: 2);
        _service.Join(Alice, battle.Id, Team.Red);

        var result = _service.Join(Bob, battle.Id, Team.Blue);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(Bob, Assert.Single(result.Joined!.Blue));
    }

    [Fact]
    public void Join_TeamCapacityIsHalfOfMaxPlayers()
    {
        var battle = CreateBattle(maxPlayers: 8); // 4 per team
        for (var i = 0; i < 4; i++)
        {
            var joined = _service.Join(new PlayerRefDto($"p-{i}", $"P{i}"), battle.Id, Team.Blue);
            Assert.True(joined.IsSuccess, joined.ErrorCode);
        }

        var fifth = _service.Join(Carol, battle.Id, Team.Blue);

        Assert.Equal(ErrorCodes.TeamFull, fifth.ErrorCode);
        Assert.Equal(4, _service.TryGet(battle.Id)!.Blue.Count);
    }

    [Fact]
    public void Join_SameTeamTwice_ReturnsAlreadyInTeam()
    {
        var battle = CreateBattle();
        _service.Join(Alice, battle.Id, Team.Red);

        var result = _service.Join(Alice, battle.Id, Team.Red);

        Assert.False(result.IsSuccess);
        Assert.Equal(ErrorCodes.AlreadyInTeam, result.ErrorCode);
        Assert.Equal(Alice, Assert.Single(_service.TryGet(battle.Id)!.Red));
        Assert.Equal(battle.Id, _service.GetBattleIdOf(Alice.Id));
    }

    [Fact]
    public void Join_SameTeamWhenItIsFull_ReturnsAlreadyInTeamRatherThanTeamFull()
    {
        var battle = CreateBattle(maxPlayers: 2);
        _service.Join(Alice, battle.Id, Team.Red);

        var result = _service.Join(Alice, battle.Id, Team.Red);

        Assert.Equal(ErrorCodes.AlreadyInTeam, result.ErrorCode);
    }

    [Fact]
    public void Join_OtherTeamOfTheSameBattle_SwitchesTeams_WithoutLeftBattle()
    {
        var battle = CreateBattle();
        _service.Join(Alice, battle.Id, Team.Red);

        var result = _service.Join(Alice, battle.Id, Team.Blue);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(Team.Blue, result.Team);
        Assert.Null(result.LeftBattle);
        Assert.Empty(result.Joined!.Red);
        Assert.Equal(Alice, Assert.Single(result.Joined.Blue));
        Assert.Equal(battle.Id, _service.GetBattleIdOf(Alice.Id));
    }

    [Fact]
    public void Join_AnotherBattle_LeavesTheFirstOne()
    {
        var first = CreateBattle(mapId: "polygon_summer");
        var second = CreateBattle(mapId: "canyon_summer", mode: "DM");
        _service.Join(Alice, first.Id, Team.Red);

        var result = _service.Join(Alice, second.Id, Team.Blue);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(second.Id, result.Joined!.Id);
        Assert.Equal(Alice, Assert.Single(result.Joined.Blue));
        Assert.NotNull(result.LeftBattle);
        Assert.Equal(first.Id, result.LeftBattle!.Id);
        Assert.Empty(result.LeftBattle.Red);
        Assert.Empty(result.LeftBattle.Blue);

        Assert.Equal(second.Id, _service.GetBattleIdOf(Alice.Id));
        var firstNow = _service.TryGet(first.Id)!;
        Assert.Empty(firstNow.Red);
        Assert.Empty(firstNow.Blue);
        Assert.Equal(2, _service.Count);
    }

    [Fact]
    public void Join_AnotherBattle_WhoseTeamIsFull_KeepsThePlayerInTheFirstOne()
    {
        var first = CreateBattle();
        var second = CreateBattle(maxPlayers: 2);
        _service.Join(Alice, first.Id, Team.Red);
        _service.Join(Bob, second.Id, Team.Red);

        var result = _service.Join(Alice, second.Id, Team.Red);

        Assert.Equal(ErrorCodes.TeamFull, result.ErrorCode);
        Assert.Null(result.LeftBattle);
        Assert.Equal(first.Id, _service.GetBattleIdOf(Alice.Id));
        Assert.Equal(Alice, Assert.Single(_service.TryGet(first.Id)!.Red));
    }

    [Theory]
    [InlineData("does-not-exist")]
    [InlineData(null)]
    public void Join_UnknownBattle_ReturnsBattleNotFound(string? battleId)
    {
        var result = _service.Join(Alice, battleId, Team.Red);

        Assert.False(result.IsSuccess);
        Assert.Equal(ErrorCodes.BattleNotFound, result.ErrorCode);
        Assert.Null(result.Joined);
        Assert.Null(_service.GetBattleIdOf(Alice.Id));
    }

    [Fact]
    public void Join_UnknownBattle_DoesNotRemoveThePlayerFromTheirCurrentBattle()
    {
        var battle = CreateBattle();
        _service.Join(Alice, battle.Id, Team.Red);

        var result = _service.Join(Alice, "does-not-exist", Team.Blue);

        Assert.Equal(ErrorCodes.BattleNotFound, result.ErrorCode);
        Assert.Equal(battle.Id, _service.GetBattleIdOf(Alice.Id));
        Assert.Equal(Alice, Assert.Single(_service.TryGet(battle.Id)!.Red));
    }

    // ── leave / disconnect ───────────────────────────────────────────────────────

    [Fact]
    public void Leave_WhenInABattle_RemovesThePlayerAndReturnsTheUpdatedBattle()
    {
        var battle = CreateBattle();
        _service.Join(Alice, battle.Id, Team.Red);
        _service.Join(Bob, battle.Id, Team.Blue);

        var result = _service.Leave(Alice.Id);

        Assert.NotNull(result);
        Assert.Equal(battle.Id, result!.BattleId);
        Assert.Equal(battle.Id, result.Battle.Id);
        Assert.Empty(result.Battle.Red);
        Assert.Equal(Bob, Assert.Single(result.Battle.Blue));
        Assert.Null(_service.GetBattleIdOf(Alice.Id));
        Assert.Equal(battle.Id, _service.GetBattleIdOf(Bob.Id));
        Assert.Empty(_service.TryGet(battle.Id)!.Red);
        Assert.Equal(1, _service.Count); // the battle itself stays until swept
    }

    [Fact]
    public void Leave_WhenNotInABattle_ReturnsNull()
    {
        CreateBattle();

        Assert.Null(_service.Leave(Alice.Id));
    }

    [Fact]
    public void Leave_Twice_ReturnsNullTheSecondTime()
    {
        var battle = CreateBattle();
        _service.Join(Alice, battle.Id, Team.Red);

        Assert.NotNull(_service.Leave(Alice.Id));
        Assert.Null(_service.Leave(Alice.Id));
    }

    [Fact]
    public void RemovePlayer_OnDisconnect_BehavesLikeLeave()
    {
        var battle = CreateBattle();
        _service.Join(Alice, battle.Id, Team.Red);
        _service.Join(Bob, battle.Id, Team.Blue);

        var result = _service.RemovePlayer(Alice.Id);

        Assert.NotNull(result);
        Assert.Equal(battle.Id, result!.BattleId);
        Assert.Empty(result.Battle.Red);
        Assert.Equal(Bob, Assert.Single(result.Battle.Blue));
        Assert.Null(_service.GetBattleIdOf(Alice.Id));
        Assert.Null(_service.RemovePlayer(Alice.Id));
        Assert.Null(_service.RemovePlayer("ghost"));
    }

    // ── sweeping ─────────────────────────────────────────────────────────────────

    [Fact]
    public void RemoveEmptyOlderThan_ReportsBattlesThatStayedEmptyForTheTtl()
    {
        var battle = CreateBattle();
        var createdAt = _clock.UtcNow;
        var ttl = TimeSpan.FromSeconds(EmptyTtlSeconds);

        var tooEarly = _service.RemoveEmptyOlderThan(ttl, createdAt.AddSeconds(EmptyTtlSeconds - 1));
        Assert.Empty(tooEarly);
        Assert.Equal(1, _service.Count);

        var removed = _service.RemoveEmptyOlderThan(ttl, createdAt.AddSeconds(EmptyTtlSeconds));
        Assert.Equal(battle.Id, Assert.Single(removed));
        Assert.Equal(0, _service.Count);
        Assert.Empty(_service.Snapshot());
        Assert.Null(_service.TryGet(battle.Id));
    }

    [Fact]
    public void RemoveExpired_UsesTheConfiguredTtlAndTheServiceClock()
    {
        var battle = CreateBattle();
        Assert.Equal(TimeSpan.FromSeconds(EmptyTtlSeconds), _service.EmptyTtl);

        _clock.AdvanceSeconds(EmptyTtlSeconds - 1);
        Assert.Empty(_service.RemoveExpired());

        _clock.AdvanceSeconds(1);
        var removed = _service.RemoveExpired();

        Assert.Equal(battle.Id, Assert.Single(removed));
        Assert.Equal(0, _service.Count);
    }

    [Fact]
    public void RemoveExpired_NeverRemovesOccupiedBattles()
    {
        var battle = CreateBattle();
        _service.Join(Alice, battle.Id, Team.Red);

        _clock.Advance(TimeSpan.FromHours(3));

        Assert.Empty(_service.RemoveExpired());
        Assert.Equal(1, _service.Count);
        Assert.Equal(battle.Id, _service.GetBattleIdOf(Alice.Id));
    }

    [Fact]
    public void RemoveExpired_CountsFromTheMomentTheLastPlayerLeft()
    {
        var battle = CreateBattle();
        _service.Join(Alice, battle.Id, Team.Red);
        _clock.Advance(TimeSpan.FromHours(1));
        _service.Leave(Alice.Id);

        _clock.AdvanceSeconds(EmptyTtlSeconds - 1);
        Assert.Empty(_service.RemoveExpired());

        _clock.AdvanceSeconds(1);
        Assert.Equal(battle.Id, Assert.Single(_service.RemoveExpired()));
    }

    [Fact]
    public void RemoveExpired_CountsFromTheDisconnectThatEmptiedTheBattle()
    {
        var battle = CreateBattle();
        _service.Join(Alice, battle.Id, Team.Blue);
        _clock.AdvanceSeconds(EmptyTtlSeconds * 5);
        _service.RemovePlayer(Alice.Id);

        _clock.AdvanceSeconds(EmptyTtlSeconds - 1);
        Assert.Empty(_service.RemoveExpired());

        _clock.AdvanceSeconds(1);
        Assert.Equal(battle.Id, Assert.Single(_service.RemoveExpired()));
    }

    [Fact]
    public void Join_AnotherBattle_StartsTheEmptyClockOfTheAbandonedBattle()
    {
        var first = CreateBattle();
        var second = CreateBattle();
        _service.Join(Alice, first.Id, Team.Red);
        _clock.AdvanceSeconds(60);
        _service.Join(Alice, second.Id, Team.Red);

        _clock.AdvanceSeconds(EmptyTtlSeconds - 1);
        Assert.Empty(_service.RemoveExpired());

        _clock.AdvanceSeconds(1);
        var removed = _service.RemoveExpired();

        Assert.Equal(first.Id, Assert.Single(removed));
        Assert.NotNull(_service.TryGet(second.Id));
        Assert.Equal(second.Id, _service.GetBattleIdOf(Alice.Id));
    }

    [Fact]
    public void RejoiningAnEmptyBattle_StopsItsEmptyClock()
    {
        var battle = CreateBattle();
        _clock.AdvanceSeconds(EmptyTtlSeconds - 1);
        _service.Join(Alice, battle.Id, Team.Red);
        _clock.AdvanceSeconds(EmptyTtlSeconds * 2);

        Assert.Empty(_service.RemoveExpired());
        Assert.Equal(1, _service.Count);
    }

    [Fact]
    public void Remove_ForceRemovesTheBattleAndDetachesItsPlayers()
    {
        var battle = CreateBattle();
        _service.Join(Alice, battle.Id, Team.Red);
        _service.Join(Bob, battle.Id, Team.Blue);

        Assert.True(_service.Remove(battle.Id));

        Assert.Equal(0, _service.Count);
        Assert.Null(_service.TryGet(battle.Id));
        Assert.Null(_service.GetBattleIdOf(Alice.Id));
        Assert.Null(_service.GetBattleIdOf(Bob.Id));
        Assert.Null(_service.Leave(Alice.Id));
        Assert.False(_service.Remove(battle.Id));
    }

    // ── snapshot / parsing ───────────────────────────────────────────────────────

    [Fact]
    public void Snapshot_OrdersBattlesByCreationTimeOldestFirst()
    {
        var first = CreateBattle();
        _clock.AdvanceSeconds(1);
        var second = CreateBattle();
        _clock.AdvanceSeconds(1);
        var third = CreateBattle();

        var ids = _service.Snapshot().Select(b => b.Id).ToArray();

        Assert.Equal(new[] { first.Id, second.Id, third.Id }, ids);
    }

    [Fact]
    public void Snapshot_ReflectsTeamMembership()
    {
        var battle = CreateBattle();
        _service.Join(Alice, battle.Id, Team.Red);

        var listed = Assert.Single(_service.Snapshot());

        Assert.Equal(Alice, Assert.Single(listed.Red));
        Assert.Empty(listed.Blue);
    }

    [Fact]
    public void TryGet_WithNullOrUnknownId_ReturnsNull()
    {
        CreateBattle();

        Assert.Null(_service.TryGet(null));
        Assert.Null(_service.TryGet("does-not-exist"));
    }

    [Theory]
    [InlineData("DM", BattleMode.DM)]
    [InlineData("tdm", BattleMode.TDM)]
    [InlineData(" CTF ", BattleMode.CTF)]
    [InlineData("Cp", BattleMode.CP)]
    public void TryParseMode_AcceptsTheFourModesCaseInsensitively(string raw, BattleMode expected)
    {
        Assert.True(BattleService.TryParseMode(raw, out var mode));
        Assert.Equal(expected, mode);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("0")]
    [InlineData("3")]
    [InlineData("-1")]
    [InlineData("Deathmatch")]
    public void TryParseMode_RejectsUnknownAndNumericValues(string? raw)
    {
        Assert.False(BattleService.TryParseMode(raw, out _));
    }

    [Fact]
    public void EmptyTtl_NeverGoesNegative()
    {
        var service = new BattleService(TestMaps.Catalog(), new BattlesOptions { EmptyTtlSeconds = -5 }, _clock);

        Assert.Equal(TimeSpan.Zero, service.EmptyTtl);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private BattleDto CreateBattle(string mapId = "polygon_summer", string mode = "TDM", int maxPlayers = 8, string host = HostId)
    {
        // Autobalance off: these tests fill one team on purpose to reach its capacity, which the reference's default
        // autobalance (on, CreateBattleForm.as:453) would refuse. Its own rule is tested in BattleCreationTests.
        var result = _service.Create(host, new CreateBattleRequest(mapId, mode, maxPlayers, null, null, AutoBalance: false));
        Assert.True(result.IsSuccess, result.ErrorCode);
        return result.Battle!;
    }
}
