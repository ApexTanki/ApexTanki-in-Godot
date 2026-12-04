namespace Arena.Server.Realtime;

/// <summary>
/// On graceful shutdown closes every WebSocket with 1001 (going away), so each client sees the restart at once and
/// reconnects to the new process instead of finding its socket dead.
/// <para>
/// The close runs in <see cref="IHostedLifecycleService.StoppingAsync"/>, which the host calls on every lifecycle service
/// before it calls any <see cref="IHostedService.StopAsync"/>. A plain <c>StopAsync</c> is too late: a
/// <c>WebApplicationBuilder</c> adds Kestrel's own hosted service at <c>Build()</c>, after every service the application
/// registered, so Kestrel is the first to stop, and with a WebSocket still open it waits for the socket until
/// <see cref="HostOptions.ShutdownTimeout"/> and only then aborts it. That is how the production server behaved: every
/// restart with a player connected (2026-09-27, 2026-10-01) took the whole 30 s of the unit's <c>TimeoutStopSec</c> and ended
/// in SIGKILL, and by the time this service ran there was nothing left to close.
/// </para>
/// </summary>
public sealed class RealtimeLifetimeService : IHostedService, IHostedLifecycleService
{
    private readonly ConnectionRegistry _registry;
    private readonly ILogger<RealtimeLifetimeService> _logger;

    public RealtimeLifetimeService(ConnectionRegistry registry, ILogger<RealtimeLifetimeService> logger)
    {
        _registry = registry;
        _logger = logger;
    }

    public Task StartingAsync(CancellationToken cancellationToken) => Task.CompletedTask;

    public Task StartAsync(CancellationToken cancellationToken) => Task.CompletedTask;

    public Task StartedAsync(CancellationToken cancellationToken) => Task.CompletedTask;

    public async Task StoppingAsync(CancellationToken cancellationToken)
    {
        var count = _registry.Count;
        if (count == 0)
        {
            return;
        }

        _logger.LogInformation("Closing {Count} realtime connection(s) for shutdown", count);
        try
        {
            await _registry.CloseAllAsync(PlayerConnection.CloseGoingAway, "server shutting down", cancellationToken)
                .ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
        }
    }

    public Task StopAsync(CancellationToken cancellationToken) => Task.CompletedTask;

    public Task StoppedAsync(CancellationToken cancellationToken) => Task.CompletedTask;
}
