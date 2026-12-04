using Arena.Contracts.Players;

namespace Arena.Contracts.Garage;

// Promo codes (owner request of 2026-10-15: a promo code section in the shop and the code "UNLOCK"). REST only, like the garage:
// POST /api/shop/promo answers the garage mutation shape (player, garage) plus what the code gave.

/// <summary>Body of <c>POST /api/shop/promo</c>: the code the player typed, in any case, with or without spaces round it.</summary>
public sealed record RedeemPromoRequest(string? Code);

/// <summary>
/// What a redeemed promo code gave. <paramref name="Crystals"/> is the crystals actually added to the account (the rank-up
/// reward included, capped at the 32-bit maximum the balance can hold), <paramref name="Containers"/> the containers added to
/// <paramref name="ContainerId"/>'s stack (also capped by the stack's limit), <paramref name="RankId"/> the rank the code lifts
/// the player to (null for a code that does not touch the rank) and <paramref name="RankRaised"/> whether it changed anything
/// (a player who already stands there keeps their experience). <paramref name="PremiumDays"/> (owner request of 2026-10-25) is the
/// days of Premium the code added, null — absent — for a code that gives none.
/// </summary>
public sealed record PromoRewardDto(
    string Code,
    int Crystals,
    int Containers,
    string? ContainerId,
    string? RankId,
    bool RankRaised,
    int? PremiumDays = null);

/// <summary>Success body of <c>POST /api/shop/promo</c>: the garage mutation shape plus the code's reward.</summary>
public sealed record RedeemPromoResponse(PlayerProfileDto Player, GarageStateDto Garage, PromoRewardDto Promo);
