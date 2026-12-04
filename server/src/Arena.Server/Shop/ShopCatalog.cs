using System.Security.Claims;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Realtime;
using Arena.Server.Auth;
using Arena.Server.Garage;
using Arena.Server.Http;
using Arena.Server.Realtime;

namespace Arena.Server.Shop;

public sealed record ShopCategory(string Id, string Name, string Description);

/// <summary>
/// One shop offer: <paramref name="Amount"/> of its category's unit, plus what it adds. A crystals offer with Premium days is a
/// special offer (the client's banners). The one special offer since 2026-10-25 (owner request: it replaced the three crystal packs
/// with Premium days) is the "Claude" bundle: <paramref name="Containers"/> containers, the paint <paramref name="PaintId"/> and
/// the shot effect <paramref name="ShotEffectId"/> on top of its crystals and Premium days; <paramref name="Name"/> is its title.
/// </summary>
public sealed record ShopOffer(
    string Id, string Category, int Amount, int BonusCrystals, int PremiumDays, decimal Price, string Currency,
    string? Name = null, int Containers = 0, string? PaintId = null, string? ShotEffectId = null);

public sealed record ShopCatalogData(ShopCategory[] Categories, ShopOffer[] Offers);

public sealed class ShopCatalog
{
    public ShopCatalogData Data { get; }
    public ShopCatalog()
    {
        using var file = typeof(ShopCatalog).Assembly.GetManifestResourceStream("Arena.Server.Shop.catalog.json")!;
        Data = JsonSerializer.Deserialize<ShopCatalogData>(file, ArenaJson.Options)!;
        var allowed = new HashSet<string>(["crystals", "containers", "stars", "battlepass", "premium"]);
        var garage = new GarageCatalog();
        if (Data.Categories.Length != 5 || Data.Categories.Any(c => !allowed.Remove(c.Id))
            || Data.Offers.Any(o => o.Amount <= 0 || o.Price <= 0 || o.Currency != "USD" || o.Containers < 0
                || !Data.Categories.Any(c => c.Id == o.Category)
                || (o.PaintId is not null && !(garage.TryGet(o.PaintId, out var paint) && paint.Category == GarageCategories.Paint))
                || (o.ShotEffectId is not null && ShotEffectCatalog.Find(o.ShotEffectId) is null))
            || Data.Offers.Select(o => o.Id).Distinct().Count() != Data.Offers.Length)
            throw new InvalidDataException("Invalid shop catalog.");
    }
}

public static class ShopEndpoints
{
    public static IEndpointRouteBuilder MapShopEndpoints(this IEndpointRouteBuilder app)
    {
        app.MapGet("/api/shop/catalog", (ShopCatalog catalog) => ApiResults.Ok(new
        {
            catalog.Data.Categories, catalog.Data.Offers, CheckoutEnabled = false,
        })).AllowAnonymous();
        // No third-party merchant links or client-asserted purchase grants. A configured
        // payment adapter and verified idempotent fulfillment are required before enabling checkout.
        // The shop's "Promo code" section (owner request of 2026-10-15): POST /api/shop/promo { code } (Bearer) answers
        // { player, garage, promo } like every garage mutation. Status mapping: 400 validation_failed (unreadable body) /
        // promo_invalid (a code the server does not know), 409 promo_already_used (one use per account), 401.
        app.MapPost("/api/shop/promo", RedeemPromoAsync).RequireAuthorization();
        return app;
    }

    private static async Task<IResult> RedeemPromoAsync(
        HttpContext context,
        ClaimsPrincipal user,
        GarageService garage,
        WebSocketHub hub,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var request = await ApiResults.ReadBodyAsync<Arena.Contracts.Garage.RedeemPromoRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        var result = await garage.RedeemPromoCodeAsync(playerId, request.Code, cancellationToken).ConfigureAwait(false);
        if (!result.IsSuccess)
        {
            return result.ErrorCode switch
            {
                ErrorCodes.Unauthorized => ApiResults.Unauthorized(),
                ErrorCodes.PromoAlreadyUsed => ApiResults.Conflict(result.ErrorCode),
                ErrorCodes.PromoInvalid => ApiResults.BadRequest(result.ErrorCode),
                _ => ApiResults.Error(StatusCodes.Status500InternalServerError, result.ErrorCode ?? ErrorCodes.InternalError),
            };
        }

        await hub.PublishPromoRedeemedAsync(playerId, result.Response!.Player, result.RankBefore, result.RankAfter).ConfigureAwait(false);
        return ApiResults.Ok(result.Response);
    }
}
