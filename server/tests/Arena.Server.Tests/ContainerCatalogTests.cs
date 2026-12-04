using System.Collections.Immutable;
using Arena.Contracts.Garage;
using Arena.Server.Garage;
using Arena.Server.Garage.Containers;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The container data (owner request of 2026-10-09, docs/CONTAINERS_2018.md): the flat prize list of the container of December 2018 —
/// crystal packs, supply sets, Premium days, gold boxes, paints and XT skins — plus the checks that refuse a table the garage cannot grant.
/// </summary>
public sealed class ContainerCatalogTests
{
    private static readonly LocalizedTextDto Name = new("n", "н");

    private readonly GarageCatalog _garage = new();
    private readonly ContainerCatalog _catalog;

    public ContainerCatalogTests() => _catalog = new ContainerCatalog(_garage);

    [Fact]
    public void Constants_AreTheReferenceValues()
    {
        Assert.Equal([1, 5, 15], ContainerCatalog.AllowedCounts.ToArray());                     // GiftView.as:113-127
        Assert.Equal(5, ContainerCatalog.StarterGrantCount);                                     // DatabaseManagerImpl.java:70
        Assert.Equal("container_0", ContainerCatalog.DefaultContainerId);

        var definition = Assert.Single(_catalog.Definitions);
        Assert.Equal("container_0", definition.Id);
        Assert.Equal("special", definition.Category);
        Assert.Equal("Container", definition.Name.En);                                           // gtanks.sql:145
        Assert.True(_catalog.TryGetDefinition("container_0", out _));
        Assert.False(_catalog.TryGetDefinition("container_1", out _));
        Assert.False(_catalog.TryGetDefinition(null, out _));
    }

    [Fact]
    public void Prizes_AreTheFlatListOf2018_WithTheSixRarityPaintPools_AndTheirWeightsAddUpTo100()
    {
        // paint_unique, paint_legendary and paint_animated left on 2026-10-15 with the paints folder their pools came from; the
        // garage-paint pool gave way to the owner's six rarity pools on 2026-10-25.
        Assert.Equal(
            [
                "crystals_3500", "crystals_10000", "repair_kit_125", "double_armor_125", "double_damage_125", "nitro_125", "mine_125",
                "all_supplies_100", "premium_2", "premium_4", "gold_boxes_5", "paint_common", "paint_uncommon", "paint_rare",
                "paint_epic", "paint_legendary", "paint_exotic", "paint_claude", "paint_lineage_legendary", "skin_xt",
            ],
            _catalog.Prizes.Select(prize => prize.Id).ToArray());
        Assert.Equal(100.0, _catalog.Prizes.Sum(prize => prize.Weight), 6);
        Assert.All(_catalog.Prizes, prize => Assert.InRange(prize.WireRarity, 0, ContainerCatalog.MaxWireRarity));
    }

    [Fact]
    public void TheMeasuredOddsOfThe534Openings_AreKept_AndThePaintPoolsTakeTheShareOfTheRemovedPaintPrizes()
    {
        double Weight(string id) => _catalog.Prizes.Single(prize => prize.Id == id).Weight;

        Assert.Equal(16.1, Weight("crystals_3500"));
        Assert.Equal(10.0, Weight("crystals_10000"));
        Assert.Equal(10.0, Weight("repair_kit_125"));
        Assert.Equal(10.0, Weight("double_armor_125"));
        Assert.Equal(10.0, Weight("double_damage_125"));
        Assert.Equal(4.9, Weight("mine_125"));
        Assert.Equal(2.8, Weight("premium_4"));
        // The owner's decision of 2026-10-15 (only the official garage paints stay), not a measured number: the shop paint
        // ("3 % for one of the paints available in the Shop"), the legendary paint ("1 %") and the animated paints (2.3) left with the
        // paints folder, and their share went to the garage-paint pool, 9 + 3 + 1 + 2.3 = 15.3, so a container gives a paint as often.
        // Since 2026-10-25 the Claude paint takes 0.5 of it, the six LineageTanks legendaries 0.6 (out of the legendary pool, 1.5 to
        // 0.9, so a legendary paint drops as often as before) and the six rarity pools of the owner's list share the other 14.2.
        Assert.Equal(4.0, Weight("paint_common"), 9);
        Assert.Equal(3.5, Weight("paint_uncommon"), 9);
        Assert.Equal(3.0, Weight("paint_rare"), 9);
        Assert.Equal(2.3, Weight("paint_epic"), 9);
        Assert.Equal(0.9, Weight("paint_legendary"), 9);
        Assert.Equal(0.5, Weight("paint_claude"), 9);
        Assert.Equal(0.6, Weight("paint_lineage_legendary"), 9);
        Assert.Equal(0.5, Weight("paint_exotic"), 9);
        Assert.Equal(15.3, _catalog.Prizes.Where(p => p.Kind == ContainerPrizeKind.PaintPool).Sum(p => p.Weight), 9);
    }

    [Fact]
    public void ThePrizeAmounts_AreTheOfficialList()
    {
        var byId = _catalog.Prizes.ToDictionary(prize => prize.Id);
        Assert.Equal((ContainerPrizeKind.Crystals, 3_500), (byId["crystals_3500"].Kind, byId["crystals_3500"].Amount));
        Assert.Equal((ContainerPrizeKind.Crystals, 10_000), (byId["crystals_10000"].Kind, byId["crystals_10000"].Amount));
        foreach (var id in new[] { "repair_kit", "double_armor", "double_damage", "nitro", "mine" })
        {
            var prize = byId[$"{id}_125"];
            Assert.Equal((ContainerPrizeKind.Supply, 125, id), (prize.Kind, prize.Amount, prize.ItemId));
        }

        Assert.Equal((ContainerPrizeKind.AllSupplies, 100), (byId["all_supplies_100"].Kind, byId["all_supplies_100"].Amount));
        Assert.Equal(2, byId["premium_2"].Amount);
        Assert.Equal(4, byId["premium_4"].Amount);
        Assert.Equal((ContainerPrizeKind.Supply, 5, "gold"), (byId["gold_boxes_5"].Kind, byId["gold_boxes_5"].Amount, byId["gold_boxes_5"].ItemId));
        Assert.Equal(["repair_kit", "double_armor", "double_damage", "nitro", "mine"], ContainerPrizes.BattleSupplies.ToArray());
    }

    [Fact]
    public void EveryPoolItem_ExistsInTheCatalogs_InExactlyOnePool()
    {
        var all = _catalog.Prizes.Where(prize => prize.IsPool).SelectMany(prize => prize.PoolIds).ToArray();
        Assert.Equal(all.Length, all.Distinct(StringComparer.Ordinal).Count());

        foreach (var prize in _catalog.Prizes.Where(prize => prize.Kind == ContainerPrizeKind.PaintPool))
        {
            foreach (var id in prize.PoolIds)
            {
                Assert.True(_garage.TryGet(id, out var paint), id);
                Assert.Equal(GarageCategories.Paint, paint.Category);
                Assert.Equal(prize.Id, _catalog.PrizeOf(id)!.Id);
            }
        }

        foreach (var id in _catalog.Prizes.Single(prize => prize.Kind == ContainerPrizeKind.SkinPool).PoolIds)
        {
            Assert.True(GarageCatalog.TryGetSkin(id, out var skin), id);
            Assert.Equal(GarageSkinTypes.Xt, skin.Type);
        }

        Assert.Null(_catalog.PrizeOf("smoky"));
        Assert.Null(_catalog.PrizeOf("no_such_paint"));
        Assert.Null(_catalog.PrizeOf(null));
    }

    [Fact]
    public void ThePools_AreTheXtSkinsOf2018_TheOwnersSixRarityPaintPools_AndTheClaudePaint()
    {
        Assert.Equal(12, _catalog.Prizes.Single(p => p.Id == "skin_xt").PoolIds.Length);

        // The owner's list of 2026-10-25 (the Tanki wiki's paints, six rarities): 18 + 36 + 42 + 62 + 165 + 8 = 331 paints, each in
        // one pool, revealed in its rarity (common 0 .. exotic 5). Cyborg and Lightning Storm were listed twice: they drop as exotic.
        Assert.Equal(["paint_common", "paint_uncommon", "paint_rare", "paint_epic", "paint_legendary", "paint_exotic", "paint_claude",
                "paint_lineage_legendary"],
            _catalog.Prizes.Where(p => p.Kind == ContainerPrizeKind.PaintPool).Select(p => p.Id).ToArray());
        var pools = GarageCatalog.ContainerPaintPools.Select(pool => _catalog.Prizes.Single(p => p.Id == "paint_" + pool.Name)).ToArray();
        Assert.Equal([18, 36, 42, 62, 165, 8], pools.Select(p => p.PoolIds.Length).ToArray());
        Assert.Equal([0, 1, 2, 3, 4, 5], pools.Select(p => p.WireRarity).ToArray());
        var all = pools.SelectMany(p => p.PoolIds).ToArray();
        Assert.Equal(all.Length, all.Distinct(StringComparer.Ordinal).Count());
        Assert.All(all, id => Assert.True(_garage.TryGet(id, out var item) && item.Category == GarageCategories.Paint, id));
        Assert.DoesNotContain(all, id => GarageCatalog.RemovedFolderPaintIds.Contains(id));
        Assert.Contains("red", pools[0].PoolIds);
        Assert.Contains("maroon", pools[0].PoolIds);
        Assert.Contains("jade", pools[1].PoolIds);
        Assert.Contains("carbon_classic", pools[2].PoolIds);
        Assert.Contains("stained_glass", pools[3].PoolIds);
        Assert.Contains("afterburner", pools[4].PoolIds);
        Assert.Equal(["barbed_wire", "cyborg", "flow", "galaxy", "lightning_storm", "matrix", "nightmare", "synesthesia"],
            pools[5].PoolIds.Order(StringComparer.Ordinal).ToArray());
        Assert.DoesNotContain("holiday", all);
        Assert.DoesNotContain("claude", all);

        // The Claude paint: never sold, its own prize, revealed legendary (wire rarity 4; owner, 2026-10-25).
        var claude = _catalog.Prizes.Single(p => p.Id == "paint_claude");
        Assert.Equal(["claude"], claude.PoolIds.ToArray());
        Assert.Equal(4, claude.WireRarity);
        Assert.True(_garage.TryGet("claude", out var paint));
        Assert.Equal(GarageCategories.Paint, paint.Category);
        Assert.False(paint.Purchasable);
        Assert.DoesNotContain("claude", GarageCatalog.RemovedFolderPaintIds);

        // The six LineageTanks legendary animated paints (owner, 2026-10-25): never sold, one prize of their own revealed legendary.
        var lineage = _catalog.Prizes.Single(p => p.Id == "paint_lineage_legendary");
        Assert.Equal(["bloodshard", "infernal_silk", "ember_synapse", "neon_mosaic", "phantom_static", "silver_dune"], lineage.PoolIds.ToArray());
        Assert.Equal(4, lineage.WireRarity);
        Assert.All(lineage.PoolIds, id =>
        {
            Assert.True(_garage.TryGet(id, out var item), id);
            Assert.Equal(GarageCategories.Paint, item.Category);
            Assert.False(item.Purchasable, id);
            Assert.DoesNotContain(id, all);
        });
    }

    [Fact]
    public void TheSixteenNamesTheOwnerListedThatNoPaintHas_AreStillRecorded()
    {
        Assert.Equal(
            ["Spectre", "Nebula", "Proton", "Galactic Code", "Hypnosis", "Pastel", "Tsunami", "Canyon", "Deep Space", "Firewall", "Hokusai",
             "Lozenge", "Leopard", "Mamba", "Woodsman", "Invalid"],
            GarageCatalog.ContainerNamesNotFound.ToArray());
    }

    [Fact]
    public void ABadTable_IsRefusedWhenTheCatalogIsBuilt()
    {
        ImmutableArray<string> red = ["red"];
        ContainerPrize Crystals(string id = "c", double weight = 1.0, int rarity = 0, int amount = 100)
            => new(id, ContainerPrizeKind.Crystals, weight, rarity, amount, null, [], Name);
        ContainerPrize Paints(string id, ImmutableArray<string> ids) => new(id, ContainerPrizeKind.PaintPool, 1.0, 0, 0, null, ids, Name);

        Assert.NotNull(new ContainerCatalog(_garage, [Crystals()]));
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage, []));
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage, [Crystals(weight: 0.0)]));              // no weight
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage, [Crystals(rarity: 6)]));                // the client has 0..5
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage, [Crystals(amount: 0)]));                // no amount
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage, [Crystals("a"), Crystals("a")]));       // one id twice
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage, [Paints("p", ["no_such_paint"])]));
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage, [Paints("p", ["repair_kit"])]));        // a supply
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage, [Paints("p", ["smoky"])]));             // a turret
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage, [Paints("p", [])]));                    // empty pool
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage, [Paints("a", red), Paints("b", red)])); // one paint, two prizes
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage,
            [new ContainerPrize("s", ContainerPrizeKind.Supply, 1.0, 0, 5, "red", [], Name)]));                              // a paint is no supply
        Assert.Throws<InvalidOperationException>(() => new ContainerCatalog(_garage,
            [new ContainerPrize("k", ContainerPrizeKind.SkinPool, 1.0, 0, 0, null, ["no_such_skin"], Name)]));
    }
}
