using System.Text.Json.Serialization;

namespace Arena.Contracts.Garage;

/// <summary>
/// One item of a product kit (docs/KITS_SPEC.md §3): <c>ItemId</c> of a catalog turret, hull, paint or supply, the
/// <c>Modification</c> the kit gives it (0 for a paint or a supply) and the <c>Quantity</c> (1, or the number of units of a supply).
/// </summary>
public sealed record KitItemDto(string ItemId, int Modification, int Quantity);

/// <summary>
/// A product kit as the catalog lists it (<c>GarageCatalogDto.Kits</c>, docs/KITS_SPEC.md §3): the fixed part — what is
/// in it, the discount and the rank it asks for. What a kit costs a player, and whether it is on offer to them now, is
/// <see cref="KitOfferDto"/> in the garage state.
/// </summary>
/// <param name="Kind"><c>"tank"</c> (turrets, hulls, paints) or <c>"supply"</c> (N of each supply).</param>
/// <param name="DiscountPercent">The kit's own discount on the sum of its items (the wiki's 22–80 %).</param>
/// <param name="MinRankId">The rank id the kit can be bought from; players below it can still look at it.</param>
public sealed record KitDefinitionDto(
    string Id,
    string Kind,
    LocalizedTextDto Name,
    LocalizedTextDto Description,
    int DiscountPercent,
    string MinRankId,
    IReadOnlyList<KitItemDto> Items);

/// <summary>
/// A kit that is on offer to the player now (<c>GarageStateDto.Kits</c>, docs/KITS_SPEC.md §4): in the rotation of the
/// moment and — for a tank kit — still cheaper than buying what the player lacks of it one by one. <c>FullPrice</c> is
/// the sum of the items at their prices of this moment (the sale included) and <c>Price</c> that sum after the kit's discount,
/// the amount <c>POST /api/garage/kits/buy</c> charges. <c>ExpiresAtUtc</c> is the end of the rotation period of a tank
/// kit, <c>null</c> for a supply kit and when the rotation is off; always written.
/// </summary>
public sealed record KitOfferDto(
    string KitId,
    int FullPrice,
    int Price,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.Never)] DateTime? ExpiresAtUtc);

/// <summary>
/// Body of <c>POST /api/garage/kits/buy</c> (docs/KITS_SPEC.md §5). <c>ExpectedPrice</c> is the price the player was shown; a
/// different price on the server answers <c>kit_price_changed</c> and charges nothing, so a sale ending or an item bought
/// meanwhile cannot take more than was agreed. Null asks nothing. Tolerates an integral JSON float like
/// <see cref="BuySupplyRequest"/>.
/// </summary>
public sealed record KitBuyRequest(
    string? KitId,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? ExpectedPrice = null);
