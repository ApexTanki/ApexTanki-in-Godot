using System.Collections.Immutable;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Garage;
using Arena.Server.Garage.Containers;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Opening containers (docs/GARAGE_SPEC.md §10) on a private SQLite file: the starter grant, the 2018 roll of 2026-10-09 (a prize
/// by weight, then an unowned paint or skin of its pool), every kind of prize, the grants and the
/// decrement in one transaction, the refusals that write nothing, request-id idempotency (also under concurrency) and the pending /
/// acknowledge replay. The scripted rolls run on tiny tables; the real list is checked in <c>ContainerCatalogTests</c>.
/// </summary>
public sealed class ContainerServiceTests : IAsyncLifetime
{
    private const string Container = ContainerCatalog.DefaultContainerId;

    private readonly FakeTimeProvider _clock = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(60));
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-container-tests-{Guid.NewGuid():N}.db");
    private readonly GarageCatalog _garage = new();

    private SqliteDatabase _database = null!;
    private PlayerRepository _players = null!;
    private GarageRepository _repository = null!;
    private ContainerCatalog _catalog = null!;

    private CancellationToken Ct => _timeout.Token;

    public async Task InitializeAsync()
    {
        _database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await _database.InitializeAsync(Ct);
        _players = new PlayerRepository(_database, _clock);
        _repository = new GarageRepository(_database, _clock);
        _catalog = new ContainerCatalog(_garage);
    }

    public Task DisposeAsync()
    {
        CleanupDatabaseFiles();
        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── starter grant ────────────────────────────────────────────────────────────

    [Fact]
    public async Task StarterGrant_GivesFiveContainersExactlyOnce()
    {
        var playerId = await CreatePlayerAsync();

        var first = await _repository.GetStateAsync(playerId, Ct);
        Assert.Equal(5, first.Containers[Container]);

        // Registration and every later garage access run the same idempotent grant.
        await _repository.EnsureDefaultLoadoutAsync(playerId, Ct);
        var again = await _repository.GetStateAsync(playerId, Ct);
        Assert.Equal(5, again.Containers[Container]);

        var service = Service(new SeededContainerRandom(1));
        for (var i = 0; i < 5; i++)
        {
            AssertOk(await service.OpenAsync(playerId, Container, 1, $"starter-{i}", Ct));
        }

        // All five opened: the zero stack disappears from the state and is never granted again.
        var empty = await _repository.GetStateAsync(playerId, Ct);
        Assert.False(empty.Containers.ContainsKey(Container));
        await _repository.EnsureDefaultLoadoutAsync(playerId, Ct);
        Assert.False((await _repository.GetStateAsync(playerId, Ct)).Containers.ContainsKey(Container));
    }

    // ── roll ─────────────────────────────────────────────────────────────────────

    [Fact]
    public void Roll_PicksThePrizeByWeight_InTableOrder()
    {
        var none = new HashSet<string>();

        // Tiny table: crystals (1) / nitro (1) / paints red, white, black (2); total 4, value = d × 4.
        Assert.Equal("crystals", Roll([0.0], [0], none).Prize.Id);
        Assert.Equal("crystals", Roll([0.2499], [0], none).Prize.Id);
        Assert.Equal("nitro", Roll([0.25], [0], none).Prize.Id);
        var paint = Roll([0.5], [2], none);
        Assert.Equal(("paints", "black"), (paint.Prize.Id, paint.PoolItemId));
        Assert.Equal("paints", Roll([0.9999], [0], none).Prize.Id);
    }

    [Fact]
    public void Roll_SkipsThePaintsAndSkinsThePlayerOwns()
    {
        // paints = red, white, black; red and white owned → only black is receivable, so Next(1) is the one draw.
        HashSet<string> owned = ["red", "white"];
        Assert.Equal("black", Roll([0.5], [0], owned).PoolItemId);

        // Only red owned → the receivable ones are white, black.
        Assert.Equal("black", Roll([0.5], [1], ["red"]).PoolItemId);

        // A skin pool looks at the skins, not at the garage items.
        var skins = Service(new ScriptedRandom([0.5], [0]), Skins()).Roll(new HashSet<string> { "hornet_xt" }, new HashSet<string> { "hornet_xt" });
        Assert.Equal("railgun_xt", skins.PoolItemId);
    }

    [Fact]
    public void Roll_LeavesAPrizeOut_WhileThePlayerOwnsItsWholePool()
    {
        HashSet<string> ownsAll = ["red", "white", "black"];

        // Only crystals (1) and nitro (1) are left: total 2, so d = 0.9999 is nitro and no pool draw is made.
        var roll = Roll([0.9999], [], ownsAll);

        Assert.Equal(("nitro", null), (roll.Prize.Id, roll.PoolItemId));
    }

    [Fact]
    public void Roll_DrawsOneDoubleForAFixedPrize_AndOneDoublePlusOneIntForAPoolPrize()
    {
        // ScriptedRandom fails on an unplanned draw, so a roll that drew more (or less) would not get here.
        Roll([0.0], [], new HashSet<string>());
        Roll([0.5], [0], new HashSet<string>());
    }

    [Fact]
    public void Roll_WithASeededSource_MatchesTheWeights_AndEveryPoolItemCanDrop()
    {
        var service = Service(new SeededContainerRandom(20261009), _catalog);
        var none = new HashSet<string>();
        const int Rolls = 200_000;
        var byPrize = _catalog.Prizes.ToDictionary(prize => prize.Id, _ => 0);
        var seen = new HashSet<string>();
        for (var i = 0; i < Rolls; i++)
        {
            var roll = service.Roll(none, none);
            byPrize[roll.Prize.Id]++;
            if (roll.PoolItemId is not null)
            {
                Assert.Contains(roll.PoolItemId, roll.Prize.PoolIds);
                seen.Add(roll.PoolItemId);
            }
        }

        var total = _catalog.Prizes.Sum(prize => prize.Weight);
        foreach (var prize in _catalog.Prizes)
        {
            var expected = prize.Weight / total;
            Assert.InRange(byPrize[prize.Id] / (double)Rolls, expected - 0.004, expected + 0.004);
        }

        // Every paint and skin of every pool can be dropped.
        Assert.Equal(_catalog.Prizes.Where(prize => prize.IsPool).Sum(prize => prize.PoolIds.Length), seen.Count);

        // The same seed gives the same sequence (deterministic tests and tools).
        var a = Service(new SeededContainerRandom(7), _catalog);
        var b = Service(new SeededContainerRandom(7), _catalog);
        for (var i = 0; i < 100; i++)
        {
            Assert.Equal(a.Roll(none, none), b.Roll(none, none));
        }
    }

    // ── open: grants ─────────────────────────────────────────────────────────────

    [Fact]
    public async Task Open_GrantsEveryRewardAndSpendsTheContainers_InOneResult()
    {
        var playerId = await CreatePlayerAsync();
        var crystalsBefore = (await _players.GetByIdAsync(playerId, Ct))!.Crystals;

        var response = AssertOk(await Service(new SeededContainerRandom(3)).OpenAsync(playerId, Container, 5, "open-five", Ct));

        Assert.False(response.Replayed);
        Assert.Equal(5, response.Opening.Rewards.Count);
        Assert.Equal("open-five", response.Opening.RequestId);
        Assert.Equal(Container, response.Opening.ContainerId);
        Assert.Equal(5, response.Opening.Count);
        Assert.Equal(_clock.UtcNow, response.Opening.CreatedAtUtc);
        Assert.False(response.Garage.Containers.ContainsKey(Container)); // 5 - 5 = 0

        var expectedCrystals = (long)crystalsBefore;
        foreach (var reward in response.Opening.Rewards)
        {
            Assert.Contains(reward.Kind, new[] { "crystals", "supply", "supply_set", "premium", "paint", "skin" });
            Assert.Contains(reward.Rarity, _catalog.Prizes.Select(prize => prize.WireRarity));
            Assert.Equal(0, reward.CompensationCrystals);
            if (reward.Kind == ContainerRewardKinds.Crystals)
            {
                expectedCrystals += reward.Count;
            }

            if (reward.Kind == ContainerRewardKinds.Paint)
            {
                Assert.Equal(reward.ItemId, reward.SourceItemId);
                Assert.Contains(response.Garage.Items, i => i.ItemId == reward.ItemId && i.Modification == 0);
            }
        }

        Assert.Equal(expectedCrystals, response.Player.Crystals);

        // The response is the stored truth: a fresh read agrees with it.
        Assert.Equal(expectedCrystals, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    [Fact]
    public async Task Open_CrystalsAreAddedOnce_AndDescribedByTheirAmount()
    {
        var playerId = await CreatePlayerAsync();
        var crystalsBefore = (await _players.GetByIdAsync(playerId, Ct))!.Crystals;

        // d = 0.0 → the first prize (crystals 3 500), three times.
        var response = AssertOk(await Service(new ScriptedRandom([0.0, 0.0, 0.0, 0.0, 0.0], []), Tiny()).OpenAsync(playerId, Container, 5, "gems", Ct));

        Assert.Equal(5, response.Opening.Rewards.Count);
        Assert.All(response.Opening.Rewards, r => Assert.Equal((ContainerRewardKinds.Crystals, "crystals", 3_500, 0, 0), (r.Kind, r.ItemId, r.Count, r.Rarity, r.CompensationCrystals)));
        Assert.Equal("3 500 crystals", response.Opening.Rewards[0].Name.En);
        Assert.Equal(crystalsBefore + (5 * 3_500), response.Player.Crystals);
    }

    [Fact]
    public async Task Open_ASupplyIsAddedToTheStack_AsTheNamedAmount()
    {
        var playerId = await CreatePlayerAsync();

        // d = 0.25 → the second prize of the tiny table, 125 Nitro.
        var response = AssertOk(await Service(new ScriptedRandom([0.25], []), Tiny()).OpenAsync(playerId, Container, 1, "nitro", Ct));

        var reward = Assert.Single(response.Opening.Rewards);
        Assert.Equal((ContainerRewardKinds.Supply, "nitro", "nitro", 125), (reward.Kind, reward.ItemId, reward.SourceItemId, reward.Count));
        Assert.Equal("125 × Nitro", reward.Name.En);
        Assert.Equal(125, response.Garage.Supplies["nitro"]);
    }

    [Fact]
    public async Task Open_EveryPrizeOfTheDefaultTable_CanBeGranted()
    {
        // One opening per prize of the real table, walked by cumulative weight, on one player: the whole list grants without an error.
        var playerId = await CreatePlayerAsync();
        await WriteAsync(playerId, (tx, ct) => tx.AddContainersAsync(Container, 99, ct));
        var total = _catalog.Prizes.Sum(prize => prize.Weight);
        var cumulative = 0.0;
        var doubles = new List<double>();
        var ints = new List<int>();
        foreach (var prize in _catalog.Prizes)
        {
            doubles.Add((cumulative + (prize.Weight / 2)) / total);
            cumulative += prize.Weight;
            if (prize.IsPool)
            {
                ints.Add(0);
            }
        }

        var service = Service(new ScriptedRandom(doubles, ints));
        var rewards = new List<ContainerRewardDto>();
        for (var i = 0; i < doubles.Count; i++)
        {
            rewards.AddRange(AssertOk(await service.OpenAsync(playerId, Container, 1, $"all-{i}", Ct)).Opening.Rewards);
        }

        Assert.Equal(
            ["crystals", "crystals", "supply", "supply", "supply", "supply", "supply", "supply_set", "premium", "premium", "supply",
             "paint", "paint", "paint", "paint", "paint", "paint", "paint", "paint", "skin"],
            rewards.Select(r => r.Kind).ToArray());

        var state = await _repository.GetStateAsync(playerId, Ct);
        Assert.Equal(125 + 100, state.Supplies["repair_kit"]);      // 125 + the 100 of every supply
        Assert.Equal(125 + 100, state.Supplies["double_armor"]);
        Assert.Equal(125 + 100, state.Supplies["double_damage"]);
        Assert.Equal(125 + 100, state.Supplies["nitro"]);
        Assert.Equal(125 + 100, state.Supplies["mine"]);
        Assert.Equal(5, state.Supplies["gold"]);
        Assert.Equal(["hornet"], state.Skins.Owned.Select(skin => skin[..skin.IndexOf('_')]).ToArray());
    }

    [Fact]
    public async Task Open_PremiumDaysAreAddedAndStack()
    {
        var playerId = await CreatePlayerAsync();
        Assert.Null(await ReadAsync(playerId, (tx, ct) => tx.GetPremiumUntilAsync(ct)));

        // The last prize of the table is premium: 2 days, then 4 days on top of them.
        var service = Service(new ScriptedRandom([0.0, 0.0], []), PremiumOnly());
        var first = AssertOk(await service.OpenAsync(playerId, Container, 1, "p-two", Ct)).Opening.Rewards.Single();
        Assert.Equal((ContainerRewardKinds.Premium, "premium", 2), (first.Kind, first.ItemId, first.Count));
        Assert.Equal("2 days of Premium", first.Name.En);
        Assert.Equal(_clock.UtcNow.AddDays(2), await ReadAsync(playerId, (tx, ct) => tx.GetPremiumUntilAsync(ct)));

        AssertOk(await new ContainerService(PremiumOnly(4), _repository, new ScriptedRandom([0.0], []), _clock).OpenAsync(playerId, Container, 1, "p-four", Ct));
        Assert.Equal(_clock.UtcNow.AddDays(6), await ReadAsync(playerId, (tx, ct) => tx.GetPremiumUntilAsync(ct)));

        // Once it has run out, a new grant starts from now.
        _clock.Advance(TimeSpan.FromDays(30));
        AssertOk(await new ContainerService(PremiumOnly(), _repository, new ScriptedRandom([0.0], []), _clock).OpenAsync(playerId, Container, 1, "p-late", Ct));
        Assert.Equal(_clock.UtcNow.AddDays(2), await ReadAsync(playerId, (tx, ct) => tx.GetPremiumUntilAsync(ct)));
    }

    [Fact]
    public async Task Open_APaintRewardIsOwnedAtM0_ButNeverEquipped()
    {
        var playerId = await CreatePlayerAsync();
        var crystalsBefore = (await _players.GetByIdAsync(playerId, Ct))!.Crystals;

        // paints, third paint = black.
        var response = AssertOk(await Service(new ScriptedRandom([0.5], [2]), Tiny()).OpenAsync(playerId, Container, 1, "paint", Ct));

        var reward = Assert.Single(response.Opening.Rewards);
        Assert.Equal((ContainerRewardKinds.Paint, "black", "black", 1, 1, 0), (reward.Kind, reward.ItemId, reward.SourceItemId, reward.Count, reward.Rarity, reward.CompensationCrystals));
        Assert.Equal("Black", reward.Name.En);
        Assert.Contains(response.Garage.Items, i => i.ItemId == "black" && i.Modification == 0);
        Assert.Equal("green", response.Garage.Equipped.PaintId);
        Assert.Equal(crystalsBefore, response.Player.Crystals);
    }

    [Fact]
    public async Task Open_TheUncommonPaintPrizeOfTheDefaultTable_GrantsAPaintOfThatPool_AtTheUncommonRarity()
    {
        // Since 2026-10-25 the owner's six rarity pools are the paint prizes; Jade (a garage paint) is uncommon.
        var playerId = await CreatePlayerAsync();
        var garagePaints = _catalog.Prizes.Single(prize => prize.Id == "paint_uncommon");
        // The pool roll picks among the paints the player does not own yet (a new player owns green).
        var owned = (await _repository.GetStateAsync(playerId, Ct)).Items.Select(i => i.ItemId).ToHashSet(StringComparer.Ordinal);
        var jade = garagePaints.PoolIds.Where(id => !owned.Contains(id)).ToList().IndexOf("jade");
        Assert.True(jade >= 0);
        var d = (_catalog.Prizes.TakeWhile(prize => prize.Id != "paint_uncommon").Sum(prize => prize.Weight) + 0.01) / _catalog.Prizes.Sum(prize => prize.Weight);

        var response = AssertOk(await Service(new ScriptedRandom([d], [jade])).OpenAsync(playerId, Container, 1, "garage-paint", Ct));

        var reward = Assert.Single(response.Opening.Rewards);
        Assert.Equal((ContainerRewardKinds.Paint, "jade", 1, 0), (reward.Kind, reward.ItemId, reward.Rarity, reward.CompensationCrystals));
        Assert.Contains(response.Garage.Items, i => i.ItemId == "jade" && i.Modification == 0);
        Assert.True(_garage.TryGet("jade", out var paint) && paint.Purchasable);
    }

    [Fact]
    public async Task Open_AnXtSkinIsOwnedButNotMounted()
    {
        var playerId = await CreatePlayerAsync();

        var response = AssertOk(await Service(new ScriptedRandom([0.5], [0]), Skins()).OpenAsync(playerId, Container, 1, "skin", Ct));

        var reward = Assert.Single(response.Opening.Rewards);
        Assert.Equal((ContainerRewardKinds.Skin, "hornet_xt", "hornet", 1, 5), (reward.Kind, reward.ItemId, reward.SourceItemId, reward.Count, reward.Rarity));
        Assert.Contains("hornet_xt", response.Garage.Skins.Owned);
        Assert.False(response.Garage.Skins.Mounted.ContainsKey("hornet"));
    }

    [Fact]
    public async Task Open_AnItemIsNeverGivenTwice_TheNextOpeningFallsBackToTheOtherPrizes()
    {
        // crystals (1) + a pool of the single paint white (1): the first d = 0.9 lands in the pool, then the pool is owned and
        // the four others can only be crystals, whatever d is.
        var catalog = new ContainerCatalog(_garage,
        [
            new ContainerPrize("crystals", ContainerPrizeKind.Crystals, 1.0, 0, 100, null, [], new LocalizedTextDto("100 crystals", "100 кристаллов")),
            new ContainerPrize("white", ContainerPrizeKind.PaintPool, 1.0, 1, 0, null, ["white"], new LocalizedTextDto("A paint", "Краска")),
        ]);
        var playerId = await CreatePlayerAsync();
        var crystalsBefore = (await _players.GetByIdAsync(playerId, Ct))!.Crystals;

        var service = new ContainerService(catalog, _repository, new ScriptedRandom([0.9, 0.9, 0.9, 0.9, 0.9], [0]), _clock);
        var response = AssertOk(await service.OpenAsync(playerId, Container, 5, "once", Ct));

        Assert.Equal(["paint", "crystals", "crystals", "crystals", "crystals"], response.Opening.Rewards.Select(r => r.Kind).ToArray());
        Assert.Equal(crystalsBefore + 400, response.Player.Crystals);
        Assert.Single(response.Garage.Items, i => i.ItemId == "white");
    }

    [Fact]
    public async Task Open_AnOwnedPaint_IsSkippedWhileThePoolHasOthers()
    {
        // Ownership is asked of the garage items: an owned red is skipped for a pool that still has white and black.
        var playerId = await CreatePlayerAsync();
        await WriteAsync(playerId, (tx, ct) => tx.UpsertItemAsync("red", 0, ct));

        var response = AssertOk(await Service(new ScriptedRandom([0.5], [0]), Tiny()).OpenAsync(playerId, Container, 1, "owned-red", Ct));

        Assert.Equal("white", Assert.Single(response.Opening.Rewards).ItemId); // receivable = white, black: index 0
    }

    // ── open: refusals ───────────────────────────────────────────────────────────

    [Theory]
    [InlineData(0)]
    [InlineData(2)]
    [InlineData(10)]
    [InlineData(16)]
    [InlineData(-1)]
    [InlineData(null)]
    public async Task Open_ACountOutside1_5_15_IsInvalidQuantity(int? count)
    {
        var playerId = await CreatePlayerAsync();
        AssertFail(await Service(new SeededContainerRandom(1)).OpenAsync(playerId, Container, count, "count", Ct), ErrorCodes.InvalidQuantity);
        Assert.Equal(5, (await _repository.GetStateAsync(playerId, Ct)).Containers[Container]);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("has space")]
    [InlineData("semi;colon")]
    [InlineData("ünïcode")]
    public async Task Open_AMalformedRequestId_IsInvalidPayload(string? requestId)
    {
        var playerId = await CreatePlayerAsync();
        AssertFail(await Service(new SeededContainerRandom(1)).OpenAsync(playerId, Container, 1, requestId, Ct), ErrorCodes.InvalidPayload);
    }

    [Fact]
    public async Task Open_RequestIdLengthIsCapped()
    {
        var playerId = await CreatePlayerAsync();
        var service = Service(new SeededContainerRandom(1));
        AssertFail(await service.OpenAsync(playerId, Container, 1, new string('a', 65), Ct), ErrorCodes.InvalidPayload);
        AssertOk(await service.OpenAsync(playerId, Container, 1, new string('a', 64), Ct));
        AssertOk(await service.OpenAsync(playerId, Container, 1, Guid.NewGuid().ToString(), Ct));
    }

    [Fact]
    public async Task Open_UnknownOrMissingContainer_IsRefused()
    {
        var playerId = await CreatePlayerAsync();
        var service = Service(new SeededContainerRandom(1));
        AssertFail(await service.OpenAsync(playerId, "container_1", 1, "weekly", Ct), ErrorCodes.ItemNotFound);
        AssertFail(await service.OpenAsync(playerId, null, 1, "none", Ct), ErrorCodes.InvalidPayload);
        AssertFail(await service.OpenAsync(playerId, "  ", 1, "blank", Ct), ErrorCodes.InvalidPayload);
    }

    [Fact]
    public async Task Open_MoreThanHeld_IsNotEnoughContainers_AndWritesNothing()
    {
        var playerId = await CreatePlayerAsync();
        var crystalsBefore = (await _players.GetByIdAsync(playerId, Ct))!.Crystals;

        AssertFail(await Service(new SeededContainerRandom(1)).OpenAsync(playerId, Container, 15, "too-many", Ct), ErrorCodes.NotEnoughContainers);

        var state = await _repository.GetStateAsync(playerId, Ct);
        Assert.Equal(5, state.Containers[Container]);
        Assert.Empty(state.Supplies);
        Assert.Equal(crystalsBefore, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        Assert.Empty((await Service(new SeededContainerRandom(1)).GetPendingAsync(playerId, Ct)).Openings);

        // Nothing was stored under that id: once enough are held, the same id opens normally.
        await WriteAsync(playerId, (tx, ct) => tx.AddContainersAsync(Container, 10, ct));
        Assert.False(AssertOk(await Service(new SeededContainerRandom(1)).OpenAsync(playerId, Container, 15, "too-many", Ct)).Replayed);
    }

    [Fact]
    public async Task Open_ForAPlayerWithoutARow_IsUnauthorized()
    {
        AssertFail(await Service(new SeededContainerRandom(1)).OpenAsync("no-such-player", Container, 1, "ghost", Ct), ErrorCodes.Unauthorized);
    }

    // ── idempotency ──────────────────────────────────────────────────────────────

    [Fact]
    public async Task Open_TheSameRequestIdTwice_ReplaysTheStoredOpening_AndGrantsNothingAgain()
    {
        var playerId = await CreatePlayerAsync();
        var service = Service(new SeededContainerRandom(11));

        var first = AssertOk(await service.OpenAsync(playerId, Container, 1, "retry-me", Ct));
        _clock.Advance(TimeSpan.FromSeconds(30));
        var second = AssertOk(await service.OpenAsync(playerId, Container, 1, "retry-me", Ct));

        Assert.False(first.Replayed);
        Assert.True(second.Replayed);
        Assert.Equal(Json(first.Opening), Json(second.Opening));
        Assert.Equal(4, second.Garage.Containers[Container]);
        Assert.Equal(first.Player.Crystals, second.Player.Crystals);
        Assert.Equal(Json(first.Garage), Json(second.Garage));
    }

    [Fact]
    public async Task Open_ReusingARequestIdForAnotherCount_IsRequestConflict()
    {
        var playerId = await CreatePlayerAsync();
        var service = Service(new SeededContainerRandom(5));
        AssertOk(await service.OpenAsync(playerId, Container, 1, "reuse", Ct));

        AssertFail(await service.OpenAsync(playerId, Container, 5, "reuse", Ct), ErrorCodes.RequestConflict);
        Assert.Equal(4, (await _repository.GetStateAsync(playerId, Ct)).Containers[Container]);
    }

    [Fact]
    public async Task Open_TwoConcurrentRequestsWithTheSameId_GrantOnce()
    {
        var playerId = await CreatePlayerAsync();
        await _repository.GetStateAsync(playerId, Ct); // starter grant first, so both requests race on the opening alone
        var service = Service(new SeededContainerRandom(99));

        var results = await Task.WhenAll(
            Task.Run(() => service.OpenAsync(playerId, Container, 5, "double-click", Ct)),
            Task.Run(() => service.OpenAsync(playerId, Container, 5, "double-click", Ct)));

        var responses = results.Select(AssertOk).ToArray();
        Assert.Single(responses, r => r.Replayed);
        Assert.Single(responses, r => !r.Replayed);
        Assert.Equal(Json(responses[0].Opening), Json(responses[1].Opening));
        Assert.False((await _repository.GetStateAsync(playerId, Ct)).Containers.ContainsKey(Container));
        Assert.Single((await service.GetPendingAsync(playerId, Ct)).Openings);
    }

    [Fact]
    public async Task Open_TwoConcurrentRequestsForTheSameContainers_OnlyOneCanSpendThem()
    {
        var playerId = await CreatePlayerAsync();
        await _repository.GetStateAsync(playerId, Ct);
        var service = Service(new SeededContainerRandom(4));

        var results = await Task.WhenAll(
            Task.Run(() => service.OpenAsync(playerId, Container, 5, "left", Ct)),
            Task.Run(() => service.OpenAsync(playerId, Container, 5, "right", Ct)));

        Assert.Single(results, r => r.IsSuccess);
        Assert.Single(results, r => r.ErrorCode == ErrorCodes.NotEnoughContainers);
        Assert.False((await _repository.GetStateAsync(playerId, Ct)).Containers.ContainsKey(Container));
    }

    // ── pending / ack ────────────────────────────────────────────────────────────

    [Fact]
    public async Task Pending_ListsUnacknowledgedOpeningsOldestFirst_UntilEachIsAcknowledged()
    {
        var playerId = await CreatePlayerAsync();
        var service = Service(new SeededContainerRandom(8));
        var a = AssertOk(await service.OpenAsync(playerId, Container, 1, "first", Ct));
        _clock.Advance(TimeSpan.FromSeconds(5));
        AssertOk(await service.OpenAsync(playerId, Container, 1, "second", Ct));

        var pending = (await service.GetPendingAsync(playerId, Ct)).Openings;
        Assert.Equal(["first", "second"], pending.Select(o => o.RequestId).ToArray());
        // The replayed reveal shows exactly what the opening granted.
        Assert.Equal(Json(a.Opening), Json(pending[0]));

        Assert.Null(await service.AcknowledgeAsync(playerId, "first", Ct));
        Assert.Null(await service.AcknowledgeAsync(playerId, "first", Ct)); // idempotent
        Assert.Null(await service.AcknowledgeAsync(playerId, "never-opened", Ct));
        Assert.Equal(ErrorCodes.InvalidPayload, await service.AcknowledgeAsync(playerId, "not valid!", Ct));
        Assert.Equal(["second"], (await service.GetPendingAsync(playerId, Ct)).Openings.Select(o => o.RequestId).ToArray());

        Assert.Null(await service.AcknowledgeAsync(playerId, "second", Ct));
        Assert.Empty((await service.GetPendingAsync(playerId, Ct)).Openings);

        // An acknowledged opening still answers a retried request with its stored result.
        Assert.True(AssertOk(await service.OpenAsync(playerId, Container, 1, "first", Ct)).Replayed);
    }

    [Fact]
    public async Task Pending_IsPerPlayer()
    {
        var alice = await CreatePlayerAsync();
        var bob = await CreatePlayerAsync();
        var service = Service(new SeededContainerRandom(2));
        AssertOk(await service.OpenAsync(alice, Container, 1, "same-id", Ct));
        AssertOk(await service.OpenAsync(bob, Container, 1, "same-id", Ct)); // request ids are scoped to the player

        Assert.Single((await service.GetPendingAsync(alice, Ct)).Openings);
        Assert.Single((await service.GetPendingAsync(bob, Ct)).Openings);
        Assert.Null(await service.AcknowledgeAsync(alice, "same-id", Ct));
        Assert.Empty((await service.GetPendingAsync(alice, Ct)).Openings);
        Assert.Single((await service.GetPendingAsync(bob, Ct)).Openings);
    }

    // ── grants from other sources ────────────────────────────────────────────────

    [Fact]
    public async Task Grant_AddsContainersUpToTheCap()
    {
        var playerId = await CreatePlayerAsync();
        var service = Service(new SeededContainerRandom(1));

        var outcome = await service.GrantAsync(playerId, Container, 3, Ct);
        Assert.True(outcome.IsSuccess);
        Assert.Equal(8, outcome.State!.Containers[Container]);

        Assert.Equal(ErrorCodes.ItemNotFound, (await service.GrantAsync(playerId, "container_1", 3, Ct)).ErrorCode);
        Assert.Equal(ErrorCodes.InvalidQuantity, (await service.GrantAsync(playerId, Container, 0, Ct)).ErrorCode);

        var capped = await service.GrantAsync(playerId, Container, ContainerCatalog.MaxContainerStack, Ct);
        Assert.Equal(ContainerCatalog.MaxContainerStack, capped.State!.Containers[Container]);
    }

    [Fact]
    public async Task Catalog_ListsTheContainerKindsBesideTheItems()
    {
        var options = new GarageOptions();
        var withContainers = new GarageService(_garage, _repository, options, _clock, _catalog).BuildCatalog();
        var definition = Assert.Single(withContainers.Containers);
        Assert.Equal(("container_0", "special"), (definition.Id, definition.Category));
        Assert.Equal(_garage.All.Length, withContainers.Items.Count); // every item of the catalog

        Assert.Empty(new GarageService(_garage, _repository, options, _clock).BuildCatalog().Containers);
        await Task.CompletedTask;
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>Plays back fixed <c>nextDouble</c> / <c>nextInt</c> values and fails on anything unplanned.</summary>
    private sealed class ScriptedRandom(IEnumerable<double> doubles, IEnumerable<int> ints) : IContainerRandom
    {
        private readonly Queue<double> _doubles = new(doubles);
        private readonly Queue<int> _ints = new(ints);

        public double NextDouble()
        {
            Assert.True(_doubles.Count > 0, "an unplanned nextDouble() was drawn");
            return _doubles.Dequeue();
        }

        public int Next(int maxExclusive)
        {
            Assert.True(_ints.Count > 0, $"an unplanned nextInt({maxExclusive}) was drawn");
            var value = _ints.Dequeue();
            Assert.InRange(value, 0, maxExclusive - 1);
            return value;
        }
    }

    private ContainerService Service(IContainerRandom random, ContainerCatalog? catalog = null) => new(catalog ?? _catalog, _repository, random, _clock);

    /// <summary>A small table for the scripted rolls: crystals 3 500 (1), 125 Nitro (1), paints red / white / black (2); total 4.</summary>
    private ContainerCatalog Tiny() => new(_garage,
    [
        new ContainerPrize("crystals", ContainerPrizeKind.Crystals, 1.0, 0, 3_500, null, [], new LocalizedTextDto("3 500 crystals", "3 500 кристаллов")),
        new ContainerPrize("nitro", ContainerPrizeKind.Supply, 1.0, 0, 125, "nitro", [], new LocalizedTextDto("125 × Nitro", "125 × Ускорение")),
        new ContainerPrize("paints", ContainerPrizeKind.PaintPool, 2.0, 1, 0, null, ["red", "white", "black"], new LocalizedTextDto("A paint", "Краска")),
    ]);

    /// <summary>A table that is one skin pool: the XT skins of Hornet, Railgun and Viking.</summary>
    private ContainerCatalog Skins() => new(_garage,
    [
        new ContainerPrize("skins", ContainerPrizeKind.SkinPool, 1.0, 5, 0, null, ["hornet_xt", "railgun_xt", "viking_xt"], new LocalizedTextDto("An XT skin", "XT-скин")),
    ]);

    /// <summary>A table that is one Premium prize of <paramref name="days"/> days.</summary>
    private ContainerCatalog PremiumOnly(int days = 2) => new(_garage,
    [
        new ContainerPrize("premium", ContainerPrizeKind.Premium, 1.0, 1, days, null, [], new LocalizedTextDto($"{days} days of Premium", $"{days} дн. Премиума")),
    ]);

    private ContainerService.PrizeRoll Roll(double[] doubles, int[] ints, HashSet<string> owned)
    {
        var random = new ScriptedRandom(doubles, ints);
        return Service(random, Tiny()).Roll(owned, new HashSet<string>());
    }

    private async Task<T> ReadAsync<T>(string playerId, Func<GarageTransaction, CancellationToken, Task<T>> read)
    {
        T value = default!;
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                value = await read(tx, ct);
                return null;
            },
            Ct);
        Assert.True(outcome.IsSuccess, outcome.ErrorCode);
        return value;
    }

    private async Task<string> CreatePlayerAsync()
    {
        var record = await _players.CreateAsync(TestApi.NewUsername("c"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        Assert.NotNull(record);
        return record!.Id;
    }

    private async Task WriteAsync(string playerId, Func<GarageTransaction, CancellationToken, Task> write)
    {
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                await write(tx, ct);
                return null;
            },
            Ct);
        Assert.True(outcome.IsSuccess, outcome.ErrorCode);
    }

    private static OpenContainerResponse AssertOk(ContainerOpenResult result)
    {
        Assert.True(result.IsSuccess, result.ErrorCode);
        return result.Response!;
    }

    private static void AssertFail(ContainerOpenResult result, string code)
    {
        Assert.False(result.IsSuccess, "expected a refusal");
        Assert.Equal(code, result.ErrorCode);
    }

    private static string Json<T>(T value) => JsonSerializer.Serialize(value, ArenaJson.Options);

    private void CleanupDatabaseFiles()
    {
        try
        {
            var connectionString = new SqliteConnectionStringBuilder
            {
                DataSource = _database.FilePath,
                Mode = SqliteOpenMode.ReadWriteCreate,
                Pooling = true,
            }.ToString();
            using var probe = new SqliteConnection(connectionString);
            SqliteConnection.ClearPool(probe);
        }
        catch (Exception)
        {
            // best effort
        }

        foreach (var suffix in new[] { "", "-wal", "-shm", "-journal" })
        {
            try
            {
                File.Delete(_databasePath + suffix);
            }
            catch (IOException)
            {
            }
            catch (UnauthorizedAccessException)
            {
            }
        }
    }
}
