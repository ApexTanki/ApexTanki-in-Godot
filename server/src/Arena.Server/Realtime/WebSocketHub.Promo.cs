using Arena.Contracts.Players;
using Arena.Server.Players;

namespace Arena.Server.Realtime;

/// <summary>
/// What a redeemed promo code (<c>POST /api/shop/promo</c>, owner request of 2026-10-15) tells the realtime side: the top bar
/// of the player's other windows follows with <c>profile.updated</c>, and when the code changed the rank of a player who sits in
/// a battle the roster row is re-stamped and <c>battle.upserted</c> goes out — the same two things <c>/addscore</c> does
/// (<c>RunAddScoreAsync</c>, docs/CHAT_COMMANDS_SPEC.md §3.4). The REST answer already carries the new profile; this is for the
/// socket's audience.
/// </summary>
public sealed partial class WebSocketHub
{
    /// <remarks>
    /// Since the 2015 experience work (docs/EXPERIENCE_2015.md §7) a raise also sends <c>profile.rank.up</c>, through the one
    /// announcement every experience change uses (<see cref="PublishProgressAsync"/>). The code lifts the experience to the
    /// rank's threshold and credits <see cref="ScoreRules.RankUpReward"/> for it, so both are worked out from the two ranks.
    /// </remarks>
    public async Task PublishPromoRedeemedAsync(string playerId, PlayerProfileDto profile, int rankBefore, int rankAfter)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        ArgumentNullException.ThrowIfNull(profile);
        // The code never lowers experience: below the new rank's threshold before, at or above it after.
        var before = rankAfter > rankBefore
            ? Progression.Thresholds[Math.Clamp(rankBefore, 1, Progression.RankCount) - 1]
            : profile.TotalXp;
        var reward = rankAfter > rankBefore ? ScoreRules.RankUpReward(before, profile.TotalXp) : 0;
        // Already guarded: it never throws, the code is redeemed and committed either way. The profile.updated it sends carries
        // premiumUntilUtc / premiumWelcome too, so a code's premium days need no second frame (owner request of 2026-10-25).
        await PublishProgressAsync(playerId, before, profile, reward, RankUpSources.Promo).ConfigureAwait(false);
        try
        {
            await RestampPremiumAsync(playerId, profile.PremiumUntilUtc is not null).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Re-stamping the premium of {PlayerId} after a promo code failed", playerId);
        }
    }
}
