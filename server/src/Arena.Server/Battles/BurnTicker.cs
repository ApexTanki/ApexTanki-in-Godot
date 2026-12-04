using Arena.Server.Realtime;

namespace Arena.Server.Battles;

/// <summary>
/// The clock behind the vulcan's burn: every 50 ms asks <see cref="WebSocketHub.PublishBurnTicksAsync"/> to tick the
/// tanks that are on fire and broadcast what it cost. The original gives every burning tank its own
/// <c>java.util.Timer</c> at a fixed 325 ms (VulcanModel.java:70-84); one shared loop that asks each tank whether its
/// next tick is due is the same behaviour with no timer per tank, and the tick period itself lives in
/// <see cref="CombatService.BurnTickPeriodMs"/>. A <see cref="BackgroundService"/> on a <see cref="PeriodicTimer"/>, as
/// <see cref="BattleSweeper"/> is.
/// </summary>
public sealed class BurnTicker : BackgroundService
{
    /// <summary>How often the loop looks — well inside one 325 ms tick, so a tick is never late by more than this.</summary>
    public static readonly TimeSpan Interval = TimeSpan.FromMilliseconds(50);

    private readonly WebSocketHub _hub;
    private readonly ILogger<BurnTicker> _logger;
    private readonly TimeProvider _timeProvider;

    public BurnTicker(WebSocketHub hub, ILogger<BurnTicker> logger, TimeProvider? timeProvider = null)
    {
        _hub = hub;
        _logger = logger;
        _timeProvider = timeProvider ?? TimeProvider.System;
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        // Every pass of this loop is a clock pass: its broadcasts are queued, never awaited (WebSocketHub.BeginClockPass).
        _hub.BeginClockPass();
        using var timer = new PeriodicTimer(Interval, _timeProvider);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken).ConfigureAwait(false))
            {
                await TickOnceAsync(stoppingToken).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
            // normal shutdown
        }
    }

    /// <summary>One pass; exposed for tests.</summary>
    public async Task TickOnceAsync(CancellationToken cancellationToken)
    {
        try
        {
            // The burn ticks, the repair and respawn clock and — garage in battle (DECISIONS P5) — the server-timed garage
            // countdown, in that order, from one scan of the combatants (WebSocketHub.PublishCombatClocksAsync, perf pass S5;
            // it was PublishBurnTicksAsync, PublishLifecycleTicksAsync and PublishEquipmentTicksAsync one after another).
            await _hub.PublishCombatClocksAsync().ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Burn tick failed");
        }
    }
}
