using Arena.Contracts.Garage;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Players;

namespace Arena.Server.Realtime;

/// <summary>
/// The premium account on the socket (owner request of 2026-10-25: the RSC premium, docs/PROTOCOL.md "Premium account"): what a
/// grant or the expiry sweep tells the player — <c>profile.updated</c> with (or without) <c>premiumUntilUtc</c>, <c>garage.updated</c>
/// when the premium paint came or went, and the battle roster's <c>premium</c> re-stamped so every client's premium rank icon
/// follows — the join's <c>premium</c> stamp, and the ×2 battle crystals of <see cref="PublishFinishAsync"/>.
/// </summary>
public sealed partial class WebSocketHub
{
    /// <summary>The premium reads (join stamp, results, <c>/addprem</c>); null in a hand-built hub, which then knows no premium.</summary>
    private readonly PremiumService? _premium;

    /// <summary><c>Experience:PremiumCrystalMultiplier</c> (at least 1): what a premium player's battle prize is multiplied by.</summary>
    private readonly int _premiumCrystalMultiplier;

    /// <summary>
    /// Announces a committed premium change of <paramref name="playerId"/>: <c>profile.updated</c> with <paramref name="profile"/>,
    /// then <c>garage.updated</c> with <paramref name="garage"/> when one is given (the paint was granted or taken back), both to
    /// that player alone when online; then the roster's <c>premium</c> re-stamped from the profile, with <c>battle.upserted</c>
    /// when it changed. Never throws: the change is committed either way.
    /// </summary>
    internal async Task PublishPremiumChangedAsync(string playerId, PlayerProfileDto profile, GarageStateDto? garage)
    {
        try
        {
            if (_registry.TryGetByPlayer(playerId, out var peer))
            {
                await FanOutAsync([peer], _registry.Serialize(MessageTypes.ProfileUpdated, new ProfileUpdatedPayload(profile)))
                    .ConfigureAwait(false);
                if (garage is not null)
                {
                    var state = _garage?.WithKitOffers(garage) ?? garage;
                    await FanOutAsync([peer], _registry.Serialize(MessageTypes.GarageUpdated, new GarageUpdatedPayload(state)))
                        .ConfigureAwait(false);
                }
            }

            await RestampPremiumAsync(playerId, profile.PremiumUntilUtc is not null).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Announcing the premium of {PlayerId} failed", playerId);
        }
    }

    /// <summary>The roster row of <paramref name="playerId"/> shows <paramref name="premium"/>; <c>battle.upserted</c> when it changed.</summary>
    private async Task RestampPremiumAsync(string playerId, bool premium)
    {
        if (_battles.UpdatePremium(playerId, premium) is { } roster)
        {
            await PublishBattleUpsertedAsync(roster).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// The joiner's rank (<see cref="ReadRankAsync"/>'s rules) and whether their premium runs, from the one account read — what
    /// <see cref="HandleBattleJoinAsync"/> stamps on the roster row.
    /// </summary>
    private async Task<(int Rank, bool Premium)> ReadRankAndPremiumAsync(string playerId, CancellationToken cancellationToken)
    {
        var record = await _players.GetByIdAsync(playerId, cancellationToken).ConfigureAwait(false);
        if (record is null)
        {
            return (Arena.Server.Battles.BattleService.RecruitRank, false);
        }

        return (Progression.RankIndexForTotalXp(record.TotalXp), _premium is not null && record.IsPremiumActive(_timeProvider.GetUtcNow().UtcDateTime));
    }

    /// <summary>
    /// Which of a finished round's players have their premium running at the round's end — judged then, not at the join, so a
    /// premium that ran out during the round pays no bonus. Best-effort: a failed read pays the plain prizes and is logged.
    /// </summary>
    private async Task<IReadOnlySet<string>> ReadPremiumAtFinishAsync(IEnumerable<string> playerIds, string battleId)
    {
        if (_premium is null)
        {
            return new HashSet<string>(StringComparer.Ordinal);
        }

        try
        {
            return await _premium.GetActiveAsync(playerIds, CancellationToken.None).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Reading the premium of the players of {BattleId} failed; the prizes are paid without the bonus", battleId);
            return new HashSet<string>(StringComparer.Ordinal);
        }
    }

    /// <summary>A premium player's battle prize: <paramref name="prize"/> × the multiplier, capped at the 32-bit balance.</summary>
    internal static int PremiumPrize(int prize, int multiplier)
        => (int)Math.Min((long)prize * Math.Max(1, multiplier), int.MaxValue);
}
