using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Persistence;
using Microsoft.Extensions.Logging.Abstractions;

namespace Arena.Server.Players;

/// <summary>One player whose premium the expiry sweep closed: the account and garage after the paint was taken back.</summary>
public sealed record PremiumExpiry(PlayerRecord Player, GarageStateDto Garage);

/// <summary>
/// The premium account (owner request of 2026-10-25: the RSC premium, docs/PROTOCOL.md "Premium account"). The premium is the
/// absolute end in <c>player_premium.until_utc</c> — RSC's seconds-left counter that drains only while online is not copied — and
/// it is running while that end lies later than this service's clock (<see cref="TimeProvider"/>, so tests move it). It gives ×2
/// battle crystals (<c>WebSocketHub.PublishFinishAsync</c>), +50 % experience (<see cref="PlayerRepository.ApplyBattleXpAsync"/>),
/// the premium rank icons (<c>premium</c> on the roster, results and battle chat) and the paint <see cref="PaintId"/> while it runs.
/// <para>
/// Every grant — a container prize, a promo code, <c>/addprem</c> — goes through <see cref="PremiumSql.GrantPremiumDaysAsync"/> inside
/// one garage transaction, so the days, the paint and the welcome greeting are written together; <see cref="GrantDaysAsync"/> is that
/// path for a caller with no transaction of its own. <see cref="ExpireDueAsync"/> is the sweep <see cref="PremiumExpiryService"/>
/// runs every minute: it takes the paint back from every premium that ran out.
/// </para>
/// </summary>
public sealed class PremiumService
{
    /// <summary>
    /// The premium paint, given while the premium runs (the ProTLVK colormap <c>special/Premium.jpg</c>, GarageCatalog). Not
    /// <c>premium</c>: that id is on the owner's removed folder-paint list, which the startup migration strips from every garage.
    /// </summary>
    public const string PaintId = "premium_account";

    /// <summary>The most days one <c>/addprem</c> may give (ten years); fewer than one day is refused.</summary>
    public const int MaxGrantDays = 3650;

    /// <summary>The error a sweep body answers for a premium a grant extended in the meantime: nothing is written.</summary>
    private const string StillRunning = "premium_still_running";

    private readonly SqliteDatabase _database;
    private readonly GarageRepository _garage;
    private readonly TimeProvider _timeProvider;
    private readonly ILogger<PremiumService> _logger;

    public PremiumService(
        SqliteDatabase database,
        GarageRepository garage,
        TimeProvider? timeProvider = null,
        ILogger<PremiumService>? logger = null)
    {
        ArgumentNullException.ThrowIfNull(database);
        ArgumentNullException.ThrowIfNull(garage);
        _database = database;
        _garage = garage;
        _timeProvider = timeProvider ?? TimeProvider.System;
        _logger = logger ?? NullLogger<PremiumService>.Instance;
    }

    /// <summary>Now on the injected clock.</summary>
    public DateTime UtcNow => _timeProvider.GetUtcNow().UtcDateTime;

    /// <summary>True when a premium ending at <paramref name="untilUtc"/> is running at <paramref name="nowUtc"/>.</summary>
    public static bool IsActive(DateTime? untilUtc, DateTime nowUtc) => untilUtc is { } until && until > nowUtc;

    /// <summary>The end of <paramref name="playerId"/>'s premium, running or not; null when the player never had one.</summary>
    public async Task<DateTime?> GetUntilAsync(string playerId, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        var ends = await PremiumSql.ReadUntilAsync(connection, [playerId], cancellationToken).ConfigureAwait(false);
        return ends.TryGetValue(playerId, out var until) ? until : null;
    }

    /// <summary>Whether <paramref name="playerId"/>'s premium is running now.</summary>
    public async Task<bool> IsActiveAsync(string playerId, CancellationToken cancellationToken)
        => IsActive(await GetUntilAsync(playerId, cancellationToken).ConfigureAwait(false), UtcNow);

    /// <summary>
    /// The batch reader for a battle's roster (the results table): which of <paramref name="playerIds"/> have their premium
    /// running now, in one query.
    /// </summary>
    public async Task<IReadOnlySet<string>> GetActiveAsync(IEnumerable<string> playerIds, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(playerIds);
        var ids = playerIds.Distinct(StringComparer.Ordinal).ToArray();
        var active = new HashSet<string>(StringComparer.Ordinal);
        if (ids.Length == 0)
        {
            return active;
        }

        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        var ends = await PremiumSql.ReadUntilAsync(connection, ids, cancellationToken).ConfigureAwait(false);
        var now = UtcNow;
        foreach (var (id, until) in ends)
        {
            if (IsActive(until, now))
            {
                active.Add(id);
            }
        }

        return active;
    }

    /// <summary>
    /// Gives <paramref name="playerId"/> <paramref name="days"/> days of premium (1..<see cref="MaxGrantDays"/>; anything else is
    /// <c>invalid_quantity</c>) — the days, the paint and the greeting in one garage transaction. Answers the account and garage
    /// after the grant, like every garage mutation (<c>unauthorized</c> for a player that does not exist).
    /// </summary>
    public Task<GarageMutationOutcome> GrantDaysAsync(string playerId, int days, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        if (days < 1 || days > MaxGrantDays)
        {
            return Task.FromResult(GarageMutationOutcome.Fail(ErrorCodes.InvalidQuantity));
        }

        var now = UtcNow;
        return _garage.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                await tx.GrantPremiumDaysAsync(days, now, ct).ConfigureAwait(false);
                return null;
            },
            cancellationToken);
    }

    /// <summary>
    /// <c>POST /api/premium/welcome-seen</c>: the client showed the greeting, so it is no longer pending. Idempotent; returns the
    /// account after the change, or null when it does not exist.
    /// </summary>
    public async Task<PlayerRecord?> MarkWelcomeSeenAsync(string playerId, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        return await _garage.RunAsync(async (connection, transaction, ct) =>
        {
            await PremiumSql.ClearWelcomeAsync(connection, transaction, playerId, ct).ConfigureAwait(false);
            return await PlayerRepository.ReadByIdAsync(connection, transaction, playerId, ct).ConfigureAwait(false);
        }, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// The expiry sweep: every premium that has run out by now and still owns the paint (or a pending greeting) has the paint taken
    /// back — the default paint mounted in its place when it was mounted — each in its own garage transaction, which checks the end
    /// again so a grant that raced the sweep wins. Returns the players it changed, for the realtime side to tell. A player whose
    /// write fails is logged and tried again on the next sweep.
    /// </summary>
    public async Task<IReadOnlyList<PremiumExpiry>> ExpireDueAsync(CancellationToken cancellationToken)
    {
        var now = UtcNow;
        List<(string PlayerId, DateTime UntilUtc)> candidates;
        await using (var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false))
        {
            candidates = await PremiumSql.ReadSweepCandidatesAsync(connection, cancellationToken).ConfigureAwait(false);
        }

        var expired = new List<PremiumExpiry>();
        foreach (var (playerId, until) in candidates)
        {
            if (IsActive(until, now))
            {
                continue;
            }

            try
            {
                var outcome = await _garage.ExecuteAsync(
                    playerId,
                    async (tx, ct) => await tx.ExpirePremiumAsync(now, ct).ConfigureAwait(false) ? null : StillRunning,
                    cancellationToken).ConfigureAwait(false);
                if (outcome.IsSuccess)
                {
                    expired.Add(new PremiumExpiry(outcome.Player!, outcome.State!));
                    _logger.LogInformation("Premium of {PlayerId} ran out at {Until:O}: the premium paint was taken back", playerId, until);
                }
            }
            catch (Exception ex) when (ex is not OperationCanceledException || !cancellationToken.IsCancellationRequested)
            {
                _logger.LogError(ex, "Closing the expired premium of {PlayerId} failed; the next sweep tries again", playerId);
            }
        }

        return expired;
    }
}
