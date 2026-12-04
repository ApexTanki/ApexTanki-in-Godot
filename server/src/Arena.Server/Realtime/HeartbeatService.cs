using Arena.Contracts.Realtime;
using Arena.Server.Options;

namespace Arena.Server.Realtime;

/// <summary>
/// Sends one <c>heartbeat</c> to every live connection every <see cref="Interval"/> (BATTLE_HUD_SPEC.md §3,
/// PROTOCOL.md → WebSocket). The client answers with <c>heartbeat.ack</c>, which closes the round trip in that
/// session's <see cref="PingTracker"/> — that measurement is what the battle roster publishes as
/// <c>PlayerRef.pingMs</c> and what the heartbeat itself carries back to its own client.
/// <para>
/// Every connection is probed, whether the player sits in a battle or in the lobby: the value belongs to the session,
/// and the lobby simply has no roster to show it in.
/// </para>
/// </summary>
public sealed class HeartbeatService : BackgroundService
{
    private readonly ConnectionRegistry _registry;
    private readonly RealtimeOptions _options;
    private readonly ILogger<HeartbeatService> _logger;
    private readonly TimeProvider _timeProvider;

    public HeartbeatService(
        ConnectionRegistry registry,
        RealtimeOptions options,
        ILogger<HeartbeatService> logger,
        TimeProvider? timeProvider = null)
    {
        ArgumentNullException.ThrowIfNull(registry);
        ArgumentNullException.ThrowIfNull(options);
        _registry = registry;
        _options = options;
        _logger = logger;
        _timeProvider = timeProvider ?? TimeProvider.System;
    }

    /// <summary>Time between two heartbeat rounds (<c>Realtime:HeartbeatSeconds</c>, 3 s by default).</summary>
    public TimeSpan Interval => _options.HeartbeatInterval;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(Interval, _timeProvider);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken).ConfigureAwait(false))
            {
                await SendRoundAsync(stoppingToken).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
            // normal shutdown
        }
    }

    /// <summary>
    /// One heartbeat round, exposed so tests do not have to wait for the timer (as <c>BattleSweeper.SweepOnceAsync</c>
    /// is). A peer that does not accept its frame within one interval is skipped, never waited for: the next round
    /// probes it again and its ping goes stale on its own.
    /// </summary>
    public async Task SendRoundAsync(CancellationToken cancellationToken)
    {
        var targets = _registry.All;
        if (targets.Count == 0)
        {
            return;
        }

        var intervalMs = (int)Interval.TotalMilliseconds;

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(Interval);

        var tasks = new List<Task>(targets.Count);
        foreach (var connection in targets)
        {
            tasks.Add(SendOneAsync(connection, intervalMs, timeout.Token));
        }

        await Task.WhenAll(tasks).ConfigureAwait(false);
    }

    private async Task SendOneAsync(PlayerConnection connection, int intervalMs, CancellationToken cancellationToken)
    {
        try
        {
            // The value measured so far travels with the probe, so the client learns its own ping even in the lobby.
            // The tracker reads its own (monotonic) clock: this round hands it no instant of its own.
            var pingMs = connection.Ping.GetPingMs();
            var id = connection.Ping.BeginHeartbeat();
            await _registry.SendAsync(connection, MessageTypes.Heartbeat, new HeartbeatPayload(id, pingMs, intervalMs), cancellationToken)
                .ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            _logger.LogDebug("Heartbeat to {PlayerId} did not complete within {Interval}", connection.PlayerId, Interval);
        }
        catch (Exception ex)
        {
            _logger.LogDebug(ex, "Heartbeat to {PlayerId} failed", connection.PlayerId);
        }
    }
}
