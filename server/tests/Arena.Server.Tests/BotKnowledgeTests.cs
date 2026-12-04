using System.Text.Json;
using Arena.Server.Bots;
using Arena.Server.Garage;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The bots' weapon and hull knowledge (bot plan phase 9): each turret's and hull's qualitative role, merged with the
/// garage catalog's own numbers. The knowledge file carries no number of its own (owner rule: game numbers come from the
/// project's catalogs; the AI's tuning numbers live in Bots:Expert, BotTuning).
/// </summary>
public sealed class BotKnowledgeTests
{
    private static readonly GarageCatalog Catalog = new();

    [Fact]
    public void EveryTurretAndHullOfTheCatalog_HasARole_AndNothingElseDoes()
    {
        var knowledge = BotKnowledge.Load(Catalog);

        Assert.Equal(Ids(GarageCategories.Turret), knowledge.TurretIds.Order(StringComparer.Ordinal));
        Assert.Equal(Ids(GarageCategories.Hull), knowledge.HullIds.Order(StringComparer.Ordinal));
        Assert.Equal(12, knowledge.TurretIds.Count);
        Assert.Equal(7, knowledge.HullIds.Count);
    }

    [Theory]
    [InlineData("firebird", BotRangeClass.Melee, BotDelivery.Stream)]
    [InlineData("freeze", BotRangeClass.Melee, BotDelivery.Stream)]
    [InlineData("isida", BotRangeClass.Melee, BotDelivery.Lock)]
    [InlineData("hammer", BotRangeClass.Short, BotDelivery.Projectile)]
    [InlineData("twins", BotRangeClass.Short, BotDelivery.Projectile)]
    [InlineData("ricochet", BotRangeClass.Short, BotDelivery.Projectile)]
    [InlineData("smoky", BotRangeClass.Medium, BotDelivery.Hitscan)]
    [InlineData("vulcan", BotRangeClass.Medium, BotDelivery.Spinup)]
    [InlineData("thunder", BotRangeClass.Medium, BotDelivery.Splash)]
    [InlineData("railgun", BotRangeClass.Long, BotDelivery.ChargedBeam)]
    [InlineData("shaft", BotRangeClass.Long, BotDelivery.Scope)]
    [InlineData("striker", BotRangeClass.Long, BotDelivery.Projectile)]
    public void ATurretsRole_IsItsRangeClassAndDelivery(string turret, BotRangeClass range, BotDelivery delivery)
    {
        var model = BotKnowledge.Load(Catalog).Turret(turret, 0);

        Assert.Equal((range, delivery), (model.Range, model.Delivery));
    }

    [Theory]
    [InlineData("wasp", BotHullWeight.Light)]
    [InlineData("hornet", BotHullWeight.Light)]
    [InlineData("hunter", BotHullWeight.Medium)]
    [InlineData("viking", BotHullWeight.Medium)]
    [InlineData("dictator", BotHullWeight.Medium)]
    [InlineData("titan", BotHullWeight.Heavy)]
    [InlineData("mammoth", BotHullWeight.Heavy)]
    public void AHullsRole_IsItsWeightClass(string hull, BotHullWeight weight)
        => Assert.Equal(weight, BotKnowledge.Load(Catalog).Hull(hull, 0).Weight);

    [Fact]
    public void TheModels_CarryTheCatalogsOwnNumbers_ForEveryModification()
    {
        var knowledge = BotKnowledge.Load(Catalog);
        foreach (var item in Catalog.ByCategory(GarageCategories.Turret))
            for (var level = 0; level <= item.MaxLevel; level++)
            {
                var stats = item.Modifications[level].Stats;
                var model = knowledge.Turret(item.Id, level);
                Assert.Equal((item.Id, level), (model.TurretId, model.Modification));
                Assert.Equal(stats["damageMin"], model.DamageMin);
                Assert.Equal(stats["damageMax"], model.DamageMax);
                Assert.Equal(stats["reloadSeconds"], model.ReloadSeconds);
                Assert.Equal(stats["turnSpeed"] * Math.PI / 180, model.TurnSpeedRadians, 9);
                Assert.Equal(stats["turnAcceleration"] * Math.PI / 180, model.TurnAccelerationRadians, 9);
            }

        foreach (var item in Catalog.ByCategory(GarageCategories.Hull))
            for (var level = 0; level <= item.MaxLevel; level++)
            {
                var stats = item.Modifications[level].Stats;
                var model = knowledge.Hull(item.Id, level);
                Assert.Equal((item.Id, level, stats["armor"], stats["speed"]), (model.HullId, model.Modification, model.Armor, model.Speed));
            }
    }

    [Fact]
    public void TheKnowledgeFile_HoldsNoNumberAtAll()
    {
        using var document = JsonDocument.Parse(BotKnowledge.ReadFile());

        var numbers = new List<string>();
        Walk(document.RootElement, "$", numbers);

        Assert.Empty(numbers);
    }

    [Fact]
    public void AnUnknownTurretOrModification_FallsBackToTheCatalogsFirst_InsteadOfThrowing()
    {
        var knowledge = BotKnowledge.Load(Catalog);

        Assert.Equal("smoky", knowledge.Turret("no_such_gun", 0).TurretId);
        Assert.Equal(4, knowledge.Turret("railgun", 9).Modification); // clamped to M4, the top modification (owner 2026-10-25)
        Assert.Equal("hunter", knowledge.Hull(null, 0).HullId);
    }

    private static string[] Ids(string category)
        => Catalog.ByCategory(category).Select(item => item.Id).Order(StringComparer.Ordinal).ToArray();

    private static void Walk(JsonElement element, string path, List<string> numbers)
    {
        switch (element.ValueKind)
        {
            case JsonValueKind.Number: numbers.Add(path); break;
            case JsonValueKind.Object:
                foreach (var property in element.EnumerateObject()) Walk(property.Value, path + "." + property.Name, numbers);
                break;
            case JsonValueKind.Array:
                var index = 0;
                foreach (var item in element.EnumerateArray()) Walk(item, $"{path}[{index++}]", numbers);
                break;
        }
    }
}
