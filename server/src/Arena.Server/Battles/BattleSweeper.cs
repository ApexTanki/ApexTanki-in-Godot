using Arena.Contracts.Realtime;
using Arena.Server.Realtime;

namespace Arena.Server.Battles;

/// <summary>
/// Every second removes battles that stayed empty for <c>Battles:EmptyTtlSeconds</c> and broadcasts <c>battle.removed</c>.
/// A removed battle's combat state and stored tank poses go with it.
/// </summary>
/// <remarks>
/// battle_create (owner request of 2026-09-24: TankiVerse parity, BATTLE_SPEC.md §8.2): the reference removes an empty
/// battle on its own 20 000 ms timer (server-main/.../system/BattlesGC.java:17, :32-47), so the TTL is now 20 s and the
/// sweep runs every second (it was every 10 s against a 120 s TTL) — ASSUMPTION: one second of lateness is close enough
/// to the reference's exact timer, and a pass is one lock and a scan of the battle list.
/// <para>
/// Spectator mode (0.2.1, docs/BATTLE_SPEC.md §8.9): a battle with spectators is never swept — the reference cancels
/// the removal when a spectator enters (SpectatorModel.java:27-30 <c>battlesGC.cancelRemoving</c>) — and the clock
/// starts when the last player OR spectator leaves (:45-47). Nothing changes here: <see cref="BattleService.RemoveExpired"/>
/// sweeps by <see cref="Battle.IsVacant"/>.
/// </para>
/// </remarks>
public sealed class BattleSweeper : BackgroundService
{
    public static readonly TimeSpan Interval = TimeSpan.FromSeconds(1);

    private readonly BattleService _battles;
    private readonly ConnectionRegistry _registry;
    private readonly ILogger<BattleSweeper> _logger;
    private readonly TimeProvider _timeProvider;
    private readonly CombatService? _combat;
    private readonly TankStateService? _tankStates;
    private readonly ObjectiveService? _objectives;
    private readonly GoldBoxService? _gold;

    /// <param name="combat">
    /// Forgotten per removed battle (<see cref="CombatService.ForgetBattle"/>), which nothing called before this. Optional
    /// so a test can build the sweeper without the combat layer; the container always supplies it.
    /// </param>
    /// <param name="tankStates">Forgotten per removed battle (<see cref="TankStateService.ForgetBattle"/>). Optional for the same reason.</param>
    /// <param name="gold">
    /// goldbox port: a removed battle's gold boxes and announced golds (<see cref="GoldBoxService.ForgetBattle"/>). Optional
    /// for the same reason.
    /// </param>
    public BattleSweeper(
        BattleService battles,
        ConnectionRegistry registry,
        ILogger<BattleSweeper> logger,
        TimeProvider? timeProvider = null,
        CombatService? combat = null,
        TankStateService? tankStates = null,
        ObjectiveService? objectives = null,
        GoldBoxService? gold = null,
        MineService? mines = null)
    {
        _battles = battles;
        _registry = registry;
        _logger = logger;
        _timeProvider = timeProvider ?? TimeProvider.System;
        _combat = combat;
        _tankStates = tankStates;
        _objectives = objectives;
        _gold = gold;
        _mines = mines;
    }

    /// <summary>Supplies rebuild: a removed battle's mines (<see cref="MineService.ForgetBattle"/>). Optional like the others.</summary>
    private readonly MineService? _mines;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(Interval, _timeProvider);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken).ConfigureAwait(false))
            {
                await SweepOnceAsync(stoppingToken).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
            // normal shutdown
        }
    }

    /// <summary>
    /// One sweep pass; exposed for tests. It waits for nobody: every <c>battle.removed</c> is queued on every peer before it
    /// returns (perf pass S3, see below), so a caller that goes on sending to a peer is still behind it.
    /// </summary>
    public Task SweepOnceAsync(CancellationToken cancellationToken)
    {
        try
        {
            var removed = _battles.RemoveExpired();

            // Forget first, broadcast second: a failing broadcast must not leave a removed battle's state behind. A swept
            // battle is empty, so any combatant or stored pose still tagged with its id belongs to nobody who is in it.
            foreach (var battleId in removed)
            {
                _combat?.ForgetBattle(battleId);
                _tankStates?.ForgetBattle(battleId);
                _objectives?.ForgetBattle(battleId);
                _gold?.ForgetBattle(battleId);
                _mines?.ForgetBattle(battleId);
            }

            foreach (var battleId in removed)
            {
                _logger.LogInformation("Removed empty battle {BattleId}", battleId);
                // Perf pass S3: queued on every peer (in order, before this returns) and not awaited, like the other server
                // clocks: a peer that stopped reading held the sweep for the 10 s send bound. The delivery keeps that bound
                // and its abort (ConnectionRegistry.SendToAllAsync), and its task never faults.
                _ = _registry.BroadcastAsync(MessageTypes.BattleRemoved, new BattleRemovedPayload(battleId), cancellationToken);
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            return Task.FromCanceled(cancellationToken);
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Battle sweep failed");
        }

        return Task.CompletedTask;
    }
}
