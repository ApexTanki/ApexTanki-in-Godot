using Arena.Server.Options;
using Arena.Server.Persistence;
using Microsoft.Extensions.Logging.Abstractions;

namespace Arena.Server.Players;

/// <summary>One account whose experience a flush changed (or that got rank-up crystals).</summary>
public sealed record ExperienceFlushResult(string PlayerId, BattleXpChange Change);

/// <summary>
/// Writes the battle experience waiting in the <see cref="ExperienceLedger"/> to the accounts (docs/EXPERIENCE_2015.md §6):
/// one <see cref="PlayerRepository.ApplyBattleXpAsync"/> transaction per player, then the ledger forgets exactly what was
/// committed. A player whose write fails keeps their awards for the next flush — the database watermark makes the retry
/// harmless — and a player with no account row (deleted) has theirs dropped. Flushes run one at a time.
/// </summary>
public sealed class ExperienceService
{
    private readonly ExperienceLedger _ledger;
    private readonly PlayerRepository _players;
    private readonly ExperienceOptions _options;
    private readonly ILogger<ExperienceService> _logger;
    private readonly SemaphoreSlim _flushGate = new(1, 1);

    public ExperienceService(
        ExperienceLedger ledger,
        PlayerRepository players,
        ExperienceOptions? options = null,
        ILogger<ExperienceService>? logger = null)
    {
        _ledger = ledger;
        _players = players;
        _options = options ?? new ExperienceOptions();
        _logger = logger ?? NullLogger<ExperienceService>.Instance;
    }

    /// <summary>
    /// Writes what is waiting — for every player, or only <paramref name="playerIds"/> — and returns the accounts whose
    /// experience moved, in no particular order.
    /// </summary>
    public async Task<IReadOnlyList<ExperienceFlushResult>> FlushAsync(
        IReadOnlyCollection<string>? playerIds = null,
        CancellationToken cancellationToken = default)
    {
        await _flushGate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            var results = new List<ExperienceFlushResult>();
            foreach (var pending in _ledger.Snapshot(playerIds))
            {
                try
                {
                    var change = await _players.ApplyBattleXpAsync(
                        pending.PlayerId,
                        pending.Battles,
                        _options.PremiumXpPercent,
                        _options.ExtraXpPercent,
                        cancellationToken).ConfigureAwait(false);
                    if (change is null)
                    {
                        // No account (deleted, or a test player that never had one): nothing will ever take these.
                        foreach (var battle in pending.Battles)
                        {
                            _ledger.MarkApplied(pending.PlayerId, battle.BattleKey, battle.MaxSeq);
                        }

                        continue;
                    }

                    foreach (var (battleKey, appliedSeq) in change.AppliedSeq)
                    {
                        _ledger.MarkApplied(pending.PlayerId, battleKey, appliedSeq);
                    }

                    if (change.Changed || change.RewardCrystals > 0)
                    {
                        results.Add(new ExperienceFlushResult(pending.PlayerId, change));
                    }
                }
                catch (Exception ex) when (ex is not OperationCanceledException)
                {
                    // Kept in the ledger: the next flush tries again, and the watermark keeps a half-known commit from counting twice.
                    _logger.LogError(ex, "Writing the battle experience of {PlayerId} failed; it stays queued", pending.PlayerId);
                }
            }

            return results;
        }
        finally
        {
            _flushGate.Release();
        }
    }
}
