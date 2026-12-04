using Arena.Contracts.Realtime;
using Arena.Server.Garage;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Protection modules in the garage (protection modules design notes): the thirteen 2018 modules
/// on the M4 ladder, and the three slots — leftmost free slot, a given slot, one slot per module, unequip, persistence.
/// </summary>
public sealed class ResistanceGarageTests : IAsyncLifetime
{
    private readonly FakeTimeProvider _clock = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-resistance-tests-{Guid.NewGuid():N}.db");
    // Every item, the modules included even while GarageCatalog.ProtectionModulesEnabled is off.
    private readonly GarageCatalog _catalog = new(GarageCatalog.AllItems);

    private SqliteDatabase _database = null!;
    private PlayerRepository _players = null!;
    private GarageService _service = null!;

    private CancellationToken Ct => _timeout.Token;

    public async Task InitializeAsync()
    {
        _database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await _database.InitializeAsync(Ct);
        _players = new PlayerRepository(_database, _clock);
        // No sale: the listed prices are what is charged.
        _service = new GarageService(_catalog, new GarageRepository(_database), new GarageOptions { SaleDiscountPercent = 0 }, _clock);
    }

    public Task DisposeAsync()
    {
        try
        {
            using var probe = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = _database.FilePath, Pooling = true }.ToString());
            SqliteConnection.ClearPool(probe);
        }
        catch (Exception)
        {
            // best effort
        }

        foreach (var suffix in new[] { "", "-wal", "-shm", "-journal" })
        {
            try { File.Delete(_databasePath + suffix); } catch (IOException) { }
        }

        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── catalog ──────────────────────────────────────────────────────────────────

    [Theory]
    // module, source, the wiki's M1 rank (t), then M2 = min(wiki M2, t+6), M3 = t+12, M4 = t+17.
    [InlineData("module_fox", "firebird", "master_sergeant", "warrant_officer_4", "major", "lieutenant_general")]
    [InlineData("module_badger", "freeze", "warrant_officer_1", "warrant_officer_5", "brigadier", "field_marshal")]
    [InlineData("module_ocelot", "isida", "sergeant_major", "third_lieutenant", "colonel", "marshal")]
    [InlineData("module_wolf", "hammer", "warrant_officer_2", "first_lieutenant", "major_general", "commander")]
    [InlineData("module_panther", "twins", "warrant_officer_4", "major", "general", "legend")]
    [InlineData("module_lion", "ricochet", "warrant_officer_1", "second_lieutenant", "brigadier", "field_marshal")]
    [InlineData("module_dolphin", "smoky", "first_sergeant", "warrant_officer_5", "lieutenant_colonel", "general")]
    [InlineData("module_orka", "striker", "warrant_officer_3", "captain", "lieutenant_general", "generalissimo")]
    [InlineData("module_shark", "vulcan", "warrant_officer_2", "second_lieutenant", "major_general", "commander")]
    [InlineData("module_grizzly", "thunder", "warrant_officer_4", "captain", "general", "legend")]
    [InlineData("module_falcon", "railgun", "warrant_officer_3", "first_lieutenant", "lieutenant_general", "generalissimo")]
    [InlineData("module_eagle", "shaft", "sergeant_major", "third_lieutenant", "colonel", "marshal")]
    [InlineData("module_spider", "mine", "warrant_officer_3", "captain", "lieutenant_general", "generalissimo")]
    public void EveryModule_IsThe2018ModuleOnTheM4Ladder(string id, string source, string m1, string m2, string m3, string m4)
    {
        Assert.True(_catalog.TryGet(id, out var item));
        Assert.Equal(GarageCategories.Resistance, item.Category);
        Assert.True(item.IsUpgradable);
        Assert.Equal(4, item.MaxLevel);
        Assert.Equal(source, GarageCatalog.SourceOfResistance(id));

        Assert.Equal(["sergeant", m1, m2, m3, m4], item.Modifications.Select(m => m.MinRankId).ToArray());
        Assert.Equal([5_000, 30_500, 100_000, 250_000, 467_800], item.Modifications.Select(m => m.Price).ToArray());
        Assert.Equal([10.0, 15.0, 25.0, 35.0, 50.0], item.Modifications.Select(m => m.Stats["resistance"]).ToArray());
        Assert.All(item.Modifications, m => Assert.Equal(m.Stats["resistance"], Assert.Single(m.Properties!).Value));
    }

    [Fact]
    public void TheM4Price_IsM3TimesTheTurretFactor_RoundedTo100()
        => Assert.Equal((int)(Math.Round(250_000 * 1.871383 / 100.0) * 100), GarageCatalog.ResistancePrices[4]);

    [Fact]
    public void Modules_HaveNoSkins_AndAreNotTankParts()
    {
        foreach (var item in _catalog.ByCategory(GarageCategories.Resistance))
        {
            Assert.False(GarageCategories.IsTankPart(item.Category));
            Assert.Empty(GarageCatalog.SkinsOf(item.Id));
        }
    }

    // ── buy / upgrade ────────────────────────────────────────────────────────────

    [Fact]
    public async Task Buying_FillsTheLeftmostFreeSlot_AndUpgradingClimbsTheLadder()
    {
        var player = await CreatePlayerAsync("first_sergeant", 1_000_000);

        var bought = AssertSuccess(await _service.BuyAsync(player, "module_dolphin", Ct));
        Assert.Equal(["module_dolphin", null, null], bought.Garage.Resistances);
        Assert.Equal(1_000_000 - 5_000, bought.Player.Crystals);

        var m1 = AssertSuccess(await _service.UpgradeAsync(player, "module_dolphin", Ct));   // first_sergeant: M1 open
        Assert.Equal(1, m1.Garage.Items.Single(i => i.ItemId == "module_dolphin").Modification);
        Assert.Equal(["module_dolphin", null, null], m1.Garage.Resistances);                 // still one slot

        // M2 needs warrant_officer_5.
        Assert.Equal(ErrorCodes.RankTooLow, (await _service.UpgradeAsync(player, "module_dolphin", Ct)).ErrorCode);
    }

    [Fact]
    public async Task UpgradingToM4_StopsThere()
    {
        var player = await CreatePlayerAsync("legend", 2_000_000);
        AssertSuccess(await _service.BuyAsync(player, "module_spider", Ct));
        for (var level = 1; level <= 4; level++)
        {
            AssertSuccess(await _service.UpgradeAsync(player, "module_spider", Ct));
        }

        Assert.Equal(ErrorCodes.MaxModification, (await _service.UpgradeAsync(player, "module_spider", Ct)).ErrorCode);
        var state = await _service.GetStateAsync(player, Ct);
        Assert.Equal(4, state.Items.Single(i => i.ItemId == "module_spider").Modification);
        Assert.Equal(2_000_000 - 5_000 - 30_500 - 100_000 - 250_000 - 467_800, (await _players.GetByIdAsync(player, Ct))!.Crystals);
    }

    // ── slots ────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task AFourthModule_StaysUnslottedOnPurchase_AndAnExplicitEquipIsSlotsFull()
    {
        var player = await CreatePlayerAsync("sergeant", 100_000);
        foreach (var id in new[] { "module_fox", "module_badger", "module_ocelot", "module_wolf" })
        {
            AssertSuccess(await _service.BuyAsync(player, id, Ct));
        }

        var state = await _service.GetStateAsync(player, Ct);
        Assert.Equal(["module_fox", "module_badger", "module_ocelot"], state.Resistances);
        Assert.Equal(ErrorCodes.ResistanceSlotsFull, (await _service.EquipResistanceAsync(player, "module_wolf", null, Ct)).ErrorCode);
        Assert.Equal(ErrorCodes.ResistanceSlotsFull, (await _service.EquipAsync(player, "module_wolf", Ct)).ErrorCode);

        // A given slot takes the module in place of what was there.
        var swapped = AssertSuccess(await _service.EquipResistanceAsync(player, "module_wolf", 1, Ct));
        Assert.Equal(["module_fox", "module_wolf", "module_ocelot"], swapped.Garage.Resistances);
    }

    [Fact]
    public async Task AModule_FillsOneSlotAtMost()
    {
        var player = await CreatePlayerAsync("sergeant", 100_000);
        AssertSuccess(await _service.BuyAsync(player, "module_fox", Ct));

        Assert.Equal(ErrorCodes.ResistanceAlreadyEquipped, (await _service.EquipResistanceAsync(player, "module_fox", 2, Ct)).ErrorCode);
        // Asking it into the slot it already fills, or with no slot, changes nothing and succeeds.
        Assert.Equal(["module_fox", null, null], AssertSuccess(await _service.EquipResistanceAsync(player, "module_fox", 0, Ct)).Garage.Resistances);
        Assert.Equal(["module_fox", null, null], AssertSuccess(await _service.EquipAsync(player, "module_fox", Ct)).Garage.Resistances);
    }

    [Fact]
    public async Task Unequip_EmptiesTheSlot_AndTheNextEquipTakesTheLeftmostFreeOne()
    {
        var player = await CreatePlayerAsync("sergeant", 100_000);
        AssertSuccess(await _service.BuyAsync(player, "module_fox", Ct));
        AssertSuccess(await _service.BuyAsync(player, "module_lion", Ct));

        var emptied = AssertSuccess(await _service.UnequipResistanceAsync(player, 0, Ct));
        Assert.Equal([null, "module_lion", null], emptied.Garage.Resistances);

        var back = AssertSuccess(await _service.EquipResistanceAsync(player, "module_fox", null, Ct));
        Assert.Equal(["module_fox", "module_lion", null], back.Garage.Resistances);
    }

    [Fact]
    public async Task TheSlots_AreRefusedForWhatTheyCannotHold()
    {
        var player = await CreatePlayerAsync("sergeant", 100_000);
        Assert.Equal(ErrorCodes.NotOwned, (await _service.EquipResistanceAsync(player, "module_fox", null, Ct)).ErrorCode);
        Assert.Equal(ErrorCodes.NotEquippable, (await _service.EquipResistanceAsync(player, "smoky", null, Ct)).ErrorCode);
        Assert.Equal(ErrorCodes.ItemNotFound, (await _service.EquipResistanceAsync(player, "module_griffin", null, Ct)).ErrorCode);
        Assert.Equal(ErrorCodes.InvalidPayload, (await _service.EquipResistanceAsync(player, "module_fox", 3, Ct)).ErrorCode);
        Assert.Equal(ErrorCodes.InvalidPayload, (await _service.UnequipResistanceAsync(player, -1, Ct)).ErrorCode);
        Assert.Equal(ErrorCodes.InvalidPayload, (await _service.UnequipResistanceAsync(player, null, Ct)).ErrorCode);
    }

    [Fact]
    public async Task TheSlots_SurviveANewServiceOnTheSameDatabase()
    {
        var player = await CreatePlayerAsync("sergeant", 100_000);
        AssertSuccess(await _service.BuyAsync(player, "module_eagle", Ct));
        AssertSuccess(await _service.BuyAsync(player, "module_shark", Ct));
        AssertSuccess(await _service.UnequipResistanceAsync(player, 0, Ct));

        var reopened = new GarageService(_catalog, new GarageRepository(_database), new GarageOptions(), _clock);
        Assert.Equal([null, "module_shark", null], (await reopened.GetStateAsync(player, Ct)).Resistances);
    }

    [Fact]
    public async Task ANewGarage_HasThreeEmptySlots()
    {
        var player = await CreatePlayerAsync();
        Assert.Equal([null, null, null], (await _service.GetStateAsync(player, Ct)).Resistances);
    }

    private async Task<string> CreatePlayerAsync(string rankId = "recruit", int crystals = Progression.StartingCrystals)
    {
        var record = await _players.CreateAsync(TestApi.NewUsername("r"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        Assert.NotNull(record);
        Assert.True(await _players.UpdateProgressAsync(record!.Id, Progression.ThresholdForRank(rankId), crystals, Progression.StartingStars, Ct));
        return record.Id;
    }

    private static Arena.Contracts.Garage.GarageActionResponse AssertSuccess(GarageActionResult result)
    {
        Assert.True(result.IsSuccess, result.ErrorCode);
        return result.Response!;
    }
}
