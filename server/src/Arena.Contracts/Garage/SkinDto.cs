using System.Text.Json.Serialization;

namespace Arena.Contracts.Garage;

/// <summary>
/// One skin of a turret or hull, in the catalog (docs/GARAGE_2017_2019_SPEC.md §4, §6.1): <c>GarageItemDto.skins</c>.
/// <c>Type</c> is <c>"xt"</c>, <c>"lc"</c> (Legacy) or <c>"tx"</c> (Tanki X XT) — the three type icons of §5.10; since
/// 2026-10-15 no other type is published (<c>"pr"</c> Prime, <c>"dc"</c> Demonic, <c>"ut"</c> Ultra and <c>"dk"</c> Dark left
/// the game). <c>Price</c> is the crystal price of the skins window (owner decision OD-9) and <c>null</c> — written, not
/// omitted — for a skin that is not sold.
/// </summary>
public sealed record SkinDto(
    string Id,
    string Type,
    LocalizedTextDto Name,
    LocalizedTextDto Description,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.Never)] int? Price);

/// <summary>
/// <c>GarageStateDto.skins</c> (docs/GARAGE_2017_2019_SPEC.md §6.2): the skin ids the player owns and, per turret or hull
/// id, the one mounted on it. An item without an entry in <c>Mounted</c> wears its standard look.
/// </summary>
public sealed record GarageSkinsStateDto(IReadOnlyList<string> Owned, IReadOnlyDictionary<string, string> Mounted)
{
    /// <summary>Nothing owned, nothing mounted.</summary>
    public static GarageSkinsStateDto Empty { get; } = new([], new Dictionary<string, string>(0, StringComparer.Ordinal));
}
