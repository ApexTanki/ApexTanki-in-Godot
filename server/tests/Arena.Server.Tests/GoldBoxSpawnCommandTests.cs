using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// <see cref="GoldBoxService.SpawnGold"/> on a fake clock (docs/CHAT_COMMANDS_SPEC.md §3.5): the reference's
/// <c>/spawngold N</c> — N × <c>spawnGoldBonus(true)</c> (BattlefieldChatModel.java:190-195, BonusesSpawnService.java:199-217)
/// — a free region (picked at random in the service; these tests' fixed random 0 takes them in map order), the fund's "soon"
/// line with no player, source <c>command</c>, the 28 s drop, the free-region cap, and the fund accumulator left alone.
/// </summary>
public sealed class GoldBoxSpawnCommandTests
{
    private const string BattleId = "b-gold-cmd";

    private readonly FakeTimeProvider _clock = new();
    private double _random;
    private readonly GoldBoxService _gold;

    public GoldBoxSpawnCommandTests()
    {
        _gold = new GoldBoxService(TestMaps.BonusRegions(), _clock, () => _random);
    }

    [Fact]
    public void SpawnGold_One_AnnouncesOnePendingGold_WithTheSoonLineAndNoPlayer_SourceCommand()
    {
        var battle = Battle(BattleMode.TDM);

        Assert.Equal(1, _gold.SpawnGold(battle, 1));

        var announced = Assert.Single(_gold.TakeEvents());
        Assert.Equal((BattleId, MessageTypes.BattleGoldAnnounced), (announced.BattleId, announced.MessageType));
        Assert.Equal(BattleNoticeKinds.GoldSoon, announced.NoticeKind);
        Assert.Null(announced.NoticePlayerId);
        Assert.Null(announced.NoticePlayerName);
        Assert.Null(announced.CreditPlayerId);
        var payload = Assert.IsType<GoldAnnouncedPayload>(announced.Payload);
        Assert.Equal(("gold_0", TestMaps.LowGoldRegionIndex, GoldBoxService.AnnounceToDropMs, GoldSources.Command),
            (payload.BonusId, payload.RegionIndex, payload.DropInMs, payload.Source));
        Assert.Null(payload.PlayerId);
        Assert.Single(_gold.Snapshot(BattleId)!.Pending);

        // …and it drops 28 s later like any gold.
        _clock.AdvanceMilliseconds(GoldBoxService.AnnounceToDropMs);
        _gold.Tick([battle]);
        var spawned = Assert.Single(_gold.TakeEvents());
        Assert.Equal(MessageTypes.BattleBonusSpawned, spawned.MessageType);
        Assert.Equal("gold_0", Assert.IsType<BonusSpawnedPayload>(spawned.Payload).BonusId);
    }

    [Fact]
    public void SpawnGold_TakesTheRegionsFirstFreeInMapOrder_AndStopsAtTheFreeCount()
    {
        var battle = Battle(BattleMode.DM);

        Assert.Equal(2, _gold.SpawnGold(battle, 99));

        var regions = _gold.TakeEvents().Select(e => Assert.IsType<GoldAnnouncedPayload>(e.Payload).RegionIndex).ToArray();
        Assert.Equal([TestMaps.LowGoldRegionIndex, TestMaps.HighGoldRegionIndex], regions);
        // Every gold region is in use now: another command announces nothing.
        Assert.Equal(0, _gold.SpawnGold(battle, 1));
        Assert.Empty(_gold.TakeEvents());
    }

    [Fact]
    public void SpawnGold_AfterAPartialUse_TakesOnlyTheRemainingFreeRegion()
    {
        var battle = Battle(BattleMode.TDM);
        Assert.Equal(1, _gold.SpawnGold(battle, 1));
        _gold.TakeEvents();

        Assert.Equal(1, _gold.SpawnGold(battle, 5));

        var payload = Assert.IsType<GoldAnnouncedPayload>(Assert.Single(_gold.TakeEvents()).Payload);
        Assert.Equal(TestMaps.HighGoldRegionIndex, payload.RegionIndex);
    }

    [Fact]
    public void SpawnGold_IsZero_OnAMapWithoutGoldRegions_WithoutBonuses_OrForANonPositiveCount()
    {
        Assert.Equal(0, _gold.SpawnGold(Battle(BattleMode.TDM, TestMaps.NoGoldMap), 3));
        Assert.Equal(0, _gold.SpawnGold(Battle(BattleMode.TDM) with { ProBattle = true, Bonuses = false }, 3));
        Assert.Equal(0, _gold.SpawnGold(Battle(BattleMode.TDM), 0));
        Assert.Equal(0, _gold.SpawnGold(Battle(BattleMode.TDM), -4));
        Assert.Empty(_gold.TakeEvents());
        Assert.Null(_gold.Snapshot(BattleId));
    }

    [Fact]
    public void SpawnGold_LeavesTheFundAccumulatorUntouched()
    {
        // As GoldBoxServiceTests.Fund_FirstGoldOfATeamBattle…: Math.random() = 0 → the first threshold is 700 / 5 = 140.
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        Assert.Equal(1, _gold.SpawnGold(battle, 1));
        _gold.TakeEvents();

        _gold.ApplyFund(battle, 139);
        Assert.Empty(_gold.TakeEvents());
        _gold.ApplyFund(battle, 140);

        var announced = Assert.Single(_gold.TakeEvents());
        var payload = Assert.IsType<GoldAnnouncedPayload>(announced.Payload);
        Assert.Equal((GoldSources.Fund, TestMaps.HighGoldRegionIndex), (payload.Source, payload.RegionIndex));
    }

    [Fact]
    public void SpawnGold_IsCancelledByTheRoundFinish_LikeEveryAnnouncedGold()
    {
        var battle = Battle(BattleMode.TDM);
        Assert.Equal(2, _gold.SpawnGold(battle, 2));
        _gold.TakeEvents();

        _gold.FinishRound(BattleId);

        var removed = _gold.TakeEvents();
        Assert.Equal(2, removed.Length);
        Assert.All(removed, e => Assert.Equal(BonusRemovedReasons.Finish, Assert.IsType<BonusRemovedPayload>(e.Payload).Reason));
        Assert.Equal(1, _gold.SpawnGold(battle, 1)); // the regions are free again
    }

    private static BattleDto Battle(BattleMode mode, string mapId = TestMaps.Default)
        => new(BattleId, mapId, "Test", mode, 8, "host", DateTime.UtcNow,
            [new PlayerRefDto("p1", "One")], [new PlayerRefDto("p2", "Two")]);
}
