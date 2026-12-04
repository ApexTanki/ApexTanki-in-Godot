using System.Collections.Immutable;
using Arena.Contracts.Garage;
using Arena.Server.Players;

namespace Arena.Server.Garage;

/// <summary>Kind ids of a product kit (docs/KITS_SPEC.md §1).</summary>
public static class GarageKitKinds
{
    /// <summary>Turrets, hulls and paints sold together at 22–60 %.</summary>
    public const string Tank = "tank";

    /// <summary>N of each of the five supplies at 50–80 %; always on sale.</summary>
    public const string Supply = "supply";
}

/// <summary>One item of a kit: the catalog item, the modification the kit gives it and how many (units of a supply).</summary>
public sealed record GarageKitItem(string ItemId, int Modification, int Quantity);

/// <summary>A row of the generated table (GarageCatalog.Kits.g.cs): what the wiki lists, before it is checked against the catalog.</summary>
internal sealed record GarageKitRow(
    string Id,
    string Kind,
    string NameEn,
    string NameRu,
    int Discount,
    int MinRank,
    ImmutableArray<GarageKitItem> Items,
    ImmutableArray<string> Omitted);

/// <summary>
/// A product kit (docs/KITS_SPEC.md): items grouped and sold at a discount. <paramref name="MinRankId"/> is the rank the kit
/// can be bought from — below the ranks of its items, which is the point of a kit — and <paramref name="RotationGroup"/> the
/// one period of the rotation (of <see cref="GarageKitCatalog.RotationGroups"/>) a tank kit is on offer in. <paramref name="Omitted"/>
/// names the wiki items this garage has no item for; the kit is sold without them.
/// </summary>
public sealed record GarageKit(
    string Id,
    string Kind,
    LocalizedTextDto Name,
    LocalizedTextDto Description,
    int DiscountPercent,
    string MinRankId,
    ImmutableArray<GarageKitItem> Items,
    int RotationGroup,
    ImmutableArray<string> Omitted)
{
    public bool IsSupplyKit => Kind == GarageKitKinds.Supply;

    public KitDefinitionDto ToDto()
        => new(Id, Kind, Name, Description, DiscountPercent, MinRankId, [.. Items.Select(i => new KitItemDto(i.ItemId, i.Modification, i.Quantity))]);
}

/// <summary>
/// The product kits of Tanki Online (docs/KITS_SPEC.md; https://tankionline.fandom.com/wiki/Product_Kits), checked against
/// a <see cref="GarageCatalog"/>. The rows are <c>server/tools/garage/kits.json</c> generated into
/// <c>GarageCatalog.Kits.g.cs</c>; everything computed from them lives here:
/// <list type="bullet">
/// <item>the rank a tank kit asks for: two ranks under the highest turret or hull in it (RSC's own kit ranks sit about there,
/// the wiki's rank columns are empty), so a kit really "allows buying items before the rank is high enough";</item>
/// <item>the rotation: a tank kit is on offer for one 14-day period of every three, the periods counted from Thursday
/// 30 October 2014, the day the system started; supply kits never leave.</item>
/// </list>
/// An item the catalog does not have is dropped from its kit and a kit left with nothing is dropped, so a catalog built
/// for a test never carries a half-valid kit.
/// </summary>
public sealed partial class GarageKitCatalog
{
    /// <summary>How far under its best turret or hull a tank kit's rank gate sits.</summary>
    public const int RankGateMargin = 2;

    private readonly ImmutableArray<GarageKit> _kits;
    private readonly ImmutableDictionary<string, GarageKit> _byId;
    private readonly ImmutableArray<KitDefinitionDto> _definitions;

    public GarageKitCatalog(GarageCatalog catalog)
    {
        ArgumentNullException.ThrowIfNull(catalog);
        var built = new List<GarageKit>();
        foreach (var row in Rows())
        {
            var items = ImmutableArray.CreateBuilder<GarageKitItem>();
            foreach (var item in row.Items)
            {
                if (catalog.TryGet(item.ItemId, out var found))
                {
                    // kits.json gives a hull its wiki M_k; since 2026-11-05 a hull has levels (M_k → level round(7.5 k)).
                    var level = found.Category == GarageCategories.Hull
                        ? GarageCatalog.HullLevelOfOldModification(item.Modification)
                        : item.Modification;
                    items.Add(item with { Modification = Math.Clamp(level, 0, found.MaxLevel) });
                }
            }

            if (items.Count == 0)
            {
                continue;
            }

            var isSupply = row.Kind == GarageKitKinds.Supply;
            var rank = isSupply
                ? Math.Clamp(row.MinRank, 1, Progression.RankIds.Count)
                : Math.Max(1, HighestRank(catalog, items) - RankGateMargin);
            built.Add(new GarageKit(
                row.Id,
                row.Kind,
                new LocalizedTextDto(row.NameEn, row.NameRu),
                isSupply ? SupplyDescription : TankDescription,
                row.Discount,
                Progression.RankIds[rank - 1],
                items.ToImmutable(),
                0,
                row.Omitted));
        }

        // The rotation groups go round the tank kits in rank order, so every stretch of ranks has kits in every period.
        var order = built
            .Where(k => !k.IsSupplyKit)
            .OrderBy(k => Progression.RankIndex(k.MinRankId))
            .ThenBy(k => ListedSum(catalog, k))
            .ThenBy(k => k.Id, StringComparer.Ordinal)
            .Select((k, index) => (k.Id, Group: index % RotationGroups))
            .ToDictionary(x => x.Id, x => x.Group, StringComparer.Ordinal);
        _kits = [.. built.Select(k => k.IsSupplyKit ? k : k with { RotationGroup = order[k.Id] })];
        _byId = _kits.ToImmutableDictionary(k => k.Id, k => k, StringComparer.Ordinal);
        _definitions = [.. _kits.Select(k => k.ToDto())];
    }

    private static readonly LocalizedTextDto TankDescription = new(
        "A set of items sold together at a discount: the turret, hull and paint of the kit come at the modifications shown.",
        "Набор предметов по сниженной цене: башня, корпус и краска комплекта — сразу в указанных модификациях.");

    private static readonly LocalizedTextDto SupplyDescription = new(
        "A set of supplies sold together at a discount: the same number of each supply.",
        "Набор припасов по сниженной цене: одинаковое количество каждого припаса.");

    /// <summary>Every kit: the tank kits in the wiki's order, then the supply kits.</summary>
    public ImmutableArray<GarageKit> All => _kits;

    /// <summary>The wire definitions of <see cref="All"/>, built once.</summary>
    public ImmutableArray<KitDefinitionDto> Definitions => _definitions;

    public bool TryGet(string? kitId, out GarageKit kit)
    {
        if (kitId is not null && _byId.TryGetValue(kitId, out var found))
        {
            kit = found;
            return true;
        }

        kit = null!;
        return false;
    }

    // ── rotation ─────────────────────────────────────────────────────────────────

    /// <summary>The index of the rotation period <paramref name="nowUtc"/> falls in (0 before the epoch).</summary>
    public static int PeriodIndex(DateTime nowUtc)
        => (int)Math.Max(0, Math.Floor((nowUtc - RotationEpochUtc).TotalDays / RotationPeriodDays));

    /// <summary>The end of rotation period <paramref name="period"/>: the Thursday the offered kits change on.</summary>
    public static DateTime PeriodEndUtc(int period) => RotationEpochUtc.AddDays((period + 1L) * RotationPeriodDays);

    /// <summary>True when <paramref name="kit"/> is in the rotation of <paramref name="period"/> (a supply kit always is).</summary>
    public static bool IsInRotation(GarageKit kit, int period)
        => kit.IsSupplyKit || period % RotationGroups == kit.RotationGroup;

    // ── ranks and sums ───────────────────────────────────────────────────────────

    /// <summary>The 1-based ladder index of the best turret or hull of a tank kit (of any item when it holds none).</summary>
    private static int HighestRank(GarageCatalog catalog, IEnumerable<GarageKitItem> items)
    {
        var turretsAndHulls = 0;
        var any = 0;
        foreach (var item in items)
        {
            if (!catalog.TryGet(item.ItemId, out var found))
            {
                continue;
            }

            var rank = Progression.RankIndex(found.MinRankId(item.Modification));
            any = Math.Max(any, rank);
            if (GarageCategories.IsTankPart(found.Category))
            {
                turretsAndHulls = Math.Max(turretsAndHulls, rank);
            }
        }

        return turretsAndHulls > 0 ? turretsAndHulls : Math.Max(1, any);
    }

    /// <summary>The kit's items at their listed prices, no sale and no kit discount (the order of the rotation groups).</summary>
    private static long ListedSum(GarageCatalog catalog, GarageKit kit)
    {
        long sum = 0;
        foreach (var item in kit.Items)
        {
            if (catalog.TryGet(item.ItemId, out var found))
            {
                sum += (long)found.KitPrice(item.Modification) * item.Quantity;
            }
        }

        return sum;
    }
}
