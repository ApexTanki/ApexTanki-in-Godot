namespace Arena.Contracts.Garage;

/// <summary>Body of <c>POST /api/garage/buy</c> and <c>/equip</c> (<c>/upgrade</c>: <see cref="GarageUpgradeRequest"/>).</summary>
public sealed record GarageItemRequest(string? ItemId);
