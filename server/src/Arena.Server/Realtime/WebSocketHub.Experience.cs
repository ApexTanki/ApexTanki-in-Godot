using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Players;

namespace Arena.Server.Realtime;

/// <summary>
/// Battle experience on the socket (docs/EXPERIENCE_2015.md §6-§7): the flush of the ledger into the accounts
/// (<see cref="ExperienceFlusher"/> runs it every <c>Experience:FlushIntervalMs</c>) and what each committed change tells the
/// player — <c>profile.updated</c> with the new totals, <c>profile.rank.up</c> when the rank rose (every rank crossed, the
/// crystals credited), and the battle roster's rank re-stamped. <c>/addscore</c> and promo codes announce their changes the
/// same way (<see cref="PublishProgressAsync"/>). The client is only ever told: it never sends experience.
/// </summary>
public sealed partial class WebSocketHub
{
    private readonly ExperienceService? _experienceService;

    /// <summary>
    /// Writes the waiting battle experience — every player's, or only <paramref name="playerIds"/>' — and announces each change.
    /// Returns how many accounts changed. A server built without an <see cref="ExperienceService"/> (a hand-built test hub)
    /// writes nothing.
    /// </summary>
    public async Task<int> FlushExperienceAsync(
        IReadOnlyCollection<string>? playerIds = null,
        CancellationToken cancellationToken = default)
    {
        if (_experienceService is null)
        {
            return 0;
        }

        var changes = await _experienceService.FlushAsync(playerIds, cancellationToken).ConfigureAwait(false);
        foreach (var (playerId, change) in changes)
        {
            await PublishProgressAsync(
                playerId, change.Before.TotalXp, change.After.ToProfile(_timeProvider.GetUtcNow().UtcDateTime), change.RewardCrystals, RankUpSources.Battle)
                .ConfigureAwait(false);
        }

        return changes.Count;
    }

    /// <summary>
    /// Announces a committed change of <paramref name="playerId"/>'s experience: <c>profile.updated</c> with
    /// <paramref name="profile"/>, then <c>profile.rank.up</c> when the rank rose from the rank of
    /// <paramref name="totalXpBefore"/>, then — when the rank changed either way and the player sits in a battle — the
    /// roster's rank and <c>battle.upserted</c>. Never throws: the change is committed either way.
    /// </summary>
    internal async Task PublishProgressAsync(
        string playerId,
        int totalXpBefore,
        PlayerProfileDto profile,
        int rewardCrystals,
        string source)
    {
        try
        {
            var rankBefore = Progression.RankIndexForTotalXp(totalXpBefore);
            var rankAfter = Progression.RankIndexForTotalXp(profile.TotalXp);
            var crossed = ExperienceRules.RanksCrossed(totalXpBefore, profile.TotalXp);
            if (_registry.TryGetByPlayer(playerId, out var peer))
            {
                await FanOutAsync([peer], _registry.Serialize(MessageTypes.ProfileUpdated, new ProfileUpdatedPayload(profile)))
                    .ConfigureAwait(false);
                if (!crossed.IsEmpty)
                {
                    var ranks = crossed
                        .Select(index => Progression.RankIds[index - 1])
                        .Select(id => new RankDto(id, Progression.RankNameForId(id),
                            Progression.RankIndex(id) >= Progression.RankCount ? 1 : 0))
                        .ToArray();
                    await FanOutAsync([peer], _registry.Serialize(MessageTypes.ProfileRankUp, new ProfileRankUpPayload(
                        profile, rankBefore, rankAfter, ranks, rewardCrystals, source)))
                        .ConfigureAwait(false);
                }
            }

            if (rankAfter != rankBefore && _battles.UpdateRank(playerId, rankAfter) is { } roster)
            {
                await PublishBattleUpsertedAsync(roster).ConfigureAwait(false);
            }

            if (!crossed.IsEmpty)
            {
                _logger.LogInformation(
                    "{PlayerId} reached rank {Rank} ({Source}): {Before} -> {After} xp, +{Reward} crystals",
                    playerId, Progression.RankIds[rankAfter - 1], source, totalXpBefore, profile.TotalXp, rewardCrystals);
            }
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Announcing the experience of {PlayerId} failed", playerId);
        }
    }

    /// <summary>The <c>source</c> of <c>profile.rank.up</c>.</summary>
    internal static class RankUpSources
    {
        public const string Battle = "battle";
        public const string AddScore = "addscore";
        public const string Promo = "promo";
    }
}
