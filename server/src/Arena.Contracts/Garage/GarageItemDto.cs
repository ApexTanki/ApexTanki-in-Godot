using System.Text.Json.Serialization;

namespace Arena.Contracts.Garage;

/// <summary>
/// GarageItem (GARAGE_SPEC.md → Data model). <c>DiscountPercent</c> / <c>DiscountEndsAtUtc</c> are <c>null</c> when no sale
/// applies and <c>Paint</c> is <c>null</c> for everything but paints; these three are always written (never omitted) so the
/// wire shape matches the specification literally.
/// <para>
/// <c>Purchasable</c> (PROJECT_POLICY) is additive and, unlike the three above, OMITTED when null: every ordinary item
/// leaves it out (read as true), and only an item the garage never sells — one that only another system grants — carries
/// <c>"purchasable": false</c>. <c>POST /api/garage/buy</c> refuses such an item with 409 <c>not_for_sale</c>. No catalog
/// item is marked so at present.
/// </para>
/// <para>
/// <c>Skins</c> (turrets and hulls) is the addition of docs/GARAGE_2017_2019_SPEC.md §6.1, omitted when null like
/// <c>Purchasable</c>.
/// </para>
/// </summary>
public sealed record GarageItemDto(
    string Id,
    string Category,
    LocalizedTextDto Name,
    LocalizedTextDto Description,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.Never)] int? DiscountPercent,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.Never)] DateTime? DiscountEndsAtUtc,
    IReadOnlyList<ItemModificationDto> Modifications,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.Never)] PaintDto? Paint,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? Purchasable = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] IReadOnlyList<SkinDto>? Skins = null);
