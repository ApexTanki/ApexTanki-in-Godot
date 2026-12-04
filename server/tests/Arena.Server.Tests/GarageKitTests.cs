using Arena.Contracts.Garage;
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
/// Product kits (docs/KITS_SPEC.md; https://tankionline.fandom.com/wiki/Product_Kits), against a private SQLite file: the
/// catalog of kits (the wiki's discounts and contents, the rank gate, the rotation), the offers a garage state carries, and
/// buying one — the price rule, the wiki's availability rule, the refusals and what lands in the garage.
/// </summary>
public sealed class GarageKitTests : IAsyncLifetime
{
    /// <summary>Thursday 2026-10-15 12:00 UTC: 4 368 days after the epoch = exactly 312 periods, so period 312 (group 312 % 3 = 0) starts that day.</summary>
    private static readonly DateTimeOffset Now = new(2026, 10, 15, 12, 0, 0, TimeSpan.Zero);

    private readonly FakeTimeProvider _clock = new(Now);
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(60));
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-kit-tests-{Guid.NewGuid():N}.db");
    private readonly GarageCatalog _catalog = new();

    private SqliteDatabase _database = null!;
    private PlayerRepository _players = null!;
    private GarageRepository _repository = null!;
    private GarageService _service = null!;

    private CancellationToken Ct => _timeout.Token;

    // No sale: the prices below are the listed ones. Individual tests start their own server for the sale and rotation cases.
    public async Task InitializeAsync() => await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0 });

    public Task DisposeAsync()
    {
        try
        {
            using var probe = new SqliteConnection(new SqliteConnectionStringBuilder
            {
                DataSource = _database.FilePath,
                Mode = SqliteOpenMode.ReadWriteCreate,
                Pooling = true,
            }.ToString());
            SqliteConnection.ClearPool(probe);
        }
        catch (Exception)
        {
            // best effort
        }

        foreach (var path in new[] { _databasePath, _databasePath + "-wal", _databasePath + "-shm" })
        {
            try
            {
                File.Delete(path);
            }
            catch (IOException)
            {
                // best effort
            }
        }

        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── the catalog of kits ──────────────────────────────────────────────────────

    [Fact]
    public void TheCatalog_HoldsTheWikisTankKitsAndTheSupplyLadder()
    {
        var kits = _service.Kits.All;
        // 61 wiki rows (Paladin, "removed from garage", is not one) and 14 supply kits (the wiki's ten and RSC's four gaps).
        Assert.Equal(61, kits.Count(k => k.Kind == GarageKitKinds.Tank));
        Assert.Equal(14, kits.Count(k => k.Kind == GarageKitKinds.Supply));
        Assert.Equal(kits.Length, kits.Select(k => k.Id).Distinct().Count());
        Assert.DoesNotContain(kits, k => k.Id == "paladin");

        foreach (var kit in kits)
        {
            Assert.False(string.IsNullOrWhiteSpace(kit.Name.En), kit.Id);
            Assert.False(string.IsNullOrWhiteSpace(kit.Name.Ru), kit.Id);
            Assert.False(string.IsNullOrWhiteSpace(kit.Description.En), kit.Id);
            Assert.NotEmpty(kit.Items);
            foreach (var item in kit.Items)
            {
                Assert.True(_catalog.TryGet(item.ItemId, out var found), $"{kit.Id}: {item.ItemId}");
                Assert.InRange(item.Modification, 0, found.MaxLevel);
                Assert.True(item.Quantity >= 1);
            }

            Assert.Contains(kit.MinRankId, Progression.RankIds);
        }

        // The wiki's bands: tank kits 22–60 %, supply kits 50–80 %.
        Assert.All(kits.Where(k => k.Kind == GarageKitKinds.Tank), k => Assert.InRange(k.DiscountPercent, 22, 60));
        Assert.All(kits.Where(k => k.Kind == GarageKitKinds.Supply), k => Assert.InRange(k.DiscountPercent, 50, 80));
    }

    [Fact]
    public void ARowOfTheWiki_IsInTheCatalogAsWritten()
    {
        // "Hero: Railgun M1, Dictator M1, Pixel — 40 %"; the Pixel paint has no item in this garage, so the kit is sold without it.
        // A hull has levels since 2026-11-05: the wiki's Dictator M1 is level 8 (GarageCatalog.HullLevelOfOldModification).
        Assert.True(_service.Kits.TryGet("hero", out var hero));
        Assert.Equal(40, hero.DiscountPercent);
        Assert.Equal(new[] { ("railgun", 1), ("dictator", 8) }, hero.Items.Select(i => (i.ItemId, i.Modification)));
        Assert.Equal(new[] { "pixel" }, hero.Omitted);

        // "Boar: Ricochet M2, Dictator M2, Sandstone — 40 %": the paint is here; the Dictator M2 is level 15.
        Assert.True(_service.Kits.TryGet("boar", out var boar));
        Assert.Equal(new[] { ("ricochet", 2), ("dictator", 15), ("sandstone", 0) }, boar.Items.Select(i => (i.ItemId, i.Modification)));
        Assert.Empty(boar.Omitted);

        // "Chuck Norris: Hornet M1, Railgun M1 — 22 %" (the cheapest discount of the wiki).
        Assert.True(_service.Kits.TryGet("chuck_norris", out var chuck));
        Assert.Equal(22, chuck.DiscountPercent);
    }

    [Theory]
    [InlineData("supplies_100", 100, 50, "sergeant")]
    [InlineData("supplies_500", 500, 55, "warrant_officer_2")]
    [InlineData("supplies_1000", 1000, 70, "colonel")]
    [InlineData("supplies_1300", 1300, 75, "commander")]
    [InlineData("supplies_1500", 1500, 80, "generalissimo")]
    public void ASupplyKit_HoldsTheSameNumberOfEachOfTheFiveSupplies(string id, int count, int discount, string rank)
    {
        Assert.True(_service.Kits.TryGet(id, out var kit));
        Assert.Equal(GarageKitKinds.Supply, kit.Kind);
        Assert.Equal(discount, kit.DiscountPercent);
        Assert.Equal(rank, kit.MinRankId);
        Assert.Equal(
            new[] { "repair_kit", "double_armor", "double_damage", "nitro", "mine" },
            kit.Items.Select(i => i.ItemId));
        Assert.All(kit.Items, i => Assert.Equal(count, i.Quantity));
        // The Gold Box is not part of a supply kit.
        Assert.DoesNotContain(kit.Items, i => i.ItemId == "gold");
    }

    [Fact]
    public void ATankKitsRank_IsTwoRanksUnderItsBestTurretOrHull_SoTheKitIsBoughtEarly()
    {
        foreach (var kit in _service.Kits.All.Where(k => k.Kind == GarageKitKinds.Tank))
        {
            var best = kit.Items
                .Select(i => (Item: _catalog.TryGet(i.ItemId, out var f) ? f : null, i.Modification))
                .Where(x => x.Item is { IsUpgradable: true })
                .Max(x => Progression.RankIndex(x.Item!.MinRankId(x.Modification)));
            Assert.Equal(Math.Max(1, best - GarageKitCatalog.RankGateMargin), Progression.RankIndex(kit.MinRankId));
        }

        // Fortress: Thunder M2 (colonel, the owner's turret table of 2026-11-05) and Mammoth M2 = level 15 (third_lieutenant): the
        // kit asks for major, two ranks under the Thunder's.
        Assert.True(_service.Kits.TryGet("fortress", out var fortress));
        Assert.Equal("major", fortress.MinRankId);
    }

    // ── rotation ─────────────────────────────────────────────────────────────────

    [Fact]
    public void TheRotation_StartsOnTheThursdayTheSystemStarted_AndChangesEveryTwoWeeks()
    {
        Assert.Equal(DayOfWeek.Thursday, GarageKitCatalog.RotationEpochUtc.DayOfWeek);
        Assert.Equal(new DateTime(2014, 10, 30, 0, 0, 0, DateTimeKind.Utc), GarageKitCatalog.RotationEpochUtc);
        Assert.Equal(0, GarageKitCatalog.PeriodIndex(GarageKitCatalog.RotationEpochUtc));
        Assert.Equal(0, GarageKitCatalog.PeriodIndex(GarageKitCatalog.RotationEpochUtc.AddDays(13).AddHours(23)));
        Assert.Equal(1, GarageKitCatalog.PeriodIndex(GarageKitCatalog.RotationEpochUtc.AddDays(14)));
        Assert.Equal(312, GarageKitCatalog.PeriodIndex(Now.UtcDateTime));
        Assert.Equal(GarageKitCatalog.RotationEpochUtc.AddDays(14), GarageKitCatalog.PeriodEndUtc(0));
        Assert.Equal(DayOfWeek.Thursday, GarageKitCatalog.PeriodEndUtc(312).DayOfWeek);
        Assert.Equal(new DateTime(2026, 10, 29, 0, 0, 0, DateTimeKind.Utc), GarageKitCatalog.PeriodEndUtc(312));
        // Before the epoch nothing is negative.
        Assert.Equal(0, GarageKitCatalog.PeriodIndex(GarageKitCatalog.RotationEpochUtc.AddDays(-100)));
    }

    [Fact]
    public void EveryTankKit_IsOnOfferInOnePeriodOfThree_AndEveryPeriodOffersAThirdOfThem()
    {
        var tank = _service.Kits.All.Where(k => k.Kind == GarageKitKinds.Tank).ToArray();
        foreach (var kit in tank)
        {
            var periods = Enumerable.Range(0, 3).Count(p => GarageKitCatalog.IsInRotation(kit, 300 + p));
            Assert.Equal(1, periods);
        }

        for (var period = 300; period < 303; period++)
        {
            var offered = tank.Count(k => GarageKitCatalog.IsInRotation(k, period));
            Assert.InRange(offered, tank.Length / 3 - 1, tank.Length / 3 + 1);
        }

        // Spread over the ranks: every group has a kit near the lowest rank and one near the highest.
        var lowest = tank.Min(k => Progression.RankIndex(k.MinRankId));
        var highest = tank.Max(k => Progression.RankIndex(k.MinRankId));
        foreach (var group in tank.GroupBy(k => k.RotationGroup))
        {
            Assert.True(group.Min(k => Progression.RankIndex(k.MinRankId)) <= lowest + 4, $"group {group.Key} starts late");
            Assert.True(group.Max(k => Progression.RankIndex(k.MinRankId)) >= highest - 4, $"group {group.Key} ends early");
        }

        // A supply kit is in every period.
        var supply = _service.Kits.All.First(k => k.IsSupplyKit);
        Assert.All(Enumerable.Range(0, 6), p => Assert.True(GarageKitCatalog.IsInRotation(supply, p)));
    }

    // ── the offers of a state ────────────────────────────────────────────────────

    [Fact]
    public async Task AFreshPlayer_IsOfferedEverySupplyKitAndTheTankKitsOfThePeriod()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0 });
        var playerId = await CreatePlayerAsync();

        var state = await _service.GetStateAsync(playerId, Ct);

        Assert.Equal(14, state.Kits.Count(k => k.KitId.StartsWith("supplies_", StringComparison.Ordinal)));
        var tankOffers = state.Kits.Where(k => !k.KitId.StartsWith("supplies_", StringComparison.Ordinal)).ToArray();
        Assert.NotEmpty(tankOffers);
        foreach (var offer in tankOffers)
        {
            Assert.True(_service.Kits.TryGet(offer.KitId, out var kit));
            Assert.True(GarageKitCatalog.IsInRotation(kit, 312), offer.KitId);
            // A tank kit shows when the period ends.
            Assert.Equal(GarageKitCatalog.PeriodEndUtc(312), offer.ExpiresAtUtc);
            Assert.True(offer.Price < offer.FullPrice, offer.KitId);
        }

        Assert.All(state.Kits.Where(k => k.KitId.StartsWith("supplies_", StringComparison.Ordinal)), k => Assert.Null(k.ExpiresAtUtc));
    }

    [Fact]
    public async Task WithTheRotationOff_EveryTankKitIsOnOfferAndNeverExpires()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = false });
        var playerId = await CreatePlayerAsync();

        var state = await _service.GetStateAsync(playerId, Ct);

        Assert.Equal(75, state.Kits.Count);
        Assert.All(state.Kits, k => Assert.Null(k.ExpiresAtUtc));
    }

    [Fact]
    public async Task TheCatalog_CarriesTheKitDefinitions()
    {
        var catalog = _service.BuildCatalog();

        Assert.Equal(75, catalog.Kits.Count);
        var fortress = catalog.Kits.Single(k => k.Id == "fortress");
        Assert.Equal("tank", fortress.Kind);
        Assert.Equal(40, fortress.DiscountPercent);
        Assert.Equal(new[] { "thunder", "mammoth", "rustle" }, fortress.Items.Select(i => i.ItemId));
        Assert.Equal(new[] { 2, 15, 0 }, fortress.Items.Select(i => i.Modification)); // the Mammoth M2 of the wiki is level 15
        Assert.Equal("Fortress", fortress.Name.En);
        await Task.CompletedTask;
    }

    // ── prices ───────────────────────────────────────────────────────────────────

    [Fact]
    public async Task ASupplyKit_CostsTheSumOfItsSuppliesAfterTheKitsDiscount()
    {
        var playerId = await CreatePlayerAsync();

        var state = await _service.GetStateAsync(playerId, Ct);

        // Supplies 100: 100 × (150 + 4 × 50) = 35 000, the wiki's "Normal"; −50 % → 17 500, the wiki's "Final".
        var offer = state.Kits.Single(k => k.KitId == "supplies_100");
        Assert.Equal(35_000, offer.FullPrice);
        Assert.Equal(17_500, offer.Price);
        // Supplies 1500: 525 000 at −80 % = 105 000, the wiki's row.
        var big = state.Kits.Single(k => k.KitId == "supplies_1500");
        Assert.Equal(525_000, big.FullPrice);
        Assert.Equal(105_000, big.Price);
        // Supplies 900: 315 000 at −65 % = 110 250.
        Assert.Equal(110_250, state.Kits.Single(k => k.KitId == "supplies_900").Price);
    }

    [Fact]
    public async Task TheGarageSale_ComesOffTheItemsFirst_AndTheKitsDiscountOnTopOfIt()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 50, SaleEndsAtUtc = _clock.UtcNow.AddDays(7) });
        var playerId = await CreatePlayerAsync();

        var state = await _service.GetStateAsync(playerId, Ct);

        // Per unit under a 50 % sale: repair kit 75, the four 50-crystal supplies 25 each → 175 × 100 = 17 500, −50 % = 8 750.
        var offer = state.Kits.Single(k => k.KitId == "supplies_100");
        Assert.Equal(17_500, offer.FullPrice);
        Assert.Equal(8_750, offer.Price);
    }

    [Fact]
    public async Task ATankKit_IsTheSumOfItsItemsAtTheirKitModification_AfterTheDiscount()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = false });
        var playerId = await CreatePlayerAsync();

        var state = await _service.GetStateAsync(playerId, Ct);

        // Fortress: Thunder M2 (RSC row, docs/RSC_PORT_SPEC.md D6) + Mammoth level 15 (the wiki's M2; every level price up to it,
        // GarageCatalogItem.KitPrice) + Rustle, −40 %.
        var expected = 0;
        Assert.True(_service.Kits.TryGet("fortress", out var kit));
        foreach (var item in kit.Items)
        {
            Assert.True(_catalog.TryGet(item.ItemId, out var found));
            expected += found.KitPrice(item.Modification);
        }

        Assert.True(_catalog.TryGet("thunder", out var thunder));
        Assert.True(_catalog.TryGet("rustle", out var rustle));
        Assert.Equal(thunder.ListedPrice(2) + GarageCatalog.HullLevelPrices.Take(16).Sum() + rustle.ListedPrice(0), expected);
        var offer = state.Kits.Single(k => k.KitId == "fortress");
        Assert.Equal(expected, offer.FullPrice);
        Assert.Equal(GarageCatalog.EffectivePrice(expected, 40), offer.Price);
    }

    /// <summary>
    /// (d) kits.json lists a hull's wiki M_k; since 2026-11-05 a hull has levels, so the kit gives level round(7.5 k) and prices
    /// the hull at every level price from 0 up to it. Hero: Railgun M1 + Dictator M1 → Dictator level 8, 1 000 + … + 3 800 =
    /// 19 300 crystals beside the Railgun's M1 17 600, −40 %.
    /// </summary>
    [Fact]
    public async Task AKitsHullAtM1_IsGivenAtLevel8_AndPricedAtEveryLevelUpTo8()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = false });
        Assert.True(_catalog.TryGet("dictator", out var dictator));
        Assert.Equal(19_300, dictator.KitPrice(8));
        Assert.Equal(GarageCatalog.HullLevelPrices.Take(9).Sum(), dictator.KitPrice(8));
        var playerId = await CreatePlayerAsync(crystals: 2_000_000, totalXp: Progression.LegendThreshold);

        var offer = (await _service.GetStateAsync(playerId, Ct)).Kits.Single(k => k.KitId == "hero");
        Assert.Equal(17_600 + 19_300, offer.FullPrice);
        Assert.Equal(GarageCatalog.EffectivePrice(36_900, 40), offer.Price);
        Assert.Equal(22_140, offer.Price);

        var response = AssertSuccess(await _service.BuyKitAsync(playerId, "hero", offer.Price, Ct));

        Assert.Equal(2_000_000 - 22_140, response.Player.Crystals);
        Assert.Equal(8, response.Garage.Items.Single(i => i.ItemId == "dictator").Modification);
        Assert.Equal(1, response.Garage.Items.Single(i => i.ItemId == "railgun").Modification);
    }

    // ── buying ───────────────────────────────────────────────────────────────────

    [Fact]
    public async Task BuyingATankKit_GivesEveryItemAtTheKitModification_ChargesThePrice_AndEquipsNothing()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = false });
        var playerId = await CreatePlayerAsync(crystals: 2_000_000, totalXp: Progression.LegendThreshold);
        var before = await _service.GetStateAsync(playerId, Ct);
        var price = before.Kits.Single(k => k.KitId == "fortress").Price;

        var response = AssertSuccess(await _service.BuyKitAsync(playerId, "fortress", price, Ct));

        Assert.Equal(2_000_000 - price, response.Player.Crystals);
        Assert.Equal(2, response.Garage.Items.Single(i => i.ItemId == "thunder").Modification);
        Assert.Equal(15, response.Garage.Items.Single(i => i.ItemId == "mammoth").Modification); // the wiki's M2 as a hull level
        Assert.Equal(0, response.Garage.Items.Single(i => i.ItemId == "rustle").Modification);
        // Bought, not mounted.
        Assert.Equal(before.Equipped, response.Garage.Equipped);
        // The kit is gone from the offers: the player owns all of it.
        Assert.DoesNotContain(response.Garage.Kits, k => k.KitId == "fortress");
    }

    [Fact]
    public async Task ASupplyKit_AddsTheSuppliesToTheStacks_AndStaysOnOffer()
    {
        var playerId = await CreatePlayerAsync(crystals: 100_000, totalXp: Progression.ThresholdForRank("sergeant"));

        var first = AssertSuccess(await _service.BuyKitAsync(playerId, "supplies_100", 17_500, Ct));
        Assert.Equal(100_000 - 17_500, first.Player.Crystals);
        foreach (var id in new[] { "repair_kit", "double_armor", "double_damage", "nitro", "mine" })
        {
            Assert.Equal(100, first.Garage.Supplies[id]);
        }

        Assert.DoesNotContain("gold", first.Garage.Supplies.Keys);
        // A supply kit is never removed: it can be bought again and the stacks grow.
        var second = AssertSuccess(await _service.BuyKitAsync(playerId, "supplies_100", null, Ct));
        Assert.Equal(200, second.Garage.Supplies["mine"]);
        Assert.Contains(second.Garage.Kits, k => k.KitId == "supplies_100");
    }

    [Fact]
    public async Task ASupplyKit_ThatWouldPassTheStackCap_IsRefusedAndChargesNothing()
    {
        var playerId = await CreatePlayerAsync(crystals: 500_000, totalXp: Progression.LegendThreshold);
        await WriteAsync(playerId, (tx, ct) => tx.SetSupplyAsync("mine", 99_000, ct));

        AssertFailure(await _service.BuyKitAsync(playerId, "supplies_1500", null, Ct), ErrorCodes.InvalidQuantity);

        var state = await _service.GetStateAsync(playerId, Ct);
        Assert.Equal(99_000, state.Supplies["mine"]);
        Assert.False(state.Supplies.ContainsKey("repair_kit"));
    }

    [Fact]
    public async Task AnItemTheKitGivesAtAHigherModification_IsNotLoweredButIsPaidFor()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = false });
        var playerId = await CreatePlayerAsync(crystals: 2_000_000, totalXp: Progression.LegendThreshold);
        // Almighty gives Railgun, Firebird, Twins and Dictator at M0 (RSC's 500 + 100 + 350, W/railgun.json:18,
        // W/flamethrower.json:18, W/twins.json:18, and the Dictator's level 0, 1 000 like every hull's since 2026-11-05: 1 950;
        // −50 % = 975): own the Firebird at M2 already.
        await WriteAsync(playerId, (tx, ct) => tx.UpsertItemAsync("firebird", 2, ct));
        var offer = (await _service.GetStateAsync(playerId, Ct)).Kits.Single(k => k.KitId == "almighty");
        Assert.Equal(975, offer.Price);

        var response = AssertSuccess(await _service.BuyKitAsync(playerId, "almighty", offer.Price, Ct));

        // The constant price was charged although the Firebird was owned, and nothing went down.
        Assert.Equal(2_000_000 - 975, response.Player.Crystals);
        Assert.Equal(2, response.Garage.Items.Single(i => i.ItemId == "firebird").Modification);
        Assert.Equal(0, response.Garage.Items.Single(i => i.ItemId == "railgun").Modification);
        Assert.Equal(0, response.Garage.Items.Single(i => i.ItemId == "twins").Modification);
    }

    [Fact]
    public async Task AKitWithAnItemBelowItsModification_RaisesThatItemToIt()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = false });
        var playerId = await CreatePlayerAsync(crystals: 2_000_000, totalXp: Progression.LegendThreshold);
        // Turtle: Smoky M3 + Hunter M3 (level 23 since 2026-11-05) + Clay. The Hunter is at level 8 (the old M1) and the paint
        // owned: the rest is still dearer than the kit.
        await WriteAsync(playerId, async (tx, ct) =>
        {
            await tx.UpsertItemAsync("hunter", 8, ct);
            await tx.UpsertItemAsync("clay", 0, ct);
        });
        var offer = (await _service.GetStateAsync(playerId, Ct)).Kits.Single(k => k.KitId == "turtle");

        var response = AssertSuccess(await _service.BuyKitAsync(playerId, "turtle", offer.Price, Ct));

        Assert.Equal(23, response.Garage.Items.Single(i => i.ItemId == "hunter").Modification);
        Assert.Equal(3, response.Garage.Items.Single(i => i.ItemId == "smoky").Modification);
        Assert.Equal(0, response.Garage.Items.Single(i => i.ItemId == "clay").Modification);
    }

    [Fact]
    public async Task ATankKit_IsNotOffered_OnceTheRestOfItIsCheaperThanTheKit()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = false });
        var playerId = await CreatePlayerAsync(crystals: 2_000_000, totalXp: Progression.LegendThreshold);
        // Boar: Ricochet M2 + Dictator M2 (level 15) + Sandstone at −40 %. Own the two expensive parts and only the paint (900)
        // is left.
        await WriteAsync(playerId, async (tx, ct) =>
        {
            await tx.UpsertItemAsync("ricochet", 2, ct);
            await tx.UpsertItemAsync("dictator", 15, ct);
        });

        var state = await _service.GetStateAsync(playerId, Ct);

        Assert.DoesNotContain(state.Kits, k => k.KitId == "boar");
        AssertFailure(await _service.BuyKitAsync(playerId, "boar", null, Ct), ErrorCodes.KitUnavailable);
        Assert.Equal(2_000_000, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    [Fact]
    public async Task ATankKit_StaysOffered_WhileTheRestStillCostsMoreThanTheKit()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = false });
        var playerId = await CreatePlayerAsync(crystals: 2_000_000, totalXp: Progression.LegendThreshold);
        // One cheap part of Boar (the paint) owned: the rest is still 60 % of the whole, the kit 60 % of it too — offered.
        await WriteAsync(playerId, (tx, ct) => tx.UpsertItemAsync("sandstone", 0, ct));

        var state = await _service.GetStateAsync(playerId, Ct);

        var offer = state.Kits.Single(k => k.KitId == "boar");
        // The price is constant: the owned paint is paid for anyway.
        Assert.Equal(GarageCatalog.EffectivePrice(offer.FullPrice, 40), offer.Price);
    }

    [Fact]
    public async Task OutOfTheRotation_ATankKitIsNotOfferedAndNotSold()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = true });
        var playerId = await CreatePlayerAsync(crystals: 2_000_000, totalXp: Progression.LegendThreshold);
        var away = _service.Kits.All.First(k => !k.IsSupplyKit && !GarageKitCatalog.IsInRotation(k, 312));

        var state = await _service.GetStateAsync(playerId, Ct);

        Assert.DoesNotContain(state.Kits, k => k.KitId == away.Id);
        AssertFailure(await _service.BuyKitAsync(playerId, away.Id, null, Ct), ErrorCodes.KitUnavailable);

        // Two weeks later the rotation moved on and the same kit is the one on offer.
        var periods = Enumerable.Range(1, 3).First(p => GarageKitCatalog.IsInRotation(away, 312 + p));
        _clock.Advance(TimeSpan.FromDays(14 * periods));
        var later = await _service.GetStateAsync(playerId, Ct);
        Assert.Contains(later.Kits, k => k.KitId == away.Id);
    }

    [Fact]
    public async Task TheRankGate_IsAskedForAtThePurchase_NotForTheItemsInsideTheKit()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = false });
        var tooLow = await CreatePlayerAsync(crystals: 2_000_000, totalXp: 0);
        var enough = await CreatePlayerAsync(crystals: 2_000_000, totalXp: Progression.ThresholdForRank("major"));

        AssertFailure(await _service.BuyKitAsync(tooLow, "fortress", null, Ct), ErrorCodes.RankTooLow);
        var response = AssertSuccess(await _service.BuyKitAsync(enough, "fortress", null, Ct));
        // The Thunder M2 asks for colonel (the owner's turret table of 2026-11-05); a major lacks that rank and owns it anyway.
        Assert.Equal(2, response.Garage.Items.Single(i => i.ItemId == "thunder").Modification);
        Assert.Equal(15, response.Garage.Items.Single(i => i.ItemId == "mammoth").Modification);
    }

    [Fact]
    public async Task ARefusedPurchase_ChargesNothingAndGivesNothing()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = false });
        var poor = await CreatePlayerAsync(crystals: 100, totalXp: Progression.LegendThreshold);

        AssertFailure(await _service.BuyKitAsync(poor, "fortress", null, Ct), ErrorCodes.NotEnoughCrystals);
        AssertFailure(await _service.BuyKitAsync(poor, "no_such_kit", null, Ct), ErrorCodes.ItemNotFound);
        AssertFailure(await _service.BuyKitAsync(poor, "  ", null, Ct), ErrorCodes.InvalidPayload);
        AssertFailure(await _service.BuyKitAsync(poor, null, null, Ct), ErrorCodes.InvalidPayload);
        // The item catalog's ids are not kit ids.
        AssertFailure(await _service.BuyKitAsync(poor, "railgun", null, Ct), ErrorCodes.ItemNotFound);

        var rich = await CreatePlayerAsync(crystals: 2_000_000, totalXp: Progression.LegendThreshold);
        var offer = (await _service.GetStateAsync(rich, Ct)).Kits.Single(k => k.KitId == "fortress");
        AssertFailure(await _service.BuyKitAsync(rich, "fortress", offer.Price + 1, Ct), ErrorCodes.KitPriceChanged);
        AssertFailure(await _service.BuyKitAsync(rich, "fortress", offer.Price - 1, Ct), ErrorCodes.KitPriceChanged);

        var state = await _service.GetStateAsync(rich, Ct);
        Assert.DoesNotContain(state.Items, i => i.ItemId == "rustle");
        Assert.Equal(2_000_000, (await _players.GetByIdAsync(rich, Ct))!.Crystals);
    }

    [Fact]
    public async Task BuyingTheSameTankKitTwice_ChargesOnce()
    {
        await StartServerAsync(new GarageOptions { SaleDiscountPercent = 0, KitRotation = false });
        var playerId = await CreatePlayerAsync(crystals: 2_000_000, totalXp: Progression.LegendThreshold);
        var price = (await _service.GetStateAsync(playerId, Ct)).Kits.Single(k => k.KitId == "fortress").Price;

        AssertSuccess(await _service.BuyKitAsync(playerId, "fortress", price, Ct));
        AssertFailure(await _service.BuyKitAsync(playerId, "fortress", price, Ct), ErrorCodes.KitUnavailable);

        Assert.Equal(2_000_000 - price, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private async Task StartServerAsync(GarageOptions options)
    {
        if (_database is not null)
        {
            try
            {
                using var probe = new SqliteConnection(new SqliteConnectionStringBuilder
                {
                    DataSource = _database.FilePath,
                    Mode = SqliteOpenMode.ReadWriteCreate,
                    Pooling = true,
                }.ToString());
                SqliteConnection.ClearPool(probe);
            }
            catch (Exception)
            {
                // best effort
            }
        }

        _database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await _database.InitializeAsync(Ct);
        _players = new PlayerRepository(_database, _clock);
        _repository = new GarageRepository(_database, _clock);
        _service = new GarageService(_catalog, _repository, options, _clock);
    }

    private async Task<string> CreatePlayerAsync(int crystals = Progression.StartingCrystals, int totalXp = Progression.StartingTotalXp)
    {
        var record = await _players.CreateAsync(TestApi.NewUsername("k"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        Assert.NotNull(record);
        Assert.True(await _players.UpdateProgressAsync(record!.Id, totalXp, crystals, Progression.StartingStars, Ct));
        return record.Id;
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

    private static GarageActionResponse AssertSuccess(GarageActionResult result)
    {
        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.NotNull(result.Response);
        return result.Response!;
    }

    private static void AssertFailure(GarageActionResult result, string expectedCode)
    {
        Assert.False(result.IsSuccess, "expected a failure but the purchase succeeded");
        Assert.Equal(expectedCode, result.ErrorCode);
        Assert.Null(result.Response);
    }
}
