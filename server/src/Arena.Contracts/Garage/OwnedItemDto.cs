namespace Arena.Contracts.Garage;

/// <summary>An owned turret / hull / paint and its current modification level.</summary>
public sealed record OwnedItemDto(string ItemId, int Modification);
