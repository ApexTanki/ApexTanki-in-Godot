using Arena.Server.Realtime;

namespace Arena.Server.Players;

/// <summary>
/// The premium expiry sweep (owner request of 2026-10-25), every <see cref="Interval"/> on the server clock: it closes every premium
/// that ran out (<see cref="PremiumService.ExpireDueAsync"/> — the premium paint taken back, the default paint mounted in its place)
/// and tells each such player who is online (<see cref="WebSocketHub.PublishPremiumChangedAsync"/>: <c>profile.updated</c> without
/// <c>premiumUntilUtc</c>, then <c>garage.updated</c>, and the battle roster's <c>premium</c> re-stamped). It replaces RSC's
/// per-connection countdown loop: the end is absolute, so a player offline at that moment is simply swept then, and reads as
/// non-premium everywhere the moment it passes. Registered as a singleton too, so a test can run one pass (<see cref="SweepAsync"/>).
/// </summary>
public sealed class PremiumExpiryService(
    PremiumService premium,
    WebSocketHub hub,
    TimeProvider time,
    ILogger<PremiumExpiryService> logger) : BackgroundService
{
    /// <summary>How often the sweep runs.</summary>
    public static readonly TimeSpan Interval = TimeSpan.FromSeconds(60);

    /// <summary>One pass: closes what ran out and announces it. Returns how many players it changed.</summary>
    public async Task<int> SweepAsync(CancellationToken cancellationToken)
    {
        var expired = await premium.ExpireDueAsync(cancellationToken).ConfigureAwait(false);
        foreach (var change in expired)
        {
            await hub.PublishPremiumChangedAsync(change.Player.Id, change.Player.ToProfile(premium.UtcNow), change.Garage)
                .ConfigureAwait(false);
        }

        return expired.Count;
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(Interval, time);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken).ConfigureAwait(false))
            {
                try { await SweepAsync(stoppingToken).ConfigureAwait(false); }
                catch (Exception ex) when (!stoppingToken.IsCancellationRequested) { logger.LogError(ex, "Premium expiry sweep failed"); }
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
    }
}
