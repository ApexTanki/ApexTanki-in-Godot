using System.Collections.Immutable;
using Arena.Contracts.Garage;

namespace Arena.Server.Garage.Containers;

/// <summary>
/// The prize list of the container as it stood at the end of 2018 (owner request of 2026-10-09; research and sources in
/// <c>docs/CONTAINERS_2018.md</c>). The developers never published odds, so the weights are an ASSUMPTION built from two things:
/// the official Black Friday 2017 list (which fixes WHAT can drop: 3 500 / 10 000 crystals, 125 of one supply, 100 of every supply,
/// 2 / 4 days of Premium, 5 gold boxes, a garage paint, a shop paint, one of five legendary paints, the animated Spectrum) and the
/// community's count of 534 openings (3 500 crystals 16.1 %; 10 000 crystals, 125 Double Armor / Double Damage / Repair Kit about
/// 10 % each; 125 Mine 4.9 %; 4 days of Premium 2.8 %; shop paint about 3 %, legendary paint about 1 %, Spectrum 0.2 %). What the
/// 2018 updates added is in the pools: the XT skins (June 7 onwards); the container-only paint batches (January 27, May 18, August 10,
/// October 15 / 30) were in them too until 2026-10-15, when the owner kept only the official garage paints (<see cref="Default"/>).
/// The weights add up to 100, so each reads as a percentage.
/// </summary>
public static class ContainerPrizes
{
    /// <summary>
    /// The XT skins that reached the container in 2018: Hornet and Railgun (June 7), Viking and Thunder (June 23), Mammoth and Vulcan
    /// (July), Wasp and Firebird (July, container only), Smoky (August 10), Twins and Ricochet (September 25), Shaft (October 16).
    /// </summary>
    public static ImmutableArray<string> XtSkins { get; } =
    [
        "hornet_xt", "railgun_xt", "viking_xt", "thunder_xt", "mammoth_xt", "vulcan_xt",
        "wasp_xt", "firebird_xt", "smoky_xt", "twins_xt", "ricochet_xt", "shaft_xt",
    ];

    /// <summary>
    /// The animated Claude paint (owner request of 2026-10-25): its own prize at the legendary reveal (wire rarity 4, orange), like the 2017
    /// animated Spectrum. Its share comes out of the garage-paint pool, so a container still gives a paint 15.3 % of the time.
    /// </summary>
    public const double ClaudePaintWeight = 0.5;

    /// <summary>
    /// The six LineageTanks legendary animated paints (owner request of 2026-10-25; client/deploy/paints/make_legendary_paints.cs).
    /// Never sold: one prize of their own at the legendary reveal (wire rarity 4, orange), one of the six at random. Its 0.6 came out of
    /// the legendary paint pool (1.5 to 0.9 in container_paints.json), so a container gives a legendary paint exactly as often as before.
    /// </summary>
    public const double LineageLegendaryWeight = 0.6;

    /// <summary>The six paints of <see cref="LineageLegendaryWeight"/>'s prize, in the order the garage lists them.</summary>
    public static ImmutableArray<string> LineageLegendaryPaints { get; } =
        ["bloodshard", "infernal_silk", "ember_synapse", "neon_mosaic", "phantom_static", "silver_dune"];

    /// <summary>
    /// The six rarity paint pools together (<see cref="GarageCatalog.ContainerPaintPools"/>): 15.3 (the owner's decision of 2026-10-15)
    /// less the Claude paint's share and the LineageTanks legendaries'. container_paints.json splits it common 4, uncommon 3.5, rare 3,
    /// epic 2.3, legendary 0.9, exotic 0.5.
    /// </summary>
    public const double PaintPoolsWeight = 15.3 - ClaudePaintWeight - LineageLegendaryWeight;

    /// <summary>The five supplies a "100x of all supplies" prize gives (everything but the gold box).</summary>
    public static ImmutableArray<string> BattleSupplies { get; } = ["repair_kit", "double_armor", "double_damage", "nitro", "mine"];

    /// <summary>
    /// The prize list. The garage-paint pool is every paint the garage sells (by catalog, so a paint added to the garage later joins it).
    /// Since 2026-10-15 it was the only paint prize: the owner kept only the official Tanki Online garage paints, so the container
    /// paints, the legendary five and the animated paints (all of the paints folder) left the game, and their 6.3 % went to this pool
    /// (9 + 3 + 1 + 2.3 = 15.3): a container still gives a paint as often as before. Since 2026-10-25 the animated Claude paint has
    /// 0.5 of that 15.3 as a prize of its own, revealed legendary (<see cref="ClaudePaintWeight"/>), and the garage-paint pool gave way to
    /// the owner's list of that day: six pools, common to exotic, of the Tanki wiki's paints (garage paints and paints of the paints
    /// folder; <see cref="GarageCatalog.ContainerPaintPools"/>), each revealed in its own rarity. A pool id the catalog does not have
    /// is left out of it.
    /// </summary>
    public static ImmutableArray<ContainerPrize> Default(GarageCatalog garage)
    {
        ArgumentNullException.ThrowIfNull(garage);
        var paintPools = GarageCatalog.ContainerPaintPools.Select(pool => Pool(
            "paint_" + pool.Name,
            ContainerPrizeKind.PaintPool,
            pool.Weight,
            pool.WireRarity,
            [.. pool.PaintIds.Where(id => garage.TryGet(id, out var item) && item.Category == GarageCategories.Paint)],
            PoolNames[pool.Name].En,
            PoolNames[pool.Name].Ru));

        return
        [
            Fixed("crystals_3500", ContainerPrizeKind.Crystals, 16.1, 0, 3_500, null, "3 500 crystals", "3 500 кристаллов"),
            Fixed("crystals_10000", ContainerPrizeKind.Crystals, 10.0, 1, 10_000, null, "10 000 crystals", "10 000 кристаллов"),
            Supply(garage, "repair_kit_125", 10.0, 0, 125, "repair_kit"),
            Supply(garage, "double_armor_125", 10.0, 0, 125, "double_armor"),
            Supply(garage, "double_damage_125", 10.0, 0, 125, "double_damage"),
            Supply(garage, "nitro_125", 4.9, 0, 125, "nitro"),
            Supply(garage, "mine_125", 4.9, 0, 125, "mine"),
            Fixed("all_supplies_100", ContainerPrizeKind.AllSupplies, 5.0, 1, 100, null, "100 of every supply", "По 100 каждого припаса"),
            Fixed("premium_2", ContainerPrizeKind.Premium, 5.0, 1, 2, null, "2 days of Premium", "2 дня Премиум-аккаунта"),
            Fixed("premium_4", ContainerPrizeKind.Premium, 2.8, 2, 4, null, "4 days of Premium", "4 дня Премиум-аккаунта"),
            Supply(garage, "gold_boxes_5", 5.0, 1, 5, "gold"),
            .. paintPools,
            Pool("paint_claude", ContainerPrizeKind.PaintPool, ClaudePaintWeight, 4, ["claude"], "The Claude paint", "Краска «Клод»"),
            Pool("paint_lineage_legendary", ContainerPrizeKind.PaintPool, LineageLegendaryWeight, 4, LineageLegendaryPaints,
                "A LineageTanks legendary paint", "Легендарная краска LineageTanks"),
            Pool("skin_xt", ContainerPrizeKind.SkinPool, 1.0, 5, XtSkins, "An XT skin", "XT-скин"),
        ];
    }

    /// <summary>What the reveal calls each rarity pool's prize.</summary>
    private static readonly Dictionary<string, (string En, string Ru)> PoolNames = new(StringComparer.Ordinal)
    {
        ["common"] = ("A common paint", "Обычная краска"),
        ["uncommon"] = ("An uncommon paint", "Необычная краска"),
        ["rare"] = ("A rare paint", "Редкая краска"),
        ["epic"] = ("An epic paint", "Эпическая краска"),
        ["legendary"] = ("A legendary paint", "Легендарная краска"),
        ["exotic"] = ("An exotic paint", "Экзотическая краска"),
    };

    private static ContainerPrize Fixed(string id, ContainerPrizeKind kind, double weight, int rarity, int amount, string? itemId, string en, string ru)
        => new(id, kind, weight, rarity, amount, itemId, [], new LocalizedTextDto(en, ru));

    private static ContainerPrize Pool(string id, ContainerPrizeKind kind, double weight, int rarity, ImmutableArray<string> ids, string en, string ru)
        => new(id, kind, weight, rarity, 0, null, ids, new LocalizedTextDto(en, ru));

    private static ContainerPrize Supply(GarageCatalog garage, string id, double weight, int rarity, int amount, string supplyId)
    {
        // "125 x Double Armor": the supply's own catalog name, so the reveal and the garage call it the same thing.
        var name = garage.TryGet(supplyId, out var supply)
            ? new LocalizedTextDto($"{amount} × {supply.Name.En}", $"{amount} × {supply.Name.Ru}")
            : new LocalizedTextDto($"{amount} × {supplyId}", $"{amount} × {supplyId}");
        return new ContainerPrize(id, ContainerPrizeKind.Supply, weight, rarity, amount, supplyId, [], name);
    }
}
