namespace Arena.Contracts.Garage;

/// <summary>
/// Body of <c>GET /api/garage/catalog</c>. <c>Containers</c> lists the container kinds (owner request of 2026-09-24:
/// TankiVerse parity, GARAGE_SPEC.md §10) beside the items, so <c>Items</c> keeps holding only what can be bought; always
/// written (<c>[]</c> when none). <c>Kits</c> lists the product kits (docs/KITS_SPEC.md §3) the same way: their fixed
/// content only, always written; which of them are on offer to a player, and at what price, is <c>GarageStateDto.Kits</c>.
/// </summary>
public sealed record GarageCatalogDto(
    IReadOnlyList<GarageItemDto> Items,
    DateTime ServerTimeUtc,
    IReadOnlyList<ContainerDefinitionDto>? Containers = null,
    IReadOnlyList<KitDefinitionDto>? Kits = null)
{
    public IReadOnlyList<ContainerDefinitionDto> Containers { get; init; } = Containers ?? [];

    public IReadOnlyList<KitDefinitionDto> Kits { get; init; } = Kits ?? [];
}
