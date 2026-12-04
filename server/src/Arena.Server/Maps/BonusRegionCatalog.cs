using System.Collections.Immutable;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;

namespace Arena.Server.Maps;

/// <summary>
/// One <c>&lt;bonus-region&gt;</c> of a map's XML, in Godot space (metres; a Tanki point (x, y, z) is (x, z, −y) × 0.01):
/// <paramref name="Index"/> is its 0-based position among the file's bonus regions — the client's <c>Collectibles/Bonus_%03d</c>
/// node number (it numbers its drop zones in the same order) — <paramref name="Types"/> are the bonus names it can hold, which
/// <see cref="MapRegistry"/> maps from the XML's spellings (<c>health</c>, <c>double_armor</c>, <c>double_damage</c>, <c>nitro</c>,
/// <c>crystal</c>, <c>gold</c>) and
/// <paramref name="Modes"/> the battle modes it is used in (<c>DM</c>, <c>TDM</c>, <c>CTF</c>, <c>CP</c>), <paramref name="Min"/>
/// / <paramref name="Max"/> are the region's box and <paramref name="Release"/> the point a box is dropped from: the region's XY centre,
/// 20 m above its top (<c>getSpawnPostitonGold</c>, server-main/.../battles/bonuses/BonusesSpawnService.java:444-450).
/// <paramref name="Name"/> is the XML's <c>name</c> attribute (null without one): the crystal regions that share a name are one
/// crystal zone (owner request of 2026-11-04, <see cref="BonusRegionCatalog.CrystalRegions"/>); nothing else reads it.
/// </summary>
public sealed record BonusRegionDefinition(
    int Index,
    IReadOnlyList<string> Types,
    IReadOnlyList<string> Modes,
    Vector3Dto Min,
    Vector3Dto Max,
    Vector3Dto Release,
    string? Name = null)
{
    /// <summary>True for a gold region: one whose <see cref="Types"/> contain <see cref="BonusKinds.Gold"/>.</summary>
    public bool IsGold => Types.Contains(BonusKinds.Gold);

    /// <summary>Whether the region is used in battles of <paramref name="mode"/> (FlashTanki filters every drop by it, Battle.kt).</summary>
    public bool UsedIn(BattleMode mode) => Modes.Contains(mode.ToString());
}

/// <summary>The bonus regions of one map, in the order of its XML.</summary>
public sealed record MapBonusRegions(string MapId, IReadOnlyList<BonusRegionDefinition> Regions);

/// <summary>
/// Every map's bonus regions (the server-driven gold box, docs/DROP_ZONES_SPEC.md "Gold box", and the four supply crate
/// kinds, docs/SUPPLIES_SPEC.md §8), read from the map XML files by <see cref="MapRegistry"/>; never supplied by a
/// player. A region lists the bonus types it can hold and the battle modes it is used in; like FlashTanki
/// (<c>battle.map.bonuses.filter { it.types.contains(..) &amp;&amp; it.modes.contains(battle mode) }</c>, Battle.kt) the lookups take
/// the battle's mode, so a deathmatch never drops into a region that only a control-point battle uses.
/// </summary>
public sealed class BonusRegionCatalog
{
    /// <summary>The four supply crate kinds (<see cref="BonusKinds"/>), in the reference's slot order; each is also the bonus type name <see cref="MapRegistry"/> maps the XML's spelling to.</summary>
    public static readonly ImmutableArray<string> SupplyKinds = [BonusKinds.Health, BonusKinds.DoubleArmor, BonusKinds.DoubleDamage, BonusKinds.Nitro];

    private readonly Dictionary<string, ImmutableArray<BonusRegionDefinition>> _maps;

    /// <summary>The regions of the embedded map files (<see cref="MapRegistry.Embedded"/>).</summary>
    public BonusRegionCatalog() : this(MapRegistry.Embedded.BonusRegions) { }

    public BonusRegionCatalog(IEnumerable<MapBonusRegions> maps)
    {
        ArgumentNullException.ThrowIfNull(maps);
        _maps = new Dictionary<string, ImmutableArray<BonusRegionDefinition>>(StringComparer.Ordinal);
        foreach (var map in maps)
        {
            if (map is null || string.IsNullOrWhiteSpace(map.MapId) || map.Regions is null)
                throw new InvalidOperationException("Invalid bonus region catalog entry.");
            if (map.Regions.Any(r => r is null || r.Types is null || r.Modes is null || !Finite(r.Min) || !Finite(r.Max) || !Finite(r.Release)))
                throw new InvalidOperationException($"Bonus region catalog entry {map.MapId} has an invalid region.");
            // The document order numbers the regions (the client's zones are index-aligned to it); a lookup keeps it.
            if (!_maps.TryAdd(map.MapId, [.. map.Regions.OrderBy(r => r.Index)]))
                throw new InvalidOperationException($"Bonus region catalog lists {map.MapId} twice.");
        }
    }

    /// <summary>The map ids the catalog knows.</summary>
    public IReadOnlyCollection<string> MapIds => _maps.Keys;

    /// <summary>Every region of <paramref name="mapId"/> whatever it holds or is used in, in document order. Empty for a map the catalog does not know.</summary>
    public ImmutableArray<BonusRegionDefinition> Regions(string? mapId)
        => mapId is not null && _maps.TryGetValue(mapId, out var regions) ? regions : [];

    /// <summary>
    /// The gold regions of <paramref name="mapId"/> for a battle of <paramref name="mode"/>, in document order: the regions
    /// whose types contain <c>gold</c> and whose modes contain <paramref name="mode"/>. Empty for a map without one or a map
    /// the catalog does not know (the reference then logs "Regions for gold do not exist" and drops nothing,
    /// BonusesSpawnService.java:200-203).
    /// </summary>
    public ImmutableArray<BonusRegionDefinition> GoldRegions(string? mapId, BattleMode mode)
        => [.. Regions(mapId).Where(r => r.IsGold && r.UsedIn(mode))];

    /// <summary>
    /// The regions of <paramref name="mapId"/> that can hold a crate of <paramref name="kind"/> (a <see cref="SupplyKinds"/>
    /// value) in a battle of <paramref name="mode"/>, in document order — the reference's <c>healthsRegions</c> /
    /// <c>armorsRegions</c> / <c>damagesRegions</c> / <c>nitrosRegions</c>. A region that lists two kinds is in both lists. Empty
    /// for a kind the map has no region of, a map the catalog does not know, or gold.
    /// </summary>
    public ImmutableArray<BonusRegionDefinition> SupplyRegions(string? mapId, string kind, BattleMode mode)
        => kind is not null && SupplyKinds.Contains(kind) ? [.. Regions(mapId).Where(r => r.Types.Contains(kind) && r.UsedIn(mode))] : [];

    /// <summary>
    /// The crystal regions of <paramref name="mapId"/> for a battle of <paramref name="mode"/>, in document order: the regions whose
    /// types contain <see cref="BonusKinds.Crystal"/> and whose modes contain <paramref name="mode"/> (owner request of 2026-11-04,
    /// the Christmas map's blue-outlined zones). The regions that share a <see cref="BonusRegionDefinition.Name"/> make one zone.
    /// Empty for a map without one or a map the catalog does not know.
    /// </summary>
    public ImmutableArray<BonusRegionDefinition> CrystalRegions(string? mapId, BattleMode mode)
        => [.. Regions(mapId).Where(r => r.Types.Contains(BonusKinds.Crystal) && r.UsedIn(mode))];

    private static bool Finite(Vector3Dto? v)
        => v is not null && double.IsFinite(v.X) && double.IsFinite(v.Y) && double.IsFinite(v.Z);
}
