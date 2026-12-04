using System.Collections.Concurrent;
using Arena.Contracts.Realtime;
using Arena.Server.Realtime;

namespace Arena.Server.Bots;

public sealed record BotSeat(PlayerConnection Connection, BotBrain Brain, int Ordinal)
{
    public BotSeatState State { get; } = new();
}

/// <summary>
/// One mine that went off under a bot: the bot, the mine's anchor and the knockback of <c>battle.mine.exploded</c> in
/// newton-seconds. The worker turns it into <c>PlayerTank.apply_mine_blast</c> on the bot's body, as a player's client does for
/// its own tank.
/// </summary>
public sealed record BotMineBlast(string PlayerId, Vector3Dto Point, double Impulse);

/// <summary>
/// The bots of one battle. It outlives the physics worker that drives them: a worker that dies is replaced by the
/// supervisor (<see cref="BotRuntime"/>) and the bots it wants (<see cref="Target"/>) are seated again, while the battle
/// goes on. Everything but <see cref="Impacts"/> and <see cref="Link"/> is touched under <see cref="Gate"/> only.
/// </summary>
public sealed class BotBattle(string battleId, string mapFile) : IDisposable
{
    public string BattleId { get; } = battleId;
    public string MapFile { get; } = mapFile;
    public SemaphoreSlim Gate { get; } = new(1, 1);
    public Dictionary<string, BotSeat> Seats { get; } = new(StringComparer.Ordinal);
    public ConcurrentQueue<BattleDamagedPayload> Impacts { get; } = new();

    /// <summary>
    /// The mine blasts that hit the battle's bots since the last tick, for the worker to throw them (docs/MINES_SPEC.md "Mine
    /// physics"): a mine's push is not in its <c>battle.damaged</c> (impulse 0), so a bot never got one through <see cref="Impacts"/>.
    /// </summary>
    public ConcurrentQueue<BotMineBlast> MineBlasts { get; } = new();

    /// <summary>Damage the battle's bots dealt and tanks that died, since the last tick (for the bots' damage ledgers).</summary>
    public ConcurrentQueue<BattleDamagedPayload> Dealt { get; } = new();
    public ConcurrentQueue<string> Deaths { get; } = new();

    /// <summary>Players' shots and railgun charges since the last tick, for the worker's threat sensor.</summary>
    public ConcurrentQueue<BattleShotFiredPayload> Shots { get; } = new();
    public ConcurrentQueue<BattleChargeStartedPayload> Charges { get; } = new();
    public CancellationTokenSource Stop { get; } = new();
    public Task? Loop { get; set; }
    public int NextOrdinal { get; set; }

    /// <summary>How many bots the battle wants: <c>/addbot</c> raises it, <c>/removebot</c> lowers it.</summary>
    public int Target { get; set; }

    /// <summary>
    /// A permanent battle's target number of tanks (<see cref="BotFillPolicy"/>), or null for a battle whose bots were asked
    /// for with <c>/addbot</c>. A permanent battle never stops for lack of humans: its worker pauses instead.
    /// </summary>
    public int? FillTarget { get; set; }

    public bool Pinned => FillTarget is not null;

    /// <summary>When (<see cref="Environment.TickCount64"/>) the next bot may join while humans are inside.</summary>
    public long NextFillAddMs { get; set; }

    /// <summary>The players whose <c>/addbot</c> waits for its answer, oldest first (one entry per requested bot).</summary>
    public Queue<string> Requesters { get; } = new();

    public BotTeamCoordinator Coordinator { get; } = new();

    /// <summary>The gold box: its collectors, the drop zone's truce and who broke it (bot plan phase 13).</summary>
    public BotGoldCoordinator Gold { get; } = new();

    /// <summary>The map's chokes, high ground and routes as the worker found them (bot plan phase 14); kept across worker restarts.</summary>
    public IReadOnlyList<BotAnnotation> Annotations { get; set; } = [];
    public BotMetrics Metrics { get; } = new();
    public BotFaultLog Faults { get; } = new();

    /// <summary>The battle's own random source for its bots' identities (names, ranks, loadouts); used under the gate.</summary>
    public Random Rng { get; } = new();

    /// <summary>The worker driving the bots now, or null between two workers.</summary>
    public IBotWorkerLink? Link { get; set; }

    /// <summary>Whether a worker of this battle ever ran: a battle whose very first worker cannot start gives up.</summary>
    public bool EverStarted { get; set; }

    /// <summary>
    /// Set under the gate once the supervisor has decided to stop: a <c>/addbot</c> that gets the gate afterwards hands its
    /// request to a new supervisor instead of queueing it where nothing would ever answer it.
    /// </summary>
    public bool Closing { get; set; }

    /// <summary>While the breaker holds this battle's restarts: until when (a <c>/addbot</c> then says so instead of waiting).</summary>
    public DateTimeOffset? RestartBlockedUntil { get; set; }

    /// <summary>Since when (<see cref="Environment.TickCount64"/>) an <c>/addbot</c> battle has had no bot and wanted none; 0 when it has.</summary>
    public long IdleSinceMs { get; set; }

    public void Dispose()
    {
        Stop.Cancel();
        Link?.Dispose();
        foreach (var seat in Seats.Values) seat.Connection.Dispose();
        Stop.Dispose();
    }
}
