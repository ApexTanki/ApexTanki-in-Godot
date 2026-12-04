using Arena.Server.Realtime;

namespace Arena.Server.Battles;

/// <summary>
/// The mines' 50 ms clock (supplies rebuild, docs/SUPPLIES_SPEC.md §3.4; owner request of 2026-09-24: TankiVerse parity): arms
/// the mines whose 2 000 ms are up and publishes what changed (<see cref="WebSocketHub.PublishMineTicksAsync"/>). A copy of
/// <see cref="GoldTicker"/>; the reference arms each mine on its own <c>java.util.Timer</c> task (MineActivator.java:28-35), so
/// the <c>battle.mine.armed</c> broadcast leaves at most one tick (50 ms) late, while a touch is judged on the exact arming time.
/// </summary>
public sealed class MineTicker(WebSocketHub hub, TimeProvider time, ILogger<MineTicker> logger) : BackgroundService
{
    /// <summary>The clock's period (ASSUMPTION: the combat clock's 50 ms).</summary>
    public static readonly TimeSpan Interval = TimeSpan.FromMilliseconds(50);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        // Every pass of this loop is a clock pass: its broadcasts are queued, never awaited (WebSocketHub.BeginClockPass).
        hub.BeginClockPass();
        using var timer = new PeriodicTimer(Interval, time);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try { await hub.PublishMineTicksAsync(); }
                catch (Exception ex) when (!stoppingToken.IsCancellationRequested) { logger.LogError(ex, "Mine tick failed"); }
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
    }
}
