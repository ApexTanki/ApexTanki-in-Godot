using System.Collections.Frozen;
using System.Collections.Immutable;
using Arena.Contracts.Garage;

namespace Arena.Server.Garage;

/// <summary>
/// The paints of the owner's paints folder (owner request of 2026-10-06; docs/GARAGE_SPEC.md §12): imported by
/// <c>server/tools/garage/import_paints_folder.js</c>, generated into <c>GarageCatalog.FolderPaints.g.cs</c> from
/// <c>server/tools/garage/paints_folder.json</c>. They replace the 513 TLVK paints of 1.0.3b. Every one is a garage item that is never
/// sold (<see cref="GarageCatalogItem.Purchasable"/> false, so the garage lists it for its owner only) and reaches a player through
/// the container (when a prize pool names it, <see cref="Containers.ContainerPrizes"/>: the 2018 container) or the admin command <c>/addpaint</c>.
/// The price is the drop tier's price, else by the folder's own rarity; half of it is the duplicate payout.
/// <para>
/// From 2026-10-15 to 2026-10-25 there were none: the owner kept only the official Tanki Online garage paints, so <c>paints_folder.json</c>
/// says "removed" and <see cref="RemovedFolderPaintIds"/> names the ids the startup migration takes out of every garage
/// (<c>SqliteDatabase.RemoveRetiredPaintsAsync</c>, no refund). Holiday moved to the garage. Since 2026-10-25 the paints of the owner's
/// container list (the Tanki wiki's paints, regrouped into six rarities: <c>owner_container_paints.json</c>) are back, priced by their
/// rarity and dropped by the six pools of <see cref="ContainerPaintPools"/>; only the others stay removed.
/// </para>
/// <para>
/// The data lives in a nested class on purpose: <see cref="DefaultItems"/> is built by a static initialiser of
/// <c>GarageCatalog.cs</c>, and the order of static initialisers across the partial files of one type is not defined; a nested
/// class is initialised on first use, so the items below never see an empty table.
/// </para>
/// </summary>
public sealed partial class GarageCatalog
{
    /// <summary>Every folder paint, in the order of <c>paints_folder.json</c>.</summary>
    public static ImmutableArray<FolderPaintRow> FolderPaintRows => FolderData.Rows;

    /// <summary>The container's drop tiers, in the order of <c>container_tiers.json</c>.</summary>
    public static ImmutableArray<ContainerTierRow> ContainerTierRows => FolderData.Tiers;

    /// <summary>
    /// The container's paint pools of 2026-10-25, common to exotic (<c>container_paints.json</c>): each pool's wire rarity, weight,
    /// the price of its folder paints and its paint ids (garage paints and folder paints).
    /// </summary>
    public static ImmutableArray<ContainerTierRow> ContainerPaintPools => FolderData.Pools;

    /// <summary>
    /// The TLVK paints of 1.0.3b that are no longer in the game, with what their owners are refunded (the old tier price). A TLVK
    /// id the catalog still has is not in this table. The startup migration reads it (<c>SqliteDatabase.RemoveRetiredPaintsAsync</c>).
    /// </summary>
    internal static FrozenDictionary<string, int> RetiredTlvkPaintRefunds => FolderData.RetiredTlvk;

    /// <summary>
    /// The folder paints that left the game (owner request of 2026-10-15), empty while the folder's paints are in the catalog. Never
    /// reuse one of these ids for a new paint: the startup migration would delete it again at every start.
    /// </summary>
    public static ImmutableArray<string> RemovedFolderPaintIds => FolderData.Removed;

    /// <summary>True when <paramref name="paintId"/> is one of the folder paints.</summary>
    public static bool IsFolderPaint(string? paintId) => paintId is not null && FolderData.ById.ContainsKey(paintId);

    private static ImmutableArray<GarageCatalogItem> FolderPaintItems()
        => [.. FolderData.Rows.Select(row => new GarageCatalogItem(
            row.Id,
            GarageCategories.Paint,
            new LocalizedTextDto(row.NameEn, row.NameRu),
            new LocalizedTextDto(row.DescriptionEn, row.DescriptionRu),
            [new GarageModification(0, row.Price, "recruit", NoStats)],
            new PaintDto(row.Color, row.Color),
            Purchasable: false))];

    private static class FolderData
    {
        internal static readonly ImmutableArray<FolderPaintRow> Rows = [.. GeneratedFolderPaints()];
        internal static readonly ImmutableArray<string> Removed = [.. GeneratedRemovedFolderPaints()];
        internal static readonly ImmutableArray<ContainerTierRow> Tiers = [.. GeneratedContainerTiers()];
        internal static readonly ImmutableArray<ContainerTierRow> Pools = [.. GeneratedContainerPaintPools()];
        internal static readonly FrozenDictionary<string, FolderPaintRow> ById = Rows.ToFrozenDictionary(row => row.Id, StringComparer.Ordinal);
        internal static readonly FrozenDictionary<string, int> RetiredTlvk =
            GeneratedRetiredTlvkPaints().ToFrozenDictionary(row => row.Id, row => row.Refund, StringComparer.Ordinal);
    }
}
