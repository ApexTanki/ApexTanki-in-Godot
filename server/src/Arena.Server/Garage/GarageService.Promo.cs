using System.Globalization;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Garage.Containers;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Shop;

namespace Arena.Server.Garage;

/// <summary>
/// Outcome of <see cref="GarageService.RedeemPromoCodeAsync"/>: <see cref="Response"/> (committed) or <see cref="ErrorCode"/>
/// (nothing written). <see cref="RankBefore"/> / <see cref="RankAfter"/> are the 1-based rank indexes either side, which the
/// realtime hub needs to refresh a battle's roster.
/// </summary>
public sealed record PromoRedeemResult(string? ErrorCode, RedeemPromoResponse? Response, int RankBefore, int RankAfter)
{
    public bool IsSuccess => Response is not null;

    public static PromoRedeemResult Fail(string errorCode) => new(errorCode, null, 0, 0);
}

public sealed partial class GarageService
{
    /// <summary>
    /// Redeems a promo code for <paramref name="playerId"/> (the shop's "Promo code" section, owner request of 2026-10-15).
    /// One transaction: the code's one use per account is recorded in <c>player_grants</c> (a second try is
    /// <c>promo_already_used</c> and changes nothing), the rank is lifted to the code's rank when the account stands below it
    /// with the rank-up crystals of <see cref="ScoreRules.RankUpReward"/> exactly as <c>/addscore</c> pays them, the crystals are
    /// added (capped at the 32-bit balance) and the containers are added to their stack (capped at
    /// <see cref="ContainerCatalog.MaxContainerStack"/>). A code with premium days (owner request of 2026-10-25) adds them through
    /// <see cref="PremiumSql.GrantPremiumDaysAsync"/> in the same transaction, the premium paint and the welcome greeting with them.
    /// An unknown code is <c>promo_invalid</c>.
    /// </summary>
    public async Task<PromoRedeemResult> RedeemPromoCodeAsync(string playerId, string? code, CancellationToken cancellationToken)
    {
        if (!PromoCodes.TryFind(code, out var promo))
        {
            return PromoRedeemResult.Fail(ErrorCodes.PromoInvalid);
        }

        return await RedeemPromoAsync(playerId, promo, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>The redemption of one known code (<see cref="PromoCodes.All"/>; a test hands in a code of its own).</summary>
    internal async Task<PromoRedeemResult> RedeemPromoAsync(string playerId, PromoCodeDefinition promo, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(promo);
        PromoRewardDto? reward = null;
        var rankBefore = 0;
        var rankAfter = 0;
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                await using (var grant = tx.CreateCommand(
                    "INSERT OR IGNORE INTO player_grants (player_id, grant_id, granted_at_utc) VALUES (@player, @grant, @at);"))
                {
                    grant.Parameters.AddWithValue("@player", tx.PlayerId);
                    grant.Parameters.AddWithValue("@grant", promo.GrantId);
                    grant.Parameters.AddWithValue("@at", UtcNow.ToString("O", CultureInfo.InvariantCulture));
                    if (await grant.ExecuteNonQueryAsync(ct).ConfigureAwait(false) != 1)
                    {
                        return ErrorCodes.PromoAlreadyUsed;
                    }
                }

                var xpBefore = tx.Player.TotalXp;
                var xpAfter = promo.RankId is null ? xpBefore : Math.Max(xpBefore, Progression.ThresholdForRank(promo.RankId));
                var rankUpCrystals = ScoreRules.RankUpReward(xpBefore, xpAfter);
                var crystalsBefore = tx.Player.Crystals;
                var crystalsAfter = (int)Math.Min((long)crystalsBefore + rankUpCrystals + promo.Crystals, int.MaxValue);
                await using (var update = tx.CreateCommand("UPDATE players SET total_xp = @xp, crystals = @crystals WHERE id = @player;"))
                {
                    update.Parameters.AddWithValue("@xp", xpAfter);
                    update.Parameters.AddWithValue("@crystals", crystalsAfter);
                    update.Parameters.AddWithValue("@player", tx.PlayerId);
                    await update.ExecuteNonQueryAsync(ct).ConfigureAwait(false);
                }

                var held = await tx.GetContainerQuantityAsync(promo.ContainerId, ct).ConfigureAwait(false);
                var added = Math.Clamp(ContainerCatalog.MaxContainerStack - held, 0, promo.Containers);
                if (added > 0)
                {
                    await tx.AddContainersAsync(promo.ContainerId, added, ct).ConfigureAwait(false);
                }

                if (promo.PremiumDays > 0)
                {
                    await tx.GrantPremiumDaysAsync(promo.PremiumDays, UtcNow, ct).ConfigureAwait(false);
                }

                rankBefore = Progression.RankIndexForTotalXp(xpBefore);
                rankAfter = Progression.RankIndexForTotalXp(xpAfter);
                reward = new PromoRewardDto(promo.Code, crystalsAfter - crystalsBefore, added, promo.ContainerId, promo.RankId,
                    RankRaised: xpAfter != xpBefore, PremiumDays: promo.PremiumDays > 0 ? promo.PremiumDays : null);
                return null;
            },
            cancellationToken).ConfigureAwait(false);

        if (!outcome.IsSuccess || reward is null)
        {
            return PromoRedeemResult.Fail(outcome.ErrorCode ?? ErrorCodes.InternalError);
        }

        var response = new RedeemPromoResponse(outcome.Player!.ToProfile(UtcNow), WithKitOffers(outcome.State!), reward);
        return new PromoRedeemResult(null, response, rankBefore, rankAfter);
    }
}
