using Arena.Server.Realtime;

namespace Arena.Server.Battles;

/// <summary>
/// The overlap monitor's clock (docs/PROTOCOL.md "battle.tank.separate"): every <see cref="Interval"/> the stored poses of
/// every battle's active tanks are judged and the separation hints sent
/// (<see cref="WebSocketHub.PublishTankOverlapTicksAsync"/>). A copy of <see cref="MineTicker"/>.
/// </summary>
public sealed class TankOverlapTicker(WebSocketHub hub, TimeProvider time, ILogger<TankOverlapTicker> logger) : BackgroundService
{
    /// <summary>The clock's period (ASSUMPTION: the objective clock's 100 ms; the reference has no such clock).</summary>
    public static readonly TimeSpan Interval = TimeSpan.FromMilliseconds(100);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        // Every pass of this loop is a clock pass: its sends are queued, never awaited (WebSocketHub.BeginClockPass).
        hub.BeginClockPass();
        using var timer = new PeriodicTimer(Interval, time);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try { await hub.PublishTankOverlapTicksAsync(); }
                catch (Exception ex) when (!stoppingToken.IsCancellationRequested) { logger.LogError(ex, "Tank overlap tick failed"); }
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
    }
}
