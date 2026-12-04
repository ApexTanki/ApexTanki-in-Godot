using System.Collections.Frozen;
using System.Collections.Immutable;
using Arena.Contracts.Garage;

namespace Arena.Server.Garage;

/// <summary>
/// Skin type ids on the wire (<see cref="SkinDto.Type"/>), each with its own icon (docs/GARAGE_2017_2019_SPEC.md §4.1 S8,
/// §5.10): XT and Legacy (LC), two of the types of Tanki Online's skins page of 18 Aug 2019, and Tanki X XT (TX), the
/// <c>tx_xt</c> skin of the TL folder, which is a model of its own. Since 2026-10-15 (owner request: "on weapons and tanks, in
/// the skin selection leave only Legacy, XT and Tanki X XT skins") there are no others: Prime (<c>pr</c>), Demonic
/// (<c>dc</c>), Ultra (<c>ut</c>) and Dark (<c>dk</c>) left the catalog, and
/// <see cref="Persistence.SqliteDatabase.RetiredSkinRefunds"/> lists their ids for the startup migration that refunds their
/// owners. Never give a new skin one of those type letters or an id of that table: the cleanup would delete it again at
/// every start.
/// </summary>
public static class GarageSkinTypes
{
    public const string Xt = "xt";
    public const string Legacy = "lc";

    /// <summary>
    /// Tanki X XT (the TL skin <c>tx_xt</c>, "XT (Tanki X)"): the id is <c>&lt;item&gt;_tx</c>, a hull or turret model of its
    /// own (docs/GARAGE_2017_2019_SPEC.md §4.4.1). Added 2026-10-15 for the hulls wasp, hornet, hunter, viking, titan and the
    /// turrets smoky, twins, railgun, thunder; those 9 skins were removed on the owner's request of 2026-10-25 ("remove tanki x
    /// skins for hulls / weapons") and are refunded (<see cref="Persistence.SqliteDatabase.RetiredSkinRefunds"/>), so no skin of
    /// the catalog has this type. The type stays for the generator and the client's type icon.
    /// </summary>
    public const string TankiXXt = "tx";
}

/// <summary>
/// One skin (server-side model; see <see cref="SkinDto"/>): a look for the turret or hull <paramref name="ItemId"/>, the
/// same on all four modifications (docs/GARAGE_2017_2019_SPEC.md §4.1 S9), that changes no number (S1), needs no rank and
/// fits every modification (S2). <paramref name="Id"/> is <c>&lt;item&gt;_&lt;type&gt;</c>.
/// <paramref name="Price"/> is the crystal price of the skins window — Arena's own way to a skin beside the containers
/// (§4.3, ASSUMPTION A-SK-1, owner decision OD-9; Tanki Online sold no skin for crystals, S6) — and null for a skin that is
/// only granted.
/// </summary>
public sealed record GarageSkin(
    string Id,
    string ItemId,
    string Type,
    LocalizedTextDto Name,
    LocalizedTextDto Description,
    int? Price)
{
    public SkinDto ToDto() => new(Id, Type, Name, Description, Price);
}

/// <summary>
/// The skins of the garage (docs/GARAGE_2017_2019_SPEC.md §4): since 2026-10-25 the 30 of two types — XT for all 18 items and
/// Legacy for 12 of them (the 4 the EN wiki page of 18 Aug 2019 lists and 8 more from the TL folder). The rest of the 56 of
/// 2026-10-06 (Prime, Demonic, Ultra, Dark; removed 2026-10-15) and the 9 Tanki X XT skins of 2026-10-15 (removed 2026-10-25,
/// owner: "remove tanki x skins for hulls / weapons") are gone and refunded (<see cref="Persistence.SqliteDatabase.RetiredSkinRefunds"/>). The rows are generated into
/// <c>GarageCatalog.Skins.g.cs</c> by <c>server/tools/garage/generate_garage.js</c> from
/// <c>server/tools/garage/skins.json</c>, which holds each row's sources: the names as the two wiki pages head them
/// ([SKINS-EN], [SKINS-RU]) — a Tanki X XT skin is "&lt;Item&gt; XT (Tanki X)", the name the TL configs give it — the Tanki
/// Online descriptions as the TLVK Reload configs carry them (<c>GR\tlvk_skin_texts.txt</c>), and the price —
/// TankiVerse's <c>skins_assortment</c> price (<c>TV\server-main\gtanks.sql:476-508</c>) where it sells the skin, the
/// TankiVerse price of the skin's type otherwise (XT 5 000, Legacy 2 000; ASSUMPTION A-SK-2), Tanki X XT 5 000 like XT
/// (ASSUMPTION A-SK-8).
/// <para>
/// A skin is not a <see cref="GarageCatalogItem"/>: it has no modifications, no rank and no stats, is never equipped by
/// <c>POST /api/garage/equip</c> and is never discounted — TankiVerse charges <c>skinToBuy.getPrice()</c> as listed
/// (<c>TV\server-main\…\skin\SkinSystem.java:37-56</c>). It rides on its item's catalog record instead
/// (<see cref="GarageItemDto.Skins"/>, §6.1). The table is the same for every <see cref="GarageCatalog"/> instance, so
/// the lookups are static.
/// </para>
/// </summary>
public sealed partial class GarageCatalog
{
    /// <summary>Every skin, in the order of spec §4.2: XT for the 18 items, then Legacy.</summary>
    public static ImmutableArray<GarageSkin> Skins { get; } = [.. GeneratedSkins()];

    private static readonly FrozenDictionary<string, GarageSkin> SkinsById =
        Skins.ToFrozenDictionary(skin => skin.Id, StringComparer.Ordinal);

    private static readonly FrozenDictionary<string, ImmutableArray<GarageSkin>> SkinsByItem =
        Skins.GroupBy(skin => skin.ItemId, StringComparer.Ordinal)
            .ToFrozenDictionary(group => group.Key, group => group.ToImmutableArray(), StringComparer.Ordinal);

    /// <summary>The wire records of <see cref="SkinsByItem"/>, built once: the catalog answer shares them.</summary>
    private static readonly FrozenDictionary<string, IReadOnlyList<SkinDto>> SkinDtosByItem =
        SkinsByItem.ToFrozenDictionary(
            pair => pair.Key,
            pair => (IReadOnlyList<SkinDto>)[.. pair.Value.Select(skin => skin.ToDto())],
            StringComparer.Ordinal);

    public static bool TryGetSkin(string? skinId, out GarageSkin skin)
    {
        if (skinId is not null && SkinsById.TryGetValue(skinId, out var found))
        {
            skin = found;
            return true;
        }

        skin = null!;
        return false;
    }

    /// <summary>
    /// The skins of one turret or hull, in the order its skins window lists them after "Standard settings" (§5.6): XT,
    /// Legacy. Empty for anything else.
    /// </summary>
    public static ImmutableArray<GarageSkin> SkinsOf(string? itemId)
        => itemId is not null && SkinsByItem.TryGetValue(itemId, out var skins) ? skins : [];

    /// <summary><see cref="SkinsOf"/> as the catalog publishes it (<see cref="GarageItemDto.Skins"/>); null — omitted — for an item without skins.</summary>
    private static IReadOnlyList<SkinDto>? SkinDtosOf(string itemId)
        => SkinDtosByItem.TryGetValue(itemId, out var skins) ? skins : null;

    /// <summary>
    /// The skin <paramref name="skinId"/> when it is a skin of <paramref name="itemId"/>, else null: what a mounted-skin
    /// id read from storage must pass before a battle publishes it (<c>GarageLoadoutSource</c>, §6.7.1).
    /// </summary>
    public static string? SkinOfItemOrNull(string? skinId, string itemId)
        => TryGetSkin(skinId, out var skin) && string.Equals(skin.ItemId, itemId, StringComparison.Ordinal) ? skin.Id : null;
}
