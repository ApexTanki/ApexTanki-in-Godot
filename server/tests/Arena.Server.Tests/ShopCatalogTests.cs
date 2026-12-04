using System.Text.Json;
using Arena.Server.Garage;
using Arena.Server.Shop;
using Xunit;
namespace Arena.Server.Tests;
public sealed class ShopCatalogTests
{
    [Fact]
    public void CatalogHasOnlyRequestedCategories_AndNoImportedMerchantLinks()
    {
        var data = new ShopCatalog().Data;
        Assert.Equal(new[] { "battlepass", "containers", "crystals", "premium", "stars" }, data.Categories.Select(c => c.Id).Order().ToArray());
        // 25 until 2026-10-25, when the Claude bundle replaced the three special offers (crystal packs with Premium days).
        Assert.Equal(23, data.Offers.Length);
        Assert.DoesNotContain("http", JsonSerializer.Serialize(data), StringComparison.OrdinalIgnoreCase);
        Assert.All(data.Offers, o => Assert.InRange(o.Price, 0.01m, 1000m));
    }

    [Fact]
    public void TheOnlySpecialOffer_IsClaude_50000Crystals_30DaysOfPremium_25Containers_TheClaudePaint_AndTheHammersMagma_For29Usd()
    {
        // A special offer is a crystals offer that also gives Premium days (the client draws those as banners).
        var offer = Assert.Single(new ShopCatalog().Data.Offers, o => o.Category == "crystals" && o.PremiumDays > 0);
        Assert.Equal(("claude", "Claude"), (offer.Id, offer.Name));
        Assert.Equal((50_000, 0, 30, 25), (offer.Amount, offer.BonusCrystals, offer.PremiumDays, offer.Containers));
        Assert.Equal((29.00m, "USD"), (offer.Price, offer.Currency));
        Assert.Equal("claude", offer.PaintId);
        Assert.True(new GarageCatalog().TryGet("claude", out var paint) && paint.Category == GarageCategories.Paint);
        var effect = ShotEffectCatalog.Find(offer.ShotEffectId);
        Assert.NotNull(effect);
        Assert.Equal(("hammer", "magma"), (effect!.TurretId, effect.Variant));
    }

    [Fact]
    public void TheOfferReachesTheWire_WithItsBundleFields()
    {
        var offer = new ShopCatalog().Data.Offers.Single(o => o.Id == "claude");
        using var json = JsonDocument.Parse(JsonSerializer.Serialize(offer, Arena.Contracts.ArenaJson.Options));
        var root = json.RootElement;
        Assert.Equal("Claude", root.GetProperty("name").GetString());
        Assert.Equal(25, root.GetProperty("containers").GetInt32());
        Assert.Equal("claude", root.GetProperty("paintId").GetString());
        Assert.Equal("shot_hammer_magma", root.GetProperty("shotEffectId").GetString());
        Assert.Equal(30, root.GetProperty("premiumDays").GetInt32());
    }
}
