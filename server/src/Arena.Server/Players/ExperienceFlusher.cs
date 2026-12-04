using Arena.Server.Battles;
using Arena.Server.Options;
using Arena.Server.Realtime;

namespace Arena.Server.Players;

/// <summary>
/// Writes the battle experience waiting in the <see cref="ExperienceLedger"/> every <see cref="ExperienceOptions.FlushIntervalMs"/>
/// (docs/EXPERIENCE_2015.md §6), on the server clock like the other tickers. When the server stops it pays every open Isida
/// heal session and makes one last flush (bounded), so nothing earned is lost to a shutdown. Registered before the battle
/// tickers, so it stops after them. <see cref="ExperienceOptions.FlushIntervalMs"/> 0 turns the timer off (the tests flush by
/// hand through <see cref="WebSocketHub.FlushExperienceAsync"/>).
/// </summary>
public sealed class ExperienceFlusher(
    WebSocketHub hub,
    ExperienceLedger ledger,
    CombatService combat,
    ExperienceOptions options,
    TimeProvider time,
    ILogger<ExperienceFlusher> logger) : BackgroundService
{
    /// <summary>How long the last flush at shutdown may take.</summary>
    private static readonly TimeSpan FinalFlushTimeout = TimeSpan.FromSeconds(5);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (options.FlushIntervalMs <= 0)
        {
            return;
        }

        // A clock pass: the announcements are queued on each peer, never awaited (WebSocketHub.BeginClockPass).
        hub.BeginClockPass();
        using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(options.FlushIntervalMs), time);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                if (ledger.PendingPlayers == 0)
                {
                    continue;
                }

                try { await hub.FlushExperienceAsync(cancellationToken: stoppingToken); }
                catch (Exception ex) when (!stoppingToken.IsCancellationRequested) { logger.LogError(ex, "Experience flush failed"); }
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
    }

    public override async Task StopAsync(CancellationToken cancellationToken)
    {
        await base.StopAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            combat.CloseAllHealSessions();
            if (ledger.PendingPlayers == 0)
            {
                return;
            }

            using var bound = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            bound.CancelAfter(FinalFlushTimeout);
            var changed = await hub.FlushExperienceAsync(cancellationToken: bound.Token).ConfigureAwait(false);
            logger.LogInformation("Final experience flush at shutdown: {Accounts} account(s) updated", changed);
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "The final experience flush at shutdown failed; {Players} player(s) lost their last awards",
                ledger.PendingPlayers);
        }
    }
}
