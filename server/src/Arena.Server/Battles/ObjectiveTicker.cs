using Arena.Server.Realtime;

namespace Arena.Server.Battles;

/// <summary>Runs on the server clock, independently of every client window and menu.</summary>
public sealed class ObjectiveTicker(WebSocketHub hub, TimeProvider time, ILogger<ObjectiveTicker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        // Every pass of this loop is a clock pass: its broadcasts are queued, never awaited (WebSocketHub.BeginClockPass).
        hub.BeginClockPass();
        using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(100), time);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try { await hub.PublishObjectiveTicksAsync(); }
                catch (Exception ex) when (!stoppingToken.IsCancellationRequested) { logger.LogError(ex, "Objective tick failed"); }
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
    }
}
