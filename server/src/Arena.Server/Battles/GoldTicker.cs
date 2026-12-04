using Arena.Server.Realtime;

namespace Arena.Server.Battles;

/// <summary>
/// The gold box's 100 ms clock (goldbox port, owner request of 2026-09-24: TankiVerse parity, DECISIONS X2): feeds the
/// battle fund's steps to <see cref="GoldBoxService"/>, releases the announced golds whose 28 s are up, expires the
/// boxes and publishes what changed (<see cref="WebSocketHub.PublishGoldTicksAsync"/>). A copy of
/// <see cref="ObjectiveTicker"/>; the reference runs the drop on its own <c>GoldSchedule</c> thread (GoldSchedule.java:19-24),
/// so a drop lands at most one tick (100 ms) after its 28 000 ms.
/// </summary>
public sealed class GoldTicker(WebSocketHub hub, TimeProvider time, ILogger<GoldTicker> logger) : BackgroundService
{
    /// <summary>The clock's period.</summary>
    public static readonly TimeSpan Interval = TimeSpan.FromMilliseconds(100);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        // Every pass of this loop is a clock pass: its broadcasts are queued, never awaited (WebSocketHub.BeginClockPass).
        hub.BeginClockPass();
        using var timer = new PeriodicTimer(Interval, time);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try { await hub.PublishGoldTicksAsync(); }
                catch (Exception ex) when (!stoppingToken.IsCancellationRequested) { logger.LogError(ex, "Gold box tick failed"); }
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
    }
}
