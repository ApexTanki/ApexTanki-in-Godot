using System.Text.Json.Serialization;

namespace Arena.Contracts.Garage;

/// <summary>
/// One modification level of a catalog item. Turrets have levels 0..4 (M0..M4), hulls levels 0..30 (owner rebalance of
/// 2026-11-05, GarageCatalog.HullLevels.cs), paints and supplies a single level 0.
/// <c>Stats</c> keys depend on the category (GARAGE_SPEC.md → Stats keys by category); empty for paints and supplies.
/// <para>
/// <c>Properties</c> (docs/RSC_PORT_SPEC.md D6) is the RSC client's modification-table row of the nine RSC turrets and the
/// seven RSC hulls (AS/alternativa/tanks/gui/ModTable.as), already in the RSC column order
/// (AS/alternativa/tanks/service/itempropertyparams/Nijazote.as:49-83); OMITTED when null — on hammer, vulcan, the striker,
/// paints and supplies.
/// </para>
/// </summary>
public sealed record ItemModificationDto(
    int Level,
    int Price,
    string MinRankId,
    IReadOnlyDictionary<string, double> Stats,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] IReadOnlyList<GaragePropertyDto>? Properties = null);

/// <summary>One column of the RSC client's modification table (AS/alternativa/tanks/gui/ModTable.as): the garage property
/// (ItemGarageProperty name), its shown value, and for DAMAGE the upper end of the range.</summary>
public sealed record GaragePropertyDto(
    string Property,
    double Value,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] double? To = null);
