using Arena.Contracts.Battles;
using Arena.Server.Bots;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Realtime;

namespace Arena.Server.Battles;

/// <summary>
/// Keeps the permanent battles (<see cref="PermanentBattlesOptions"/>, owner decision of 2026-10-01) alive: once the server
/// has started, each configured battle is created pinned (never swept), announced to every connected player and given its
/// bots (<see cref="BotRuntime.EnsurePinned"/>); every <c>CheckSeconds</c> a battle that is gone is created again and a bot
/// simulation that stopped is started again. Its only state is the live battle id of each configured battle.
/// </summary>
public sealed class PermanentBattleService(PermanentBattlesOptions options, BattleService battles, MapCatalog maps,
    BotRuntime bots, IServiceProvider services, IHostApplicationLifetime lifetime, TimeProvider time,
    ILogger<PermanentBattleService> logger) : BackgroundService
{
    private readonly Dictionary<int, string> _ids = [];
    private readonly HashSet<string> _warned = new(StringComparer.Ordinal);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!options.Enabled) return;
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using (lifetime.ApplicationStarted.Register(() => started.TrySetResult()))
        {
            try { await started.Task.WaitAsync(stoppingToken); }
            catch (OperationCanceledException) { return; }
        }
        while (!stoppingToken.IsCancellationRequested)
        {
            try { await EnsureAllAsync(); }
            catch (Exception ex) when (!stoppingToken.IsCancellationRequested)
            {
                // Whatever one pass meets is reported and the next pass tries again: an exception escaping this loop would
                // end the service and, under BackgroundService's default StopHost, the whole server.
                logger.LogError(ex, "A permanent battle pass failed; the next one runs in {Seconds} s", Math.Max(1, options.CheckSeconds));
            }
            try { await Task.Delay(TimeSpan.FromSeconds(Math.Max(1, options.CheckSeconds)), time, stoppingToken); }
            catch (OperationCanceledException) { return; }
        }
    }

    /// <summary>One pass: every configured battle exists, is announced and has its bots.</summary>
    internal async Task EnsureAllAsync()
    {
        var hub = services.GetRequiredService<WebSocketHub>();
        var configured = options.Resolved();
        for (var index = 0; index < configured.Length; index++)
        {
            var spec = configured[index];
            try
            {
                if (!_ids.TryGetValue(index, out var id) || battles.TryGet(id) is null)
                {
                    var created = battles.CreatePinned(options.HostId, new CreateBattleRequest(spec.MapId, spec.Mode,
                        spec.MaxPlayers, spec.Theme, Night: false, spec.Name, spec.TimeLimitSeconds, spec.ScoreLimit,
                        Bonuses: true, EquipmentChange: true, GoldDropZones: true));
                    if (created.ErrorCode is not null || created.Battle is null)
                    {
                        WarnOnce($"create:{index}", "Permanent battle {Name} cannot be created: {Error}", spec.Name, created.ErrorCode);
                        continue;
                    }
                    id = created.Battle.Id;
                    _ids[index] = id;
                    logger.LogInformation("Permanent battle {Name} is {Battle}", spec.Name, id);
                    await hub.PublishBattleChangedAsync(id);
                }
                if (spec.BotTarget > 0 && bots.Options.Enabled && maps.TryGet(spec.MapId, out var map))
                    bots.EnsurePinned(id, map.MapFile, spec.BotTarget);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                // Most likely Bots:MaxSimulations is below the number of bot battles; said once, retried every pass.
                WarnOnce($"bots:{index}", "Permanent battle {Name} has no bots: {Error}", spec.Name, ex.Message);
            }
        }
    }

    private void WarnOnce(string key, string message, string name, string? error)
    {
        if (_warned.Add(key)) logger.LogWarning(message, name, error);
    }
}
