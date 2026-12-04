using System.Text.Json.Serialization;

namespace Arena.Contracts.Garage;

/// <summary>
/// The RSC re-mount delay of a player in a battle (docs/BATTLE_LIFECYCLE.md "Garage in battle", owner decision r12): the
/// seconds left before an in-battle mount of a turret (<c>TurretSec</c>) or a hull (<c>HullSec</c>) is unlocked again, 0
/// when free — RSC's <c>delayMountWeaponInSec</c> / <c>delayMountArmorInSec</c> of the garage init
/// (K/client/UserSocket.kt:722; AS/obfuscation/nubezeqyr/Ruvetuki.as:20-45), which seed the client's countdowns
/// (AS/alternativa/tanks/service/delaymountcategory/Mylafisu.as:34-47). Paints have none.
/// </summary>
public sealed record RemountDelayDto(int TurretSec, int HullSec);

/// <summary>
/// GarageState (GARAGE_SPEC.md): owned items, equipped ids and supply quantities (only ids with quantity &gt; 0).
/// <para>
/// <c>Containers</c> (owner request of 2026-09-24: TankiVerse parity, GARAGE_SPEC.md §10): container id → how many the player
/// holds, only ids with a count &gt; 0, exactly like <c>Supplies</c>. Always written (<c>{}</c> when none); an older caller that
/// constructs the record without it gets the empty map.
/// </para>
/// <para>
/// <c>Skins</c> (docs/GARAGE_2017_2019_SPEC.md §6.2): the owned and mounted skins. Always written, empty when there is
/// nothing, with the same init-default pattern as <c>Containers</c>.
/// </para>
/// <para>
/// <c>Kits</c> (docs/KITS_SPEC.md §4): the product kits on offer to this player at this moment, with the price each costs
/// now. Always written, <c>[]</c> when none, with the same init-default pattern as <c>Containers</c>; filled by
/// <c>GarageService.WithKitOffers</c>, because the offers depend on the moment and the player.
/// </para>
/// <para>
/// <c>RemountDelay</c> (<see cref="RemountDelayDto"/>): <c>GET /api/garage/me</c> only, while the player sits in a battle —
/// the seeds of the in-battle garage's re-mount countdowns, read once when that garage opens (RSC sends them with the
/// garage init only, K/client/UserSocket.kt:722). Omitted everywhere else, the mutation answers included.
/// </para>
/// </summary>
public sealed record GarageStateDto(
    IReadOnlyList<OwnedItemDto> Items,
    EquippedDto Equipped,
    IReadOnlyDictionary<string, int> Supplies,
    IReadOnlyDictionary<string, int>? Containers = null,
    GarageSkinsStateDto? Skins = null,
    IReadOnlyList<KitOfferDto>? Kits = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] RemountDelayDto? RemountDelay = null)
{
    private static readonly IReadOnlyDictionary<string, int> NoContainers = new Dictionary<string, int>(0, StringComparer.Ordinal);

    public IReadOnlyDictionary<string, int> Containers { get; init; } = Containers ?? NoContainers;
    public GarageSkinsStateDto Skins { get; init; } = Skins ?? GarageSkinsStateDto.Empty;
    public IReadOnlyList<KitOfferDto> Kits { get; init; } = Kits ?? [];
    public GarageSkinsStateDto ShotEffects { get; init; } = GarageSkinsStateDto.Empty;

    /// <summary>
    /// The three protection-module slots (protection modules design notes): always three entries,
    /// the module id in a filled slot and null in an empty one.
    /// </summary>
    public IReadOnlyList<string?> Resistances { get; init; } = [null, null, null];
}
