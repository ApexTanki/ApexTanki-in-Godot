using System.Text.Json.Serialization;

namespace Arena.Contracts.Garage;

/// <summary>
/// Body of <c>POST /api/garage/upgrade</c> (docs/GARAGE_SPEC.md §1; docs/GARAGE_2017_2019_SPEC.md §6.3): buy the next
/// modification of the owned turret or hull <c>ItemId</c>. <c>ExpectedModification</c> is optional — the modification
/// the client shows as owned. When it is sent and the server holds another one, the request is refused with 409
/// <c>upgrade_state_changed</c> and nothing is charged: the same request arriving twice — a retry after a lost answer, a
/// second device — would otherwise buy M{n+1} and then M{n+2}.
/// A body without it (<c>{ "itemId" }</c>, every client before this field) is served as before. It tolerates an
/// integral JSON float, because the Godot client stores every JSON number as a float (see <see cref="BuySupplyRequest"/>).
/// </summary>
public sealed record GarageUpgradeRequest(
    string? ItemId,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? ExpectedModification = null);
