using Arena.Server.Garage.Containers;

namespace Arena.Server.Shop;

/// <summary>
/// One promo code (owner request of 2026-10-15). <paramref name="RankId"/> lifts the account to that rank's experience
/// threshold when it stands below it (null: the rank is not touched), <paramref name="Crystals"/> is added to the balance and
/// <paramref name="Containers"/> to the stack of <paramref name="ContainerId"/>. <paramref name="PremiumDays"/> (owner request of
/// 2026-10-25) adds that many days of Premium — with the premium paint and the welcome greeting, in the redemption's one transaction;
/// 0 gives none. Every account can redeem a code once.
/// </summary>
public sealed record PromoCodeDefinition(string Code, string? RankId, int Crystals, int Containers, string ContainerId, int PremiumDays = 0)
{
    /// <summary><c>player_grants.grant_id</c> of this code's one use per account.</summary>
    public string GrantId => "promo:" + Code.ToLowerInvariant();
}

/// <summary>
/// The promo codes the shop's "Promo code" section accepts. A new code is one more entry here: the redemption (one use per
/// account, all rewards in one transaction) is <see cref="Garage.GarageService.RedeemPromoCodeAsync"/>'s and does not change.
/// </summary>
public static class PromoCodes
{
    /// <summary>The longest text looked at; anything longer cannot be a code.</summary>
    public const int MaxCodeLength = 64;

    /// <summary>
    /// <c>UNLOCK</c>: Legend, 999 999 999 crystals and 9 999 containers, for any player (owner request of 2026-10-15).
    /// The container is the game's one kind, <see cref="ContainerCatalog.DefaultContainerId"/>.
    /// </summary>
    public static PromoCodeDefinition Unlock { get; } = new("UNLOCK", "legend", 999_999_999, 9_999, ContainerCatalog.DefaultContainerId);

    public static IReadOnlyList<PromoCodeDefinition> All { get; } = [Unlock];

    /// <summary>Finds a code by what a player typed: spaces round it and its case do not matter.</summary>
    public static bool TryFind(string? typed, out PromoCodeDefinition definition)
    {
        var text = typed?.Trim();
        if (!string.IsNullOrEmpty(text) && text.Length <= MaxCodeLength)
        {
            foreach (var candidate in All)
            {
                if (string.Equals(candidate.Code, text, StringComparison.OrdinalIgnoreCase))
                {
                    definition = candidate;
                    return true;
                }
            }
        }

        definition = null!;
        return false;
    }
}
