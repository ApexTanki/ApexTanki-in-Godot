using System.Text.Json.Serialization;
using Arena.Contracts.Players;

namespace Arena.Contracts.Garage;

// Containers (owner request of 2026-09-24: TankiVerse parity, DECISIONS C1-C4, docs/GARAGE_SPEC.md §10,
// docs/PROTOCOL.md "Garage containers"). REST only, like the rest of the garage.

/// <summary>
/// One container kind, listed in <c>GET /api/garage/catalog</c> → <c>containers</c>. The reference seeds exactly one,
/// <c>container_0</c> (server-main/gtanks.sql:145, <c>container_assortment</c>). <c>Category</c> is always
/// <c>"special"</c>: TankiVerse shows containers as garage items of type SPECIAL (client-main Lobby.as:1253-1293), so the
/// client can put the definition straight into its Special tab.
/// </summary>
public sealed record ContainerDefinitionDto(
    string Id,
    string Category,
    LocalizedTextDto Name,
    LocalizedTextDto Description);

/// <summary>
/// Body of <c>POST /api/garage/containers/open</c>. <c>Count</c> is 1, 5 or 15 (GiftView.as:113-127) and tolerates an
/// integral JSON float because the Godot client stores every JSON number as a float. <c>RequestId</c> is the client's
/// idempotency key (1-64 characters of <c>[A-Za-z0-9-]</c>, ASSUMPTION): the same id always answers the same opening.
/// </summary>
public sealed record OpenContainerRequest(
    string? ContainerId,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Count,
    string? RequestId);

/// <summary>Body of <c>POST /api/garage/containers/ack</c>: the opening whose reveal the player has seen to the end.</summary>
public sealed record ContainerAckRequest(string? RequestId);

/// <summary>
/// One reward of an opening, exactly as the server granted it.
/// <list type="bullet">
///   <item><c>Kind</c>: <c>crystals</c> | <c>supply</c> | <c>paint</c> | <c>skin</c> (docs/GARAGE_2017_2019_SPEC.md §6.9).</item>
///   <item><c>ItemId</c>: the target id (<c>crystals</c>, a catalog supply or paint id, or a catalog skin id such as
///   <c>firebird_xt</c>); <c>SourceItemId</c> is the Container.json <c>item_id</c> it was rolled as (<c>crystalls</c>,
///   <c>health</c>, <c>nefrit</c>, <c>flamethrower_xt</c>, …).</item>
///   <item><c>Count</c>: crystals or supply units; 0 for a paint (Container.json's own value); 1 for a skin.</item>
///   <item><c>Rarity</c>: 0..4, the pool entry's rarity (GiftsServices.java:138).</item>
///   <item><c>CompensationCrystals</c>: crystals paid instead of an item or skin the player already owned — price / 2
///   (GiftsServices.java:286-297); 0 otherwise.</item>
///   <item><c>Name</c>: the reward's display text, built by the server like the reference's <c>visualItemName</c>
///   (GiftsServices.java:199-220, 250-271).</item>
/// </list>
/// </summary>
public sealed record ContainerRewardDto(
    string Kind,
    string ItemId,
    string SourceItemId,
    int Count,
    int Rarity,
    int CompensationCrystals,
    LocalizedTextDto Name);

/// <summary>One persisted opening: what was opened and every reward, in the order the server rolled them.</summary>
public sealed record ContainerOpeningDto(
    string RequestId,
    string ContainerId,
    int Count,
    DateTime CreatedAtUtc,
    IReadOnlyList<ContainerRewardDto> Rewards);

/// <summary>
/// Success body of <c>POST /api/garage/containers/open</c>: the garage mutation shape (<c>player</c>, <c>garage</c>) plus the
/// opening. <c>Replayed</c> is true when the request id had already been answered: nothing was rolled, granted or spent
/// again and <c>Opening</c> is the stored one.
/// </summary>
public sealed record OpenContainerResponse(
    PlayerProfileDto Player,
    GarageStateDto Garage,
    ContainerOpeningDto Opening,
    bool Replayed);

/// <summary>Body of <c>GET /api/garage/containers/pending</c>: openings whose reveal was never acknowledged, oldest first.</summary>
public sealed record PendingContainerOpeningsDto(IReadOnlyList<ContainerOpeningDto> Openings);

/// <summary>Body of <c>POST /api/garage/containers/ack</c>.</summary>
public sealed record ContainerAckResponse(bool Ok);
