using Arena.Contracts.Players;

namespace Arena.Contracts.Garage;

/// <summary>Success body of every garage mutation: the updated profile (crystals) and the full garage state.</summary>
public sealed record GarageActionResponse(PlayerProfileDto Player, GarageStateDto Garage);
