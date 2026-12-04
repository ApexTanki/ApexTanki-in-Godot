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
        Assert.Equal(22, data.Offers.Length);
        Assert.DoesNotContain("http", JsonSerializer.Serialize(data), StringComparison.OrdinalIgnoreCase);
        Assert.All(data.Offers, o => Assert.InRange(o.Price, 0.01m, 1000m));
    }

    [Fact]
    public void ThereIsNoSpecialOffer()
    {
        // A special offer is a crystals offer that also gives Premium days (the client draws those as banners).
        Assert.DoesNotContain(new ShopCatalog().Data.Offers, o => o.Category == "crystals" && o.PremiumDays > 0);
    }
}
